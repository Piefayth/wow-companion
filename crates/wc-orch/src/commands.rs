//! What the player can do to cards, from the CLI or the board, and what they can see.
use crate::{
    agent::kill_tree,
    exec::JobSpec,
    git,
    machine::{Event, JobKind, Outcome, Produced, Stage, TaskState, WorktreeChanges},
    model::{DEFAULT_WORKER, Gate, PRIORITIES, QueueFile, Roles, Task},
    runner::View,
    schedule,
    store::{self, Attachment, Entry, FeedLine, MAX_ATTACHMENT_BYTES, SlotLive, Store, attachment_mimes},
};
use anyhow::{Context, Result, bail};
use serde::Serialize;
use std::{collections::{BTreeMap, BTreeSet}, path::Path};

/// Reopen or revise a card (decide, base broken, parked, archived, waiting for player OK with
/// feedback, or done with feedback) with a fresh budget. Checked and recorded atomically under `.lock`.
pub fn grant(store: &Store, id: &str, answer: Option<String>) -> Result<()> {
    store.locked(|| {
        let (_, state) = card_of(store, id)?;
        if let Err(why) = state.can_grant(answer.as_deref()) {
            bail!("{id} {why}");
        }
        store.record_holding_lock(id, Event::Granted { answer })
    })
}

/// Record the player's OK for `revision` on a card waiting at the player gate. Checked and
/// recorded atomically under `.lock`.
pub fn approve(store: &Store, id: &str, revision: &str) -> Result<()> {
    let revision = revision.trim();
    if revision.is_empty() {
        bail!("missing revision to approve");
    }
    store.locked(|| {
        let (_, state) = card_of(store, id)?;
        if let Err(why) = state.can_approve(revision) {
            bail!("{id} {why}");
        }
        store.record_holding_lock(id, Event::Approved { revision: revision.to_string() })
    })
}

/// Move a non-running card into the archive drawer; the runner deletes it and its branch once
/// `policy.archive_days` pass unless restored first.
pub fn archive(store: &Store, id: &str) -> Result<()> {
    store.locked(|| {
        let queue = store.queue()?;
        let Some(task) = queue.tasks.iter().find(|t| t.id == id) else {
            bail!("no card {id}");
        };
        let state = store.state(task, &queue.policy)?;
        if state.is_done() {
            bail!("{id} is already done");
        }
        if state.running.is_some() {
            bail!("{id} is running; stop it first");
        }
        let deps = crate::runner::open_dependents(store, &queue, id)?;
        if !deps.is_empty() {
            bail!("cannot archive {id}: waited on by {}", deps.join(", "));
        }
        store.record_holding_lock(id, Event::Archived)
    })
}

/// Permanently remove a non-running card (queue entry, journal, feed, spec, attachments, outputs)
/// and delete its git branch unless it is `base_branch`, shared with another remaining card, or
/// checked out.
pub fn delete(store: &Store, id: &str) -> Result<()> {
    crate::runner::delete(store, id)
}

/// Permanently delete archived cards whose archive timestamp is older than `policy.archive_days`.
pub fn sweep_archived(store: &Store, now_ts: u64) -> Result<Vec<String>> {
    crate::runner::sweep_archived(store, now_ts)
}

/// Park a card. Its running job's whole process tree dies first, and a worker's uncommitted
/// edits are committed to the branch, so the slot is free and nothing is lost when it is reused.
/// The other cards of a killed merge batch are released to their next merge.
/// Under the lock, so the job can neither claim itself nor record a result meanwhile.
pub fn stop(store: &Store, id: &str) -> Result<()> {
    let (task, _) = card_of(store, id)?;
    let queue = store.queue()?;
    let policy = &queue.policy;
    store.locked(|| {
        let mut tokens = 0;
        if let Some(r) = store.state(&task, policy)?.running {
            if let Some(pid) = store.claimed_pid(&r.job) {
                kill_tree(pid);
            }
            if let Some(live) = store.slot_live(&r.slot).filter(|l| l.job == r.job) {
                tokens = live.tokens;
            }
            store.clear_slot_live(&r.slot, &r.job);
            for other in queue.tasks.iter().filter(|t| t.id != id) {
                if store.state(other, policy)?.running.is_some_and(|o| o.job == r.job) {
                    store.record_holding_lock(&other.id, Event::Released { job: r.job.clone() })?;
                }
            }
            let dir = std::path::Path::new(&policy.pool).join(&r.slot);
            if r.kind == JobKind::Work
                && git::git(&dir, &["symbolic-ref", "-q", "--short", "HEAD"]).is_ok_and(|b| b == task.branch_name())
            {
                git::commit_all(&dir, &format!("WIP: {id} (stopped by the player)"))?;
            }
        }
        store.record_holding_lock(id, Event::Stopped { tokens })
    })
}

/// Create a new card and atomically adopt any images staged in `tmp/`.
/// Rolls back moved attachments if writing `queue.toml` fails.
#[allow(clippy::too_many_arguments)]
pub fn enqueue(
    store: &Store,
    title: &str,
    priority: &str,
    notes: Option<String>,
    staged: &[String],
    depends_on: &[String],
    parked: bool,
    player: bool,
) -> Result<String> {
    check_priority(priority)?;
    store.locked(|| {
        let mut q = store.queue()?;
        let mut deps = Vec::new();
        for dep in depends_on {
            let dep = dep.trim();
            check_blocker(store, &q, dep)?;
            if !deps.iter().any(|existing| existing == dep) {
                deps.push(dep.to_string());
            }
        }
        let stem: String = title
            .to_lowercase()
            .chars()
            .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
            .collect::<String>()
            .split('-')
            .filter(|w| !w.is_empty())
            .take(6)
            .collect::<Vec<_>>()
            .join("-");
        let id = (1..).map(|n| if n == 1 { stem.clone() } else { format!("{stem}-{n}") }).find(|c| q.tasks.iter().all(|t| &t.id != c)).unwrap_or_default();
        // Move staged attachments while holding `.lock` before `queue.toml` is updated, so the
        // runner can never launch the new card before its images are on disk.
        let committed = store.commit_staged_holding_lock(&id, staged)?;
        let roles = q.policy.new_cards.clone();
        q.tasks.push(Task { id: id.clone(), title: title.into(), priority: priority.into(), player, depends_on: deps, notes, roles, ..Default::default() });
        if let Err(e) = store.write_queue_holding_lock(&q) {
            committed.rollback();
            return Err(e);
        }
        if parked {
            // Record `Stopped` while still holding `.lock` so the runner never launches it.
            store.record_holding_lock(&id, Event::Stopped { tokens: 0 })?;
        }
        Ok(id)
    })
}

fn require_open(label: &str, state: &TaskState) -> Result<()> {
    if state.is_done() {
        bail!("{label} is already done");
    }
    if state.stage == Stage::Archived {
        bail!("{label} is archived; restore it first");
    }
    Ok(())
}

/// Whether new blockers may be added to a card right now: open (neither landed nor archived),
/// and neither running nor holding a worktree slot (otherwise it would ignore the blocker or
/// hold a slot hostage waiting on it).
pub fn can_block(state: &TaskState) -> Result<()> {
    require_open("card", state)?;
    if state.running.is_some() || state.holds_slot() {
        bail!("card is in flight; stop it first to add a blocker");
    }
    Ok(())
}

fn check_blocker(store: &Store, queue: &QueueFile, blocker: &str) -> Result<()> {
    let Some(task) = queue.tasks.iter().find(|t| t.id == blocker) else {
        bail!("no card {blocker}");
    };
    require_open(blocker, &store.state(task, &queue.policy)?)
}

fn depends_on_reaches(tasks: &[Task], start: &str, target: &str) -> bool {
    let mut stack = vec![start];
    let mut seen = BTreeSet::new();
    while let Some(cur) = stack.pop() {
        if cur == target {
            return true;
        }
        if !seen.insert(cur) {
            continue;
        }
        if let Some(task) = tasks.iter().find(|t| t.id == cur) {
            stack.extend(task.depends_on.iter().map(String::as_str));
        }
    }
    false
}

