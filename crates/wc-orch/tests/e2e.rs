//! The whole engine against a real git repository: the real runner, scheduler, journal and job
//! executors, with scripted agents and a check that fails while a `BUG` file exists.

#[macro_use]
extern crate wc_tickets;

#[path = "e2e/child.rs"]
mod child;

use std::{
    fs,
    path::{Path, PathBuf},
    sync::{LazyLock, Mutex},
};
use wc_orch::{
    agent::{Agents, Progress, Report, Request},
    commands,
    exec::{self, JobSpec},
    git::git,
    machine::{JobKind, Stage},
    model::{AfterMerge, CardId, Policy, QueueFile, Task},
    runner::{self, Launcher, View},
    store::Store,
};

struct World {
    root: PathBuf,
    repo: PathBuf,
    store: Store,
}

/// One initialized 1-commit git repo per test binary, copied in pure Rust instead of running 6
/// `git.exe` subprocesses for every `world()`.
fn template_repo() -> &'static Path {
    static TEMPLATE: LazyLock<PathBuf> = LazyLock::new(|| {
        let repo = std::env::temp_dir().join(format!("wc-orch-e2e-template-{}", std::process::id()));
        let _ = fs::remove_dir_all(&repo);
        fs::create_dir_all(&repo).unwrap();
        for args in [
            &["init", "-q", "-b", "main"][..],
            &["config", "user.email", "orch@test"],
            &["config", "user.name", "orch"],
            &["config", "core.autocrlf", "false"],
        ] {
            git(&repo, args).unwrap();
        }
        fs::write(repo.join("shared.txt"), "base\n").unwrap();
        git(&repo, &["add", "-A"]).unwrap();
        git(&repo, &["commit", "-q", "-m", "base"]).unwrap();
        repo
    });
    &TEMPLATE
}

fn copy_dir(src: &Path, dst: &Path) {
    fs::create_dir_all(dst).unwrap();
    for entry in fs::read_dir(src).unwrap() {
        let entry = entry.unwrap();
        let to = dst.join(entry.file_name());
        if entry.file_type().unwrap().is_dir() {
            copy_dir(&entry.path(), &to);
        } else {
            fs::copy(entry.path(), to).unwrap();
        }
    }
}

fn world(name: &str, tasks: Vec<Task>, tune: impl FnOnce(&mut Policy)) -> World {
    let root = std::env::temp_dir().join(format!("wc-orch-e2e-{name}-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let repo = root.join("repo");
    copy_dir(template_repo(), &repo);
    let mut policy = Policy {
        max_wip: 2,
        base_branch: "main".into(),
        push: false,
        repo: repo.to_string_lossy().into(),
        pool: root.join("pool").to_string_lossy().into(),
        prepare: vec![],
        tool_dir: String::new(),
        checks: vec![
            ["cmd", "/C", "if exist BUG (exit 1) else (exit 0)"].map(String::from).to_vec(),
            // Passes only once `{base}` has become the resolved base commit.
            ["git", "rev-parse", "--verify", "-q", "{base}"].map(String::from).to_vec(),
        ],
        ..Policy::default()
    };
    tune(&mut policy);
    let store = Store::open(root.join("orch")).unwrap();
    fs::write(root.join("orch/queue.toml"), toml::to_string(&QueueFile { policy, tasks }).unwrap()).unwrap();
    for task in store.queue().unwrap().tasks {
        commands::grant(&store, &task.id, None).unwrap();
    }
    World { root, repo, store }
}

fn card_id(id: &str) -> CardId {
    id.parse().unwrap()
}

fn card(id: &str, prio: &str) -> Task {
    Task { priority: prio.into(), ..Task::new(card_id(id), id) }
}

/// What a scripted agent saw: card, whether it resumed, and the prompt.
type Calls = Mutex<Vec<(String, Option<String>, String)>>;

struct Scripted<F: Fn(&str, &Request, usize) -> Report + Sync> {
    calls: Calls,
    act: F,
}

impl<F: Fn(&str, &Request, usize) -> Report + Sync> Agents for Scripted<F> {
    fn run(&self, req: &Request, _: &mut dyn FnMut(&Progress)) -> anyhow::Result<Report> {
        let id = req.prompt.split('`').nth(1).unwrap_or("resumed").to_string();
        let id = req.resume.map_or(id, |s| s.trim_start_matches("sess-").to_string());
        let mut calls = self.calls.lock().unwrap();
        let n = calls.iter().filter(|c| c.0 == id).count();
        calls.push((id.clone(), req.resume.map(String::from), req.prompt.to_string()));
        drop(calls);
        Ok((self.act)(&id, req, n))
    }
}

fn worked(id: &str) -> Report {
    Report { session: Some(format!("sess-{id}")), last_message: "done".into(), ..Default::default() }
}

fn approve(summary: &str) -> String {
    serde_json::json!({"verdict":"approve","summary":summary,"must_fix":[],"backlog":[]}).to_string()
}

fn must_fix(summary: &str, fix: &str) -> String {
    serde_json::json!({"verdict":"must_fix","summary":summary,"must_fix":[fix],"backlog":[]}).to_string()
}

fn write_commit(dir: &Path, file: &str, body: &str) {
    fs::write(dir.join(file), body).unwrap();
    git(dir, &["add", "-A"]).unwrap();
    git(dir, &["commit", "-q", "-m", file]).unwrap();
}

/// Wait for each executor to exit. The next tick collects its result.
struct Driver<'a> {
    agents: &'a dyn Agents,
    /// Jobs of these kinds die without a result.
    crash: Vec<JobKind>,
    jobs: Vec<(JobKind, Vec<String>)>,
}

impl Launcher for Driver<'_> {
    fn launch(&mut self, store: &Store, job: &JobSpec) -> anyhow::Result<()> {
        self.jobs.push((job.kind(), job.ids().into_iter().map(ToString::to_string).collect()));
        if !self.crash.contains(&job.kind()) {
            child::launch(store, job, self.agents)?;
        }
        Ok(())
    }
}

fn tick(store: &Store, launcher: &mut dyn Launcher) -> anyhow::Result<()> {
    runner::Runner::default().tick(store, launcher, |_| None)
}

/// Hold new launches for one tick to inspect the state between jobs.
fn collect(w: &World, launcher: &mut Driver) -> anyhow::Result<()> {
    runner::Runner::default().tick(&w.store, launcher, |_| Some(wc_orch::os::Hold::Other("inspect completed jobs".into())))
}

/// Tick until a tick starts nothing: every card has landed or waits on something no job can change.
fn settle(w: &World, launcher: &mut Driver) -> View {
    let mut runner = runner::Runner::default();
    for _ in 0..60 {
        let before = launcher.jobs.len();
        runner.tick(&w.store, launcher, |_| None).unwrap();
        if launcher.jobs.len() == before {
            return View::read(&w.store).unwrap();
        }
    }
    panic!("did not settle; jobs: {:?}", launcher.jobs);
}

fn stage<'a>(v: &'a View, id: &str) -> &'a Stage {
    &v.states[v.queue.tasks.iter().position(|t| t.id.as_str() == id).unwrap()].stage
}

/// A worker that, told of a conflict with base, takes base's side and adds its own file.
fn resolve_or(id: &str, req: &Request, n: usize, otherwise: impl FnOnce()) {
    if req.prompt.contains("conflicts in") || req.prompt.contains("Merging your branch") {
        let _ = git(req.dir, &["merge", "-q", "-X", "theirs", "main"]);
        write_commit(req.dir, &format!("{id}.txt"), &format!("resolved in run {n}\n"));
    } else {
        otherwise();
    }
}

#[test]
fn cards_land_through_failed_checks_reviews_dependencies_and_conflicts() {
    let mut a = card("a", "P0");
    a.roles.reviewer = Some("claude".into());
    let mut c = card("c", "P1");
    c.depends_on = vec![card_id("a")];
    // Three slots so `b` and `x` genuinely run in parallel alongside `a` and conflict on shared.txt.
    let w = world("flow", vec![a, card("b", "P1"), c, card("x", "P1")], |p| p.max_wip = 3);
    let reviews = std::sync::atomic::AtomicUsize::new(0);
    let agents = Scripted {
        calls: Mutex::new(Vec::new()),
        act: |id: &str, req: &Request, n: usize| {
            let dir = req.dir;
            if req.prompt.starts_with("You review") {
                // The first review demands a fix; the second approves.
                let first = reviews.fetch_add(1, std::sync::atomic::Ordering::SeqCst) == 0;
                let last_message = if first { must_fix("", "say why") } else { approve("") };
                return Report { last_message, ..Default::default() };
            }
            resolve_or(id, req, n, || match (id, n) {
                // a's first run leaves the bug, which the check reports back into its session.
                ("a", 0) => {
                    write_commit(dir, "a.txt", "a\n");
                    fs::write(dir.join("BUG"), "").unwrap();
                }
                ("a", _) => {
                    let _ = fs::remove_file(dir.join("BUG"));
                    write_commit(dir, "a-why.txt", &format!("run {n}\n"));
                }
                // b lands shared.txt while x is still fixing its first check failure, so x hits
                // a sync conflict when it rechecks against the moved base.
                ("b", 0) => write_commit(dir, "shared.txt", "b\n"),
                ("x", 0) => {
                    write_commit(dir, "shared.txt", "x\n");
                    fs::write(dir.join("BUG"), "").unwrap();
                }
                ("x", 1) => {
                    let _ = fs::remove_file(dir.join("BUG"));
                    write_commit(dir, "x-clean.txt", "clean\n");
                }
                _ => write_commit(dir, &format!("{id}.txt"), &format!("{id} run {n}\n")),
            });
            worked(id)
        },
    };
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);

    for id in ["a", "b", "c", "x"] {
        assert!(matches!(stage(&v, id), Stage::Done { landed: Some(_), .. }), "{id}: {:?}\njobs {:?}", stage(&v, id), l.jobs);
    }
    let files = git(&w.repo, &["ls-files"]).unwrap();
    assert!(files.contains("a.txt") && files.contains("c.txt") && !files.contains("BUG"), "{files}");

    let calls = agents.calls.lock().unwrap();
    let a_runs: Vec<_> = calls.iter().filter(|c| c.0 == "a" && !c.2.starts_with("You review")).collect();
    assert!(a_runs[1].1.as_deref() == Some("sess-a") && a_runs[1].2.contains("The checks failed"), "{a_runs:?}");
    assert!(a_runs.iter().any(|c| c.2.contains("say why")), "the review's fix reached the worker");
    let first_c = l.jobs.iter().position(|j| j.1 == ["c"]).unwrap();
    let a_landed = l.jobs.iter().position(|j| j.0 == JobKind::Merge && j.1.contains(&"a".to_string())).unwrap();
    assert!(first_c > a_landed, "c waited for a");
    assert!(calls.iter().any(|c| c.2.contains("conflicts in")), "the conflict reached its worker");
    // The main checkout followed base, and merged branches are gone.
    assert_eq!(git(&w.repo, &["status", "--porcelain"]).unwrap(), "");
    assert!(!git(&w.repo, &["branch"]).unwrap().contains("orch/a"));
}

#[test]
fn a_batch_that_cannot_merge_splits_and_the_loser_is_told_why() {
    let w = world("batch", vec![card("b", "P1"), card("x", "P1")], |_| {});
    let agents = Scripted {
        calls: Mutex::new(Vec::new()),
        act: |id: &str, req: &Request, n: usize| {
            resolve_or(id, req, n, || write_commit(req.dir, "shared.txt", &format!("{id}\n")));
            worked(id)
        },
    };
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    assert!(v.states.iter().all(|s| matches!(s.stage, Stage::Done { landed: Some(_), .. })), "{:?}", l.jobs);
    let merges: Vec<_> = l.jobs.iter().filter(|j| j.0 == JobKind::Merge).map(|j| j.1.len()).collect();
    assert_eq!(merges, vec![2, 1, 1, 1], "batch, then each alone, then the fixed loser: {:?}", l.jobs);
    let calls = agents.calls.lock().unwrap();
    assert!(calls.iter().any(|c| c.2.contains("Merging your branch onto base failed")));
}

#[test]
fn a_card_that_never_passes_goes_to_the_player_and_their_answer_reaches_the_worker() {
    let w = world("stuck", vec![card("s", "P1")], |p| p.tries = 3);
    let agents = Scripted {
        calls: Mutex::new(Vec::new()),
        act: |id: &str, req: &Request, n: usize| {
            if req.prompt.contains("delete BUG") {
                let _ = fs::remove_file(req.dir.join("BUG"));
                write_commit(req.dir, "fixed.txt", "ok\n");
            } else {
                fs::write(req.dir.join("BUG"), format!("{n}")).unwrap();
            }
            worked(id)
        },
    };
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    let Stage::Decide { reason } = stage(&v, "s") else { panic!("{:?}", stage(&v, "s")) };
    assert!(reason.contains("Checks failed"));
    let work_runs = l.jobs.iter().filter(|j| j.0 == JobKind::Work).count();
    assert_eq!(work_runs, 3, "exactly the budget: {:?}", l.jobs);

    commands::grant(&w.store, &card_id("s"), Some("delete BUG".into())).unwrap();
    let v = settle(&w, &mut l);
    assert!(matches!(stage(&v, "s"), Stage::Done { landed: Some(_), .. }), "{:?}", stage(&v, "s"));
}

#[test]
fn jobs_that_die_cost_tries_and_end_with_the_player() {
    let w = world("crash", vec![card("d", "P1")], |p| p.tries = 3);
    let agents = Scripted { calls: Mutex::new(Vec::new()), act: |id: &str, req: &Request, _| {
        write_commit(req.dir, "d.txt", "d\n");
        worked(id)
    } };
    let mut l = Driver { agents: &agents, crash: vec![JobKind::Check], jobs: vec![] };
    let v = settle(&w, &mut l);
    assert!(matches!(stage(&v, "d"), Stage::Decide { .. }));
    let checks = l.jobs.iter().filter(|j| j.0 == JobKind::Check).count();
    assert_eq!(checks, 3, "{:?}", l.jobs);
    assert_eq!(v.states[0].tally.lost, 3);
}

#[test]
fn stop_parks_and_a_paused_directory_launches_nothing() {
    let w = world("stop", vec![card("p", "P1")], |_| {});
    let agents = Scripted { calls: Mutex::new(Vec::new()), act: |id: &str, _: &Request, _| worked(id) };
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    w.store.locked(|w| w.set_paused(true)).unwrap();
    tick(&w.store, &mut l).unwrap();
    assert!(l.jobs.is_empty());
    let s = commands::status(&w.store, None).unwrap();
    assert_eq!(s.cards[0].waiting.as_deref(), Some("paused"));
    commands::stop(&w.store, &card_id("p")).unwrap();
    w.store.locked(|w| w.set_paused(false)).unwrap();
    let v = settle(&w, &mut l);
    assert_eq!(*stage(&v, "p"), Stage::Parked);
    assert!(l.jobs.is_empty());
    let _ = fs::remove_dir_all(&w.root);
}

