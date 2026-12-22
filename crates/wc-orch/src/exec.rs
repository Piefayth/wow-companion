//! Executors submit results. Only after exit can the store save Work and close a reservation.
#[path = "../../wc-dev/src/verify/receipt.rs"]
mod receipt;
use crate::model::Setup;
use receipt::Receipt;

use crate::{
    agent::{self, Agents, Request, clip, first_line},
    git,
    machine::{APPLY_SCRIPT, ApplyResult, DiffStat, Event, JobKind, Judged, Outcome, Outputs, Requirements, Revision, Running, Session, Verdict},
    model::{CardId, Gate, Policy},
    os::{self, Process},
    prompts,
    store::{Contribution, SlotLive, Store, Writer, now},
};
use anyhow::{Context, Result, bail};
use serde::{Deserialize, Serialize};
use std::{
    io::{BufRead, BufReader, Read, Write},
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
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
    AfterMerge {
        ids: Vec<CardId>,
        target: String,
        #[serde(flatten)]
        setup: Setup,
    },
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

/// An executor can submit a result, but only its observer can confirm exit.
/// Keep the submission with the process claim until the journals are settled.
#[derive(Serialize, Deserialize)]
struct Claim {
    process: Process,
    result: Option<Submission>,
}

#[derive(Serialize, Deserialize)]
enum Submission {
    Work(agent::Report),
    Finished(Outcome, u64),
    Stop(CardId),
}

impl Claim {
    fn read(store: &Store, job: &str) -> Result<Option<Self>> {
        match std::fs::read(store.pid_path(job)) {
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
            bytes => serde_json::from_slice(&bytes?).map(Some).with_context(|| format!("reading process claim for {job}")),
        }
    }

    fn save(&self, writer: &Writer, job: &str) -> Result<()> {
        crate::atomic_file::write_atomic(&writer.pid_path(job), &serde_json::to_vec(self)?)
    }
}

impl Writer<'_> {
    pub(crate) fn executor_alive(&self, job: &str) -> Result<bool> {
        Claim::read(self, job)?.map_or(Ok(false), |c| Ok(c.process.alive()?))
    }

    /// The lock excludes both new claims and late submissions. A failed save or
    /// journal append leaves the job reserved and its decision available for retry.
    pub(crate) fn resolve(&self, running: &Running, stop: Option<&CardId>) -> Result<bool> {
        let id = &running.job;
        // A reservation without a claim never had permission to touch this slot.
        let mut claim = Claim::read(self, id)?;
        let mut result = stop.cloned().map(Submission::Stop);
        if let Some(owner) = &mut claim {
            if result.is_some() {
                owner.process.stop()?;
                owner.result = result;
                owner.save(self, id)?;
            } else if owner.process.alive()? {
                return Ok(false);
            }
            result = owner.result.take();
        }

        let job = JobSpec::read(&self.job_path(id))?;
        if job.id != *id || job.slot != running.slot || job.kind() != running.kind {
            bail!("job {id} does not match its reservation");
        }
        if claim.is_some() && let Input::Work(work) = &job.input {
            git::save_work(&Path::new(&job.policy.pool).join(&job.slot), &work.branch)?;
            if let Some(Submission::Work(report)) = result {
                result = Some(Submission::Finished(revision(self, &job, work, &report)?, report.tokens));
            }
        }
        let tokens = self.slot_live(&job.slot).filter(|l| l.job == *id).map_or(0, |l| l.tokens);
        let mut events = Vec::new();
        let mut worktrees = Vec::new();
        for card in job.ids() {
            let state = self.state(card)?;
            if state.active_job() != Some(running) {
                continue;
            }
            worktrees.extend(state.slot);
            let event = match &result {
                Some(Submission::Finished(outcome, tokens)) => Event::Finished { job: id.clone(), outcome: outcome.clone(), tokens: *tokens },
                Some(Submission::Stop(requested)) => running.cancel(card == requested, tokens),
                Some(Submission::Work(_)) => bail!("unexpected worker report for {id}"),
                None => Event::Lost { job: id.clone(), tokens },
            };
            events.push((card, event));
        }
        self.record_batch(events)?;
        self.release(&job.slot, id, worktrees)?;
        Ok(true)
    }
}

impl JobSpec {
    fn feed(&self, store: &Store, id: &CardId, kind: &str, msg: impl Into<String>) {
        let _ = store.locked(|writer| {
            writer.feed(id, Some(&self.id), kind, msg);
            Ok(())
        });
    }

    fn progress(&self, store: &Store, live: &SlotLive) {
        let _ = store.locked(|writer| {
            writer.set_slot_live(&self.slot, live);
            Ok(())
        });
    }
}

