//! One job, run in its own process: it claims the job, does it, and records the one result.
//! An error records nothing; the runner then finds the process gone and records `Lost`.
use crate::{
    agent::{self, Agents, Request, clip, first_line},
    git,
    machine::{APPLY_SCRIPT, ActionPlan, ApplyResult, DiffStat, Event, JobKind, Judged, Outcome, Session, Verdict},
    model::{Gate, Policy},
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
    time::{Duration, Instant},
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
    pub effort: Option<String>,
    pub prompt: String,
    pub resume: Option<String>,
    /// Image files attached to this job's turn.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub attachments: Vec<PathBuf>,
    /// Previous Work job whose outputs seed this Work job's `$WC_ORCH_OUTPUTS`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub seed_outputs_from: Option<String>,
    /// Current revision id being checked, reviewed, merged, or applied.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub revision_id: Option<String>,
    /// `(base, head)` judged by the current revision's passing Checks vote (drives Review base and
    /// the Merge fast path).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub judged: Option<Judged>,
    /// Script filename inside `outputs/<id>/<revision_id>/` for `JobKind::Apply`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub apply_script: Option<String>,
    /// Digest of `(title, spec)` shown to this Work/Review job, recorded on completion so resumed
    /// sessions detect subsequent brief edits.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub spec_hash: Option<String>,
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
        JobKind::AfterMerge => after_merge(store, job, &mut live).map(|o| Some((o, 0))),
        JobKind::Apply => apply(store, job, &mut live).map(|o| Some((o, 0))),
    };
    // Between jobs no pool worktree holds a branch, so a landed branch can always be deleted;
    // AfterMerge and Apply run in the main checkout rather than a pool worktree.
    if !matches!(job.kind, JobKind::AfterMerge | JobKind::Apply) && owns(store, job)? {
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

fn sample_worktree_changes(dir: &Path, base: &str, live: &mut SlotLive) {
    live.changes = match git::worktree_changes(dir, base) {
        Ok(changes) => (!changes.is_empty()).then_some(changes),
        Err(_) => None,
    };
}

fn work(store: &Store, job: &JobSpec, agents: &dyn Agents, live: &mut SlotLive) -> Result<(Outcome, u64)> {
    let card = &job.cards[0];
    let dir = worktree(job, Some(&card.branch))?;
    sample_worktree_changes(&dir, &job.policy.base_branch, live);
    store.set_slot_live(&job.slot, live);
    // A branch that breaks its own tools still gets its worker, who can fix them.
    if let Err(e) = prepare(store, job, &dir, live) {
        store.feed(&card.id, Some(&job.id), "warn", format!("Building the branch's tools failed; the worker runs without them:\n{e}"));
    }
    let outputs_dir = store.prepare_outputs_dir(&card.id, &job.id, card.seed_outputs_from.as_deref())?;
    let report = run_agent(store, job, agents, &dir, &card.prompt, card.resume.as_deref(), Some(&outputs_dir), live)?;
    git::commit_all(&dir, &format!("WIP: {} (committed by the orchestrator after the agent's turn)", card.id))?;
    let head = git::rev(&dir, "HEAD")?;
    let ahead: u32 = git::git(&dir, &["rev-list", "--count", &format!("{}..HEAD", job.policy.base_branch)])?
        .parse()
        .with_context(|| format!("parsing commit count beyond {} for {}", job.policy.base_branch, card.id))?;
    let diff = if ahead > 0 { git::diff_stat(&dir, &job.policy.base_branch, "HEAD")? } else { DiffStat::default() };
    let session = report.session.map(|id| Session { worker: card.worker.clone(), id });
    let attachments = attachment_names(card);
    let outputs = store.list_outputs(&card.id, &job.id);
    let summary = clip(report.last_message.trim(), 2000);
    let plan = read_action_plan(&outputs_dir, &outputs, &summary);
    let outcome = match report.failure {
        None => Outcome::Revision { session, head, ahead, diff, summary, attachments, outputs, plan, spec_hash: card.spec_hash.clone() },
        Some(reason) => Outcome::AgentFailed { session, reason },
    };
    Ok((outcome, report.tokens))
}

/// Extract an `ActionPlan` when `apply.ps1` is present and non-empty in `$WC_ORCH_OUTPUTS` and the
/// worker wrote a non-empty plain-language description in its closing message.
fn read_action_plan(outputs_dir: &Path, outputs: &[String], summary: &str) -> Option<ActionPlan> {
    if !outputs.iter().any(|f| f == APPLY_SCRIPT) {
        return None;
    }
    let script_text = std::fs::read_to_string(outputs_dir.join(APPLY_SCRIPT)).ok()?;
    if script_text.trim().is_empty() || summary.trim().is_empty() {
        return None;
    }
    Some(ActionPlan { script: APPLY_SCRIPT.into(), description: summary.to_string() })
}

fn review(store: &Store, job: &JobSpec, agents: &dyn Agents, live: &mut SlotLive) -> Result<(Outcome, u64)> {
    let card = &job.cards[0];
    let dir = worktree(job, Some(&card.branch))?;
    let report = run_agent(store, job, agents, &dir, &card.prompt, card.resume.as_deref(), None, live)?;
    let session = report.session.map(|id| Session { worker: card.worker.clone(), id });
    let attachments = attachment_names(card);
    let head = git::rev(&dir, "HEAD")?;
    let base = card
        .judged
        .as_ref()
        .map(|j| j.base.clone())
        .unwrap_or_else(|| git::rev(&dir, &job.policy.base_branch).unwrap_or_default());
    let revision = card.revision_id.as_deref().unwrap_or_default();
    let outcome = match report.failure {
        None => prompts::verdict(&report.last_message, revision, Judged { base, head }, session, attachments, card.spec_hash.clone()),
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
        effort: card.effort.as_deref(),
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
    let track_changes = job.kind == JobKind::Work;
    let mut last_sampled: Option<Instant> = None;
    let report = agents.run(&req, &mut |p| {
        live.turns = p.turns;
        live.tokens = p.tokens;
        live.model.clone_from(&p.model);
        if let Some(line) = &p.line {
            store.feed(&card.id, Some(&job.id), line.kind(), line.text());
            live.last_line = line.live();
        }
        if track_changes {
            let edited = matches!(p.line, Some(agent::Line::Edited(_)));
            if edited || last_sampled.is_none_or(|t| t.elapsed() >= Duration::from_secs(2)) {
                sample_worktree_changes(dir, &job.policy.base_branch, live);
                last_sampled = Some(Instant::now());
            }
        }
        store.set_slot_live(&job.slot, live);
    })?;
    live.turns = report.turns;
    live.tokens = report.tokens;
    if track_changes {
        sample_worktree_changes(dir, &job.policy.base_branch, live);
    }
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
    let revision = card.revision_id.clone().unwrap_or_default();
    let fail = |report: String, log: String| Outcome::Vote {
        gate: Gate::Checks,
        revision: revision.clone(),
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
    if let Err(conflict) = git::sync(&dir, base)? {
        return Ok(fail(conflict, log));
    }
    let base_at = git::rev(&dir, base)?;
    let head = git::rev(&dir, "HEAD")?;
    let steps = steps(job, &head);
    let Some((failed, report)) = run_steps(store, job, &dir, &steps, live) else {
        return Ok(Outcome::Vote {
            gate: Gate::Checks,
            revision,
            verdict: Verdict::Pass {
                judged: Judged { base: base_at, head },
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
        None => fail(report, log),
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
    // A lone card whose passing checks vote already judged today's base and this exact branch head.
    let checked = size == 1 && {
        let c = &job.cards[0];
        c.judged
            .as_ref()
            .is_some_and(|j| j.base == from && git::rev(&dir, &c.branch).is_ok_and(|now| now == j.head))
    };
    if !checked
        && let Some((_, failure)) = run_steps(store, job, &dir, &steps(job, &git::rev(&dir, "HEAD")?), live)
    {
        return Ok(Some(Outcome::MergeFailed { size, report: failure, log }));
    }
    let to = git::rev(&dir, "HEAD")?;
    let short = git::git(&repo, &["rev-parse", "--short", &to])?;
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
        match git::land(&repo, base, &from, &to) {
            Ok(git::Land::Landed) => {
                let after_merge = !job.policy.after_merge.is_empty();
                for c in &job.cards {
                    store.record_holding_lock(
                        &c.id,
                        Event::Finished {
                            job: job.id.clone(),
                            outcome: Outcome::Merged { commit: short.clone(), after_merge },
                            tokens: 0,
                        },
                    )?;
                }
                Ok(LandResult::Landed)
            }
            Ok(git::Land::BaseMoved) => {
                for c in &job.cards {
                    store.record_holding_lock(&c.id, Event::Released { job: job.id.clone() })?;
                }
                Ok(LandResult::BaseMoved)
            }
            Err(e) => Ok(LandResult::Failed(Outcome::MergeFailed {
                size,
                report: format!("Landing failed: {e:#}"),
                log: log.clone(),
            })),
        }
    })?;
    match result {
        LandResult::Landed => {}
        LandResult::BaseMoved => {
            for c in &job.cards {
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
    Ok(None)
}

/// Effect #2: run the policy's after-merge commands in the main checkout, logged, with its tools
/// first on PATH, returning a journaled `Outcome::AfterMerged`. Serialized by the scheduler.
fn after_merge(store: &Store, job: &JobSpec, live: &mut SlotLive) -> Result<Outcome> {
    let repo = repo(job);
    let log = store.log_path(&job.id).to_string_lossy().into_owned();
    let cmds = &job.policy.after_merge;
    for c in &job.cards {
        store.feed(&c.id, Some(&job.id), "phase", "running after-merge commands");
    }
    let mut outputs = Vec::new();
    for cmd in cmds {
        match run_logged(store, job, &repo, cmd, Some(live)) {
            Ok(out) => {
                if !out.trim().is_empty() {
                    outputs.push(out.trim().to_string());
                }
            }
            Err(err) => {
                for c in &job.cards {
                    store.feed(&c.id, Some(&job.id), "error", format!("After-merge failed: {}", first_line(&err)));
                }
                return Ok(Outcome::AfterMerged { ok: false, output: clip(err.trim(), 2000), log });
            }
        }
    }
    for c in &job.cards {
        store.feed(&c.id, Some(&job.id), "done", "After-merge commands completed");
    }
    Ok(Outcome::AfterMerged { ok: true, output: clip(&outputs.join("\n"), 2000), log })
}

/// Effect #3: run the player-approved revision's `apply.ps1` from the main checkout at the landed
/// commit (or base, if there was no change), logged, with the result journaled. Serialized by the
/// scheduler so it always runs after Merge and AfterMerge.
fn apply(store: &Store, job: &JobSpec, live: &mut SlotLive) -> Result<Outcome> {
    let card = &job.cards[0];
    let repo = repo(job);
    let log = store.log_path(&job.id).to_string_lossy().into_owned();
    let rev_id = card.revision_id.clone().context("apply job missing revision id")?;
    let script_name = card.apply_script.as_deref().unwrap_or(APPLY_SCRIPT);
    let at = git::git(&repo, &["rev-parse", "--short", "HEAD"]).unwrap_or_default();
    let script_path = store.outputs_dir(&card.id, &rev_id).join(script_name);
    if !script_path.is_file() {
        let msg = format!("Approved script `{script_name}` not found at {}", script_path.display());
        store.feed(&card.id, Some(&job.id), "error", &msg);
        return Ok(Outcome::Applied(ApplyResult { revision: rev_id, at, ok: false, output: msg, log }));
    }
    store.feed(&card.id, Some(&job.id), "phase", format!("applying {script_name} at {at}"));
    let cmd = vec![
        "powershell".into(),
        "-NoProfile".into(),
        "-ExecutionPolicy".into(),
        "Bypass".into(),
        "-File".into(),
        script_path.to_string_lossy().into_owned(),
    ];
    let res = match run_logged(store, job, &repo, &cmd, Some(live)) {
        Ok(output) => {
            store.feed(&card.id, Some(&job.id), "done", format!("Applied {script_name} at {at}"));
            ApplyResult { revision: rev_id, at, ok: true, output: clip(output.trim(), 2000), log }
        }
        Err(output) => {
            store.feed(&card.id, Some(&job.id), "error", format!("Applying {script_name} failed: {}", first_line(&output)));
            ApplyResult { revision: rev_id, at, ok: false, output: clip(output.trim(), 2000), log }
        }
    };
    Ok(Outcome::Applied(res))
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
    run_logged(store, job, dir, &job.policy.prepare, Some(live)).map(|_| ())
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

/// Run one command in `dir` with the checkout's tools first on PATH, appending its output to the
/// job's log and, given the job's live line, showing its progress there. `Ok` holds the tail of
/// stdout/stderr; `Err` holds the command line and the end of its output.
fn run_logged(
    store: &Store,
    job: &JobSpec,
    dir: &Path,
    command: &[String],
    mut live: Option<&mut SlotLive>,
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

/// Entry for `wc-orch exec <job.json>`.
pub fn main(store: &Store, job_path: &Path) -> Result<()> {
    let job: JobSpec = serde_json::from_str(&std::fs::read_to_string(job_path)?)?;
    if job.cards.is_empty() {
        bail!("job {} has no cards", job.id);
    }
    run(store, &job, &agent::Cli)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::machine::WorktreeChanges;

    #[test]
    fn sample_worktree_changes_clears_stale_snapshot_on_git_error() {
        let mut live = SlotLive {
            changes: Some(WorktreeChanges {
                commits: 1,
                total: DiffStat { files: 2, added: 10, removed: 1 },
                uncommitted: DiffStat::default(),
            }),
            ..Default::default()
        };
        sample_worktree_changes(Path::new("nonexistent-worktree-dir"), "main", &mut live);
        assert!(live.changes.is_none());
    }
}
