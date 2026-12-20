//! The broker with real processes: holders that are separate programs, killed holders, a real
//! cargo build under the wrapper. Each test runs its own broker on its own pipe. Holders keep
//! their tickets until the test opens their gate, and tests wait on the broker's own status, so
//! nothing depends on how fast a loaded machine starts a process.
#[macro_use]
extern crate wc_tickets;

use std::{
    fs,
    path::PathBuf,
    process::{Child, Command},
    sync::{
        Arc,
        atomic::{AtomicBool, AtomicU32, Ordering},
    },
    time::{Duration, Instant},
};

fn probe() -> PathBuf {
    let deps = std::env::current_exe().unwrap();
    deps.parent().unwrap().parent().unwrap().join("examples").join("probe.exe")
}

const TICKETS: &str = env!("CARGO_BIN_EXE_wc-tickets");

/// `program`, started outside the ticket setting this test runs in (`wc-dev cargo test` runs it
/// on the machine's tickets): each test sets exactly what it means.
fn fresh(program: impl AsRef<std::ffi::OsStr>) -> Command {
    let mut cmd = Command::new(program);
    for key in wc_tickets::ENV_VARS.iter().chain(&["CARGO_MAKEFLAGS", "MAKEFLAGS", "MFLAGS", "RUSTC_WRAPPER", "CARGO_BUILD_RUSTC_WRAPPER", "RUSTC_WORKSPACE_WRAPPER"]) {
        cmd.env_remove(key);
    }
    cmd
}
const PATIENCE: Duration = Duration::from_secs(20);

struct Broker {
    pipe: String,
    budget: Arc<AtomicU32>,
    admit: Arc<AtomicBool>,
    dir: PathBuf,
}

impl Drop for Broker {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.dir);
    }
}

fn broker(test: &str, budget: u32) -> Broker {
    let pipe = format!("wc-tickets-test-{test}-{}", std::process::id());
    let dir = std::env::temp_dir().join(&pipe);
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(dir.join("logs")).unwrap();
    let budget = Arc::new(AtomicU32::new(budget));
    let admit = Arc::new(AtomicBool::new(true));
    let (b, a, name) = (budget.clone(), admit.clone(), pipe.clone());
    std::thread::spawn(move || {
        wc_tickets::serve(&name, move || wc_tickets::Limits { budget: b.load(Ordering::SeqCst), admit: a.load(Ordering::SeqCst) })
    });
    let broker = Broker { pipe, budget, admit, dir };
    broker.until("the broker listens", |_| true);
    broker
}

impl Broker {
    fn hold(&self, tag: &str, min: u32, max: u32, priority: u8) -> Child {
        fresh(probe())
            .args(["hold", &min.to_string(), &max.to_string(), &priority.to_string()])
            .arg(self.dir.join(format!("gate-{tag}")))
            .arg(self.dir.join("logs").join(format!("{tag}.log")))
            .env(wc_tickets::PIPE_ENV, &self.pipe)
            .spawn()
            .unwrap()
    }

    fn release(&self, tag: &str) {
        fs::write(self.dir.join(format!("gate-{tag}")), "").unwrap();
    }

    /// Wait until the broker's status satisfies `ok`.
    fn until(&self, what: &str, ok: impl Fn(&wc_tickets::Status) -> bool) -> wc_tickets::Status {
        let deadline = Instant::now() + PATIENCE;
        loop {
            if let Ok(s) = wc_tickets::status(&self.pipe)
                && ok(&s)
            {
                return s;
            }
            assert!(Instant::now() < deadline, "waited too long for: {what}");
            std::thread::sleep(Duration::from_millis(10));
        }
    }

    /// (tag, start, end, tickets) for every holder that finished.
    fn runs(&self) -> Vec<(String, u128, u128, u32)> {
        let mut out = Vec::new();
        for e in fs::read_dir(self.dir.join("logs")).unwrap().flatten() {
            let text = fs::read_to_string(e.path()).unwrap_or_default();
            let lines: Vec<&str> = text.lines().collect();
            if lines.len() == 2 {
                let mut first = lines[0].split(' ');
                let start = first.next().unwrap().parse().unwrap();
                let n = first.next().unwrap().parse().unwrap();
                let tag = e.path().file_stem().unwrap().to_string_lossy().into_owned();
                out.push((tag, start, lines[1].parse().unwrap(), n));
            }
        }
        out
    }

    fn started(&self, tag: &str) -> Option<(u128, u32)> {
        let text = fs::read_to_string(self.dir.join("logs").join(format!("{tag}.log"))).ok()?;
        let mut first = text.lines().next()?.split(' ');
        Some((first.next()?.parse().ok()?, first.next()?.parse().ok()?))
    }
}

/// Most tickets in use at once across the runs.
fn peak(runs: &[(String, u128, u128, u32)]) -> u32 {
    let mut edges: Vec<(u128, i64)> = runs.iter().flat_map(|r| [(r.1, r.3 as i64), (r.2, -(r.3 as i64))]).collect();
    edges.sort_by_key(|&(t, d)| (t, d));
    let (mut now, mut top) = (0i64, 0i64);
    for (_, d) in edges {
        now += d;
        top = top.max(now);
    }
    top as u32
}

