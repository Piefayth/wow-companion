//! Resolve and reserve under the store lock. Retire released builds before spawning their successors.
mod cleanup;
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
    collections::BTreeSet,
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    sync::atomic::{AtomicU64, Ordering},
};

/// Reap child handles independently of which reservations remain in the journal.
pub trait Launcher {
    fn launch(&mut self, store: &Store, job: &JobSpec) -> Result<()>;
    fn reap(&mut self) -> Result<()> { Ok(()) }
}

/// Runs each job as `wc-orch exec <job.json>`, independent of this process's lifetime.
pub struct Processes {
    exe: PathBuf,
    children: Vec<Child>,
}

impl Processes {
    pub fn new(exe: PathBuf) -> Self {
        Self { exe, children: Vec::new() }
    }
}

impl Launcher for Processes {
    fn launch(&mut self, store: &Store, job: &JobSpec) -> Result<()> {
        let mut cmd = Command::new(&self.exe);
        cmd.args(["--dir"]).arg(&store.root).arg("exec").arg(store.job_path(&job.id));
        cmd.stdout(Stdio::null()).stderr(Stdio::null());
        let mut child = exec::spawn(store, job, cmd)?;
        drop(child.stdin.take());
        self.children.push(child);
        Ok(())
    }

    fn reap(&mut self) -> Result<()> {
        let mut result = Ok(());
        self.children.retain_mut(|child| match child.try_wait() {
            Ok(status) => status.is_none(),
            Err(e) => {
                result = Err(e.into());
                true
            }
        });
        result
    }
}

/// Everything the runner and the board need about the cards, read once.
pub struct View {
    pub queue: QueueFile,
    pub states: Vec<TaskState>,
    journals: Vec<Vec<Entry>>,
    landing: Option<String>,
}

impl View {
    pub fn read(store: &Store) -> Result<Self> {
        Self::snapshot(store, store.queue()?)
    }