fn validate_link(tasks: &[Task], id_pos: usize, id_state: &TaskState, blocker_pos: usize, blocker_state: &TaskState) -> Result<()> {
    let (id, blocker) = (&tasks[id_pos].id, &tasks[blocker_pos].id);
    can_block(id_state)?;
    if id_pos == blocker_pos {
        bail!("{id} cannot block itself");
    }
    require_open(blocker, blocker_state)?;
    if depends_on_reaches(tasks, blocker, id) {
        bail!("cycle: {blocker} already depends on {id}");
    }
    Ok(())
}

/// Make `id` wait for `blocker` to land before proceeding.
pub fn add_blocker(store: &Store, id: &str, blocker: &str) -> Result<()> {
    let blocker = blocker.trim();
    store.locked(|| {
        let mut q = store.queue()?;
        let Some(pos) = q.tasks.iter().position(|t| t.id == id) else {
            bail!("no card {id}");
        };
        let Some(blocker_pos) = q.tasks.iter().position(|t| t.id == blocker) else {
            bail!("no card {blocker}");
        };
        let state = store.state(&q.tasks[pos], &q.policy)?;
        let blocker_state = store.state(&q.tasks[blocker_pos], &q.policy)?;
        validate_link(&q.tasks, pos, &state, blocker_pos, &blocker_state)?;
        if !q.tasks[pos].depends_on.iter().any(|d| d == blocker) {
            q.tasks[pos].depends_on.push(blocker.to_string());
            store.write_queue_holding_lock(&q)?;
        }
        Ok(())
    })
}

/// Remove `blocker` from `id`'s `depends_on`.
pub fn remove_blocker(store: &Store, id: &str, blocker: &str) -> Result<()> {
    let blocker = blocker.trim();
    store.locked(|| {
        let mut q = store.queue()?;
        let Some(pos) = q.tasks.iter().position(|t| t.id == id) else {
            bail!("no card {id}");
        };
        require_open(id, &store.state(&q.tasks[pos], &q.policy)?)?;
        let before = q.tasks[pos].depends_on.len();
        q.tasks[pos].depends_on.retain(|d| d != blocker);
        if q.tasks[pos].depends_on.len() == before {
            bail!("{id} does not depend on {blocker}");
        }
        store.write_queue_holding_lock(&q)
    })
}

/// Stage local image files into `tmp/` for `enqueue`, discarding partial stages on error.
pub fn stage_files(store: &Store, paths: &[std::path::PathBuf]) -> Result<Vec<String>> {
    let mut staged = Vec::with_capacity(paths.len());
    for path in paths {
        let res = read_image_file(path).and_then(|(name, bytes)| store.stage_attachment(&name, &bytes));
        match res {
            Ok(att) => staged.push(att.name),
            Err(e) => {
                for name in &staged {
                    store.discard_staged(name);
                }
                return Err(e);
            }
        }
    }
    Ok(staged)
}

/// Single owner of the "idle and next run reaches the worker" stage rule shared by attachments and
/// brief editing.
fn require_worker_editable(state: &TaskState, action: &str) -> Result<()> {
    if state.running.is_some() {
        bail!("card is running; stop it first to {action}");
    }
    match state.stage {
        Stage::Work
        | Stage::Gate { gate: Gate::Player }
        | Stage::Decide { .. }
        | Stage::Parked
        | Stage::Archived
        | Stage::Done { .. } => Ok(()),
        Stage::Gate { gate: Gate::Checks | Gate::Review } | Stage::Effect { .. } => {
            bail!("card has already finished work; stop it first to {action}")
        }
        Stage::BaseBroken { .. } => {
            bail!("card is waiting for base to be fixed (re-check skips the worker); stop it first to {action}")
        }
    }
}

/// Whether attachments may be added or removed on a card right now: only while idle and guaranteed
/// to reach its worker on its next run (queued, waiting for player OK, decide, parked, archived, or done).
pub fn can_attach(state: &TaskState) -> Result<()> {
    require_worker_editable(state, "change attachments")
}

/// Whether an existing card's brief may be edited right now (`require_worker_editable`).
pub fn can_edit_brief(state: &TaskState) -> Result<()> {
    require_worker_editable(state, "edit its brief")
}

/// Edit an existing card's title and/or brief body (`specs/<id>.md` when the card has a written
/// spec file — also clearing any shadowed `task.notes` in `queue.toml` — otherwise `task.notes`).
/// Passing `None` leaves a field untouched; passing an empty string for `brief` clears it.
/// Rolls back `specs/<id>.md` if persisting `queue.toml` fails.
pub fn edit_brief(store: &Store, id: &str, title: Option<&str>, brief: Option<&str>) -> Result<()> {
    if title.is_none() && brief.is_none() {
        bail!("nothing to update");
    }
    let new_title = match title {
        Some(t) => {
            let t = t.trim();
            if t.is_empty() {
                bail!("title cannot be empty");
            }
            Some(t.to_string())
        }
        None => None,
    };
    let new_brief = brief.map(str::trim);
    store.locked(|| {
        let mut q = store.queue()?;
        let Some(pos) = q.tasks.iter().position(|t| t.id == id) else {
            bail!("no card {id}");
        };
        let state = store.state(&q.tasks[pos], &q.policy)?;
        can_edit_brief(&state)?;
        if let Some(ref t) = new_title {
            q.tasks[pos].title.clone_from(t);
        }
        let mut spec_rollback: Option<Option<Vec<u8>>> = None;
        if let Some(body) = new_brief {
            if store.written_spec(id).is_some() {
                spec_rollback = Some(store.write_or_remove_spec_holding_lock(id, body)?);
                q.tasks[pos].notes = None;
            } else {
                q.tasks[pos].notes = (!body.is_empty()).then(|| body.to_string());
            }
        }
        if let Err(e) = store.write_queue_holding_lock(&q) {
            if let Some(prev) = spec_rollback {
                store.restore_spec_holding_lock(id, prev);
            }
            return Err(e);
        }
        Ok(())
    })
}

/// Read an image file from disk, enforcing the size cap before reading.
fn read_image_file(path: &Path) -> Result<(String, Vec<u8>)> {
    let meta = std::fs::metadata(path).with_context(|| format!("reading {}", path.display()))?;
    if meta.len() > MAX_ATTACHMENT_BYTES as u64 {
        bail!("{} exceeds {} MiB limit", path.display(), MAX_ATTACHMENT_BYTES / (1024 * 1024));
    }
    let bytes = std::fs::read(path).with_context(|| format!("reading {}", path.display()))?;
    let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_else(|| "image".into());
    Ok((name, bytes))
}

/// Attach an image to an existing card whose next run will hand it to the worker.
pub fn attach(store: &Store, id: &str, filename: &str, bytes: &[u8]) -> Result<Attachment> {
    store.locked(|| {
        let (_, state) = card_of(store, id)?;
        can_attach(&state)?;
        Ok(store.add_attachments_holding_lock(id, &[(filename, bytes)])?.pop().unwrap())
    })
}

/// Atomically validate and attach one or more image files from disk to an existing card.
pub fn attach_files(store: &Store, id: &str, paths: &[std::path::PathBuf]) -> Result<Vec<Attachment>> {
    if paths.is_empty() {
        return Ok(Vec::new());
    }
    let loaded: Vec<(String, Vec<u8>)> = paths.iter().map(|p| read_image_file(p)).collect::<Result<_>>()?;
    let refs: Vec<(&str, &[u8])> = loaded.iter().map(|(n, b)| (n.as_str(), b.as_slice())).collect();
    store.locked(|| {
        let (_, state) = card_of(store, id)?;
        can_attach(&state)?;
        store.add_attachments_holding_lock(id, &refs)
    })
}

/// Remove an attachment from an existing card whose next run will hand it to the worker.
pub fn detach(store: &Store, id: &str, name: &str) -> Result<()> {
    store.locked(|| {
        let (_, state) = card_of(store, id)?;
        can_attach(&state)?;
        store.remove_attachment_holding_lock(id, name)
    })
}

