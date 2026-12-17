//! The companion's OS lock, PID, lifetime, pause file and exit record.
//!
//! - One companion: `run` holds a lock (crates/settings/src/platform.rs) that
//!   dies with its process. A second `run` refuses to start. The copy `restart`
//!   launches opens its microphone first, then waits for ownership on the main thread.
//! - Who: each companion is an `Instance` (pid and process start, so a reused
//!   pid is another). The one that took the lock last is named in `companion.pid`.
//! - The exit record owns whether a companion stopped unexpectedly: each clean
//!   exit names its instance and reason in `exit.txt`: `stop` (a request file),
//!   the game closing (when the watcher started us), and a restart's hand-over.
//!   A companion stopped unexpectedly exactly when `exit.txt` does not name it.
//!   `hold` asks that of the one it replaces (said at the start, src/crash.rs),
//!   and the watcher of the one it watched (src/watcher.rs).
//! - Pause: the tray's "Pause listening" is a file; while it exists the talk
//!   button does nothing (voice::PAUSED).
use std::{env, fmt, fs, io, path::{Path, PathBuf}, sync::{atomic::{AtomicUsize, Ordering}, OnceLock}, thread, time::{Duration, Instant}};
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

const HOLDER: &str = "companion.pid";
const EXIT: &str = "exit.txt";

/// One process, named so that a reused pid is another: its pid and when it started.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct Instance {
    pub(crate) pid: u32,
    pub(crate) started: u64,
}

impl Instance {
    pub(crate) fn of(process: &platform::Process) -> Instance {
        Instance { pid: process.pid, started: process.started() }
    }

    fn parse(text: &str) -> Option<Instance> {
        let (pid, started) = text.trim().split_once(':')?;
        Some(Instance { pid: pid.parse().ok()?, started: started.parse().ok()? })
    }

    /// The process this names, while it runs.
    pub(crate) fn open(self) -> Option<platform::Process> {
        platform::Process::open(self.pid).filter(|process| Instance::of(process) == self && process.running())
    }
}

impl fmt::Display for Instance {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}:{}", self.pid, self.started)
    }
}

/// This process.
pub(crate) fn this() -> io::Result<Instance> {
    static THIS: OnceLock<Option<Instance>> = OnceLock::new();
    THIS.get_or_init(|| platform::Process::open(std::process::id()).map(|process| Instance::of(&process)))
        .ok_or_else(|| io::Error::other("this process's start time cannot be read"))
}

/// The companion that took the lock last.
pub(crate) fn holder() -> Option<Instance> {
    holder_in(&wow_companion_settings::made_dir().ok()?)
}

fn holder_in(dir: &Path) -> Option<Instance> {
    Instance::parse(&fs::read_to_string(dir.join(HOLDER)).ok()?)
}

/// Why `companion` exited, when it exited cleanly; None when it stopped
/// unexpectedly (or still runs).
pub(crate) fn exit_of(companion: Instance) -> Option<String> {
    exit_in(&wow_companion_settings::made_dir().ok()?, companion)
}

fn exit_in(dir: &Path, companion: Instance) -> Option<String> {
    let text = fs::read_to_string(dir.join(EXIT)).ok()?;
    let (who, reason) = text.split_once(' ')?;
    (Instance::parse(who)? == companion).then(|| reason.trim().to_string())
}

/// A clean exit of this companion, and why.
pub(crate) fn exited(reason: &str) {
    let written = this().and_then(|me| exited_in(&wow_companion_settings::made_dir()?, me, reason));
    if let Err(err) = written {
        eprintln!("the clean exit could not be recorded ({err}): the next start says this one stopped unexpectedly");
    }
}

fn exited_in(dir: &Path, me: Instance, reason: &str) -> io::Result<()> {
    wow_companion_settings::replace_file(dir.join(EXIT), format!("{me} {reason}"))
}

/// `me` named as the holder, in place of the one before; that one when it
/// stopped unexpectedly.
fn succeed_in(dir: &Path, me: Instance) -> io::Result<Option<Instance>> {
    let before = holder_in(dir).filter(|before| exit_in(dir, *before).is_none());
    wow_companion_settings::replace_file(dir.join(HOLDER), me.to_string())?;
    Ok(before)
}

