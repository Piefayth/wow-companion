//! The one process that drives a directory: it records lost jobs, asks the scheduler what
//! starts, describes each job, records its launch, and hands it to a launcher.
use crate::{
    exec::{self, JobCard, JobSpec},
    machine::{Event, JobKind, TaskState},
    model::{QueueFile, Task},
    prompts,
    schedule::{self, Card, Plan},
    store::Store,
};
use anyhow::Result;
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
}

impl View {
    pub fn read(store: &Store) -> Result<Self> {
        let queue = store.queue()?;
        let states = queue.tasks.iter().map(|t| store.state(t, &queue.policy)).collect::<Result<_>>()?;
        Ok(Self { queue, states })
    }

    pub fn plan(&self, paused: bool, hold: Option<&str>) -> Plan {
        let cards: Vec<Card> = self.queue.tasks.iter().zip(&self.states).map(|(task, state)| Card { task, state }).collect();
        schedule::plan(&cards, &self.queue.policy, paused, hold)
    }
}

/// One pass: lost jobs become `Lost`, then every job the plan allows is launched.
pub fn tick(store: &Store, launcher: &mut dyn Launcher, hold: Option<&str>) -> Result<()> {
    let view = View::read(store)?;
    let mut lost = false;
    for (task, state) in view.queue.tasks.iter().zip(&view.states) {
        let Some(r) = &state.running else { continue };
        // Under the lock, so a job claiming itself right now is either seen alive or refused,
        // and a result recorded since the read above is not overtaken.
        lost |= store.locked(|| {
            let still = store.state(task, &view.queue.policy)?.running.is_some_and(|now| now.job == r.job);
            if still && !launcher.alive(store, &r.job) {
                store.record_holding_lock(&task.id, Event::Lost { job: r.job.clone() })?;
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
        // All of the job's cards or none, under the lock: a card the player stopped since the
        // read above takes its batch's launch with it, and `stop` sees every card or none running.
        let launched = store.locked(|| {
            let tasks: Vec<&Task> = launch.tasks.iter().filter_map(|id| view.queue.tasks.iter().find(|t| &t.id == id)).collect();
            for task in &tasks {
                if store.state(task, &view.queue.policy)?.next_job() != Some(launch.kind) {
                    return Ok(false);
                }
            }
            for task in &tasks {
                store.record_holding_lock(&task.id, Event::Launched { job: job.id.clone(), kind: launch.kind, slot: launch.slot.clone() })?;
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
    let cards = launch
        .tasks
        .iter()
        .map(|id| {
            let i = view.queue.tasks.iter().position(|t| &t.id == id).expect("planned cards exist");
            let (task, state): (&Task, &TaskState) = (&view.queue.tasks[i], &view.states[i]);
            let resume = state.resumable(task.worker()).filter(|(_, slot)| *slot == launch.slot).map(|(id, _)| id.to_string());
            let spec = store.spec(task);
            let prompt = match launch.kind {
                JobKind::Work => prompts::work(task, &spec, state, &policy.base_branch, &policy.checks, resume.is_some()),
                JobKind::Review => prompts::review(task, &spec, &state.answers, &policy.base_branch),
                JobKind::Check | JobKind::Merge => String::new(),
            };
            JobCard {
                id: task.id.clone(),
                title: task.title.clone(),
                branch: task.branch_name(),
                worker: if launch.kind == JobKind::Review { task.roles.reviewer.clone().unwrap_or_default() } else { task.worker().to_string() },
                model: if launch.kind == JobKind::Review { task.roles.review_model.clone() } else { task.roles.model.clone() },
                prompt,
                resume: if launch.kind == JobKind::Work { resume } else { None },
                passed: state.passed.clone(),
            }
        })
        .collect();
    let priority = launch.tasks.iter().filter_map(|id| view.queue.tasks.iter().find(|t| &t.id == id)).map(Task::rank).min().unwrap_or(2);
    Ok(JobSpec { id: new_job_id(), priority, kind: launch.kind, slot: launch.slot.clone(), cards, policy: policy.clone() })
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
        let hold = crate::os::resource_hold(std::path::Path::new(&store.queue()?.policy.pool));
        if let Err(e) = tick(store, &mut launcher, hold.as_deref()) {
            eprintln!("[wc-orch] {e:#}");
        }
        std::thread::sleep(std::time::Duration::from_secs(2));
    }
}
