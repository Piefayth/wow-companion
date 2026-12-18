//! When something in the companion panics, it says so and cleans up after it;
//! and a start says when the companion before it stopped unexpectedly.
//!
//! The hook writes the panic (thread, message, place, backtrace) to
//! `%LOCALAPPDATA%\wow-companion\crash.log`. Then:
//! - The request guard ends the job while unwinding, after the ledger
//!   lock has been released and before another request owns the conversation.
//! - A panic on an essential thread (`Essential`: the voice loop, the channel's
//!   courier and sender, the lifecycle watch) ends the process (`LOST`), the mic
//!   closed first (`logfile::exit`). Takeover resumes published rounds and
//!   queued work and explains any launch that never published.
//! - Elsewhere only the panicking thread ends: nothing catches it, the
//!   companion goes on without it, and crash.log keeps the diagnostic. crash.log
//!   holds panics only; whether the companion stopped is lifecycle's exit record
//!   (src/lifecycle.rs), never this log.
//! - At a start, each companion before it that stopped unexpectedly and was not
//!   yet said is said once in the window, pointing to crash.log when it holds
//!   that companion's panic.

use std::{fs, io, path::{Path, PathBuf}, thread};
use crate::{channel::post, ledger, lifecycle::{self, Instance}, logfile};
use std::cell::Cell;

thread_local! {
    static WORKING_ON: Cell<Option<u64>> = const { Cell::new(None) };
}

/// While this lives, a panic on this thread ends `job` failed.
pub(crate) struct Working(Option<u64>);

pub(crate) fn working_on(job: u64) -> Working {
    Working(WORKING_ON.with(|working| working.replace(Some(job))))
}

impl Drop for Working {
    fn drop(&mut self) {
        let current = WORKING_ON.with(|working| working.replace(self.0));
        if thread::panicking() {
            if let Some(job) = current {
                if let Err(err) = failed(job, &io::Error::other("the companion hit an internal error (see crash.log)")) {
                    logfile::failed(&format!("could not record failure for {job}: {err}"));
                }
            }
        }
    }
}

fn log_path() -> Option<PathBuf> {
    wow_companion_settings::made_dir().ok().map(|dir| dir.join(logfile::CRASHES))
}

/// How the hook names the companion a panic was in (`Instance`), so a start
/// finds its predecessor's.
fn tag(companion: Instance) -> String {
    format!("(companion {companion})")
}

/// Install the hook. Once, at the start of `run`.
pub(crate) fn install() {
    let default = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        // the usual message on stderr (and so in companion.log) first
        default(info);
        let thread = thread::current();
        let name = thread.name().unwrap_or("unnamed").to_string();
        let job = WORKING_ON.with(|working| working.get());
        let backtrace = std::backtrace::Backtrace::force_capture();
        let on = job.map(|job| format!(", on job {job}")).unwrap_or_default();
        let who = lifecycle::this().map_or_else(|err| format!("(pid {}: {err})", std::process::id()), tag);
        logfile::append(logfile::CRASHES, &format!("panic in thread '{name}' {who}{on}: {info}\n{backtrace}\n"));
    }));
}

/// The exit code of a process an essential thread's panic ended: its own, so
/// it is told from an error (1), a usage error or a refusal (2) and a failed
/// test (libtest's 101).
pub(crate) const LOST: i32 = 3;

/// While this lives, a panic on this thread ends the process: the thread is
/// one the companion cannot go on without. The exit is not clean, so the next
/// start says it (lifecycle's exit record) and takeover resumes what it left.
pub(crate) struct Essential;

impl Drop for Essential {
    fn drop(&mut self) {
        if thread::panicking() {
            logfile::exit(LOST);
        }
    }
}

/// A thread the companion cannot go on without, named `name`.
pub(crate) fn essential(name: &str, work: Box<dyn FnOnce() + Send>) -> io::Result<()> {
    thread::Builder::new().name(name.into()).spawn(move || { let _essential = Essential; work() })
        .map(|_| ()).map_err(|err| io::Error::new(err.kind(), format!("starting {name}: {err}")))
}