fn finish(children: Vec<Child>) {
    for mut c in children {
        assert!(c.wait().unwrap().success());
    }
}

#[test]
fn twelve_processes_get_exactly_the_budget_then_the_rest_as_tickets_return() {
    let b = broker("budget", 3);
    let kids: Vec<Child> = (0..12).map(|i| b.hold(&format!("h{i}"), 1, 1, 2)).collect();
    let s = b.until("three granted and nine waiting", |s| s.held == 3 && s.waiting == 9);
    assert_eq!(s.budget, 3);
    for i in 0..12 {
        b.release(&format!("h{i}"));
    }
    finish(kids);
    let runs = b.runs();
    assert_eq!(runs.len(), 12);
    assert!(peak(&runs) <= 3);
    b.until("every ticket back", |s| s.held == 0 && s.waiting == 0);
}

#[test]
fn a_killed_holder_returns_its_tickets() {
    let b = broker("killed", 3);
    let mut long: Vec<Child> = (0..3).map(|i| b.hold(&format!("long{i}"), 1, 1, 2)).collect();
    b.until("all three held", |s| s.held == 3);
    for c in &mut long[..2] {
        Command::new("taskkill").args(["/F", "/PID", &c.id().to_string()]).output().unwrap();
        c.wait().unwrap();
    }
    b.until("the killed holders' tickets back", |s| s.held == 1);
    // Needs two tickets: only the killed holders' can make that possible.
    let next = b.hold("next", 2, 2, 2);
    b.until("next holds two", |s| s.held == 3);
    b.release("next");
    b.release("long2");
    finish(vec![next, long.pop().unwrap()]);
}

#[test]
fn a_waiter_that_dies_before_its_grant_leaves_the_queue() {
    let b = broker("deadwaiter", 2);
    let holder = b.hold("holder", 2, 2, 2);
    b.until("holder holds both", |s| s.held == 2);
    let mut doomed = b.hold("doomed", 2, 2, 0);
    b.until("doomed queued", |s| s.waiting == 1);
    doomed.kill().unwrap();
    doomed.wait().unwrap();
    b.until("doomed gone from the queue", |s| s.waiting == 0);
    let after = b.hold("after", 2, 2, 2);
    b.until("after queued", |s| s.waiting == 1);
    b.release("holder");
    b.release("after");
    finish(vec![holder, after]);
    assert!(b.started("doomed").is_none());
}

#[test]
fn a_p0_waiter_goes_before_an_earlier_p2_waiter() {
    let b = broker("priority", 1);
    let holder = b.hold("holder", 1, 1, 2);
    b.until("holder holds", |s| s.held == 1);
    let p2 = b.hold("p2", 1, 1, 2);
    b.until("p2 queued", |s| s.waiting == 1);
    let p0 = b.hold("p0", 1, 1, 0);
    b.until("p0 queued after it", |s| s.waiting == 2);
    b.release("holder");
    b.until("one of them is served", |s| s.waiting == 1 && s.held == 1);
    let deadline = Instant::now() + PATIENCE;
    while b.started("p0").is_none() {
        assert!(Instant::now() < deadline && b.started("p2").is_none(), "p2 was served before p0");
        std::thread::sleep(Duration::from_millis(10));
    }
    assert!(b.started("p2").is_none());
    b.release("p0");
    b.release("p2");
    finish(vec![holder, p2, p0]);
}

#[test]
fn a_bigger_budget_applies_without_a_restart() {
    let b = broker("live", 1);
    let kids: Vec<Child> = (0..3).map(|i| b.hold(&format!("h{i}"), 1, 1, 2)).collect();
    b.until("one held, two waiting", |s| s.held == 1 && s.waiting == 2);
    b.budget.store(3, Ordering::SeqCst);
    b.until("all three held", |s| s.held == 3 && s.budget == 3);
    for i in 0..3 {
        b.release(&format!("h{i}"));
    }
    finish(kids);
}

#[test]
fn a_holder_takes_what_is_free_up_to_its_max() {
    let b = broker("max", 6);
    let first = b.hold("first", 1, 4, 2);
    b.until("first holds four", |s| s.held == 4);
    let second = b.hold("second", 1, 8, 2);
    b.until("second holds the other two", |s| s.held == 6);
    b.release("first");
    b.release("second");
    finish(vec![first, second]);
    assert_eq!((b.started("first").unwrap().1, b.started("second").unwrap().1), (4, 2));
}

#[test]
fn only_one_broker_serves_a_name() {
    let b = broker("single", 1);
    assert!(wc_tickets::serve(&b.pipe, || wc_tickets::Limits { budget: 1, admit: true }).is_err());
}