/// Fail inside the executor, after checkout and edits but before it can submit a result.
fn interrupt_work(w: &World) -> PathBuf {
    struct Interrupted;
    impl Agents for Interrupted {
        fn run(&self, req: &Request, _: &mut dyn FnMut(&Progress)) -> anyhow::Result<Report> {
            fs::write(req.dir.join("shared.txt"), "tracked")?;
            fs::write(req.dir.join("half-done.txt"), "wip\n")?;
            anyhow::bail!("interrupted after edits")
        }
    }
    let mut launcher = Driver { agents: &Interrupted, crash: vec![], jobs: vec![] };
    let err = tick(&w.store, &mut launcher).unwrap_err();
    assert_eq!(err.to_string(), "interrupted after edits");
    w.root.join("pool/slot-1")
}

#[test]
fn stopping_a_running_worker_keeps_its_edits_and_frees_its_slot() -> anyhow::Result<()> {
    let w = world("stopwork", vec![card("s", "P1")], |_| {});
    let mut runner = runner::Runner::default();
    let agent = Scripted { calls: Mutex::default(), act: |_, _, _| panic!("launch while held") };
    let mut driver = Driver { agents: &agent, crash: vec![], jobs: vec![] };
    let held = |_: &Path| Some(wc_orch::os::Hold::Other("paused".into()));
    runner.tick(&w.store, &mut driver, held)?;
    let dir = interrupt_work(&w);
    let debug = dir.join("target/debug");
    let inc = debug.join("incremental");
    fs::write(dir.join("Cargo.toml"), "[workspace]")?;
    fs::write(dir.join(".gitignore"), "target/\n")?;
    fs::create_dir_all(&inc)?;
    for file in [".cargo-lock", ".cargo-build-lock", ".cargo-artifact-lock"] {
        fs::write(debug.join(file), "")?;
    }
    let reader = wc_build_cache::build(&dir)?;
    commands::stop(&w.store, &card_id("s"))?;
    runner.tick(&w.store, &mut driver, held)?;
    assert!(inc.exists());
    drop(runner);
    drop(reader);
    let mut runner = runner::Runner::default();
    runner.tick(&w.store, &mut driver, held)?;
    assert!(debug.exists() && !inc.exists());
    fs::create_dir(&inc)?;
    runner.tick(&w.store, &mut driver, held)?;
    assert!(inc.exists(), "an idle tick is not a second release");
    drop(runner);
    let checkout = wc_build_cache::Checkout::linked(&w.repo, &dir).unwrap();
    assert!(checkout.pending().is_empty());
    // Simulate an interruption after the rename, followed by a fresh build.
    checkout.release(wc_build_cache::Scope::Incremental, &mut Vec::new())?;
    assert_eq!(checkout.pending().len(), 1);
    fs::create_dir(&inc)?;
    runner::Runner::default().tick(&w.store, &mut driver, held)?;
    assert!(checkout.pending().is_empty());
    assert!(inc.exists(), "restart must not retire an unmarked slot");
    let v = View::read(&w.store).unwrap();
    assert_eq!(*stage(&v, "s"), Stage::Parked);
    assert!(!v.states[0].holds_slot());
    assert!(git(&dir, &["branch", "--show-current"]).unwrap().is_empty());
    assert!(git(&w.repo, &["show", "orch/s:half-done.txt"]).is_ok(), "the edit is committed on the branch");
    Ok(())
}

#[test]
fn lost_worker_preserves_both_edits_before_reuse_in_a_different_slot() -> anyhow::Result<()> {
    let w = world("lost-work", vec![card("lost", "P1")], |p| p.tries = 1);
    let id = card_id("lost");
    let agents = Scripted { calls: Mutex::default(), act: |id, req, _| {
        if id == "lost" {
            assert!(req.dir.ends_with("slot-2"));
            assert_eq!(fs::read_to_string(req.dir.join("shared.txt")).unwrap(), "tracked");
            assert_eq!(fs::read_to_string(req.dir.join("half-done.txt")).unwrap(), "wip\n");
        } else {
            assert!(req.dir.ends_with("slot-1"));
            assert!(!req.dir.join("half-done.txt").exists());
        }
        worked(id)
    } };
    let dir = interrupt_work(&w);
    let mut launcher = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let lock = dir.join(git(&dir, &["rev-parse", "--git-path", "index.lock"])?);
    fs::write(&lock, "")?;
    assert!(tick(&w.store, &mut launcher).is_err());
    assert!(w.store.state(&id)?.running.is_some());
    assert_eq!(fs::read_to_string(dir.join("half-done.txt"))?, "wip\n");
    fs::remove_file(lock)?;
    tick(&w.store, &mut launcher)?;
    assert_eq!(w.store.state(&id)?.tally.lost, 1);
    assert!(git(&dir, &["branch", "--show-current"])?.is_empty());
    commands::enqueue(&w.store, "first", "P0", None, &[], &[], false, false)?;
    commands::grant(&w.store, &id, None)?;
    tick(&w.store, &mut launcher)?;
    assert_eq!(agents.calls.lock().unwrap().len(), 2);
    Ok(())
}

