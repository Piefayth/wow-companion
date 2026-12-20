//! The one process that drives a directory: it records lost jobs, asks the scheduler what
//! starts, describes each job, records its launch, and hands it to a launcher.
use crate::{
    exec::{self, Input, JobSpec, Member, Turn, Work},
    git,
    machine::{Event, JobKind, Stage, TaskState},
    model::{CardId, Policy, QueueFile, Task},
    prompts,
    schedule::{self, Card, Plan},
    store::{Entry, Store},
};
use anyhow::{Context, Result, bail};
use std::{
    collections::BTreeMap,
    path::PathBuf,
    process::{Child, Command, Stdio},
    sync::atomic::{AtomicU64, Ordering},
};

/// Starts jobs and says whether one is still running.
pub trait Launcher {
    fn launch(&mut self, store: &Store, job: &JobSpec) -> Result<()>;
    fn alive(&mut self, store: &Store, job: &str) -> bool;
}

/// Runs each job as `wc-orch exec <job.json>`, independent of this process's lifetime.
pub struct Processes {
    pub exe: PathBuf,
    children: BTreeMap<String, Child>,
}

impl Processes {
    pub fn new(exe: PathBuf) -> Self {
        Self { exe, children: BTreeMap::new() }
    }
}

impl Launcher for Processes {
    fn launch(&mut self, store: &Store, job: &JobSpec) -> Result<()> {
        let mut cmd = Command::new(&self.exe);
        cmd.args(["--dir"]).arg(&store.root).arg("exec").arg(store.job_path(&job.id));
        // Every compile, test and check the job starts asks for CPU tickets at its card's priority.
        cmd.env(wc_tickets::PRIORITY_ENV, job.priority.to_string());
        cmd.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null());
        exec::detach(&mut cmd);
        let child = cmd.spawn()?;
        // A runner restarted before the child claims its job still finds it alive.
        std::fs::write(store.pid_path(&job.id), child.id().to_string())?;
        self.children.insert(job.id.clone(), child);
        Ok(())
    }

    fn alive(&mut self, store: &Store, job: &str) -> bool {
        if let Some(child) = self.children.get_mut(job) {
            if matches!(child.try_wait(), Ok(None)) {
                return true;
            }
            self.children.remove(job);
            return false;
        }
        // Launched by an earlier runner: alive while the pid it claimed with is.
        store.claimed_pid(job).is_some_and(crate::os::pid_alive)
    }
}

/// Everything the runner and the board need about the cards, read once.
pub struct View {
    pub queue: QueueFile,
    pub states: Vec<TaskState>,
    journals: Vec<Vec<Entry>>,
}

impl View {
    pub fn read(store: &Store) -> Result<Self> {
        let queue = store.queue()?;
        let (states, journals) = queue.tasks.iter().map(|t| store.snapshot(&t.id)).unzip();
        Ok(Self { queue, states, journals })
    }

    pub(crate) fn into_histories(self) -> (Policy, impl Iterator<Item = (Task, TaskState, Vec<Entry>)>) {
        let histories = self.queue.tasks.into_iter().zip(self.states).zip(self.journals)
            .map(|((task, state), entries)| (task, state, entries));
        (self.queue.policy, histories)
    }

    pub fn cards(&self) -> Vec<Card<'_>> {
        self.queue.tasks.iter().zip(&self.states).map(|(task, state)| Card { task, state }).collect()
    }

    pub fn plan(&self, paused: bool, hold: Option<&str>) -> Plan {
        schedule::plan(&self.cards(), &self.queue.policy, paused, hold)
    }
}

/// Open cards (neither done nor archived) that list `id` in `depends_on`.
pub(crate) fn open_dependents(store: &Store, queue: &QueueFile, id: &CardId) -> Result<Vec<CardId>> {
    let mut waiting = Vec::new();
    for other in &queue.tasks {
        if &other.id == id || !other.depends_on.contains(id) {
            continue;
        }
        let st = store.state(&other.id)?;
        if !matches!(st.stage, Stage::Done { .. } | Stage::Archived) {
            waiting.push(other.id.clone());
        }
    }
    Ok(waiting)
}

/// Permanently remove a non-running card (queue entry, journal, feed, spec, attachments, outputs)
/// and delete its git branch unless it is `base_branch`, shared with another remaining card, or
/// checked out.
pub fn delete(store: &Store, id: &CardId) -> Result<()> {
    store.locked(|| {
        let mut queue = store.queue()?;
        let Some(pos) = queue.tasks.iter().position(|t| &t.id == id) else {
            bail!("no card {id}");
        };
        let state = store.state(id)?;
        if state.running.is_some() {
            bail!("{id} is running; stop it first");
        }
        let deps = open_dependents(store, &queue, id)?;
        if !deps.is_empty() {
            bail!("cannot delete {id}: waited on by {}", deps.join(", "));
        }
        let removed = queue.tasks.remove(pos);
        let branch = removed.branch_name();
        let shared = queue.tasks.iter().any(|t| t.branch_name() == branch);
        store.delete_card_holding_lock(id, &queue)?;
        let repo = std::path::Path::new(&queue.policy.repo);
        if branch != queue.policy.base_branch
            && !shared
            && repo.exists()
            && git::git_ok(repo, &["rev-parse", "--verify", "--quiet", &format!("refs/heads/{branch}")])
        {
            let _ = git::git_ok(repo, &["branch", "-D", &branch]);
        }
        Ok(())
    })
}

