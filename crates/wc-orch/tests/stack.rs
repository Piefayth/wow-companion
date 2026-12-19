//! The stack for real: `up` copies the build and starts a supervisor from the copy, which starts
//! the board, the runner and the panel; a new build hands over to a new copy; `down` stops it
//! all. The build output is never locked, so a rebuild can always replace it.
use std::{
    fs,
    net::TcpStream,
    thread,
    time::{Duration, Instant},
};
use wc_orch::{
    os::pid_alive,
    stack::{self, Options},
    store::Store,
};

fn wait(what: &str, ok: impl Fn() -> bool) {
    let deadline = Instant::now() + Duration::from_secs(30);
    while !ok() {
        assert!(Instant::now() < deadline, "waited too long for: {what}");
        thread::sleep(Duration::from_millis(100));
    }
}

/// (supervisor, children's pids) from the stack's state file.
fn running(store: &Store) -> Option<(u32, Vec<u32>)> {
    let v: serde_json::Value = serde_json::from_str(&fs::read_to_string(store.root.join("stack.json")).ok()?).ok()?;
    let pids = v["children"].as_array()?.iter().filter_map(|c| c[1].as_u64().map(|p| p as u32)).collect();
    Some((v["supervisor"].as_u64()? as u32, pids))
}

#[test]
fn up_runs_from_a_copy_and_hands_over_to_each_new_build() {
    let root = std::env::temp_dir().join(format!("wc-orch-stack-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let store = Store::open(root.join("orch")).unwrap();
    // Nothing to run, so the runner stays idle.
    fs::write(root.join("orch/queue.toml"), "[policy]\nmax_wip = 1\n").unwrap();
    let build = root.join("wc-orch.exe");
    fs::copy(env!("CARGO_BIN_EXE_wc-orch"), &build).unwrap();
    let port = std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port();
    let opts = Options { port, slot: "c2".into() };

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
    fs::copy(env!("CARGO_BIN_EXE_wc-orch"), &build).expect("the build output is never locked");
    fs::File::options().write(true).open(&build).unwrap().set_modified(std::time::SystemTime::now() + Duration::from_secs(4)).unwrap();
    wait("a new supervisor with all its children", || running(&store).is_some_and(|(s, c)| s != first && c.len() == 3));
    wait("the old supervisor gone", || !pid_alive(first));

    // Calling `up` again on the exact same build mtime must succeed (unique staged copy, no os error 32).
    let (second, _) = running(&store).unwrap();
    stack::up(&store, &build, &opts).unwrap();
    wait("re-up handed over cleanly", || running(&store).is_some_and(|(s, c)| s != second && c.len() == 3));

    let (last, children) = running(&store).unwrap();
    assert!(stack::down(&store).unwrap());
    wait("everything stopped", || !pid_alive(last) && children.iter().all(|p| !pid_alive(*p)));
    assert!(running(&store).is_none());
}
