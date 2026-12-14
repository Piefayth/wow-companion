//! The companion's life: one at a time, and clean exits.
//!
//! - One companion: `run` holds a lock (crates/settings/src/platform.rs) that
//!   dies with its process. A second `run` refuses to start. The copy `restart`
//!   launches opens its microphone first, then waits for ownership on the main thread.
//! - Clean exits, each written to `exit.txt` (reason and pid) so the watcher
//!   (src/watcher.rs) can tell them from a crash: `stop` (a request file, acted
//!   on when nothing said is unfinished and no button is held, as a restart is;
//!   agents still working are left to the next companion, src/runs.rs),
//!   the game closing (only when the watcher started us: the companion wakes
//!   with WoW and sleeps without it, releasing the mic and the model's video
//!   memory), and a restart's hand-over.
//! - Pause: the tray's "Pause listening" is a file; while it exists the talk
//!   button does nothing (voice::PAUSED).
//! - Two game clients at once (multiboxing): said once in the window.
use std::{env, fs, io, path::{Path, PathBuf}, sync::atomic::{AtomicUsize, Ordering}, thread, time::{Duration, Instant}};
use crate::{channel::post, game::{self, modified_millis}};
use wow_companion_voice as voice;
use wow_companion_settings::platform;

/// Set by the watcher on the `run` it starts.
pub(crate) const WATCHED: &str = "WOW_COMPANION_WATCHED";

fn file(name: &str) -> io::Result<PathBuf> {
    Ok(wow_companion_settings::made_dir()?.join(name))
}

pub(crate) fn stop_request() -> io::Result<PathBuf> {
    file("stop.request")
}

pub(crate) fn pause_file() -> io::Result<PathBuf> {
    file("paused")
}

fn pid_file() -> io::Result<PathBuf> {
    file("companion.pid")
}

/// Whether a companion is running (holds or waits for the lock).
pub(crate) fn running() -> bool {
    platform::lock_exists(platform::COMPANION_LOCK)
}

/// Whether a companion serves this folder: the one its pid file names is alive.
/// A process given another folder (an eval's snapshot, src/requests.rs think)
/// finds none there, so what it asks of the game fails at once.
pub(crate) fn serves_here() -> bool {
    let pid = pid_file().and_then(fs::read_to_string).ok().and_then(|text| text.trim().parse::<u32>().ok());
    running() && pid.and_then(platform::Process::open).is_some_and(|process| process.running())
}

/// Before `run` does anything: refuse when a companion already runs.
pub(crate) fn refuse_second() -> io::Result<()> {
    // the copy restart starts is meant to overlap the one it replaces
    if env::var_os("WOW_COMPANION_READY_FILE").is_some() || !running() {
        return Ok(());
    }
    let pid = fs::read_to_string(pid_file()?).unwrap_or_default();
    Err(io::Error::other(format!(
        "the companion is already running (PID {}); stop it first, or `wow-companion restart` to move it onto a new build",
        pid.trim()
    )))
}

/// The replacement signals readiness with its mic open and the mutex handle
/// already held. It may serve only after the previous owner releases the mutex.
pub(crate) fn hold() -> io::Result<platform::Lock> {
    let flag = env::var_os("WOW_COMPANION_READY_FILE");
    let wait = if flag.is_some() { Duration::from_secs(180) } else { Duration::ZERO };
    let lock = platform::take_lock(platform::COMPANION_LOCK, wait, || {
        if let Some(path) = &flag {
            fs::File::create_new(path)?;
        }
        Ok(())
    })?;
    wow_companion_settings::replace_file(pid_file()?, std::process::id().to_string())?;
    Ok(lock)
}

/// A clean exit, for the watcher: why, and who.
pub(crate) fn exited(reason: &str) {
    if let Ok(path) = file("exit.txt") {
        let _ = wow_companion_settings::replace_file(path, format!("{} {reason}", std::process::id()));
    }
}

/// The reason in `exit.txt`, if written since `since` (unix ms).
pub(crate) fn last_exit(since: u128) -> Option<String> {
    let path = file("exit.txt").ok()?;
    let written = modified_millis(&path)?;
    if written < since {
        return None;
    }
    let text = fs::read_to_string(path).ok()?;
    Some(text.split_once(' ').map(|(_, reason)| reason.trim().to_string()).unwrap_or_default())
}

/// Only speech that has not yet reached the ledger blocks a restart.
pub(crate) fn idle() -> bool {
    !voice::HOLDING.load(Ordering::SeqCst)
        && voice::PENDING.load(Ordering::SeqCst) == 0
        && GATHERING.load(Ordering::SeqCst) == 0
        && crate::channel::queued() == 0
}

