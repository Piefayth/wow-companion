//! The machine's CPU tickets. One ticket is permission to keep one core busy; a process holds
//! as many as threads it keeps computing, and only while it computes.
//!
//! A broker owns the budget and hands tickets out over a named pipe, one connection per lease,
//! after the robust-jobserver design (rust-lang/cargo#14102): when a holder exits or is killed,
//! Windows closes its end, and the broker takes its tickets back. A shared jobserver semaphore
//! cannot do that, and drains a little with every killed build.
//!
//! Tools that speak only the classic jobserver protocol (cargo, rustc) get a private semaphore
//! holding exactly the tickets their lease was granted; it dies with them. Every program Cargo runs
//! goes through `wc-tickets tests` (`runner`); a test binary there holds one ticket per running
//! test or parallel thread and takes more as they free up (`gate`, `parallel`). A holder can also export
//! its tickets to the children it waits on (`Lease::export`), which then draw from that allotment
//! instead of the broker, so nested builds cannot deadlock on their ancestors.
extern crate self as wc_tickets;
#[cfg(test)]
#[macro_use]
extern crate wc_tickets_macros;

pub mod gate;
pub mod parallel;
pub mod pool;
mod runner;
mod win;

pub use parallel::{par_for_each, par_for_each_init, par_map_init, par_try_for_each};
pub use pool::Want;
pub use wc_tickets_macros::test;
pub use win::{DetachError, Job};
use pool::{Id, Pool};
use std::{
    collections::{BTreeMap, HashMap},
    ffi::OsString,
    io,
    path::PathBuf,
    process::Command,
    sync::{
        Arc, Mutex,
        atomic::{AtomicU32, Ordering},
    },
    time::{Duration, Instant},
};

/// The broker's pipe name; tests set their own.
pub const PIPE_ENV: &str = "WC_TICKETS_PIPE";
/// The priority a process's leases ask with (0 first; the orchestrator sets it from the card).
pub const PRIORITY_ENV: &str = "WC_TICKETS_PRIORITY";
/// Most tickets one test binary holds at once, its tests and parallel threads together (default: all
/// free).
pub const TESTS_MAX_ENV: &str = "WC_TICKETS_TESTS_MAX";
/// Most tickets one wrapped rustc takes for its parallel codegen.
pub const RUSTC_MAX_ENV: &str = "WC_TICKETS_RUSTC_MAX";
/// A wrapper `wrap` runs the compiler through (e.g. sccache).
pub const NEXT_WRAPPER_ENV: &str = "WC_TICKETS_NEXT_WRAPPER";
/// Where `serve` reads its budget from, if not the default file.
pub const BUDGET_ENV: &str = "WC_TICKETS_BUDGET_FILE";

/// Seconds one holder may keep its tickets, if not the default (tests set it).
pub const HOLD_ENV: &str = "WC_TICKETS_HOLD_SECS";
const HOLD_DEFAULT_SECS: u64 = 900;

/// Every variable through which a process inherits its ticket setting, for a process that must
/// start outside it (a test's own broker).
pub const ENV_VARS: [&str; 9] = [PIPE_ENV, PRIORITY_ENV, TESTS_MAX_ENV, RUSTC_MAX_ENV, NEXT_WRAPPER_ENV, BUDGET_ENV, INHERITED_ENV, IDLE_ENV, HOLD_ENV];

/// The longest a holder may compute on its tickets, counted from their grant, never from when it
/// asked: time spent waiting for tickets is not running. The holder stops its own work past it.
pub fn hold_limit() -> Duration {
    Duration::from_secs(std::env::var(HOLD_ENV).ok().and_then(|s| s.parse().ok()).unwrap_or(HOLD_DEFAULT_SECS))
}

/// How every holder stopped for overtime says so, so its caller can tell a hang from a failure.
pub const OVERTIME: &str = "wc-tickets: stopped after holding its tickets for";
/// The exit code of work stopped for overtime.
pub const OVERTIME_EXIT: i32 = 124;

