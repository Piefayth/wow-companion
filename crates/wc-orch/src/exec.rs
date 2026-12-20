//! One job, run in its own process: it claims the job, does it, and records the one result.
//! An error records nothing; the runner then finds the process gone and records `Lost`.
use crate::{
    agent::{self, Agents, Request, clip, first_line},
    git,
    machine::{APPLY_SCRIPT, ApplyResult, DiffStat, Event, JobKind, Judged, Outcome, Outputs, Requirements, Revision, Session, Verdict},
    model::{CardId, Gate, Policy},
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
    pub slot: String,
    pub policy: Policy,
    pub input: Input,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum Input {
    Work(Work),
    Check { id: CardId, revision: String, head: String },
    Review { turn: Turn, revision: String, judged: Judged },
    Merge { members: Vec<Member> },
    AfterMerge { ids: Vec<CardId>, target: String },
    Apply { id: CardId, revision: String, outputs: Outputs, target: String },
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Work {
    pub turn: Turn,
    pub branch: String,
    pub requirements: Requirements,
    pub seed: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Member {
    pub id: CardId,
    pub title: String,
    pub branch: String,
    pub head: String,
    pub judged: Judged,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Turn {
    pub id: CardId,
    pub worker: String,
    pub model: Option<String>,
    pub effort: Option<String>,
    pub prompt: String,
    pub resume: Option<String>,
    pub attachments: Vec<PathBuf>,
    pub spec_hash: String,
}

impl JobSpec {
    pub fn kind(&self) -> JobKind {
        match self.input {
            Input::Work(_) => JobKind::Work,
            Input::Check { .. } => JobKind::Check,
            Input::Review { .. } => JobKind::Review,
            Input::Merge { .. } => JobKind::Merge,
            Input::AfterMerge { .. } => JobKind::AfterMerge,
            Input::Apply { .. } => JobKind::Apply,
        }
    }

    pub fn ids(&self) -> Vec<&CardId> {
        match &self.input {
            Input::Work(w) => vec![&w.turn.id],
            Input::Check { id, .. } | Input::Apply { id, .. } => vec![id],
            Input::Review { turn, .. } => vec![&turn.id],
            Input::Merge { members } => members.iter().map(|m| &m.id).collect(),
            Input::AfterMerge { ids, .. } => ids.iter().collect(),
        }
    }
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
    // Work publishes only after checkout, when this slot can be inspected for the new job.
    if job.kind() != JobKind::Work {
        store.set_slot_live(&job.slot, &live);
    }
    let outcome = match &job.input {
        Input::Work(w) => work(store, job, w, agents, &mut live).map(Some),
        Input::Check { id, revision, head } => check(store, job, id, revision, head, &mut live).map(|o| Some((o, 0))),
        Input::Review { turn, revision, judged } => review(store, job, turn, revision, judged, agents, &mut live).map(Some),
        Input::Merge { members } => merge(store, job, members, &mut live).map(|o| o.map(|o| (o, 0))),
        Input::AfterMerge { target, .. } => after_merge(store, job, target, &mut live).map(|o| Some((o, 0))),
        Input::Apply { id, revision, outputs, target } => Ok(Some((apply(store, job, id, revision, outputs, target, &mut live), 0))),
    };
    if matches!(job.input, Input::Work(_)) && owns(store, job)? {
        let _ = git::git_ok(&Path::new(&job.policy.pool).join(&job.slot), &["checkout", "-q", "--detach"]);
    }
    // Clear `SlotLive` only after `Finished` is recorded, so an error or crash before then still
    // leaves `SlotLive.tokens` for `runner::tick` to record on `Lost`.
    let outcome = outcome.inspect_err(|e| {
        for id in job.ids() {
            store.feed(id, Some(&job.id), "error", format!("{:?} job failed: {e:#}", job.kind()));
        }
    })?;
    if let Some((outcome, tokens)) = outcome {
        for id in job.ids() {
            store.record(id, Event::Finished { job: job.id.clone(), outcome: outcome.clone(), tokens })?;
        }
    }
    store.clear_slot_live(&job.slot, &job.id);
    Ok(())
}

/// Whether every card still has this job running.
fn owns(store: &Store, job: &JobSpec) -> Result<bool> {
    for id in job.ids() {
        if store.state(id)?.running.is_none_or(|r| r.job != job.id) {
            return Ok(false);
        }
    }
    Ok(true)
}

fn repo(job: &JobSpec) -> PathBuf {
    PathBuf::from(&job.policy.repo)
}

fn detached(job: &JobSpec, commit: &str) -> Result<PathBuf> {
    git::detached(&repo(job), Path::new(&job.policy.pool), &job.slot, commit)
}

fn tools(job: &JobSpec, dir: &Path) -> Option<PathBuf> {
    Some(dir.join(&job.policy.tool_dir)).filter(|p| !job.policy.tool_dir.is_empty() && p.is_dir())
}

fn attachment_names(card: &Turn) -> Vec<String> {
    card.attachments.iter().filter_map(|p| p.file_name().map(|n| n.to_string_lossy().into_owned())).collect()
}

fn work(store: &Store, job: &JobSpec, work: &Work, agents: &dyn Agents, live: &mut SlotLive) -> Result<(Outcome, u64)> {
    let card = &work.turn;
    let dir = git::prepare_work(&repo(job), Path::new(&job.policy.pool), &job.slot, &job.policy.base_branch, &work.branch)?;
    store.set_slot_live(&job.slot, live);
    // A branch that breaks its own tools still gets its worker, who can fix them.
    if let Err(e) = prepare(store, job, &dir, live) {
        store.feed(&card.id, Some(&job.id), "warn", format!("Building the branch's tools failed; the worker runs without them:\n{e}"));
    }
    let outputs_dir = store.prepare_outputs_dir(&card.id, &job.id, work.seed.as_deref())?;
    let report = run_agent(store, job, agents, &dir, card, Some(&outputs_dir), live)?;
    git::commit_all(&dir, &format!("WIP: {} (committed by the orchestrator after the agent's turn)", card.id))?;
    let head = git::rev(&dir, "HEAD")?;
    let base = git::rev(&dir, &format!("refs/heads/{}", job.policy.base_branch))?;
    let ahead: u32 = git::git(&dir, &["rev-list", "--count", &format!("{base}..{head}")])?.parse()?;
    let diff = if ahead > 0 { git::diff_stat(&dir, &base, &head)? } else { DiffStat::default() };
    let session = report.session.map(|id| Session { worker: card.worker.clone(), id });
    let outcome = match report.failure {
        None => {
            let summary = clip(report.last_message.trim(), 2000);
            let (outputs, plan) = store.capture_outputs(&card.id, &job.id, &summary)?;
            Outcome::Revision(Revision {
                branch: work.branch.clone(), requirements: work.requirements.clone(), base, head, ahead, diff,
                session, summary, attachments: attachment_names(card), outputs, plan, spec_hash: Some(card.spec_hash.clone()),
            })
        }
        Some(reason) => Outcome::AgentFailed { session, reason },
    };
    Ok((outcome, report.tokens))
}

fn review(
    store: &Store, job: &JobSpec, card: &Turn, revision: &str, judged: &Judged, agents: &dyn Agents, live: &mut SlotLive,
) -> Result<(Outcome, u64)> {
    let dir = detached(job, &judged.head)?;
    let report = run_agent(store, job, agents, &dir, card, None, live)?;
    let session = report.session.map(|id| Session { worker: card.worker.clone(), id });
    let outcome = match report.failure {
        None => {
            git::verify_tree(&dir, &judged.head)?;
            prompts::verdict(&report.last_message, revision, judged.clone(), session, attachment_names(card), Some(card.spec_hash.clone()))
        }
        Some(reason) => Outcome::AgentFailed { session, reason },
    };
    Ok((outcome, report.tokens))
}

fn run_agent(
    store: &Store,
    job: &JobSpec,
    agents: &dyn Agents,
    dir: &Path,
    card: &Turn,
    outputs_dir: Option<&Path>,
    live: &mut SlotLive,
) -> Result<agent::Report> {
    let resume = card.resume.as_deref();
    let last_message = store.last_message_path(&job.id);
    let temp_dir = temp_dir(store);
    let worker = card.worker.as_str();
    let req = Request {
        worker,
        model: card.model.as_deref(),
        effort: card.effort.as_deref(),
        dir,
        prompt: &card.prompt,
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

fn check(store: &Store, job: &JobSpec, id: &CardId, revision: &str, start: &str, live: &mut SlotLive) -> Result<Outcome> {
    let dir = detached(job, start)?;
    let base = git::rev(&dir, &format!("refs/heads/{}", job.policy.base_branch))?;
    let log = store.log_path(&job.id).to_string_lossy().into_owned();
    let fail = |report: String, log: String| Outcome::Vote {
        gate: Gate::Checks,
        revision: revision.into(),
        verdict: Verdict::Fail {
            judged: None,
            summary: String::new(),
            items: Vec::new(),
            report,
            log,
            backlog: Vec::new(),
        },
        session: None,
        attachments: Vec::new(),
        spec_hash: None,
    };
    if let Err(conflict) = git::sync(&dir, &base)? {
        return Ok(fail(conflict, log));
    }
    let head = git::rev(&dir, "HEAD")?;
    let steps = steps(job, &base, &head);
    let Some((failed, report)) = run_steps(store, job, &dir, &steps, live) else {
        git::verify_tree(&dir, &head)?;
        return Ok(Outcome::Vote {
            gate: Gate::Checks,
            revision: revision.into(),
            verdict: Verdict::Pass {
                judged: Judged { base, head },
                summary: String::new(),
                backlog: Vec::new(),
            },
            session: None,
            attachments: Vec::new(),
            spec_hash: None,
        });
    };
    // The step that failed, on base alone (after the tool build it needs), still choosing its
    // work from this card's change. If base fails it, or cannot even build its tools, base is
    // broken and the card cannot be judged until it is fixed.
    store.feed(id, Some(&job.id), "check", format!("Running the failed step on {base} without the card, to see whether the card broke it"));
    git::clean(&dir)?;
    git::git(&dir, &["checkout", "-q", "--detach", &base])?;
    let probe: Vec<Vec<String>> = if failed > 0 && !job.policy.prepare.is_empty() {
        vec![steps[0].clone(), steps[failed].clone()]
    } else {
        vec![steps[failed].clone()]
    };
    Ok(match run_steps(store, job, &dir, &probe, live) {
        Some((_, on_base)) => Outcome::BaseBroken { base, report: on_base, log },
        None => fail(report, log),
    })
}

fn merge(store: &Store, job: &JobSpec, members: &[Member], live: &mut SlotLive) -> Result<Option<Outcome>> {
    let base = &job.policy.base_branch;
    let repo = repo(job);
    let from = git::rev(&repo, &format!("refs/heads/{base}"))?;
    let dir = detached(job, &from)?;
    let size = members.len();
    let log = store.log_path(&job.id).to_string_lossy().into_owned();
    let failed = |report| Outcome::MergeFailed { size, report, log: log.clone() };
    let names = members.iter().map(|c| c.id.as_str()).collect::<Vec<_>>().join(", ");
    let mut commits = Vec::with_capacity(size);
    for c in members {
        store.feed(&c.id, Some(&job.id), "phase", format!("{names} onto {base}"));
        let msg = format!("Merge {} ({}): {}", c.branch, c.id, c.title);
        if let Err(e) = git::git(&dir, &["merge", "--no-ff", "-q", "-m", &msg, &c.judged.head]) {
            let _ = git::git_ok(&dir, &["merge", "--abort"]);
            return Ok(Some(failed(format!("{} does not merge cleanly:\n{e}", c.branch))));
        }
        let commit = git::rev(&dir, "HEAD")?;
        if &commit == commits.last().unwrap_or(&from) {
            return Ok(Some(failed(format!("{} has no commits to land", c.branch))));
        }
        commits.push(commit);
    }
    let to = commits.last().context("empty merge")?.clone();
    let checked = matches!(members, [c] if c.judged.base == from
        && git::rev(&dir, &format!("{}^{{tree}}", c.judged.head))? == git::rev(&dir, &format!("{to}^{{tree}}"))?);
    if !checked && let Some((_, failure)) = run_steps(store, job, &dir, &steps(job, &from, &to), live) {
        return Ok(Some(failed(failure)));
    }
    git::verify_tree(&dir, &to)?;
    enum LandResult {
        Landed,
        BaseMoved,
        LostOwnership,
        Failed(Outcome),
    }
    // Under the lock, so base moves only while every card still has this job (a stopped card
    // never lands), and the landing or release is recorded the moment git::land decides.
    let result = store.locked(|| {
        if !owns(store, job)? {
            return Ok(LandResult::LostOwnership);
        }
        for c in members {
            if !git::rev(&repo, &format!("refs/heads/{}", c.branch)).is_ok_and(|head| head == c.head) {
                return Ok(LandResult::Failed(failed(format!("{} moved or disappeared. Submit a new revision.", c.branch))));
            }
        }
        match git::land(&repo, base, &from, &to) {
            Ok(git::Land::Landed) => {
                let after_merge = !job.policy.after_merge.is_empty();
                for (c, contribution) in members.iter().zip(commits) {
                    store.record_holding_lock(
                        &c.id,
                        Event::Finished {
                            job: job.id.clone(),
                            outcome: Outcome::Merged { commit: to.clone(), contribution, after_merge },
                            tokens: 0,
                        },
                    )?;
                }
                Ok(LandResult::Landed)
            }
            Ok(git::Land::BaseMoved) => {
                for c in members {
                    store.record_holding_lock(&c.id, Event::Released { job: job.id.clone() })?;
                }
                Ok(LandResult::BaseMoved)
            }
            Err(e) => Ok(LandResult::Failed(failed(format!("Landing failed: {e:#}")))),
        }
    })?;
    match result {
        LandResult::Landed => {}
        LandResult::BaseMoved => {
            for c in members {
                store.feed(
                    &c.id,
                    Some(&job.id),
                    "info",
                    format!("{base} moved while the batch was being checked; retrying merge on the new {base}"),
                );
            }
            return Ok(None);
        }
        LandResult::LostOwnership => return Ok(None),
        LandResult::Failed(outcome) => return Ok(Some(outcome)),
    }
    for c in members {
        let _ = git::git_ok(&repo, &["update-ref", "-d", &format!("refs/heads/{}", c.branch), &c.head]);
        store.feed(&c.id, Some(&job.id), "done", format!("Landed on {base} at {to}"));
    }
    if job.policy.push
        && let Err(e) = git::git(&repo, &["push", "-q", "origin", &format!("{to}:refs/heads/{base}")])
    {
        for c in members {
            store.feed(&c.id, Some(&job.id), "warn", format!("Landed but not pushed: {e:#}"));
        }
    }
    Ok(None)
}

fn verify_checkout(job: &JobSpec, target: &str) -> Result<()> {
    let repo = repo(job);
    let branch = &job.policy.base_branch;
    if git::git(&repo, &["symbolic-ref", "HEAD"])? != format!("refs/heads/{branch}") {
        bail!("expected the main checkout on {branch} at {target}");
    }
    git::verify_tree(&repo, target)
}

fn after_merge(store: &Store, job: &JobSpec, target: &str, live: &mut SlotLive) -> Result<Outcome> {
    let repo = repo(job);
    let log = store.log_path(&job.id).to_string_lossy().into_owned();
    let mut outputs = Vec::new();
    for id in job.ids() {
        store.feed(id, Some(&job.id), "phase", format!("running after-merge commands at {target}"));
    }
    let verify = || verify_checkout(job, target).map_err(|e| e.to_string());
    if let Err(output) = verify() {
        return Ok(Outcome::AfterMerged { ok: false, output, log });
    }
    for cmd in &job.policy.after_merge {
        let result = run_logged(store, job, &repo, cmd, live).and_then(|out| verify().map(|()| out));
        match result {
            Ok(out) => outputs.push(out),
            Err(err) => {
                for id in job.ids() {
                    store.feed(id, Some(&job.id), "error", format!("After-merge failed: {}", first_line(&err)));
                }
                return Ok(Outcome::AfterMerged { ok: false, output: clip(err.trim(), 2000), log });
            }
        }
    }
    for id in job.ids() {
        store.feed(id, Some(&job.id), "done", "After-merge commands completed");
    }
    Ok(Outcome::AfterMerged { ok: true, output: clip(&outputs.join("\n"), 2000), log })
}

fn apply(
    store: &Store, job: &JobSpec, id: &CardId, revision: &str, outputs: &Outputs, target: &str, live: &mut SlotLive,
) -> Outcome {
    let result = (|| -> Result<String> {
        let dir = store.action_dir(id, outputs).context("restoring the approved action")?;
        let path = dir.path().join(APPLY_SCRIPT);
        let cmd = crate::model::ps1(path.to_str().context("non-UTF8 action path")?);
        store.feed(id, Some(&job.id), "phase", format!("applying {APPLY_SCRIPT} at {target}"));
        verify_checkout(job, target)?;
        run_logged(store, job, &repo(job), &cmd, live).map_err(anyhow::Error::msg)
    })();
    let ok = result.is_ok();
    let output = result.unwrap_or_else(|e| format!("{e:#}"));
    if ok {
        store.feed(id, Some(&job.id), "done", format!("Applied {APPLY_SCRIPT} at {target}"));
    } else {
        store.feed(id, Some(&job.id), "error", format!("Applying {APPLY_SCRIPT} failed: {}", first_line(&output)));
    }
    Outcome::Applied(ApplyResult {
        revision: revision.into(), at: target.into(), ok, output: clip(output.trim(), 2000),
        log: store.log_path(&job.id).to_string_lossy().into_owned(),
    })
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
    run_logged(store, job, dir, &job.policy.prepare, live).map(|_| ())
}

/// The tree's tool build (when the policy has one), then the checks judging `head`.
fn steps(job: &JobSpec, base: &str, head: &str) -> Vec<Vec<String>> {
    let p = &job.policy;
    let checks = p.checks.iter().map(|c| c.iter().map(|w| w.replace("{base}", base).replace("{head}", head)).collect());
    Some(p.prepare.clone()).filter(|b| !b.is_empty()).into_iter().chain(checks).collect()
}

/// Run `steps` in order up to the first that fails: its index and report.
fn run_steps(store: &Store, job: &JobSpec, dir: &Path, steps: &[Vec<String>], live: &mut SlotLive) -> Option<(usize, String)> {
    steps.iter().enumerate().find_map(|(i, c)| run_logged(store, job, dir, c, live).err().map(|e| (i, e)))
}

/// Run with the checkout's tools first on PATH, log output and publish live progress.
/// Return the output tail, including the command line on failure.
fn run_logged(
    store: &Store,
    job: &JobSpec,
    dir: &Path,
    command: &[String],
    live: &mut SlotLive,
) -> std::result::Result<String, String> {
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
        for pipe in [
            child.stdout.take().map(|p| Box::new(p) as Box<dyn std::io::Read + Send>),
            child.stderr.take().map(|p| Box::new(p) as Box<dyn std::io::Read + Send>),
        ]
        .into_iter()
        .flatten()
        {
            let tx = tx.clone();
            std::thread::spawn(move || {
                for line in BufReader::new(pipe).lines().map_while(std::result::Result::ok) {
                    let _ = tx.send(line);
                }
            });
        }
        drop(tx);
        live.last_line = format!("$ {shown}");
        store.set_slot_live(&job.slot, live);
        let mut tail: Vec<String> = Vec::new();
        for line in rx {
            writeln!(log, "{line}")?;
            let t = line.trim_start();
            if ["ok ", "same ", "FAIL ", "blocked "].iter().any(|p| t.starts_with(p)) {
                live.done = Some(live.done.unwrap_or(0) + 1);
                live.last_line = clip(t, 120);
                store.set_slot_live(&job.slot, live);
                for id in job.ids() {
                    store.feed(id, Some(&job.id), if t.starts_with("FAIL ") { "error" } else { "check" }, clip(t, 120));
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
        Ok((true, tail)) => Ok(tail.join("\n")),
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

impl JobSpec {
    pub(crate) fn read(path: &Path) -> Result<Self> {
        let job: Self = serde_json::from_slice(&std::fs::read(path)?)?;
        if job.ids().is_empty() {
            bail!("job {} has no cards", job.id);
        }
        Ok(job)
    }
}

/// Entry for `wc-orch exec <job.json>`.
pub fn main(store: &Store, job_path: &Path) -> Result<()> {
    run(store, &JobSpec::read(job_path)?, &agent::Cli)
}