/// The translation for classic-jobserver tools: the wrapped program finds a jobserver holding
/// exactly its lease beyond the one ticket it implicitly owns.
#[test]
fn a_wrapped_program_sees_a_jobserver_of_exactly_its_lease() {
    let b = broker("translate", 5);
    let count = |max: u32, tag: &str| {
        let log = b.dir.join(format!("{tag}.count"));
        let ok = fresh(TICKETS)
            .arg(probe())
            .arg("jobserver")
            .arg(&log)
            .env(wc_tickets::PIPE_ENV, &b.pipe)
            .env(wc_tickets::RUSTC_MAX_ENV, max.to_string())
            .status()
            .unwrap()
            .success();
        assert!(ok);
        fs::read_to_string(log).unwrap().parse::<u32>().unwrap()
    };
    assert_eq!(count(3, "three"), 2);
    let hog = b.hold("hog", 4, 4, 2);
    b.until("hog holds four", |s| s.held == 4);
    assert_eq!(count(3, "busy"), 0, "only one ticket was free");
    b.release("hog");
    finish(vec![hog]);
}

/// Cargo itself, with every rustc wrapped: the compilers in flight never exceed the budget,
/// a budget of one still finishes, and a larger budget really runs more at once.
#[test]
fn a_real_cargo_build_runs_within_the_budget() {
    let b = broker("cargo", 2);
    let ws = b.dir.join("ws");
    let members: Vec<String> = (0..6).map(|i| format!("leaf{i}")).collect();
    fs::create_dir_all(ws.join("top/src")).unwrap();
    let deps: String = members.iter().map(|m| format!("{m} = {{ path = \"../{m}\" }}\n")).collect();
    fs::write(ws.join("Cargo.toml"), format!("[workspace]\nmembers = [\"top\", {}]\nresolver = \"2\"\n", members.iter().map(|m| format!("\"{m}\"")).collect::<Vec<_>>().join(", "))).unwrap();
    fs::write(ws.join("top/Cargo.toml"), format!("[package]\nname = \"top\"\nversion = \"0.1.0\"\nedition = \"2021\"\n[dependencies]\n{deps}")).unwrap();
    fs::write(ws.join("top/src/lib.rs"), members.iter().map(|m| format!("pub use {m}::f as {m};\n")).collect::<String>()).unwrap();
    for m in &members {
        fs::create_dir_all(ws.join(m).join("src")).unwrap();
        fs::write(ws.join(m).join("Cargo.toml"), format!("[package]\nname = \"{m}\"\nversion = \"0.1.0\"\nedition = \"2021\"\n")).unwrap();
        // Enough generic code that each compile lasts long enough to overlap.
        let body: String = (0..300).map(|i| format!("pub fn g{i}<T: Clone + std::fmt::Debug>(t: T) -> String {{ format!(\"{{:?}}{i}\", t.clone()) }}\n")).collect();
        fs::write(ws.join(m).join("src/lib.rs"), format!("{body}pub fn f() -> String {{ g0(1u8) }}\n")).unwrap();
    }
    let build = |budget: u32, tag: &str| {
        b.budget.store(budget, Ordering::SeqCst);
        b.until("the new budget", |s| s.budget == budget && s.held == 0);
        let logs = b.dir.join(tag);
        fs::create_dir_all(&logs).unwrap();
        let ok = fresh("cargo")
            .args(["build", "-q", "--offline", "-j", "16", "--manifest-path"])
            .arg(ws.join("Cargo.toml"))
            .env("CARGO_TARGET_DIR", b.dir.join(format!("target-{tag}")))
            .env("RUSTC_WRAPPER", TICKETS)
            .env(wc_tickets::NEXT_WRAPPER_ENV, probe())
            .env(wc_tickets::PIPE_ENV, &b.pipe)
            .env(wc_tickets::RUSTC_MAX_ENV, "1")
            .env("WC_PROBE_LOGS", &logs)
            .status()
            .unwrap()
            .success();
        assert!(ok, "cargo build under budget {budget}");
        let runs: Vec<(String, u128, u128, u32)> = fs::read_dir(&logs)
            .unwrap()
            .flatten()
            .filter_map(|e| {
                let t = fs::read_to_string(e.path()).ok()?;
                let l: Vec<&str> = t.lines().collect();
                Some((String::new(), l[0].split(' ').next()?.parse().ok()?, l[1].parse().ok()?, 1))
            })
            .collect();
        assert!(runs.len() >= 7, "every crate compiled through the wrapper: {}", runs.len());
        peak(&runs)
    };
    assert_eq!(build(1, "one"), 1);
    assert!(build(2, "two") <= 2);
    assert!(build(6, "six") > 2, "with room, cargo does run more compilers at once");
}

/// Run `wc-tickets <args>` against this test's broker, with extra environment; a run that
/// waits too long (as one stuck on tickets would) is killed and fails the test.
fn tickets(b: &Broker, args: &[&std::ffi::OsStr], env: &[(&str, &str)]) {
    let mut cmd = fresh(TICKETS);
    cmd.args(args).env(wc_tickets::PIPE_ENV, &b.pipe);
    for (k, v) in env {
        cmd.env(k, v);
    }
    let mut child = cmd.spawn().unwrap();
    let deadline = Instant::now() + PATIENCE;
    loop {
        if let Some(status) = child.try_wait().unwrap() {
            assert!(status.success());
            return;
        }
        if Instant::now() > deadline {
            let _ = child.kill();
            panic!("wc-tickets {args:?} never finished: stuck waiting for tickets");
        }
        std::thread::sleep(Duration::from_millis(10));
    }
}