pub fn set_priority(store: &Store, id: &str, priority: &str) -> Result<()> {
    check_priority(priority)?;
    store.edit_queue(|q| match q.tasks.iter_mut().find(|t| t.id == id) {
        Some(t) => {
            t.priority = priority.into();
            Ok(())
        }
        None => bail!("no card {id}"),
    })
}

/// Change who works and reviews a card (`Roles::apply`). It holds from the card's next job; a new
/// worker starts a fresh session, since only the worker holding a session can resume it.
pub fn assign(store: &Store, id: &str, change: &Roles) -> Result<()> {
    store.edit_queue(|q| match q.tasks.iter_mut().find(|t| t.id == id) {
        Some(t) => t.roles.apply(change),
        None => bail!("no card {id}"),
    })
}

/// Change who works and reviews the cards the player adds from now on.
pub fn set_defaults(store: &Store, change: &Roles) -> Result<()> {
    store.edit_queue(|q| q.policy.new_cards.apply(change))
}

/// How many worktree slots cards may work in at once (`policy.max_wip`).
pub fn set_slots(store: &Store, slots: usize) -> Result<()> {
    if slots == 0 {
        bail!("slots must be at least 1");
    }
    store.edit_queue(|q| {
        q.policy.max_wip = slots;
        Ok(())
    })
}

fn check_priority(p: &str) -> Result<()> {
    if !PRIORITIES.contains(&p) {
        bail!("priority must be one of {PRIORITIES:?}");
    }
    Ok(())
}

fn card_of(store: &Store, id: &str) -> Result<(Task, TaskState)> {
    let q = store.queue()?;
    let Some(task) = q.tasks.iter().find(|t| t.id == id) else {
        bail!("no card {id}");
    };
    Ok((task.clone(), store.state(task, &q.policy)?))
}

#[derive(Serialize)]
pub struct Status {
    pub base_branch: String,
    pub paused: bool,
    /// Worktree slots cards may work in at once (`set_slots`).
    pub slots: usize,
    /// Days archived cards stay before automatic deletion (0 disables).
    pub archive_days: u32,
    /// The agents a card's roles may name, each with the models and efforts it offers (`agent_catalog`).
    pub agents: Vec<Agent>,
    /// The agent working a card that names none.
    pub default_worker: &'static str,
    /// A card's priorities, most urgent first.
    pub priorities: &'static [&'static str],
    /// Accepted attachment MIME types (`store::attachment_mimes`).
    pub attachment_mimes: Vec<&'static str>,
    /// Who works and reviews the cards the player adds.
    pub new_cards: Roles,
    pub hold: Option<String>,
    /// The machine's CPU tickets now; none while no broker runs (nothing is computing).
    pub tickets: Option<Tickets>,
    /// Card IDs valid as `depends_on` blockers when adding a new card.
    pub valid_blockers: Vec<String>,
    pub cards: Vec<CardStatus>,
}

/// An engine of `agent_catalog` as the board offers it.
#[derive(Serialize)]
pub struct Agent {
    pub cli: &'static str,
    pub label: &'static str,
    /// Its models as `(id, label, the efforts it takes)`; `""` is the CLI's own default.
    pub models: Vec<(&'static str, &'static str, &'static [&'static str])>,
    /// The model an unset choice runs.
    pub default_model: &'static str,
    /// The efforts a model outside the catalog takes.
    pub custom_efforts: &'static [&'static str],
    /// The effort a model that takes efforts runs at when none is chosen.
    pub default_effort: Option<&'static str>,
}

pub fn agents() -> Vec<Agent> {
    agent_catalog::catalogs()
        .map(|c| Agent {
            cli: c.cli,
            label: c.label,
            models: c.models.iter().map(|&(id, label)| (id, label, c.efforts(Some(id)))).collect(),
            default_model: c.default_model,
            custom_efforts: c.custom_efforts(),
            default_effort: c.default_effort,
        })
        .collect()
}

#[derive(Serialize)]
pub struct Tickets {
    pub held: u32,
    pub budget: u32,
    pub waiting: usize,
    /// False while memory is short and nothing new starts.
    pub admit: bool,
}

#[derive(Serialize)]
pub struct CardStatus {
    pub task: Task,
    pub state: TaskState,
    /// What this card's current revision produced (all false before any revision completes).
    pub produced: Produced,
    /// Resolved gates for this card's current revision, in fixed cost order.
    pub gates: Vec<Gate>,
    /// Where the card belongs on a board: the one rule every view uses.
    pub column: Column,
    /// When its last lifecycle event happened (0 if it has none).
    pub since: u64,
    /// Why the card is not getting the job it needs, other than unmet blockers (`blocked_by`).
    pub waiting: Option<String>,
    /// Unfinished blockers currently holding this card back (`schedule::unmet_blockers`).
    pub blocked_by: Vec<String>,
    /// Open cards currently held back by this card (inverse of `blocked_by`).
    pub blocks: Vec<String>,
    pub spent: Spent,
    pub live: Option<Live>,
    /// The running job's own latest `said` message, if any.
    pub said: Option<String>,
    /// Number of images attached to the card.
    pub attachments: usize,
}

/// Only the job's progress lives on disk. The board adds the diff to its own response.
#[derive(Serialize)]
pub struct Live {
    #[serde(flatten)]
    pub progress: SlotLive,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub changes: Option<WorktreeChanges>,
}

impl Status {
    /// Inspect independent Work slots concurrently, only for consumers of the file counts.
    pub fn with_worktree_changes(mut self, store: &Store) -> Self {
        std::thread::scope(|scope| {
            for card in &mut self.cards {
                let (Some(r), Some(live)) = (&card.state.running, &mut card.live) else { continue };
                if r.kind == JobKind::Work {
                    scope.spawn(move || {
                        live.changes = worktree_changes(store, &r.job);
                    });
                }
            }
        });
        self
    }
}

/// Read a running Work job's worktree. The launch policy fixes the pool and base even if
/// queue.toml changes mid-turn; a stop or slot reuse during the read invalidates the result.
fn read_worktree<T>(store: &Store, job_id: &str, read: impl FnOnce(&Path, &str) -> Option<T>) -> Option<T> {
    let job = JobSpec::read(&store.job_path(job_id)).ok()?;
    let value = read(&Path::new(&job.policy.pool).join(&job.slot), &job.policy.base_branch)?;
    (store.slot_live(&job.slot)?.job == job_id).then_some(value)
}

fn worktree_changes(store: &Store, job_id: &str) -> Option<WorktreeChanges> {
    read_worktree(store, job_id, |dir, base| git::worktree_changes(dir, base).ok().filter(|c| !c.is_empty()))
}