#[test]
fn protected_reused_pids_release_jobs_on_stop_and_recovery() -> anyhow::Result<()> {
    let w = world("protected", vec![card("stop", "P1"), card("lost", "P1")], |p| p.tries = 1);
    let agents = Scripted { calls: Mutex::default(), act: |id, _, _| worked(id) };
    let mut launcher = Driver { agents: &agents, crash: vec![JobKind::Work], jobs: vec![] };
    tick(&w.store, &mut launcher)?;
    let mut claims = Vec::new();
    for state in View::read(&w.store)?.states {
        let path = w.store.pid_path(&state.running.unwrap().job);
        fs::write(&path, r#"{"process":{"pid":4,"created":1},"result":null}"#)?;
        claims.push(path);
    }
    commands::stop(&w.store, &card_id("stop"))?;
    tick(&w.store, &mut launcher)?;
    let view = View::read(&w.store)?;
    assert_eq!(*stage(&view, "stop"), Stage::Parked);
    assert!(matches!(stage(&view, "lost"), Stage::Decide { .. }));
    assert_eq!(w.store.state(&card_id("lost"))?.tally.lost, 1);
    assert!(view.states.iter().all(|s| !s.holds_slot()));
    assert!(claims.iter().all(|path| !path.exists()));
    Ok(())
}

#[test]
fn failed_stop_keeps_the_claim_and_a_stale_creation_time_spares_the_live_process() -> anyhow::Result<()> {
    let w = world("claim-stop", vec![card("owner", "P1")], |_| {});
    let id = card_id("owner");
    let agents = Scripted { calls: Mutex::default(), act: |id, _, _| worked(id) };
    let mut launcher = Driver { agents: &agents, crash: vec![JobKind::Work], jobs: vec![] };
    tick(&w.store, &mut launcher)?;
    let before = w.store.state(&id)?;
    let job = &before.active_job().unwrap().job;
    let path = w.store.pid_path(job);
    fs::write(&path, r#"{"process":null,"result":null}"#)?;
    assert!(commands::stop(&w.store, &id).is_err());
    assert!(tick(&w.store, &mut launcher).is_err());
    assert_eq!(w.store.state(&id)?, before);
    let mut claim = serde_json::json!({"process": wc_orch::os::Process::current()?, "result": null});
    fs::write(&path, claim.to_string())?;
    assert!(commands::stop(&w.store, &id).is_err());
    tick(&w.store, &mut launcher)?;
    assert_eq!(w.store.state(&id)?, before);
    assert!(path.exists());
    claim["process"]["created"] = 0.into();
    fs::write(&path, claim.to_string())?;
    commands::stop(&w.store, &id)?;
    assert_eq!(w.store.state(&id)?.stage, Stage::Parked);
    assert!(!path.exists());
    Ok(())
}

#[test]
fn after_merge_filters_run_once_in_policy_order_for_the_whole_landing() -> anyhow::Result<()> {
    for dir in ["addon", "addon-tools"] {
        let steps = vec![
            AfterMerge::Always(vec!["cmd".into(), "/C".into(), "echo setup>>marker".into()]),
            AfterMerge::WhenChanged {
                run: vec!["cmd".into(), "/C".into(), "echo install>>marker".into()],
                when_changed: vec!["assets/".into(), "addon/".into()],
            },
        ];
        let w = world(&format!("install-{dir}"), vec![card("a", "P1"), card("b", "P1")], |p| {
            p.after_merge.push(steps[0].clone());
        });
        w.store.edit_queue(|queue| {
            queue.policy.after_merge.push(steps[1].clone());
            Ok(())
        })?;
        let agents = Scripted {
            calls: Mutex::default(),
            act: |id, req, _| {
                if id == "a" {
                    fs::create_dir(req.dir.join(dir)).unwrap();
                    write_commit(req.dir, &format!("{dir}/file"), "first");
                } else {
                    write_commit(req.dir, "notes.md", "last");
                }
                worked(id)
            },
        };
        let mut driver = Driver { agents: &agents, crash: vec![], jobs: vec![] };
        for _ in 0..4 { tick(&w.store, &mut driver)?; }
        let running = w.store.state(&card_id("a"))?.running.unwrap();
        assert_eq!(running.kind, JobKind::AfterMerge);
        let job: JobSpec = serde_json::from_slice(&fs::read(w.store.job_path(&running.job))?)?;
        assert_eq!(job.ids(), [&card_id("a"), &card_id("b")]);
        assert_eq!(job.policy.after_merge, steps);
        let exec::Input::AfterMerge { setup, .. } = job.input else { unreachable!() };
        for id in ["a", "b"] {
            assert_eq!(w.store.state(&card_id(id))?.current_revision().unwrap().effects.setup, setup);
        }
        let view = settle(&w, &mut driver);
        assert!(view.states.iter().all(|s| matches!(s.stage, Stage::Done { .. })));
        let marker = fs::read_to_string(w.repo.join("marker"))?;
        let mut expected = vec!["setup"];
        if dir == "addon" { expected.push("install"); }
        assert_eq!(marker.lines().collect::<Vec<_>>(), expected);
        fs::remove_dir_all(&w.root)?;
    }
    Ok(())
}

#[test]
fn stopping_shared_setup_after_a_marker_requires_inspection_for_every_member() -> anyhow::Result<()> {
    use std::{io::Read, net::TcpListener, sync::mpsc, time::Duration};
    let listener = TcpListener::bind("127.0.0.1:0")?;
    let port = listener.local_addr()?.port();
    let test_exe = std::env::current_exe()?.to_string_lossy().into_owned();
    let w = world("stop-setup", vec![card("a", "P1"), card("b", "P1")], |p| {
        p.after_merge = vec![
            AfterMerge::Always(vec!["cmd".into(), "/C".into(), format!("echo {port} >>marker")]),
            AfterMerge::Always(vec![test_exe, "--ignored".into(), "--exact".into(), "child::hold_setup".into()]),
        ];
    });
    ready(&w, &["a", "b"]);
    let agents = Scripted { calls: Mutex::default(), act: |id, _, _| worked(id) };
    let mut driver = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    tick(&w.store, &mut driver)?;
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || { let _ = tx.send(listener.accept()); });
    let exe = PathBuf::from(env!("CARGO_BIN_EXE_wc-orch"));
    let mut launcher = runner::Processes::new(exe.clone());
    tick(&w.store, &mut launcher)?;
    let (mut stream, _) = rx.recv_timeout(Duration::from_secs(10))??;
    drop(launcher);
    let mut successor = runner::Processes::new(exe);
    tick(&w.store, &mut successor)?;
    let active = View::read(&w.store)?;
    assert_eq!(active.states[0].active_job().unwrap().kind, JobKind::AfterMerge);
    assert_eq!(active.states[0].running, active.states[1].running);
    commands::stop(&w.store, &card_id("a"))?;
    stream.set_read_timeout(Some(Duration::from_secs(2)))?;
    match stream.read(&mut [0]) {
        Ok(0) => {}
        Err(e) if e.kind() == std::io::ErrorKind::ConnectionReset => {}
        other => panic!("setup command still owns its socket: {other:?}"),
    }
    tick(&w.store, &mut successor)?;
    for card in commands::status(&w.store, None)?.cards {
        assert!(matches!(card.state.stage, Stage::Decide { reason } if reason.contains("Inspect")));
        assert_eq!(card.state.tally.after_merges, 1);
        assert!(card.state.running.is_none());
    }
    let marker = fs::read_to_string(w.repo.join("marker"))?;
    assert_eq!(marker.lines().map(str::trim).collect::<Vec<_>>(), [port.to_string()]);
    fs::remove_dir_all(&w.root)?;
    Ok(())
}

#[test]
fn the_card_view_keeps_a_running_workers_commits_when_its_worktree_is_unreadable() {
    let w = world("unreadable-worktree", vec![card("u", "P1")], |_| {});
    let agents = Scripted { calls: Mutex::new(Vec::new()), act: |id: &str, _: &Request, _| worked(id) };
    // The work job is running but never publishes its slot progress, so its worktree cannot be read.
    let mut l = Driver { agents: &agents, crash: vec![JobKind::Work], jobs: vec![] };
    tick(&w.store, &mut l).unwrap();
    let dir = wc_orch::git::prepare_work(&w.repo, &w.root.join("pool"), "slot-1", "main", "orch/u").unwrap();
    write_commit(&dir, "done.txt", "done\n");
    fs::write(dir.join("half-done.txt"), "wip\n").unwrap();
    assert!(w.store.slot_live("slot-1").is_none());

    let detail = commands::card(&w.store, &card_id("u")).unwrap();
    assert_eq!(detail.branch.commits.iter().map(|(_, s)| s.as_str()).collect::<Vec<_>>(), ["done.txt"]);
    assert!(detail.branch.diffstat.contains("done.txt"), "{}", detail.branch.diffstat);
    assert!(detail.uncommitted.is_empty(), "{:?}", detail.uncommitted);
    let _ = fs::remove_dir_all(&w.root);
}

#[test]
fn a_failed_push_still_lands() {
    let w = world("push", vec![card("p", "P1")], |p| p.push = true);
    let agents = Scripted { calls: Mutex::new(Vec::new()), act: |id: &str, req: &Request, _| {
        write_commit(req.dir, "p.txt", "p\n");
        worked(id)
    } };
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    assert!(matches!(stage(&v, "p"), Stage::Done { landed: Some(_), .. }));
    assert!(w.store.feed_tail(&card_id("p"), 5).iter().any(|f| f.msg.starts_with("Landed but not pushed")));
}

/// A check that fails on base without the card is base's fault: the worker hears nothing and
/// spends no try, the player sees base is broken, and once base is fixed a grant checks the card
/// again without another agent turn.
#[test]
fn a_check_base_fails_by_itself_never_reaches_the_worker() {
    let w = world("base-broken", vec![card("a", "P1")], |_| {});
    write_commit(&w.repo, "BUG", "");
    let agents = Scripted {
        calls: Mutex::new(Vec::new()),
        act: |id: &str, req: &Request, _| {
            write_commit(req.dir, &format!("{id}.txt"), "a\n");
            worked(id)
        },
    };
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    let a = &v.states[0];
    assert!(matches!(&a.stage, Stage::BaseBroken { report, .. } if report.contains("BUG")), "{:?}", a.stage);
    assert_eq!(a.remaining, Policy::default().tries - 1, "only the first work run spent a try");
    assert_eq!(agents.calls.lock().unwrap().len(), 1, "the worker ran once and heard nothing of base's failure");

    git(&w.repo, &["rm", "-q", "BUG"]).unwrap();
    git(&w.repo, &["commit", "-q", "-m", "fix base"]).unwrap();
    commands::grant(&w.store, &card_id("a"), None).unwrap();
    let v = settle(&w, &mut l);
    assert!(matches!(v.states[0].stage, Stage::Done { landed: Some(_), .. }), "{:?}\njobs {:?}", v.states[0].stage, l.jobs);
    assert_eq!(agents.calls.lock().unwrap().len(), 1, "the recheck needed no agent turn");
}

/// A check that dirties the tree and fails is still judged against base; a base that fails some
/// other check does not excuse the card's failure; a base that cannot build its tools is broken.
#[test]
fn the_base_probe_runs_the_failed_step_on_a_clean_tree() {
    let bug = || ["cmd", "/C", "if exist BUG (exit 1) else (exit 0)"].map(String::from).to_vec();
    let has_a = "if exist a.txt (exit 1) else (exit 0)";
    // (name, the BUG step is the tool build, the card's failing step, base has BUG, base broken)
    for (name, tools, second, base_bug, broken) in [
        // The failing step dirties the file the card changed, and fails on base too.
        ("dirty", false, "echo dirty>> shared.txt && exit 1", false, true),
        // The card fails a check that base passes; base fails only another check.
        ("other", false, has_a, true, false),
        // Base cannot even build its tools.
        ("tools", true, has_a, true, true),
    ] {
        let w = world(name, vec![card("a", "P1")], |p| {
            let second = vec!["cmd".to_string(), "/C".into(), second.into()];
            (p.prepare, p.checks) = if tools { (bug(), vec![second]) } else { (vec![], vec![bug(), second]) };
        });
        if base_bug {
            write_commit(&w.repo, "BUG", "");
        }
        let agents = Scripted {
            calls: Mutex::new(Vec::new()),
            act: |id: &str, req: &Request, _| {
                let _ = fs::remove_file(req.dir.join("BUG"));
                fs::write(req.dir.join("shared.txt"), "card\n").unwrap();
                write_commit(req.dir, "a.txt", "a\n");
                worked(id)
            },
        };
        let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
        tick(&w.store, &mut l).unwrap();
        tick(&w.store, &mut l).unwrap();
        collect(&w, &mut l).unwrap();
        let v = View::read(&w.store).unwrap();
        assert_eq!(v.states[0].tally.lost, 0, "{name}: the probe crashed");
        match broken {
            true => assert!(matches!(stage(&v, "a"), Stage::BaseBroken { .. }), "{name}: {:?}", stage(&v, "a")),
            false => assert_eq!(*stage(&v, "a"), Stage::Work, "{name}: base's other failure excused the card"),
        }
        let _ = fs::remove_dir_all(&w.root);
    }
}

/// Bring `ids` to Effect(Merge) on branches of their own.
fn ready(w: &World, ids: &[&str]) {
    use wc_orch::{
        machine::{Event, Judged, Outcome, Verdict},
        model::Gate,
    };
    let queue = w.store.queue().unwrap();
    for (i, id) in ids.iter().enumerate() {
        let task = queue.tasks.iter().find(|t| t.id.as_str() == *id).unwrap();
        let slot = format!("slot-{}", i + 1);
        let dir = wc_orch::git::prepare_work(&w.repo, &w.root.join("pool"), &slot, "main", &format!("orch/{id}")).unwrap();
        write_commit(&dir, &format!("{id}.txt"), "ok\n");
        let head = git(&dir, &["rev-parse", "HEAD"]).unwrap();
        git(&dir, &["checkout", "-q", "--detach"]).unwrap();
        for e in [
            Event::Launched { job: format!("w-{id}"), kind: JobKind::Work, slot: slot.clone() },
            Event::Finished {
                job: format!("w-{id}"),
                outcome: Outcome::Revision(wc_orch::machine::Revision {
                    branch: task.branch_name(), base: git(&w.repo, &["rev-parse", "main"]).unwrap(), requirements: task.into(),
                    session: None,
                    head: head.clone(),
                    ahead: 1,
                    diff: Default::default(),
                    summary: String::new(),
                    attachments: vec![],
                    outputs: Default::default(),
                    plan: None,
                    spec_hash: None,
                }),
                tokens: 0,
            },
            Event::Launched { job: format!("c-{id}"), kind: JobKind::Check, slot },
            Event::Finished {
                job: format!("c-{id}"),
                outcome: Outcome::Vote {
                    gate: Gate::Checks,
                    revision: format!("w-{id}"),
                    verdict: Verdict::Pass {
                        judged: Judged { base: "an older base".into(), head },
                        summary: String::new(),
                        backlog: vec![],
                    },
                    session: None,
                    attachments: vec![],
                    spec_hash: None,
                },
                tokens: 0,
            },
        ] {
            w.store.locked(|w| w.record(&card_id(id), e)).unwrap();
        }
    }
}

#[test]
fn broken_journal_keeps_its_slot_lane_and_main_checkout_until_repaired() -> anyhow::Result<()> {
    use wc_orch::{machine::Event, schedule::MERGE_SLOT};

    let lane = |id| Task { lane: Some("shared".into()), ..card(id, "P1") };
    let w = world("broken", vec![lane("a"), lane("b"), card("c", "P1")], |_| {});
    ready(&w, &["a"]);
    let id = card_id("a");
    w.store.locked(|w| w.record(&id, Event::Launched { job: "m".into(), kind: JobKind::Merge, slot: MERGE_SLOT.into() }))?;
    let path = w.store.journal_path(&id);
    let prefix = fs::read(&path)?;
    let damaged = [prefix.as_slice(), b"\xff"].concat();
    fs::write(&path, &damaged)?;

    let agents = Scripted { calls: Mutex::new(Vec::new()), act: |id: &str, req: &Request, _| {
        assert_eq!(id, "c");
        assert!(req.dir.ends_with("slot-2"));
        write_commit(req.dir, "c.txt", "ok\n");
        worked(id)
    } };
    let mut launcher = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let view = settle(&w, &mut launcher);
    assert!(matches!(stage(&view, "a"), Stage::Broken { .. }));
    assert_eq!(fs::read(&path)?, damaged);
    let waiting = view.plan(false, None).waiting;
    assert_eq!(waiting[&card_id("b")], "lane shared is used by a");
    assert_eq!(waiting[&card_id("c")], "next merge");

    fs::write(path, prefix)?;
    assert_eq!(View::read(&w.store)?.states[0].active_job().unwrap().job, "m");
    Ok(())
}

#[test]
fn stopping_one_card_of_a_merge_batch_costs_the_others_nothing() {
    let w = world("batch-stop", vec![card("a", "P1"), card("b", "P1")], |_| {});
    ready(&w, &["a", "b"]);
    let agents = Scripted { calls: Mutex::new(Vec::new()), act: |id: &str, _: &Request, _| worked(id) };
    // The merge is launched but never reports: it is still running when the player stops `a`.
    let mut l = Driver { agents: &agents, crash: vec![JobKind::Merge], jobs: vec![] };
    let before = View::read(&w.store).unwrap().states[1].remaining;
    tick(&w.store, &mut l).unwrap();
    assert_eq!(l.jobs, vec![(JobKind::Merge, vec!["a".to_string(), "b".to_string()])]);

    commands::stop(&w.store, &card_id("a")).unwrap();
    l.crash.clear();
    let v = settle(&w, &mut l);
    assert_eq!(*stage(&v, "a"), Stage::Parked);
    assert!(matches!(stage(&v, "b"), Stage::Done { landed: Some(_), .. }), "{:?}", stage(&v, "b"));
    assert_eq!((v.states[1].tally.lost, v.states[1].remaining), (0, before));
}

/// The player stops a card while its merge is checking: base never moves.
#[test]
fn a_card_stopped_during_its_merge_never_lands() {
    let w = world("stop-merge", vec![card("a", "P1")], |_| {});
    ready(&w, &["a"]);
    // The merge's check appends the player's stop to the journal, as `stop` would mid-check.
    let stop = w.root.join("stop.jsonl");
    let entry = wc_orch::store::Entry { ts: 1, event: wc_orch::machine::Event::Stopped { tokens: 0 } };
    fs::write(&stop, format!("{}\n", serde_json::to_string(&entry).unwrap())).unwrap();
    let journal = w.store.journal_path(&card_id("a"));
    w.store
        .edit_queue(|q| {
            q.policy.checks = vec![vec!["cmd".into(), "/C".into(), format!("type {} >> {}", stop.display(), journal.display())]];
            Ok(())
        })
        .unwrap();
    let base = git(&w.repo, &["rev-parse", "main"]).unwrap();
    let agents = Scripted { calls: Mutex::new(Vec::new()), act: |id: &str, _: &Request, _| worked(id) };
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    assert_eq!(l.jobs, vec![(JobKind::Merge, vec!["a".to_string()])]);
    assert_eq!(*stage(&v, "a"), Stage::Parked);
    assert_eq!(git(&w.repo, &["rev-parse", "main"]).unwrap(), base, "a stopped card landed");
}

mod writer {
    use super::*;
    use std::os::windows::fs::OpenOptionsExt;
    use wc_orch::{exec::Input, machine::{Event, Outcome}, model::Roles};

    #[test]
    fn failed_expiry_reports_the_card_and_still_reaps_and_launches() -> anyhow::Result<()> {
        let w = world("blocked-expiry", vec![card("old", "P1"), card("other", "P1")], |p| p.archive_days = 1);
        let store = &w.store;
        let (old, other) = (card_id("old"), card_id("other"));
        let agents = Scripted { calls: Mutex::default(), act: |id: &str, _: &Request, _| worked(id) };
        let mut launcher = Driver { agents: &agents, crash: vec![JobKind::Work], jobs: vec![] };
        tick(store, &mut launcher)?;
        let job = store.state(&old)?.running.unwrap().job;
        commands::stop(store, &old)?;
        commands::archive(store, &old)?;
        let mut journal = store.journal(&old)?;
        journal.last_mut().unwrap().ts -= 86_400;
        let lines: String = journal.iter().map(|e| format!("{}\n", serde_json::to_string(e).unwrap())).collect();
        fs::write(store.journal_path(&old), lines)?;
        let log = store.log_path(&job);
        fs::write(&log, "busy")?;
        let busy = fs::OpenOptions::new().read(true).share_mode(1).open(&log)?;
        tick(store, &mut launcher)?;
        assert_eq!(store.state(&old)?.stage, Stage::Archived);
        let failure = &store.feed_tail(&old, 1)[0];
        assert_eq!(failure.kind, "error");
        assert!(failure.msg.contains(&job));
        assert_eq!(store.state(&other)?.tally.lost, 1);
        assert_eq!(launcher.jobs.len(), 3);
        assert_eq!(launcher.jobs.last().unwrap().1, ["other"]);
        drop(busy);
        tick(store, &mut launcher)?;
        assert!(!log.exists());
        assert!(!store.journal_path(&old).exists());
        Ok(())
    }

    #[test]
    fn a_failed_reservation_leaves_both_members_idle_with_their_original_budget() -> anyhow::Result<()> {
        let w = world("blocked-batch", vec![card("a", "P1"), card("b", "P1")], |_| {});
        ready(&w, &["a", "b"]);
        let store = &w.store;
        let agents = Scripted { calls: Mutex::default(), act: |id: &str, _: &Request, _| worked(id) };
        let mut launcher = Driver { agents: &agents, crash: vec![JobKind::Merge], jobs: vec![] };
        let before = View::read(store)?.states;
        let busy = fs::OpenOptions::new().read(true).share_mode(1).open(store.journal_path(&card_id("b")))?;
        assert!(tick(store, &mut launcher).is_err());
        drop(busy);
        assert_eq!(View::read(store)?.states, before);
        let jobs = store.root.join("jobs");
        fs::remove_dir(&jobs)?;
        assert!(tick(store, &mut launcher).is_err());
        assert_eq!(View::read(store)?.states, before);
        assert!(launcher.jobs.is_empty());
        fs::create_dir(jobs)?;
        tick(store, &mut launcher)?;
        assert_eq!(launcher.jobs, [(JobKind::Merge, vec!["a".to_string(), "b".to_string()])]);
        for (now, old) in View::read(store)?.states.iter().zip(before) {
            assert_eq!(now.remaining, old.remaining);
            assert_eq!(now.tally.lost, 0);
        }
        Ok(())
    }

    #[test]
    fn one_failed_spawn_does_not_strand_other_reservations() -> anyhow::Result<()> {
        struct Starts(Vec<String>);
        impl Launcher for Starts {
            fn launch(&mut self, store: &Store, job: &JobSpec) -> anyhow::Result<()> {
                self.0.push(job.ids()[0].to_string());
                if self.0.len() == 1 {
                    let second = store.state(&card_id("b"))?.running.unwrap();
                    assert!(store.job_path(&second.job).is_file());
                    anyhow::bail!("first spawn failed");
                }
                Ok(())
            }
        }
        let w = world("spawn", vec![card("a", "P1"), card("b", "P1")], |_| {});
        let mut starts = Starts(vec![]);
        let error = tick(&w.store, &mut starts).unwrap_err();
        assert_eq!(error.to_string(), "first spawn failed");
        assert_eq!(starts.0, ["a", "b"]);
        Ok(())
    }

    #[test]
    fn reservation_uses_only_the_current_schedule_and_prompt() -> anyhow::Result<()> {
        let w = world("reservation", vec![card("a", "P1")], |_| {});
        let store = &w.store;
        let id = card_id("a");
        let agents = Scripted { calls: Mutex::default(), act: |id: &str, _: &Request, _| worked(id) };
        let mut launcher = Driver { agents: &agents, crash: vec![JobKind::Work], jobs: vec![] };
        let old = View::read(store)?.plan(false, None);
        assert_eq!(old.launches[0].kind, JobKind::Work);
        store.locked(|w| w.set_paused(true))?;
        tick(store, &mut launcher)?;
        assert!(launcher.jobs.is_empty());
        assert_eq!(fs::read_dir(store.root.join("jobs"))?.count(), 0);
        store.locked(|w| w.set_paused(false))?;

        commands::stop(store, &id)?;
        commands::grant(store, &id, Some("fresh answer".into()))?;
        commands::assign(store, &id, &Roles { worker: Some("claude".into()), reviewer: Some("codex".into()), ..Default::default() })?;
        commands::edit_brief(store, &id, None, Some("fresh brief"))?;
        let image = commands::attach(store, &id, "fresh.png", b"\x89PNG\r\n\x1a\nimage")?;
        assert_eq!(View::read(store)?.plan(false, None), old);
        tick(store, &mut launcher)?;
        let job_id = store.state(&id)?.running.unwrap().job;
        let job: JobSpec = serde_json::from_slice(&fs::read(store.job_path(&job_id))?)?;
        let Input::Work(work) = &job.input else { panic!("expected work") };
        assert_eq!(work.turn.worker, "claude");
        assert_eq!(work.requirements.reviewer.as_ref().unwrap().agent, "codex");
        assert_eq!(work.turn.attachments, [store.attachments_dir(&id).join(image.name)]);
        assert!(work.turn.prompt.contains("fresh brief") && work.turn.prompt.contains("fresh answer"));
        assert_eq!(store.state(&id)?.worker_session.told, 0);
        commands::stop(store, &id)?;
        commands::grant(store, &id, Some("one more answer".into()))?;
        child::launch(store, &job, &agents)?;
        assert!(agents.calls.lock().unwrap().is_empty());
        assert_eq!(store.state(&id)?.answers_for(true), ["fresh answer", "one more answer"]);
        Ok(())
    }

    #[test]
    fn interrupted_landing_finishes_only_missing_members_before_retry() -> anyhow::Result<()> {
        let w = world("landing", vec![card("a", "P1"), card("b", "P1")], |p| p.push = true);
        let origin = w.root.join("origin.git");
        git(&w.repo, &["init", "--bare", origin.to_str().unwrap()])?;
        git(&w.repo, &["remote", "add", "origin", origin.to_str().unwrap()])?;
        ready(&w, &["a", "b"]);
        let agents = Scripted { calls: Mutex::default(), act: |id: &str, _: &Request, _| worked(id) };
        let mut launcher = Driver { agents: &agents, crash: vec![JobKind::Merge], jobs: vec![] };
        tick(&w.store, &mut launcher)?;
        let (a, b) = (card_id("a"), card_id("b"));
        let job_id = w.store.state(&a)?.running.unwrap().job;
        let job: JobSpec = serde_json::from_slice(&fs::read(w.store.job_path(&job_id))?)?;
        let second = w.store.journal_path(&b);
        let original = fs::metadata(&second)?.permissions();
        let mut blocked = original.clone();
        blocked.set_readonly(true);
        fs::set_permissions(&second, blocked)?;
        child::launch(&w.store, &job, &agents)?;
        let result = collect(&w, &mut launcher);
        fs::set_permissions(&second, original)?;
        assert!(result.is_err());
        let target = git(&w.repo, &["rev-parse", "main"])?;
        let first = git(&w.repo, &["rev-parse", "main^1"])?;
        assert_eq!(w.store.state(&a)?.landing(), Some(target.as_str()));
        assert_eq!(w.store.state(&b)?.running.unwrap().job, job_id);
        assert!(git(&origin, &["rev-parse", "--verify", "refs/heads/main"]).is_err());
        fs::rename(w.repo.join(".git"), w.root.join("unavailable"))?;
        w.store.locked(|writer| writer.set_paused(true))?;
        assert!(w.store.paused());
        w.store.locked(|writer| writer.set_paused(false))?;
        w.store.edit_queue(|q| { q.policy.push = false; Ok(()) })?;
        let other = commands::enqueue(&w.store, "other", "P1", None, &[], &[], true, false)?;
        commands::grant(&w.store, &other, None)?;
        assert!(commands::stop(&w.store, &a).is_err());
        assert!(commands::delete(&w.store, &a).is_err());
        launcher.crash.push(JobKind::Work);
        assert!(tick(&w.store, &mut launcher).is_err());
        assert_eq!(w.store.state(&b)?.running.unwrap().job, job_id);
        assert_eq!(launcher.jobs.last().unwrap().1, ["other"]);
        commands::stop(&w.store, &other)?;
        fs::rename(w.root.join("unavailable"), w.repo.join(".git"))?;
        commands::delete(&w.store, &other)?;
        write_commit(&w.repo, "later.txt", "later");
        tick(&w.store, &mut launcher)?;
        assert_eq!(launcher.jobs, [
            (JobKind::Merge, vec!["a".to_string(), "b".to_string()]),
            (JobKind::Work, vec!["other".to_string()]),
        ]);
        assert_eq!(git(&origin, &["rev-parse", "refs/heads/main"])?, target);
        for (id, expected) in [(&a, &first), (&b, &target)] {
            let feed = w.store.feed_tail(id, 10);
            assert_eq!(feed.iter().filter(|f| f.msg == format!("Landed on main at {target}")).count(), 1);
            let entries = w.store.journal(id)?;
            let merged: Vec<_> = entries.iter().filter_map(|e| match &e.event {
                Event::Finished { outcome: Outcome::Merged { commit, contribution, .. }, .. } => Some((commit, contribution)),
                _ => None,
            }).collect();
            assert_eq!(merged, [(&target, expected)]);
            assert_eq!(w.store.state(id)?.tally.lost, 0);
            assert!(git(&w.repo, &["rev-parse", "--verify", &format!("refs/heads/orch/{id}")]).is_err());
        }
        assert!(!w.store.root.join("landing.json").exists());
        assert!(!w.store.pid_path(&job_id).exists());
        assert!(w.store.slot_live(&job.slot).is_none());
        assert!(w.store.log_path(&job_id).exists());
        commands::delete(&w.store, &a)?;
        assert!(w.store.log_path(&job_id).exists());
        commands::delete(&w.store, &b)?;
        assert!(!w.store.log_path(&job_id).exists());
        Ok(())
    }

    #[test]
    fn deletion_reports_failures_and_never_reuses_a_dirty_id() -> anyhow::Result<()> {
        let w = world("deletion", vec![card("a", "P1")], |_| {});
        let store = &w.store;
        let id = card_id("a");
        let agents = Scripted { calls: Mutex::default(), act: |id: &str, _: &Request, _| worked(id) };
        let mut launcher = Driver { agents: &agents, crash: vec![JobKind::Work], jobs: vec![] };
        tick(store, &mut launcher)?;
        let job = store.state(&id)?.running.unwrap().job;
        commands::stop(store, &id)?;
        let files = [store.job_path(&job), store.pid_path(&job), store.last_message_path(&job), store.log_path(&job)];
        assert!(files[0].exists());
        for path in &files[1..] {
            fs::write(path, "private")?;
        }
        // Keep a real file open without FILE_SHARE_DELETE.
        let blocked = fs::OpenOptions::new().read(true).share_mode(1).open(&files[3])?;
        let error = commands::delete(store, &id).unwrap_err();
        assert!(error.to_string().contains(&job));
        drop(blocked);
        commands::delete(store, &id)?;
        assert!(files.iter().all(|p| !p.exists()));
        let add = || commands::enqueue(store, "a", "P1", None, &[], &[], true, false);
        fs::write(store.journal_path(&id), "orphan")?;
        assert_eq!(add()?, card_id("a-2"));
        fs::remove_file(store.journal_path(&id))?;
        assert_eq!(add()?, id);
        assert!(store.journal(&id)?.is_empty());
        Ok(())
    }
}

mod recorded {
    use super::*;
    use wc_orch::model::{Gate, Roles};

    fn reviewer(name: &str) -> Roles {
        Roles { reviewer: Some(name.into()), ..Default::default() }
    }

    #[test]
    fn handover_requires_readable_journals() -> anyhow::Result<()> {
        let w = world("preflight", vec![card("old", "P0")], |_| {});
        let status = || std::process::Command::new(env!("CARGO_BIN_EXE_wc-orch"))
            .arg("--dir").arg(&w.store.root).arg("status").output();
        assert!(status()?.status.success());
        fs::write(w.store.journal_path(&card_id("old")), b"{\"ts\":1,\"event\":\"granted\"}\n")?;
        let rejected = status()?;
        assert!(!rejected.status.success());
        assert!(String::from_utf8(rejected.stdout)?.contains("BROKEN: journal of old"));
        Ok(())
    }

    #[test]
    fn preflight_rejects_no_verdict_without_reason_even_outside_the_queue() -> anyhow::Result<()> {
        let root = tempfile::tempdir()?;
        let store = Store { root: root.path().into() };
        let queue = store.root.join("queue.toml");
        let path = store.journal_path(&card_id("old"));
        let check = || exec::preflight(Path::new(env!("CARGO_BIN_EXE_wc-orch")), &store);
        check()?;
        assert!(fs::read_dir(&store.root)?.next().is_none());

        fs::create_dir(path.parent().unwrap())?;
        fs::write(&queue, "[[tasks]]\nid = 'old'\ntitle = 'Old'\n")?;
        let previous = serde_json::json!({
            "ts": 1, "event": "finished", "job": "1", "outcome": {"outcome": "no_verdict", "text": "reply"}
        });
        let mut current = previous.clone();
        current["outcome"]["reason"] = "missing verdict".into();
        fs::write(&path, format!("{current}\n"))?;
        check()?;
        fs::write(&path, format!("{previous}\n"))?;
        let reject = || {
            let error = check().unwrap_err().to_string();
            assert!(error.contains("journal of old, line 1") && error.contains("missing field `reason`"), "{error}");
        };
        reject();
        fs::write(queue, "")?;
        reject();
        assert_eq!(fs::read_to_string(path)?, format!("{previous}\n"));
        assert!(!root.path().join("tmp").exists());
        Ok(())
    }

    #[test]
    fn enqueue_owns_the_first_grant() -> anyhow::Result<()> {
        use wc_orch::machine::Event;
        let w = world("first-grant", vec![], |p| p.tries = 3);
        let enqueue = |name, parked| commands::enqueue(&w.store, name, "P0", None, &[], &[], parked, false);
        let id = enqueue("start", false)?;
        let later = enqueue("later", true)?;
        w.store.edit_queue(|q| { q.policy.tries = 9; Ok(()) })?;
        assert!(commands::grant(&w.store, &id, None).is_err());
        let agents = Scripted { calls: Mutex::new(Vec::new()), act: |id: &str, _: &Request, _| worked(id) };
        let mut l = Driver { agents: &agents, crash: vec![JobKind::Work], jobs: vec![] };
        tick(&w.store, &mut l)?;
        let events: Vec<_> = w.store.journal(&id)?.into_iter().map(|e| e.event).collect();
        assert!(matches!(events.as_slice(), [Event::Granted { tries: 3, .. }, Event::Launched { .. }]));
        assert_eq!(w.store.state(&id)?.remaining, 2);
        assert_eq!(w.store.state(&later)?.stage, Stage::Parked);
        assert!(w.store.journal(&later)?.is_empty());
        commands::grant(&w.store, &later, None)?;
        assert_eq!(w.store.state(&later)?.remaining, 8);
        Ok(())
    }

    #[test]
    fn rejection_and_running_fix_survive_assignment_and_budget_edits() {
        let mut t = card("fix", "P0");
        t.roles = reviewer("claude");
        let w = world("role-edit", vec![t], |p| p.tries = 3);
        let agents = Scripted {
            calls: Mutex::new(Vec::new()),
            act: |id, req, _| {
                if req.worker == "claude" {
                    return Report { last_message: must_fix("", "broken"), ..Default::default() };
                }
                write_commit(req.dir, "fix.txt", "first");
                worked(id)
            },
        };
        let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
        for _ in 0..3 {
            tick(&w.store, &mut l).unwrap();
        }
        l.crash.push(JobKind::Work);
        tick(&w.store, &mut l).unwrap();
        let before = w.store.state(&card_id("fix")).unwrap();
        assert_eq!(before.running.as_ref().unwrap().kind, JobKind::Work);
        assert_eq!(before.slot.as_deref(), Some("slot-1"));
        assert_eq!(before.last_review_vote().unwrap().fail_items(), ["broken"]);
        assert_eq!(before.remaining, 1);
        commands::assign(&w.store, &card_id("fix"), &reviewer("")).unwrap();
        w.store.edit_queue(|q| { q.policy.tries = 1; Ok(()) }).unwrap();
        let fresh = View::read(&w.store).unwrap();
        assert_eq!(fresh.states[0], before);
        assert!(fresh.plan(false, None).launches.is_empty());
        commands::stop(&w.store, &card_id("fix")).unwrap();
        commands::grant(&w.store, &card_id("fix"), None).unwrap();
        w.store.edit_queue(|q| { q.policy.tries = 9; Ok(()) }).unwrap();
        assert_eq!(w.store.state(&card_id("fix")).unwrap().remaining, 0);
        let _ = fs::remove_dir_all(&w.root);
    }

    #[test]
    fn pending_review_changes_only_by_revision_scoped_command() {
        let mut t = card("review", "P0");
        t.roles = reviewer("claude");
        let w = world("review-change", vec![t], |_| {});
        ready(&w, &["review"]);
        commands::assign(&w.store, &card_id("review"), &reviewer("")).unwrap();
        assert_eq!(w.store.state(&card_id("review")).unwrap().reviewer().unwrap().agent, "claude");
        assert!(commands::update_review(&w.store, &card_id("review"), "stale").is_err());
        commands::update_review(&w.store, &card_id("review"), "w-review").unwrap();
        commands::assign(&w.store, &card_id("review"), &reviewer("agy")).unwrap();
        let state = w.store.state(&card_id("review")).unwrap();
        assert_eq!(state.gates(), [Gate::Checks]);
        assert_eq!(state.next_job(), Some(JobKind::Merge));
        let _ = fs::remove_dir_all(&w.root);
    }

    #[test]
    fn moving_base_in_post_merge_hook_cannot_certify_the_new_combination() {
        let w = world("sync-barrier", vec![card("sync", "P0")], |_| {});
        let runs = w.root.join("checked.txt");
        let script = w.root.join("record-pair.cmd");
        fs::write(&script, "@echo off\r\n>>\"%~dp0checked.txt\" echo %1 %2\r\n").unwrap();
        w.store.edit_queue(|q| {
            q.policy.checks = vec![vec!["cmd".into(), "/C".into(), script.to_string_lossy().into(), "{base}".into(), "{head}".into()]];
            Ok(())
        }).unwrap();
        let agents = Scripted {
            calls: Mutex::new(Vec::new()),
            act: |id, req, _| { write_commit(req.dir, "change.txt", "work"); worked(id) },
        };
        let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
        tick(&w.store, &mut l).unwrap();
        collect(&w, &mut l).unwrap();
        write_commit(&w.repo, "first.txt", "before sync");
        let b0 = git(&w.repo, &["rev-parse", "HEAD"]).unwrap();
        write_commit(&w.repo, "next.txt", "after sync");
        let b1 = git(&w.repo, &["rev-parse", "HEAD"]).unwrap();
        git(&w.repo, &["reset", "--hard", &b0]).unwrap();
        // Git waits for post-merge before returning from sync.
        let hook = w.repo.join(".git/hooks/post-merge");
        fs::write(&hook, format!(r#"#!/bin/sh
common=$(git rev-parse --path-format=absolute --git-common-dir)
unset $(git rev-parse --local-env-vars)
git -C "$common/.." reset --hard {b1}
"#)).unwrap();
        tick(&w.store, &mut l).unwrap();
        collect(&w, &mut l).unwrap();
        fs::remove_file(hook).unwrap();
        assert_eq!(git(&w.repo, &["rev-parse", "HEAD"]).unwrap(), b1);
        let checked = w.store.state(&card_id("sync")).unwrap().checks_judged().unwrap().clone();
        assert_eq!(checked.base, b0);
        let v = settle(&w, &mut l);
        let landed = v.states[0].landing().unwrap();
        assert!(w.repo.join("next.txt").exists() && w.repo.join("change.txt").exists());
        let lines = fs::read_to_string(runs).unwrap();
        assert_eq!(lines.lines().collect::<Vec<_>>(), [format!("{b0} {}", checked.head), format!("{b1} {landed}")]);
        let _ = fs::remove_dir_all(&w.root);
    }

    #[test]
    fn branch_replacement_needs_fresh_votes_and_deletion_never_creates_an_empty_landing() {
        for delete in [false, true] {
            let mut t = card("move", "P0");
            t.roles = reviewer("claude");
            t.player = true;
            let w = world(&format!("branch-{delete}"), vec![t], |_| {});
            let agents = Scripted {
                calls: Mutex::new(Vec::new()),
                act: |id, req, n| {
                    if req.worker == "claude" {
                        assert!(req.dir.join("original.txt").exists());
                        assert!(git(req.dir, &["branch", "--show-current"]).unwrap().is_empty());
                        return Report { last_message: approve(""), ..Default::default() };
                    }
                    if n == 0 {
                        write_commit(req.dir, "original.txt", "work");
                    }
                    worked(id)
                },
            };
            let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
            tick(&w.store, &mut l).unwrap();
            collect(&w, &mut l).unwrap();
            let original = w.store.state(&card_id("move")).unwrap().current_revision().unwrap().revision.head.clone();
            if delete {
                git(&w.repo, &["branch", "-D", "orch/move"]).unwrap();
            }
            let v = settle(&w, &mut l);
            assert_eq!(v.states[0].checks_judged().unwrap().head, original);
            let revision = &v.states[0].current_revision().unwrap().id;
            commands::approve(&w.store, &card_id("move"), revision).unwrap();
            if !delete {
                git(&w.repo, &["checkout", "orch/move"]).unwrap();
                write_commit(&w.repo, "extra.txt", "unapproved");
                git(&w.repo, &["checkout", "main"]).unwrap();
            }
            tick(&w.store, &mut l).unwrap();
            collect(&w, &mut l).unwrap();
            assert_eq!(w.store.state(&card_id("move")).unwrap().stage, Stage::Work);
            assert!(!w.repo.join("original.txt").exists() && !w.repo.join("extra.txt").exists());
            if delete {
                assert!(git(&w.repo, &["rev-parse", "--verify", "refs/heads/orch/move"]).is_err());
            } else {
                let again = settle(&w, &mut l);
                assert_eq!(again.states[0].stage, Stage::Gate { gate: Gate::Player });
                assert_ne!(&again.states[0].current_revision().unwrap().id, revision);
                assert_eq!(again.states[0].tally.reviews, 2);
                assert!(commands::approve(&w.store, &card_id("move"), revision).is_err());
            }
            let _ = fs::remove_dir_all(&w.root);
        }
    }

    #[test]
    fn action_uses_only_published_files_and_pins_the_checkout_at_reservation() {
        let agents = Scripted {
            calls: Mutex::new(Vec::new()),
            act: |id, req, _| {
                let out = req.outputs_dir.unwrap();
                fs::create_dir(out.join("lib")).unwrap();
                fs::write(out.join("lib/value"), "approved").unwrap();
                fs::write(out.join("apply.ps1"), r#"Get-Content "$PSScriptRoot/lib/value" | Set-Content marker"#).unwrap();
                worked(id)
            },
        };
        for case in ["edited", "corrupt", "missing", "other-branch", "while-waiting", "after-reservation", "dirty"] {
            let w = world(&format!("action-{case}"), vec![card("act", "P0")], |_| {});
            let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
            let v = settle(&w, &mut l);
            let rev = v.states[0].current_revision().unwrap();
            if case == "while-waiting" {
                write_commit(&w.repo, "later", "another landing before approval");
            }
            commands::approve(&w.store, &card_id("act"), &rev.id).unwrap();
            let out = w.store.outputs_dir(&card_id("act"), &rev.id);
            let blob = w.store.outputs_card_dir(&card_id("act")).join(".objects").join(&rev.revision.outputs["lib/value"]);
            match case {
                "edited" => {
                    fs::write(out.join("apply.ps1"), "'replacement' | Set-Content marker").unwrap();
                    fs::write(out.join("lib/value"), "replacement").unwrap();
                    assert!(w.store.read_output(&card_id("act"), &rev.id, "apply.ps1").unwrap().0.starts_with(b"Get-Content"));
                    assert_eq!(w.store.read_output(&card_id("act"), &rev.id, "lib/value").unwrap().0, b"approved");
                }
                "corrupt" => fs::write(blob, "replacement").unwrap(),
                "missing" => fs::remove_file(blob).unwrap(),
                "other-branch" => { git(&w.repo, &["checkout", "-b", "other"]).unwrap(); }
                "while-waiting" => {}
                "after-reservation" => {
                    l.crash.push(JobKind::Apply);
                    tick(&w.store, &mut l).unwrap();
                    let job = w.store.state(&card_id("act")).unwrap().running.unwrap().job;
                    let spec = serde_json::from_slice(&fs::read(w.store.job_path(&job)).unwrap()).unwrap();
                    write_commit(&w.repo, "later", "checkout moved after reservation");
                    child::launch(&w.store, &spec, &agents).unwrap();
                }
                "dirty" => fs::write(w.repo.join("shared.txt"), "local changes").unwrap(),
                _ => unreachable!(),
            }
            let result = settle(&w, &mut l);
            if matches!(case, "edited" | "while-waiting") {
                let applied = result.states[0].current_revision().unwrap().effects.applied.as_ref().unwrap();
                assert_eq!(applied.at, git(&w.repo, &["rev-parse", "HEAD"]).unwrap());
                assert!(result.states[0].is_done(), "{:?}", result.states[0].stage);
                assert_eq!(fs::read_to_string(w.repo.join("marker")).unwrap().trim(), "approved");
            } else {
                assert!(matches!(result.states[0].stage, Stage::Decide { .. }), "{case}");
                assert!(!w.repo.join("marker").exists(), "{case}");
            }
            let _ = fs::remove_dir_all(&w.root);
        }
    }
}

/// Write a check command that commits `file` on `main` in `w.repo` the first time it runs,
/// simulating an outside landing while a merge batch is being checked.
fn write_move_base_check(w: &World, file: &str, body: &str) -> Vec<String> {
    let script = w.root.join("move-base.cmd");
    let content = format!(
        "@echo off\r\n\
         if exist \"%~dp0moved.flag\" exit /b 0\r\n\
         echo 1>\"%~dp0moved.flag\"\r\n\
         echo {body}>\"%~dp0repo\\{file}\"\r\n\
         git -C \"%~dp0repo\" add \"{file}\" || exit /b 1\r\n\
         git -C \"%~dp0repo\" commit -q -m \"outside landing\" || exit /b 1\r\n"
    );
    fs::write(&script, content).unwrap();
    vec!["cmd".into(), "/C".into(), script.to_string_lossy().into_owned()]
}

/// Base moving while a merge batch is being checked releases the batch with no try spent and
/// retries the full batch on the new base.
#[test]
fn a_moved_base_during_merge_checks_retries_the_merge_without_spending_a_try() {
    use wc_orch::machine::{Event, Outcome};
    let w = world("moved-base-merge", vec![card("a", "P1"), card("b", "P1")], |_| {});
    ready(&w, &["a", "b"]);
    let check_cmd = write_move_base_check(&w, "outside.txt", "outside");
    w.store
        .edit_queue(|q| {
            q.policy.checks = vec![check_cmd];
            Ok(())
        })
        .unwrap();
    let before: Vec<u32> = View::read(&w.store).unwrap().states.iter().map(|s| s.remaining).collect();
    let agents = Scripted {
        calls: Mutex::new(Vec::new()),
        act: |id: &str, _: &Request, _| panic!("moved base should never send {id} back to an agent"),
    };
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);

    let batch = vec!["a".to_string(), "b".to_string()];
    assert_eq!(l.jobs, vec![(JobKind::Merge, batch.clone()), (JobKind::Merge, batch)]);
    for (i, id) in ["a", "b"].iter().enumerate() {
        assert!(matches!(stage(&v, id), Stage::Done { landed: Some(_), .. }), "{id}: {:?}", stage(&v, id));
        assert_eq!(v.states[i].remaining, before[i], "{id} spent a try on moved base");
        assert_eq!(v.states[i].tally.lost, 0);
        assert_eq!(v.states[i].tally.merges, 2);
        let detail = commands::card(&w.store, &card_id(id)).unwrap();
        assert_eq!(detail.branch.commits.iter().map(|(_, s)| s.clone()).collect::<Vec<_>>(), [format!("{id}.txt")]);
        assert!(detail.branch.diffstat.contains(&format!("{id}.txt")));
        assert!(detail.branch.diffstat.contains("1 file changed"), "{}", detail.branch.diffstat);
        let tip = git(&w.repo, &["rev-parse", "main"]).unwrap();
        assert_eq!(detail.state.landing(), Some(tip.as_str()));
        let own = git(&w.repo, &["rev-parse", if i == 0 { "main^1" } else { "main" }]).unwrap();
        assert_eq!(detail.state.current_revision().unwrap().effects.contribution.as_ref(), Some(&own));
        let journal = w.store.journal(&card_id(id)).unwrap();
        assert!(journal.iter().any(|e| matches!(e.event, Event::Released { .. })), "{id} missing Released");
        assert!(
            !journal.iter().any(|e| matches!(e.event, Event::Finished { outcome: Outcome::MergeFailed { .. }, .. })),
            "{id} should not record MergeFailed when base moved"
        );
    }
    let files = git(&w.repo, &["ls-files"]).unwrap();
    assert!(files.contains("outside.txt") && files.contains("a.txt") && files.contains("b.txt"), "{files}");
    assert_eq!(git(&w.repo, &["status", "--porcelain"]).unwrap(), "");
    let _ = fs::remove_dir_all(&w.root);
}

/// If the outside landing that moved base actually conflicts with the card, the first merge
/// releases without spending a try, and only the real conflict on the new base sends the card
/// back to the worker.
#[test]
fn a_moved_base_that_conflicts_on_retry_sends_the_card_back_to_work() {
    use wc_orch::machine::{Event, Outcome};
    let w = world("moved-base-conflict", vec![card("a", "P1")], |_| {});
    ready(&w, &["a"]);
    let check_cmd = write_move_base_check(&w, "a.txt", "outside conflict");
    w.store
        .edit_queue(|q| {
            q.policy.checks = vec![check_cmd];
            Ok(())
        })
        .unwrap();
    let before = View::read(&w.store).unwrap().states[0].remaining;
    let agents = Scripted {
        calls: Mutex::new(Vec::new()),
        act: |id: &str, req: &Request, n: usize| {
            resolve_or(id, req, n, || panic!("expected merge-conflict feedback, got: {}", req.prompt));
            worked(id)
        },
    };
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);

    assert!(matches!(stage(&v, "a"), Stage::Done { landed: Some(_), .. }), "{:?}", stage(&v, "a"));
    let kinds: Vec<JobKind> = l.jobs.iter().map(|(k, _)| *k).collect();
    assert_eq!(kinds, vec![JobKind::Merge, JobKind::Merge, JobKind::Work, JobKind::Check, JobKind::Merge]);
    assert_eq!(v.states[0].remaining, before - 1, "only the real conflict on retry spends a try");
    let journal = w.store.journal(&card_id("a")).unwrap();
    assert_eq!(journal.iter().filter(|e| matches!(e.event, Event::Released { .. })).count(), 1);
    assert_eq!(
        journal.iter().filter(|e| matches!(e.event, Event::Finished { outcome: Outcome::MergeFailed { .. }, .. })).count(),
        1
    );
    let _ = fs::remove_dir_all(&w.root);
}

/// A player's answer binds the reviewer too, not only the worker it was given to; the review runs
/// on the card's reviewer agent, model and effort, the work on the worker's effort, as assigned.
#[test]
fn the_reviewer_hears_the_players_answers() {
    let w = world("review-answer", vec![card("r", "P1")], |_| {});
    let s = |v: &str| Some(v.to_string());
    let roles = wc_orch::model::Roles {
        effort: s("high"),
        reviewer: s("agy"),
        review_model: s("gemini-4-neon"),
        review_effort: s("low"),
        ..Default::default()
    };
    commands::assign(&w.store, &card_id("r"), &roles).unwrap();
    commands::stop(&w.store, &card_id("r")).unwrap();
    commands::grant(&w.store, &card_id("r"), Some("Keep the pack tests".into())).unwrap();
    let agents = Scripted {
        calls: Mutex::new(Vec::new()),
        act: |id: &str, req: &Request, _| {
            if req.prompt.starts_with("You review") {
                assert_eq!((req.worker, req.model, req.effort), ("agy", Some("gemini-4-neon"), Some("low")));
                return Report { last_message: approve(""), ..Default::default() };
            }
            assert_eq!((req.worker, req.model, req.effort), ("codex", None, Some("high")));
            write_commit(req.dir, "r.txt", "r\n");
            worked(id)
        },
    };
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    assert!(matches!(stage(&v, "r"), Stage::Done { landed: Some(_), .. }), "{:?}", stage(&v, "r"));
    let calls = agents.calls.lock().unwrap();
    assert_eq!(calls.len(), 2);
    assert!(calls.iter().all(|c| c.2.contains("Keep the pack tests")), "{calls:?}");
}

/// Multi-line worker summaries and reviewer verdict summaries survive in the journal (not clipped
/// to the first line in the feed).
#[test]
fn worker_and_reviewer_summaries_are_saved_in_the_journal() {
    use wc_orch::machine::{Event, Outcome};
    let mut t = card("sum", "P1");
    t.roles.reviewer = Some("claude".into());
    let w = world("summaries", vec![t], |_| {});
    let agents = Scripted {
        calls: Mutex::new(Vec::new()),
        act: |_, req: &Request, _| {
            if req.prompt.starts_with("You review") {
                return Report {
                    last_message: approve("Looks clean and matches the spec."),
                    tokens: 24_000,
                    ..Default::default()
                };
            }
            write_commit(req.dir, "sum.txt", "ok\n");
            Report {
                session: Some("sess-sum".into()),
                last_message: "Committed change.\n\n- Added sum.txt\n- Verified locally".into(),
                tokens: 150_000,
                ..Default::default()
            }
        },
    };
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    assert!(matches!(stage(&v, "sum"), Stage::Done { landed: Some(_), .. }), "{:?}", stage(&v, "sum"));
    let detail = commands::card(&w.store, &card_id("sum")).unwrap();
    let worked = detail.journal.iter().find_map(|e| match &e.event {
        Event::Finished { outcome: Outcome::Revision(r), .. } => Some(r.summary.as_str()),
        _ => None,
    });
    let approved = detail.journal.iter().find_map(|e| match &e.event {
        Event::Finished {
            outcome: Outcome::Vote { gate: wc_orch::model::Gate::Review, verdict: wc_orch::machine::Verdict::Pass { summary, .. }, .. },
            ..
        } => Some(summary.as_str()),
        _ => None,
    });
    assert_eq!(worked, Some("Committed change.\n\n- Added sum.txt\n- Verified locally"));
    assert_eq!(approved, Some("Looks clean and matches the spec."));
    let st = commands::status(&w.store, None).unwrap();
    assert_eq!(st.cards[0].spent.tokens, 174_000);
}

#[test]
fn typed_agent_progress_writes_distinct_feed_kinds_with_job_id() {
    use wc_orch::agent::Line;
    struct Talking;
    impl Agents for Talking {
        fn run(&self, req: &Request, progress: &mut dyn FnMut(&Progress)) -> anyhow::Result<Report> {
            for line in [
                Line::Said("Checking the parser before editing.\nSecond line kept intact.".into()),
                Line::Ran("git status".into()),
                Line::Edited("src/a.rs".into()),
            ] {
                progress(&Progress { line: Some(line), turns: 1, tokens: 42, model: None });
            }
            write_commit(req.dir, "a.txt", "ok\n");
            Ok(worked("talk"))
        }
    }
    let w = world("typed-feed", vec![card("talk", "P1")], |_| {});
    let mut l = Driver { agents: &Talking, crash: vec![], jobs: vec![] };
    tick(&w.store, &mut l).unwrap();
    collect(&w, &mut l).unwrap();
    let feed = w.store.feed_tail(&card_id("talk"), 20);
    let typed: Vec<(&str, &str, bool)> = feed
        .iter()
        .filter(|f| matches!(f.kind.as_str(), "said" | "ran" | "edited"))
        .map(|f| (f.kind.as_str(), f.msg.as_str(), f.job.is_some()))
        .collect();
    assert_eq!(
        typed,
        vec![
            ("said", "Checking the parser before editing.\nSecond line kept intact.", true),
            ("ran", "git status", true),
            ("edited", "src/a.rs", true),
        ]
    );
    let _ = fs::remove_dir_all(&w.root);
}

#[test]
fn attached_images_reach_worker_resumed_worker_and_reviewer() {
    let mut t = card("img", "P1");
    t.roles.reviewer = Some("claude".into());
    let w = world("attachments", vec![t], |_| {});
    let png1 = b"\x89PNG\r\n\x1a\nfirst-image";
    let png2 = b"\x89PNG\r\n\x1a\nsecond-image";
    let att1 = commands::attach(&w.store, &card_id("img"), "before.png", png1).unwrap();

    // Record (is_review, resumed, attachment file names, prompt) for each agent call.
    let seen: Mutex<Vec<(bool, bool, Vec<String>, String)>> = Mutex::new(Vec::new());
    struct Recorder<'a> {
        seen: &'a Mutex<Vec<(bool, bool, Vec<String>, String)>>,
    }
    impl Agents for Recorder<'_> {
        fn run(&self, req: &Request, _: &mut dyn FnMut(&Progress)) -> anyhow::Result<Report> {
            let is_review = req.prompt.starts_with("You review");
            let names: Vec<String> = req
                .attachments
                .iter()
                .map(|p| p.file_name().unwrap().to_string_lossy().into_owned())
                .collect();
            let mut log = self.seen.lock().unwrap();
            let call_idx = log.len();
            log.push((is_review, req.resume.is_some(), names, req.prompt.to_string()));
            drop(log);
            if is_review {
                return Ok(Report { last_message: approve(""), ..Default::default() });
            }
            if call_idx == 0 {
                // First work run leaves BUG so checks fail and force a resumed work run.
                write_commit(req.dir, "img.txt", "v1\n");
                fs::write(req.dir.join("BUG"), "").unwrap();
            } else {
                let _ = fs::remove_file(req.dir.join("BUG"));
                write_commit(req.dir, "img.txt", &format!("v{call_idx}\n"));
            }
            Ok(worked("img"))
        }
    }
    let rec = Recorder { seen: &seen };
    let mut l = Driver { agents: &rec, crash: vec![], jobs: vec![] };

    // Tick 1: work run 1 (fresh session) gets att1.
    tick(&w.store, &mut l).unwrap();
    // Tick 2: check fails -> stage returns to Work.
    tick(&w.store, &mut l).unwrap();
    // Tick 3: work run 2 (resumed, no new image) gets NO attachments.
    tick(&w.store, &mut l).unwrap();
    collect(&w, &mut l).unwrap();
    // Stop card, attach a second image, grant, and settle to Landed.
    commands::stop(&w.store, &card_id("img")).unwrap();
    let att2 = commands::attach(&w.store, &card_id("img"), "after.png", png2).unwrap();
    commands::grant(&w.store, &card_id("img"), Some("check the new screenshot".into())).unwrap();
    let v = settle(&w, &mut l);
    assert!(matches!(stage(&v, "img"), Stage::Done { landed: Some(_), .. }), "{:?}", stage(&v, "img"));

    let calls = seen.lock().unwrap();
    assert_eq!(calls.len(), 4, "3 work runs + 1 review: {calls:?}");
    // Work 1 (fresh): gets att1.
    assert_eq!((calls[0].0, calls[0].1, calls[0].2.as_slice()), (false, false, &[att1.name.clone()][..]));
    assert!(calls[0].3.contains(&att1.name));
    // Work 2 (resumed, unchanged): gets nothing redundant.
    assert_eq!((calls[1].0, calls[1].1, calls[1].2.as_slice()), (false, true, &[][..]));
    assert!(!calls[1].3.contains(&att1.name));
    // Work 3 (resumed, after att2 added): gets ONLY att2.
    assert_eq!((calls[2].0, calls[2].1, calls[2].2.as_slice()), (false, true, &[att2.name.clone()][..]));
    assert!(calls[2].3.contains(&att2.name) && !calls[2].3.contains(&att1.name));
    // Review (fresh): gets BOTH att1 and att2.
    assert_eq!((calls[3].0, calls[3].1, calls[3].2.as_slice()), (true, false, &[att1.name.clone(), att2.name.clone()][..]));
    assert!(calls[3].3.contains(&att1.name) && calls[3].3.contains(&att2.name));
    let _ = fs::remove_dir_all(&w.root);
}

