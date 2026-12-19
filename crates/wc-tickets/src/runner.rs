//! Dynamic test-binary runner: holds one CPU ticket per running test thread, releases each ticket
//! the moment its test finishes, and takes more back whenever tickets free up and tests remain.
use crate::{
    EXTRA_MAX_ENV, INHERITED_ENV, Lease, OVERTIME_EXIT, Want, acquire_or_start_cancelable,
    hold_limit, overtime, priority, unique_name, win,
};
use std::{
    collections::HashSet,
    ffi::OsString,
    io::{self, Read, Write},
    os::windows::{io::AsRawHandle, process::CommandExt},
    process::{Command, Stdio},
    sync::{
        Arc, Condvar, Mutex,
        atomic::{AtomicBool, Ordering},
    },
    time::Instant,
};

const CREATE_SUSPENDED: u32 = 4;

enum TicketSource<F> {
    Inherited(Arc<win::Owned>),
    Broker { name: String, max: u32, start: F },
}

enum Ticket {
    Inherited(Arc<win::Owned>),
    Broker(#[allow(dead_code)] Lease),
}

impl Drop for Ticket {
    fn drop(&mut self) {
        if let Self::Inherited(sem) = self {
            win::give(sem, 1);
        }
    }
}

impl<F: Fn() -> io::Result<()>> TicketSource<F> {
    fn open(name: &str, max: u32, start: F) -> io::Result<Self> {
        match std::env::var(INHERITED_ENV).ok().filter(|n| !n.is_empty()) {
            Some(parent) => Ok(Self::Inherited(Arc::new(win::open_semaphore(&parent)?))),
            None => Ok(Self::Broker { name: name.to_owned(), max: max.max(1), start }),
        }
    }

    fn extra_max(&self) -> u32 {
        match self {
            Self::Inherited(_) => 0,
            Self::Broker { max, .. } => max.saturating_sub(1),
        }
    }