impl CardStatus {
    /// Plain-text waiting summary for text surfaces (CLI, in-game panel).
    pub fn waiting_text(&self) -> Option<String> {
        self.waiting.clone().or_else(|| {
            (!self.blocked_by.is_empty()).then(|| format!("waiting on {}", self.blocked_by.join(", ")))
        })
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Column {
    /// Waiting on the player: player OK gate, decide, base broken, or parked.
    You,
    /// Never launched (or not since the player reopened it) and not running.
    Queued,
    InFlight,
    Done,
    Archived,
}

/// Seconds per kind and total agent tokens spent by a card's ended jobs, from its journal; a
/// running job is not in it yet.
#[derive(Debug, Default, Serialize)]
pub struct Spent {
    pub work: u64,
    pub check: u64,
    pub review: u64,
    pub merge: u64,
    pub after_merge: u64,
    pub apply: u64,
    pub tokens: u64,
}

impl Spent {
    fn add_secs(&mut self, kind: JobKind, secs: u64) {
        *match kind {
            JobKind::Work => &mut self.work,
            JobKind::Check => &mut self.check,
            JobKind::Review => &mut self.review,
            JobKind::Merge => &mut self.merge,
            JobKind::AfterMerge => &mut self.after_merge,
            JobKind::Apply => &mut self.apply,
        } += secs;
    }

    fn of(journal: &[Entry]) -> Self {
        let mut spent = Self::default();
        for e in journal {
            if let Event::Finished { tokens, .. } | Event::Lost { tokens, .. } | Event::Stopped { tokens } = &e.event {
                spent.tokens = spent.tokens.saturating_add(*tokens);
            }
        }
        for r in runs(journal) {
            if let Some(end) = r.end {
                spent.add_secs(r.kind, end.saturating_sub(r.start));
            }
        }
        spent
    }
}

/// One job's span. `runs` is the only place a job's start, end and outcome are read from the
/// journal: the totals and every view of a card's history come from it.
#[derive(Debug, Serialize)]
pub struct Run {
    pub job: String,
    pub kind: JobKind,
    pub start: u64,
    /// When it ended; `None` while it runs.
    pub end: Option<u64>,
    /// How it ended: `finished`, `lost`, `released` or `stopped`; `None` while it runs.
    pub ended: Option<&'static str>,
    pub outcome: Option<Outcome>,
}

pub fn runs(journal: &[Entry]) -> Vec<Run> {
    fn open<'a>(runs: &'a mut [Run], job: &str) -> Option<&'a mut Run> {
        runs.iter_mut().rev().find(|r| r.end.is_none() && r.job == job)
    }
    let mut runs: Vec<Run> = Vec::new();
    for e in journal {
        let (job, ended, outcome) = match &e.event {
            Event::Launched { job, kind, .. } => {
                runs.push(Run { job: job.clone(), kind: *kind, start: e.ts, end: None, ended: None, outcome: None });
                continue;
            }
            Event::Finished { job, outcome, .. } => (job, "finished", Some(outcome.clone())),
            Event::Lost { job, .. } => (job, "lost", None),
            Event::Released { job } => (job, "released", None),
            // A stop ends every job still running.
            Event::Stopped { .. } => {
                for r in runs.iter_mut().filter(|r| r.end.is_none()) {
                    (r.end, r.ended) = (Some(e.ts), Some("stopped"));
                }
                continue;
            }
            Event::Granted { .. } | Event::Approved { .. } | Event::Archived => continue,
        };
        if let Some(r) = open(&mut runs, job) {
            (r.end, r.ended, r.outcome) = (Some(e.ts), Some(ended), outcome);
        }
    }
    runs
}

pub fn column(state: &TaskState) -> Column {
    match state.stage {
        Stage::Gate { gate: Gate::Player } | Stage::Decide { .. } | Stage::BaseBroken { .. } | Stage::Parked => Column::You,
        Stage::Done { .. } => Column::Done,
        Stage::Archived => Column::Archived,
        Stage::Work if state.slot.is_none() && state.running.is_none() => Column::Queued,
        Stage::Work | Stage::Gate { .. } | Stage::Effect { .. } => Column::InFlight,
    }
}

pub fn status(store: &Store, hold: Option<String>) -> Result<Status> {
    let view = View::read(store)?;
    let paused = store.paused();
    let mut plan = view.plan(paused, hold.as_deref());
    let policy = &view.queue.policy;
    let valid_blockers: Vec<String> = view
        .queue
        .tasks
        .iter()
        .zip(&view.states)
        .filter(|(task, state)| require_open(&task.id, state).is_ok())
        .map(|(task, _)| task.id.clone())
        .collect();
    let all_cards = view.cards();
    let blocked_by: Vec<Vec<String>> = all_cards
        .iter()
        .map(|card| schedule::unmet_blockers(card, &all_cards).into_iter().map(String::from).collect())
        .collect();
    let mut blocks: BTreeMap<String, Vec<String>> = BTreeMap::new();
    for (task, deps) in view.queue.tasks.iter().zip(&blocked_by) {
        for dep in deps {
            blocks.entry(dep.clone()).or_default().push(task.id.clone());
        }
    }
    let cards = view
        .queue
        .tasks
        .iter()
        .cloned()
        .zip(view.states)
        .zip(blocked_by)
        .map(|((task, state), blocked_by)| {
            let journal = store.journal(&task.id).unwrap_or_default();
            let produced = state.produced();
            let gates = state.gates(&store::rules(&task, policy));
            let card_blocks = blocks.remove(&task.id).unwrap_or_default();
            CardStatus {
                column: column(&state),
                since: journal.last().map_or(0, |e| e.ts),
                spent: Spent::of(&journal),
                waiting: plan.waiting.remove(&task.id),
                blocked_by,
                blocks: card_blocks,
                live: state.running.as_ref()
                    .and_then(|r| store.slot_live(&r.slot).filter(|l| l.job == r.job))
                    .map(|progress| Live { progress, changes: None }),
                said: state.running.as_ref().and_then(|r| store.latest_said(&task.id, &r.job)),
                attachments: store.attachments(&task.id).len(),
                produced,
                gates,
                task,
                state,
            }
        })
        .collect();
    let tickets = wc_tickets::status(&wc_tickets::pipe_name())
        .ok()
        .map(|t| Tickets { held: t.held, budget: t.budget, waiting: t.waiting, admit: t.admit });
    Ok(Status {
        agents: agents(),
        default_worker: DEFAULT_WORKER,
        priorities: PRIORITIES,
        attachment_mimes: attachment_mimes(),
        new_cards: view.queue.policy.new_cards,
        slots: view.queue.policy.max_wip,
        archive_days: view.queue.policy.archive_days,
        base_branch: view.queue.policy.base_branch,
        paused,
        hold,
        tickets,
        valid_blockers,
        cards,
    })
}

/// Read-only view of the card's commits and diffstat: its branch against base, or the landed
/// commit once the current revision lands (empty before the first commit).
#[derive(Debug, Default, PartialEq, Eq, Serialize)]
pub struct BranchNow {
    /// Non-merge commits ahead of base, newest first: `(short hash, subject)`.
    pub commits: Vec<(String, String)>,
    /// `git diff --stat base...branch` output.
    pub diffstat: String,
}

fn parse_commits(out: String) -> Vec<(String, String)> {
    out.lines().filter_map(|l| l.split_once('\t').map(|(h, s)| (h.to_string(), s.to_string()))).collect()
}

/// Commits and diffstat from `base` to `tip` (empty when either is missing), both resolved once so
/// a commit or base move between the two reads cannot make them disagree.
fn branch_now(repo: &std::path::Path, base: &str, tip: &str) -> BranchNow {
    let pinned = repo.exists().then(|| git::git(repo, &["rev-parse", &format!("{base}^{{commit}}"), &format!("{tip}^{{commit}}")]));
    let Some(Ok(pinned)) = pinned else { return BranchNow::default() };
    let Some((base, tip)) = pinned.split_once('\n') else { return BranchNow::default() };
    let commits = parse_commits(
        git::git(repo, &["log", "--no-merges", "--format=%h\t%s", "-n", "20", &format!("{base}..{tip}")]).unwrap_or_default(),
    );
    let diffstat = git::git(repo, &["diff", "--stat", &format!("{base}...{tip}")]).unwrap_or_default();
    BranchNow { commits, diffstat }
}

fn landed_now(repo: &std::path::Path, commit: &str) -> BranchNow {
    if !repo.exists() || !git::git_ok(repo, &["rev-parse", "--verify", "--quiet", &format!("{commit}^{{commit}}")]) {
        return BranchNow::default();
    }
    let commits = if git::git_ok(repo, &["rev-parse", "--verify", "--quiet", &format!("{commit}^2")]) {
        parse_commits(
            git::git(repo, &["log", "--no-merges", "--format=%h\t%s", "-n", "20", &format!("{commit}^1..{commit}^2")])
                .unwrap_or_default(),
        )
    } else {
        parse_commits(git::git(repo, &["log", "--format=%h\t%s", "-n", "1", commit]).unwrap_or_default())
    };
    let diffstat = if git::git_ok(repo, &["rev-parse", "--verify", "--quiet", &format!("{commit}^1")]) {
        git::git(repo, &["diff", "--stat", &format!("{commit}^1"), commit]).unwrap_or_default()
    } else {
        git::git(repo, &["show", "--stat", "--format=", commit]).unwrap_or_default()
    };
    BranchNow { commits, diffstat }
}