fn read_num(path: &std::path::Path) -> u32 {
    fs::read_to_string(path).unwrap().trim().parse().unwrap()
}

/// A process holding the whole budget runs a nested compile: it draws from what its ancestor
/// exported and finishes, where asking the broker would wait forever.
#[test]
fn a_nested_build_draws_from_its_ancestor_and_cannot_deadlock() {
    let b = broker("nested", 2);
    let lease = wc_tickets::acquire(&b.pipe, wc_tickets::Want { min: 2, max: 2, priority: 2 }).unwrap();
    let exported = lease.export().unwrap();
    b.until("the whole budget held", |s| s.held == 2);
    let log = b.dir.join("nested.count");
    let env = [(wc_tickets::INHERITED_ENV, exported.name.as_str()), (wc_tickets::RUSTC_MAX_ENV, "4")];
    tickets(&b, &[probe().as_os_str(), "jobserver".as_ref(), log.as_os_str()], &env);
    assert_eq!(read_num(&log), 1, "it took one of the two, and its jobserver is the other");
    // Everything it took went back: a second nested run sees the same.
    tickets(&b, &[probe().as_os_str(), "jobserver".as_ref(), log.as_os_str()], &env);
    assert_eq!(read_num(&log), 1);
    let s = b.until("still only the outer lease", |_| true);
    assert_eq!((s.held, s.waiting), (2, 0));
    drop(lease);
}

fn wait_file(path: &std::path::Path) {
    let deadline = Instant::now() + PATIENCE;
    while !path.exists() {
        assert!(Instant::now() < deadline, "timed out waiting for {}", path.display());
        std::thread::sleep(Duration::from_millis(10));
    }
}

/// How many of a suite's tests have started; which ones start first is the scheduler's choice.
fn started(dir: &std::path::Path) -> usize {
    fs::read_dir(dir).unwrap().filter(|e| e.as_ref().unwrap().file_name().to_string_lossy().starts_with("started-")).count()
}

/// The tickets the suite running in `dir` holds, by the probe's process id.
fn held_by(s: &wc_tickets::Status, dir: &std::path::Path) -> u32 {
    let pid: u32 = fs::read_to_string(dir.join("pid")).map_or(0, |p| p.parse().unwrap());
    s.holders.iter().filter(|(p, _)| *p == pid).map(|(_, n)| n).sum()
}

fn wait_started(dir: &std::path::Path, n: usize) {
    let deadline = Instant::now() + PATIENCE;
    while started(dir) < n {
        assert!(Instant::now() < deadline, "timed out waiting for {n} started tests in {}", dir.display());
        std::thread::sleep(Duration::from_millis(10));
    }
}

/// A test binary under `wc-tickets tests`: the probe running `tests` as libtest would, each test
/// taking its ticket as `#[test]` does.
fn spawn_suite(b: &Broker, dir: &std::path::Path, tests: &str, extra_env: &[(&str, &str)]) -> Child {
    fs::create_dir_all(dir).unwrap();
    let mut cmd = fresh(TICKETS);
    cmd.arg("tests")
        .arg(probe())
        .env(wc_tickets::PIPE_ENV, &b.pipe)
        .env("WC_PROBE_SUITE_DIR", dir)
        .env("WC_PROBE_TESTS", tests)
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::piped());
    for (k, v) in extra_env {
        cmd.env(k, v);
    }
    cmd.spawn().unwrap()
}

/// No tail hoarding: a suite holding 5 tickets for 5 running tests drops to 1 as soon as 4 finish
/// while the 5th still runs, in one process.
#[test]
fn test_binary_releases_tickets_as_threads_go_idle_and_never_hoards_tail() {
    let b = broker("tail", 5);
    let suite_dir = b.dir.join("suite");
    let suite = spawn_suite(&b, &suite_dir, "t0,t1,t2,t3,slow", &[]);
    b.until("all five tests running on five tickets", |s| s.held == 5 && s.waiting == 0);
    for t in ["t0", "t1", "t2", "t3", "slow"] {
        wait_file(&suite_dir.join(format!("started-{t}")));
        assert_eq!(fs::read_to_string(suite_dir.join(format!("started-{t}"))).unwrap(), "1", "Rayon sized to one ticket");
    }
    for t in ["t0", "t1", "t2", "t3"] {
        fs::write(suite_dir.join(format!("gate-{t}")), "").unwrap();
    }
    b.until("four idle tickets returned while slow test still runs", |s| s.held == 1 && s.waiting == 0);
    fs::write(suite_dir.join("gate-slow"), "").unwrap();
    let out = suite.wait_with_output().unwrap();
    assert!(out.status.success(), "{out:?}");
    b.until("all tickets returned", |s| s.held == 0 && s.waiting == 0);
}

