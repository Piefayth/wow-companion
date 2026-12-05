//! The PC half of WoW Companion: its commands are src/commands.rs; `run`, here, is the
//! companion itself.

use crate::{channel::{game_running, post, send, send_out, tend_bells}, context::vocabulary, install::install, requests::{ask, follow, InFlight, leaving, look_after_reload, run_queued, stop_looking, tell_failure, typed_dir, typed_request, Waiting, watch_commands, watch_for_looks}, restart::{run_from_copy, SOURCE_EXE, watch_for_restart}};

mod agent;
mod commands;
mod bells;
mod doctor;
mod heartbeat;
mod modules;
mod data;
mod channel;
mod requests;
mod context;
mod restart;
mod install;
mod jobs;
mod ledger;
mod inbox;
mod message;
mod savedvars;
mod session;
mod audit;
mod strip;
#[cfg(windows)]
mod duplication;
#[cfg(windows)]
mod composited;
#[cfg(windows)]
mod video;
mod crash;
mod lifecycle;
mod logfile;
mod tray;
mod watcher;
mod backups;
mod market;
mod harvest;
mod auctions;
mod combatlog;
mod extensions;
mod settings_page;
mod runs;
mod hook;
use message::{Line, Msg, Out};

use wow_companion_pad as pad;
use wow_companion_voice as voice;
use voice::{Event, Slot};
use wow_companion_settings::Settings;

use std::{
    env, fs, io,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc, Mutex,
    },
    thread,
    time::Duration,
};

const ADDON: &str = "WowCompanion";
// set on a build started by another to honour `engine`, so it does not hand off again
const ENGINE_CHOSEN: &str = "WOW_COMPANION_ENGINE";

/// Where the companion's own files are (addon/, agent/, integrations/, and the
/// player's data, player/): the nearest folder holding the exe that has them, the
/// exe's own in a release, the checkout whose target/ holds it in development (build.rs:
/// a checkout's target/ holds only its own builds). `run` and the watcher execute from
/// copies in %LOCALAPPDATA%, which name the exe they came from, so that one counts.
/// Found once, at the start of every command (`main`), which ends there when there is
/// none; never a path written in at build time (one named a deleted worktree, and every
/// request failed, 2026-12-05).
fn home() -> PathBuf {
    match find_home() {
        Ok(home) => home.clone(),
        Err(err) => panic!("{err}"),
    }
}

fn find_home() -> &'static Result<PathBuf, String> {
    static HOME: std::sync::OnceLock<Result<PathBuf, String>> = std::sync::OnceLock::new();
    HOME.get_or_init(|| {
        let exe = env::var_os(SOURCE_EXE)
            .or_else(|| env::var_os(watcher::WATCH_SOURCE))
            .map(PathBuf::from)
            .or_else(|| env::current_exe().ok())
            .ok_or("the companion cannot tell where its exe is")?;
        home_of(&exe).ok_or_else(|| format!("no folder holding {} has the companion's files (addon\\{ADDON}, agent\\rules.md)", exe.display()))
    })
}

/// The nearest folder holding `exe` with the companion's files.
fn home_of(exe: &Path) -> Option<PathBuf> {
    exe.ancestors()
        .skip(1)
        .find(|dir| dir.join("addon").join(ADDON).is_dir() && dir.join("agent").join("rules.md").is_file())
        .map(Path::to_path_buf)
}
/// Messages handed to the courier thread and not yet sent: an exit waits for none
/// (lifecycle::idle).
pub(crate) static COURIER: AtomicUsize = AtomicUsize::new(0);
/// The courier thread's mailbox; every message through it counts in COURIER
/// until it is delivered.
#[derive(Clone)]
struct Courier(std::sync::mpsc::Sender<Out>);

