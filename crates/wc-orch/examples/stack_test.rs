//! The stack for real, run outside `cargo test` (because `cargo.exe` traps its children in a
//! `KILL_ON_JOB_CLOSE` job that forbids breakaway, while `wc-orch up` must genuinely leave the
//! caller's job). `wc-dev verify` builds this binary and runs it under `wc-dev`'s own
//! breakaway-allowing job (`contain::run_on_ticket`).
//!
//! Covers:
//! - `up` copies the build and starts a supervisor outside any job, which starts board, runner
//!   and panel; a broken rebuild is refused while the working stack stays up; a valid rebuild
//!   hands over to a new copy; `down` stops everything.
//! - `up` run inside a direct or nested job without breakaway exits non-zero, prints clear
//!   guidance, cleans up the staged copy, and leaves zero processes running.
use std::{
    fs,
    net::TcpStream,
    path::{Path, PathBuf},
    thread,
    time::{Duration, Instant},
};
use wc_orch::{
    os::Process,
    stack::{self, Options},
    store::Store,
};

fn wc_orch_exe() -> PathBuf {
    let exe = std::env::current_exe().unwrap();
    let bin = exe.parent().unwrap().parent().unwrap().join("wc-orch.exe");
    assert!(bin.is_file(), "expected wc-orch binary at {}", bin.display());
    bin
}

fn wait(what: &str, ok: impl Fn() -> bool) {
    let deadline = Instant::now() + Duration::from_secs(30);
    while !ok() {
        assert!(Instant::now() < deadline, "waited too long for: {what}");
        thread::sleep(Duration::from_millis(100));
    }
}

fn running(store: &Store) -> Option<(Process, Vec<Process>)> {
    #[derive(serde::Deserialize)]
    struct State {
        supervisor: Process,
        children: Vec<(String, Process)>,
    }
    let state: State = serde_json::from_slice(&fs::read(store.root.join("stack.json")).ok()?).ok()?;
    Some((state.supervisor, state.children.into_iter().map(|(_, p)| p).collect()))
}

fn record_protected_pid(store: &Store) {
    let system = serde_json::json!({"pid": 4, "created": 1});
    let state = serde_json::json!({"supervisor": system, "children": [["run", system]]});
    fs::write(store.root.join("stack.json"), state.to_string()).unwrap();
}

fn stale_and_failed_stops() {
    let root = tempfile::tempdir().unwrap();
    let store = Store::open(root.path().into()).unwrap();
    let path = store.root.join("stack.json");
    record_protected_pid(&store);
    assert!(stack::down(&store).unwrap());
    assert!(!path.exists());
    let mut child = std::process::Command::new("cmd").args(["/C", "more"]).stdin(std::process::Stdio::piped()).spawn().unwrap();
    let live = Process::child(&child).unwrap();
    let mut stale = serde_json::to_value(live).unwrap();
    stale["created"] = (stale["created"].as_u64().unwrap() + 1).into();
    let write = |member| {
        let state = serde_json::json!({"supervisor": stale, "children": [["run", member]]});
        fs::write(&path, state.to_string()).unwrap();
    };
    write(stale.clone());
    assert!(stack::down(&store).unwrap());
    assert!(child.try_wait().unwrap().is_none());
    write(serde_json::to_value(Process::current().unwrap()).unwrap());
    assert!(stack::down(&store).is_err());
    assert!(path.exists());
    write(serde_json::to_value(live).unwrap());
    assert!(stack::down(&store).unwrap());
    assert!(child.try_wait().unwrap().is_some());
}