/// No starvation: a suite launched while 4 of 5 tickets are held runs one test, waiting in the
/// broker's queue once, and runs five at a time as soon as those 4 tickets free up.
#[test]
fn test_binary_started_while_busy_speeds_up_when_tickets_free() {
    let b = broker("starve", 5);
    let hog = b.hold("hog", 4, 4, 2);
    b.until("hog holds four", |s| s.held == 4);
    let suite_dir = b.dir.join("suite");
    let suite = spawn_suite(&b, &suite_dir, "t0,t1,t2,t3,t4", &[]);
    wait_started(&suite_dir, 1);
    b.until("suite runs one test and asks once for the next", |s| s.held == 5 && s.waiting == 1);
    assert_eq!(started(&suite_dir), 1);
    b.release("hog");
    finish(vec![hog]);
    b.until("suite scaled up to all five freed tickets", |s| s.held == 5 && s.waiting == 0);
    wait_started(&suite_dir, 5);
    for t in ["t0", "t1", "t2", "t3", "t4"] {
        fs::write(suite_dir.join(format!("gate-{t}")), "").unwrap();
    }
    assert!(suite.wait_with_output().unwrap().status.success());
    b.until("all tickets back", |s| s.held == 0 && s.waiting == 0);
}

/// Two suites started together never hold more tickets than they have running tests (each suite's
/// holding, by process, in the broker's status), share tickets as tests complete, and step down
/// 1-for-1 as tests finish.
#[test]
fn two_suites_together_share_tickets_and_never_hold_idle_tickets() {
    let b = broker("two-suites", 4);
    let dir_a = b.dir.join("a");
    let dir_b = b.dir.join("b");
    let a = spawn_suite(&b, &dir_a, "a0,a1,a2", &[]);
    b.until("suite a holds three for three tests, leaving one free", |s| held_by(s, &dir_a) == 3 && s.held == 3 && s.waiting == 0);
    let suite_b = spawn_suite(&b, &dir_b, "b0,b1,b2", &[]);
    wait_started(&dir_b, 1);
    b.until("suite b takes the free ticket and asks once for more", |s| {
        (held_by(s, &dir_a), held_by(s, &dir_b), s.waiting) == (3, 1, 1)
    });
    fs::write(dir_a.join("gate-a0"), "").unwrap();
    fs::write(dir_a.join("gate-a1"), "").unwrap();
    wait_started(&dir_b, 3);
    b.until("a2 plus b0..b2 running", |s| (held_by(s, &dir_a), held_by(s, &dir_b), s.waiting) == (1, 3, 0));
    fs::write(dir_b.join("gate-b0"), "").unwrap();
    fs::write(dir_b.join("gate-b1"), "").unwrap();
    b.until("a2 and b2 running", |s| (held_by(s, &dir_a), held_by(s, &dir_b), s.held) == (1, 1, 2));
    fs::write(dir_a.join("gate-a2"), "").unwrap();
    b.until("only b2 running", |s| (held_by(s, &dir_a), held_by(s, &dir_b), s.held) == (0, 1, 1));
    fs::write(dir_b.join("gate-b2"), "").unwrap();
    assert!(a.wait_with_output().unwrap().status.success());
    assert!(suite_b.wait_with_output().unwrap().status.success());
    b.until("all returned", |s| s.held == 0 && s.waiting == 0);
}

/// The runner holds one ticket for a program that takes none of its own (a test binary with no
/// tests, a doctest, a `cargo run` program); TESTS_MAX_ENV and `INHERITED_ENV` bound a suite.
#[test]
fn programs_without_tests_capped_and_inherited_suites_respect_bounds() {
    let b = broker("bounds", 5);
    let hog = b.hold("hog", 5, 5, 2);
    b.until("budget full", |s| s.held == 5);
    let zero_dir = b.dir.join("zero");
    let zero = spawn_suite(&b, &zero_dir, "", &[]);
    b.until("a program waits for the runner's ticket before it starts", |s| s.waiting == 1);
    b.release("hog");
    finish(vec![hog]);
    assert!(zero.wait_with_output().unwrap().status.success());
    b.until("budget empty", |s| s.held == 0 && s.waiting == 0);

    // TESTS_MAX_ENV=2 caps concurrent tests to 2 on a 5-ticket broker.
    let cap_dir = b.dir.join("capped");
    let capped = spawn_suite(&b, &cap_dir, "c0,c1,c2,c3", &[(wc_tickets::TESTS_MAX_ENV, "2")]);
    wait_started(&cap_dir, 2);
    b.until("capped holds two", |s| s.held == 2 && s.waiting == 0);
    assert_eq!(started(&cap_dir), 2);
    for t in ["c0", "c1", "c2", "c3"] {
        fs::write(cap_dir.join(format!("gate-{t}")), "").unwrap();
    }
    assert!(capped.wait_with_output().unwrap().status.success());

    // An inherited allotment of 2 tokens runs 2 at a time without asking the broker.
    let lease = wc_tickets::acquire(&b.pipe, wc_tickets::Want { min: 2, max: 2, priority: 2 }).unwrap();
    let exported = lease.export().unwrap();
    let inh_dir = b.dir.join("inherited");
    let inh = spawn_suite(&b, &inh_dir, "i0,i1,i2,i3", &[(wc_tickets::INHERITED_ENV, exported.name.as_str())]);
    wait_started(&inh_dir, 2);
    assert_eq!(started(&inh_dir), 2);
    let s = wc_tickets::status(&b.pipe).unwrap();
    assert_eq!((s.held, s.waiting), (2, 0), "inherited suite must never ask broker");
    for t in ["i0", "i1", "i2", "i3"] {
        fs::write(inh_dir.join(format!("gate-{t}")), "").unwrap();
    }
    assert!(inh.wait_with_output().unwrap().status.success());
    drop(lease);
    b.until("all returned", |s| s.held == 0 && s.waiting == 0);
}