impl Courier {
    fn send(&self, message: Out) -> io::Result<()> {
        COURIER.fetch_add(1, Ordering::SeqCst);
        self.0.send(message).map_err(|_| {
            COURIER.fetch_sub(1, Ordering::SeqCst);
            io::Error::other("the courier thread has stopped")
        })
    }
}
/// How long after the last clip a request waits for the player to add to it:
/// long enough to slip off the button and back on, short enough not to be felt.
const GATHER: Duration = Duration::from_millis(500);

fn main() {
    // A release ships a CPU build beside the GPU one. Settings `engine = "cpu"`
    // (the setup window's self-test picks it when the GPU build cannot run on
    // this machine) hands every command to that one.
    if Settings::load().get("engine") == Some("cpu") && env::var_os(ENGINE_CHOSEN).is_none() {
        let cpu = env::current_exe().ok().map(|exe| exe.with_file_name("wow-companion-cpu.exe")).filter(|cpu| cpu.exists());
        if let Some(cpu) = cpu {
            let status = std::process::Command::new(cpu).args(env::args().skip(1)).env(ENGINE_CHOSEN, "cpu").status();
            std::process::exit(status.ok().and_then(|status| status.code()).unwrap_or(1));
        }
    }
    if let Err(err) = find_home() {
        eprintln!("error: {err}");
        std::process::exit(1);
    }
    let args: Vec<String> = env::args().skip(1).collect();
    let Some(result) = commands::dispatch(&args) else {
        eprintln!("{}", commands::usage());
        std::process::exit(2);
    };
    if let Err(err) = result {
        eprintln!("error: {err}");
        std::process::exit(1);
    }
}

/// Options given on the command line, then the settings file's: the first of a
/// key found counts.
fn with_settings(given: &[String]) -> Vec<String> {
    let mut all = given.to_vec();
    all.extend(Settings::load().options());
    all
}

