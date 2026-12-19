//! The whole engine against a real git repository: the real runner, scheduler, journal and job
//! executors, with scripted agents and a check that fails while a `BUG` file exists.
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
    model::{Policy, QueueFile, Task},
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
            // Passes only once `{base}` has become the real base branch.
            ["git", "rev-parse", "--verify", "-q", "{base}"].map(String::from).to_vec(),
        ],
        after_land: vec![],
        ..Policy::default()
    };
    tune(&mut policy);
    let store = Store::open(root.join("orch")).unwrap();
    fs::write(root.join("orch/queue.toml"), toml::to_string(&QueueFile { policy, tasks }).unwrap()).unwrap();
    World { root, repo, store }
}

fn card(id: &str, prio: &str) -> Task {
    Task { id: id.into(), title: id.into(), priority: prio.into(), ..Default::default() }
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

fn write_commit(dir: &Path, file: &str, body: &str) {
    fs::write(dir.join(file), body).unwrap();
    git(dir, &["add", "-A"]).unwrap();
    git(dir, &["commit", "-q", "-m", file]).unwrap();
}

/// Runs each job to completion inside `launch`, so a tick is one deterministic step.
struct Inline<'a> {
    agents: &'a dyn Agents,
    /// Jobs of these kinds die without a result.
    crash: Vec<JobKind>,
    jobs: Vec<(JobKind, Vec<String>)>,
}

impl Launcher for Inline<'_> {
    fn launch(&mut self, store: &Store, job: &JobSpec) -> anyhow::Result<()> {
        self.jobs.push((job.kind, job.cards.iter().map(|c| c.id.clone()).collect()));
        if !self.crash.contains(&job.kind) {
            exec::run(store, job, self.agents)?;
        }
        Ok(())
    }

    fn alive(&mut self, _: &Store, _: &str) -> bool {
        false
    }
}

/// Tick until a tick starts nothing: every card has landed or waits on something no job can change.
fn settle(w: &World, launcher: &mut Inline) -> View {
    for _ in 0..60 {
        let before = launcher.jobs.len();
        runner::tick(&w.store, launcher, None).unwrap();
        if launcher.jobs.len() == before {
            return View::read(&w.store).unwrap();
        }
    }
    panic!("did not settle; jobs: {:?}", launcher.jobs);
}