/// Parallel work inside a test (`par_map_init`) runs on the test's 1 ticket while busy, scales up
/// as soon as tickets free up, and drops extra tickets immediately during its tail.
#[test]
fn parallel_work_inside_a_test_follows_free_tickets_and_drops_on_tail() {
    let b = broker("par", 5);
    let hog = b.hold("hog", 4, 4, 2);
    b.until("hog holds four", |s| s.held == 4);
    let par_dir = b.dir.join("par");
    let suite = spawn_suite(&b, &par_dir, "heavy", &[("WC_PROBE_PAR", "5:4")]);
    wait_file(&par_dir.join("item-started-heavy-0"));
    b.until("heavy runs item 0 on its own ticket and waits for extra", |s| s.held == 5 && s.waiting == 1);
    assert!(!par_dir.join("item-started-heavy-1").exists());
    b.release("hog");
    finish(vec![hog]);
    b.until("heavy scaled up to cap 4", |s| s.held == 4 && s.waiting == 0);
    for i in 0..4 {
        wait_file(&par_dir.join(format!("item-started-heavy-{i}")));
    }
    for i in 0..4 {
        fs::write(par_dir.join(format!("item-gate-heavy-{i}")), "").unwrap();
    }
    wait_file(&par_dir.join("item-started-heavy-4"));
    b.until("tail of par_map_init holds only 1 ticket", |s| s.held == 1 && s.waiting == 0);
    fs::write(par_dir.join("item-gate-heavy-4"), "").unwrap();
    let out = suite.wait_with_output().unwrap();
    assert!(out.status.success(), "{out:?}");
    b.until("all returned", |s| s.held == 0 && s.waiting == 0);
}

/// One cap covers a binary's tests and their parallel threads together: two tests each wanting
/// four threads under TESTS_MAX_ENV=3 never hold more than 3 tickets.
#[test]
fn tests_and_their_parallel_threads_share_one_cap() {
    let b = broker("shared-cap", 8);
    let dir = b.dir.join("suite");
    let suite = spawn_suite(&b, &dir, "p,q", &[("WC_PROBE_PAR", "4:4"), (wc_tickets::TESTS_MAX_ENV, "3")]);
    wait_file(&dir.join("item-started-p-0"));
    wait_file(&dir.join("item-started-q-0"));
    let started = || {
        let of = |name: &str| (0..4).filter(|i| dir.join(format!("item-started-{name}-{i}")).exists()).count();
        of("p") + of("q")
    };
    // A thread holds its ticket a moment before its item says it started.
    let deadline = Instant::now() + PATIENCE;
    while started() < 3 {
        assert!(Instant::now() < deadline, "waited too long for three threads");
        std::thread::sleep(Duration::from_millis(10));
    }
    b.until("both tests and one extra thread run on three tickets", |s| s.held == 3);
    std::thread::sleep(Duration::from_millis(200));
    assert_eq!(started(), 3, "no fourth thread past the cap");
    for name in ["p", "q"] {
        for i in 0..4 {
            fs::write(dir.join(format!("item-gate-{name}-{i}")), "").unwrap();
        }
    }
    let out = suite.wait_with_output().unwrap();
    assert!(out.status.success(), "{out:?}");

    b.until("all returned", |s| s.held == 0 && s.waiting == 0);
}

/// A failing test fails its binary, the other tests still run, and every ticket comes back.
#[test]
fn failing_test_fails_the_binary_and_returns_tickets() {
    let b = broker("fail", 3);
    let dir = b.dir.join("fail");
    let suite = spawn_suite(&b, &dir, "good,bad", &[("WC_PROBE_FAIL", "bad")]);
    fs::write(dir.join("gate-good"), "").unwrap();
    fs::write(dir.join("gate-bad"), "").unwrap();
    let out = suite.wait_with_output().unwrap();
    assert_eq!(out.status.code(), Some(101));
    assert!(String::from_utf8_lossy(&out.stdout).contains("intentional failure in bad"), "{out:?}");
    assert!(dir.join("started-good").exists());
    b.until("all tickets returned after failure", |s| s.held == 0 && s.waiting == 0);
}

