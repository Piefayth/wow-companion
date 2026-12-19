//! A test stand-in, run as real processes by tests/broker.rs. Each writes its own log file.
//! - `WC_PROBE_SUITE_DIR` set: behaves as a `libtest` binary (`--list --format=terse`, `--ignored`,
//!   `--exact <name>`), gating each test on `<dir>/gate-<name>` and optionally running
//!   `wc_tickets::par_map_init` when `WC_PROBE_PAR=<count>:<cap>` is set.
//! - `hold <min> <max> <priority> <gate> <log>`: take a lease, keep it until the file `gate` exists.
//! - `jobserver <log>` (as a compiler under `wc-tickets`): count the jobserver tokens it can take.
//! - `touch <path>`: create `<path>` and exit immediately.
//! - `detach-strict <program> <args...>`: call `wc_tickets::start_detached` and print its outcome.
//! - `detach-fallback <program> <args...>`: call `wc_tickets::start_detached_or_in_job` and print its outcome.
//! - `<program> <args...>` (as the next wrapper under `wc-tickets`): log the run into $WC_PROBE_LOGS.
use std::{ffi::c_void, fs, io::Write, path::Path, time::Duration};

fn now_ms() -> u128 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_millis()
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn OpenSemaphoreW(access: u32, inherit: i32, name: *const u16) -> *mut c_void;
    fn WaitForSingleObject(h: *mut c_void, ms: u32) -> u32;
    fn ReleaseSemaphore(h: *mut c_void, n: i32, prev: *mut i32) -> i32;
}

fn env_list(key: &str) -> Vec<String> {
    std::env::var(key)
        .unwrap_or_default()
        .split(',')
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
        .collect()
}

fn run_suite(dir: &Path, a: &[String]) -> ! {
    let tests = env_list("WC_PROBE_TESTS");
    let ignored = env_list("WC_PROBE_IGNORED");
    let failing = env_list("WC_PROBE_FAIL");
    let is_list = a.iter().any(|x| x == "--list");
    let is_ignored = a.iter().any(|x| x == "--ignored");
    let skips: Vec<&str> = a.windows(2).filter(|w| w[0] == "--skip").map(|w| w[1].as_str()).collect();
    let keep = |t: &&String| !skips.iter().any(|s| t.contains(s));
    if is_list {
        if is_ignored {
            for t in ignored.iter().filter(keep) {
                println!("{t}: test");
            }
        } else {
            for t in tests.iter().chain(&ignored).filter(keep) {
                println!("{t}: test");
            }
        }
        std::process::exit(0);
    }
    let exact = a.windows(2).find(|w| w[0] == "--exact").map(|w| w[1].clone());
    let selected: Vec<String> = match exact {
        Some(name) => vec![name],
        None if is_ignored => ignored,
        None => tests,
    };
    if selected.is_empty() {
        println!("running 0 tests\ntest result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s");
        std::process::exit(0);
    }
    let mut failed = false;
    for name in &selected {
        let rt = std::env::var("RUST_TEST_THREADS").unwrap_or_default();
        let ry = std::env::var("RAYON_NUM_THREADS").unwrap_or_default();
        fs::write(dir.join(format!("started-{name}")), format!("{rt} {ry}")).unwrap();
        if let Ok(spec) = std::env::var("WC_PROBE_PAR")
            && let Some((count, cap)) = spec.split_once(':')
        {
            let count: usize = count.parse().unwrap();
            let cap: usize = cap.parse().unwrap();
            let items: Vec<usize> = (0..count).collect();
            let out = wc_tickets::par_map_init(
                &items,
                cap,
                || (),
                |_, i, &v| {
                    fs::write(dir.join(format!("item-started-{i}")), "1").unwrap();
                    while !dir.join(format!("item-gate-{i}")).exists() {
                        std::thread::sleep(Duration::from_millis(5));
                    }
                    fs::write(dir.join(format!("item-done-{i}")), "1").unwrap();
                    v * 10
                },
            );
            assert_eq!(out, items.iter().map(|v| v * 10).collect::<Vec<_>>());
        } else {
            let gate = dir.join(format!("gate-{name}"));
            while !gate.exists() {
                std::thread::sleep(Duration::from_millis(5));
            }
        }
        fs::write(dir.join(format!("done-{name}")), "1").unwrap();
        if failing.contains(name) {
            println!("---- {name} stdout ----\nintentional failure in {name}\n\nfailures:\n    {name}");
            failed = true;
        }
    }
    std::process::exit(if failed { 101 } else { 0 });
}

