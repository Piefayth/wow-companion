//! The companion's life: one at a time, and clean exits.
//!
//! - One companion: `run` holds a lock (crates/settings/src/platform.rs) that
//!   dies with its process. A second `run` refuses to start. The copy `restart`
//!   launches to take over (src/restart.rs) waits for the lock on a thread of
//!   its own, so the overlap the hand-over needs still happens.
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
use std::{env, fs, io, path::{Path, PathBuf}, sync::{atomic::{AtomicBool, AtomicUsize, Ordering}, Mutex}, thread, time::{Duration, Instant}};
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

/// The lock is this copy's: no other companion runs (a restart's old copy has
/// exited), so nothing else follows a run or writes the ledger.
static ALONE: AtomicBool = AtomicBool::new(false);

/// Wait until this copy is the only companion (`ALONE`).
pub(crate) fn wait_until_alone() {
    let since = Instant::now();
    let mut said = false;
    while !ALONE.load(Ordering::SeqCst) {
        if !said && since.elapsed() > Duration::from_secs(15) {
            println!("waiting for the companion this one replaces to exit");
            said = true;
        }
        thread::sleep(Duration::from_millis(20));
    }
}

/// In the copy that runs: take the lock for the life of the process. The
/// copy a restart started waits for the old one to let go, on its own thread.
pub(crate) fn hold() -> io::Result<()> {
    if env::var_os("WOW_COMPANION_READY_FILE").is_some() {
        // the lock exists from now (this thread's handle), so nothing sees a gap
        thread::spawn(|| {
            let lock = platform::take_lock(platform::COMPANION_LOCK, true);
            ALONE.store(true, Ordering::SeqCst);
            let _ = wow_companion_settings::replace_file(pid_file().unwrap_or_default(), std::process::id().to_string());
            // the lock belongs to this thread: it lives as long as the process
            loop {
                thread::park();
                let _ = &lock;
            }
        });
        // give that thread its moment to create the lock before anything looks
        thread::sleep(Duration::from_millis(50));
        return Ok(());
    }
    match platform::take_lock(platform::COMPANION_LOCK, false) {
        Some(lock) => {
            // held by the main thread, which runs the voice loop until we exit
            std::mem::forget(lock);
            ALONE.store(true, Ordering::SeqCst);
            let _ = wow_companion_settings::replace_file(pid_file()?, std::process::id().to_string());
            // a stale request from before must not stop this start at once
            let _ = fs::remove_file(stop_request()?);
            Ok(())
        }
        None => Err(io::Error::other(format!(
            "the companion is already running (PID {})",
            fs::read_to_string(pid_file()?).unwrap_or_default().trim()
        ))),
    }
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

/// Nothing the player said is unfinished here: the talk button is up, no clip
/// is at the speech engine, every request thread is following an agent's run
/// or waiting in a queue with its words kept (the next companion takes both
/// over, src/runs.rs), and the courier holds nothing.
pub(crate) fn idle() -> bool {
    let left = FOLLOWING.load(Ordering::SeqCst) + WAITING.load(Ordering::SeqCst);
    !voice::HOLDING.load(Ordering::SeqCst)
        && voice::PENDING.load(Ordering::SeqCst) == 0
        && IN_FLIGHT.load(Ordering::SeqCst) == left
        && crate::channel::queued() == 0
}

/// How every exit ends: deaf to the pad, then everything already said handed to
/// an agent, the agents still working left to the next companion, what is
/// queued for the game sent, and nothing sent after; then the mic closed
/// properly.
pub(crate) fn wind_down() {
    voice::DEAF.store(true, Ordering::SeqCst);
    while !idle() {
        thread::sleep(Duration::from_millis(100));
    }
    hand_over();
    // what is queued for the game goes out first (lines are in the mailbox
    // anyway); from here this copy sends nothing, since the next one may
    crate::channel::flush();
    crate::channel::close();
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

/// `wow-companion stop`: the companion (and the watcher, if one runs) end
/// cleanly once nothing is in flight. Waits until they have.
pub(crate) fn stop() -> io::Result<()> {
    let watcher = platform::lock_exists(platform::WATCHER_LOCK);
    if !running() && !watcher {
        println!("the companion is not running");
        let _ = fs::remove_file(stop_request()?);
        return Ok(());
    }
    if watcher {
        fs::write(file("quit.request")?, "")?;
    }
    if running() {
        fs::write(stop_request()?, "")?;
        println!("asked the companion to stop once no request is in flight and no button is held");
    }
    let since = Instant::now();
    while (running() || platform::lock_exists(platform::WATCHER_LOCK)) && since.elapsed() < Duration::from_secs(600) {
        thread::sleep(Duration::from_millis(250));
    }
    if running() {
        return Err(io::Error::other("still running after 10 minutes (a request in flight?); ask again later"));
    }
    println!("stopped");
    Ok(())
}

/// The companion's own watchers: a stop asked for, the game closing (when the
/// watcher started it), a pause, two clients.
pub(crate) fn watch(addons: &Path) {
    let watched = env::var_os(WATCHED).is_some();
    let addons = addons.to_path_buf();
    thread::spawn(move || {
        let mut game_seen = false;
        let mut told_clients = false;
        let mut last_clients_check = Instant::now() - Duration::from_secs(60);
        loop {
            thread::sleep(Duration::from_millis(500));
            let paused = pause_file().map(|path| path.exists()).unwrap_or(false);
            if voice::PAUSED.swap(paused, Ordering::SeqCst) != paused {
                println!("{}", if paused { "paused: the talk button does nothing until resumed" } else { "listening again" });
            }
            if stop_request().map(|path| path.exists()).unwrap_or(false) && idle() {
                let _ = fs::remove_file(stop_request().unwrap_or_default());
                leave("stopped");
            }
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
            if !watched {
                continue;
            }
            if game::running() {
                game_seen = true;
            } else if game_seen && idle() {
                // the game's process has exited and nothing is in flight (a request
                // still running finishes first: its reply is kept for the next
                // login); the watcher wakes the companion again with the game
                leave("game closed");
            }
        }
    });
}

/// Request threads alive, from the words arriving (or typed) to the reply sent:
/// an exit waits for none (lifecycle::idle). A thread, not a job: a job ends
/// before its reply goes out, so the race with a cancel is decided once.
pub(crate) static IN_FLIGHT: AtomicUsize = AtomicUsize::new(0);

/// One request thread, counted in IN_FLIGHT from `start` until it is dropped,
/// however the thread ends.
pub(crate) struct InFlight;

impl InFlight {
    pub(crate) fn start() -> InFlight {
        IN_FLIGHT.fetch_add(1, Ordering::SeqCst);
        InFlight
    }
}

impl Drop for InFlight {
    fn drop(&mut self) {
        IN_FLIGHT.fetch_sub(1, Ordering::SeqCst);
    }
}

/// Request threads following an agent's run (src/runs.rs), delivery included:
/// an exit need not wait for them, since the next companion follows the run.
pub(crate) static FOLLOWING: AtomicUsize = AtomicUsize::new(0);

pub(crate) struct Following;

impl Following {
    pub(crate) fn start() -> Following {
        FOLLOWING.fetch_add(1, Ordering::SeqCst);
        Following
    }
}

impl Drop for Following {
    fn drop(&mut self) {
        FOLLOWING.fetch_sub(1, Ordering::SeqCst);
    }
}

/// Request threads waiting behind another request in their conversation, their
/// words in the ledger: an exit need not wait for them either.
pub(crate) static WAITING: AtomicUsize = AtomicUsize::new(0);

pub(crate) struct Waiting;

impl Waiting {
    pub(crate) fn start() -> Waiting {
        WAITING.fetch_add(1, Ordering::SeqCst);
        Waiting
    }
}

impl Drop for Waiting {
    fn drop(&mut self) {
        WAITING.fetch_sub(1, Ordering::SeqCst);
    }
}

/// This copy is leaving (a restart's hand-over, `stop`, the game closing):
/// followers leave their runs to the next companion, and no reply goes out from
/// here once it is set. `delivering` counts replies on their way out, which
/// finish first.
struct Handover {
    leaving: bool,
    delivering: usize,
}

static HANDOVER: Mutex<Handover> = Mutex::new(Handover { leaving: false, delivering: 0 });

fn handover() -> std::sync::MutexGuard<'static, Handover> {
    HANDOVER.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

pub(crate) fn leaving() -> bool {
    handover().leaving
}

/// A reply on its way out; None once this copy is leaving (the next one
/// delivers it).
pub(crate) struct Delivering;

impl Delivering {
    pub(crate) fn begin() -> Option<Delivering> {
        let mut state = handover();
        if state.leaving {
            return None;
        }
        state.delivering += 1;
        Some(Delivering)
    }
}

impl Drop for Delivering {
    fn drop(&mut self) {
        handover().delivering -= 1;
    }
}

/// Leave every run to the next companion: from now nothing is delivered from
/// here; returns once the replies on their way out have gone and every
/// follower has let go of its run.
pub(crate) fn hand_over() {
    handover().leaving = true;
    while handover().delivering > 0 || FOLLOWING.load(Ordering::SeqCst) > 0 {
        thread::sleep(Duration::from_millis(20));
    }
}