fn stage<'a>(v: &'a View, id: &str) -> &'a Stage {
    &v.states[v.queue.tasks.iter().position(|t| t.id == id).unwrap()].stage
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
    c.depends_on = vec!["a".into()];
    let w = world("flow", vec![a, card("b", "P1"), c, card("x", "P1")], |_| {});
    let reviews = std::sync::atomic::AtomicUsize::new(0);
    let agents = Scripted {
        calls: Mutex::new(Vec::new()),
        act: |id: &str, req: &Request, n: usize| {
            let dir = req.dir;
            if req.prompt.starts_with("You review") {
                // The first review demands a fix; the second approves.
                let first = reviews.fetch_add(1, std::sync::atomic::Ordering::SeqCst) == 0;
                let v = if first { r#"{"verdict":"must_fix","must_fix":["say why"]}"# } else { r#"{"verdict":"approve"}"# };
                return Report { last_message: v.into(), ..Default::default() };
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
                // b and x both rewrite shared.txt; whichever lands second conflicts.
                ("b", 0) | ("x", 0) => write_commit(dir, "shared.txt", &format!("{id}\n")),
                _ => write_commit(dir, &format!("{id}.txt"), &format!("{id} run {n}\n")),
            });
            worked(id)
        },
    };
    let mut l = Inline { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);

    for id in ["a", "b", "c", "x"] {
        assert!(matches!(stage(&v, id), Stage::Landed { .. }), "{id}: {:?}\njobs {:?}", stage(&v, id), l.jobs);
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
    let mut l = Inline { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    assert!(v.states.iter().all(|s| matches!(s.stage, Stage::Landed { .. })), "{:?}", l.jobs);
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
    let mut l = Inline { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    let Stage::Decide { reason } = stage(&v, "s") else { panic!("{:?}", stage(&v, "s")) };
    assert!(reason.contains("Checks failed"));
    let work_runs = l.jobs.iter().filter(|j| j.0 == JobKind::Work).count();
    assert_eq!(work_runs, 3, "exactly the budget: {:?}", l.jobs);

    commands::grant(&w.store, "s", Some("delete BUG".into())).unwrap();
    let v = settle(&w, &mut l);
    assert!(matches!(stage(&v, "s"), Stage::Landed { .. }), "{:?}", stage(&v, "s"));
}

#[test]
fn jobs_that_die_cost_tries_and_end_with_the_player() {
    let w = world("crash", vec![card("d", "P1")], |p| p.tries = 3);
    let agents = Scripted { calls: Mutex::new(Vec::new()), act: |id: &str, req: &Request, _| {
        write_commit(req.dir, "d.txt", "d\n");
        worked(id)
    } };
    let mut l = Inline { agents: &agents, crash: vec![JobKind::Check], jobs: vec![] };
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
    let mut l = Inline { agents: &agents, crash: vec![], jobs: vec![] };
    w.store.set_paused(true).unwrap();
    runner::tick(&w.store, &mut l, None).unwrap();
    assert!(l.jobs.is_empty());
    let s = commands::status(&w.store, None).unwrap();
    assert_eq!(s.cards[0].waiting.as_deref(), Some("paused"));
    commands::stop(&w.store, "p").unwrap();
    w.store.set_paused(false).unwrap();
    let v = settle(&w, &mut l);
    assert_eq!(*stage(&v, "p"), Stage::Parked);
    assert!(l.jobs.is_empty());
    let _ = fs::remove_dir_all(&w.root);
}

#[test]
fn stopping_a_running_worker_keeps_its_edits_and_frees_its_slot() {
    let w = world("stopwork", vec![card("s", "P1")], |_| {});
    let agents = Scripted { calls: Mutex::new(Vec::new()), act: |id: &str, _: &Request, _| worked(id) };
    // The work job is launched but its process never gets to report: it is still "running".
    let mut l = Inline { agents: &agents, crash: vec![JobKind::Work], jobs: vec![] };
    runner::tick(&w.store, &mut l, None).unwrap();
    let pool = w.root.join("pool");
    let dir = wc_orch::git::prepare(&w.repo, &pool, "slot-1", "main", Some("orch/s")).unwrap();
    fs::write(dir.join("half-done.txt"), "wip\n").unwrap();

    commands::stop(&w.store, "s").unwrap();
    let v = View::read(&w.store).unwrap();
    assert_eq!(*stage(&v, "s"), Stage::Parked);
    assert!(!v.states[0].holds_slot());
    assert!(git(&w.repo, &["show", "orch/s:half-done.txt"]).is_ok(), "the edit is committed on the branch");
}

#[test]
fn a_failed_push_still_lands() {
    let w = world("push", vec![card("p", "P1")], |p| p.push = true);
    let agents = Scripted { calls: Mutex::new(Vec::new()), act: |id: &str, req: &Request, _| {
        write_commit(req.dir, "p.txt", "p\n");
        worked(id)
    } };
    let mut l = Inline { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    assert!(matches!(stage(&v, "p"), Stage::Landed { .. }));
    assert!(w.store.feed_tail("p", 5).iter().any(|f| f.msg.starts_with("Landed but not pushed")));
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
    let mut l = Inline { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    let a = &v.states[0];
    assert!(matches!(&a.stage, Stage::BaseBroken { report, .. } if report.contains("BUG")), "{:?}", a.stage);
    assert_eq!(a.remaining, Policy::default().tries - 1, "only the first work run spent a try");
    assert_eq!(agents.calls.lock().unwrap().len(), 1, "the worker ran once and heard nothing of base's failure");

    git(&w.repo, &["rm", "-q", "BUG"]).unwrap();
    git(&w.repo, &["commit", "-q", "-m", "fix base"]).unwrap();
    commands::grant(&w.store, "a", None).unwrap();
    let v = settle(&w, &mut l);
    assert!(matches!(v.states[0].stage, Stage::Landed { .. }), "{:?}\njobs {:?}", v.states[0].stage, l.jobs);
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
        let mut l = Inline { agents: &agents, crash: vec![], jobs: vec![] };
        runner::tick(&w.store, &mut l, None).unwrap();
        runner::tick(&w.store, &mut l, None).unwrap();
        let v = View::read(&w.store).unwrap();
        assert_eq!(v.states[0].tally.lost, 0, "{name}: the probe crashed");
        match broken {
            true => assert!(matches!(stage(&v, "a"), Stage::BaseBroken { .. }), "{name}: {:?}", stage(&v, "a")),
            false => assert_eq!(*stage(&v, "a"), Stage::Work, "{name}: base's other failure excused the card"),
        }
        let _ = fs::remove_dir_all(&w.root);
    }
}

/// Bring `ids` to Ready on branches of their own.
fn ready(w: &World, ids: &[&str]) {
    use wc_orch::machine::{Event, Outcome};
    for id in ids {
        let dir = wc_orch::git::prepare(&w.repo, &w.root.join("pool"), "slot-1", "main", Some(&format!("orch/{id}"))).unwrap();
        write_commit(&dir, &format!("{id}.txt"), "ok\n");
        let head = git(&dir, &["rev-parse", "HEAD"]).unwrap();
        git(&dir, &["checkout", "-q", "--detach"]).unwrap();
        for e in [
            Event::Launched { job: format!("w-{id}"), kind: JobKind::Work, slot: "slot-1".into() },
            Event::Finished { job: format!("w-{id}"), outcome: Outcome::Worked { session: None, head: head.clone(), summary: String::new(), attachments: vec![], outputs: vec![] }, tokens: 0 },
            Event::Launched { job: format!("c-{id}"), kind: JobKind::Check, slot: "slot-1".into() },
            Event::Finished { job: format!("c-{id}"), outcome: Outcome::Passed { base: "an older base".into(), head }, tokens: 0 },
        ] {
            w.store.record(id, e).unwrap();
        }
    }
}

#[test]
fn stopping_one_card_of_a_merge_batch_costs_the_others_nothing() {
    let w = world("batch-stop", vec![card("a", "P1"), card("b", "P1")], |_| {});
    ready(&w, &["a", "b"]);
    let agents = Scripted { calls: Mutex::new(Vec::new()), act: |id: &str, _: &Request, _| worked(id) };
    // The merge is launched but never reports: it is still running when the player stops `a`.
    let mut l = Inline { agents: &agents, crash: vec![JobKind::Merge], jobs: vec![] };
    let before = View::read(&w.store).unwrap().states[1].remaining;
    runner::tick(&w.store, &mut l, None).unwrap();
    assert_eq!(l.jobs, vec![(JobKind::Merge, vec!["a".to_string(), "b".to_string()])]);

    commands::stop(&w.store, "a").unwrap();
    l.crash.clear();
    let v = settle(&w, &mut l);
    assert_eq!(*stage(&v, "a"), Stage::Parked);
    assert!(matches!(stage(&v, "b"), Stage::Landed { .. }), "{:?}", stage(&v, "b"));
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
    let journal = w.store.root.join("journal").join("a.jsonl");
    w.store
        .edit_queue(|q| {
            q.policy.checks = vec![vec!["cmd".into(), "/C".into(), format!("type {} >> {}", stop.display(), journal.display())]];
            Ok(())
        })
        .unwrap();
    let base = git(&w.repo, &["rev-parse", "main"]).unwrap();
    let agents = Scripted { calls: Mutex::new(Vec::new()), act: |id: &str, _: &Request, _| worked(id) };
    let mut l = Inline { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    assert_eq!(l.jobs, vec![(JobKind::Merge, vec!["a".to_string()])]);
    assert_eq!(*stage(&v, "a"), Stage::Parked);
    assert_eq!(git(&w.repo, &["rev-parse", "main"]).unwrap(), base, "a stopped card landed");
}

/// A player's answer binds the reviewer too, not only the worker it was given to; the review runs
/// on the card's reviewer agent and model.
#[test]
fn the_reviewer_hears_the_players_answers() {
    let mut t = card("r", "P1");
    t.roles.reviewer = Some("agy".into());
    t.roles.review_model = Some("gemini-x".into());
    let w = world("review-answer", vec![t], |_| {});
    commands::stop(&w.store, "r").unwrap();
    commands::grant(&w.store, "r", Some("Keep the pack tests".into())).unwrap();
    let agents = Scripted {
        calls: Mutex::new(Vec::new()),
        act: |id: &str, req: &Request, _| {
            if req.prompt.starts_with("You review") {
                assert_eq!((req.worker, req.model), ("agy", Some("gemini-x")));
                return Report { last_message: r#"{"verdict":"approve"}"#.into(), ..Default::default() };
            }
            assert_eq!((req.worker, req.model), ("codex", None));
            write_commit(req.dir, "r.txt", "r\n");
            worked(id)
        },
    };
    let mut l = Inline { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    assert!(matches!(stage(&v, "r"), Stage::Landed { .. }), "{:?}", stage(&v, "r"));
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
                    last_message: r#"{"verdict":"approve","summary":"Looks clean and matches the spec."}"#.into(),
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
    let mut l = Inline { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    assert!(matches!(stage(&v, "sum"), Stage::Landed { .. }), "{:?}", stage(&v, "sum"));
    let detail = commands::card(&w.store, "sum").unwrap();
    let worked = detail.journal.iter().find_map(|e| match &e.event {
        Event::Finished { outcome: Outcome::Worked { summary, .. }, .. } => Some(summary.as_str()),
        _ => None,
    });
    let approved = detail.journal.iter().find_map(|e| match &e.event {
        Event::Finished { outcome: Outcome::Approved { summary, .. }, .. } => Some(summary.as_str()),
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
    let mut l = Inline { agents: &Talking, crash: vec![], jobs: vec![] };
    runner::tick(&w.store, &mut l, None).unwrap();
    let feed = w.store.feed_tail("talk", 20);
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
    let att1 = commands::attach(&w.store, "img", "before.png", png1).unwrap();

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
                return Ok(Report { last_message: r#"{"verdict":"approve"}"#.into(), ..Default::default() });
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
    let mut l = Inline { agents: &rec, crash: vec![], jobs: vec![] };

    // Tick 1: work run 1 (fresh session) gets att1.
    runner::tick(&w.store, &mut l, None).unwrap();
    // Tick 2: check fails -> stage returns to Work.
    runner::tick(&w.store, &mut l, None).unwrap();
    // Tick 3: work run 2 (resumed, no new image) gets NO attachments.
    runner::tick(&w.store, &mut l, None).unwrap();
    // Stop card, attach a second image, grant, and settle to Landed.
    commands::stop(&w.store, "img").unwrap();
    let att2 = commands::attach(&w.store, "img", "after.png", png2).unwrap();
    commands::grant(&w.store, "img", Some("check the new screenshot".into())).unwrap();
    let v = settle(&w, &mut l);
    assert!(matches!(stage(&v, "img"), Stage::Landed { .. }), "{:?}", stage(&v, "img"));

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

/// Follow-up reviews resume the reviewer's own session in the same slot, inspect only the
/// incremental diff since the last reviewed commit, and carry prior `must_fix` and `backlog` items.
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
                let mut log = self.reviews.lock().unwrap();
                let round = log.len();
                log.push((req.resume.map(String::from), req.prompt.to_string()));
                drop(log);
                let msg = if round == 0 {
                    r#"{"verdict":"must_fix","summary":"needs fix","must_fix":["remove duplicate constant"],"backlog":["later cleanup"]}"#
                } else {
                    r#"{"verdict":"approve","summary":"clean now"}"#
                };
                return Ok(Report { session: Some("sess-rev".into()), last_message: msg.into(), ..Default::default() });
            }
            let name = if req.resume.is_some() { "v2.txt" } else { "v1.txt" };
            write_commit(req.dir, name, "ok\n");
            Ok(worked("revpersist"))
        }
    }
    let agents = RevAgents { reviews: &review_calls };
    let mut l = Inline { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    assert!(matches!(stage(&v, "revpersist"), Stage::Landed { .. }), "{:?}", stage(&v, "revpersist"));

    let calls = review_calls.lock().unwrap();
    assert_eq!(calls.len(), 2, "expected 2 review rounds: {calls:?}");
    assert_eq!(calls[0].0, None, "first review starts fresh");
    assert_eq!(calls[1].0.as_deref(), Some("sess-rev"), "second review resumes the same reviewer session");
    assert!(calls[1].1.contains("remove duplicate constant"), "carries prior must_fix");
    assert!(calls[1].1.contains("later cleanup"), "carries prior backlog");
    assert!(calls[1].1.contains("..HEAD") && !calls[1].1.contains("main...HEAD"), "uses incremental diff range: {}", calls[1].1);
    let _ = fs::remove_dir_all(&w.root);
}

#[test]
fn player_block_holds_a_ready_card_until_its_blocker_lands_and_unblock_releases_waiting_work() {
    let w = world("dynamic-block", vec![card("a", "P0"), card("b", "P1"), card("c", "P1")], |_| {});
    // `a` is already Ready to merge; the player blocks `a` on `b` and `c` on `b`.
    ready(&w, &["a"]);
    commands::add_blocker(&w.store, "a", "b").unwrap();
    commands::add_blocker(&w.store, "c", "b").unwrap();

    // Unblocking `c` lets `c` start right away alongside `b`, while `a` still waits for `b` to land.
    commands::remove_blocker(&w.store, "c", "b").unwrap();
    let agents = Scripted {
        calls: Mutex::new(Vec::new()),
        act: |id, req, _| {
            write_commit(req.dir, &format!("{id}.txt"), "ok\n");
            worked(id)
        },
    };
    let mut l = Inline { agents: &agents, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);
    for id in ["a", "b", "c"] {
        assert!(matches!(stage(&v, id), Stage::Landed { .. }), "{id}: {:?}", stage(&v, id));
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
fn player_delivery_card_reaches_delivered_and_revise_resumes_with_new_job_dir() {
    use wc_orch::{
        machine::{Event, Outcome},
        model::Deliver,
    };
    let mut t = card("inv", "P1");
    t.deliver = Deliver::Player;
    // Even if a reviewer is configured, player cards never enter Check/Review/Merge.
    t.roles.reviewer = Some("claude".into());
    let w = world("player-deliver", vec![t], |_| {});
    let base_before = git(&w.repo, &["rev-parse", "main"]).unwrap();

    // Track (resume, outputs_dir, prompt) across turns.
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
                // Run 0: writes nothing -> spends a try and gets feedback about $WC_ORCH_OUTPUTS.
                0 => Ok(Report { session: Some("sess-inv".into()), last_message: "oops empty".into(), ..Default::default() }),
                // Run 1: writes report.md and mockup.html with NO git commits -> Delivered.
                1 => {
                    fs::write(out_dir.join("report.md"), "# Findings v1\n").unwrap();
                    fs::write(out_dir.join("mockup.html"), "<h1>Mockup</h1>").unwrap();
                    Ok(Report { session: Some("sess-inv".into()), last_message: "Delivered v1".into(), ..Default::default() })
                }
                // Run 2 (after revise grant): seeded with v1 files, updates report.md and adds chart.png.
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
    let mut l = Inline { agents: &agent, crash: vec![], jobs: vec![] };
    let v = settle(&w, &mut l);

    assert_eq!(*stage(&v, "inv"), Stage::Delivered);
    assert!(!v.states[0].holds_slot(), "Delivered holds no slot");
    assert!(l.jobs.iter().all(|(k, _)| *k == JobKind::Work), "never runs Check/Review/Merge: {:?}", l.jobs);
    assert_eq!(l.jobs.len(), 2, "empty turn + delivered turn");
    assert_eq!(git(&w.repo, &["rev-parse", "main"]).unwrap(), base_before, "base never moves");

    let job_v1 = v.states[0].last_work_job.clone().expect("recorded last_work_job");
    assert_eq!(w.store.list_outputs("inv", &job_v1), vec!["mockup.html", "report.md"]);
    let detail_v1 = commands::card(&w.store, "inv").unwrap();
    let recorded_v1 = detail_v1.journal.iter().rev().find_map(|e| match &e.event {
        Event::Finished { outcome: Outcome::Worked { outputs, .. }, .. } => Some(outputs.clone()),
        _ => None,
    });
    assert_eq!(recorded_v1, Some(vec!["mockup.html".to_string(), "report.md".to_string()]));

    // Revise via grant with an answer: resumes same session and produces a fresh seeded job dir.
    commands::grant(&w.store, "inv", Some("add chart.png and expand report".into())).unwrap();
    let v2 = settle(&w, &mut l);
    assert_eq!(*stage(&v2, "inv"), Stage::Delivered);
    assert_eq!(l.jobs.len(), 3);
    assert!(l.jobs.iter().all(|(k, _)| *k == JobKind::Work));

    let job_v2 = v2.states[0].last_work_job.clone().expect("v2 last_work_job");
    assert_ne!(job_v2, job_v1, "revise gets a fresh job outputs dir");
    // v1 dir stayed frozen while v2 holds the updated revision.
    assert_eq!(w.store.read_output("inv", &job_v1, "report.md").unwrap().0, b"# Findings v1\n");
    assert_eq!(w.store.read_output("inv", &job_v2, "report.md").unwrap().0, b"# Findings v2\nWith chart.\n");
    assert_eq!(w.store.list_outputs("inv", &job_v2), vec!["chart.png", "mockup.html", "report.md"]);

    let log = turns.lock().unwrap();
    assert_eq!(log.len(), 3);
    assert_eq!(log[0].0, None);
    assert_eq!(log[1].0.as_deref(), Some("sess-inv"));
    assert!(log[1].2.to_lowercase().contains("you delivered nothing in $wc_orch_outputs"), "{}", log[1].2);
    assert_eq!(log[2].0.as_deref(), Some("sess-inv"), "revise resumes same session");
    assert!(log[2].2.contains("add chart.png and expand report"), "{}", log[2].2);
    assert_ne!(log[1].1, log[2].1, "revise passes a new outputs dir");

    // Dismiss via archive and clean up via delete.
    commands::archive(&w.store, "inv").unwrap();
    assert_eq!(commands::status(&w.store, None).unwrap().cards[0].state.stage, Stage::Archived);
    commands::delete(&w.store, "inv").unwrap();
    assert!(!w.store.outputs_card_dir("inv").exists());
    let _ = fs::remove_dir_all(&w.root);
}

#[test]
fn stopped_and_lost_runs_count_their_tokens() {
    use std::sync::atomic::{AtomicUsize, Ordering};
    let w = world("stopped-lost-tokens", vec![card("t", "P1")], |p| p.tries = 4);

    // 1. A running worker stopped by the player preserves its SlotLive token spend on Event::Stopped.
    let noop = Scripted { calls: Mutex::new(Vec::new()), act: |id: &str, _: &Request, _| worked(id) };
    let mut crash_work = Inline { agents: &noop, crash: vec![JobKind::Work], jobs: vec![] };
    runner::tick(&w.store, &mut crash_work, None).unwrap();
    let job_id = View::read(&w.store).unwrap().states[0].running.as_ref().unwrap().job.clone();
    w.store.set_slot_live(
        "slot-1",
        &wc_orch::store::SlotLive { job: job_id, pid: 0, started_at: 1, tokens: 32_000, ..Default::default() },
    );
    commands::stop(&w.store, "t").unwrap();
    assert!(w.store.slot_live("slot-1").is_none(), "stop clears SlotLive after recording its spend");
    assert_eq!(commands::status(&w.store, None).unwrap().cards[0].spent.tokens, 32_000);

    // 2. A run whose agent errors partway through leaves SlotLive for runner::tick to capture on Event::Lost,
    // and its spend sums with the subsequent winning run when the card lands.
    commands::grant(&w.store, "t", None).unwrap();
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
    struct Resilient<'a> {
        agents: &'a dyn Agents,
        jobs: Vec<JobKind>,
    }
    impl Launcher for Resilient<'_> {
        fn launch(&mut self, store: &Store, job: &JobSpec) -> anyhow::Result<()> {
            self.jobs.push(job.kind);
            // Real child processes exit non-zero on error; the runner detects `!alive` next tick.
            let _ = exec::run(store, job, self.agents);
            Ok(())
        }
        fn alive(&mut self, _: &Store, _: &str) -> bool {
            false
        }
    }
    let agents = FailOnce(AtomicUsize::new(0));
    let mut launcher = Resilient { agents: &agents, jobs: vec![] };
    for _ in 0..20 {
        let before = launcher.jobs.len();
        runner::tick(&w.store, &mut launcher, None).unwrap();
        if launcher.jobs.len() == before {
            break;
        }
    }
    let st = commands::status(&w.store, None).unwrap();
    assert!(matches!(st.cards[0].state.stage, Stage::Landed { .. }), "{:?}", st.cards[0].state.stage);
    assert_eq!(st.cards[0].state.tally.lost, 1);
    assert_eq!(st.cards[0].spent.tokens, 32_000 + 18_500 + 100_000);
    assert!(w.store.slot_live("slot-1").is_none());
    let _ = fs::remove_dir_all(&w.root);
}