    fn acquire(&self, cancel: &win::Owned) -> io::Result<Option<Ticket>> {
        match self {
            Self::Inherited(sem) => {
                if win::take_or_cancel(sem, cancel) {
                    Ok(Some(Ticket::Inherited(sem.clone())))
                } else {
                    Ok(None)
                }
            }
            Self::Broker { name, start, .. } => {
                let want = Want { min: 1, max: 1, priority: priority() };
                Ok(acquire_or_start_cancelable(name, want, cancel, start)?.map(Ticket::Broker))
            }
        }
    }
}

struct ParsedArgs {
    metadata_only: bool,
    passthrough_one: bool,
    quiet: bool,
    nocapture: bool,
    show_output: bool,
    ignored: bool,
    include_ignored: bool,
    user_threads: Option<u32>,
    list_args: Vec<OsString>,
    worker_args: Vec<OsString>,
}

fn parse_libtest_args(args: &[OsString]) -> ParsedArgs {
    let mut p = ParsedArgs {
        metadata_only: false,
        passthrough_one: false,
        quiet: false,
        nocapture: false,
        show_output: false,
        ignored: false,
        include_ignored: false,
        user_threads: None,
        list_args: Vec::new(),
        worker_args: Vec::new(),
    };
    let mut after_sep = false;
    let mut i = 0;
    while i < args.len() {
        let arg = &args[i];
        let s = arg.to_string_lossy();
        if after_sep {
            p.list_args.push(arg.clone());
            i += 1;
            continue;
        }
        match s.as_ref() {
            "--" => {
                after_sep = true;
                p.list_args.push(arg.clone());
            }
            "--list" | "-h" | "--help" => p.metadata_only = true,
            "--bench" => p.passthrough_one = true,
            "-q" | "--quiet" => p.quiet = true,
            "--nocapture" | "--no-capture" => {
                p.nocapture = true;
                p.worker_args.push(arg.clone());
            }
            "--show-output" => {
                p.show_output = true;
                p.worker_args.push(arg.clone());
            }
            "--ignored" => {
                p.ignored = true;
                p.list_args.push(arg.clone());
                p.worker_args.push(arg.clone());
            }
            "--include-ignored" => {
                p.include_ignored = true;
                p.list_args.push(arg.clone());
                p.worker_args.push(arg.clone());
            }
            "--report-time" | "--ensure-time" | "--force-run-in-process" => {
                p.worker_args.push(arg.clone());
            }
            "--test-threads" => {
                if let Some(val) = args.get(i + 1) {
                    if let Ok(n) = val.to_string_lossy().parse::<u32>() {
                        p.user_threads = Some(n.max(1));
                    }
                    i += 1;
                }
            }
            "--format" => {
                if let Some(val) = args.get(i + 1) {
                    if val.to_string_lossy() == "terse" {
                        p.quiet = true;
                    }
                    i += 1;
                }
            }
            "--color" => {
                p.worker_args.push(arg.clone());
                if let Some(val) = args.get(i + 1) {
                    p.worker_args.push(val.clone());
                    i += 1;
                }
            }
            "--skip" => {
                p.list_args.push(arg.clone());
                if let Some(val) = args.get(i + 1) {
                    p.list_args.push(val.clone());
                    i += 1;
                }
            }
            _ if s.starts_with("--test-threads=") => {
                if let Ok(n) = s["--test-threads=".len()..].parse::<u32>() {
                    p.user_threads = Some(n.max(1));
                }
            }
            _ if s.starts_with("--format=") => {
                if &s["--format=".len()..] == "terse" {
                    p.quiet = true;
                }
            }
            _ if s.starts_with("--color=") => {
                p.worker_args.push(arg.clone());
            }
            _ => {
                p.list_args.push(arg.clone());
            }
        }
        i += 1;
    }
    if p.user_threads == Some(1) {
        p.passthrough_one = true;
    }
    p
}

fn parse_list(stdout: &[u8]) -> Vec<String> {
    String::from_utf8_lossy(stdout)
        .lines()
        .filter_map(|line| line.trim_end_matches('\r').strip_suffix(": test"))
        .map(str::to_owned)
        .collect()
}

/// Run a non-test program directly on one CPU ticket (for `cargo run` or explicit `wc-tickets run`).
pub fn run_one(name: &str, program: OsString, args: &[OsString], start: impl Fn() -> io::Result<()>) -> io::Result<i32> {
    let source = TicketSource::open(name, 1, start)?;
    let cancel = win::event()?;
    let Some(ticket) = source.acquire(&cancel)? else {
        return Ok(1);
    };
    let code = exec_on_ticket(&program, args, 0, true);
    drop(ticket);
    code
}

/// Run a single-ticket child directly with inherited stdio and overtime enforcement.
fn exec_on_ticket(program: &OsString, args: &[OsString], extra_max: u32, set_test_env: bool) -> io::Result<i32> {
    let own = unique_name();
    let _own_sem = win::semaphore(&own, 1)?;
    let mut cmd = Command::new(program);
    cmd.args(args)
        .env(INHERITED_ENV, &own)
        .env(EXTRA_MAX_ENV, extra_max.to_string())
        .env_remove("CARGO_MAKEFLAGS")
        .env_remove("MAKEFLAGS")
        .env_remove("MFLAGS");
    if set_test_env {
        cmd.env("RUST_TEST_THREADS", "1").env("RAYON_NUM_THREADS", "1");
    }
    let job = win::job_kill_on_close()?;
    let mut child = cmd.creation_flags(CREATE_SUSPENDED).spawn()?;
    if let Err(e) = win::assign_and_resume(&job, child.as_raw_handle()) {
        let _ = child.kill();
        let _ = child.wait();
        return Err(e);
    }
    let limit = hold_limit().as_millis().min(u128::from(u32::MAX - 1)) as u32;
    if win::wait(child.as_raw_handle(), limit) {
        return Ok(child.wait()?.code().unwrap_or(1));
    }
    eprintln!("{}", overtime(program.as_os_str()));
    win::terminate(&job, OVERTIME_EXIT as u32);
    child.wait()?;
    Ok(OVERTIME_EXIT)
}

/// Run a `libtest` test binary, holding one ticket per running test thread and taking more back
/// whenever tickets free up while tests are still queued.
pub fn run_tests(name: &str, max: u32, program: OsString, args: &[OsString], start: impl Fn() -> io::Result<()>) -> io::Result<i32> {
    let parsed = parse_libtest_args(args);
    if parsed.metadata_only {
        return Ok(Command::new(&program).args(args).status()?.code().unwrap_or(1));
    }
    if parsed.passthrough_one {
        let source = TicketSource::open(name, max, start)?;
        let cancel = win::event()?;
        let Some(ticket) = source.acquire(&cancel)? else {
            return Ok(1);
        };
        let extra = if parsed.user_threads == Some(1) { 0 } else { source.extra_max() };
        let code = exec_on_ticket(&program, args, extra, true);
        drop(ticket);
        return code;
    }

    let list_out = Command::new(&program)
        .args(&parsed.list_args)
        .args(["--list", "--format=terse"])
        .output()?;
    if !list_out.status.success() {
        let _ = io::stdout().write_all(&list_out.stdout);
        let _ = io::stderr().write_all(&list_out.stderr);
        return Ok(list_out.status.code().unwrap_or(1));
    }

    let all_matching = parse_list(&list_out.stdout);
    let (runnable, ignored_count) = if !parsed.ignored && !parsed.include_ignored && !all_matching.is_empty() {
        let ign_out = Command::new(&program)
            .args(&parsed.list_args)
            .args(["--ignored", "--list", "--format=terse"])
            .output()?;
        if ign_out.status.success() {
            let ignored: HashSet<String> = parse_list(&ign_out.stdout).into_iter().collect();
            let count = ignored.len();
            let run: Vec<String> = all_matching.into_iter().filter(|t| !ignored.contains(t)).collect();
            (run, count)
        } else {
            (all_matching, 0)
        }
    } else {
        (all_matching, 0)
    };

    if runnable.is_empty() {
        // Zero tests to run: hold zero tickets and let libtest print its exact summary.
        return Ok(Command::new(&program).args(args).status()?.code().unwrap_or(1));
    }

    let max_cap = parsed.user_threads.map_or(max.max(1), |u| max.max(1).min(u));
    if runnable.len() == 1 {
        let source = TicketSource::open(name, max_cap, start)?;
        let cancel = win::event()?;
        let Some(ticket) = source.acquire(&cancel)? else {
            return Ok(1);
        };
        let code = exec_on_ticket(&program, args, source.extra_max(), true);
        drop(ticket);
        return code;
    }

    run_dynamic(name, max_cap, program, &parsed, runnable, ignored_count, start)
}

struct WorkerOutcome {
    name: String,
    ok: bool,
    stdout: Vec<u8>,
    stderr: Vec<u8>,
}

fn spawn_and_wait_worker(
    program: &OsString,
    test_name: &str,
    worker_args: &[OsString],
    nocapture: bool,
    extra_max: u32,
    job: &win::Owned,
    overtime_flag: &AtomicBool,
    cancel: &win::Owned,
    active: &(Mutex<usize>, Condvar),
) -> io::Result<WorkerOutcome> {
    let own = unique_name();
    let _own_sem = win::semaphore(&own, 1)?;
    let mut cmd = Command::new(program);
    cmd.arg("--exact")
        .arg(test_name)
        .arg("--test-threads=1")
        .args(worker_args)
        .env(INHERITED_ENV, &own)
        .env(EXTRA_MAX_ENV, extra_max.to_string())
        .env("RUST_TEST_THREADS", "1")
        .env("RAYON_NUM_THREADS", "1")
        .env_remove("CARGO_MAKEFLAGS")
        .env_remove("MAKEFLAGS")
        .env_remove("MFLAGS");
    if !nocapture {
        cmd.stdout(Stdio::piped()).stderr(Stdio::piped());
    }
    let mut child = cmd.creation_flags(CREATE_SUSPENDED).spawn()?;
    if let Err(e) = win::assign_and_resume(job, child.as_raw_handle()) {
        let _ = child.kill();
        let _ = child.wait();
        if overtime_flag.load(Ordering::SeqCst) {
            return Ok(WorkerOutcome { name: test_name.to_owned(), ok: false, stdout: Vec::new(), stderr: Vec::new() });
        }
        return Err(e);
    }

    let out_reader = child.stdout.take().map(|mut r| {
        std::thread::spawn(move || {
            let mut buf = Vec::new();
            let _ = r.read_to_end(&mut buf);
            buf
        })
    });
    let err_reader = child.stderr.take().map(|mut r| {
        std::thread::spawn(move || {
            let mut buf = Vec::new();
            let _ = r.read_to_end(&mut buf);
            buf
        })
    });

    let limit = hold_limit().as_millis().min(u128::from(u32::MAX - 1)) as u32;
    if !win::wait(child.as_raw_handle(), limit) {
        if !overtime_flag.swap(true, Ordering::SeqCst) {
            eprintln!("{}", overtime(program.as_os_str()));
        }
        win::set(cancel);
        win::terminate(job, OVERTIME_EXIT as u32);
        let (lock, cvar) = active;
        let _g = lock.lock().unwrap();
        cvar.notify_all();
    }
    let status = child.wait()?;
    let stdout = out_reader.and_then(|h| h.join().ok()).unwrap_or_default();
    let stderr = err_reader.and_then(|h| h.join().ok()).unwrap_or_default();
    Ok(WorkerOutcome { name: test_name.to_owned(), ok: status.success(), stdout, stderr })
}

fn extract_failure_detail(name: &str, stdout: &[u8], stderr: &[u8]) -> String {
    let text = String::from_utf8_lossy(stdout);
    let header = format!("---- {name} stdout ----");
    let mut detail = String::new();
    if let Some(start) = text.find(&header) {
        let rest = &text[start..];
        let end = rest.find("\n\nfailures:\n").unwrap_or(rest.len());
        detail.push_str(rest[..end].trim_end());
    } else if !text.trim().is_empty() {
        detail.push_str(text.trim_end());
    }
    let err = String::from_utf8_lossy(stderr);
    if !err.trim().is_empty() {
        if !detail.is_empty() {
            detail.push('\n');
        }
        detail.push_str(err.trim_end());
    }
    detail
}

fn run_dynamic(
    name: &str,
    max: u32,
    program: OsString,
    parsed: &ParsedArgs,
    runnable: Vec<String>,
    ignored_count: usize,
    start: impl Fn() -> io::Result<()>,
) -> io::Result<i32> {
    let started = Instant::now();
    let total = runnable.len();
    let max_workers = (max.max(1) as usize).min(total);
    let source = TicketSource::open(name, max, start)?;
    let extra_max = source.extra_max();
    let job = Arc::new(win::job_kill_on_close()?);
    let cancel = Arc::new(win::event()?);
    let overtime_flag = Arc::new(AtomicBool::new(false));
    let active = Arc::new((Mutex::new(0usize), Condvar::new()));
    let io_lock = Arc::new(Mutex::new(()));
    let passed = Arc::new(Mutex::new(0usize));
    let failures: Arc<Mutex<Vec<(String, String)>>> = Arc::new(Mutex::new(Vec::new()));
    let spawn_err: Arc<Mutex<Option<io::Error>>> = Arc::new(Mutex::new(None));

    {
        let _g = io_lock.lock().unwrap();
        println!("\nrunning {total} test{}", if total == 1 { "" } else { "s" });
        let _ = io::stdout().flush();
    }

    let program = Arc::new(program);
    let worker_args = Arc::new(parsed.worker_args.clone());
    let quiet = parsed.quiet;
    let nocapture = parsed.nocapture;
    let show_output = parsed.show_output;

    let mut handles = Vec::with_capacity(total);
    for test_name in runnable {
        {
            let (lock, cvar) = &*active;
            let mut count = lock.lock().unwrap();
            while *count >= max_workers && !overtime_flag.load(Ordering::SeqCst) {
                count = cvar.wait(count).unwrap();
            }
        }
        if overtime_flag.load(Ordering::SeqCst) {
            break;
        }
        let Some(ticket) = source.acquire(&cancel)? else {
            break;
        };
        if overtime_flag.load(Ordering::SeqCst) {
            drop(ticket);
            break;
        }
        {
            let (lock, _) = &*active;
            *lock.lock().unwrap() += 1;
        }

        let program = program.clone();
        let worker_args = worker_args.clone();
        let job = job.clone();
        let overtime_flag = overtime_flag.clone();
        let cancel = cancel.clone();
        let active = active.clone();
        let io_lock = io_lock.clone();
        let passed = passed.clone();
        let failures = failures.clone();
        let spawn_err = spawn_err.clone();

        handles.push(std::thread::spawn(move || {
            let outcome = spawn_and_wait_worker(
                &program,
                &test_name,
                &worker_args,
                nocapture,
                extra_max,
                &job,
                &overtime_flag,
                &cancel,
                &active,
            );
            // Return the ticket to the broker BEFORE decrementing `active`, so any waking
            // scheduler loop sees the freed ticket immediately.
            drop(ticket);
            {
                let (lock, cvar) = &*active;
                let mut count = lock.lock().unwrap();
                *count = count.saturating_sub(1);
                cvar.notify_one();
            }
            match outcome {
                Ok(out) => {
                    if overtime_flag.load(Ordering::SeqCst) {
                        return;
                    }
                    let _g = io_lock.lock().unwrap();
                    if out.ok {
                        *passed.lock().unwrap() += 1;
                        if quiet {
                            print!(".");
                            let _ = io::stdout().flush();
                        } else {
                            println!("test {} ... ok", out.name);
                        }
                        if show_output && !nocapture {
                            let detail = extract_failure_detail(&out.name, &out.stdout, &out.stderr);
                            if !detail.is_empty() {
                                println!("{detail}");
                            }
                        }
                    } else {
                        if quiet {
                            print!("F");
                            let _ = io::stdout().flush();
                        } else {
                            println!("test {} ... FAILED", out.name);
                        }
                        let detail = extract_failure_detail(&out.name, &out.stdout, &out.stderr);
                        failures.lock().unwrap().push((out.name, detail));
                    }
                }
                Err(e) => {
                    let mut slot = spawn_err.lock().unwrap();
                    if slot.is_none() {
                        *slot = Some(e);
                    }
                }
            }
        }));
    }

    for h in handles {
        let _ = h.join();
    }

    if overtime_flag.load(Ordering::SeqCst) {
        return Ok(OVERTIME_EXIT);
    }
    if let Some(e) = spawn_err.lock().unwrap().take() {
        return Err(e);
    }

    let passed = *passed.lock().unwrap();
    let mut failures = failures.lock().unwrap();
    failures.sort_by(|a, b| a.0.cmp(&b.0));
    let failed = failures.len();
    if quiet {
        println!();
    }
    if failed > 0 {
        println!("\nfailures:\n");
        for (_, detail) in failures.iter() {
            if !detail.is_empty() {
                println!("{detail}\n");
            }
        }
        println!("failures:");
        for (name, _) in failures.iter() {
            println!("    {name}");
        }
    }
    let verdict = if failed == 0 { "ok" } else { "FAILED" };
    println!(
        "\ntest result: {verdict}. {passed} passed; {failed} failed; {ignored_count} ignored; 0 measured; 0 filtered out; finished in {:.2}s\n",
        started.elapsed().as_secs_f64()
    );
    Ok(if failed == 0 { 0 } else { 101 })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn os(xs: &[&str]) -> Vec<OsString> {
        xs.iter().map(OsString::from).collect()
    }

    #[test]
    fn parses_libtest_flags_into_list_and_worker_args() {
        let p = parse_libtest_args(&os(&["--quiet", "foo::", "--skip", "bar", "--nocapture", "--test-threads", "4", "--color=always"]));
        assert!(!p.metadata_only && !p.passthrough_one && p.quiet && p.nocapture);
        assert_eq!(p.user_threads, Some(4));
        assert_eq!(p.list_args, os(&["foo::", "--skip", "bar"]));
        assert_eq!(p.worker_args, os(&["--nocapture", "--color=always"]));

        let single = parse_libtest_args(&os(&["--test-threads=1", "foo"]));
        assert!(single.passthrough_one);

        let list = parse_libtest_args(&os(&["--list", "--format=terse"]));
        assert!(list.metadata_only);
    }

    #[test]
    fn parses_terse_list_with_crlf_and_skips_benchmarks() {
        let out = b"a::one: test\r\nb::two: test\r\nc::bench: benchmark\r\n";
        assert_eq!(parse_list(out), vec!["a::one", "b::two"]);
    }
}
