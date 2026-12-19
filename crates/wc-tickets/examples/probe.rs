//! A test stand-in, run as real processes by tests/broker.rs. Each writes its own log file.
//! - `hold <min> <max> <priority> <gate> <log>`: take a lease, keep it until the file `gate` exists.
//! - `jobserver <log>` (as a compiler under `wc-tickets`): count the jobserver tokens it can take.
//! - `threads <log>` (as a test binary under `wc-tickets tests`): record its RUST_TEST_THREADS.
//! - `touch <path>`: create `<path>` and exit immediately.
//! - `detach-strict <program> <args...>`: call `wc_tickets::start_detached` and print its outcome.
//! - `detach-fallback <program> <args...>`: call `wc_tickets::start_detached_or_in_job` and print its outcome.
//! - `<program> <args...>` (as the next wrapper under `wc-tickets`): log the run into $WC_PROBE_LOGS.
use std::{ffi::c_void, fs, io::Write, time::Duration};

fn now_ms() -> u128 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_millis()
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn OpenSemaphoreW(access: u32, inherit: i32, name: *const u16) -> *mut c_void;
    fn WaitForSingleObject(h: *mut c_void, ms: u32) -> u32;
    fn ReleaseSemaphore(h: *mut c_void, n: i32, prev: *mut i32) -> i32;
}

fn main() {
    let a: Vec<String> = std::env::args().skip(1).collect();
    match a[0].as_str() {
        "hold" => {
            let want = wc_tickets::Want { min: a[1].parse().unwrap(), max: a[2].parse().unwrap(), priority: a[3].parse().unwrap() };
            let lease = wc_tickets::acquire(&wc_tickets::pipe_name(), want).unwrap();
            let mut log = fs::File::create(&a[5]).unwrap();
            writeln!(log, "{} {}", now_ms(), lease.tickets).unwrap();
            log.flush().unwrap();
            // Held until the test opens the gate (a file appearing), never for a guessed time.
            while !std::path::Path::new(&a[4]).exists() {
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
        "threads" => fs::write(&a[1], std::env::var("RUST_TEST_THREADS").unwrap_or_default()).unwrap(),
        "touch" => fs::write(&a[1], "ok").unwrap(),
        "detach-strict" => {
            let rest: Vec<&str> = a[2..].iter().map(String::as_str).collect();
            match wc_tickets::start_detached(std::path::Path::new(&a[1]), &rest, &[]) {
                Ok(()) => println!("ok"),
                Err(wc_tickets::DetachError::CannotBreakAway) => println!("cannot-break-away"),
                Err(wc_tickets::DetachError::Io(e)) => println!("io:{e}"),
            }
        }
        "detach-fallback" => {
            let rest: Vec<&str> = a[2..].iter().map(String::as_str).collect();
            match wc_tickets::start_detached_or_in_job(std::path::Path::new(&a[1]), &rest, &[]) {
                Ok(wc_tickets::Detached::OutsideJob) => println!("outside-job"),
                Ok(wc_tickets::Detached::InCallerJob) => println!("in-caller-job"),
                Err(e) => println!("io:{e}"),
            }
        }
        // As the next wrapper: `<program> <args...>`, logged into $WC_PROBE_LOGS.
        _ => {
            let dir = std::env::var("WC_PROBE_LOGS").expect("probe: unknown mode and no WC_PROBE_LOGS");
            let start = now_ms();
            let status = std::process::Command::new(&a[0]).args(&a[1..]).status().unwrap();
            let log = std::path::Path::new(&dir).join(format!("{}.log", std::process::id()));
            fs::write(log, format!("{start} 1\n{}\n", now_ms())).unwrap();
            std::process::exit(status.code().unwrap_or(1));
        }
    }
}