/// The whole thing: controller, microphone, speech, the channel, and the
/// conversations with the agent. One talk button: a trigger held with it picks the
/// conversation, and L1+R1 dictates into the chat box. With speech off
/// (`speech=none`) the same companion runs on typed requests alone.
fn run(addons: &Path, options: &[String]) -> io::Result<()> {
    // one companion at a time (src/lifecycle.rs)
    lifecycle::refuse_second()?;
    // run from a copy, so `cargo build` can replace the real one while we run
    if let Some(handed_over) = run_from_copy()? {
        return handed_over;
    }
    // what it prints also goes to companion.log; a panic goes to crash.log
    logfile::tee();
    crash::install(addons);
    lifecycle::hold()?;
    lifecycle::watch(addons);
    // the game's UI session, watched once for everything that follows it
    session::watch(addons);
    // the names each clip's prompt carries, from the save as it lands
    {
        let addons = addons.to_path_buf();
        thread::spawn(move || {
            let mut began = None;
            for session in session::subscribe() {
                if began != Some(session.began) {
                    began = Some(session.began);
                    voice::set_vocabulary(vocabulary(&addons));
                }
            }
        });
    }
    // dictation only (the setup window's agent "off"): no agent, so no conversation
    // and no ledger; what would be a line in one is said as a notice (channel::post)
    let agents = !options.iter().any(|option| option.strip_prefix("agent=") == Some(wow_companion_settings::AGENT_OFF));
    {
        let args: Vec<String> = env::args().skip(1).collect();
        thread::spawn(move || watch_for_restart(args));
    }
    // the in-game "companion" mark: beats while the voice loop is up, and stops
    // when a restart hands over
    heartbeat::start(addons, || {
        voice::READY.load(Ordering::SeqCst) && !voice::SHUTDOWN.load(Ordering::SeqCst)
    });
    // the same conversation as before a restart: it remembers what you were doing
    let mut session = agent::Session::resumed();
    if let Some(chosen) = options.iter().find_map(|option| option.strip_prefix("agent=")) {
        session.model = chosen.to_string();
    }
    // the thinking time's model, `think` in settings.toml (read as `scan_watch` is)
    if let Some(chosen) = wow_companion_settings::Settings::load().get("think") {
        session.thinking = chosen.to_string();
    }
    if agents {
        println!("agent: claude -p --model {}", if session.model.is_empty() { agent::DEFAULT_MODEL } else { &session.model });
        if !session.thinking.is_empty() {
            println!("thinking time: --model {}", session.thinking);
        }
    } else {
        println!("agents off: dictation only, everything said goes to the chat box");
    }
    session.setup = agent::setup(addons);
    // one conversation, reached from the voice loop and from the reload watcher
    let session = Arc::new(Mutex::new(session));
    // The voice loop never sends anything itself. A send waits for any other send,
    // and for a bell file the game may hold, and the voice loop is what reads
    // the pad: a send from it freezes the buttons and the cues while a request
    // is talking. One courier thread delivers in order instead.
    let courier = {
        let (out, waiting) = std::sync::mpsc::channel::<Out>();
        let addons = addons.to_path_buf();
        thread::spawn(move || {
            for message in waiting {
                if let Err(err) = send_out(&addons, message) {
                    eprintln!("  not delivered: {err}");
                }
                COURIER.fetch_sub(1, Ordering::SeqCst);
            }
        });
        Courier(out)
    };
    let deliver = |message: Out| courier.send(message);
    // One conversation per trigger slot (L1, L2, R1, R2), each its own thread,
    // made on first use; "" is the main one. Different slots run side by side.
    let slots: Arc<Mutex<std::collections::HashMap<String, Arc<Mutex<agent::Session>>>>> = {
        let mut map = std::collections::HashMap::new();
        map.insert(String::new(), Arc::clone(&session));
        Arc::new(Mutex::new(map))
    };
    // Copied now, while nothing holds the main session: it is held for a whole
    // request, so locking it to make a conversation would leave the voice loop,
    // the pad and the rumble waiting until that request finishes.
    let (base_model, base_thinking, base_setup) = {
        let main = session.lock().unwrap();
        (main.model.clone(), main.thinking.clone(), main.setup.clone())
    };
    let slot_session = {
        let slots = Arc::clone(&slots);
        move |slot: &str| -> Arc<Mutex<agent::Session>> {
            let mut map = slots.lock().unwrap();
            if let Some(found) = map.get(slot) {
                return Arc::clone(found);
            }
            let mut fresh = agent::Session::resumed_slot(slot);
            fresh.model = base_model.clone();
            fresh.thinking = base_thinking.clone();
            fresh.setup = base_setup.clone();
            let fresh = Arc::new(Mutex::new(fresh));
            map.insert(slot.to_string(), Arc::clone(&fresh));
            fresh
        }
    };
    // Taking over, once this copy is the only companion (a restart's old copy
    // has exited) and before the pad is read: every line until the game has
    // saved it, and every job's state, are on disk and in the mailbox the game
    // reads at load (src/ledger.rs); the runs a companion left going are
    // followed to their answers (src/runs.rs), and the jobs it left with no run
    // end, each with a line. Then what serves the game starts.
    let take_over = {
        let (addons, find_session, courier) = (addons.to_path_buf(), slot_session.clone(), courier.clone());
        move || {
            lifecycle::wait_until_alone();
            let left = runs::left();
            let queued = runs::queued();
            let recovered = ledger::open(
                &addons,
                agents,
                &left.iter().map(|run| run.job).collect::<Vec<_>>(),
                &queued.iter().map(|(job, ..)| *job).collect::<Vec<_>>(),
            );
            {
                let addons = addons.clone();
                thread::spawn(move || {
                    for line in recovered {
                        let _ = send_line_now(&addons, line);
                    }
                    crash::after_start(&addons);
                });
            }
            // each run takes its conversation before any queued request is put
            // back, so a queue never starts a run beside one still going
            let (took, taken) = std::sync::mpsc::channel::<()>();
            let mut following = 0;
            for run in left {
                // a run with no job of the ledger is a command's (`think`, `reflect`):
                // not ours to follow, nor to clear while it runs
                if jobs::state(run.job).is_none() && runs::alive(&run) {
                    continue;
                }
                if jobs::state(run.job) != Some(jobs::State::Running) || !jobs::set_pid(&run.slot, run.pid) {
                    runs::finished(run.job);
                    continue;
                }
                println!("following request {} [{}] where the last companion left it", run.job, if run.slot.is_empty() { "main" } else { &run.slot });
                let (addons, session, took) = (addons.clone(), find_session(&run.slot), took.clone());
                let in_flight = InFlight::start();
                following += 1;
                thread::spawn(move || {
                    let _in_flight = in_flight;
                    let slot = run.slot.clone();
                    let mut held = session.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
                    let _ = took.send(());
                    match follow(&addons, &mut held, run.job, run) {
                        Ok(true) if slot.is_empty() => look_after_reload(),
                        Ok(_) => {}
                        Err(err) => {
                            eprintln!("  not delivered: {err}");
                            tell_failure(&addons, &slot, &err);
                        }
                    }
                });
            }
            for _ in 0..following {
                let _ = taken.recv();
            }
            for (job, slot, from, text) in queued {
                if jobs::state(job) != Some(jobs::State::Queued) {
                    runs::finished(job);
                    continue;
                }
                println!("queueing request {job} [{}] again where the last companion left it", if slot.is_empty() { "main" } else { &slot });
                jobs::requeue(job, from, &text);
                let (addons, session, courier) = (addons.clone(), find_session(&slot), courier.clone());
                let in_flight = InFlight::start();
                thread::spawn(move || {
                    let _in_flight = in_flight;
                    request(&addons, &slot, from, text, job, &session, &courier, true);
                });
            }
            // a save landed: what the game now holds, and copies of what it saved
            {
                let addons = addons.clone();
                thread::spawn(move || keep_saves(&addons));
            }
            // A typed request (the Chat tab's box, a compaction, a `tell`): a job in
            // its conversation, run from here as a heard clip's words are (`request`)
            let begin = {
                let (addons, find_session, courier) = (addons.clone(), find_session.clone(), courier.clone());
                move |slot: &str, from: agent::Sender, text: String| {
                    println!("typed ({}, {}): {text}", from.name(), if slot.is_empty() { "main" } else { slot });
                    let job = jobs::create(slot, from, &text, jobs::State::Queued);
                    let (addons, slot, session, courier) = (addons.clone(), slot.to_string(), find_session(slot), courier.clone());
                    let in_flight = InFlight::start();
                    thread::spawn(move || {
                        let _in_flight = in_flight;
                        request(&addons, &slot, from, text, job, &session, &courier, false);
                    });
                }
            };
            // the main conversation's look, resumed after the reload it asked for
            {
                let begin = begin.clone();
                thread::spawn(move || watch_for_looks(begin));
            }
            // Cancel and Send now in the window, the request box and the settings
            // page: the game's commands, read off the data strip
            {
                let (addons, find_session, begin) = (addons.clone(), find_session.clone(), begin.clone());
                thread::spawn(move || watch_commands(&addons, move |slot: &str| find_session(slot), begin));
            }
            // the bells of the sets no session uses, emptied (docs/proposals/reliable-channel.md)
            {
                let addons = addons.clone();
                thread::spawn(move || tend_bells(&addons));
            }
            // an idle conversation compacts now, not inside the player's next request
            {
                let (slots, begin) = (Arc::clone(&slots), begin.clone());
                thread::spawn(move || loop {
                    thread::sleep(Duration::from_secs(60));
                    let sessions: Vec<_> = slots.lock().unwrap().iter().map(|(slot, session)| (slot.clone(), Arc::clone(session))).collect();
                    for (slot, session) in sessions {
                        // held: a request of its own is under way
                        let due = session.try_lock().map(|session| session.idle_compaction_due()).unwrap_or(false);
                        if due && !jobs::busy(&slot) {
                            begin(&slot, agent::Sender::Companion, agent::COMPACT.to_string());
                        }
                    }
                });
            }
            // other processes' asks to read the game (an agent's `strip --chat`)
            strip::serve_asks(&addons);
        // Typed requests from other processes (`wow-companion tell <slot> <text>`, a
        // strip's follow-up, a scan): a file per request in
        // %LOCALAPPDATA%\wow-companion\typed, its sender, slot and words, begun here
        // (the spoken shortcuts are for speech only).
        {
            thread::spawn(move || loop {
                thread::sleep(Duration::from_secs(2));
                let Some(dir) = typed_dir() else { continue };
                let mut waiting: Vec<_> = fs::read_dir(&dir).into_iter().flatten().flatten().map(|e| e.path()).filter(|p| p.extension().is_some_and(|x| x == "txt")).collect();
                waiting.sort();
                for path in waiting {
                    let Ok(text) = fs::read_to_string(&path) else { continue };
                    if fs::remove_file(&path).is_err() {
                        continue;
                    }
                    let Some((from, slot, text)) = typed_request(&text) else { continue };
                    begin(&slot, from, text);
                }
            });
        }
        }
    };
    let dictation = Slot::Dictation.key();
    voice::listen(options, take_over, |event| {
        // dictation only: every clip is dictation's (its words to the chat box,
        // its notices as dictation's)
        let event = if agents { event } else { event.for_slot(Slot::Dictation) };
        match event {
            // the voice loop's own news (a reconnected headset), for the window
            Event::Notice(text) => deliver(Out::Line(Line::new("", "error", text))),
            // The clip is a job from the moment it is let go (src/jobs.rs): a cancel
            // pressed while it is heard ends that job, and its words are dropped when
            // they come back. A new clip's job is named to the game at once (its
            // hearing line carries the id). A clip let go while another of its
            // conversation is still being gathered joins it; dictation's never join,
            // each is sent as it comes back.
            Event::Released(slot) => match jobs::hear(slot.key(), slot != Slot::Dictation) {
                (id, true) => {
                    deliver(Out::Now(Msg::new("heard").int("job", id).text("slot", slot.key()).text("state", jobs::State::Hearing.name())))
                }
                (_, false) => Ok(()),
            },
            // dictation's clip came back empty: its job ends, said as dictation's
            // own notice (it is no conversation's), named so its wait ends
            Event::Empty(Slot::Dictation, why) => {
                let mut notice = Msg::new("notice").text("text", why);
                if let Some(job) = jobs::empty(dictation) {
                    notice = notice.int("job", job).text("slot", dictation).text("state", jobs::State::Failed.name());
                }
                deliver(Out::Now(notice))
            }
            // a clip that came back empty: its notice goes to the conversation it
            // was for, and ends the job its release made, so "hearing you" ends too
            Event::Empty(slot, why) => {
                let mut line = Line::new(slot.key(), "error", why);
                if let Some(job) = jobs::empty(slot.key()) {
                    line = line.job(job, jobs::State::Failed);
                }
                deliver(Out::Line(line))
            }
            // never released, so no job; dictation's is said in the main conversation
            Event::Unheard(slot, why) => {
                let conversation = if slot == Slot::Dictation { "" } else { slot.key() };
                deliver(Out::Line(Line::new(conversation, "error", why)))
            }
            // L1+R1: dictation, no agent. Sent at once (no gathering): the words
            // go into the chat box (or wait for it) as said, on the channel picked
            // on the chat wheel (the addon adds it)
            Event::Words(Slot::Dictation, text) => {
                // its clip's job ends answered with the message that carries the words
                let Some((job, _)) = jobs::words(dictation, text) else {
                    println!("  dropped: dictation cancelled while being heard");
                    return Ok(());
                };
                let _ = jobs::advance(job, jobs::State::Answered);
                let ended = |msg: Msg| msg.int("job", job).text("slot", dictation).text("state", jobs::State::Answered.name());
                println!("  dictated: {text}");
                // no line in a conversation (agents need not see every
                // dictation); the chat box itself shows it
                deliver(Out::Now(ended(message::dictated(text))))
            }
            Event::Words(slot, text) => {
                let slot = slot.key().to_string();
                // Gathered, not sent at once: the player often lets go before they
                // are finished, and a second press within GATHER of the last clip
                // adds to the same request instead of starting another. The job
                // collects the words (src/jobs.rs).
                let Some((job, first)) = jobs::words(&slot, text) else {
                    println!("  dropped: cancelled while being heard");
                    return Ok(());
                };
                if !first {
                    println!("  added to the request being gathered");
                    return Ok(());
                }
                // the session is found or made on the request's own thread: nothing
                // the voice loop does may wait on a lock a request can hold
                let (addons, find_session, courier) = (addons.to_path_buf(), slot_session.clone(), courier.clone());
                // counted from now, not from when the agent starts: gathering and
                // queueing are part of the request
                let in_flight = InFlight::start();
                thread::spawn(move || {
                    let _in_flight = in_flight;
                    voice::mark("request thread up");
                    let session = find_session(&slot);
                    let text = loop {
                        thread::sleep(Duration::from_millis(100));
                        match jobs::gathered(job, GATHER, voice::HOLDING.load(Ordering::Relaxed)) {
                            None => continue,
                            Some(Ok(words)) => break words,
                            Some(Err(state)) => {
                                println!("  dropped: {} while being gathered", state.name());
                                // cancelled while heard: what was said stays in the
                                // conversation, marked cancelled (the window draws
                                // only what the PC numbers, so this is its line)
                                if state == jobs::State::Cancelled {
                                    let said = jobs::get(&[job]).first().map(|j| j.text.trim().to_string()).unwrap_or_default();
                                    let said = if said.is_empty() { "(cancelled while it was still being heard)".to_string() } else { said };
                                    let _ = courier.send(Out::Line(Line::new(&slot, "you", &said).job(job, jobs::State::Cancelled)));
                                }
                                return;
                            }
                        }
                    };
                    voice::mark("gathered");
                    request(&addons, &slot, agent::Sender::Player, text, job, &session, &courier, false);
                });
                Ok(())
            }
        }
    })?;
    // a restart closed the voice loop; the restart thread starts the next copy and
    // exits this process, so do not let main return and end it first
    if voice::SHUTDOWN.load(Ordering::SeqCst) {
        loop {
            thread::park();
        }
    }
    Ok(())
}

