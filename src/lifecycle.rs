//! The companion's OS lock, PID, lifetime, pause file and exit record. The
//! watcher's lock is taken the same way (`take`).
//!
//! - One companion: `run` holds a lock (crates/settings/src/platform.rs) that
//!   dies with its process. A second `run` refuses to start. The copy `restart`
//!   launches opens its microphone first (crates/voice `handover`), then waits for
//!   ownership on the main thread.
//! - Who: each companion is an `Instance` (pid and process start, so a reused
//!   pid is another). The one that took the lock last is named in `companion.pid`.
//! - The exit record owns whether a companion stopped unexpectedly: each clean
//!   exit names its instance and reason in `exit.txt`: `stop` (a request file),
//!   the game closing (when the watcher started us), and a restart's hand-over,
//!   which names the copy it handed over to (`handover`).
//!   A companion stopped unexpectedly exactly when `exit.txt` does not name it.
//!   `hold` asks that of the one it replaces and keeps it in `unsaid.txt` until a
//!   start has said it (src/crash.rs), so a companion that exits before saying it
//!   leaves it to the next; the watcher asks it of the one it watched, following
//!   handovers (src/watcher.rs).
//! - Pause: the tray's "Pause listening" is a file; while it exists the talk
//!   button does nothing (voice::PAUSED).
use std::{env, fmt, fs, io, path::{Path, PathBuf}, sync::{atomic::{AtomicUsize, Ordering}, OnceLock}, thread, time::{Duration, Instant}};
use wow_companion_settings::platform;

/// Set by a copy handing over on the one replacing it: the file that says it is ready.
pub(crate) const READY_FILE: &str = "WOW_COMPANION_READY_FILE";