/// Delete cards once they have been archived for `policy.archive_days` days.
pub(crate) fn sweep_archived(store: &Store, now_ts: u64) -> Result<Vec<CardId>> {
    let queue = store.queue()?;
    if queue.policy.archive_days == 0 {
        return Ok(Vec::new());
    }
    let cutoff = u64::from(queue.policy.archive_days) * 86_400;
    let mut expired = Vec::new();
    for task in &queue.tasks {
        let (state, entries) = store.snapshot(&task.id);
        if state.stage != Stage::Archived {
            continue;
        }
        let since = entries.last().map_or(0, |e| e.ts);
        if since > 0 && now_ts.saturating_sub(since) >= cutoff {
            expired.push(task.id.clone());
        }
    }
    let mut deleted = Vec::new();
    for id in expired {
        if delete(store, &id).is_ok() {
            deleted.push(id);
        }
    }
    Ok(deleted)
}

/// Remove stale entries inside `store.root/tmp` older than `max_age` without ever removing the
/// `tmp` directory itself (shared daemons like `sccache` keep `TEMP` pointing there).
fn sweep_tmp(store: &Store, max_age: std::time::Duration) {
    let Ok(entries) = std::fs::read_dir(store.root.join("tmp")) else { return };
    for entry in entries.flatten() {
        let stale = entry
            .metadata()
            .and_then(|m| m.modified())
            .ok()
            .and_then(|t| t.elapsed().ok())
            .is_some_and(|age| age >= max_age);
        if stale {
            let path = entry.path();
            if path.is_dir() {
                let _ = std::fs::remove_dir_all(path);
            } else {
                let _ = std::fs::remove_file(path);
            }
        }
    }
}

/// One pass: sweep expired archived cards (when not paused) and stale temp entries, record lost
/// jobs, then launch every job the plan allows.
pub fn tick(store: &Store, launcher: &mut dyn Launcher, hold: Option<&str>) -> Result<()> {
    sweep_tmp(store, std::time::Duration::from_secs(2 * 3600));
    if !store.paused() {
        let _ = sweep_archived(store, crate::store::now());
    }
    let view = View::read(store)?;
    let mut lost = false;
    for (task, state) in view.queue.tasks.iter().zip(&view.states) {
        let Some(r) = state.active_job() else { continue };
        // Under the lock, so a job claiming itself right now is either seen alive or refused,
        // and a result recorded since the read above is not overtaken.
        lost |= store.locked(|| {
            let (now, _) = store.snapshot(&task.id);
            let still = now.active_job().is_some_and(|job| job.job == r.job);
            if still && !launcher.alive(store, &r.job) {
                let tokens = store.slot_live(&r.slot).filter(|l| l.job == r.job).map_or(0, |l| l.tokens);
                store.clear_slot_live(&r.slot, &r.job);
                store.record_holding_lock(&task.id, Event::Lost { job: r.job.clone(), tokens })?;
                return Ok(true);
            }
            Ok(false)
        })?;
    }
    let view = if lost { View::read(store)? } else { view };
    let plan = view.plan(store.paused(), hold);
    for launch in plan.launches {
        let reserved = store.locked(|| {
            let now = View::read(store)?;
            let cards = now.cards();
            let mut batch = Vec::new();
            for id in &launch.tasks {
                let Some(card) = cards.iter().find(|c| &c.task.id == id) else {
                    return Ok(None);
                };
                if card.state.next_job() != Some(launch.kind) || !schedule::unmet_blockers(card, &cards).is_empty() {
                    return Ok(None);
                }
                batch.push(card);
            }
            let job = describe(store, &now.queue.policy, &launch, &batch)?;
            std::fs::write(store.job_path(&job.id), serde_json::to_vec_pretty(&job)?)?;
            for card in batch {
                let id = &card.task.id;
                store.record_holding_lock(id, Event::Launched { job: job.id.clone(), kind: job.kind(), slot: job.slot.clone() })?;
            }
            Ok(Some(job))
        })?;
        if let Some(job) = reserved {
            launcher.launch(store, &job)?;
        }
    }
    Ok(())
}