/// Publish the identity from the child handle before allowing any work.
pub fn spawn(store: &Store, job: &JobSpec, mut cmd: Command) -> Result<Child> {
    cmd.env(wc_tickets::PRIORITY_ENV, job.priority.to_string()).stdin(Stdio::piped());
    detach(&mut cmd);
    let mut child = cmd.spawn()?;
    let process = Process::child(&child)?;
    store.locked(|writer| {
        if owns(writer, job)? && !writer.pid_path(&job.id).try_exists()? {
            Claim { process, result: None }.save(writer, &job.id)?;
        }
        Ok(())
    })?;
    child.stdin.as_mut().unwrap().write_all(b"\n")?;
    Ok(child)
}

/// The launcher signals on stdin after publishing the claim. An interrupted
/// launch cannot touch a checkout without a matching identity.
pub fn main(store: &Store, job_path: &Path, agents: &dyn Agents) -> Result<()> {
    std::io::stdin().read_exact(&mut [0])?;
    wc_tickets::Job::contain_current()?;
    let job = &JobSpec::read(job_path)?;
    let process = Process::current()?;
    let allowed = store.locked(|w| {
        let Some(claim) = Claim::read(w, &job.id)? else { return Ok(false) };
        Ok(claim.process == process && claim.result.is_none() && owns(w, job)?
            && (job.kind() != JobKind::Merge || w.pending_landing()?.is_none()))
    })?;
    if !allowed {
        return Ok(());
    }
    let mut live = SlotLive { job: job.id.clone(), started_at: now(), ..Default::default() };
    if job.kind() != JobKind::Work {
        job.progress(store, &live);
    }
    let finished = |o| Some(Submission::Finished(o, 0));
    let result = match &job.input {
        Input::Work(w) => work(store, job, w, agents, &mut live).map(|r| Some(Submission::Work(r))),
        Input::Check { revision, head, .. } => check(store, job, revision, head, &mut live).map(finished),
        Input::Review { turn, revision, judged } => review(store, job, turn, revision, judged, agents, &mut live)
            .map(|(o, tokens)| Some(Submission::Finished(o, tokens))),
        Input::Merge { members } => merge(store, job, members, &mut live).map(|o| o.and_then(finished)),
        Input::AfterMerge { target, setup, .. } => after_merge(store, job, target, setup, &mut live).map(finished),
        Input::Apply { id, revision, outputs, target } => Ok(finished(apply(store, job, id, revision, outputs, target, &mut live))),
    }.inspect_err(|e| {
        for id in job.ids() {
            job.feed(store, id, "error", format!("{:?} job failed: {e:#}", job.kind()));
        }
    })?;
    if result.is_some() {
        store.locked(|writer| Claim { process, result }.save(writer, &job.id))?;
    }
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

fn work(store: &Store, job: &JobSpec, work: &Work, agents: &dyn Agents, live: &mut SlotLive) -> Result<agent::Report> {
    let card = &work.turn;
    let dir = git::prepare_work(&repo(job), Path::new(&job.policy.pool), &job.slot, &job.policy.base_branch, &work.branch)?;
    job.progress(store, live);
    // A branch that breaks its own tools still gets its worker, who can fix them.
    if let Err(e) = prepare(store, job, &dir, live) {
        job.feed(store, &card.id, "warn", format!("Building the branch's tools failed; the worker runs without them:\n{e}"));
    }
    let outputs_dir = store.locked(|writer| writer.prepare_outputs_dir(&card.id, &job.id, work.seed.as_deref()))?;
    run_agent(store, job, agents, &dir, card, Some(&outputs_dir), live)
}

fn revision(writer: &Writer, job: &JobSpec, work: &Work, report: &agent::Report) -> Result<Outcome> {
    let card = &work.turn;
    let dir = Path::new(&job.policy.pool).join(&job.slot);
    let head = git::rev(&dir, "HEAD")?;
    let base = git::rev(&dir, &format!("refs/heads/{}", job.policy.base_branch))?;
    let ahead: u32 = git::git(&dir, &["rev-list", "--count", &format!("{base}..{head}")])?.parse()?;
    let diff = if ahead > 0 { git::diff_stat(&dir, &base, &head)? } else { DiffStat::default() };
    let session = report.session.clone().map(|id| Session { worker: card.worker.clone(), id });
    let outcome = match report.failure.clone() {
        None => {
            let summary = clip(report.last_message.trim(), 2000);
            let (outputs, plan) = writer.capture_outputs(&card.id, &job.id, &summary)?;
            Outcome::Revision(Revision {
                branch: work.branch.clone(), requirements: work.requirements.clone(), base, head, ahead, diff,
                session, summary, attachments: attachment_names(card), outputs, plan, spec_hash: Some(card.spec_hash.clone()),
            })
        }
        Some(reason) => Outcome::AgentFailed { session, reason },
    };
    Ok(outcome)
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
    let temp_dir = store.root.join("tmp");
    let worker = card.worker.as_str();
    let req = Request {
        worker,
        model: card.model.as_deref(),
        effort: card.effort.as_deref(),
        dir,
        prompt: &card.prompt,
        output_schema: (job.kind() == JobKind::Review).then_some(prompts::REVIEW_SCHEMA),
        resume,
        attachments: &card.attachments,
        outputs_dir,
        path_first: tools(job, dir),
        temp_dir: Some(&temp_dir),
        last_message: &last_message,
    };
    job.feed(store, &card.id, "phase", format!("{worker}{}", if resume.is_some() { ", resumed session" } else { "" }));
    let report = agents.run(&req, &mut |p| {
        live.turns = p.turns;
        live.tokens = p.tokens;
        live.model.clone_from(&p.model);
        if let Some(line) = &p.line {
            job.feed(store, &card.id, line.kind(), line.text());
            live.last_line = line.live();
        }
        job.progress(store, live);
    })?;
    live.turns = report.turns;
    live.tokens = report.tokens;
    job.progress(store, live);
    job.feed(store, &card.id,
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

fn check(store: &Store, job: &JobSpec, revision: &str, start: &str, live: &mut SlotLive) -> Result<Outcome> {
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
    let Some((broken, report)) = judge(store, job, &dir, &base, &head, live)? else {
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
    Ok(if broken { Outcome::BaseBroken { base, report, log } } else { fail(report, log) })
}

/// Landing and stack handover both require the candidate's own reader to accept the store.
pub fn preflight(candidate: &Path, store: &Store) -> Result<()> {
    const TIMEOUT_SECS: u32 = 15;
    let mut cmd = Command::new(candidate);
    cmd.arg("--dir").arg(&store.root).arg("status").stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::piped());
    detach(&mut cmd);
    let mut child = cmd.spawn().with_context(|| format!("spawning preflight for {}", candidate.display()))?;
    let stderr = child.stderr.take().unwrap();
    let diagnostic = std::thread::spawn(move || std::io::read_to_string(stderr));
    if !os::exited(&child, TIMEOUT_SECS * 1000)? {
        os::terminate(&child)?;
        bail!("preflight timed out after {TIMEOUT_SECS}s");
    }
    let status = child.wait()?;
    let error = diagnostic.join().unwrap()?;
    if !status.success() {
        bail!("preflight exited with {status}: {}", error.trim());
    }
    Ok(())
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
        job.feed(store, &c.id, "phase", format!("{names} onto {base}"));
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
    if !checked && let Some((_, failure)) = judge(store, job, &dir, &from, &to, live)? {
        return Ok(Some(failed(failure)));
    }
    const ORCH: &str = "crates/wc-orch";
    let changed = git::git(&dir, &["diff", "--name-only", "--no-renames", &from, &to, "--", ORCH])?;
    let candidate = if changed.is_empty() {
        None
    } else {
        if checked && let Err(report) = prepare(store, job, &dir, live) {
            return Ok(Some(failed(report)));
        }
        // A reused slot must never supply an earlier executable if Cargo's output layout changes.
        let target = format!("{ORCH}/target");
        let candidate = dir.join(&target).join("release/wc-orch.exe");
        if candidate.try_exists()? {
            std::fs::remove_file(&candidate)?;
        }
        let build = [
            "wc-dev", "cargo", "build", "--release", "--locked", "--manifest-path",
            &format!("{ORCH}/Cargo.toml"), "--target-dir", &target, "--bin", "wc-orch",
        ].map(String::from);
        if let Err(report) = run_logged(store, job, &dir, &build, live) {
            return Ok(Some(failed(report)));
        }
        Some(candidate)
    };
    git::verify_tree(&dir, &to)?;
    let setup = Setup::select(&job.policy, |paths| {
        let mut args = vec!["diff", "--name-only", "--no-renames", &from, &to, "--"];
        args.extend(paths.iter().map(String::as_str));
        Ok(!git::git(&dir, &args)?.is_empty())
    })?;
    let result = store.locked(|writer| {
        if !owns(writer, job)? {
            return Ok(());
        }
        // A checked tree can be reused, but journals can change right up to this lock.
        if let Some(candidate) = candidate {
            preflight(&candidate, writer)?;
        }
        let contributions = members.iter().zip(commits).map(|(c, commit)| Contribution {
            id: c.id.clone(), branch: c.branch.clone(), head: c.head.clone(), commit,
        }).collect();
        writer.land(&job.policy, &job.id, &from, setup, contributions)
    });
    Ok(result.err().map(|e| failed(format!("Landing failed: {e:#}"))))
}

fn verify_checkout(job: &JobSpec, target: &str) -> Result<()> {
    let repo = repo(job);
    let branch = &job.policy.base_branch;
    if git::git(&repo, &["symbolic-ref", "HEAD"])? != format!("refs/heads/{branch}") {
        bail!("expected the main checkout on {branch} at {target}");
    }
    git::verify_tree(&repo, target)
}

fn after_merge(store: &Store, job: &JobSpec, target: &str, setup: &Setup, live: &mut SlotLive) -> Result<Outcome> {
    let repo = repo(job);
    let log = store.log_path(&job.id).to_string_lossy().into_owned();
    let mut outputs = Vec::new();
    for id in job.ids() {
        job.feed(store, id, "phase", format!("running after-merge commands at {target}"));
    }
    let verify = || verify_checkout(job, target).map_err(|e| e.to_string());
    if let Err(output) = verify() {
        return Ok(Outcome::AfterMerged { ok: false, output, log });
    }
    for cmd in setup.commands(&job.policy) {
        let result = run_logged(store, job, &repo, cmd, live).and_then(|out| verify().map(|()| out));
        match result {
            Ok(out) => outputs.push(out),
            Err(err) => {
                for id in job.ids() {
                    job.feed(store, id, "error", format!("After-merge failed: {}", first_line(&err)));
                }
                return Ok(Outcome::AfterMerged { ok: false, output: clip(err.trim(), 2000), log });
            }
        }
    }
    for id in job.ids() {
        job.feed(store, id, "done", "After-merge commands completed");
    }
    Ok(Outcome::AfterMerged { ok: true, output: clip(&outputs.join("\n"), 2000), log })
}

fn apply(
    store: &Store, job: &JobSpec, id: &CardId, revision: &str, outputs: &Outputs, target: &str, live: &mut SlotLive,
) -> Outcome {
    let result = (|| -> Result<String> {
        let dir = store.locked(|writer| writer.action_dir(id, outputs)).context("restoring the approved action")?;
        let path = dir.path().join(APPLY_SCRIPT);
        let cmd = crate::model::ps1(path.to_str().context("non-UTF8 action path")?);
        job.feed(store, id, "phase", format!("applying {APPLY_SCRIPT} at {target}"));
        verify_checkout(job, target)?;
        run_logged(store, job, &repo(job), &cmd, live).map_err(anyhow::Error::msg)
    })();
    let ok = result.is_ok();
    let output = result.unwrap_or_else(|e| format!("{e:#}"));
    if ok {
        job.feed(store, id, "done", format!("Applied {APPLY_SCRIPT} at {target}"));
    } else {
        job.feed(store, id, "error", format!("Applying {APPLY_SCRIPT} failed: {}", first_line(&output)));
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

/// The checked tree may land with a new commit ID. Only a successful gate can
/// publish its complete receipt, including tests carried forward from base.
fn judge(store: &Store, job: &JobSpec, dir: &Path, base: &str, head: &str, live: &mut SlotLive) -> Result<Option<(bool, String)>> {
    let cache = receipt::directory(&repo(job));
    std::fs::create_dir_all(&cache)?;
    let tmp = tempfile::tempdir_in(&cache)?;
    let output = tmp.path().join("receipt");
    for (i, step) in steps(job, base, head).iter().enumerate() {
        let verify = matches!(step.as_slice(), [tool, command, ..] if tool == "wc-dev" && command == "verify");
        let Err(mut report) = logged(store, job, dir, step, live, verify.then_some(&output)) else { continue };
        let checkout = || -> Result<()> {
            git::clean(dir)?;
            git::git(dir, &["checkout", "-q", "--detach", base])?;
            Ok(())
        };
        if verify && output.is_file() {
            let result: Receipt = serde_json::from_slice(&std::fs::read(&output)?)?;
            let tree = git::rev(dir, &format!("{base}^{{tree}}"))?;
            let prior = Receipt::read(&cache, &tree);
            let mut prepared = None;
            let broken = compare(&result, &prior, &mut report, |suite, test| {
                if prepared.is_none() {
                    checkout()?;
                    prepared = Some(prepare(store, job, dir, live).is_ok());
                }
                if prepared == Some(false) { return Ok(None) }
                let command = ["wc-dev", "verify", "--suite", suite, "--", test, "--exact"].map(String::from);
                let probe = tmp.path().join("base");
                if probe.exists() { std::fs::remove_file(&probe)?; }
                if logged(store, job, dir, &command, live, Some(&probe)).is_ok() {
                    return Ok(Some(false));
                }
                let verdict = Receipt::read(tmp.path(), "base");
                Ok(verdict.failed.get(suite).is_some_and(|tests| tests.contains(test)).then_some(true))
            })?;
            return Ok(Some((broken, report)));
        }
        // Non-test steps (including custom policy checks) have only a step verdict.
        if matches!(job.input, Input::Check { .. }) && !verify {
            checkout()?;
            let probe = if i > 0 { prepare(store, job, dir, live) } else { Ok(()) };
            if let Err(on_base) = probe.and_then(|_| run_logged(store, job, dir, step, live)) {
                return Ok(Some((true, on_base)));
            }
        }
        return Ok(Some((false, report)));
    }
    git::verify_tree(dir, head)?;
    if output.is_file() {
        let tree = git::rev(dir, "HEAD^{tree}")?;
        std::fs::rename(output, cache.join(tree))?;
    }
    Ok(None)
}

fn compare(result: &Receipt, base: &Receipt, report: &mut String,
    mut missing: impl FnMut(&str, &str) -> Result<Option<bool>>) -> Result<bool> {
    let mut broken = result.checks.is_empty() && !result.failed.is_empty();
    for (suite, names) in &result.failed {
        let prior = base.suites.get(suite);
        for test in names {
            let (also_failed, status) = if prior.is_some_and(|s| s.passed.contains_key(test)) {
                (false, "passed on base")
            } else if prior.is_some() {
                (false, "absent on base")
            } else {
                match missing(suite, test)? {
                    Some(true) => (true, "also failed on base"),
                    Some(false) => (false, "did not fail on base"),
                    None => (false, "base result unavailable"),
                }
            };
            broken &= also_failed;
            report.push_str(&format!("\n{suite} / {test}: {status}"));
        }
    }
    Ok(broken)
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
    logged(store, job, dir, command, live, None)
}

fn logged(store: &Store, job: &JobSpec, dir: &Path, command: &[String], live: &mut SlotLive, output: Option<&Path>) -> std::result::Result<String, String> {
    let shown = command.join(" ");
    let result = (|| -> Result<(bool, Vec<String>)> {
        let log = |lines: &str| store.locked(|w| w.log(&job.id, lines));
        log(&format!("\n$ {shown}\n"))?;
        let (prog, args) = command.split_first().context("empty command")?;
        let mut cmd = Command::new(resolve(prog, tools(job, dir).as_deref()));
        if let Some(path) = output {
            cmd.env(receipt::OUTPUT, path);
        }
        let temp_dir = store.root.join("tmp");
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
        job.progress(store, live);
        let mut tail: Vec<String> = Vec::new();
        while let Ok(first) = rx.recv() {
            let batch: Vec<_> = std::iter::once(first).chain(rx.try_iter()).collect();
            log(&(batch.join("\n") + "\n"))?;
            for line in batch {
                let t = line.trim_start();
                if ["ok ", "same ", "FAIL ", "blocked "].iter().any(|p| t.starts_with(p)) {
                    live.done = Some(live.done.unwrap_or(0) + 1);
                    live.last_line = clip(t, 120);
                    job.progress(store, live);
                    for id in job.ids() {
                        job.feed(store, id, if t.starts_with("FAIL ") { "error" } else { "check" }, clip(t, 120));
                    }
                }
                tail.push(line);
                if tail.len() > 80 {
                    tail.remove(0);
                }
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

#[test]
fn every_failure_is_compared_by_suite_and_name() -> Result<()> {
    let mut base = Receipt::default();
    base.suites.entry("agent".into()).or_default().passed.insert("existing".into(), None);
    let mut result = Receipt::default();
    result.failed.insert("market".into(), ["existing".into()].into());
    let mut report = String::new();
    assert!(compare(&result, &base, &mut report, |_, _| Ok(Some(true)))?);
    result.failed.insert("agent".into(), ["existing".into(), "new".into()].into());
    assert!(!compare(&result, &base, &mut report, |suite, test| {
        assert_eq!((suite, test), ("market", "existing"));
        Ok(Some(true))
    })?);
    assert!(report.contains("market / existing: also failed on base"));
    assert!(report.contains("agent / existing: passed on base"));
    assert!(report.contains("agent / new: absent on base"));
    Ok(())
}