static UNEXPECTED: OnceLock<Option<Instance>> = OnceLock::new();

/// The companion before this one, when it stopped unexpectedly; known once
/// `hold` has the lock.
pub(crate) fn stopped_unexpectedly() -> Option<Instance> {
    UNEXPECTED.get().copied().flatten()
}

/// Whether a companion is running (holds or waits for the lock).
pub(crate) fn running() -> bool {
    platform::lock_exists(platform::COMPANION_LOCK)
}

/// Whether a companion serves this folder: the one its pid file names is alive.
/// A process given another folder (an eval's snapshot, src/requests.rs think)
/// finds none there, so what it asks of the game fails at once.
pub(crate) fn serves_here() -> bool {
    running() && holder().and_then(Instance::open).is_some()
}

/// Before `run` does anything: refuse when a companion already runs.
pub(crate) fn refuse_second() -> io::Result<()> {
    // the copy restart starts is meant to overlap the one it replaces
    if env::var_os("WOW_COMPANION_READY_FILE").is_some() || !running() {
        return Ok(());
    }
    let pid = holder().map(|holder| holder.pid.to_string()).unwrap_or_default();
    Err(io::Error::other(format!(
        "the companion is already running (PID {pid}); stop it first, or `wow-companion restart` to move it onto a new build"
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
    let before = succeed_in(&wow_companion_settings::made_dir()?, this()?)?;
    UNEXPECTED.set(before).map_err(|_| io::Error::other("the lock was taken twice"))?;
    Ok(lock)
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
        Ok(Self(Some(Instance::parse(id).and_then(Instance::open).ok_or("game closed")?)))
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
    let me = this().unwrap();
    assert!(Lifetime::from_identity(None).is_ok());
    assert!(Lifetime::from_identity(Some(&me.to_string())).is_ok());
    assert!(Lifetime::from_identity(Some(&Instance { started: me.started + 1, ..me }.to_string())).is_err());
}

#[cfg(test)]
mod exit_record {
    use super::*;

    fn folder(name: &str) -> PathBuf {
        let dir = env::temp_dir().join(format!("wc-exit-record-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    const A: Instance = Instance { pid: 100, started: 1 };
    const B: Instance = Instance { pid: 200, started: 2 };

    /// A companion that exited cleanly is not said at the next start: only its
    /// exit is asked, so a panic it caught on the way (written to crash.log) is
    /// a diagnostic, never a stop.
    #[test]
    fn a_clean_exit_is_not_a_stop() {
        let dir = folder("clean");
        assert_eq!(succeed_in(&dir, A).unwrap(), None, "a first start has no one before it");
        exited_in(&dir, A, "handover").unwrap();
        assert_eq!(succeed_in(&dir, B).unwrap(), None);
        assert_eq!(exit_in(&dir, A).as_deref(), Some("handover"));
        fs::remove_dir_all(dir).unwrap();
    }

    /// One that took the lock and never wrote its exit stopped unexpectedly,
    /// however it was started (the watcher or by hand: both pass through `hold`).
    #[test]
    fn a_holder_without_its_exit_stopped_unexpectedly() {
        let dir = folder("unclean");
        succeed_in(&dir, A).unwrap();
        assert_eq!(succeed_in(&dir, B).unwrap(), Some(A));
        assert_eq!(exit_in(&dir, B), None);
        fs::remove_dir_all(dir).unwrap();
    }

    /// The record names an instance, not a pid: a later process with an
    /// earlier one's pid is not covered by that one's clean exit.
    #[test]
    fn a_reused_pid_is_another_companion() {
        let dir = folder("reused");
        succeed_in(&dir, A).unwrap();
        exited_in(&dir, A, "stopped").unwrap();
        let again = Instance { started: A.started + 1, ..A };
        succeed_in(&dir, again).unwrap();
        assert_eq!(succeed_in(&dir, B).unwrap(), Some(again));
        fs::remove_dir_all(dir).unwrap();
    }
}

static GATHERING: AtomicUsize = AtomicUsize::new(0);

pub(crate) fn gathering() -> usize {
    GATHERING.load(Ordering::SeqCst)
}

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