/// At a start: each companion before this one that stopped unexpectedly and
/// was not said yet, said once (a line of the main conversation: kept by the
/// ledger, so it reaches the window even with the game closed).
pub(crate) fn after_start(addons: &Path) {
    let unsaid = lifecycle::unsaid();
    if unsaid.is_empty() { return }
    for before in unsaid {
        post(addons, crate::message::Line::new("", "error", &stopped(before, log_path())));
    }
    if let Err(err) = lifecycle::said() {
        eprintln!("the companions said to have stopped could not be forgotten ({err}): the next start says them again");
    }
}

fn stopped(before: Instance, crashes: Option<PathBuf>) -> String {
    let told = crashes.filter(|log| {
        [log.clone(), log.with_extension("1.log")].iter().any(|log| fs::read_to_string(log).is_ok_and(|text| text.contains(&tag(before))))
    });
    match told {
        Some(log) => format!("The companion stopped unexpectedly and is running again. What happened is in {}.", log.display()),
        None => "The companion stopped unexpectedly and is running again.".to_string(),
    }
}

/// A failure and its numbered explanation commit together. A lost race
/// produces neither a new terminal state nor another transcript line.
pub(crate) fn failed(run: u64, why: &io::Error) -> io::Result<()> {
    if let Some(line) = ledger::fail(run, why.kind() == io::ErrorKind::QuotaExceeded)? {
        crate::runs::failed(run, &line.slot, &why.to_string());
        crate::channel::numbered(line);
    }
    crate::runs::stop(run)?;
    crate::runs::finished(run);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::env;

    #[test]
    fn a_stamp_reads_as_a_date() {
        let stamp = logfile::stamp();
        assert_eq!(stamp.len(), "2026-11-11 03:12:45 UTC".len(), "{stamp}");
        assert!(stamp.starts_with("20"), "{stamp}");
    }

    /// Writes to %LOCALAPPDATA%\wow-companion: run it alone with LOCALAPPDATA
    /// pointed at a scratch folder (it refuses otherwise).
    #[test]
    #[ignore]
    fn a_panic_on_a_request_thread_is_written_and_its_job_fails() {
        let base = env::var("LOCALAPPDATA").unwrap_or_default();
        assert!(base.to_lowercase().contains("scratch") || base.to_lowercase().contains("temp"), "point LOCALAPPDATA at a scratch folder: {base}");
        let addons = PathBuf::from(&base).join("Interface/AddOns");
        fs::create_dir_all(&addons).unwrap();
        install();
        let session = crate::session::Session::now(&addons).unwrap();
        ledger::open(&session, true, &[], &Default::default(), ledger::Outlet { retire: |_,_,_| {},
            changed: || {}, post, numbered: |_, _| {},
        }).unwrap();
        let job = ledger::submit(ledger::Submission::Automatic, "l2", crate::jobs::Sender::Player, "a request that panics").unwrap();
        ledger::begin("l2").unwrap();
        let boom = thread::Builder::new()
            .name("boom".into())
            .spawn(move || {
                let _working = working_on(job);
                panic!("deliberate, for the test");
            })
            .unwrap();
        assert!(boom.join().is_err());
        let log = fs::read_to_string(log_path().unwrap()).unwrap();
        assert!(log.contains("panic in thread 'boom'") && log.contains(&format!("on job {job}")) && log.contains("deliberate, for the test"), "{log}");
        assert_eq!(ledger::state("l2", job).unwrap(), crate::message::State::Failed);
    }

    #[test]
    fn an_unexpected_stop_points_to_crash_log_when_it_holds_that_companions_panic() {
        let dir = env::temp_dir().join(format!("wc-crash-told-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let log = dir.join(logfile::CRASHES);
        let before = Instance { pid: 100, started: 1 };
        let other = Instance { pid: 100, started: 2 };
        fs::write(&log, format!("panic in thread 'sender' {}: boom\n", tag(other))).unwrap();
        assert!(!stopped(before, Some(log.clone())).contains("crash.log"), "another companion's panic is not this stop's");
        fs::write(log.with_extension("1.log"), format!("panic in thread 'sender' {}: boom\n", tag(before))).unwrap();
        assert!(stopped(before, Some(log.clone())).contains(&log.display().to_string()));
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_thread_names_its_job_while_it_works() {
        assert_eq!(WORKING_ON.with(|w| w.get()), None);
        {
            let _working = working_on(7);
            assert_eq!(WORKING_ON.with(|w| w.get()), Some(7));
        }
        assert_eq!(WORKING_ON.with(|w| w.get()), None);
    }
}