/// Only reviews receive the schema. The reviewer resumes with the incremental diff and prior
/// `must_fix` and `backlog` items. A rejected reply resumes that session with the error alone,
/// without another worker run or a new diff.
#[test]
fn follow_up_review_resumes_reviewer_session_with_prior_context() {
    let mut t = card("revpersist", "P1");
    t.roles.reviewer = Some("claude".into());
    let w = world("review-persist", vec![t], |_| {});
    let review_calls: Mutex<Vec<(Option<String>, String)>> = Mutex::new(Vec::new());
    struct RevAgents<'a> {
        reviews: &'a Mutex<Vec<(Option<String>, String)>>,
    }
    impl Agents for RevAgents<'_> {
        fn run(&self, req: &Request, _: &mut dyn FnMut(&Progress)) -> anyhow::Result<Report> {
            if req.prompt.starts_with("You review") {
                assert_eq!(req.output_schema, Some(wc_orch::prompts::REVIEW_SCHEMA));
                let mut log = self.reviews.lock().unwrap();
                let round = log.len();
                log.push((req.resume.map(String::from), req.prompt.to_string()));
                drop(log);
                let last_message = match round {
                    0 => r#"{"verdict":"must_fix","summary":"needs fix","must_fix":["remove duplicate constant"],"backlog":["later cleanup"]}"#.into(),
                    1 => must_fix("needs fix", " "),
                    _ => approve("clean now"),
                };
                return Ok(Report { session: Some("sess-rev".into()), last_message, ..Default::default() });
            }
            assert_eq!(req.output_schema, None);
            let name = if req.resume.is_some() { "v2.txt" } else { "v1.txt" };
            write_commit(req.dir, name, "ok\n");
            Ok(worked("revpersist"))
        }
    }
    let agents = RevAgents { reviews: &review_calls };
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    assert!(matches!(stage(&v, "revpersist"), Stage::Done { landed: Some(_), .. }), "{:?}", stage(&v, "revpersist"));

    let calls = review_calls.lock().unwrap();
    assert_eq!(calls.len(), 3, "expected 2 review rounds and a retry: {calls:?}");
    assert_eq!(calls[0].0, None, "first review starts fresh");
    assert_eq!(calls[1].0.as_deref(), Some("sess-rev"), "second review resumes the same reviewer session");
    assert!(calls[1].1.contains("remove duplicate constant"), "carries prior must_fix");
    assert!(calls[1].1.contains("later cleanup"), "carries prior backlog");
    assert!(calls[1].1.contains("..HEAD") && !calls[1].1.contains("main...HEAD"), "uses incremental diff range: {}", calls[1].1);
    assert_eq!(calls[2].0.as_deref(), Some("sess-rev"));
    assert!(calls[2].1.contains("must_fix entries must be nonblank") && !calls[2].1.contains("git diff"), "{}", calls[2].1);
    assert!(!calls[2].1.contains("remove duplicate constant") && !calls[2].1.contains("later cleanup"), "{}", calls[2].1);
    assert_eq!(v.states[0].tally.work, 2);
    let _ = fs::remove_dir_all(&w.root);
}