fn main() {
    let a: Vec<String> = std::env::args().skip(1).collect();
    if let Some(dir) = std::env::var_os("WC_PROBE_SUITE_DIR") {
        run_suite(Path::new(&dir), &a);
    }
    match a[0].as_str() {
        "hold" => {
            let want = wc_tickets::Want { min: a[1].parse().unwrap(), max: a[2].parse().unwrap(), priority: a[3].parse().unwrap() };
            let lease = wc_tickets::acquire(&wc_tickets::pipe_name(), want).unwrap();
            let mut log = fs::File::create(&a[5]).unwrap();
            writeln!(log, "{} {}", now_ms(), lease.tickets).unwrap();
            log.flush().unwrap();
            // Held until the test opens the gate (a file appearing), never for a guessed time.
            while !Path::new(&a[4]).exists() {
                std::thread::sleep(Duration::from_millis(5));
            }
            writeln!(log, "{}", now_ms()).unwrap();
        }
        "jobserver" => {
            let flags = std::env::var("CARGO_MAKEFLAGS").unwrap_or_default();
            let name = flags.split("--jobserver-auth=").nth(1).unwrap().split_whitespace().next().unwrap();
            let wide: Vec<u16> = name.encode_utf16().chain(Some(0)).collect();
            // SAFETY: open by name with wait and release rights, as rustc's jobserver client does.
            let h = unsafe { OpenSemaphoreW(0x0010_0002, 0, wide.as_ptr()) };
            assert!(!h.is_null(), "no semaphore named {name}");
            let mut taken = 0;
            // SAFETY: zero-timeout waits on a live semaphore; every token taken is given back.
            while unsafe { WaitForSingleObject(h, 0) } == 0 {
                taken += 1;
            }
            if taken > 0 {
                unsafe { ReleaseSemaphore(h, taken, std::ptr::null_mut()) };
            }
            fs::write(&a[1], taken.to_string()).unwrap();
        }
        "touch" => fs::write(&a[1], "ok").unwrap(),
        "detach-strict" => {
            let rest: Vec<&str> = a[2..].iter().map(String::as_str).collect();
            match wc_tickets::start_detached(Path::new(&a[1]), &rest, &[]) {
                Ok(()) => println!("ok"),
                Err(wc_tickets::DetachError::CannotBreakAway) => println!("cannot-break-away"),
                Err(wc_tickets::DetachError::Io(e)) => println!("io:{e}"),
            }
        }
        "detach-fallback" => {
            let rest: Vec<&str> = a[2..].iter().map(String::as_str).collect();
            match wc_tickets::start_detached_or_in_job(Path::new(&a[1]), &rest, &[]) {
                Ok(()) => println!("ok"),
                Err(e) => println!("io:{e}"),
            }
        }
        // As the next wrapper: `<program> <args...>`, logged into $WC_PROBE_LOGS.
        _ => {
            let dir = std::env::var("WC_PROBE_LOGS").expect("probe: unknown mode and no WC_PROBE_LOGS");
            let start = now_ms();
            let status = std::process::Command::new(&a[0]).args(&a[1..]).status().unwrap();
            let log = Path::new(&dir).join(format!("{}.log", std::process::id()));
            fs::write(log, format!("{start} 1\n{}\n", now_ms())).unwrap();
            std::process::exit(status.code().unwrap_or(1));
        }
    }
}
