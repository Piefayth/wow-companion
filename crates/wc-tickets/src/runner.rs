//! Cargo's target runner. `wc-dev cargo` names the mode from Cargo's subcommand: `wc-tickets tests`
//! for `cargo test`/`bench` (always a `libtest` binary), `wc-tickets run` for any other program.
//!
//! `libtest` fixes its thread count at launch, so it can neither grow when tickets free up nor give
//! tickets back during a single-threaded tail. The runner therefore owns scheduling: under its first
//! ticket it asks the binary which tests the arguments select (`--list`), then runs each in its own
//! `--exact` process on one ticket, taking a ticket per test as the broker grants it and returning
//! it the moment that test ends. Held tickets always equal running tests.
use crate::{
    EXTRA_MAX_ENV, INHERITED_ENV, Lease, OVERTIME_EXIT, Want, acquire_or_start_cancelable,
    hold_limit, overtime, priority, unique_name, win,
};
use std::{
    ffi::OsString,
    io::{self, Read, Write},
    os::windows::{io::AsRawHandle, process::CommandExt},
    process::{Child, Command, Stdio},
    sync::{
        Condvar, Mutex,
        atomic::{AtomicBool, Ordering},
    },
    thread::JoinHandle,
    time::Instant,
};

const CREATE_SUSPENDED: u32 = 4;

/// Where this runner's tickets come from: an ancestor's exported allotment, else the broker.
enum Source<F> {
    Inherited(win::Owned),
    Broker { name: String, max: u32, start: F },
}

/// One ticket, given back when dropped, and when it was granted: its hold limit counts from then.
struct Ticket<'a> {
    held: Held<'a>,
    granted: Instant,
}

enum Held<'a> {
    Inherited(&'a win::Owned),
    Broker(#[allow(dead_code)] Lease),
}

impl Drop for Ticket<'_> {
    fn drop(&mut self) {
        if let Held::Inherited(sem) = self.held {
            win::give(sem, 1);
        }
    }
}

impl<F: Fn() -> io::Result<()>> Source<F> {
    fn open(name: &str, max: u32, start: F) -> io::Result<Self> {
        Ok(match std::env::var(INHERITED_ENV).ok().filter(|n| !n.is_empty()) {
            Some(parent) => Self::Inherited(win::open_semaphore(&parent)?),
            None => Self::Broker { name: name.to_owned(), max: max.max(1), start },
        })
    }

    /// Most extra tickets a parallel block inside one test may lease (`parallel`): none when the
    /// allotment is an ancestor's, as those tokens are counted by the processes that took them.
    fn extra_max(&self) -> u32 {
        match self {
            Self::Inherited(_) => 0,
            Self::Broker { max, .. } => max - 1,
        }
    }

    /// Wait for one ticket; `None` once `cancel` is signalled.
    fn take(&self, cancel: &win::Owned) -> io::Result<Option<Ticket<'_>>> {
        let held = match self {
            Self::Inherited(sem) => win::take_or_cancel(sem, cancel).then_some(Held::Inherited(sem)),
            Self::Broker { name, start, .. } => {
                let want = Want { min: 1, max: 1, priority: priority() };
                acquire_or_start_cancelable(name, want, cancel, start)?.map(Held::Broker)
            }
        };
        Ok(held.map(|held| Ticket { held, granted: Instant::now() }))
    }
}

/// A child on one ticket: its own semaphore for nested work, one test thread, one Rayon thread
/// (Rayon cannot resize its pool, so it is sized to the one ticket held), and no jobserver.
fn on_one_ticket(program: &OsString, extra_max: u32) -> io::Result<(Command, win::Owned)> {
    let own = unique_name();
    let sem = win::semaphore(&own, 1)?;
    let mut cmd = Command::new(program);
    cmd.env(INHERITED_ENV, &own)
        .env(EXTRA_MAX_ENV, extra_max.to_string())
        .env("RUST_TEST_THREADS", "1")
        .env("RAYON_NUM_THREADS", "1")
        .env_remove("CARGO_MAKEFLAGS")
        .env_remove("MAKEFLAGS")
        .env_remove("MFLAGS");
    Ok((cmd, sem))
}