#[test]
fn player_block_holds_a_ready_card_until_its_blocker_lands_and_unblock_releases_waiting_work() {
    let mut a = card("a", "P0");
    a.player = true;
    let w = world("dynamic-block", vec![a, card("b", "P1"), card("c", "P1")], |_| {});
    // `a` is waiting for player OK (slot released); the player blocks `a` on `b` and `c` on `b`,
    // then approves `a` so it enters Merge without holding a slot hostage.
    ready(&w, &["a"]);
    commands::add_blocker(&w.store, &card_id("a"), &card_id("b")).unwrap();
    commands::approve(&w.store, &card_id("a"), "w-a").unwrap();
    commands::add_blocker(&w.store, &card_id("c"), &card_id("b")).unwrap();

    // Unblocking `c` lets `c` start right away alongside `b`, while `a` still waits for `b` to land.
    commands::remove_blocker(&w.store, &card_id("c"), &card_id("b")).unwrap();
    let agents = Scripted {
        calls: Mutex::new(Vec::new()),
        act: |id, req, _| {
            write_commit(req.dir, &format!("{id}.txt"), "ok\n");
            worked(id)
        },
    };
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    for id in ["a", "b", "c"] {
        assert!(matches!(stage(&v, id), Stage::Done { landed: Some(_), .. }), "{id}: {:?}", stage(&v, id));
    }
    let merge_of = |target: &str| {
        l.jobs
            .iter()
            .position(|(k, tasks)| *k == JobKind::Merge && tasks.iter().any(|t| t == target))
            .unwrap()
    };
    assert!(merge_of("b") < merge_of("a"), "a must not merge before its blocker b lands: {:?}", l.jobs);
    let _ = fs::remove_dir_all(&w.root);
}