pub fn overtime(program: &std::ffi::OsStr) -> String {
    format!("{OVERTIME} {} s: {}", hold_limit().as_secs(), program.to_string_lossy())
}

pub fn pipe_name() -> String {
    std::env::var(PIPE_ENV).unwrap_or_else(|_| "wc-tickets".into())
}

pub fn priority() -> u8 {
    std::env::var(PRIORITY_ENV).ok().and_then(|p| p.parse().ok()).unwrap_or(2)
}

/// The one place the budget is set: a file holding a number, read live.
pub fn budget_file() -> PathBuf {
    std::env::var_os(BUDGET_ENV).map(PathBuf::from).unwrap_or_else(|| {
        PathBuf::from(std::env::var_os("LOCALAPPDATA").unwrap_or_default()).join("wc-tickets").join("budget")
    })
}

/// What the broker may hand out right now.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Limits {
    pub budget: u32,
    /// False while the machine is short of memory: nothing new starts, holders keep theirs.
    pub admit: bool,
}

/// The budget file's two numbers: `idle N` and `playing N` (one per line, either may be missing).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Budgets {
    pub idle: u32,
    pub playing: u32,
}

/// Measured with the game open (the old queue's 5 slots, 2026-12-15): what leaves WoW smooth.
pub const PLAYING_DEFAULT: u32 = 5;
/// Below this much free memory no new ticket is granted (the orchestrator's old floor).
pub const MIN_FREE_RAM_GB: f64 = 4.0;

pub fn parse_budgets(text: &str, cores: u32) -> Budgets {
    let mut b = Budgets { idle: cores.saturating_sub(4).max(1), playing: PLAYING_DEFAULT };
    for line in text.lines() {
        let mut w = line.split_whitespace();
        match (w.next(), w.next().and_then(|n| n.parse::<u32>().ok())) {
            (Some("idle"), Some(n)) => b.idle = n.max(1),
            (Some("playing"), Some(n)) => b.playing = n.max(1),
            _ => {}
        }
    }
    b
}

/// The machine's limits now: the playing budget while WoW runs, the idle one otherwise, and no
/// admission while free memory is under the floor.
pub fn read_limits() -> Limits {
    let cores = std::thread::available_parallelism().map_or(1, |n| n.get() as u32);
    let b = parse_budgets(&std::fs::read_to_string(budget_file()).unwrap_or_default(), cores);
    let playing = win::process_running(&["Wow.exe", "WowClassic.exe"]);
    Limits {
        budget: if playing { b.playing } else { b.idle },
        admit: win::free_ram_gb().is_none_or(|gb| gb >= MIN_FREE_RAM_GB),
    }
}

struct Waiter {
    ready: Arc<win::Owned>,
    granted: Arc<AtomicU32>,
}

#[derive(Default)]
struct Shared {
    pool: Option<Pool>,
    waiters: HashMap<Id, Waiter>,
    /// The process that asked for each request still waiting or held.
    clients: HashMap<Id, u32>,
    /// False while memory is short: nothing new is granted.
    admit: bool,
}

impl Shared {
    fn pool(&mut self) -> &mut Pool {
        self.pool.as_mut().expect("pool")
    }

    /// Hand out whatever can be handed out now.
    fn pass(&mut self) {
        if !self.admit {
            return;
        }
        for (id, n) in self.pool().grant() {
            if let Some(w) = self.waiters.remove(&id) {
                w.granted.store(n, Ordering::SeqCst);
                win::set(&w.ready);
            }
        }
    }

    fn apply(&mut self, limits: Limits) {
        self.pool().set_budget(limits.budget);
        self.admit = limits.admit;
        self.pass();
    }
}