/// A request to the agent in conversation `slot`, as its job `job`, on the
/// request's own thread: spoken or typed, shown as waiting while one runs in
/// the same conversation, its reply sent, a failure said. `from`: who said it.
/// `requeued`: one a companion left waiting in a queue, already shown, put back
/// by the one that took over.
#[allow(clippy::too_many_arguments)]
fn request(
    addons: &Path,
    slot: &str,
    from: agent::Sender,
    text: String,
    job: u64,
    session: &Mutex<agent::Session>,
    courier: &Courier,
    requeued: bool,
) {
    // only the main conversation looks; a new request there supersedes a look
    // still waiting for its reload
    if slot.is_empty() {
        stop_looking();
    }
    // Waiting means this conversation's lock is held (a request in another runs
    // beside it). Shown at once, as queued on its own line; the first to get the
    // conversation takes every queued one (jobs::take_queued).
    // Its words are kept on disk while it waits (src/runs.rs), so a companion
    // that takes over queues it again; a requeued one goes through the queue
    // even when the conversation is free, since its line already shows it.
    let (mut held, queued) = match session.try_lock() {
        Ok(guard) => (guard, requeued),
        Err(std::sync::TryLockError::Poisoned(poisoned)) => (poisoned.into_inner(), requeued),
        Err(std::sync::TryLockError::WouldBlock) => {
            if !requeued {
                runs::queue(job, slot, from, &text);
                let line = Line::new(slot, "you", &from.shown(&text)).queued().job(job, jobs::state(job).unwrap_or(jobs::State::Queued));
                let _ = courier.send(Out::Line(line));
            }
            let _waiting = Waiting::start();
            let guard = session.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
            // this copy is leaving: the one taking over queues it again
            if leaving() {
                return;
            }
            (guard, true)
        }
    };
    // a compaction runs alone, so messages Send now interrupted are answered first
    if text == agent::COMPACT {
        while let Some(all) = jobs::first_interrupted(slot).and_then(|first| Some((first, run_queued(addons, slot, first)?))) {
            answer(addons, &mut held, slot, &all.1, None, all.0);
            if leaving() {
                return;
            }
        }
    }
    if queued {
        match run_queued(addons, slot, job) {
            Some(all) => answer(addons, &mut held, slot, &all, None, job),
            // another waiting request already took this one, or it was cancelled
            None => runs::finished(job),
        }
    } else {
        answer(addons, &mut held, slot, &from.said(&text), Some(&from.shown(&text)), job);
    }
}