#[test]
fn report_card_ends_with_outputs_and_no_merge_without_any_upfront_choice() {
    use wc_orch::machine::{Event, Outcome};
    let mut t = card("inv", "P1");
    t.title = "Write a report comparing panel layouts".into();
    // Even if a reviewer is configured, producing only outputs (no commits) runs no code gates or merge.
    t.roles.reviewer = Some("claude".into());
    let w = world("player-deliver", vec![t], |_| {});
    let base_before = git(&w.repo, &["rev-parse", "main"]).unwrap();

    let turns: Mutex<Vec<(Option<String>, PathBuf, String)>> = Mutex::new(Vec::new());
    struct PlayerAgent<'a> {
        turns: &'a Mutex<Vec<(Option<String>, PathBuf, String)>>,
    }
    impl Agents for PlayerAgent<'_> {
        fn run(&self, req: &Request, _: &mut dyn FnMut(&Progress)) -> anyhow::Result<Report> {
            let out_dir = req.outputs_dir.expect("Work job must set outputs_dir").to_path_buf();
            let mut log = self.turns.lock().unwrap();
            let n = log.len();
            log.push((req.resume.map(String::from), out_dir.clone(), req.prompt.to_string()));
            drop(log);
            match n {
                0 => Ok(Report { session: Some("sess-inv".into()), last_message: "oops empty".into(), ..Default::default() }),
                1 => {
                    fs::write(out_dir.join("report.md"), "# Findings v1\n").unwrap();
                    fs::write(out_dir.join("mockup.html"), "<h1>Mockup</h1>").unwrap();
                    Ok(Report { session: Some("sess-inv".into()), last_message: "Delivered v1".into(), ..Default::default() })
                }
                _ => {
                    assert_eq!(fs::read_to_string(out_dir.join("report.md")).unwrap(), "# Findings v1\n");
                    assert_eq!(fs::read_to_string(out_dir.join("mockup.html")).unwrap(), "<h1>Mockup</h1>");
                    fs::write(out_dir.join("report.md"), "# Findings v2\nWith chart.\n").unwrap();
                    fs::write(out_dir.join("chart.png"), b"\x89PNG\r\n\x1a\nchart").unwrap();
                    Ok(Report { session: Some("sess-inv".into()), last_message: "Delivered v2".into(), ..Default::default() })
                }
            }
        }
    }

    let agent = PlayerAgent { turns: &turns };
    let mut l = Driver { agents: &agent, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);

    assert_eq!(*stage(&v, "inv"), Stage::Done { landed: None, applied: None });
    assert!(!v.states[0].holds_slot());
    assert!(l.jobs.iter().all(|(k, _)| *k == JobKind::Work), "{:?}", l.jobs);
    assert_eq!(l.jobs.len(), 2);
    assert_eq!(git(&w.repo, &["rev-parse", "main"]).unwrap(), base_before);

    let job_v1 = v.states[0].last_work_job.clone().expect("recorded last_work_job");
    assert_eq!(v.states[0].current_revision().unwrap().revision.outputs.keys().collect::<Vec<_>>(), vec!["mockup.html", "report.md"]);
    let detail_v1 = commands::card(&w.store, &card_id("inv")).unwrap();
    let recorded_v1 = detail_v1.journal.iter().rev().find_map(|e| match &e.event {
        Event::Finished { outcome: Outcome::Revision(r), .. } => Some(r.outputs.keys().cloned().collect::<Vec<_>>()),
        _ => None,
    });
    assert_eq!(recorded_v1, Some(vec!["mockup.html".to_string(), "report.md".to_string()]));

    commands::grant(&w.store, &card_id("inv"), Some("add chart.png and expand report".into())).unwrap();
    let v2 = settle(&w, &mut l);
    assert_eq!(*stage(&v2, "inv"), Stage::Done { landed: None, applied: None });
    assert_eq!(l.jobs.len(), 3);
    assert!(l.jobs.iter().all(|(k, _)| *k == JobKind::Work));

    let job_v2 = v2.states[0].last_work_job.clone().expect("v2 last_work_job");
    assert_ne!(job_v2, job_v1);
    assert_eq!(w.store.read_output(&card_id("inv"), &job_v1, "report.md").unwrap().0, b"# Findings v1\n");
    assert_eq!(w.store.read_output(&card_id("inv"), &job_v2, "report.md").unwrap().0, b"# Findings v2\nWith chart.\n");
    assert_eq!(v2.states[0].current_revision().unwrap().revision.outputs.keys().collect::<Vec<_>>(), vec!["chart.png", "mockup.html", "report.md"]);

    let log = turns.lock().unwrap();
    assert_eq!(log.len(), 3);
    assert_eq!(log[0].0, None);
    assert_eq!(log[1].0.as_deref(), Some("sess-inv"));
    assert!(log[1].2.to_lowercase().contains("you produced nothing"), "{}", log[1].2);
    assert_eq!(log[2].0.as_deref(), Some("sess-inv"));
    assert!(log[2].2.contains("add chart.png and expand report"), "{}", log[2].2);
    assert_ne!(log[1].1, log[2].1);

    assert!(commands::archive(&w.store, &card_id("inv")).is_err(), "done cards cannot be archived");
    commands::delete(&w.store, &card_id("inv")).unwrap();
    assert!(!w.store.outputs_card_dir(&card_id("inv")).exists());
    let _ = fs::remove_dir_all(&w.root);
}