/// Start `cmd` inside `job`, so nothing it starts outlives the runner.
fn spawn_in(job: &win::Owned, cmd: &mut Command) -> io::Result<Child> {
    let mut child = cmd.creation_flags(CREATE_SUSPENDED).spawn()?;
    if let Err(e) = win::assign_and_resume(job, child.as_raw_handle()) {
        let _ = child.kill();
        let _ = child.wait();
        return Err(e);
    }
    Ok(child)
}

fn read_all(r: Option<impl Read + Send + 'static>) -> Option<JoinHandle<Vec<u8>>> {
    r.map(|mut r| {
        std::thread::spawn(move || {
            let mut buf = Vec::new();
            let _ = r.read_to_end(&mut buf);
            buf
        })
    })
}

/// Wait for `child` until its ticket's hold limit; false if it ran past it.
fn within_hold_limit(child: &Child, granted: Instant) -> bool {
    let left = hold_limit().saturating_sub(granted.elapsed());
    win::wait(child.as_raw_handle(), left.as_millis().min(u128::from(u32::MAX - 1)) as u32)
}

/// Run `program args` with inherited output on the ticket already held, stopped past the hold limit.
fn exec(program: &OsString, args: &[OsString], extra_max: u32, granted: Instant) -> io::Result<i32> {
    let (mut cmd, _sem) = on_one_ticket(program, extra_max)?;
    cmd.args(args);
    let job = win::job_kill_on_close()?;
    let mut child = spawn_in(&job, &mut cmd)?;
    if within_hold_limit(&child, granted) {
        return Ok(child.wait()?.code().unwrap_or(1));
    }
    eprintln!("{}", overtime(program.as_os_str()));
    win::terminate(&job, OVERTIME_EXIT as u32);
    child.wait()?;
    Ok(OVERTIME_EXIT)
}

/// `wc-tickets run <program> <args>`: any program Cargo runs other than a test binary, on one ticket.
pub fn run_program(name: &str, max: u32, program: OsString, args: &[OsString], start: impl Fn() -> io::Result<()>) -> io::Result<i32> {
    let source = Source::open(name, max, start)?;
    let never = win::event()?;
    let Some(ticket) = source.take(&never)? else { unreachable!("nothing cancels it") };
    exec(&program, args, source.extra_max(), ticket.granted)
}

/// What the runner does with each stable `libtest` option. Anything else is refused: the runner
/// cannot honour an option it does not schedule by.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Role {
    /// Chooses which tests run: given to `--list`.
    Select,
    /// Chooses which tests run and how a selected one runs: given to `--list` and every test.
    SelectAndRun,
    /// How one test runs: given to every test.
    Run,
    Quiet,
    Format,
    Threads,
    /// Output captured by the runner is shown for passing tests too.
    ShowOutput,
    /// Tests print straight to the console.
    NoCapture,
    /// Not a test run (`--list`, help): the binary answers it itself.
    Direct,
}

/// `libtest`'s stable options: name, whether it takes a value, role.
const OPTIONS: &[(&str, bool, Role)] = &[
    ("--skip", true, Role::Select),
    ("--exact", false, Role::Select),
    ("--exclude-should-panic", false, Role::Select),
    ("--test", false, Role::Select),
    ("--ignored", false, Role::SelectAndRun),
    ("--include-ignored", false, Role::SelectAndRun),
    ("--bench", false, Role::SelectAndRun),
    ("--color", true, Role::Run),
    ("--show-output", false, Role::ShowOutput),
    ("--nocapture", false, Role::NoCapture),
    ("--no-capture", false, Role::NoCapture),
    ("-q", false, Role::Quiet),
    ("--quiet", false, Role::Quiet),
    ("--format", true, Role::Format),
    ("--test-threads", true, Role::Threads),
    ("--list", false, Role::Direct),
    ("-h", false, Role::Direct),
    ("--help", false, Role::Direct),
];

#[derive(Debug, Default, PartialEq, Eq)]
struct Plan {
    /// Arguments to `--list`: filters and selecting options.
    select: Vec<OsString>,
    /// Arguments to every test's own run.
    run: Vec<OsString>,
    /// Ignored tests are themselves selected (`--ignored`, `--include-ignored`).
    runs_ignored: bool,
    quiet: bool,
    show_output: bool,
    nocapture: bool,
    threads: Option<u32>,
}

#[derive(Debug, PartialEq, Eq)]
enum Parsed {
    Direct,
    Tests(Plan),
}