/// With no broker running, the first program that needs tickets starts one, which stays up
/// for the next and leaves once idle.
#[test]
fn a_missing_broker_is_started_on_demand_and_leaves_when_idle() {
    let pipe = format!("wc-tickets-test-ondemand-{}", std::process::id());
    let dir = std::env::temp_dir().join(&pipe);
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).unwrap();
    assert!(wc_tickets::status(&pipe).is_err(), "no broker yet");
    let log = dir.join("count");
    let ok = fresh(TICKETS)
        .arg(probe())
        .arg("jobserver")
        .arg(&log)
        .env(wc_tickets::PIPE_ENV, &pipe)
        .env(wc_tickets::IDLE_ENV, "2")
        .env(wc_tickets::RUSTC_MAX_ENV, "1")
        .status()
        .unwrap()
        .success();
    assert!(ok);
    let s = wc_tickets::status(&pipe).expect("the broker it started is still up");
    assert_eq!((s.held, s.waiting), (0, 0));
    let deadline = Instant::now() + PATIENCE;
    while wc_tickets::status(&pipe).is_ok() {
        assert!(Instant::now() < deadline, "the idle broker never left");
        std::thread::sleep(Duration::from_millis(100));
    }
}

/// Short of memory, nothing new starts; holders keep their tickets; once memory is back, the
/// queue moves on its own.
#[test]
fn low_memory_holds_new_grants_until_it_clears() {
    let b = broker("memory", 4);
    let first = b.hold("first", 1, 1, 2);
    b.until("first holds", |s| s.held == 1 && s.admit);
    b.admit.store(false, Ordering::SeqCst);
    b.until("the broker sees low memory", |s| !s.admit);
    let second = b.hold("second", 1, 1, 2);
    b.until("second waits though tickets are free", |s| s.waiting == 1 && s.held == 1);
    b.admit.store(true, Ordering::SeqCst);
    b.until("second is served", |s| s.held == 2 && s.waiting == 0);
    b.release("first");
    b.release("second");
    finish(vec![first, second]);
}

/// The broker a wrapped compiler starts on demand outlives it, but must not hold any handle it
/// could have inherited: cargo reads the compiler's output until the pipe closes, and a broker
/// holding that pipe would make it wait forever (seen in the first real run).
#[test]
fn a_broker_started_on_demand_never_holds_its_starter_s_pipes() {
    use std::io::Read;
    let pipe = format!("wc-tickets-test-pipes-{}", std::process::id());
    let dir = std::env::temp_dir().join(&pipe);
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).unwrap();
    assert!(wc_tickets::status(&pipe).is_err(), "no broker yet");
    let mut child = fresh(TICKETS)
        .arg(probe())
        .arg("jobserver")
        .arg(dir.join("count"))
        .env(wc_tickets::PIPE_ENV, &pipe)
        // Long enough that only an inherited handle, not the broker leaving, could close the pipe late.
        .env(wc_tickets::IDLE_ENV, "120")
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::piped())
        .spawn()
        .unwrap();
    let (mut out, mut err) = (child.stdout.take().unwrap(), child.stderr.take().unwrap());
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let mut sink = Vec::new();
        let _ = out.read_to_end(&mut sink);
        let _ = err.read_to_end(&mut sink);
        let _ = tx.send(());
    });
    assert!(child.wait().unwrap().success());
    assert!(rx.recv_timeout(Duration::from_secs(5)).is_ok(), "the started broker kept the starter's output open");
    assert!(wc_tickets::status(&pipe).is_ok(), "the broker it started is still up");
}

/// A program that keeps its tickets past the hold limit is stopped and says so; waiting for
/// tickets does not count against it.
#[test]
fn a_holder_past_its_hold_limit_is_stopped() {
    let b = broker("overtime", 2);
    let hog = b.hold("hog", 2, 2, 2);
    b.until("hog holds both tickets", |s| s.held == 2);
    let run = |hold: &str, program: &[&str]| {
        fresh(TICKETS)
            .arg("tests")
            .args(program)
            .env(wc_tickets::PIPE_ENV, &b.pipe)
            .env(wc_tickets::HOLD_ENV, hold)
            .stderr(std::process::Stdio::piped())
            .spawn()
            .unwrap()
    };
    // Queued behind the hog for longer than its limit, then given its ticket: it finishes. The
    // waiter is one process that exits at once, so a loaded machine starting it slowly stays
    // well inside its limit; had the wait counted, it would be stopped at its grant.
    let waiter = run("3", &["hostname"]);
    b.until("the waiter queues", |s| s.waiting == 1);
    std::thread::sleep(Duration::from_secs(4));
    b.release("hog");
    let out = waiter.wait_with_output().unwrap();
    assert_eq!(out.status.code(), Some(0), "{}", String::from_utf8_lossy(&out.stderr));
    finish(vec![hog]);

    let started = Instant::now();
    // Five seconds of pings against a one-second limit.
    let out = run("1", &["cmd", "/C", "ping -n 6 127.0.0.1 >NUL"]).wait_with_output().unwrap();
    assert_eq!(out.status.code(), Some(wc_tickets::OVERTIME_EXIT));
    assert!(String::from_utf8_lossy(&out.stderr).contains(wc_tickets::OVERTIME));
    // ping, a grandchild holding stderr open, would keep the output open had it survived.
    assert!(started.elapsed() < Duration::from_secs(4), "it and everything it started stopped at its limit");

    // Multi-test suite overtime stops every worker and returns all tickets.
    let stuck_dir = b.dir.join("stuck");
    let stuck = spawn_suite(&b, &stuck_dir, "s0,s1,s2", &[(wc_tickets::HOLD_ENV, "1")]);
    let out = stuck.wait_with_output().unwrap();
    assert_eq!(out.status.code(), Some(wc_tickets::OVERTIME_EXIT));
    assert!(String::from_utf8_lossy(&out.stderr).contains(wc_tickets::OVERTIME));
    b.until("overtime suite returned every ticket", |s| s.held == 0 && s.waiting == 0);
}