#[test]
fn reopening_a_done_card_cuts_a_fresh_branch_from_base_and_lands_again() {
    let mut a = card("a", "P0");
    a.roles.reviewer = Some("claude".into());
    let w = world("reopen-done", vec![a], |_| {});

    let log: Mutex<Vec<(bool, Option<String>, Vec<String>, String)>> = Mutex::new(Vec::new());
    struct ReopenAgents<'a> {
        log: &'a Mutex<Vec<(bool, Option<String>, Vec<String>, String)>>,
    }
    impl Agents for ReopenAgents<'_> {
        fn run(&self, req: &Request, _: &mut dyn FnMut(&Progress)) -> anyhow::Result<Report> {
            let is_review = req.prompt.starts_with("You review");
            let atts: Vec<String> = req.attachments.iter().map(|p| p.file_name().unwrap().to_string_lossy().into_owned()).collect();
            self.log.lock().unwrap().push((is_review, req.resume.map(String::from), atts, req.prompt.to_string()));
            if is_review {
                let summary = if req.resume.is_some() { "Follow-up fix approved." } else { "Initial landing approved." };
                return Ok(Report {
                    session: Some("sess-rev".into()),
                    last_message: approve(summary),
                    ..Default::default()
                });
            }
            if req.resume.is_none() {
                write_commit(req.dir, "a.txt", "v1\n");
            } else {
                assert!(req.dir.join("a.txt").exists());
                assert!(req.dir.join("other.txt").exists());
                write_commit(req.dir, "a.txt", "v2 with edge-case fix\n");
            }
            Ok(worked("a"))
        }
    }

    let agents = ReopenAgents { log: &log };
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let v1 = settle(&w, &mut l);
    let Stage::Done { landed: Some(first_commit), applied: None } = stage(&v1, "a").clone() else {
        panic!("expected Done with landed commit, got {:?}", stage(&v1, "a"));
    };
    assert!(!git(&w.repo, &["branch"]).unwrap().contains("orch/a"));

    write_commit(&w.repo, "other.txt", "unrelated change\n");
    let reopened_base = git(&w.repo, &["rev-parse", "HEAD"]).unwrap();

    assert!(commands::grant(&w.store, &card_id("a"), None).is_err());
    assert!(commands::grant(&w.store, &card_id("a"), Some("   ".into())).is_err());
    let shot = commands::attach(&w.store, &card_id("a"), "bug.png", b"\x89PNG\r\n\x1a\nbug").unwrap();
    commands::grant(&w.store, &card_id("a"), Some("handle empty list edge case".into())).unwrap();

    let v2 = settle(&w, &mut l);
    let Stage::Done { landed: Some(second_commit), applied: None } = stage(&v2, "a").clone() else {
        panic!("expected second Done, got {:?}", stage(&v2, "a"));
    };
    assert_ne!(second_commit, first_commit);
    assert_eq!(fs::read_to_string(w.repo.join("a.txt")).unwrap(), "v2 with edge-case fix\n");
    assert_eq!(fs::read_to_string(w.repo.join("other.txt")).unwrap(), "unrelated change\n");
    assert!(!git(&w.repo, &["branch"]).unwrap().contains("orch/a"));

    let calls = log.lock().unwrap();
    assert_eq!(calls.len(), 4, "2 work + 2 review calls: {calls:?}");
    assert_eq!((calls[2].0, calls[2].1.as_deref()), (false, Some("sess-a")));
    assert_eq!(calls[2].2, vec![shot.name.clone()]);
    assert!(calls[2].3.contains("handle empty list edge case"));
    assert!(calls[2].3.contains(&first_commit));
    assert_eq!((calls[3].0, calls[3].1.as_deref()), (true, Some("sess-rev")));
    assert_eq!(calls[3].2, vec![shot.name]);
    assert!(calls[3].3.contains("handle empty list edge case"));
    assert!(calls[3].3.contains(&format!("git diff {reopened_base}...HEAD")), "reopened review must diff against base: {}", calls[3].3);

    let detail = commands::card(&w.store, &card_id("a")).unwrap();
    assert!(detail.branch.diffstat.contains("a.txt") && !detail.branch.diffstat.contains("other.txt"), "{}", detail.branch.diffstat);
    let _ = fs::remove_dir_all(&w.root);
}

#[test]
fn combined_change_outputs_and_action_runs_gates_merge_after_merge_and_apply_in_order() {
    use wc_orch::{
        machine::{Event, Outcome},
        model::Gate,
    };
    // No upfront choice and player = false: producing commits + outputs + apply.ps1 derives all
    // gates (including mandatory Player OK for apply.ps1) and runs Merge -> AfterMerge -> Apply.
    let mut t = card("mig", "P0");
    t.roles.reviewer = Some("claude".into());

    let w = world("all-deliv", vec![t], |p| {
        // Effect #2 (after-merge command) writes a marker file in the main checkout before Apply runs.
        p.after_merge = vec![AfterMerge::Always(vec!["cmd".into(), "/C".into(), "echo after-merge-ok > after_merge_marker.txt".into()])];
    });

    struct AllAgent;
    impl Agents for AllAgent {
        fn run(&self, req: &Request, _: &mut dyn FnMut(&Progress)) -> anyhow::Result<Report> {
            if req.prompt.starts_with("You review") {
                return Ok(Report { last_message: approve("Migration looks safe."), ..Default::default() });
            }
            write_commit(req.dir, "schema.txt", "v2\n");
            let out = req.outputs_dir.unwrap();
            fs::write(out.join("report.md"), "# Migration Audit\nSafe to apply.\n").unwrap();
            // Script verifies both the landed commit AND the after-merge effect ran before Apply!
            fs::write(
                out.join("apply.ps1"),
                "if (!(Test-Path schema.txt)) { exit 2 }\nif (!(Test-Path after_merge_marker.txt)) { exit 3 }\n'applied-v2' | Set-Content applied.txt\nWrite-Output 'Migration applied cleanly'\n",
            )
            .unwrap();
            Ok(Report {
                session: Some("sess-mig".into()),
                last_message: "Reads `schema.txt` and `after_merge_marker.txt`, writes `applied.txt`.".into(),
                ..Default::default()
            })
        }
    }

    let mut l = Driver { agents: &AllAgent, crash: vec![], jobs: vec![] };
    let v1 = settle(&w, &mut l);
    assert_eq!(*stage(&v1, "mig"), Stage::Gate { gate: Gate::Player });
    assert!(!v1.states[0].holds_slot(), "player gate releases worktree slot");
    assert!(!w.repo.join("schema.txt").exists(), "nothing merged before player OK");
    assert!(!w.repo.join("applied.txt").exists(), "nothing applied before player OK");
    let cur = v1.states[0].current_revision().unwrap();
    assert_eq!(cur.revision.outputs.keys().collect::<Vec<_>>(), vec!["apply.ps1", "report.md"]);
    assert!(cur.revision.plan.as_ref().unwrap().description.contains("after_merge_marker.txt"));

    let rev_id = cur.id.clone();
    assert!(commands::approve(&w.store, &card_id("mig"), "wrong-rev").is_err(), "stale approval refused");
    commands::approve(&w.store, &card_id("mig"), &rev_id).unwrap();

    let v2 = settle(&w, &mut l);
    let Stage::Done { landed: Some(commit), applied: Some(app) } = stage(&v2, "mig").clone() else {
        panic!("expected Done with landed + applied, got {:?}", stage(&v2, "mig"));
    };
    assert!(app.ok && app.output.contains("Migration applied cleanly"), "{app:?}");
    assert_eq!(app.at, commit, "apply ran at the exact landed commit");
    assert_eq!(commit, git(&w.repo, &["rev-parse", "HEAD"]).unwrap());
    assert!(w.repo.join("applied.txt").exists());
    let kinds: Vec<JobKind> = l.jobs.iter().map(|(k, _)| *k).collect();
    assert_eq!(
        kinds,
        vec![JobKind::Work, JobKind::Check, JobKind::Review, JobKind::Merge, JobKind::AfterMerge, JobKind::Apply]
    );
    let journal = w.store.journal(&card_id("mig")).unwrap();
    assert!(
        journal.iter().any(|e| matches!(e.event, Event::Finished { outcome: Outcome::AfterMerged { ok: true, .. }, .. })),
        "after-merge effect must be journaled"
    );
    let _ = fs::remove_dir_all(&w.root);
}

#[test]
fn failed_after_merge_blocks_apply_and_goes_to_decide_until_granted() {
    use wc_orch::model::Gate;
    let t = card("amfail", "P0");
    let w = world("fail-after-merge", vec![t], |p| {
        p.after_merge = vec![AfterMerge::WhenChanged {
            run: vec!["cmd".into(), "/C".into(), "echo bootstrap broken && exit 1".into()],
            when_changed: vec!["code.txt".into()],
        }];
    });
    struct ActAgent;
    impl Agents for ActAgent {
        fn run(&self, req: &Request, _: &mut dyn FnMut(&Progress)) -> anyhow::Result<Report> {
            write_commit(req.dir, "code.txt", "ok\n");
            let out = req.outputs_dir.unwrap();
            fs::write(out.join("apply.ps1"), "'ran' | Set-Content applied.txt\n").unwrap();
            Ok(Report { session: Some("sess-amfail".into()), last_message: "Writes applied.txt".into(), ..Default::default() })
        }
    }
    let mut l = Driver { agents: &ActAgent, crash: vec![], jobs: vec![] };
    let v1 = settle(&w, &mut l);
    assert_eq!(*stage(&v1, "amfail"), Stage::Gate { gate: Gate::Player });
    let rev_id = v1.states[0].current_revision().unwrap().id.clone();
    commands::approve(&w.store, &card_id("amfail"), &rev_id).unwrap();

    // AfterMerge fails -> Decide; Apply MUST NOT have run!
    let v2 = settle(&w, &mut l);
    assert!(matches!(stage(&v2, "amfail"), Stage::Decide { reason } if reason.contains("bootstrap broken")), "{:?}", stage(&v2, "amfail"));
    assert!(!w.repo.join("applied.txt").exists(), "apply must never run when after-merge fails");
    let kinds: Vec<JobKind> = l.jobs.iter().map(|(k, _)| *k).collect();
    assert_eq!(kinds, vec![JobKind::Work, JobKind::Check, JobKind::Merge, JobKind::AfterMerge]);
    // Landed but not Done: the card view still shows what landed, not an empty diff against the moved base.
    let detail = commands::card(&w.store, &card_id("amfail")).unwrap();
    assert_eq!(detail.branch.commits.len(), 1, "{:?}", detail.branch);
    assert!(detail.branch.diffstat.contains("code.txt"), "{}", detail.branch.diffstat);

    // An intervening landing must block even a repaired setup on a blank grant.
    let original = git(&w.repo, &["rev-parse", "main"]).unwrap();
    write_commit(&w.repo, "later.txt", "another landing");
    let later = git(&w.repo, &["rev-parse", "main"]).unwrap();
    w.store
        .edit_queue(|q| {
            q.policy.after_merge = vec![AfterMerge::WhenChanged {
                run: vec!["cmd".into(), "/C".into(), "echo ok > setup.txt".into()],
                when_changed: vec!["code.txt".into()],
            }];
            Ok(())
        })
        .unwrap();
    commands::grant(&w.store, &card_id("amfail"), None).unwrap();
    let blocked = settle(&w, &mut l);
    assert!(matches!(stage(&blocked, "amfail"), Stage::Decide { reason } if reason.contains(&original) && reason.contains(&later)));
    assert!(!w.repo.join("setup.txt").exists() && !w.repo.join("applied.txt").exists());

    git(&w.repo, &["reset", "--hard", &original]).unwrap();
    git(&w.repo, &["switch", "-c", "other"]).unwrap();
    commands::grant(&w.store, &card_id("amfail"), None).unwrap();
    let wrong_branch = settle(&w, &mut l);
    assert!(matches!(stage(&wrong_branch, "amfail"), Stage::Decide { reason } if reason.contains("main")));
    assert!(!w.repo.join("setup.txt").exists() && !w.repo.join("applied.txt").exists());

    git(&w.repo, &["switch", "main"]).unwrap();
    commands::grant(&w.store, &card_id("amfail"), None).unwrap();
    let v3 = settle(&w, &mut l);
    assert!(matches!(stage(&v3, "amfail"), Stage::Done { landed: Some(_), applied: Some(a) } if a.ok), "{:?}", stage(&v3, "amfail"));
    assert!(w.repo.join("setup.txt").exists() && w.repo.join("applied.txt").exists());
    let kinds: Vec<JobKind> = l.jobs.iter().map(|(k, _)| *k).collect();
    assert_eq!(kinds, vec![
        JobKind::Work, JobKind::Check, JobKind::Merge,
        JobKind::AfterMerge, JobKind::AfterMerge, JobKind::AfterMerge, JobKind::AfterMerge, JobKind::Apply,
    ]);
    let _ = fs::remove_dir_all(&w.root);
}

#[test]
fn failed_apply_goes_to_decide_without_retrying() {
    use wc_orch::model::Gate;

    let w = world("fail-apply", vec![card("badact", "P0")], |p| p.tries = 5);
    struct BadApplyAgent;
    impl Agents for BadApplyAgent {
        fn run(&self, req: &Request, _: &mut dyn FnMut(&Progress)) -> anyhow::Result<Report> {
            let out = req.outputs_dir.unwrap();
            fs::write(out.join("apply.ps1"), "Write-Output 'partial work'\nexit 7\n").unwrap();
            Ok(Report { session: Some("sess-badact".into()), last_message: "Will run migration".into(), ..Default::default() })
        }
    }
    let mut l = Driver { agents: &BadApplyAgent, crash: vec![], jobs: vec![] };
    let v1 = settle(&w, &mut l);
    assert_eq!(*stage(&v1, "badact"), Stage::Gate { gate: Gate::Player });
    let rev_id = v1.states[0].current_revision().unwrap().id.clone();
    commands::approve(&w.store, &card_id("badact"), &rev_id).unwrap();
    let v2 = settle(&w, &mut l);
    assert!(matches!(stage(&v2, "badact"), Stage::Decide { reason } if reason.contains("partial work")), "{:?}", stage(&v2, "badact"));
    assert_eq!(v2.states[0].remaining, 4, "failed apply never retries or spends tries");
    assert_eq!(l.jobs.len(), 2, "only Work + Apply ran: {:?}", l.jobs);
    let _ = fs::remove_dir_all(&w.root);
}

