//! `wow-companion start`: the companion wakes with WoW.
//!
//! The tray watcher can outlive many builds. Both `run` when Wow.exe appears
//! and `game-exit` after WoW and the companion stop use the executable now at
//! the original path. The watcher never writes wire state from its own copy.
//!
//! If the companion crashes while the game runs, it is started again, at most 3
//! times in 10 minutes. Then the watcher gives up until the game is restarted,
//! and says so in failures.log and on its icon. Whether it stopped cleanly is
//! lifecycle's exit record, asked of the companion the watcher launched or saw
//! holding the lock, followed through each hand-over to the copy that record
//! names (`lifecycle::last`). A hand-over is not a stop, and neither is a clean
//! exit; the copy handed to stopping before it names itself the holder is.
//!
//! The watcher also hosts auctions, combat log reading, player data commits
//! and extensions. `stop` and the icon's Quit end these with the watcher.
//!
//! The watcher owns the tray icon (src/tray.rs) and writes what it is doing to
//! `status.txt` for the setup window. It runs from a copy in the companion's
//! bin folder, as `run` does, so the build stays free to rebuild.

mod session;
pub(crate) use session::GAME_EXIT;

use std::{env, fs, io, path::{Path, PathBuf}, process::Command, sync::mpsc, thread, time::{Duration, Instant}};
use crate::{game::{self, Identity}, lifecycle::{self, Instance}, logfile, tray};
use crate::tray::{Choice, Look};
use wow_companion_settings::{WATCH_SOURCE, platform};

fn file(name: &str) -> io::Result<PathBuf> {
    Ok(wow_companion_settings::made_dir()?.join(name))
}

pub(crate) fn start() -> io::Result<()> {
    let Some(source) = env::var_os(WATCH_SOURCE).map(PathBuf::from) else {
        if platform::lock_exists(platform::WATCHER_LOCK) {
            println!("already started: the watcher is running");
            return Ok(());
        }
        let source = env::current_exe()?;
        let copy = crate::restart::copy_aside(&source, &format!("watch-{}", std::process::id()))?;
        // Outside the caller's job, holding none of its handles: the watcher outlives whatever ran
        // `start` (a shell, an agent's tool call), and refuses rather than stay tied to it.
        wc_tickets::start_detached(&copy, &["start"], &[(WATCH_SOURCE, source.as_os_str())])
            .map_err(|e| io::Error::other(format!("cannot start the watcher detached ({e}); run `wow-companion start` from a normal shell")))?;
        println!("started: the companion wakes when WoW starts; its icon is in the notification area");
        return Ok(());
    };
    let _lock = match platform::take_lock(platform::WATCHER_LOCK, Duration::ZERO, || Ok(())) {
        Err(err) if err.kind() == io::ErrorKind::TimedOut => return Ok(()),
        result => result?,
    };
    crate::install::ensure_player_data(None)?;
    crate::auctions::start();
    crate::combatlog::start();
    crate::data::start();
    crate::extensions::start();
    let (choose, choices) = mpsc::channel();
    let worker = thread::spawn(move || watch(&source, choices));
    match tray::run(choose) {
        // the icon ended with Quit; the worker has already finished
        Ok(()) => {}
        Err(err) => {
            eprintln!("no tray icon ({err}); watching without one");
            let _ = worker.join();
        }
    }
    Ok(())
}

fn setup_exe() -> Option<PathBuf> {
    let beside = wow_companion_settings::home().join("wow-companion-setup.exe");
    let checkout = wow_companion_settings::home().join("crates").join("setup").join("target");
    [beside, checkout.join("release").join("wow-companion-setup.exe"), checkout.join("debug").join("wow-companion-setup.exe")]
        .into_iter()
        .find(|exe| exe.exists())
}

fn launch(source: &Path, game: &platform::Process) -> io::Result<std::process::Child> {
    // Track the actual mic owner throughout startup, including before it opens the mutex.
    let copy = crate::restart::copy_aside(source, &format!("companion-{}", std::process::id()))?;
    let mut command = Command::new(copy);
    command.arg("run").env(wow_companion_settings::SOURCE_EXE, source)
        .env_remove(WATCH_SOURCE)
        .env_remove("WOW_COMPANION_READY_FILE")
        .env(lifecycle::WATCHED, Instance::of(game).to_string());
    platform::hide_window(&mut command).spawn()
}

fn say(look: Look, tip: &str, said: &mut Option<(Look, String)>) {
    if said.as_ref().is_some_and(|(was, text)| *was == look && text == tip) {
        return;
    }
    *said = Some((look, tip.to_string()));
    tray::show(look, &format!("WoW Companion: {tip}"));
    if let Ok(path) = file("status.txt") {
        let _ = wow_companion_settings::replace_file(path, look.name());
    }
}