/// `said`: the request as the agent is given it; `line`: its line for the
/// window, unless a queued one already shows it.
fn answer(addons: &Path, session: &mut agent::Session, slot: &str, said: &str, line: Option<&str>, job: u64) {
    match ask(addons, session, said, line, job) {
        Ok(true) if slot.is_empty() => look_after_reload(),
        Ok(_) => {}
        Err(err) => {
            eprintln!("  not delivered: {err}");
            tell_failure(addons, slot, &err);
        }
    }
}

/// At every save that lands (a reload, a logout; and at the start): the ledger
/// drops what the game now holds, the save is copied (said in game if the
/// addon's data looks reset), and new Harvest chunks and auction scans are kept.
/// On its own thread, after the take-over: the ledger is this copy's then.
fn keep_saves(addons: &Path) {
    let mut began = None;
    for session in session::subscribe() {
        if began == Some(session.began) {
            continue;
        }
        began = Some(session.began);
        ledger::confirm(addons);
        for note in backups::snapshot(addons) {
            println!("  {note}");
            if note.starts_with("Your companion") {
                let _ = post(addons, Line::new("", "error", &note));
            }
        }
        match harvest::keep(addons) {
            Ok(0) => {}
            Ok(n) => println!("  harvest: copied {n} chunk{}", if n == 1 { "" } else { "s" }),
            Err(err) => eprintln!("  harvest: {err}"),
        }
        if let Some(ids) = market::keep(addons) {
            println!("  market: kept {}", ids.join(", "));
            market::tell_watcher(&ids);
        }
    }
}

