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

mod win_job {
    use std::{
        ffi::c_void,
        os::windows::{io::AsRawHandle, process::CommandExt},
        process::{Command, Output},
        ptr::{null, null_mut},
    };

    const CREATE_SUSPENDED: u32 = 0x0000_0004;
    const JOB_OBJECT_BASIC_ACCOUNTING_INFORMATION: u32 = 1;
    const JOB_OBJECT_EXTENDED_LIMIT_INFORMATION: u32 = 9;
    pub const BREAKAWAY_OK: u32 = 0x0800;
    pub const KILL_ON_JOB_CLOSE: u32 = 0x2000;

    #[repr(C)]
    #[derive(Default)]
    struct BasicAccounting {
        times: [i64; 4],
        page_faults: u32,
        total_processes: u32,
        active_processes: u32,
        terminated_processes: u32,
    }

    #[repr(C)]
    #[derive(Default)]
    struct BasicLimit {
        times: [i64; 2],
        flags: u32,
        ws: [usize; 2],
        active: u32,
        affinity: usize,
        priority: u32,
        scheduling: u32,
    }

    #[repr(C)]
    #[derive(Default)]
    struct ExtendedLimit {
        basic: BasicLimit,
        io: [u64; 6],
        mem: [usize; 4],
    }

    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn CreateJobObjectW(sa: *const c_void, name: *const u16) -> *mut c_void;
        fn SetInformationJobObject(job: *mut c_void, class: u32, info: *const ExtendedLimit, size: u32) -> i32;
        fn QueryInformationJobObject(job: *mut c_void, class: u32, info: *mut BasicAccounting, size: u32, ret: *mut u32) -> i32;
        fn AssignProcessToJobObject(job: *mut c_void, process: *mut c_void) -> i32;
        fn CloseHandle(h: *mut c_void) -> i32;
    }

    #[link(name = "ntdll")]
    unsafe extern "system" {
        fn NtResumeProcess(process: *mut c_void) -> i32;
    }

    pub struct Job(*mut c_void);

    impl Drop for Job {
        fn drop(&mut self) {
            unsafe { CloseHandle(self.0) };
        }
    }

    impl Job {
        pub fn create(flags: u32) -> Self {
            let h = unsafe { CreateJobObjectW(null(), null()) };
            assert!(!h.is_null(), "CreateJobObjectW failed");
            let job = Self(h);
            let mut ext = ExtendedLimit::default();
            ext.basic.flags = flags;
            let ok = unsafe { SetInformationJobObject(job.0, JOB_OBJECT_EXTENDED_LIMIT_INFORMATION, &ext, size_of::<ExtendedLimit>() as u32) };
            assert_ne!(ok, 0, "SetInformationJobObject failed");
            job
        }

        pub fn active_processes(&self) -> u32 {
            let mut acc = BasicAccounting::default();
            let ok = unsafe {
                QueryInformationJobObject(self.0, JOB_OBJECT_BASIC_ACCOUNTING_INFORMATION, &mut acc, size_of::<BasicAccounting>() as u32, null_mut())
            };
            assert_ne!(ok, 0, "QueryInformationJobObject failed");
            acc.active_processes
        }
    }

    pub fn run_in_jobs(mut cmd: Command, jobs: &[&Job]) -> Output {
        let child = cmd
            .creation_flags(CREATE_SUSPENDED)
            .stdout(std::process::Stdio::piped())
            .stderr(std::process::Stdio::piped())
            .spawn()
            .unwrap();
        for job in jobs {
            let ok = unsafe { AssignProcessToJobObject(job.0, child.as_raw_handle()) };
            assert_ne!(ok, 0, "AssignProcessToJobObject failed: {}", std::io::Error::last_os_error());
        }
        assert!(unsafe { NtResumeProcess(child.as_raw_handle()) } >= 0, "NtResumeProcess failed");
        child.wait_with_output().unwrap()
    }
}

#[test]
fn up_fails_loudly_and_starts_nothing_inside_a_job_without_breakaway() {
    for (label, nested_breakaway) in [("direct", false), ("nested-breakaway-inner", true)] {
        let root = std::env::temp_dir().join(format!("wc-orch-nobreakaway-{label}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let store = Store::open(root.join("orch")).unwrap();
        fs::write(root.join("orch/queue.toml"), "[policy]\nmax_wip = 1\n").unwrap();
        let port = std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port();

        let outer = win_job::Job::create(win_job::KILL_ON_JOB_CLOSE);
        let inner = nested_breakaway.then(|| win_job::Job::create(win_job::BREAKAWAY_OK));
        let mut jobs: Vec<&win_job::Job> = vec![&outer];
        if let Some(j) = inner.as_ref() {
            jobs.push(j);
        }

        let mut cmd = std::process::Command::new(env!("CARGO_BIN_EXE_wc-orch"));
        cmd.args(["--dir"]).arg(&store.root).args(["up", "--port", &port.to_string(), "--slot", "c2"]);
        let out = win_job::run_in_jobs(cmd, &jobs);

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
        assert_eq!(outer.active_processes(), 0, "{label}: no process may remain running in the caller's job");

        drop(inner);
        drop(outer);
        let _ = fs::remove_dir_all(&root);
    }
}
