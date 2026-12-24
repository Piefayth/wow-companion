//! `wow-companion start`: the companion wakes with WoW.
//!
//! The watcher runs from a copy and moves to a new build on the companion's own
//! restart request (src/restart.rs): between passes of its background work it starts
//! a copy of the new build, which waits for the watcher's lock, and exits. So
//! nothing it does stays on an old build, game open or closed. If the new build
//! does not come up, this one goes on.
//!
//! It takes a fresh copy from the original path for `run` when Wow.exe appears and
//! again for `game-exit` when that client and the companion stop. Windows leaves
//! the build target free throughout both commands.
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
//! and extensions (src/background.rs), since it runs with the game closed too.
//! `stop` and the icon's Quit end these with the watcher.
//!
//! The watcher owns the tray icon (src/tray.rs) and writes what it is doing to
//! `status.txt` for the setup window.

mod session;
pub(crate) use session::GAME_EXIT;

use std::{env, fs, io, path::{Path, PathBuf}, process::Command, thread, time::{Duration, Instant}};
use crate::{background, game, lifecycle::{self, Instance}, logfile, restart::Requests, tray};
use crate::tray::{Choice, Look};
use wow_companion_settings::{SOURCE_EXE, platform};

fn file(name: &str) -> io::Result<PathBuf> {
    Ok(wow_companion_settings::made_dir()?.join(name))
}

pub(crate) const WATCH: &str = "watch";

/// Start the watcher (`serve`) from a copy of this exe and step away.
pub(crate) fn start() -> io::Result<()> {
    if platform::lock_exists(platform::WATCHER_LOCK) {
        println!("already started: the watcher is running");
        return Ok(());
    }
    let source = env::current_exe()?;
    // Outside the caller's job, holding none of its handles: the watcher outlives whatever ran
    // `start` (a shell, an agent's tool call), and refuses rather than stay tied to it.
    crate::restart::start_copy(&source, &format!("watch-{}", std::process::id()), |copy| {
        wc_tickets::start_detached(copy, &[WATCH], &[(SOURCE_EXE, source.as_os_str())])
            .map_err(|e| io::Error::other(format!("cannot start the watcher detached ({e}); run `wow-companion start` from a normal shell")))
    })?;
    println!("started: the companion wakes when WoW starts; its icon is in the notification area");
    Ok(())
}