/// Run the broker on pipe `name` until the process ends. Fails at once if another broker
/// already serves that name. `limits` is read every half second, so changes apply live.
pub fn serve(name: &str, limits: impl Fn() -> Limits + Send + 'static) -> io::Result<()> {
    let first = win::listen(name, true)?;
    let now = limits();
    let state = Arc::new(Mutex::new(Shared { pool: Some(Pool::new(now.budget)), admit: now.admit, ..Default::default() }));
    {
        let state = state.clone();
        std::thread::spawn(move || {
            loop {
                std::thread::sleep(Duration::from_millis(500));
                let now = limits();
                state.lock().expect("state").apply(now);
            }
        });
    }
    let mut next = Some(first);
    loop {
        let pipe = match next.take() {
            Some(p) => p,
            None => win::listen(name, false)?,
        };
        let mut op = win::Op::new()?;
        op.connect(&pipe)?;
        op.finish(&pipe)?;
        let state = state.clone();
        std::thread::spawn(move || {
            let _ = client(&pipe, &state);
        });
    }
}

/// One lease: read its request, wait for its grant or its client to vanish, then wait for the
/// client to close, and give its tickets back.
fn client(pipe: &win::Owned, state: &Mutex<Shared>) -> io::Result<()> {
    let mut buf = [0u8; 128];
    let mut op = win::Op::new()?;
    op.read(pipe, &mut buf)?;
    let n = op.finish(pipe)? as usize;
    let line = String::from_utf8_lossy(&buf[..n]).into_owned();
    if line.trim() == "status" {
        let reply = {
            let mut s = state.lock().expect("state");
            let admit = u8::from(s.admit);
            let mut by_pid = BTreeMap::<u32, u32>::new();
            for (id, n) in s.pool.as_ref().expect("pool").holding() {
                *by_pid.entry(s.clients[&id]).or_default() += n;
            }
            let holders: String = by_pid.iter().map(|(pid, n)| format!(" {pid}:{n}")).collect();
            let p = s.pool();
            format!("held {} budget {} waiting {} admit {admit}{holders}\n", p.held(), p.budget(), p.waiting())
        };
        let mut w = win::Op::new()?;
        w.write(pipe, reply.as_bytes())?;
        w.finish(pipe)?;
        return Ok(());
    }
    let Some(want) = parse_want(&line) else {
        return Ok(());
    };
    let ready = Arc::new(win::event()?);
    let granted = Arc::new(AtomicU32::new(0));
    // Made before asking: from the request on, every way out releases or cancels it.
    let (mut gone, mut w) = (win::Op::new()?, win::Op::new()?);
    let id = {
        let mut s = state.lock().expect("state");
        let id = s.pool().ask(want);
        s.waiters.insert(id, Waiter { ready: ready.clone(), granted: granted.clone() });
        s.clients.insert(id, win::client_pid(pipe));
        s.pass();
        id
    };
    // The client sends nothing more, so this read ends only when it closes or dies; it fails at
    // once when the client already has (one that stopped waiting as it asked).
    let mut byte = [0u8; 1];
    if gone.read(pipe, &mut byte).is_ok() && win::wait_any(&[gone.done.0, ready.0]) == 1 {
        let reply = format!("granted {}\n", granted.load(Ordering::SeqCst));
        if w.write(pipe, reply.as_bytes()).and_then(|_| w.finish(pipe)).is_ok() {
            let _ = gone.finish(pipe);
        } else {
            gone.cancel(pipe);
        }
    }
    let mut s = state.lock().expect("state");
    match granted.load(Ordering::SeqCst) {
        0 => {
            s.pool().cancel(id);
            s.waiters.remove(&id);
        }
        _ => s.pool().release(id),
    }
    s.clients.remove(&id);
    s.pass();
    Ok(())
}

fn parse_want(line: &str) -> Option<Want> {
    let mut w = line.split_whitespace();
    (w.next()? == "want").then_some(())?;
    let min: u32 = w.next()?.parse().ok()?;
    let max: u32 = w.next()?.parse().ok()?;
    let priority: u8 = w.next()?.parse().ok()?;
    Some(Want { min: min.max(1), max: max.max(min.max(1)), priority })
}

