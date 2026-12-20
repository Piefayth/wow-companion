//! The one process that drives a directory: it records lost jobs, asks the scheduler what
//! starts, describes each job, records its launch, and hands it to a launcher.
use crate::{
    exec::{self, JobCard, JobSpec},
    git,
    machine::{Event, JobKind, Stage, TaskState},
    model::{CardId, Policy, QueueFile, Task},
    prompts,
    schedule::{self, Card, Plan},
    store::{Entry, Store},
};
use anyhow::{Result, bail};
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
        let (states, journals) = queue.tasks.iter().map(|t| store.snapshot(t, &queue.policy)).unzip();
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
        let st = store.state(other, &queue.policy)?;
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
        let state = store.state(&queue.tasks[pos], &queue.policy)?;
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
        let (state, entries) = store.snapshot(task, &queue.policy);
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
            let (now, _) = store.snapshot(task, &view.queue.policy);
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
        let job = describe(store, &view, &launch)?;
        std::fs::write(store.job_path(&job.id), serde_json::to_vec_pretty(&job)?)?;
        // All of the job's cards or none, under the lock: a card the player stopped or blocked
        // since the read above takes its batch's launch with it, and `stop` / `add_blocker` see
        // every card or none running.
        let launched = store.locked(|| {
            let now = View::read(store)?;
            let cards = now.cards();
            for id in &launch.tasks {
                let Some(card) = cards.iter().find(|c| &c.task.id == id) else {
                    return Ok(false);
                };
                if card.state.next_job() != Some(launch.kind) || !schedule::unmet_blockers(card, &cards).is_empty() {
                    return Ok(false);
                }
                if let Some(planned_hash) = job.cards.iter().find(|c| &c.id == id).and_then(|c| c.spec_hash.as_deref()) {
                    let cur_spec = store.spec(card.task);
                    if crate::store::spec_hash(&card.task.title, &cur_spec) != planned_hash {
                        return Ok(false);
                    }
                }
            }
            for id in &launch.tasks {
                store.record_holding_lock(id, Event::Launched { job: job.id.clone(), kind: launch.kind, slot: launch.slot.clone() })?;
            }
            Ok(true)
        })?;
        if launched {
            launcher.launch(store, &job)?;
        }
    }
    Ok(())
}

fn describe(store: &Store, view: &View, launch: &schedule::Launch) -> Result<JobSpec> {
    let policy = &view.queue.policy;
    let job_id = new_job_id();
    let cards = launch
        .tasks
        .iter()
        .map(|id| {
            let i = view.queue.tasks.iter().position(|t| &t.id == id).expect("planned cards exist");
            let (task, state): (&Task, &TaskState) = (&view.queue.tasks[i], &view.states[i]);
            let worker = if launch.kind == JobKind::Review { task.roles.reviewer.clone().unwrap_or_default() } else { task.worker().to_string() };
            let resume = match launch.kind {
                JobKind::Work => state.resumable(&worker),
                JobKind::Review => state.review_resumable(&worker),
                JobKind::Check | JobKind::Merge | JobKind::AfterMerge | JobKind::Apply => None,
            }
            .filter(|(_, slot)| *slot == launch.slot)
            .map(|(id, _)| id.to_string());
            let spec = store.spec(task);
            let spec_hash = matches!(launch.kind, JobKind::Work | JobKind::Review)
                .then(|| crate::store::spec_hash(&task.title, &spec));
            let all_attachments: Vec<String> = store.attachments(&task.id).into_iter().map(|a| a.name).collect();
            let att_dir = store.attachments_dir(&task.id);
            let attachments: Vec<PathBuf> = match launch.kind {
                JobKind::Work => state.attachments_for(&all_attachments, resume.is_some()).into_iter().map(|n| att_dir.join(n)).collect(),
                JobKind::Review => state.review_attachments_for(&all_attachments, resume.is_some()).into_iter().map(|n| att_dir.join(n)).collect(),
                JobKind::Check | JobKind::Merge | JobKind::AfterMerge | JobKind::Apply => Vec::new(),
            };
            let outputs_dir = store.outputs_dir(&task.id, &job_id);
            let prompt = match launch.kind {
                JobKind::Work => {
                    let changed = spec_hash.as_deref().is_some_and(|h| state.spec_changed(h, resume.is_some()));
                    prompts::work(task, &spec, state, &policy.base_branch, &policy.checks, &attachments, &outputs_dir, resume.is_some(), changed)
                }
                JobKind::Review => {
                    let changed = spec_hash.as_deref().is_some_and(|h| state.review_spec_changed(h, resume.is_some()));
                    prompts::review(task, &spec, state, &attachments, &policy.base_branch, resume.is_some(), changed)
                }
                JobKind::Check | JobKind::Merge | JobKind::AfterMerge | JobKind::Apply => String::new(),
            };
            let seed_outputs_from = (launch.kind == JobKind::Work).then(|| state.last_work_job.clone()).flatten();
            let cur_rev = state.current_revision();
            JobCard {
                id: task.id.clone(),
                title: task.title.clone(),
                branch: task.branch_name(),
                worker,
                model: if launch.kind == JobKind::Review { task.roles.review_model.clone() } else { task.roles.model.clone() },
                effort: if launch.kind == JobKind::Review { task.roles.review_effort.clone() } else { task.roles.effort.clone() },
                prompt,
                resume,
                attachments,
                seed_outputs_from,
                revision_id: cur_rev.map(|r| r.revision.id.clone()),
                judged: state.checks_judged().cloned(),
                apply_script: cur_rev.and_then(|r| r.revision.plan.as_ref()).map(|p| p.script.clone()),
                spec_hash,
            }
        })
        .collect();
    let priority = launch.tasks.iter().filter_map(|id| view.queue.tasks.iter().find(|t| &t.id == id)).map(Task::rank).min().unwrap_or(2);
    Ok(JobSpec { id: job_id, priority, kind: launch.kind, slot: launch.slot.clone(), cards, policy: policy.clone() })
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
