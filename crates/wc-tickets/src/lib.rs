//! The machine's CPU tickets. One ticket is permission to keep one core busy; a process holds
//! as many as threads it keeps computing, and only while it computes.
//!
//! The tickets are locks on a file (`pool`), which Windows takes back from a holder that exits or is
//! killed, so no process serves the others: whichever of them starts or ends, in whatever Windows
//! job, the rest go on. A shared jobserver semaphore cannot do that, and drains a little with every
//! killed build.
//!
//! Tools that speak only the classic jobserver protocol (cargo, rustc) get a private semaphore
//! holding exactly the tickets their lease was granted; it dies with them. Every program Cargo runs
//! goes through `wc-tickets tests` (`runner`); a test binary there holds one ticket per running
//! test or parallel thread and takes more as they free up (`gate`, `parallel`). A holder can also export
//! its tickets to the children it waits on (`Lease::export`), which then draw from that allotment
//! instead of the pool, so nested builds cannot deadlock on their ancestors.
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
pub use pool::{Lease, Pool, Status, Want};
pub use wc_tickets_macros::test;
pub use win::{DetachError, Job};
use std::{
    collections::HashMap,
    ffi::OsString,
    io,
    path::{Path, PathBuf},
    process::Command,
    sync::atomic::{AtomicU32, Ordering},
    time::Duration,
};

/// The folder with the budget and the pool of tickets, if not the default one; tests set their own.
pub const DIR_ENV: &str = "WC_TICKETS_DIR";
/// The priority a process's leases ask with (0 first; the orchestrator sets it from the card).
pub const PRIORITY_ENV: &str = "WC_TICKETS_PRIORITY";
/// Most tickets one test binary holds at once, its tests and parallel threads together (default: all
/// free).
pub const TESTS_MAX_ENV: &str = "WC_TICKETS_TESTS_MAX";
/// Most tickets one wrapped rustc takes for its parallel codegen.
pub const RUSTC_MAX_ENV: &str = "WC_TICKETS_RUSTC_MAX";
/// A wrapper `wrap` runs the compiler through (e.g. sccache).
pub const NEXT_WRAPPER_ENV: &str = "WC_TICKETS_NEXT_WRAPPER";
/// Seconds one holder may keep its tickets, if not the default (tests set it).
pub const HOLD_ENV: &str = "WC_TICKETS_HOLD_SECS";
const HOLD_DEFAULT_SECS: u64 = 900;

/// Every variable through which a process inherits its ticket setting, for a process that must
/// start outside it (one on a test's own tickets).
pub const ENV_VARS: [&str; 7] = [DIR_ENV, PRIORITY_ENV, TESTS_MAX_ENV, RUSTC_MAX_ENV, NEXT_WRAPPER_ENV, INHERITED_ENV, HOLD_ENV];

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

/// The machine's tickets, or those of the folder `DIR_ENV` names.
pub fn pool() -> Pool {
    Pool::new(&std::env::var_os(DIR_ENV).map(PathBuf::from).unwrap_or_else(|| {
        PathBuf::from(std::env::var_os("LOCALAPPDATA").expect("LOCALAPPDATA is set")).join("wc-tickets")
    }))
}

pub fn priority() -> u8 {
    std::env::var(PRIORITY_ENV).ok().and_then(|p| p.parse().ok()).unwrap_or(2)
}

/// What may be handed out right now.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Limits {
    pub budget: u32,
    /// False while the machine is short of memory: nothing new starts, holders keep theirs.
    pub admit: bool,
}

/// The two numbers of the file `budget`, the one place the budget is set: `idle N` and
/// `playing N` (one per line, either may be missing).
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
fn read_limits(budget: &Path) -> Limits {
    let cores = std::thread::available_parallelism().map_or(1, |n| n.get() as u32);
    let b = parse_budgets(&std::fs::read_to_string(budget).unwrap_or_default(), cores);
    let playing = win::process_running(&["Wow.exe", "WowClassic.exe"]);
    Limits {
        budget: if playing { b.playing } else { b.idle },
        admit: win::free_ram_gb().is_none_or(|gb| gb >= MIN_FREE_RAM_GB),
    }
}

/// Start `program args` detached, outside every Windows job object containing the caller, and
/// holding none of the caller's handles. Fails with `DetachError::CannotBreakAway` without
/// running the child if the caller's job (or an outer nested job) forbids breakaway.
pub fn start_detached(program: &Path, args: &[&str], envs: &[(&str, &std::ffi::OsStr)]) -> Result<(), DetachError> {
    win::spawn_detached(program, args, envs)
}

/// Start `program args` detached and holding none of the caller's handles, leaving the caller's
/// job when allowed and falling back to running inside it otherwise. Only for a restartable helper
/// (sccache) that is fine dying if a non-breakaway caller job ends.
pub fn start_detached_or_in_job(program: &Path, args: &[&str], envs: &[(&str, &std::ffi::OsStr)]) -> io::Result<()> {
    win::spawn_detached_or_in_job(program, args, envs)
}

/// The tickets a process holds, offered to its children as a jobserver.
pub struct Exported {
    pub name: String,
    _sem: win::Owned,
}

impl Lease {
    /// A semaphore holding this lease's tickets, for the environment of the children the holder
    /// waits on (as `INHERITED_ENV`). Descendants draw from it instead of the pool, so a nested
    /// build can never wait on tickets its own ancestor holds (make's implicit-token rule).
    pub fn export(&self) -> io::Result<Exported> {
        let name = unique_name();
        let _sem = win::semaphore(Some(&name), self.tickets, self.tickets)?;
        Ok(Exported { name, _sem })
    }
}

/// Descendants of a ticket holder find its jobserver here and draw from it, never the pool.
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
/// from the pool (at least one, up to `max` of those free). One ticket is implicit; the rest are
/// offered through `CARGO_MAKEFLAGS`. Past `hold_limit` it is stopped and exits `OVERTIME_EXIT`.
fn run_compiler(max: u32, program: OsString, args: &[OsString]) -> io::Result<i32> {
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
            let lease = pool().acquire(Want { min: 1, max, priority: priority() })?;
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

/// The `wc-tickets` command: `status` says who holds tickets; as cargo's RUSTC_WRAPPER it is
/// `wc-tickets <rustc> <args>`; as cargo's target runner, `wc-tickets tests <program> <args>`.
pub fn cli() -> ! {
    let args: Vec<OsString> = std::env::args_os().skip(1).collect();
    let max = |env: &str, default: u32| std::env::var(env).ok().and_then(|m| m.parse().ok()).unwrap_or(default);
    let result = match args.first().and_then(|a| a.to_str()) {
        Some("status") => pool().status().map(|s| {
            let memory = if s.admit { "" } else { " (low memory: nothing new starts)" };
            println!("{} of {} tickets held, {} waiting{memory}", s.held, s.budget, s.waiting);
            let names: HashMap<u32, String> = win::processes().into_iter().collect();
            for (pid, n) in s.holders {
                println!("  {n} held by {} (pid {pid})", names.get(&pid).map_or("?", String::as_str));
            }
            0
        }),
        Some("tests") if args.len() > 1 => runner::run_tests(args[1].clone(), &args[2..]),
        Some(_) => run_compiler(max(RUSTC_MAX_ENV, 4), args[0].clone(), &args[1..]),
        None => {
            eprintln!("usage: wc-tickets status | wc-tickets tests <program> <args...> | wc-tickets <compiler> <args...>");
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