    fn snapshot(store: &Store, queue: QueueFile) -> Result<Self> {
        let (states, journals) = queue.tasks.iter().map(|t| store.snapshot(&t.id)).unzip();
        let landing = store.pending_landing()?.map(|p| p.job);
        Ok(Self { queue, states, journals, landing })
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
        schedule::plan(&self.cards(), &self.queue.policy, paused, hold, self.landing.as_deref())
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
        self.check_landing(id)?;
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
        if let Err(e) = self.write_queue(&view.queue) {
            view.queue.tasks.insert(pos, removed);
            return Err(e);
        }
        if let Some(slot) = view.states.remove(pos).slot {
            self.return_worktree(&slot);
        }
        view.journals.remove(pos);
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
                let id = view.queue.tasks[pos].id.clone();
                if let Err(e) = self.remove(&mut view, pos) {
                    let message = format!("Archive expiry failed for {id}: {e:#}");
                    eprintln!("[wc-orch] {message}");
                    if view.queue.tasks.get(pos).is_some_and(|t| t.id == id)
                        && self.feed_tail(&id, 1).last().is_none_or(|f| f.msg != message)
                    {
                        self.feed(&id, None, "error", message);
                    }
                }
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

#[derive(Default)]
pub struct Runner {
    cleanup: Option<cleanup::Cleanup>,
}

impl Runner {
    pub fn tick(&mut self, store: &Store, launcher: &mut dyn Launcher, probe: impl Fn(&Path) -> Option<crate::os::Hold>) -> Result<()> {
        launcher.reap()?;
        let recovery = store.locked(|w| {
            let Some(p) = w.pending_landing()? else { return Ok(None) };
            Ok((!w.executor_alive(&p.job)?).then_some(p))
        })?;
        let recovered = recovery.map_or(Ok(()), |pending| pending.recover(store));
        let ready = self.cleanup.as_ref().is_none_or(cleanup::Cleanup::ready);
        let (jobs, work) = store.locked(|writer| writer.reserve(ready, probe))?;
        let cleanup = self.cleanup.get_or_insert_with(|| work.recover());
        let cleaned = cleanup.run(store, work);
        // Each reservation already owns its slot. One failed spawn must not strand the others.
        jobs.into_iter().map(|job| launcher.launch(store, &job?)).fold(recovered.and(cleaned), Result::and)
    }
}

impl Writer<'_> {
    fn reserve(&self, ready: bool, probe: impl FnOnce(&Path) -> Option<crate::os::Hold>) -> Result<(Vec<Result<JobSpec>>, cleanup::Work)> {
        sweep_tmp(self, std::time::Duration::from_secs(2 * 3600));
        let mut view = self.sweep_archived(crate::store::now())?;
        let mut jobs = Vec::new();
        let mut seen = BTreeSet::new();
        let mut changed = false;
        for r in view.states.iter().filter_map(TaskState::active_job) {
            if view.landing.as_ref() != Some(&r.job) && seen.insert(&r.job) {
                match self.resolve(r, None) {
                    Ok(resolved) => changed |= resolved,
                    Err(e) => jobs.push(Err(e.context(format!("releasing {}", r.job)))),
                }
            }
        }
        if changed {
            view = View::snapshot(self, view.queue)?;
        }
        let hold = probe(Path::new(&view.queue.policy.pool));
        let pressure = ready && matches!(hold, Some(crate::os::Hold::Pool(_)));
        let reason = hold.map(crate::os::Hold::reason);
        let cards = view.cards();
        let plan = view.plan(self.paused(), reason.as_deref());
        jobs.extend(plan.launches.iter().map(|launch| {
            let batch: Vec<_> = launch.tasks.iter().map(|id| {
                cards.iter().find(|c| &c.task.id == id).expect("scheduled card")
            }).collect();
            let job = describe(self, &view.queue.policy, launch, &batch)?;
            self.publish_job(&job.id, job.kind(), &job.slot, job.ids(), &serde_json::to_vec(&job)?)?;
            Ok(job)
        }));
        Ok((jobs, cleanup::Work::prepare(view, self.releases(), pressure)))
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
    let mut policy = policy.clone();
    let input = match launch.kind {
        JobKind::Work => {
            let (spec, spec_hash, names) = brief();
            let worker = task.worker();
            let resume = resume(state.resumable(worker));
            let resumed = resume.is_some();
            let attachments = paths(state.attachments_for(&names, resumed));
            let prompt = prompts::work(
                task, &spec, state, &policy.base_branch, &attachments,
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
            if revision()?.effects.install_addons {
                policy.after_merge.push(vec!["wc-dev".into(), "install".into()]);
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
    Ok(JobSpec { id: job_id, priority, slot: launch.slot.clone(), input, policy })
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
    let mut runner = Runner::default();
    loop {
        if let Err(e) = runner.tick(store, &mut launcher, crate::os::resource_hold) {
            eprintln!("[wc-orch] {e:#}");
        }
        std::thread::sleep(std::time::Duration::from_secs(2));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn releases_without_linked_checkouts_are_acknowledged() -> Result<()> {
        let root = tempfile::tempdir()?;
        let store = Store::open(root.path().into())?;
        let pool = root.path().join("pool");
        std::fs::create_dir_all(pool.join("slot-2"))?;
        store.edit_queue(|q| {
            q.policy.pool = pool.to_string_lossy().into();
            Ok(())
        })?;
        store.locked(|writer| {
            writer.return_worktree("slot-1");
            writer.return_worktree("slot-2");
            assert_eq!(writer.releases().len(), 2);
            Ok(())
        })?;
        Runner::default().tick(&store, &mut Processes::new(PathBuf::new()), |_| None)?;
        store.locked(|writer| {
            assert!(writer.releases().is_empty());
            Ok(())
        })
    }

    #[test]
    fn idle_tick_reaps_successful_children_without_journal_claims() -> Result<()> {
        let root = tempfile::tempdir()?;
        let store = Store::open(root.path().into())?;
        store.edit_queue(|q| {
            q.policy.pool = root.path().join("pool").to_string_lossy().into();
            Ok(())
        })?;
        let exe = root.path().join("short.cmd");
        std::fs::write(&exe, "@exit /b 0\r\n")?;
        let mut launcher = Processes::new(exe);
        for i in 0..3 {
            let job = JobSpec {
                id: i.to_string(), priority: 0, slot: "after-merge".into(), policy: Policy::default(),
                input: Input::AfterMerge { ids: vec!["done".parse()?], target: String::new() },
            };
            launcher.launch(&store, &job)?;
        }
        for child in &mut launcher.children {
            assert!(child.wait()?.success());
        }
        assert_eq!(launcher.children.len(), 3);
        Runner::default().tick(&store, &mut launcher, |_| None)?;
        assert!(launcher.children.is_empty());
        Ok(())
    }
}
