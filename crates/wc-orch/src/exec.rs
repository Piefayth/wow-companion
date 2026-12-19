//! One job, run in its own process: it claims the job, does it, and records the one result.
//! An error records nothing; the runner then finds the process gone and records `Lost`.
use crate::{
    agent::{self, Agents, Request, clip, first_line},
    git,
    machine::{Event, JobKind, Outcome, Session},
    model::Policy,
    prompts,
    store::{SlotLive, Store, now},
};
use anyhow::{Context, Result, bail};
use serde::{Deserialize, Serialize};
use std::{
    fs::File,
    io::{BufRead, BufReader, Write},
    path::{Path, PathBuf},
    process::{Command, Stdio},
    sync::mpsc,
};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct JobSpec {
    /// The ticket priority of everything the job runs: its most urgent card's rank (0 first).
    pub priority: u8,
    pub id: String,
    pub kind: JobKind,
    pub slot: String,
    pub cards: Vec<JobCard>,
    pub policy: Policy,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct JobCard {
    pub id: String,
    pub title: String,
    pub branch: String,
    pub worker: String,
    pub model: Option<String>,
    pub prompt: String,
    pub resume: Option<String>,
    /// Image files attached to this job's turn.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub attachments: Vec<PathBuf>,
    /// Previous Work job whose outputs seed this Work job's `$WC_ORCH_OUTPUTS`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub seed_outputs_from: Option<String>,
    /// Base and head of the card's last passing check.
    pub passed: Option<(String, String)>,
}

/// Claim the job for this process: only while every card still has it running, and under the
/// store lock, so the runner's liveness check sees either no claim and a lost job, or this pid.
pub fn claim(store: &Store, job: &JobSpec) -> Result<bool> {
    store.locked(|| {
        if !owns(store, job)? {
            return Ok(false);
        }
        std::fs::write(store.pid_path(&job.id), std::process::id().to_string())?;
        Ok(true)
    })
}

/// Permanent off-`C:` temp directory shared by jobs (`store.root/tmp`). Never delete the root
/// itself: detached daemons like `sccache` or `wc-tickets` inherit `TEMP` and outlive the job
/// that started them; `runner::sweep_tmp` cleans stale entries inside it instead.
fn temp_dir(store: &Store) -> PathBuf {
    let dir = store.root.join("tmp");
    let _ = std::fs::create_dir_all(&dir);
    dir
}

pub fn run(store: &Store, job: &JobSpec, agents: &dyn Agents) -> Result<()> {
    if !claim(store, job)? {
        return Ok(());
    }
    let mut live = SlotLive { job: job.id.clone(), pid: std::process::id(), started_at: now(), ..Default::default() };
    store.set_slot_live(&job.slot, &live);
    let outcome = match job.kind {
        JobKind::Work => work(store, job, agents, &mut live).map(Some),
        JobKind::Check => check(store, job, &mut live).map(|o| Some((o, 0))),
        JobKind::Review => review(store, job, agents, &mut live).map(Some),
        JobKind::Merge => merge(store, job, &mut live).map(|o| o.map(|o| (o, 0))),
    };
    // Between jobs no worktree holds a branch, so a landed branch can always be deleted; a job
    // stopped meanwhile leaves the slot to whoever has it now.
    if owns(store, job)? {
        let _ = git::git_ok(&Path::new(&job.policy.pool).join(&job.slot), &["checkout", "-q", "--detach"]);
    }
    // Clear `SlotLive` only after `Finished` is recorded, so an error or crash before then still
    // leaves `SlotLive.tokens` for `runner::tick` to record on `Lost`.
    let outcome = outcome.inspect_err(|e| {
        for c in &job.cards {
            store.feed(&c.id, Some(&job.id), "error", format!("{:?} job failed: {e:#}", job.kind));
        }
    })?;
    if let Some((outcome, tokens)) = outcome {
        finish(store, job, outcome, tokens)?;
    }
    store.clear_slot_live(&job.slot, &job.id);
    Ok(())
}

fn finish(store: &Store, job: &JobSpec, outcome: Outcome, tokens: u64) -> Result<()> {
    for c in &job.cards {
        store.record(&c.id, Event::Finished { job: job.id.clone(), outcome: outcome.clone(), tokens })?;
    }
    Ok(())
}

/// Whether every card still has this job running.
fn owns(store: &Store, job: &JobSpec) -> Result<bool> {
    let queue = store.queue()?;
    for c in &job.cards {
        let Some(task) = queue.tasks.iter().find(|t| t.id == c.id) else { return Ok(false) };
        if store.state(task, &job.policy)?.running.is_none_or(|r| r.job != job.id) {
            return Ok(false);
        }
    }
    Ok(true)
}

fn repo(job: &JobSpec) -> PathBuf {
    PathBuf::from(&job.policy.repo)
}

fn worktree(job: &JobSpec, branch: Option<&str>) -> Result<PathBuf> {
    git::prepare(&repo(job), Path::new(&job.policy.pool), &job.slot, &job.policy.base_branch, branch)
}

fn tools(job: &JobSpec, dir: &Path) -> Option<PathBuf> {
    Some(dir.join(&job.policy.tool_dir)).filter(|p| !job.policy.tool_dir.is_empty() && p.is_dir())
}

fn attachment_names(card: &JobCard) -> Vec<String> {
    card.attachments.iter().filter_map(|p| p.file_name().map(|n| n.to_string_lossy().into_owned())).collect()
}

fn work(store: &Store, job: &JobSpec, agents: &dyn Agents, live: &mut SlotLive) -> Result<(Outcome, u64)> {
    let card = &job.cards[0];
    let dir = worktree(job, Some(&card.branch))?;
    // A branch that breaks its own tools still gets its worker, who can fix them.
    if let Err(e) = prepare(store, job, &dir, live) {
        store.feed(&card.id, Some(&job.id), "warn", format!("Building the branch's tools failed; the worker runs without them:\n{e}"));
    }
    let outputs_dir = store.prepare_outputs_dir(&card.id, &job.id, card.seed_outputs_from.as_deref())?;
    let report = run_agent(store, job, agents, &dir, &card.prompt, card.resume.as_deref(), Some(&outputs_dir), live)?;
    git::commit_all(&dir, &format!("WIP: {} (committed by the orchestrator after the agent's turn)", card.id))?;
    let head = git::rev(&dir, "HEAD")?;
    let session = report.session.map(|id| Session { worker: card.worker.clone(), id });
    let attachments = attachment_names(card);
    let outputs = store.list_outputs(&card.id, &job.id);
    let outcome = match report.failure {
        None => Outcome::Worked { session, head, summary: clip(report.last_message.trim(), 2000), attachments, outputs },
        Some(reason) => Outcome::AgentFailed { session, reason },
    };
    Ok((outcome, report.tokens))
}

fn review(store: &Store, job: &JobSpec, agents: &dyn Agents, live: &mut SlotLive) -> Result<(Outcome, u64)> {
    let card = &job.cards[0];
    let dir = worktree(job, Some(&card.branch))?;
    let report = run_agent(store, job, agents, &dir, &card.prompt, card.resume.as_deref(), None, live)?;
    let session = report.session.map(|id| Session { worker: card.worker.clone(), id });
    let attachments = attachment_names(card);
    let outcome = match report.failure {
        None => prompts::verdict(&report.last_message, session, attachments),
        Some(reason) => Outcome::AgentFailed { session, reason },
    };
    Ok((outcome, report.tokens))
}

#[allow(clippy::too_many_arguments)]
fn run_agent(
    store: &Store,
    job: &JobSpec,
    agents: &dyn Agents,
    dir: &Path,
    prompt: &str,
    resume: Option<&str>,
    outputs_dir: Option<&Path>,
    live: &mut SlotLive,
) -> Result<agent::Report> {
    let card = &job.cards[0];
    let last_message = store.last_message_path(&job.id);
    let temp_dir = temp_dir(store);
    let worker = card.worker.as_str();
    let req = Request {
        worker,
        model: card.model.as_deref(),
        dir,
        prompt,
        resume,
        attachments: &card.attachments,
        outputs_dir,
        path_first: tools(job, dir),
        temp_dir: Some(&temp_dir),
        last_message: &last_message,
    };
    store.feed(&card.id, Some(&job.id), "phase", format!("{worker}{}", if resume.is_some() { ", resumed session" } else { "" }));
    let report = agents.run(&req, &mut |p| {
        live.turns = p.turns;
        live.tokens = p.tokens;
        live.model.clone_from(&p.model);
        if let Some(line) = &p.line {
            store.feed(&card.id, Some(&job.id), line.kind(), line.text());
            live.last_line = line.live();
        }
        store.set_slot_live(&job.slot, live);
    })?;
    live.turns = report.turns;
    live.tokens = report.tokens;
    store.set_slot_live(&job.slot, live);
    store.feed(
        &card.id, Some(&job.id),
        if report.failure.is_some() { "warn" } else { "info" },
        format!(
            "{} ({} turns, {} tokens)",
            report.failure.clone().unwrap_or_else(|| clip(first_line(&report.last_message), 160)),
            report.turns,
            report.tokens
        ),
    );
    Ok(report)
}

fn check(store: &Store, job: &JobSpec, live: &mut SlotLive) -> Result<Outcome> {
    let card = &job.cards[0];
    let base = &job.policy.base_branch;
    let dir = worktree(job, Some(&card.branch))?;
    let log = store.log_path(&job.id).to_string_lossy().into_owned();
    if let Err(conflict) = git::sync(&dir, base)? {
        return Ok(Outcome::Failed { report: conflict, log });
    }
    if git::git(&dir, &["rev-list", "--count", &format!("{base}..HEAD")])? == "0" {
        return Ok(Outcome::Failed { report: format!("The branch has no commits beyond {base}."), log });
    }
    let base_at = git::rev(&dir, base)?;
    let head = git::rev(&dir, "HEAD")?;
    let steps = steps(job, &head);
    let Some((failed, report)) = run_steps(store, job, &dir, &steps, live) else {
        return Ok(Outcome::Passed { base: base_at, head });
    };
    // The step that failed, on base alone (after the tool build it needs), still choosing its
    // work from this card's change. If base fails it, or cannot even build its tools, base is
    // broken and the card cannot be judged until it is fixed.
    store.feed(&card.id, Some(&job.id), "check", format!("Running the failed step on {base} without the card, to see whether the card broke it"));
    git::clean(&dir)?;
    git::git(&dir, &["checkout", "-q", "--detach", &base_at])?;
    let probe: Vec<Vec<String>> = if failed > 0 && !job.policy.prepare.is_empty() {
        vec![steps[0].clone(), steps[failed].clone()]
    } else {
        vec![steps[failed].clone()]
    };
    Ok(match run_steps(store, job, &dir, &probe, live) {
        Some((_, on_base)) => Outcome::BaseBroken { base: base_at, report: on_base, log },
        None => Outcome::Failed { report, log },
    })
}

fn merge(store: &Store, job: &JobSpec, live: &mut SlotLive) -> Result<Option<Outcome>> {
    let base = &job.policy.base_branch;
    let repo = repo(job);
    let dir = worktree(job, None)?;
    let from = git::rev(&dir, "HEAD")?;
    let size = job.cards.len();
    let log = store.log_path(&job.id).to_string_lossy().into_owned();
    let names = job.cards.iter().map(|c| c.id.as_str()).collect::<Vec<_>>().join(", ");
    for c in &job.cards {
        store.feed(&c.id, Some(&job.id), "phase", format!("{names} onto {base}"));
    }
    for c in &job.cards {
        let msg = format!("Merge {} ({}): {}", c.branch, c.id, c.title);
        if let Err(e) = git::git(&dir, &["merge", "--no-ff", "-q", "-m", &msg, &c.branch]) {
            let _ = git::git_ok(&dir, &["merge", "--abort"]);
            return Ok(Some(Outcome::MergeFailed { size, report: format!("{} does not merge cleanly:\n{e}", c.branch), log }));
        }
    }
    // A lone card whose passing check already had today's base checked this very tree.
    let checked = size == 1 && {
        let c = &job.cards[0];
        c.passed.as_ref().is_some_and(|(b, h)| *b == from && git::rev(&dir, &c.branch).is_ok_and(|now| now == *h))
    };
    if !checked
        && let Some((_, failure)) = run_steps(store, job, &dir, &steps(job, &git::rev(&dir, "HEAD")?), live)
    {
        return Ok(Some(Outcome::MergeFailed { size, report: failure, log }));
    }
    let to = git::rev(&dir, "HEAD")?;
    let short = git::git(&repo, &["rev-parse", "--short", &to])?;
    // Under the lock, so base moves only while every card still has this job (a stopped card
    // never lands), and the landing is recorded the moment base moves.
    // `Err` is the result to record instead, if any.
    let landed = store.locked(|| {
        if !owns(store, job)? {
            return Ok(Err(None));
        }
        if let Err(e) = git::land(&repo, base, &from, &to) {
            return Ok(Err(Some(Outcome::MergeFailed { size, report: format!("Landing failed: {e:#}"), log: log.clone() })));
        }
        for c in &job.cards {
            store.record_holding_lock(&c.id, Event::Finished { job: job.id.clone(), outcome: Outcome::Landed { commit: short.clone() }, tokens: 0 })?;
        }
        Ok(Ok(()))
    })?;
    if let Err(instead) = landed {
        return Ok(instead);
    }
    for c in &job.cards {
        let _ = git::git_ok(&repo, &["branch", "-d", &c.branch]);
        store.feed(&c.id, Some(&job.id), "done", format!("Landed on {base} at {short}"));
    }
    if job.policy.push
        && let Err(e) = git::git(&repo, &["push", "-q", "origin", base])
    {
        for c in &job.cards {
            store.feed(&c.id, Some(&job.id), "warn", format!("Landed but not pushed: {e:#}"));
        }
    }
    store.clear_slot_live(&job.slot, &job.id);
    after_land(store, job, &repo);
    Ok(None)
}

/// The policy's after-landing commands in the main checkout, logged, with its tools first on
/// PATH. The next merge may start meanwhile, so landings take turns here: each runs after the
/// one before has finished, on the newer base.
fn after_land(store: &Store, job: &JobSpec, repo: &Path) {
    if job.policy.after_land.is_empty() {
        return;
    }
    let done = store
        .after_land_turn()
        .map_err(|e| format!("waiting for the landing before: {e:#}"))
        .and_then(|_turn| job.policy.after_land.iter().try_for_each(|c| run_logged(store, job, repo, c, None)));
    if let Err(e) = done {
        for card in &job.cards {
            store.feed(&card.id, Some(&job.id), "warn", format!("After landing: {e}"));
        }
    }
}

pub fn detach(cmd: &mut Command) {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
}

fn prepare(store: &Store, job: &JobSpec, dir: &Path, live: &mut SlotLive) -> std::result::Result<(), String> {
    if job.policy.prepare.is_empty() {
        return Ok(());
    }
    run_logged(store, job, dir, &job.policy.prepare, Some(live))
}

/// The tree's tool build (when the policy has one), then the checks judging `head`.
fn steps(job: &JobSpec, head: &str) -> Vec<Vec<String>> {
    let p = &job.policy;
    let checks = p.checks.iter().map(|c| c.iter().map(|w| w.replace("{base}", &p.base_branch).replace("{head}", head)).collect());
    Some(p.prepare.clone()).filter(|b| !b.is_empty()).into_iter().chain(checks).collect()
}

/// Run `steps` in order up to the first that fails: its index and report.
fn run_steps(store: &Store, job: &JobSpec, dir: &Path, steps: &[Vec<String>], live: &mut SlotLive) -> Option<(usize, String)> {
    steps.iter().enumerate().find_map(|(i, c)| run_logged(store, job, dir, c, Some(&mut *live)).err().map(|e| (i, e)))
}

/// Run one command in `dir` with the worktree's tools first on PATH, appending its output to
/// the job's log and, given the job's live line, showing its progress there. `Err` holds the
/// command line and the end of its output.
fn run_logged(store: &Store, job: &JobSpec, dir: &Path, command: &[String], mut live: Option<&mut SlotLive>) -> std::result::Result<(), String> {
    let shown = command.join(" ");
    let result = (|| -> Result<(bool, Vec<String>)> {
        let mut log = File::options().create(true).append(true).open(store.log_path(&job.id))?;
        writeln!(log, "\n$ {shown}")?;
        let (prog, args) = command.split_first().context("empty command")?;
        let mut cmd = Command::new(resolve(prog, tools(job, dir).as_deref()));
        let temp_dir = temp_dir(store);
        cmd.args(args)
            .current_dir(dir)
            .env("TEMP", &temp_dir)
            .env("TMP", &temp_dir)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        if let Some(t) = tools(job, dir) {
            let mut paths = vec![t];
            paths.extend(std::env::split_paths(&std::env::var_os("PATH").unwrap_or_default()));
            cmd.env("PATH", std::env::join_paths(paths)?);
        }
        detach(&mut cmd);
        let mut child = cmd.spawn().with_context(|| format!("starting {shown}"))?;
        let (tx, rx) = mpsc::channel::<String>();
        for pipe in [child.stdout.take().map(|p| Box::new(p) as Box<dyn std::io::Read + Send>), child.stderr.take().map(|p| Box::new(p) as Box<dyn std::io::Read + Send>)].into_iter().flatten() {
            let tx = tx.clone();
            std::thread::spawn(move || {
                for line in BufReader::new(pipe).lines().map_while(std::result::Result::ok) {
                    let _ = tx.send(line);
                }
            });
        }
        drop(tx);
        if let Some(live) = live.as_deref_mut() {
            live.last_line = format!("$ {shown}");
            store.set_slot_live(&job.slot, live);
        }
        let mut tail: Vec<String> = Vec::new();
        for line in rx {
            writeln!(log, "{line}")?;
            let t = line.trim_start();
            if let Some(live) = live.as_deref_mut()
                && ["ok ", "same ", "FAIL ", "blocked "].iter().any(|p| t.starts_with(p))
            {
                live.done = Some(live.done.unwrap_or(0) + 1);
                live.last_line = clip(t, 120);
                store.set_slot_live(&job.slot, live);
                for c in &job.cards {
                    store.feed(&c.id, Some(&job.id), if t.starts_with("FAIL ") { "error" } else { "check" }, clip(t, 120));
                }
            }
            tail.push(line);
            if tail.len() > 80 {
                tail.remove(0);
            }
        }
        Ok((child.wait()?.success(), tail))
    })();
    match result {
        Ok((true, _)) => Ok(()),
        Ok((false, tail)) => Err(format!("`{shown}` failed; its last lines:\n{}", tail.join("\n"))),
        Err(e) => Err(format!("`{shown}` could not run: {e:#}")),
    }
}

/// A program found in the worktree's tool directory wins over the PATH.
fn resolve(prog: &str, tools: Option<&Path>) -> PathBuf {
    tools
        .map(|t| t.join(format!("{prog}.exe")))
        .filter(|p| p.is_file())
        .unwrap_or_else(|| PathBuf::from(prog))
}

/// Entry for `wc-orch exec <job.json>`.
pub fn main(store: &Store, job_path: &Path) -> Result<()> {
    let job: JobSpec = serde_json::from_str(&std::fs::read_to_string(job_path)?)?;
    if job.cards.is_empty() {
        bail!("job {} has no cards", job.id);
    }
    run(store, &job, &agent::Cli)
}