fn parse(args: &[OsString]) -> Result<Parsed, String> {
    let mut plan = Plan::default();
    let mut direct = false;
    let mut it = args.iter();
    while let Some(arg) = it.next() {
        let text = arg.to_string_lossy();
        if text == "--" {
            plan.select.push(arg.clone());
            plan.select.extend(it.by_ref().cloned());
            break;
        }
        if !text.starts_with('-') {
            plan.select.push(arg.clone());
            continue;
        }
        let (flag, inline) = match text.split_once('=') {
            Some((f, v)) => (f, Some(v)),
            None => (text.as_ref(), None),
        };
        let &(_, takes, role) = OPTIONS
            .iter()
            .find(|(name, ..)| *name == flag)
            .ok_or_else(|| format!("{text} is not a libtest option `wc-tickets tests` can schedule by"))?;
        let value = match (takes, inline) {
            (true, Some(v)) => Some(OsString::from(v)),
            (true, None) => Some(it.next().cloned().ok_or_else(|| format!("{flag} needs a value"))?),
            (false, None) => None,
            (false, Some(_)) => return Err(format!("{flag} takes no value")),
        };
        let keep = |to: &mut Vec<OsString>| {
            to.push(OsString::from(flag));
            to.extend(value.clone());
        };
        match role {
            Role::Select => keep(&mut plan.select),
            Role::SelectAndRun => {
                keep(&mut plan.select);
                keep(&mut plan.run);
                plan.runs_ignored |= flag != "--bench";
            }
            Role::Run => keep(&mut plan.run),
            Role::ShowOutput => plan.show_output = true,
            Role::NoCapture => {
                plan.nocapture = true;
                keep(&mut plan.run);
            }
            Role::Quiet => plan.quiet = true,
            Role::Format => match value.as_ref().and_then(|v| v.to_str()) {
                Some("terse") => plan.quiet = true,
                Some("pretty") => plan.quiet = false,
                _ => return Err(format!("--format {value:?}: `wc-tickets tests` prints only pretty or terse")),
            },
            Role::Threads => {
                let n = value.as_ref().and_then(|v| v.to_str()).and_then(|v| v.parse::<u32>().ok()).filter(|&n| n > 0);
                plan.threads = Some(n.ok_or_else(|| format!("--test-threads {value:?} is not a positive number"))?);
            }
            Role::Direct => direct = true,
        }
    }
    Ok(if direct { Parsed::Direct } else { Parsed::Tests(plan) })
}

/// The tests `libtest --list --format terse` printed (`: benchmark` entries run once as tests).
fn parse_list(stdout: &[u8]) -> Result<Vec<String>, String> {
    String::from_utf8_lossy(stdout)
        .lines()
        .map(|l| l.trim_end_matches('\r'))
        .filter(|l| !l.is_empty())
        .map(|l| {
            l.strip_suffix(": test")
                .or_else(|| l.strip_suffix(": benchmark"))
                .map(str::to_owned)
                .ok_or_else(|| format!("unexpected --list line {l:?}"))
        })
        .collect()
}

/// The tests `program` lists for `select` (and `--ignored` when `ignored`), asked under the
/// ticket already held. `Err(code)` when the listing itself failed or ran past the hold limit.
fn list(program: &OsString, select: &[OsString], ignored: bool, granted: Instant) -> io::Result<Result<Vec<String>, i32>> {
    let mut cmd = Command::new(program);
    cmd.args(["--list", "--format", "terse"]);
    if ignored {
        cmd.arg("--ignored");
    }
    cmd.args(select).stdout(Stdio::piped()).stderr(Stdio::piped());
    let job = win::job_kill_on_close()?;
    let mut child = spawn_in(&job, &mut cmd)?;
    let (out, err) = (read_all(child.stdout.take()), read_all(child.stderr.take()));
    if !within_hold_limit(&child, granted) {
        eprintln!("{}", overtime(program.as_os_str()));
        win::terminate(&job, OVERTIME_EXIT as u32);
        child.wait()?;
        return Ok(Err(OVERTIME_EXIT));
    }
    let status = child.wait()?;
    let joined = |h: Option<JoinHandle<Vec<u8>>>| h.and_then(|h| h.join().ok()).unwrap_or_default();
    let (out, err) = (joined(out), joined(err));
    if !status.success() {
        io::stdout().write_all(&out)?;
        io::stderr().write_all(&err)?;
        return Ok(Err(status.code().unwrap_or(1)));
    }
    parse_list(&out).map(Ok).map_err(io::Error::other)
}