/// A line the ledger has numbered already (the ones it made at the start):
/// sent live if the game runs; it is in the mailbox either way.
fn send_line_now(addons: &Path, line: Line) -> io::Result<()> {
    if game_running() {
        send(addons, &line.msg(false))?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The companion's files are found from where its exe sits, a release's folder or
    /// the checkout whose target/ holds it, and nowhere else.
    #[test]
    fn home_is_the_nearest_folder_holding_the_exe_with_the_companions_files() {
        let root = env::temp_dir().join(format!("wc-home-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(root.join("addon").join(ADDON)).unwrap();
        fs::create_dir_all(root.join("agent")).unwrap();
        let built = root.join("target").join("debug").join("wow-companion.exe");
        let released = root.join("wow-companion.exe");
        // addon/ alone is not the companion's files
        assert_eq!(home_of(&built), None);
        fs::write(root.join("agent").join("rules.md"), "").unwrap();
        assert_eq!(home_of(&built), Some(root.clone()));
        assert_eq!(home_of(&released), Some(root.clone()));
        assert_eq!(home_of(&env::temp_dir().join("elsewhere").join("wow-companion.exe")), None);
        let _ = fs::remove_dir_all(&root);
        // and the build these tests run is in this checkout
        assert_eq!(home(), PathBuf::from(env!("CARGO_MANIFEST_DIR")));
    }
}