/// The watcher's loop, on its own thread (the icon has the main one).
fn watch(source: &Path, choices: mpsc::Receiver<Choice>) {
    let mut said = None;
    // the companion it last launched or saw holding the lock
    let mut watched: Option<Instance> = None;
    let mut launched: Option<std::process::Child> = None;
    let mut relaunches: Vec<Instant> = Vec::new();
    let mut was_running = false;
    let mut session = session::Session::new(Command::new(source));
    let mut gave_up = false;
    // stopped on purpose (`stop`) while the game runs: not again until it restarts
    let mut quiet = false;
    loop {
        while let Ok(choice) = choices.try_recv() {
            match choice {
                Choice::TogglePause => {
                    if let Ok(path) = lifecycle::pause_file() {
                        let _ = if path.exists() { fs::remove_file(&path) } else { fs::write(&path, "") };
                    }
                }
                Choice::OpenSetup => match setup_exe() {
                    Some(exe) => {
                        let _ = Command::new(exe).spawn();
                    }
                    None => crate::logfile::failed("watcher: the setup window was not found next to the companion"),
                },
                Choice::ShowLog => {
                    if let Some(path) = logfile::path() {
                        let _ = platform::open(&path);
                    }
                }
                Choice::Quit => {
                    let _ = lifecycle::stop_request().and_then(|path| fs::write(path, ""));
                }
            }
        }
        let running = lifecycle::running();
        if launched.as_mut().is_some_and(|child| matches!(child.try_wait(), Ok(Some(_)))) {
            launched = None;
            was_running = true;
        }
        if lifecycle::stop_request().is_ok_and(|path| path.exists()) {
            if running || launched.is_some() {
                say(Look::Starting, "stopping once speech is gathered", &mut said);
                thread::sleep(Duration::from_millis(250));
                continue;
            }
            let _ = lifecycle::stop_request().and_then(fs::remove_file);
            let _ = file("status.txt").and_then(fs::remove_file);
            tray::close();
            return;
        }
        let identity = wow_companion_settings::Settings::read().ok().and_then(|settings| {
            Some(game::identity(Path::new(settings.get("addons")?)))
        });
        let client = match identity {
            Some(Identity::Single { pid, created }) => {
                session.playing();
                Instance { pid, started: created }.open()
            }
            Some(Identity::None) if !running && launched.is_none() => {
                if let Err(err) = session.stopped() {
                    logfile::failed(&format!("watcher: {GAME_EXIT} failed: {err}"));
                }
                None
            }
            _ => None,
        };
        let game = client.is_some();
        if !game {
            // a new game session gets a fresh start
            quiet = false;
            gave_up = false;
            relaunches.clear();
        }
        if running {
            // the copy a hand-over named; else the holder named while its process
            // lives (one started by hand)
            watched = watched.map(lifecycle::last);
            if let Some(holder) = lifecycle::holder().filter(|holder| holder.open().is_some()) {
                watched = Some(holder);
            }
            was_running = true;
            let paused = lifecycle::pause_file().map(|path| path.exists()).unwrap_or(false);
            // what the ledger reports (src/ledger.rs: a save it could not read, a
            // file it could not write) is said on the icon too
            let ledger = crate::ledger::problems();
            let also = ledger.first().map(|problem| format!("; {problem}")).unwrap_or_default();
            if paused {
                say(Look::Paused, &format!("paused (the talk button does nothing){also}"), &mut said);
            } else {
                say(Look::Listening, &format!("listening{also}"), &mut said);
            }
            thread::sleep(Duration::from_secs(1));
            continue;
        }
        if was_running {
            // it was running and is not: how did it end?
            was_running = false;
            match watched.take().map(lifecycle::last).and_then(lifecycle::exit_of) {
                Some(reason) if reason == "stopped" => quiet = true,
                Some(_) => {}
                None if game => relaunch(&mut relaunches, &mut gave_up),
                None => {}
            }
        }
        if launched.is_some() {
            say(Look::Starting, "starting", &mut said);
            thread::sleep(Duration::from_millis(250));
            continue;
        }
        if gave_up {
            say(Look::GaveUp, "stopped 3 times in 10 minutes; restart WoW to try again (failures.log)", &mut said);
        } else if !game {
            say(Look::Waiting, "waiting for WoW", &mut said);
        } else if quiet {
            say(Look::Waiting, "stopped; starts again with the next game", &mut said);
        } else {
            match launch(source, client.as_ref().unwrap()) {
                Ok(child) => {
                    watched = platform::Process::open(child.id()).map(|process| Instance::of(&process));
                    launched = Some(child);
                    say(Look::Starting, "starting", &mut said);
                }
                Err(err) => {
                    logfile::failed(&format!("watcher: could not start the companion: {err}"));
                    relaunch(&mut relaunches, &mut gave_up);
                }
            }
        }
        thread::sleep(Duration::from_secs(2));
    }
}

/// Count a start after a crash; three in ten minutes and the watcher gives up.
fn relaunch(relaunches: &mut Vec<Instant>, gave_up: &mut bool) {
    relaunches.retain(|at| at.elapsed() < Duration::from_secs(600));
    if relaunches.len() >= 3 {
        if !*gave_up {
            logfile::failed("watcher: gave up: the companion stopped 3 times in 10 minutes; it starts again with the next game");
        }
        *gave_up = true;
        return;
    }
    relaunches.push(Instant::now());
}