/// `wc-tickets tests <binary> <args>`.
pub fn run_tests(name: &str, max: u32, program: OsString, args: &[OsString], start: impl Fn() -> io::Result<()>) -> io::Result<i32> {
    let parsed = parse(args).map_err(io::Error::other)?;
    let cap = match &parsed {
        Parsed::Tests(Plan { threads: Some(n), .. }) => max.min(*n),
        _ => max,
    }
    .max(1);
    let source = Source::open(name, cap, start)?;
    let cancel = win::event()?;
    let Some(first) = source.take(&cancel)? else { unreachable!("nothing cancels the first ticket") };
    let plan = match parsed {
        Parsed::Direct => return exec(&program, args, source.extra_max(), first.granted),
        Parsed::Tests(plan) => plan,
    };
    let selected = match list(&program, &plan.select, false, first.granted)? {
        Ok(tests) => tests,
        Err(code) => return Ok(code),
    };
    let ignored = if plan.runs_ignored || selected.is_empty() {
        Vec::new()
    } else {
        match list(&program, &plan.select, true, first.granted)? {
            Ok(tests) => tests,
            Err(code) => return Ok(code),
        }
    };
    let tests = selected.into_iter().filter(|t| !ignored.contains(t)).collect();
    Suite::new(&program, &plan, source.extra_max())?.run(&source, first, &cancel, cap as usize, tests, ignored)
}

/// One run of a test binary's selected tests, each in its own process on its own ticket.
struct Suite<'a> {
    program: &'a OsString,
    plan: &'a Plan,
    extra_max: u32,
    job: win::Owned,
    overtime: AtomicBool,
    running: (Mutex<usize>, Condvar),
    report: Mutex<Report>,
}

#[derive(Default)]
struct Report {
    passed: usize,
    /// Each failed test with everything it printed.
    failed: Vec<(String, Vec<u8>)>,
    error: Option<io::Error>,
}

impl<'a> Suite<'a> {
    fn new(program: &'a OsString, plan: &'a Plan, extra_max: u32) -> io::Result<Self> {
        Ok(Self {
            program,
            plan,
            extra_max,
            job: win::job_kill_on_close()?,
            overtime: AtomicBool::new(false),
            running: (Mutex::new(0), Condvar::new()),
            report: Mutex::new(Report::default()),
        })
    }

    fn say(&self, name: &str, verdict: &str, mark: &str) {
        if self.plan.quiet {
            print!("{mark}");
        } else {
            println!("test {name} ... {verdict}");
        }
        let _ = io::stdout().flush();
    }

    fn run<F: Fn() -> io::Result<()>>(
        &self,
        source: &Source<F>,
        first: Ticket<'_>,
        cancel: &win::Owned,
        cap: usize,
        tests: Vec<String>,
        ignored: Vec<String>,
    ) -> io::Result<i32> {
        let started = Instant::now();
        println!("\nrunning {} tests", tests.len() + ignored.len());
        for name in &ignored {
            self.say(name, "ignored", "i");
        }
        let mut first = Some(first);
        std::thread::scope(|scope| -> io::Result<()> {
            for name in &tests {
                {
                    let (lock, cvar) = &self.running;
                    let mut running = lock.lock().unwrap();
                    while *running >= cap && !self.overtime.load(Ordering::SeqCst) {
                        running = cvar.wait(running).unwrap();
                    }
                    if self.overtime.load(Ordering::SeqCst) {
                        break;
                    }
                    *running += 1;
                }
                let ticket = match first.take() {
                    Some(t) => Some(t),
                    None => source.take(cancel)?,
                };
                let Some(ticket) = ticket else { break };
                scope.spawn(move || {
                    let outcome = self.one(name, ticket.granted, cancel);
                    drop(ticket);
                    self.record(name, outcome);
                    let (lock, cvar) = &self.running;
                    *lock.lock().unwrap() -= 1;
                    cvar.notify_one();
                });
            }
            Ok(())
        })?;
        if self.overtime.load(Ordering::SeqCst) {
            return Ok(OVERTIME_EXIT);
        }
        let report = std::mem::take(&mut *self.report.lock().unwrap());
        if let Some(e) = report.error {
            return Err(e);
        }
        let mut failed = report.failed;
        failed.sort_by(|a, b| a.0.cmp(&b.0));
        if self.plan.quiet {
            println!();
        }
        let mut out = io::stdout().lock();
        if !failed.is_empty() {
            writeln!(out, "\nfailures:\n")?;
            for (_, printed) in &failed {
                out.write_all(printed)?;
                writeln!(out)?;
            }
            writeln!(out, "failures:")?;
            for (name, _) in &failed {
                writeln!(out, "    {name}")?;
            }
        }
        writeln!(
            out,
            "\ntest result: {}. {} passed; {} failed; {} ignored; finished in {:.2}s\n",
            if failed.is_empty() { "ok" } else { "FAILED" },
            report.passed,
            failed.len(),
            ignored.len(),
            started.elapsed().as_secs_f64()
        )?;
        Ok(if failed.is_empty() { 0 } else { 101 })
    }

