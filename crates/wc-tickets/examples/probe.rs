//! A test stand-in, run as real processes by tests/broker.rs. Each writes its own log file.
//! - `WC_PROBE_SUITE_DIR` set: runs the tests `WC_PROBE_TESTS` names as `libtest` does, each on its own
//!   thread (at most `RUST_TEST_THREADS` at once) that first takes its ticket as `#[test]` does
//!   (`wc_tickets::gate::test`), each waiting for `<dir>/gate-<name>`, or with `WC_PROBE_PAR=<count>:<cap>`
//!   running `wc_tickets::par_map_init` over `<count>` items each waiting for `<dir>/item-gate-<name>-<i>`.
//! - `hold <min> <max> <priority> <gate> <log>`: take a lease, keep it until the file `gate` exists.
//! - `jobserver <log>` (as a compiler under `wc-tickets`): count the jobserver tokens it can take.
//! - `touch <path>`: create `<path>` and exit immediately.
//! - `detach-strict <program> <args...>`: call `wc_tickets::start_detached` and print its outcome.
//! - `detach-fallback <program> <args...>`: call `wc_tickets::start_detached_or_in_job` and print its outcome.
//! - `<program> <args...>` (as the next wrapper under `wc-tickets`): log the run into $WC_PROBE_LOGS.
use std::{
    ffi::c_void,
    fs,
    io::Write,
    path::Path,
    sync::atomic::{AtomicBool, AtomicUsize, Ordering},
    time::Duration,
};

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

fn wait_for(path: &Path) {
    while !path.exists() {
        std::thread::sleep(Duration::from_millis(5));
    }
}

fn run_test(dir: &Path, name: &str) {
    let rayon = std::env::var("RAYON_NUM_THREADS").unwrap_or_default();
    fs::write(dir.join(format!("started-{name}")), rayon).unwrap();
    if let Ok(spec) = std::env::var("WC_PROBE_PAR")
        && let Some((count, cap)) = spec.split_once(':')
    {
        let items: Vec<usize> = (0..count.parse().unwrap()).collect();
        let out = wc_tickets::par_map_init(&items, cap.parse().unwrap(), || (), |_, i, &v| {
            fs::write(dir.join(format!("item-started-{name}-{i}")), "1").unwrap();
            wait_for(&dir.join(format!("item-gate-{name}-{i}")));
            v * 10
        });
        assert_eq!(out, items.iter().map(|v| v * 10).collect::<Vec<_>>());
    } else {
        wait_for(&dir.join(format!("gate-{name}")));
    }
}

fn run_suite(dir: &Path) -> ! {
    let tests = env_list("WC_PROBE_TESTS");
    let failing = env_list("WC_PROBE_FAIL");
    let threads = std::env::var("RUST_TEST_THREADS").ok().and_then(|n| n.parse().ok()).unwrap_or(tests.len());
    let (next, failed) = (AtomicUsize::new(0), AtomicBool::new(false));
    std::fs::write(dir.join("pid"), std::process::id().to_string()).unwrap();
    std::thread::scope(|scope| {
        for _ in 0..threads.min(tests.len()) {
            scope.spawn(|| {
                while let Some(name) = tests.get(next.fetch_add(1, Ordering::SeqCst)) {
                    let _ticket = wc_tickets::gate::test();
                    run_test(dir, name);
                    if failing.contains(name) {
                        println!("intentional failure in {name}");
                        failed.store(true, Ordering::SeqCst);
                    }
                }
            });
        }
    });
    std::process::exit(if failed.load(Ordering::SeqCst) { 101 } else { 0 });
}


fn main() {
    let a: Vec<String> = std::env::args().skip(1).collect();
    if let Some(dir) = std::env::var_os("WC_PROBE_SUITE_DIR") {
        run_suite(Path::new(&dir));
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