fn describe(store: &Store, policy: &Policy, launch: &schedule::Launch, cards: &[&Card]) -> Result<JobSpec> {
    let job_id = new_job_id();
    let priority = cards.iter().map(|c| c.task.rank()).min().context("empty launch")?;
    let Card { task, state } = *cards[0];
    let id = task.id.clone();
    let revision = || state.current_revision().context("missing revision");
    let resume = |session: Option<(&str, &str)>| session.filter(|(_, slot)| *slot == launch.slot).map(|(id, _)| id.to_owned());
    let brief = || {
        let spec = store.spec(task);
        let hash = crate::store::spec_hash(&task.title, &spec);
        let names = store.attachments(&id).into_iter().map(|a| a.name).collect::<Vec<_>>();
        (spec, hash, names)
    };
    let paths = |names: Vec<&str>| {
        let dir = store.attachments_dir(&id);
        names.into_iter().map(|n| dir.join(n)).collect::<Vec<_>>()
    };
    let input = match launch.kind {
        JobKind::Work => {
            let (spec, spec_hash, names) = brief();
            let worker = task.worker();
            let resume = resume(state.resumable(worker));
            let resumed = resume.is_some();
            let attachments = paths(state.attachments_for(&names, resumed));
            let prompt = prompts::work(
                task, &spec, state, &policy.base_branch, &policy.checks, &attachments,
                &store.outputs_dir(&id, &job_id), resumed, state.spec_changed(&spec_hash, resumed),
            );
            Input::Work(Work {
                turn: Turn {
                    id, worker: worker.into(), model: task.roles.model.clone(), effort: task.roles.effort.clone(),
                    prompt, resume, attachments, spec_hash,
                },
                branch: task.branch_name(), requirements: task.into(), seed: state.last_work_job.clone(),
            })
        }
        JobKind::Check => {
            let r = revision()?;
            Input::Check { id, revision: r.id.clone(), head: r.revision.head.clone() }
        }
        JobKind::Review => {
            let (spec, spec_hash, names) = brief();
            let reviewer = state.reviewer().context("review requires a reviewer")?;
            let judged = state.checks_judged().context("review requires passing checks")?.clone();
            let resume = resume(state.review_resumable(&reviewer.agent));
            let resumed = resume.is_some();
            let attachments = paths(state.review_attachments_for(&names, resumed));
            let prompt = prompts::review(task, &spec, state, &attachments, &judged.base, resumed, state.review_spec_changed(&spec_hash, resumed));
            Input::Review {
                turn: Turn {
                    id, worker: reviewer.agent.clone(), model: reviewer.model.clone(), effort: reviewer.effort.clone(),
                    prompt, resume, attachments, spec_hash,
                },
                revision: revision()?.id.clone(), judged,
            }
        }
        JobKind::Merge => {
            let members = cards.iter().map(|c| {
                let rev = &c.state.current_revision().context("merge requires a revision")?.revision;
                Ok(Member {
                    id: c.task.id.clone(), title: c.task.title.clone(), branch: rev.branch.clone(), head: rev.head.clone(),
                    judged: c.state.checks_judged().context("merge requires passing checks")?.clone(),
                })
            }).collect::<Result<_>>()?;
            Input::Merge { members }
        }
        JobKind::AfterMerge => {
            let target = state.landing().context("setup requires a landing")?;
            if cards.iter().any(|c| c.state.landing() != Some(target)) {
                bail!("setup batch spans different landings");
            }
            Input::AfterMerge { ids: launch.tasks.clone(), target: target.into() }
        }
        JobKind::Apply => {
            let r = revision()?;
            Input::Apply {
                id, revision: r.id.clone(), outputs: r.revision.outputs.clone(),
                target: match &r.effects.landed {
                    Some(commit) => commit.clone(),
                    None => git::rev(std::path::Path::new(&policy.repo), "HEAD")?,
                },
            }
        }
    };
    Ok(JobSpec { id: job_id, priority, slot: launch.slot.clone(), input, policy: policy.clone() })
}

fn new_job_id() -> String {
    static SEQ: AtomicU64 = AtomicU64::new(0);
    let ms = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_millis());
    format!("{ms:x}-{}-{}", std::process::id(), SEQ.fetch_add(1, Ordering::Relaxed))
}

/// Drive the directory until killed.
pub fn run(store: &Store, exe: PathBuf) -> Result<()> {
    let _lock = store.runner_lock()?;
    let mut launcher = Processes::new(exe);
    loop {
        let step = store.queue().and_then(|q| {
            let hold = crate::os::resource_hold(std::path::Path::new(&q.policy.pool));
            tick(store, &mut launcher, hold.as_deref())
        });
        if let Err(e) = step {
            eprintln!("[wc-orch] {e:#}");
        }
        std::thread::sleep(std::time::Duration::from_secs(2));
    }
}