    /// Run test `name` alone: whether it passed, and everything it printed.
    fn one(&self, name: &str, granted: Instant, cancel: &win::Owned) -> io::Result<(bool, Vec<u8>)> {
        let (mut cmd, _sem) = on_one_ticket(self.program, self.extra_max)?;
        cmd.args(&self.plan.run).args(["--test-threads=1", "--exact", name]);
        if !self.plan.nocapture {
            cmd.stdout(Stdio::piped()).stderr(Stdio::piped());
        }
        let mut child = spawn_in(&self.job, &mut cmd)?;
        let (out, err) = (read_all(child.stdout.take()), read_all(child.stderr.take()));
        if !within_hold_limit(&child, granted) && !self.overtime.swap(true, Ordering::SeqCst) {
            eprintln!("{}", overtime(self.program.as_os_str()));
            win::set(cancel);
            win::terminate(&self.job, OVERTIME_EXIT as u32);
            self.running.1.notify_all();
        }
        let ok = child.wait()?.success();
        let mut printed = out.and_then(|h| h.join().ok()).unwrap_or_default();
        printed.extend(err.and_then(|h| h.join().ok()).unwrap_or_default());
        Ok((ok, printed))
    }

    fn record(&self, name: &str, outcome: io::Result<(bool, Vec<u8>)>) {
        if self.overtime.load(Ordering::SeqCst) {
            return;
        }
        let mut report = self.report.lock().unwrap();
        match outcome {
            Ok((true, printed)) => {
                report.passed += 1;
                self.say(name, "ok", ".");
                if self.plan.show_output {
                    let _ = io::stdout().write_all(&printed);
                }
            }
            Ok((false, printed)) => {
                self.say(name, "FAILED", "F");
                report.failed.push((name.to_owned(), printed));
            }
            Err(e) => {
                report.error.get_or_insert(e);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn os(xs: &[&str]) -> Vec<OsString> {
        xs.iter().map(OsString::from).collect()
    }

    #[test]
    fn splits_libtest_options_by_role_and_refuses_the_rest() {
        let Ok(Parsed::Tests(p)) = parse(&os(&[
            "--quiet", "foo::", "--skip", "bar", "--nocapture", "--test-threads", "4", "--color=always", "--ignored", "--", "-odd",
        ])) else {
            panic!()
        };
        assert!(p.quiet && p.nocapture && p.runs_ignored && !p.show_output);
        assert_eq!(p.threads, Some(4));
        assert_eq!(p.select, os(&["foo::", "--skip", "bar", "--ignored", "--", "-odd"]));
        assert_eq!(p.run, os(&["--nocapture", "--color", "always", "--ignored"]));

        assert_eq!(parse(&os(&["foo", "--list"])), Ok(Parsed::Direct));
        assert_eq!(parse(&os(&["--help"])), Ok(Parsed::Direct));
        for refused in [
            &["--format", "json"][..],
            &["-Z", "unstable-options"][..],
            &["--shuffle"][..],
            &["--logfile", "x"][..],
            &["--test-threads=0"][..],
            &["--skip"][..],
            &["--exact=yes"][..],
        ] {
            assert!(parse(&os(refused)).is_err(), "{refused:?}");
        }
    }

    #[test]
    fn reads_the_terse_list_strictly_with_benchmarks_as_tests() {
        let out = b"a::one: test\r\nb::two: test\r\nc::bench: benchmark\r\n";
        assert_eq!(parse_list(out).unwrap(), vec!["a::one", "b::two", "c::bench"]);
        assert!(parse_list(b"some-host\r\n").is_err());
    }
}
