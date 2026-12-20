//! `wc-tickets tests <program> <args>`: Cargo's target runner, for every binary Cargo runs (test
//! binaries, doctests, `cargo run` programs). It takes one ticket and runs the program on it,
//! stopping it with everything it started past the hold limit. A test binary takes its own tickets
//! instead, one per running thread (`gate`): once it says so, the runner returns its ticket and
//! the process stops itself past any one ticket's limit.
use crate::{
    INHERITED_ENV, Lease, OVERTIME_EXIT, Want, acquire_or_start, hold_limit, overtime, priority, unique_name, win,
    gate::{GATE_ENV, GATE_FROM_ENV},
};
use std::{
    ffi::OsString,
    io,
    os::windows::{io::AsRawHandle, process::CommandExt},
    process::Command,
    time::Instant,
};

const CREATE_SUSPENDED: u32 = 4;

/// The runner's one ticket: a lease from the broker, or a token of an ancestor's allotment.
enum Ticket {
    Lease(#[allow(dead_code)] Lease),
    Allotment(win::Owned),
}

impl Drop for Ticket {
    fn drop(&mut self) {
        if let Self::Allotment(sem) = self {
            win::give(sem, 1);
        }
    }
}

pub fn run_tests(name: &str, program: OsString, args: &[OsString], start: impl Fn() -> io::Result<()>) -> io::Result<i32> {
    let parent = std::env::var(INHERITED_ENV).ok().filter(|n| !n.is_empty());
    let ticket = match &parent {
        Some(parent) => {
            let sem = win::open_semaphore(parent)?;
            win::take(&sem, true);
            Ticket::Allotment(sem)
        }
        None => Ticket::Lease(acquire_or_start(name, Want { min: 1, max: 1, priority: priority() }, start)?),
    };
    let granted = Instant::now();
    // The program's children draw from its tickets: this one now, each one it takes later (`gate`).
    let own = unique_name();
    let _jobserver = win::semaphore(Some(&own), 1, i32::MAX as u32)?;
    let signal = unique_name();
    let gated = win::named_event(&signal)?;
    let mut cmd = Command::new(&program);
    cmd.args(args)
        .env(INHERITED_ENV, &own)
        .env(GATE_ENV, &signal)
        // Rayon cannot resize its pool, so a process's pool is sized to one ticket.
        .env("RAYON_NUM_THREADS", "1")
        .env_remove(GATE_FROM_ENV)
        .env_remove("CARGO_MAKEFLAGS")
        .env_remove("MAKEFLAGS")
        .env_remove("MFLAGS");
    if let Some(parent) = &parent {
        cmd.env(GATE_FROM_ENV, parent);
    }
    let job = win::job_kill_on_close()?;
    let mut child = cmd.creation_flags(CREATE_SUSPENDED).spawn()?;
    if let Err(e) = win::assign_and_resume(&job, child.as_raw_handle()) {
        let _ = child.kill();
        let _ = child.wait();
        return Err(e);
    }
    let left = hold_limit().saturating_sub(granted.elapsed()).as_millis().min(u128::from(u32::MAX - 1)) as u32;
    match win::wait_any_for(&[child.as_raw_handle(), gated.0], left) {
        Some(0) => {}
        Some(_) => drop(ticket),
        None => {
            eprintln!("{}", overtime(program.as_os_str()));
            win::terminate(&job, OVERTIME_EXIT as u32);
            child.wait()?;
            return Ok(OVERTIME_EXIT);
        }
    }
    Ok(child.wait()?.code().unwrap_or(1))
}