/// The watcher itself, in its copy.
pub(crate) fn serve() -> io::Result<()> {
    // What can refuse goes before the lock, whose taking tells the watcher being replaced to exit.
    crate::install::ensure_player_data(None)?;
    let requests = Requests::new()?;
    crate::restart::clear_bin(env::current_exe().ok().as_deref())?;
    let _lock = match lifecycle::take(platform::WATCHER_LOCK) {
        Err(err) if err.kind() == io::ErrorKind::TimedOut => return Ok(()),
        result => result?,
    };
    crate::auctions::start();
    crate::combatlog::start();
    crate::data::start();
    if let Err(err) = crate::extensions::start() {
        logfile::failed(&format!("extensions: {err}"));
    }
    let worker = thread::spawn(move || watch(requests));
    match tray::run(choose) {
        // the worker closed the icon as it finished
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

fn launch(session: &session::Session<'_>, game: &platform::Process) -> io::Result<std::process::Child> {
    session.start(|command| command.arg("run").env(lifecycle::WATCHED, Instance::of(game).to_string()))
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

/// What the icon's menu does.
fn choose(choice: Choice) {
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
            None => logfile::failed("watcher: the setup window was not found next to the companion"),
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

/// Answer a restart request between passes of the background work. When true, the
/// next watcher waits for this one's lock and no pass begins here again.
fn hand_over(requests: &mut Requests) -> bool {
    let Some(paused) = background::pause() else { return false };
    let lifetime = lifecycle::Lifetime::from_identity(None).expect("the watcher follows no game");
    match requests.replace(&lifetime, || true) {
        Ok(None) => false,
        Ok(Some(_)) => {
            std::mem::forget(paused);
            true
        }
        Err(err) => {
            logfile::failed(&format!("watcher: restart failed, still running this build: {err}"));
            false
        }
    }
}

/// The watcher's loop, on its own thread (the icon has the main one).
fn watch(mut requests: Requests) {
    let source = requests.source.clone();
    let mut said = None;
    // the companion it last launched or saw holding the lock
    let mut watched: Option<Instance> = None;
    let mut launched: Option<std::process::Child> = None;
    let mut relaunches: Vec<Instant> = Vec::new();
    let mut was_running = false;
    let mut session = session::Session::new(&source);
    let mut gave_up = false;
    // stopped on purpose (`stop`) while the game runs: not again until it restarts
    let mut quiet = false;
    loop {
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
        let client = wow_companion_settings::Settings::read().ok().and_then(|settings| {
            let client = game::client(Path::new(settings.get("addons")?)).ok()?;
            if client.is_some() {
                session.playing();
            } else if !running && launched.is_none() && let Err(err) = session.stopped() {
                logfile::failed(&format!("watcher: {GAME_EXIT} failed: {err}"));
            }
            client
        });
        // not while a companion it launched has yet to take its lock: the next watcher
        // would see none and launch another
        if (running || launched.is_none()) && hand_over(&mut requests) {
            tray::close();
            return;
        }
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
            match launch(&session, client.as_ref().unwrap()) {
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

#[cfg(all(test, windows))]
mod tests {
    use super::*;
    use std::io::Write;

    /// The lock, request, copies and gate a watcher hands over with, in a data home and
    /// under a lock of their own: the player's watcher is never asked.
    #[test]
    fn the_next_watcher_works_only_after_the_last_ones_final_pass() {
        let data = tempfile::tempdir().unwrap();
        let first = data.path().join("first");
        fs::create_dir(&first).unwrap();
        let exe = first.join("watch.exe");
        crate::restart::copy_with_dlls(&env::current_exe().unwrap(), &exe).unwrap();
        let output = Command::new(&exe)
            .args(["--exact", "watcher::tests::generation", "--ignored", "--nocapture"])
            .env(wow_companion_settings::DATA_DIR, data.path()).env(SOURCE_EXE, &exe)
            .env_remove(lifecycle::READY_FILE).output().unwrap();
        assert!(output.status.success(), "{output:?}");
        let since = Instant::now();
        let next: u32 = loop {
            if let Ok(pid) = fs::read_to_string(data.path().join("done")) && let Ok(pid) = pid.parse() { break pid; }
            assert!(since.elapsed() < Duration::from_secs(30), "the next watcher never worked: {output:?}");
            thread::sleep(Duration::from_millis(20));
        };
        if let Some(process) = platform::Process::open(next) { process.wait().unwrap(); }

        let log = fs::read_to_string(data.path().join("passes")).unwrap();
        let lines: Vec<(&str, &str)> = log.lines().map(|line| line.split_once(' ').unwrap()).collect();
        let next = next.to_string();
        let last = lines.iter().position(|(pid, _)| *pid == next).unwrap();
        assert!(last > 0 && last % 2 == 0, "{log}");
        assert!(lines[..last].iter().all(|(pid, _)| *pid != next) && lines[last..].iter().all(|(pid, _)| *pid == next), "{log}");
        assert!(lines[..last].chunks(2).all(|pass| pass[0].1 == "begins" && pass[1].1 == "ends"), "{log}");
    }

    #[test]
    #[ignore = "spawned with an isolated data home by the_next_watcher_works_only_after_the_last_ones_final_pass"]
    fn generation() {
        let data = wow_companion_settings::made_dir().unwrap();
        let successor = env::var_os(lifecycle::READY_FILE).is_some();
        assert_eq!(lifecycle::replacing().is_some(), successor);
        // `set` fails for a name the child does not have
        let child = Command::new("cmd").args(["/c", "set", lifecycle::READY_FILE]).output().unwrap();
        assert!(!child.status.success(), "the ready file reached a child: {child:?}");
        let mut requests = Requests::new().unwrap();
        let _lock = lifecycle::take(&format!("WowCompanionTest{}", data.file_name().unwrap().display())).unwrap();
        let (passed, passes) = std::sync::mpsc::channel();
        let log = data.join("passes");
        background::every(Duration::from_millis(5), move || {
            let mut log = fs::File::options().create(true).append(true).open(&log).unwrap();
            writeln!(log, "{} begins", std::process::id()).unwrap();
            thread::sleep(Duration::from_millis(30));
            writeln!(log, "{} ends", std::process::id()).unwrap();
            let _ = passed.send(());
        });
        let pass = || passes.recv_timeout(Duration::from_secs(20)).unwrap();
        pass();
        if successor {
            // between passes, so that the gate is open to ask
            for _ in 0..50 { assert!(!hand_over(&mut requests), "it answered the request by starting"); }
            pass();
            wow_companion_settings::replace_file(data.join("done"), std::process::id().to_string()).unwrap();
            return;
        }
        assert!(!hand_over(&mut requests), "nothing asked");
        let request = data.join("restart.request");

        // a build that cannot run leaves this one working, and is tried once
        let broken = data.join("broken.exe");
        fs::write(&broken, "no program").unwrap();
        let mut refused = Requests::new().unwrap();
        refused.source = broken;
        fs::write(&request, "broken").unwrap();
        let answered = env::current_exe().unwrap().with_file_name("answered.request");
        let since = Instant::now();
        while fs::read_to_string(&answered).unwrap_or_default() != "broken" {
            assert!(!hand_over(&mut refused) && since.elapsed() < Duration::from_secs(20));
            thread::sleep(Duration::from_millis(5));
        }
        while passes.try_recv().is_ok() {}
        pass();

        crate::restart::request_restart().unwrap();
        let since = Instant::now();
        while !hand_over(&mut requests) {
            assert!(since.elapsed() < Duration::from_secs(20));
            thread::sleep(Duration::from_millis(5));
        }
        while passes.try_recv().is_ok() {}
        assert!(passes.recv_timeout(Duration::from_millis(200)).is_err(), "a pass began beside the next watcher's");
    }
}