/// This process's ready file, when it replaces another. The first call, at the start
/// of `main`, takes it out of the environment: it belongs to this one handover, never
/// to a program started from here.
pub(crate) fn replacing() -> Option<&'static Path> {
    static READY: OnceLock<Option<PathBuf>> = OnceLock::new();
    READY.get_or_init(|| {
        let flag = env::var_os(READY_FILE).map(PathBuf::from);
        // SAFETY: `main` calls this before it starts a thread.
        unsafe { env::remove_var(READY_FILE) };
        flag
    }).as_deref()
}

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
const UNSAID: &str = "unsaid.txt";
const HANDOVER: &str = "handover";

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

    pub(crate) fn parse(text: &str) -> Option<Instance> {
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

/// The reason a restart's hand-over to `next` exits with.
pub(crate) fn handover(next: Instance) -> String {
    format!("{HANDOVER} {next}")
}

/// The companion `watched` became: the copy it handed over to, when its exit
/// record says so; else itself.
pub(crate) fn last(watched: Instance) -> Instance {
    wow_companion_settings::made_dir().ok().map_or(watched, |dir| last_in(&dir, watched))
}

fn last_in(dir: &Path, watched: Instance) -> Instance {
    exit_in(dir, watched).and_then(|reason| Instance::parse(reason.strip_prefix(HANDOVER)?)).unwrap_or(watched)
}

/// `me` named as the holder, in place of the one before; that one kept
/// unsaid first when it stopped unexpectedly.
fn succeed_in(dir: &Path, me: Instance) -> io::Result<()> {
    if let Some(before) = holder_in(dir).filter(|before| exit_in(dir, *before).is_none()) {
        let mut unsaid = unsaid_in(dir);
        if !unsaid.contains(&before) {
            unsaid.push(before);
            let text: String = unsaid.iter().map(|each| format!("{each}
")).collect();
            wow_companion_settings::replace_file(dir.join(UNSAID), text)?;
        }
    }
    wow_companion_settings::replace_file(dir.join(HOLDER), me.to_string())
}

fn unsaid_in(dir: &Path) -> Vec<Instance> {
    fs::read_to_string(dir.join(UNSAID)).unwrap_or_default().lines().filter_map(Instance::parse).collect()
}

/// The companions that stopped unexpectedly and no start has said yet.
pub(crate) fn unsaid() -> Vec<Instance> {
    wow_companion_settings::made_dir().map(|dir| unsaid_in(&dir)).unwrap_or_default()
}

/// What `unsaid` gave has been said.
pub(crate) fn said() -> io::Result<()> {
    match fs::remove_file(wow_companion_settings::made_dir()?.join(UNSAID)) {
        Err(err) if err.kind() != io::ErrorKind::NotFound => Err(err),
        _ => Ok(()),
    }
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
    if replacing().is_some() || !running() {
        return Ok(());
    }
    let pid = holder().map(|holder| holder.pid.to_string()).unwrap_or_default();
    Err(io::Error::other(format!(
        "the companion is already running (PID {pid}); stop it first, or `wow-companion restart` to move it onto a new build"
    )))
}

/// Take `name`, the companion's lock or the watcher's. A replacement signals
/// readiness with the mutex handle already held. It may serve only after the
/// previous owner releases the mutex.
pub(crate) fn take(name: &str) -> io::Result<platform::Lock> {
    let flag = replacing();
    let wait = if flag.is_some() { Duration::from_secs(180) } else { Duration::ZERO };
    platform::take_lock(name, wait, || {
        if let Some(path) = flag {
            fs::File::create_new(path)?;
        }
        Ok(())
    })
}

/// Own the companion's lock, named as its holder. A replacement has its mic open.
pub(crate) fn hold() -> io::Result<platform::Lock> {
    let lock = take(platform::COMPANION_LOCK)?;
    succeed_in(&wow_companion_settings::made_dir()?, this()?)?;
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
        succeed_in(&dir, A).unwrap();
        assert!(unsaid_in(&dir).is_empty(), "a first start has no one before it");
        exited_in(&dir, A, "stopped").unwrap();
        succeed_in(&dir, B).unwrap();
        assert!(unsaid_in(&dir).is_empty());
        assert_eq!(exit_in(&dir, A).as_deref(), Some("stopped"));
        fs::remove_dir_all(dir).unwrap();
    }

    /// One that took the lock and never wrote its exit stopped unexpectedly,
    /// however it was started (the watcher or by hand: both pass through `hold`).
    #[test]
    fn a_holder_without_its_exit_stopped_unexpectedly() {
        let dir = folder("unclean");
        succeed_in(&dir, A).unwrap();
        succeed_in(&dir, B).unwrap();
        assert_eq!(unsaid_in(&dir), [A]);
        assert_eq!(exit_in(&dir, B), None);
        fs::remove_dir_all(dir).unwrap();
    }

    /// A start that exits cleanly before saying the stop it found (the game
    /// closed while it waited for the lock) leaves it to the next start.
    #[test]
    fn a_stop_stays_unsaid_until_a_start_says_it() {
        let dir = folder("unsaid");
        succeed_in(&dir, A).unwrap();
        succeed_in(&dir, B).unwrap();
        exited_in(&dir, B, "game closed").unwrap();
        let c = Instance { pid: 300, started: 3 };
        succeed_in(&dir, c).unwrap();
        assert_eq!(unsaid_in(&dir), [A], "B left A's stop unsaid, and B's own exit was clean");
        fs::remove_file(dir.join(UNSAID)).unwrap();
        succeed_in(&dir, Instance { pid: 400, started: 4 }).unwrap();
        assert_eq!(unsaid_in(&dir), [c], "said once, then only the next stop");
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
        succeed_in(&dir, B).unwrap();
        assert_eq!(unsaid_in(&dir), [again]);
        fs::remove_dir_all(dir).unwrap();
    }

    /// A hand-over names the copy it handed to, so the watcher follows it even
    /// when that copy stops before naming itself the holder: its stop is a stop.
    #[test]
    fn a_handover_names_the_copy_that_follows() {
        let dir = folder("handover");
        succeed_in(&dir, A).unwrap();
        exited_in(&dir, A, &handover(B)).unwrap();
        assert_eq!(last_in(&dir, A), B);
        assert_eq!(exit_in(&dir, last_in(&dir, A)), None, "B never exited cleanly");
        assert_eq!(last_in(&dir, B), B);
        exited_in(&dir, B, "stopped").unwrap();
        assert_eq!(last_in(&dir, B), B);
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