/// How every exit ends: deaf to the pad, then everything already said handed to
/// an agent, the agents still working left to the next companion, what is
/// queued for the game sent, and nothing sent after; then the mic closed
/// properly.
fn wind_down() {
    voice::DEAF.store(true, Ordering::SeqCst);
    while !idle() {
        thread::sleep(Duration::from_millis(100));
    }
    crate::agent::execution::hand_over();
    crate::stream::close();
    // what is queued for the game goes out first (lines are in the mailbox
    // anyway); from here this copy sends nothing, since the next one may
    if let Err(err) = crate::channel::close() { eprintln!("{err}"); }
    voice::SHUTDOWN.store(true, Ordering::SeqCst);
    let asked = Instant::now();
    while !voice::STOPPED.load(Ordering::SeqCst) && asked.elapsed() < Duration::from_secs(3) {
        thread::sleep(Duration::from_millis(20));
    }
}

/// Close the mic properly and exit.
fn leave(reason: &str) -> ! {
    wind_down();
    exited(reason);
    println!("exiting: {reason}");
    crate::logfile::exit(0);
}

/// Stop the watcher and wait for the companion to hand off durable work.
pub(crate) fn stop() -> io::Result<()> {
    let watcher = platform::lock_exists(platform::WATCHER_LOCK);
    if !running() && !watcher {
        println!("the companion is not running");
        let _ = fs::remove_file(stop_request()?);
        return Ok(());
    }
    fs::write(stop_request()?, "")?;
    println!("asked the companion to stop once speech has been gathered");
    let since = Instant::now();
    while (running() || platform::lock_exists(platform::WATCHER_LOCK)) && since.elapsed() < Duration::from_secs(600) {
        thread::sleep(Duration::from_millis(250));
    }
    if running() || platform::lock_exists(platform::WATCHER_LOCK) {
        return Err(io::Error::other("still running after 10 minutes"));
    }
    let _ = fs::remove_file(stop_request()?);
    println!("stopped");
    Ok(())
}

/// A watched copy inherits the exact game lifetime, even across a handover.
pub(crate) struct Lifetime(Option<platform::Process>);

impl Lifetime {
    pub(crate) fn acquire() -> Result<Self, &'static str> {
        let id = env::var(WATCHED);
        let life = Self::from_identity(match id {
            Ok(ref value) => Some(value),
            Err(env::VarError::NotPresent) => None,
            Err(_) => return Err("game closed"),
        })?;
        if let Some(reason) = life.exit() { return Err(reason) }
        Ok(life)
    }

    pub(crate) fn from_identity(id: Option<&str>) -> Result<Self, &'static str> {
        let Some(id) = id else { return Ok(Self(None)) };
        let (pid, start) = id.split_once(':').ok_or("game closed")?;
        let process = platform::Process::open(pid.parse().map_err(|_| "game closed")?)
            .filter(|p| Some(p.started()) == start.parse().ok() && p.running()).ok_or("game closed")?;
        Ok(Self(Some(process)))
    }

    pub(crate) fn exit(&self) -> Option<&'static str> {
        if stop_request().is_ok_and(|p| p.exists()) { Some("stopped") }
        else if self.0.as_ref().is_some_and(|p| !p.running()) { Some("game closed") }
        else { None }
    }
}

#[cfg(windows)]
#[test]
fn watched_lifetime_checks_creation_time_at_acquisition() {
    let me = platform::Process::open(std::process::id()).unwrap();
    assert!(Lifetime::from_identity(None).is_ok());
    assert!(Lifetime::from_identity(Some(&format!("{}:{}", me.pid, me.started()))).is_ok());
    assert!(Lifetime::from_identity(Some(&format!("{}:{}", me.pid, me.started()+1))).is_err());
}

pub(crate) fn watch(addons: &Path, lifetime: Lifetime) {
    let addons = addons.to_path_buf();
    thread::spawn(move || {
        let mut told_clients = false;
        let mut last_clients_check = Instant::now() - Duration::from_secs(60);
        loop {
            thread::sleep(Duration::from_millis(500));
            let paused = pause_file().map(|path| path.exists()).unwrap_or(false);
            if voice::PAUSED.swap(paused, Ordering::SeqCst) != paused {
                println!("{}", if paused { "paused: the talk button does nothing until resumed" } else { "listening again" });
            }
            if let Some(reason) = lifetime.exit() { leave(reason); }
            if idle() && crate::restart::replace(&lifetime) { leave("handover"); }
            if last_clients_check.elapsed() < Duration::from_secs(5) {
                continue;
            }
            last_clients_check = Instant::now();
            let clients = game::clients();
            if clients > 1 && !told_clients {
                told_clients = true;
                let text = format!(
                    "{clients} game clients are running: every message goes to all of them. One client per install for now."
                );
                println!("{text}");
                let _ = post(&addons, crate::message::Line::new("", "error", &text));
            } else if clients <= 1 {
                told_clients = false;
            }
        }
    });
}

static GATHERING: AtomicUsize = AtomicUsize::new(0);

pub(crate) struct Gathering;

impl Gathering {
    pub(crate) fn start() -> Self {
        GATHERING.fetch_add(1, Ordering::SeqCst);
        Self
    }
}

impl Drop for Gathering {
    fn drop(&mut self) {
        GATHERING.fetch_sub(1, Ordering::SeqCst);
    }
}