/// One completed Work revision that produced files in `$WC_ORCH_OUTPUTS`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct OutputRevision {
    pub job: String,
    pub ts: u64,
    pub files: Vec<String>,
}

fn output_revisions(journal: &[Entry]) -> Vec<OutputRevision> {
    journal
        .iter()
        .filter_map(|e| match &e.event {
            Event::Finished { job, outcome: Outcome::Revision { outputs, .. }, .. } if !outputs.is_empty() => {
                Some(OutputRevision { job: job.clone(), ts: e.ts, files: outputs.clone() })
            }
            _ => None,
        })
        .collect()
}

/// Everything about one card, for the board's card view.
#[derive(Serialize)]
pub struct CardDetail {
    pub task: Task,
    /// Editable brief body (`specs/<id>.md` when a written spec file exists, otherwise `task.notes`).
    pub brief: String,
    /// Whether this card's brief may be edited right now (`can_edit_brief`).
    pub can_edit_brief: bool,
    pub state: TaskState,
    /// What this card's current revision produced (all false before any revision completes).
    pub produced: Produced,
    /// Resolved gates for this card's current revision, in fixed cost order.
    pub gates: Vec<Gate>,
    pub branch: BranchNow,
    /// Uncommitted edits, per file, in a running Work job's worktree.
    pub uncommitted: Vec<git::FileStat>,
    /// All revisions across the card's history that wrote files in `$WC_ORCH_OUTPUTS`, oldest first.
    pub output_revisions: Vec<OutputRevision>,
    /// Every lifecycle event, oldest first.
    pub journal: Vec<crate::store::Entry>,
    /// Every job's span and outcome, oldest first (`runs`).
    pub runs: Vec<Run>,
    pub feed: Vec<FeedLine>,
    pub attachments: Vec<Attachment>,
    /// Whether attachments may be added or removed right now (`can_attach`).
    pub can_attach: bool,
    /// Whether new blockers may be added to this card right now (`can_block`).
    pub can_block: bool,
    /// Card IDs that may be added as blockers of this card right now.
    pub valid_blockers: Vec<String>,
    /// Card IDs that this card may be added as a blocker of right now.
    pub valid_dependents: Vec<String>,
}

pub fn card(store: &Store, id: &str) -> Result<CardDetail> {
    let view = View::read(store)?;
    let Some(pos) = view.queue.tasks.iter().position(|t| t.id == id) else {
        bail!("no card {id}");
    };
    let task = &view.queue.tasks[pos];
    let state = &view.states[pos];
    let valid_blockers: Vec<String> = view
        .queue
        .tasks
        .iter()
        .enumerate()
        .filter(|&(j, other)| {
            !task.depends_on.iter().any(|d| d == &other.id)
                && validate_link(&view.queue.tasks, pos, state, j, &view.states[j]).is_ok()
        })
        .map(|(_, other)| other.id.clone())
        .collect();
    let valid_dependents: Vec<String> = view
        .queue
        .tasks
        .iter()
        .enumerate()
        .filter(|&(j, other)| {
            !other.depends_on.iter().any(|d| d == id)
                && validate_link(&view.queue.tasks, j, &view.states[j], pos, state).is_ok()
        })
        .map(|(_, other)| other.id.clone())
        .collect();
    let repo = std::path::Path::new(&view.queue.policy.repo);
    // Once the current revision lands, base contains it and only the landed commit still shows it.
    // Otherwise the branch tip is resolved once: the committed list and a running worker's uncommitted
    // files both read against it, and the committed list stands even when the worktree cannot be read.
    let (branch, uncommitted) = match state.current_revision().and_then(|r| r.effects.landed.as_deref()) {
        Some(commit) => (landed_now(repo, commit), Vec::new()),
        None => match git::rev(repo, &format!("refs/heads/{}", task.branch_name())) {
            Err(_) => (BranchNow::default(), Vec::new()),
            Ok(tip) => {
                let uncommitted = state
                    .running
                    .as_ref()
                    .filter(|r| r.kind == JobKind::Work)
                    .and_then(|r| read_worktree(store, &r.job, |dir, _| git::uncommitted_files(dir, &tip).ok()))
                    .unwrap_or_default();
                (branch_now(repo, &view.queue.policy.base_branch, &tip), uncommitted)
            }
        },
    };
    let journal = store.journal(id)?;
    let output_revisions = output_revisions(&journal);
    let produced = state.produced();
    let gates = state.gates(&store::rules(task, &view.queue.policy));
    Ok(CardDetail {
        brief: store.brief(task),
        can_edit_brief: can_edit_brief(state).is_ok(),
        produced,
        gates,
        output_revisions,
        runs: runs(&journal),
        journal,
        feed: store.feed_tail(id, 200),
        attachments: store.attachments(id),
        can_attach: can_attach(state).is_ok(),
        can_block: can_block(state).is_ok(),
        valid_blockers,
        valid_dependents,
        task: task.clone(),
        state: state.clone(),
        branch,
        uncommitted,
    })
}


#[cfg(test)]
mod tests {
    use super::*;
    use crate::machine::Outcome;

    #[test]
    fn spent_sums_each_ended_job_by_its_kind() {
        let at = |ts, event| Entry { ts, event };
        let launched = |job: &str, kind| Event::Launched { job: job.into(), kind, slot: "slot-1".into() };
        let journal = [
            at(10, launched("1", JobKind::Work)),
            at(70, Event::Finished { job: "1".into(), outcome: Outcome::Revision { session: None, head: "h".into(), ahead: 1, diff: Default::default(), summary: String::new(), attachments: vec![], outputs: vec![], plan: None, spec_hash: None }, tokens: 120_000 }),
            at(80, launched("2", JobKind::Check)),
            at(100, Event::Lost { job: "2".into(), tokens: 15_000 }),
            at(105, launched("2b", JobKind::Work)),
            at(125, Event::Stopped { tokens: 30_000 }),
            // Late/unmatched Finished still counts its tokens without adding time.
            at(126, Event::Finished { job: "stale".into(), outcome: Outcome::AgentFailed { session: None, reason: "late".into() }, tokens: 5_000 }),
            at(130, Event::Granted { answer: None }),
            at(140, launched("3", JobKind::Check)),
        ];
        let s = Spent::of(&journal);
        assert_eq!((s.work, s.check, s.review, s.merge, s.after_merge, s.apply, s.tokens), (80, 20, 0, 0, 0, 0, 170_000), "the running check is not in it yet");
        // The views read the same spans: the stopped job ends at the stop, the running one has no end.
        let spans: Vec<_> = runs(&journal).iter().map(|r| (r.job.clone(), r.end, r.ended)).collect();
        assert_eq!(
            spans,
            [
                ("1".into(), Some(70), Some("finished")),
                ("2".into(), Some(100), Some("lost")),
                ("2b".into(), Some(125), Some("stopped")),
                ("3".into(), None, None),
            ]
        );
    }

