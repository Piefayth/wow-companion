//! Reserve the current schedule in one transaction, then spawn its jobs outside the store lock.
use crate::{
    exec::{self, Input, JobSpec, Member, Turn, Work},
    git,
    machine::{Event, JobKind, Stage, TaskState},
    model::{CardId, Policy, QueueFile, Task},
    prompts,
    schedule::{self, Card, Plan},
    store::{Entry, Store, Writer},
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
        store.locked(|writer| writer.claim(job, child.id()))?;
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

    pub(crate) fn state(&self, id: &CardId) -> Result<&TaskState> {
        let pos = self.queue.tasks.iter().position(|t| &t.id == id).with_context(|| format!("no card {id}"))?;
        let state = &self.states[pos];
        if let Stage::Broken { reason } = &state.stage {
            bail!("{reason}");
        }
        Ok(state)
    }

    pub(crate) fn open_dependents(&self, id: &CardId) -> Vec<CardId> {
        self.queue.tasks.iter().zip(&self.states)
            .filter(|(task, state)| task.depends_on.contains(id) && !matches!(state.stage, Stage::Done { .. } | Stage::Archived))
            .map(|(task, _)| task.id.clone()).collect()
    }
}

impl Writer<'_> {
    pub(crate) fn delete(&self, id: &CardId) -> Result<()> {
        let mut view = View::read(self)?;
        let pos = view.queue.tasks.iter().position(|t| &t.id == id).with_context(|| format!("no card {id}"))?;
        self.remove(&mut view, pos)
    }

    fn remove(&self, view: &mut View, pos: usize) -> Result<()> {
        let task = &view.queue.tasks[pos];
        let id = &task.id;
        if view.state(id)?.running.is_some() {
            bail!("{id} is running; stop it first");
        }
        let deps = view.open_dependents(id);
        if !deps.is_empty() {
            bail!("cannot delete {id}: waited on by {}", deps.join(", "));
        }
        let branch = task.branch_name();
        let policy = &view.queue.policy;
        let repo = std::path::Path::new(&policy.repo);
        let shared = view.queue.tasks.iter().any(|t| &t.id != id && t.branch_name() == branch);
        if branch != policy.base_branch && !shared && repo.try_exists()? {
            let reference = format!("refs/heads/{branch}");
            let refs = git::git(repo, &["for-each-ref", "--format=%(refname):%(worktreepath)", "--", &reference])?;
            if refs.lines().any(|line| line.strip_suffix(':') == Some(&reference)) {
                git::git(repo, &["branch", "-D", "--", &branch])?;
            }
        }
        let others = view.journals.iter().enumerate().filter(|(i, _)| *i != pos).flat_map(|(_, entries)| entries);
        self.remove_artifacts(id, &view.journals[pos], others)?;
        let removed = view.queue.tasks.remove(pos);
        view.states.remove(pos);
        view.journals.remove(pos);
        self.write_queue(&view.queue)?;
        self.remove_journal(&removed.id)
    }

    /// Only the current archive event can expire. No candidate survives a lock boundary.
    pub(crate) fn sweep_archived(&self, now: u64) -> Result<View> {
        let mut view = View::read(self)?;
        let lifetime = u64::from(view.queue.policy.archive_days) * 86_400;
        if lifetime == 0 || self.paused() {
            return Ok(view);
        }
        for pos in (0..view.states.len()).rev() {
            if view.states[pos].stage == Stage::Archived
                && let Some(archive) = view.journals[pos].iter().rev().find(|e| matches!(e.event, Event::Archived))
                && archive.ts > 0 && now.saturating_sub(archive.ts) >= lifetime
            {
                self.remove(&mut view, pos)?;
            }
        }
        Ok(view)
    }
}

/// Remove stale entries inside `store.root/tmp` older than `max_age` without ever removing the
/// `tmp` directory itself (shared daemons like `sccache` keep `TEMP` pointing there).
fn sweep_tmp(store: &Writer, max_age: std::time::Duration) {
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

pub fn tick(store: &Store, launcher: &mut dyn Launcher, hold: Option<&str>) -> Result<()> {
    let jobs = store.locked(|writer| writer.reserve(launcher, hold))?;
    // Each reservation already owns its slot. One failed spawn must not strand the others.
    jobs.into_iter().map(|job| launcher.launch(store, &job?)).fold(Ok(()), Result::and)
}

impl Writer<'_> {
    fn reserve(&self, launcher: &mut dyn Launcher, hold: Option<&str>) -> Result<Vec<Result<JobSpec>>> {
        sweep_tmp(self, std::time::Duration::from_secs(2 * 3600));
        let mut view = self.sweep_archived(crate::store::now())?;
        for (task, state) in view.queue.tasks.iter().zip(&mut view.states) {
            let Some(r) = state.active_job() else { continue };
            if !launcher.alive(self, &r.job) {
                let tokens = self.slot_live(&r.slot).filter(|l| l.job == r.job).map_or(0, |l| l.tokens);
                self.release(&r.slot, &r.job)?;
                self.record(&task.id, Event::Lost { job: r.job.clone(), tokens })?;
                *state = self.state(&task.id)?;
            }
        }
        let cards = view.cards();
        let plan = schedule::plan(&cards, &view.queue.policy, self.paused(), hold);
        Ok(plan.launches.iter().map(|launch| {
            let batch: Vec<_> = launch.tasks.iter().map(|id| {
                cards.iter().find(|c| &c.task.id == id).expect("scheduled card")
            }).collect();
            let job = describe(self, &view.queue.policy, launch, &batch)?;
            for id in job.ids() {
                self.record(id, Event::Launched { job: job.id.clone(), kind: job.kind(), slot: job.slot.clone() })?;
            }
            crate::atomic_file::write_atomic(&self.job_path(&job.id), &serde_json::to_vec(&job)?)?;
            Ok(job)
        }).collect())
    }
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