fn up_runs_from_a_copy_and_hands_over_to_each_new_build(orch_bin: &Path) {
    let root = std::env::temp_dir().join(format!("wc-orch-stack-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let store = Store::open(root.join("orch")).unwrap();
    // Nothing to run, so the runner stays idle.
    fs::write(root.join("orch/queue.toml"), "[policy]\nmax_wip = 1\n").unwrap();
    let build = root.join("wc-orch.exe");
    fs::copy(orch_bin, &build).unwrap();
    let port = std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port();
    let opts = Options { port, slot: "c2".into() };

    record_protected_pid(&store);
    stack::up(&store, &build, &opts).unwrap();
    wait("a supervisor and its board, runner and panel", || running(&store).is_some_and(|(_, c)| c.len() == 3));
    let (first, _) = running(&store).unwrap();
    wait("the board answers", || TcpStream::connect(("127.0.0.1", port)).is_ok());

    // Replacing the build with a broken binary must NOT take down the working stack: the
    // supervisor pre-flights it, refuses the handover, logs why, and keeps serving.
    fs::write(&build, b"not a valid executable").unwrap();
    fs::File::options().write(true).open(&build).unwrap().set_modified(std::time::SystemTime::now() + Duration::from_secs(2)).unwrap();
    wait("handover refusal logged", || {
        fs::read_to_string(store.root.join("logs/stack.log")).is_ok_and(|s| s.contains("handover REFUSED"))
    });
    assert_eq!(running(&store).map(|(s, _)| s), Some(first), "working supervisor must survive a broken build");
    assert!(TcpStream::connect(("127.0.0.1", port)).is_ok(), "board must stay reachable after refusing a broken build");

    // A valid rebuild replaces the broken build, passes preflight, and hands over cleanly.
    fs::copy(orch_bin, &build).expect("the build output is never locked");
    fs::File::options().write(true).open(&build).unwrap().set_modified(std::time::SystemTime::now() + Duration::from_secs(4)).unwrap();
    wait("a new supervisor with all its children", || running(&store).is_some_and(|(s, c)| s != first && c.len() == 3));
    wait("the old supervisor gone", || !first.alive().unwrap());

    // Calling `up` again on the exact same build mtime must succeed (unique staged copy, no os error 32).
    let (second, _) = running(&store).unwrap();
    stack::up(&store, &build, &opts).unwrap();
    wait("re-up handed over cleanly", || running(&store).is_some_and(|(s, c)| s != second && c.len() == 3));

    let (last, children) = running(&store).unwrap();
    assert!(stack::down(&store).unwrap());
    assert!(!last.alive().unwrap() && children.iter().all(|p| !p.alive().unwrap()));
    assert!(running(&store).is_none());
    let _ = fs::remove_dir_all(&root);
}

fn up_fails_loudly_and_starts_nothing_inside_a_job_without_breakaway(orch_bin: &Path) {
    for (label, nested_breakaway) in [("direct", false), ("nested-breakaway-inner", true)] {
        let root = std::env::temp_dir().join(format!("wc-orch-nobreakaway-{label}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let store = Store::open(root.join("orch")).unwrap();
        fs::write(root.join("orch/queue.toml"), "[policy]\nmax_wip = 1\n").unwrap();
        let port = std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port();

        let outer = wc_tickets::Job::new(false, true).unwrap();
        let inner = nested_breakaway.then(|| wc_tickets::Job::new(true, false).unwrap());
        let mut jobs: Vec<&wc_tickets::Job> = vec![&outer];
        if let Some(j) = inner.as_ref() {
            jobs.push(j);
        }

        let mut cmd = std::process::Command::new(orch_bin);
        cmd.args(["--dir"]).arg(&store.root).args(["up", "--port", &port.to_string(), "--slot", "c2"]);
        let out = wc_tickets::Job::run_in_jobs(&mut cmd, &jobs).unwrap();

        let stdout = String::from_utf8_lossy(&out.stdout);
        let stderr = String::from_utf8_lossy(&out.stderr);
        assert!(!out.status.success(), "{label}: up must exit non-zero inside a no-breakaway job (stdout={stdout:?}, stderr={stderr:?})");
        assert!(
            stderr.contains("run wc-orch up from a normal shell, or sign in again: the Run entry starts it"),
            "{label}: expected clear guidance in stderr, got: {stderr}"
        );
        assert!(!stdout.contains("wc-orch stack starting"), "{label}: stdout must not claim stack started: {stdout}");
        assert!(running(&store).is_none(), "{label}: stack.json must not be created");
        assert!(TcpStream::connect(("127.0.0.1", port)).is_err(), "{label}: board must not be listening");
        let staged: Vec<_> = fs::read_dir(store.root.join("bin")).into_iter().flatten().flatten().collect();
        assert!(staged.is_empty(), "{label}: staged copy must be cleaned up on refusal, found {staged:?}");
        assert_eq!(outer.active_processes().unwrap(), 0, "{label}: no process may remain running in the caller's job");

        drop(inner);
        drop(outer);
        let _ = fs::remove_dir_all(&root);
    }
}

fn main() {
    stale_and_failed_stops();
    let orch_bin = wc_orch_exe();
    up_runs_from_a_copy_and_hands_over_to_each_new_build(&orch_bin);
    println!("ok up_runs_from_a_copy_and_hands_over_to_each_new_build");
    up_fails_loudly_and_starts_nothing_inside_a_job_without_breakaway(&orch_bin);
    println!("ok up_fails_loudly_and_starts_nothing_inside_a_job_without_breakaway");
}