/// Cargo's `rustc -vV` and `--print=...` probes must never go through `NEXT_WRAPPER_ENV`
/// (`sccache`) or wait on the broker: a cache drop on a probe would otherwise poison Cargo's
/// `.rustc_info.json` for every subsequent build.
#[test]
fn rustc_metadata_probes_bypass_the_wrapper_and_broker() {
    let pipe = format!("wc-tickets-test-probe-bypass-{}", std::process::id());
    for args in [&["rustc", "-vV"][..], &["rustc", "--print=sysroot"][..]] {
        let out = fresh(TICKETS)
            .args(args)
            .env(wc_tickets::PIPE_ENV, &pipe)
            .env(wc_tickets::NEXT_WRAPPER_ENV, r"C:\no-such-wrapper\broken-sccache.exe")
            .output()
            .unwrap();
        assert!(out.status.success(), "{args:?} failed: {}", String::from_utf8_lossy(&out.stderr));
        assert!(!out.stdout.is_empty(), "{args:?} returned empty stdout");
    }
    assert!(wc_tickets::status(&pipe).is_err(), "probes must not even start a broker");
}

/// `start_detached` refuses to run a child when any containing job forbids breakaway (including
/// through a nested breakaway-allowing job), while `start_detached_or_in_job` falls back into the
/// caller's job; missing executables still surface as IO errors rather than `CannotBreakAway`.
#[test]
fn start_detached_enforces_breakaway_while_fallback_runs_in_job() {
    let dir = std::env::temp_dir().join(format!("wc-tickets-detach-{}", std::process::id()));
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).unwrap();
    let p = probe();
    let wait_file = |path: &std::path::Path| {
        let deadline = Instant::now() + PATIENCE;
        while !path.exists() {
            assert!(Instant::now() < deadline, "timed out waiting for {}", path.display());
            std::thread::sleep(Duration::from_millis(10));
        }
    };
    let run = |mode: &str, prog: &std::path::Path, args: &[&str], jobs: &[&wc_tickets::Job]| {
        let mut cmd = fresh(&p);
        cmd.arg(mode).arg(prog).args(args);
        let out = wc_tickets::Job::run_in_jobs(&mut cmd, jobs).unwrap();
        assert!(out.status.success(), "{mode} stderr: {}", String::from_utf8_lossy(&out.stderr));
        String::from_utf8_lossy(&out.stdout).trim().to_string()
    };

    // Direct non-breakaway job: strict refuses and runs nothing; missing exe reports IO error;
    // fallback succeeds inside the job.
    let locked = wc_tickets::Job::new(false, true).unwrap();
    let m1 = dir.join("m1");
    assert_eq!(run("detach-strict", &p, &["touch", m1.to_str().unwrap()], &[&locked]), "cannot-break-away");
    assert!(!m1.exists(), "strict detach must never run the child when breakaway is forbidden");
    let missing = std::path::Path::new(r"C:\no-such-program-wc-tickets-test.exe");
    let missing_out = run("detach-strict", missing, &[], &[&locked]);
    assert!(missing_out.starts_with("io:"), "missing exe must report io error, got {missing_out}");
    let m2 = dir.join("m2");
    assert_eq!(run("detach-fallback", &p, &["touch", m2.to_str().unwrap()], &[&locked]), "ok");
    wait_file(&m2);
    drop(locked);

    // Nested breakaway-ok job inside an outer non-breakaway job (e.g. wc-dev inside an agent job):
    // strict still refuses and runs nothing; fallback succeeds inside the outer job.
    let outer = wc_tickets::Job::new(false, true).unwrap();
    let inner = wc_tickets::Job::new(true, false).unwrap();
    let m3 = dir.join("m3");
    assert_eq!(run("detach-strict", &p, &["touch", m3.to_str().unwrap()], &[&outer, &inner]), "cannot-break-away");
    assert!(!m3.exists(), "nested strict detach must terminate suspended child before it runs");
    let m4 = dir.join("m4");
    assert_eq!(run("detach-fallback", &p, &["touch", m4.to_str().unwrap()], &[&outer, &inner]), "ok");
    wait_file(&m4);
    drop(inner);
    drop(outer);

    let _ = fs::remove_dir_all(&dir);
}