    #[test]
    fn branch_now_reads_commits_and_diffstat_without_touching_worktree() {
        let root = std::env::temp_dir().join(format!("wc-orch-branch-now-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        std::fs::create_dir_all(&root).unwrap();
        let g = |args: &[&str]| git::git(&root, args).unwrap();
        g(&["init", "-q", "-b", "main"]);
        g(&["config", "user.email", "t@t"]);
        g(&["config", "user.name", "t"]);
        std::fs::write(root.join("a.txt"), "base\n").unwrap();
        g(&["add", "-A"]);
        g(&["commit", "-q", "-m", "base"]);
        assert_eq!(branch_now(&root, "main", "refs/heads/orch/missing"), BranchNow::default());

        g(&["checkout", "-q", "-b", "orch/c1"]);
        std::fs::write(root.join("a.txt"), "base\nchange\n").unwrap();
        g(&["add", "-A"]);
        g(&["commit", "-q", "-m", "First change"]);
        g(&["checkout", "-q", "main"]);
        // Dirty main worktree must not break reading orch/c1.
        std::fs::write(root.join("a.txt"), "uncommitted on main\n").unwrap();

        let b = branch_now(&root, "main", "refs/heads/orch/c1");
        assert_eq!(b.commits.len(), 1);
        assert_eq!(b.commits[0].1, "First change");
        assert!(b.diffstat.contains("a.txt"), "{}", b.diffstat);

        // Once landed and the branch is deleted, landed_now reads the same commits and diffstat from the merge commit.
        g(&["checkout", "--", "a.txt"]);
        g(&["merge", "--no-ff", "-q", "-m", "Merge orch/c1", "orch/c1"]);
        let merged = g(&["rev-parse", "--short", "HEAD"]).trim().to_string();
        g(&["branch", "-d", "orch/c1"]);
        assert_eq!(branch_now(&root, "main", "refs/heads/orch/c1"), BranchNow::default());
        let l = landed_now(&root, &merged);
        assert_eq!(l.commits.len(), 1);
        assert_eq!(l.commits[0].1, "First change");
        assert!(l.diffstat.contains("a.txt"), "{}", l.diffstat);
        assert_eq!(landed_now(&root, "unknown"), BranchNow::default());
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn archive_restore_sweep_and_manual_delete_clean_up_files_and_branches() {
        let root = std::env::temp_dir().join(format!("wc-orch-archive-delete-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        let repo = root.join("repo");
        std::fs::create_dir_all(&repo).unwrap();
        let g = |args: &[&str]| git::git(&repo, args).unwrap();
        g(&["init", "-q", "-b", "main"]);
        g(&["config", "user.email", "t@t"]);
        g(&["config", "user.name", "t"]);
        std::fs::write(repo.join("a.txt"), "base\n").unwrap();
        g(&["add", "-A"]);
        g(&["commit", "-q", "-m", "base"]);
        for br in ["orch/old", "orch/blast", "orch/dep"] {
            g(&["branch", br]);
        }

        let store = Store::open(root.join("orch")).unwrap();
        store
            .edit_queue(|q| {
                q.policy.repo = repo.to_string_lossy().into_owned();
                q.policy.base_branch = "main".into();
                q.policy.archive_days = 14;
                q.tasks.push(Task { id: "old".into(), title: "Old".into(), priority: "P1".into(), ..Default::default() });
                q.tasks.push(Task { id: "blast".into(), title: "Blast".into(), priority: "P1".into(), ..Default::default() });
                q.tasks.push(Task { id: "dep".into(), title: "Dep".into(), priority: "P1".into(), ..Default::default() });
                q.tasks.push(Task {
                    id: "child".into(),
                    title: "Child".into(),
                    priority: "P1".into(),
                    depends_on: vec!["dep".into()],
                    ..Default::default()
                });
                Ok(())
            })
            .unwrap();
        std::fs::write(store.root.join("specs").join("blast.md"), "spec").unwrap();
        store.feed("blast", None, "info", "note");
        let att = attach(&store, "blast", "screen.png", b"\x89PNG\r\n\x1a\nfake").unwrap();
        assert_eq!(card(&store, "blast").unwrap().attachments, vec![att]);
        let old_out = store.prepare_outputs_dir("old", "j1", None).unwrap();
        std::fs::write(old_out.join("report.md"), "old report").unwrap();
        let blast_out = store.prepare_outputs_dir("blast", "j1", None).unwrap();
        std::fs::write(blast_out.join("report.md"), "blast report").unwrap();

        // Dependent card blocks archive & delete of `dep`.
        assert!(archive(&store, "dep").is_err());
        assert!(delete(&store, "dep").is_err());

        // Archive `old`, restore it, then archive it again and sweep past 14 days.
        archive(&store, "old").unwrap();
        assert_eq!(column(&card_of(&store, "old").unwrap().1), Column::Archived);
        grant(&store, "old", None).unwrap();
        assert_eq!(column(&card_of(&store, "old").unwrap().1), Column::Queued);
        archive(&store, "old").unwrap();
        let archived_at = store.journal("old").unwrap().last().unwrap().ts;
        assert!(sweep_archived(&store, archived_at + 13 * 86_400).unwrap().is_empty());
        assert_eq!(sweep_archived(&store, archived_at + 14 * 86_400).unwrap(), vec!["old".to_string()]);
        assert!(!store.outputs_card_dir("old").exists(), "archive sweep removes outputs dir");
        assert!(!git::git_ok(&repo, &["rev-parse", "--verify", "--quiet", "refs/heads/orch/old"]));

        // Manual delete removes queue entry, spec/feed/journal/attachments/outputs, and branch.
        delete(&store, "blast").unwrap();
        assert!(card_of(&store, "blast").is_err());
        assert!(!store.root.join("specs").join("blast.md").exists());
        assert!(!store.root.join("feeds").join("blast.jsonl").exists());
        assert!(!store.attachments_dir("blast").exists());
        assert!(!store.outputs_card_dir("blast").exists(), "manual delete removes outputs dir");
        assert!(!git::git_ok(&repo, &["rev-parse", "--verify", "--quiet", "refs/heads/orch/blast"]));

        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn can_attach_allows_only_idle_stages_whose_next_run_reaches_the_worker() {
        use crate::machine::{EffectKind, Rules, Running};
        let r = Rules { tries: 3, max_batch: 4, has_reviewer: true, player: false };
        let mut s = TaskState::new(&r);
        for ok in [
            Stage::Work,
            Stage::Gate { gate: Gate::Player },
            Stage::Decide { reason: "x".into() },
            Stage::Parked,
            Stage::Archived,
            Stage::Done { landed: Some("c".into()), applied: None },
            Stage::Done { landed: None, applied: None },
        ] {
            s.stage = ok;
            s.running = None;
            assert!(can_attach(&s).is_ok(), "{:?}", s.stage);
        }
        // Running work refuses.
        s.stage = Stage::Work;
        s.running = Some(Running { job: "j1".into(), kind: JobKind::Work, slot: "slot-1".into() });
        assert!(can_attach(&s).is_err());
        s.running = None;
        for blocked in [
            Stage::Gate { gate: Gate::Checks },
            Stage::Gate { gate: Gate::Review },
            Stage::Effect { effect: EffectKind::Merge },
            Stage::Effect { effect: EffectKind::AfterMerge },
            Stage::Effect { effect: EffectKind::Apply },
            Stage::BaseBroken { base: "b".into(), report: "r".into() },
        ] {
            s.stage = blocked;
            assert!(can_attach(&s).is_err(), "{:?}", s.stage);
        }
    }

    #[test]
    fn enqueue_rolls_back_staged_attachments_if_writing_queue_fails() {
        let root = std::env::temp_dir().join(format!("wc-orch-enqueue-rollback-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        let store = Store::open(root.clone()).unwrap();
        let staged = store.stage_attachment("bug.png", b"\x89PNG\r\n\x1a\nfake").unwrap();
        let tmp_blocker = store.root.join(format!("queue.tmp{}", std::process::id()));
        std::fs::create_dir_all(&tmp_blocker).unwrap();
        assert!(enqueue(&store, "Card One", "P1", None, std::slice::from_ref(&staged.name), &[], false, false).is_err());
        assert!(!store.attachments_dir("card-one").exists(), "rolled back attachments dir so next card never inherits orphan files");
        assert!(store.root.join("tmp").join(&staged.name).is_file(), "staged file restored to tmp/");
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn can_block_allows_non_slotted_open_cards_and_refuses_in_flight_archived_and_done() {
        use crate::machine::{EffectKind, Rules, Running};
        let r = Rules { tries: 3, max_batch: 4, has_reviewer: true, player: false };
        let mut s = TaskState::new(&r);
        for ok in [
            Stage::Work,
            Stage::Gate { gate: Gate::Player },
            Stage::Decide { reason: "x".into() },
            Stage::BaseBroken { base: "b".into(), report: "r".into() },
            Stage::Parked,
            Stage::Effect { effect: EffectKind::Merge },
        ] {
            s.stage = ok;
            s.slot = None;
            s.running = None;
            assert!(can_block(&s).is_ok(), "{:?}", s.stage);
        }
        // Holding a worktree slot refuses even when no job is running between stages.
        for slotted in [
            Stage::Work,
            Stage::Gate { gate: Gate::Checks },
            Stage::Gate { gate: Gate::Review },
            Stage::Effect { effect: EffectKind::Merge },
            Stage::Effect { effect: EffectKind::AfterMerge },
            Stage::Effect { effect: EffectKind::Apply },
        ] {
            s.stage = slotted;
            s.slot = Some("slot-1".into());
            s.running = None;
            assert!(can_block(&s).is_err(), "{:?}", s.stage);
        }
        // Running merge refuses.
        s.stage = Stage::Effect { effect: EffectKind::Merge };
        s.slot = None;
        s.running = Some(Running { job: "m1".into(), kind: JobKind::Merge, slot: "merge".into() });
        assert!(can_block(&s).is_err());
        // Done and archived refuse.
        s.running = None;
        for frozen in [Stage::Done { landed: Some("c".into()), applied: None }, Stage::Archived] {
            s.stage = frozen;
            assert!(can_block(&s).is_err(), "{:?}", s.stage);
        }
    }

    #[test]
    fn blockers_validate_cycles_stages_and_enqueue_dependencies() {
        use crate::machine::{Judged, Verdict};
        let root = std::env::temp_dir().join(format!("wc-orch-blockers-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        let store = Store::open(root.clone()).unwrap();
        let a = enqueue(&store, "Card A", "P1", None, &[], &[], false, false).unwrap();
        let b = enqueue(&store, "Card B", "P1", None, &[], std::slice::from_ref(&a), false, false).unwrap();
        assert_eq!(store.queue().unwrap().tasks.iter().find(|t| t.id == b).unwrap().depends_on, vec![a.clone()]);

        // Duplicate enqueue deps deduplicate; nonexistent deps fail without committing staged attachments.
        let c = enqueue(&store, "Card C", "P1", None, &[], &[b.clone(), b.clone()], false, false).unwrap();
        assert_eq!(store.queue().unwrap().tasks.iter().find(|t| t.id == c).unwrap().depends_on, vec![b.clone()]);
        let staged = store.stage_attachment("shot.png", b"\x89PNG\r\n\x1a\nfake").unwrap();
        assert!(enqueue(&store, "Bad Dep", "P1", None, std::slice::from_ref(&staged.name), &["nope".into()], false, false).is_err());
        assert!(store.root.join("tmp").join(&staged.name).is_file(), "invalid dep never consumes staged file");

        // Self-block, direct cycle, and transitive cycle are rejected.
        assert!(add_blocker(&store, &a, &a).is_err());
        assert!(add_blocker(&store, &a, &b).is_err());
        assert!(add_blocker(&store, &a, &c).is_err());

        // Adding an already-present blocker is idempotent; removing works and missing fails.
        add_blocker(&store, &c, &b).unwrap();
        assert_eq!(store.queue().unwrap().tasks.iter().find(|t| t.id == c).unwrap().depends_on, vec![b.clone()]);
        remove_blocker(&store, &c, &b).unwrap();
        assert!(store.queue().unwrap().tasks.iter().find(|t| t.id == c).unwrap().depends_on.is_empty());
        assert!(remove_blocker(&store, &c, &b).is_err());

        // Once c no longer depends on b, a can depend on c (no cycle now).
        add_blocker(&store, &a, &c).unwrap();
        assert_eq!(store.queue().unwrap().tasks.iter().find(|t| t.id == a).unwrap().depends_on, vec![c.clone()]);

        // Archived and done cards cannot be added as blockers or edited.
        let arch = enqueue(&store, "Archived Card", "P2", None, &[], &[], false, false).unwrap();
        archive(&store, &arch).unwrap();
        assert!(add_blocker(&store, &c, &arch).is_err());
        assert!(add_blocker(&store, &arch, &c).is_err());

        let done = enqueue(&store, "Done Card", "P2", None, &[], &[], false, false).unwrap();
        store.record(&done, Event::Launched { job: "j1".into(), kind: JobKind::Work, slot: "slot-1".into() }).unwrap();
        store.record(&done, Event::Finished { job: "j1".into(), outcome: Outcome::Revision { session: None, head: "h".into(), ahead: 1, diff: Default::default(), summary: String::new(), attachments: vec![], outputs: vec![], plan: None, spec_hash: None }, tokens: 0 }).unwrap();
        store.record(&done, Event::Launched { job: "j2".into(), kind: JobKind::Check, slot: "slot-1".into() }).unwrap();
        store.record(&done, Event::Finished {
            job: "j2".into(),
            outcome: Outcome::Vote {
                gate: Gate::Checks,
                revision: "j1".into(),
                verdict: Verdict::Pass { judged: Judged { base: "b".into(), head: "h".into() }, summary: String::new(), backlog: vec![] },
                session: None,
                attachments: vec![],
                spec_hash: None,
            },
            tokens: 0,
        }).unwrap();
        store.record(&done, Event::Launched { job: "j3".into(), kind: JobKind::Merge, slot: "merge".into() }).unwrap();
        store.record(&done, Event::Finished { job: "j3".into(), outcome: Outcome::Merged { commit: "abc".into(), after_merge: false }, tokens: 0 }).unwrap();
        assert!(add_blocker(&store, &c, &done).is_err());
        assert!(add_blocker(&store, &done, &c).is_err());

        // In-flight card cannot accept new blockers, but CAN block another card.
        store.record(&c, Event::Launched { job: "jc".into(), kind: JobKind::Work, slot: "slot-1".into() }).unwrap();
        let d = enqueue(&store, "Card D", "P1", None, &[], &[], false, false).unwrap();
        assert!(add_blocker(&store, &c, &d).is_err());
        add_blocker(&store, &d, &c).unwrap();
        assert_eq!(store.queue().unwrap().tasks.iter().find(|t| t.id == d).unwrap().depends_on, vec![c.clone()]);

        // Server-computed valid_blockers / valid_dependents and blocked_by / blocks enforce the exact same rules:
        // open cards are a (depends on c), b (depends on a), c (in flight), d (depends on c).
        let st = status(&store, None).unwrap();
        assert_eq!(st.valid_blockers, vec![a.clone(), b.clone(), c.clone(), d.clone()]);
        fn card_st<'a>(st: &'a Status, id: &str) -> &'a CardStatus {
            st.cards.iter().find(|x| x.task.id == id).unwrap()
        }
        assert_eq!(card_st(&st, &a).blocked_by, vec![c.clone()]);
        assert_eq!(card_st(&st, &a).blocks, vec![b.clone()]);
        assert!(card_st(&st, &a).waiting.is_none(), "blocked cards do not duplicate blockers in waiting");
        assert_eq!(card_st(&st, &a).waiting_text().as_deref(), Some(format!("waiting on {c}").as_str()));
        assert_eq!(card_st(&st, &b).blocked_by, vec![a.clone()]);
        assert!(card_st(&st, &b).blocks.is_empty());
        assert!(card_st(&st, &c).blocked_by.is_empty());
        assert_eq!(card_st(&st, &c).blocks, vec![a.clone(), d.clone()]);
        assert_eq!(card_st(&st, &d).blocked_by, vec![c.clone()]);
        // Pausing sets `waiting` to "paused" without hiding `blocked_by` / `blocks`.
        store.set_paused(true).unwrap();
        let paused_st = status(&store, None).unwrap();
        assert_eq!(card_st(&paused_st, &a).waiting.as_deref(), Some("paused"));
        assert_eq!(card_st(&paused_st, &a).blocked_by, vec![c.clone()]);
        assert_eq!(card_st(&paused_st, &a).blocks, vec![b.clone()]);
        store.set_paused(false).unwrap();
        let det_c = card(&store, &c).unwrap();
        assert!(!det_c.can_block);
        assert!(det_c.valid_blockers.is_empty());
        assert_eq!(det_c.valid_dependents, vec![b.clone()]);
        let det_b = card(&store, &b).unwrap();
        assert!(det_b.can_block);
        assert_eq!(det_b.valid_blockers, vec![c.clone(), d.clone()]);
        assert_eq!(det_b.valid_dependents, vec![d.clone()]);

        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn grant_on_done_card_requires_feedback_and_requeues_it() {
        use crate::machine::{Judged, Verdict};
        let root = std::env::temp_dir().join(format!("wc-orch-reopen-done-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        let store = Store::open(root.clone()).unwrap();
        let id = enqueue(&store, "Fix crash", "P1", None, &[], &[], false, false).unwrap();
        store.record(&id, Event::Launched { job: "j1".into(), kind: JobKind::Work, slot: "slot-1".into() }).unwrap();
        store.record(&id, Event::Finished { job: "j1".into(), outcome: Outcome::Revision { session: None, head: "h".into(), ahead: 1, diff: Default::default(), summary: String::new(), attachments: vec![], outputs: vec![], plan: None, spec_hash: None }, tokens: 0 }).unwrap();
        store.record(&id, Event::Launched { job: "j2".into(), kind: JobKind::Check, slot: "slot-1".into() }).unwrap();
        store.record(&id, Event::Finished {
            job: "j2".into(),
            outcome: Outcome::Vote {
                gate: Gate::Checks,
                revision: "j1".into(),
                verdict: Verdict::Pass { judged: Judged { base: "b".into(), head: "h".into() }, summary: String::new(), backlog: vec![] },
                session: None,
                attachments: vec![],
                spec_hash: None,
            },
            tokens: 0,
        }).unwrap();
        store.record(&id, Event::Launched { job: "j3".into(), kind: JobKind::Merge, slot: "merge".into() }).unwrap();
        store.record(&id, Event::Finished { job: "j3".into(), outcome: Outcome::Merged { commit: "abc1234".into(), after_merge: false }, tokens: 0 }).unwrap();
        assert_eq!(column(&card_of(&store, &id).unwrap().1), Column::Done);

        // Done cards cannot be archived (which would bypass the feedback-required reopen rule).
        assert!(archive(&store, &id).is_err());

        let err = grant(&store, &id, None).unwrap_err();
        assert!(err.to_string().contains("feedback"), "{err}");
        assert!(grant(&store, &id, Some("   ".into())).is_err());

        grant(&store, &id, Some("still crashes when empty".into())).unwrap();
        let (_, st) = card_of(&store, &id).unwrap();
        assert_eq!(st.stage, Stage::Work);
        assert_eq!(column(&st), Column::Queued);
        assert_eq!(st.answers, vec!["still crashes when empty".to_string()]);
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn edit_brief_updates_notes_and_written_spec_rolls_back_and_enforces_stage_rules() {
        use crate::machine::{EffectKind, Rules, Running};
        let root = std::env::temp_dir().join(format!("wc-orch-edit-brief-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        let store = Store::open(root.clone()).unwrap();

        // Enqueued card (no specs/<id>.md): edits task.title and task.notes.
        let id = enqueue(&store, "Old title", "P1", Some("Initial details".into()), &[], &[], false, false).unwrap();
        let det = card(&store, &id).unwrap();
        assert_eq!(det.brief, "Initial details");
        assert!(det.can_edit_brief);

        assert!(edit_brief(&store, &id, None, None).is_err(), "empty edit rejected");
        assert!(edit_brief(&store, &id, Some("   "), None).is_err(), "blank title rejected");
        assert!(edit_brief(&store, "missing", Some("X"), None).is_err());

        edit_brief(&store, &id, Some("  New title  "), None).unwrap();
        let det = card(&store, &id).unwrap();
        assert_eq!(det.task.title, "New title");
        assert_eq!(det.brief, "Initial details");

        edit_brief(&store, &id, None, Some("Line 1\nLine 2")).unwrap();
        let det = card(&store, &id).unwrap();
        assert_eq!(det.task.title, "New title");
        assert_eq!(det.task.notes.as_deref(), Some("Line 1\nLine 2"));
        assert_eq!(det.brief, "Line 1\nLine 2");
        assert!(store.spec(&det.task).contains("Notes: Line 1\nLine 2"));

        edit_brief(&store, &id, None, Some("   ")).unwrap();
        let det = card(&store, &id).unwrap();
        assert_eq!(det.task.notes, None);
        assert_eq!(det.brief, "");

        // Card with a written specs/<id>.md: edits the file, clears any shadowed task.notes on
        // every write, rolls back on queue failure, and removes the file when cleared.
        let spec_id = enqueue(&store, "Written spec card", "P1", Some("stale note".into()), &[], &[], false, false).unwrap();
        std::fs::write(store.spec_path(&spec_id), "# Written spec card\n\nOriginal markdown\n").unwrap();
        let det = card(&store, &spec_id).unwrap();
        assert_eq!(det.brief, "# Written spec card\n\nOriginal markdown");

        edit_brief(&store, &spec_id, Some("Renamed spec card"), Some("# Renamed spec card\n\nUpdated markdown")).unwrap();
        let det = card(&store, &spec_id).unwrap();
        assert_eq!(det.task.title, "Renamed spec card");
        assert_eq!(det.task.notes, None, "writing specs/<id>.md clears shadowed task.notes");
        assert_eq!(det.brief, "# Renamed spec card\n\nUpdated markdown");
        assert_eq!(std::fs::read_to_string(store.spec_path(&spec_id)).unwrap(), "# Renamed spec card\n\nUpdated markdown\n");

        // Queue persistence failure rolls back specs/<id>.md to its prior bytes.
        let tmp_blocker = store.root.join(format!("queue.tmp{}", std::process::id()));
        std::fs::create_dir_all(&tmp_blocker).unwrap();
        assert!(edit_brief(&store, &spec_id, Some("Should fail"), Some("Should roll back")).is_err());
        let _ = std::fs::remove_dir_all(&tmp_blocker);
        assert_eq!(
            std::fs::read_to_string(store.spec_path(&spec_id)).unwrap(),
            "# Renamed spec card\n\nUpdated markdown\n",
            "specs/<id>.md rolled back when queue.toml write failed"
        );
        assert_eq!(card(&store, &spec_id).unwrap().task.title, "Renamed spec card");

        edit_brief(&store, &spec_id, None, Some("")).unwrap();
        assert!(!store.spec_path(&spec_id).exists(), "clearing brief removes specs/<id>.md");
        let det = card(&store, &spec_id).unwrap();
        assert_eq!(det.task.notes, None);
        assert_eq!(det.brief, "");

        // Stage rules match require_worker_editable.
        let r = Rules { tries: 3, max_batch: 4, has_reviewer: true, player: false };
        let mut s = TaskState::new(&r);
        for ok in [
            Stage::Work,
            Stage::Gate { gate: Gate::Player },
            Stage::Decide { reason: "x".into() },
            Stage::Parked,
            Stage::Archived,
            Stage::Done { landed: Some("c".into()), applied: None },
        ] {
            s.stage = ok;
            s.running = None;
            assert!(can_edit_brief(&s).is_ok(), "{:?}", s.stage);
        }
        s.stage = Stage::Work;
        s.running = Some(Running { job: "j1".into(), kind: JobKind::Work, slot: "slot-1".into() });
        assert!(can_edit_brief(&s).is_err());
        s.running = None;
        for blocked in [
            Stage::Gate { gate: Gate::Checks },
            Stage::Gate { gate: Gate::Review },
            Stage::Effect { effect: EffectKind::Merge },
            Stage::Effect { effect: EffectKind::AfterMerge },
            Stage::Effect { effect: EffectKind::Apply },
            Stage::BaseBroken { base: "b".into(), report: "r".into() },
        ] {
            s.stage = blocked;
            assert!(can_edit_brief(&s).is_err(), "{:?}", s.stage);
        }

        let _ = std::fs::remove_dir_all(&root);
    }
}