/// Tickets held until dropped (or until the process ends, however it ends).
pub struct Lease {
    pub tickets: u32,
    _pipe: win::Owned,
}

/// Send one request line on an overlapped pipe and read the one reply line, stopping early and
/// returning `Ok(None)` if `cancel` is signalled while waiting.
fn ask_overlapped(pipe: &win::Owned, request: &str, cancel: Option<&win::Owned>) -> io::Result<Option<String>> {
    let mut w = win::Op::new()?;
    w.write(pipe, request.as_bytes())?;
    w.finish(pipe).map_err(map_broken_pipe)?;
    let mut line = Vec::new();
    let mut buf = [0u8; 64];
    loop {
        let mut r = win::Op::new()?;
        r.read(pipe, &mut buf).map_err(map_broken_pipe)?;
        if let Some(ev) = cancel
            && win::wait_any(&[r.done.0, ev.0]) == 1
        {
            r.cancel(pipe);
            return Ok(None);
        }
        let n = r.finish(pipe).map_err(map_broken_pipe)? as usize;
        if n == 0 {
            return Err(io::ErrorKind::UnexpectedEof.into());
        }
        if let Some(pos) = buf[..n].iter().position(|&b| b == b'\n') {
            line.extend_from_slice(&buf[..pos]);
            break;
        }
        line.extend_from_slice(&buf[..n]);
    }
    Ok(Some(String::from_utf8_lossy(&line).into_owned()))
}

fn map_broken_pipe(e: io::Error) -> io::Error {
    // ERROR_BROKEN_PIPE (109): the broker went away before answering (e.g. idle exit).
    if e.raw_os_error() == Some(109) {
        io::ErrorKind::UnexpectedEof.into()
    } else {
        e
    }
}

/// The broker is not there to answer: none runs, or it exited as we connected.
fn broker_gone(e: &io::Error) -> bool {
    matches!(e.kind(), io::ErrorKind::NotFound | io::ErrorKind::UnexpectedEof | io::ErrorKind::BrokenPipe)
}

fn acquire_inner(name: &str, want: Want, cancel: Option<&win::Owned>) -> io::Result<Option<Lease>> {
    let pipe = win::open_pipe_overlapped(name)?;
    let req = format!("want {} {} {}\n", want.min, want.max, want.priority);
    let Some(reply) = ask_overlapped(&pipe, &req, cancel)? else {
        return Ok(None);
    };
    let tickets = reply
        .strip_prefix("granted ")
        .and_then(|n| n.trim().parse().ok())
        .ok_or_else(|| io::Error::other(format!("the ticket broker said {reply:?}")))?;
    Ok(Some(Lease { tickets, _pipe: pipe }))
}

/// Wait for tickets from the broker on `name`, cancelling and returning `Ok(None)` if `cancel`
/// is signalled before the grant arrives.
pub(crate) fn acquire_cancelable(name: &str, want: Want, cancel: &win::Owned) -> io::Result<Option<Lease>> {
    acquire_inner(name, want, Some(cancel))
}