#[test]
fn merge_reuses_checks_for_the_same_base_and_head() {
    let marker = std::env::temp_dir().join(format!("wc-orch-fastpath-count-{}.txt", std::process::id()));
    let _ = fs::remove_file(&marker);
    let w = world("fastpath", vec![card("fp", "P0")], |p| {
        p.after_merge = vec![AfterMerge::WhenChanged {
            run: vec!["cmd".into(), "/C".into(), "exit 1".into()],
            when_changed: vec!["other/".into()],
        }];
        p.checks = vec![vec!["cmd".into(), "/C".into(), format!("echo run >> {}", marker.display())]];
    });
    let agents = Scripted {
        calls: Mutex::new(Vec::new()),
        act: |id, req, _| {
            write_commit(req.dir, "fp.txt", "ok\n");
            worked(id)
        },
    };
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    assert!(matches!(stage(&v, "fp"), Stage::Done { landed: Some(_), .. }));
    assert!(!l.jobs.iter().any(|(kind, _)| *kind == JobKind::AfterMerge));
    let runs = fs::read_to_string(&marker).unwrap().lines().count();
    assert_eq!(runs, 1, "check ran once during Check and was skipped by Merge fast path");

    // A newly assigned reviewer cannot reopen a landing.
    commands::assign(&w.store, &card_id("fp"), &wc_orch::model::Roles { reviewer: Some("claude".into()), ..Default::default() }).unwrap();
    w.store
        .edit_queue(|q| {
            q.policy.after_merge = vec![AfterMerge::Always(vec!["cmd".into(), "/C".into(), "echo late".into()])];
            Ok(())
        })
        .unwrap();
    let v_after = View::read(&w.store).unwrap();
    assert_eq!(stage(&v_after, "fp"), stage(&v, "fp"));
    assert_eq!(v_after.states, v.states);
    let _ = fs::remove_file(&marker);
    let _ = fs::remove_dir_all(&w.root);
}

#[test]
fn stopped_and_lost_runs_count_their_tokens() {
    use std::sync::atomic::{AtomicUsize, Ordering};
    let w = world("stopped-lost-tokens", vec![card("t", "P1")], |p| p.tries = 4);

    // 1. A running worker stopped by the player preserves its SlotLive token spend on Event::Stopped.
    let noop = Scripted { calls: Mutex::new(Vec::new()), act: |id: &str, _: &Request, _| worked(id) };
    let mut crash_work = Driver { agents: &noop, crash: vec![JobKind::Work], jobs: vec![] };
    tick(&w.store, &mut crash_work).unwrap();
    let job_id = View::read(&w.store).unwrap().states[0].running.as_ref().unwrap().job.clone();
    w.store.locked(|w| {
        w.set_slot_live("slot-1", &wc_orch::store::SlotLive { job: job_id, started_at: 1, tokens: 32_000, ..Default::default() });
        Ok(())
    }).unwrap();
    commands::stop(&w.store, &card_id("t")).unwrap();
    assert!(w.store.slot_live("slot-1").is_none(), "stop clears SlotLive after recording its spend");
    assert_eq!(commands::status(&w.store, None).unwrap().cards[0].spent.tokens, 32_000);

    // 2. A run whose agent errors partway through leaves SlotLive for runner::tick to capture on Event::Lost,
    // and its spend sums with the subsequent winning run when the card finishes.
    commands::grant(&w.store, &card_id("t"), None).unwrap();
    struct FailOnce(AtomicUsize);
    impl Agents for FailOnce {
        fn run(&self, req: &Request, progress: &mut dyn FnMut(&Progress)) -> anyhow::Result<Report> {
            if self.0.fetch_add(1, Ordering::SeqCst) == 0 {
                progress(&Progress { line: None, turns: 2, tokens: 18_500, model: None });
                anyhow::bail!("agent stream broke");
            }
            write_commit(req.dir, "t.txt", "ok\n");
            Ok(Report { session: Some("sess-t".into()), last_message: "done".into(), tokens: 100_000, ..Default::default() })
        }
    }
    let agents = FailOnce(AtomicUsize::new(0));
    let mut launcher = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let err = tick(&w.store, &mut launcher).unwrap_err();
    assert_eq!(err.to_string(), "agent stream broke");
    settle(&w, &mut launcher);
    let st = commands::status(&w.store, None).unwrap();
    assert!(matches!(st.cards[0].state.stage, Stage::Done { landed: Some(_), .. }), "{:?}", st.cards[0].state.stage);
    assert_eq!(st.cards[0].state.tally.lost, 1);
    assert_eq!(st.cards[0].spent.tokens, 32_000 + 18_500 + 100_000);
    assert!(w.store.slot_live("slot-1").is_none());
    let _ = fs::remove_dir_all(&w.root);
}

#[test]
fn player_ok_flag_gates_both_code_changes_and_outputs_before_finishing() {
    use wc_orch::model::Gate;
    let mut code = card("code-ok", "P0");
    code.player = true;
    let mut rep = card("rep-ok", "P1");
    rep.player = true;
    let w = world("player-ok-flag", vec![code, rep], |_| {});
    let agents = Scripted {
        calls: Mutex::new(Vec::new()),
        act: |id, req, _| {
            if id == "code-ok" {
                write_commit(req.dir, "code.txt", "ok\n");
            } else {
                fs::write(req.outputs_dir.unwrap().join("summary.md"), "# Summary\n").unwrap();
            }
            worked(id)
        },
    };
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let v1 = settle(&w, &mut l);
    assert_eq!(*stage(&v1, "code-ok"), Stage::Gate { gate: Gate::Player });
    assert_eq!(*stage(&v1, "rep-ok"), Stage::Gate { gate: Gate::Player });
    assert!(!w.repo.join("code.txt").exists(), "code change waits for OK before merging");

    let code_rev = v1.states[0].current_revision().unwrap().id.clone();
    let rep_rev = v1.states[1].current_revision().unwrap().id.clone();
    commands::approve(&w.store, &card_id("code-ok"), &code_rev).unwrap();
    commands::approve(&w.store, &card_id("rep-ok"), &rep_rev).unwrap();

    let v2 = settle(&w, &mut l);
    assert!(matches!(stage(&v2, "code-ok"), Stage::Done { landed: Some(_), applied: None }));
    assert_eq!(*stage(&v2, "rep-ok"), Stage::Done { landed: None, applied: None });
    assert!(w.repo.join("code.txt").exists());
    let _ = fs::remove_dir_all(&w.root);
}

#[test]
fn in_flight_work_reports_live_file_changes_before_and_after_commit() {
    use std::{io::{BufRead, BufReader, Write}, net::TcpStream, time::Duration};
    use wc_orch::{
        agent::Line,
        machine::{DiffStat, WorktreeChanges},
        serve,
    };
    let w = world("live-file-changes", vec![card("c1", "P1")], |_| {});
    struct LiveCheck<'a>(&'a Store);
    impl Agents for LiveCheck<'_> {
        fn run(&self, req: &Request, progress: &mut dyn FnMut(&Progress)) -> anyhow::Result<Report> {
            let status = || commands::status(self.0, None).unwrap();
            let clean = status().with_worktree_changes(self.0);
            assert_eq!(clean.cards[0].live.as_ref().unwrap().changes, None, "clean worktree");
            let job = &clean.cards[0].state.running.as_ref().unwrap().job;
            let claim: serde_json::Value = serde_json::from_slice(&fs::read(self.0.pid_path(job))?)?;
            let owner: wc_orch::os::Process = serde_json::from_value(claim["process"].clone())?;
            assert_ne!(owner.pid(), std::process::id());
            assert!(owner.alive()?);

            // An edit notification updates progress alone. The board also sees the silent write.
            fs::write(req.dir.join("shared.txt"), "changed\nadded\n")?;
            progress(&Progress { line: Some(Line::Edited("shared.txt".into())), turns: 1, tokens: 1000, model: None });
            fs::write(req.dir.join("fresh.txt"), "one\ntwo\nthree\n")?;
            let plain = status();
            let live = plain.cards[0].live.as_ref().unwrap();
            assert_eq!(live.progress.tokens, 1000);
            assert_eq!(live.changes, None);
            let board = plain.with_worktree_changes(self.0);
            let dirty = DiffStat { files: 2, added: 5, removed: 1 };
            assert_eq!(board.cards[0].live.as_ref().unwrap().changes, Some(WorktreeChanges { commits: 0, total: dirty, uncommitted: dirty }));
            // The card view names those files before the first commit.
            let files = |d: &commands::CardDetail| d.uncommitted.iter().map(|f| (f.path.clone(), f.added, f.removed)).collect::<Vec<_>>();
            let before = commands::card(self.0, &card_id("c1"))?;
            assert!(before.branch.commits.is_empty(), "{:?}", before.branch);
            assert_eq!(files(&before), [("fresh.txt".to_string(), 3, 0), ("shared.txt".to_string(), 2, 1)]);

            let index = req.dir.join(git(req.dir, &["rev-parse", "--git-path", "index"])?);
            let saved = index.with_extension("saved");
            fs::rename(&index, &saved)?;
            let failed = board.with_worktree_changes(self.0);
            assert_eq!(failed.cards[0].live.as_ref().unwrap().changes, None, "Git failure clears the snapshot");
            fs::rename(saved, index)?;

            // No more stdout. A commit and a new dirty delta must still reach the board.
            git(req.dir, &["add", "-A"])?;
            git(req.dir, &["commit", "-q", "-m", "mid-turn"])?;
            fs::write(req.dir.join("shared.txt"), "changed\nadded\nmore\n")?;
            let port = serve::spawn(serve::Board { root: self.0.root.clone(), repo: req.dir.into(), token: None, fixture: None })?;
            let mut stream = TcpStream::connect(("127.0.0.1", port))?;
            stream.set_read_timeout(Some(Duration::from_secs(5)))?;
            stream.write_all(b"GET /api/events HTTP/1.1\r\n\r\n")?;
            let frame = BufReader::new(stream).lines().map_while(Result::ok).find(|l| l.starts_with("data: ")).unwrap();
            let snapshot: serde_json::Value = serde_json::from_str(frame.trim_start_matches("data: "))?;
            let live = &snapshot["cards"][0]["live"];
            assert_eq!(live["last_line"], "shared.txt");
            let mixed = WorktreeChanges {
                commits: 1,
                total: DiffStat { files: 2, added: 6, removed: 1 },
                uncommitted: DiffStat { files: 1, added: 1, removed: 0 },
            };
            assert_eq!(live["changes"], serde_json::to_value(mixed)?);
            // The card view reads the worktree's commit and its remaining edit against one HEAD.
            let after = commands::card(self.0, &card_id("c1"))?;
            assert_eq!(after.branch.commits.iter().map(|(_, s)| s.as_str()).collect::<Vec<_>>(), ["mid-turn"]);
            assert!(after.branch.diffstat.contains("fresh.txt") && after.branch.diffstat.contains("shared.txt"), "{}", after.branch.diffstat);
            assert_eq!(files(&after), [("shared.txt".to_string(), 1, 0)]);

            Ok(Report { session: Some("sess-c1".into()), last_message: "done".into(), tokens: 2500, ..Default::default() })
        }
    }
    let agents = LiveCheck(&w.store);
    let mut l = Driver { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    assert!(matches!(stage(&v, "c1"), Stage::Done { landed: Some(_), applied: None }));

    let rev = &v.states[0].current_revision().unwrap().revision;
    assert_eq!(rev.ahead, 2, "mid-turn commit + orchestrator WIP commit");
    assert_eq!(rev.diff, DiffStat { files: 2, added: 6, removed: 1 }, "final revision persists committed diffstat");
    let _ = fs::remove_dir_all(&w.root);
}

#[test]
fn editing_brief_reaches_resumed_worker_and_reviewer() {
    let mut t = card("c1", "P1");
    t.title = "Original title".into();
    t.notes = Some("Original brief".into());
    t.roles.reviewer = Some("claude".into());
    let w = world("edit-brief-resumed", vec![t], |p| p.tries = 5);

    struct PromptRecorder {
        prompts: Mutex<Vec<(String, Option<String>, String)>>,
    }
    impl Agents for PromptRecorder {
        fn run(&self, req: &Request, _: &mut dyn FnMut(&Progress)) -> anyhow::Result<Report> {
            let mut log = self.prompts.lock().unwrap();
            let role_calls = log.iter().filter(|(w, _, _)| w == req.worker).count();
            log.push((req.worker.to_string(), req.resume.map(String::from), req.prompt.to_string()));
            drop(log);
            if req.worker == "claude" {
                let last_message = if role_calls < 2 { must_fix("needs tweak", "adjust detail") } else { approve("looks good") };
                Ok(Report { session: Some("rev-c1".into()), last_message, ..Default::default() })
            } else {
                write_commit(req.dir, &format!("round-{role_calls}.txt"), "ok\n");
                Ok(Report { session: Some("work-c1".into()), last_message: format!("round {role_calls}"), ..Default::default() })
            }
        }
    }

    let agents = PromptRecorder { prompts: Mutex::new(Vec::new()) };
    let mut launcher = Driver { agents: &agents, crash: vec![], jobs: vec![] };

    // Step through Work 1 -> Check 1 -> Review 1 (must_fix) so both worker and reviewer hold sessions.
    for _ in 0..3 {
        tick(&w.store, &mut launcher).unwrap();
    }
    collect(&w, &mut launcher).unwrap();
    assert_eq!(*stage(&View::read(&w.store).unwrap(), "c1"), Stage::Work);

    // Edit the brief while idle in Stage::Work before round 2 launches.
    commands::edit_brief(&w.store, &card_id("c1"), Some("Updated title"), Some("Updated requirement")).unwrap();

    // Settle the rest: Work 2 -> Check 2 -> Review 2 (must_fix, no further brief edit) -> Work 3 -> Check 3 -> Review 3 (approve) -> Merge -> Done.
    let v = settle(&w, &mut launcher);
    assert!(matches!(stage(&v, "c1"), Stage::Done { landed: Some(_), .. }), "{:?}", stage(&v, "c1"));

    let log = agents.prompts.lock().unwrap();
    let work_prompts: Vec<_> = log.iter().filter(|(w, _, _)| w != "claude").collect();
    let rev_prompts: Vec<_> = log.iter().filter(|(w, _, _)| w == "claude").collect();
    assert_eq!(work_prompts.len(), 3, "expected 3 work rounds: {work_prompts:?}");
    assert_eq!(rev_prompts.len(), 3, "expected 3 review rounds: {rev_prompts:?}");

    // Round 1 (fresh): saw original brief.
    assert!(work_prompts[0].1.is_none());
    assert!(work_prompts[0].2.contains("Original brief"));
    assert!(rev_prompts[0].1.is_none());
    assert!(rev_prompts[0].2.contains("Original brief"));

    // Round 2 (resumed after brief edit): both worker and reviewer receive Updated spec.
    assert_eq!(work_prompts[1].1.as_deref(), Some("work-c1"));
    assert!(work_prompts[1].2.contains("## Updated spec") && work_prompts[1].2.contains("Updated requirement") && work_prompts[1].2.contains("Updated title"), "{}", work_prompts[1].2);
    assert_eq!(rev_prompts[1].1.as_deref(), Some("rev-c1"));
    assert!(rev_prompts[1].2.contains("## Updated spec") && rev_prompts[1].2.contains("Updated requirement") && rev_prompts[1].2.contains("Updated title"), "{}", rev_prompts[1].2);

    // Round 3 (resumed with NO further brief edit): neither repeats Updated spec.
    assert_eq!(work_prompts[2].1.as_deref(), Some("work-c1"));
    assert!(!work_prompts[2].2.contains("## Updated spec"), "unchanged brief must not repeat: {}", work_prompts[2].2);
    assert_eq!(rev_prompts[2].1.as_deref(), Some("rev-c1"));
    assert!(!rev_prompts[2].2.contains("## Updated spec"), "unchanged brief must not repeat: {}", rev_prompts[2].2);

    // Merge commit reflects the updated title.
    let merge_msg = git(&w.repo, &["log", "-1", "--format=%s"]).unwrap();
    assert!(merge_msg.contains("Updated title"), "{merge_msg}");

    let _ = fs::remove_dir_all(&w.root);
}