/// Wait for tickets from the broker on `name`. `NotFound` if no broker runs there.
pub fn acquire(name: &str, want: Want) -> io::Result<Lease> {
    Ok(acquire_inner(name, want, None)?.expect("uncancelled"))
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Status {
    pub held: u32,
    pub budget: u32,
    pub waiting: usize,
    /// False while memory is short and nothing new is granted.
    pub admit: bool,
    /// The tickets each holding process holds: (process id, tickets), by process id.
    pub holders: Vec<(u32, u32)>,
}

/// What the broker on `name` is doing now.
pub fn status(name: &str) -> io::Result<Status> {
    let pipe = win::open_pipe_overlapped(name)?;
    let reply = ask_overlapped(&pipe, "status\n", None)?.expect("uncancelled");
    let w: Vec<&str> = reply.split_whitespace().collect();
    let num = |i: usize| w.get(i).and_then(|n| n.parse::<u64>().ok());
    match (w.first(), num(1), num(3), num(5), num(7)) {
        (Some(&"held"), Some(held), Some(budget), Some(waiting), Some(admit)) => {
            let holders = w[8..].iter().filter_map(|h| {
                let (pid, n) = h.split_once(':')?;
                Some((pid.parse().ok()?, n.parse().ok()?))
            });
            Ok(Status { held: held as u32, budget: budget as u32, waiting: waiting as usize, admit: admit == 1, holders: holders.collect() })
        }
        _ => Err(io::Error::other(format!("the ticket broker said {reply:?}"))),
    }
}

/// `acquire`, starting the broker with `start` if none runs, and waiting up to ten seconds
/// for it. Two processes may both start one; the second exits, as only one can own the name.
pub fn acquire_or_start(name: &str, want: Want, start: impl Fn() -> io::Result<()>) -> io::Result<Lease> {
    match acquire(name, want) {
        Err(e) if broker_gone(&e) => {
            start()?;
            let deadline = Instant::now() + Duration::from_secs(10);
            loop {
                match acquire(name, want) {
                    Err(e) if broker_gone(&e) && Instant::now() < deadline => {
                        let _ = start();
                        std::thread::sleep(Duration::from_millis(20));
                    }
                    other => return other,
                }
            }
        }
        other => other,
    }
}

/// Start `program args` detached, outside every Windows job object containing the caller, and
/// holding none of the caller's handles. Fails with `DetachError::CannotBreakAway` without
/// running the child if the caller's job (or an outer nested job) forbids breakaway.
pub fn start_detached(program: &std::path::Path, args: &[&str], envs: &[(&str, &std::ffi::OsStr)]) -> Result<(), DetachError> {
    win::spawn_detached(program, args, envs)
}

/// Start `program args` detached and holding none of the caller's handles, leaving the caller's
/// job when allowed and falling back to running inside it otherwise. Only for restartable helpers
/// (the ticket broker, sccache) that are fine dying if a non-breakaway caller job ends.
pub fn start_detached_or_in_job(program: &std::path::Path, args: &[&str], envs: &[(&str, &std::ffi::OsStr)]) -> io::Result<()> {
    win::spawn_detached_or_in_job(program, args, envs)
}

/// The tickets a process holds, offered to its children as a jobserver.
pub struct Exported {
    pub name: String,
    _sem: win::Owned,
}

impl Lease {
    /// A semaphore holding this lease's tickets, for the environment of the children the holder
    /// waits on (as `INHERITED_ENV`). Descendants draw from it instead of the broker, so a nested
    /// build can never wait on tickets its own ancestor holds (make's implicit-token rule).
    pub fn export(&self) -> io::Result<Exported> {
        let name = unique_name();
        let _sem = win::semaphore(Some(&name), self.tickets, self.tickets)?;
        Ok(Exported { name, _sem })
    }
}

/// Descendants of a ticket holder find its jobserver here and draw from it, never the broker.
pub const INHERITED_ENV: &str = "WC_TICKETS_JOBSERVER";

fn unique_name() -> String {
    static NEXT: AtomicU32 = AtomicU32::new(0);
    format!("wc-tickets-{}-{}", std::process::id(), NEXT.fetch_add(1, Ordering::SeqCst))
}

/// True for rustc metadata queries (`-vV`, `-V`, `--version`, or `--print` without output flags)
/// that Cargo caches in `.rustc_info.json`. They never compile code, so they need neither a CPU
/// ticket nor `sccache` — routing them through `sccache` lets a single cache drop poison
/// `.rustc_info.json` for every future build.
fn is_rustc_probe(args: &[OsString]) -> bool {
    let compiles = args.iter().any(|a| {
        let s = a.to_string_lossy();
        s == "-o" || s == "--out-dir" || s.starts_with("--emit")
    });
    !compiles
        && args.iter().any(|a| {
            let s = a.to_string_lossy();
            matches!(s.as_ref(), "-vV" | "-V" | "--version" | "--print") || s.starts_with("--print=")
        })
}

/// Run a wrapped compiler (`rustc`) holding tickets from an ancestor's jobserver if present, else
/// from the broker (at least one, up to `max` of those free). One ticket is implicit; the rest are
/// offered through `CARGO_MAKEFLAGS`. Past `hold_limit` it is stopped and exits `OVERTIME_EXIT`.
fn run_compiler(name: &str, max: u32, program: OsString, args: &[OsString], start: impl Fn() -> io::Result<()>) -> io::Result<i32> {
    if is_rustc_probe(args) {
        return Ok(Command::new(program).args(args).status()?.code().unwrap_or(1));
    }
    let max = max.max(1);
    let (held, jobserver, _lease, _own, inherited) = match std::env::var(INHERITED_ENV).ok().filter(|n| !n.is_empty()) {
        Some(parent) => {
            let sem = win::open_semaphore(&parent)?;
            win::take(&sem, true);
            (1, parent, None, None, Some(sem))
        }
        None => {
            let lease = acquire_or_start(name, Want { min: 1, max, priority: priority() }, start)?;
            let own = unique_name();
            // A compiler owns one ticket implicitly; its jobserver holds the rest.
            let sem = win::semaphore(Some(&own), lease.tickets - 1, lease.tickets - 1)?;
            (lease.tickets, own, Some(lease), Some(sem), None)
        }
    };
    let mut cmd = match std::env::var_os(NEXT_WRAPPER_ENV).filter(|w| !w.is_empty()) {
        Some(next) => {
            let mut c = Command::new(next);
            c.arg(program);
            c
        }
        None => Command::new(program),
    };
    cmd.args(args)
        .env(INHERITED_ENV, &jobserver)
        .env("CARGO_MAKEFLAGS", format!("-j{held} --jobserver-auth={jobserver}"))
        .env_remove("MAKEFLAGS")
        .env_remove("MFLAGS");
    let shown = cmd.get_program().to_os_string();
    let code = (|| {
        use std::os::windows::{io::AsRawHandle, process::CommandExt};
        const CREATE_SUSPENDED: u32 = 4;
        // In a job of its own from its first instruction, so past the limit everything it
        // started stops with it.
        let job = win::job()?;
        let mut child = cmd.creation_flags(CREATE_SUSPENDED).spawn()?;
        if let Err(e) = win::assign_and_resume(&job, child.as_raw_handle()) {
            let _ = child.kill();
            let _ = child.wait();
            return Err(e);
        }
        let limit = hold_limit().as_millis().min(u128::from(u32::MAX)) as u32;
        if win::wait(child.as_raw_handle(), limit) {
            return Ok(child.wait()?.code().unwrap_or(1));
        }
        eprintln!("{}", overtime(&shown));
        win::terminate(&job, OVERTIME_EXIT as u32);
        child.wait()?;
        Ok(OVERTIME_EXIT)
    })();
    if let Some(sem) = inherited {
        win::give(&sem, 1);
    }
    code
}

/// Seconds a broker with nothing held or waiting stays up before it exits; the next request
/// starts a fresh one (with the binary and budget of that moment).
pub const IDLE_ENV: &str = "WC_TICKETS_IDLE_SECS";

/// End this process once its broker has had nothing held or waiting for the idle time.
fn exit_when_idle(name: String) {
    let idle = Duration::from_secs(std::env::var(IDLE_ENV).ok().and_then(|s| s.parse().ok()).unwrap_or(600));
    std::thread::spawn(move || {
        let mut since = Instant::now();
        loop {
            std::thread::sleep(Duration::from_millis(250));
            match status(&name) {
                Ok(s) if s.held == 0 && s.waiting == 0 => {
                    if since.elapsed() >= idle {
                        std::process::exit(0);
                    }
                }
                _ => since = Instant::now(),
            }
        }
    });
}

/// The `wc-tickets` command: `serve` runs the broker; as cargo's RUSTC_WRAPPER it is
/// `wc-tickets <rustc> <args>`; as cargo's target runner, `wc-tickets tests <program> <args>`.
pub fn cli() -> ! {
    let args: Vec<OsString> = std::env::args_os().skip(1).collect();
    let name = pipe_name();
    let exe = std::env::current_exe().expect("own path");
    // The ticket broker is restarted on demand by the next build, so staying in a non-breakaway caller job is fine.
    let start = || start_detached_or_in_job(&exe, &["serve"], &[]);
    let max = |env: &str, default: u32| std::env::var(env).ok().and_then(|m| m.parse().ok()).unwrap_or(default);
    let result = match args.first().and_then(|a| a.to_str()) {
        Some("serve") => {
            exit_when_idle(name.clone());
            serve(&name, read_limits).map(|()| 0)
        }
        Some("status") => status(&name).map(|s| {
            let memory = if s.admit { "" } else { " (low memory: nothing new starts)" };
            println!("{} of {} tickets held, {} waiting{memory}", s.held, s.budget, s.waiting);
            let names: HashMap<u32, String> = win::processes().into_iter().collect();
            for (pid, n) in s.holders {
                println!("  {n} held by {} (pid {pid})", names.get(&pid).map_or("?", String::as_str));
            }
            0
        }),
        Some("tests") if args.len() > 1 => {
            runner::run_tests(&name, args[1].clone(), &args[2..], start)
        }
        Some(_) => run_compiler(&name, max(RUSTC_MAX_ENV, 4), args[0].clone(), &args[1..], start),
        None => {
            eprintln!("usage: wc-tickets serve | wc-tickets status | wc-tickets tests <program> <args...> | wc-tickets <compiler> <args...>");
            std::process::exit(2);
        }
    };
    std::process::exit(result.unwrap_or_else(|e| {
        eprintln!("wc-tickets: {e}");
        1
    }));
}

#[cfg(test)]
mod tests {
    #[test]
    fn the_budget_file_sets_idle_and_playing_each_with_a_default() {
        let b = |text: &str| super::parse_budgets(text, 24);
        assert_eq!(b(""), super::Budgets { idle: 20, playing: super::PLAYING_DEFAULT });
        assert_eq!(b("idle 12\nplaying 3\n"), super::Budgets { idle: 12, playing: 3 });
        assert_eq!(b("playing 2"), super::Budgets { idle: 20, playing: 2 });
        assert_eq!(b("idle 0\nnonsense\nplaying x"), super::Budgets { idle: 1, playing: super::PLAYING_DEFAULT });
        assert_eq!(super::parse_budgets("", 2).idle, 1, "never zero on a small machine");
    }

    #[test]
    fn requests_parse_strictly() {
        let w = super::parse_want("want 2 8 1\n").unwrap();
        assert_eq!((w.min, w.max, w.priority), (2, 8, 1));
        assert_eq!(super::parse_want("want 0 0 3").map(|w| (w.min, w.max)), Some((1, 1)));
        assert!(super::parse_want("give 1 1 1").is_none());
        assert!(super::parse_want("want x").is_none());
    }

    #[test]
    fn rustc_probes_bypass_cache_while_compiles_do_not() {
        let args = |xs: &[&str]| xs.iter().map(std::ffi::OsString::from).collect::<Vec<_>>();
        assert!(super::is_rustc_probe(&args(&["-vV"])));
        assert!(super::is_rustc_probe(&args(&["-", "--crate-name", "___", "--print=file-names", "--print=cfg"])));
        assert!(super::is_rustc_probe(&args(&["--print", "sysroot"])));
        assert!(!super::is_rustc_probe(&args(&["--crate-name", "foo", "src/lib.rs", "--emit=metadata", "--out-dir", "target"])));
        assert!(!super::is_rustc_probe(&args(&["--crate-name", "foo", "--print=file-names", "-o", "out.rlib"])));
        assert!(!super::is_rustc_probe(&args(&["jobserver", "count"])));
    }
}
