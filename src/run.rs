//! `run`: the companion itself, the list of what it starts, in order: one companion at a
//! time, its log, the game's session watched, the heartbeat, the conversations
//! (src/companion.rs), then the voice loop, whose take-over
//! (src/takeover.rs) starts what serves the game and whose events become jobs
//! (src/voice_events.rs).

use std::{io, path::Path, sync::atomic::Ordering, thread, time::{Duration, Instant}};

use wow_companion_settings::Settings;
use wow_companion_voice as voice;

use crate::{
    agent, channel, companion::Companion, context, conversation, crash, game, heartbeat, lifecycle, logfile,
    message::Line, restart::run_from_copy, session, stream, takeover, voice_events,
};

/// Resolve each option once. The first explicit value wins over the file.
pub(crate) fn with_settings(given: &[String], file: &Settings) -> Vec<String> {
    let mut keys = std::collections::BTreeSet::new();
    given.iter().cloned().chain(file.options()).filter(|option| {
        option.split_once('=').is_some_and(|(key, _)| keys.insert(key.to_owned()))
    }).collect()
}

#[test]
fn explicit_agent_replaces_the_saved_decision_in_both_directions() {
    let mut file = Settings::default();
    assert!(with_settings(&[], &file).is_empty());
    for (saved, chosen) in [("off", "opus"), ("opus", "off")] {
        file.set("agent", saved);
        assert_eq!(with_settings(&[], &file), [format!("agent={saved}")]);
        let cli = format!("agent={chosen}");
        assert_eq!(with_settings(&[cli.clone(), "agent=other".into()], &file), [cli]);
    }
}

/// The whole thing: controller, microphone, speech, the channel, and the
/// conversations with the agent. One talk button: a trigger held with it picks the
/// conversation, and L1+R1 dictates into the chat box. With speech off
/// (`speech=none`) the same companion runs on typed requests alone.
pub(crate) fn run(args: &[String]) -> io::Result<()> {
    if let [mode, speech, model] = args && mode == "speech-worker" {
        return voice::worker(speech, model);
    }
    let file = Settings::read()?;
    let (addons, given) = match args.split_first() {
        Some((path, rest)) => (Path::new(path), rest),
        None => (Path::new(file.get("addons").ok_or_else(|| io::Error::other("no AddOns folder set"))?), &[][..]),
    };
    let options = &with_settings(given, &file);
    // one companion at a time (src/lifecycle.rs)
    lifecycle::refuse_second()?;
    // run from a copy, so `cargo build` can replace the real one while we run
    if let Some(handed_over) = run_from_copy()? {
        return handed_over;
    }
    // what it prints also goes to companion.log; a panic goes to crash.log
    logfile::tee();
    crash::install();
    // the game's UI session, watched once for everything that follows it
    session::watch(addons, channel::changed)?;
    // the names each clip's prompt carries, from the save as it lands
    {
        let addons = addons.to_path_buf();
        thread::Builder::new().name("vocabulary".into()).spawn(move || {
            let mut began = None;
            for session in session::subscribe() {
                if began != Some(session.began) {
                    began = Some(session.began);
                    voice::set_vocabulary(context::vocabulary(&addons));
                }
            }
        })?;
    }
    // dictation only (the setup window's agent "off"): no agent, so no conversation
    // and no ledger; what would be a line in one is said as a notice (channel::post)
    let model = options.iter().find_map(|option| option.strip_prefix("agent=")).unwrap_or_default();
    let agents = model != wow_companion_settings::AGENT_OFF;
    // the in-game "companion" mark: beats while the voice loop is up, and stops
    // when a restart hands over
    let ready = || voice::READY.load(Ordering::SeqCst) && !voice::SHUTDOWN.load(Ordering::SeqCst);
    heartbeat::start(addons, ready);
    if agents {
        crate::usage::start(ready);
    }
    // the same conversation as before a restart: it remembers what you were doing
    let mut main = agent::Session::resumed();
    if agents {
        main.model = model.to_owned();
        let choice = conversation::selection(&file, "main");
        println!("main agent: {} ({})", choice.cli, choice.model_or(&main.model).unwrap_or("default"));
        if let Some(model) = file.get("think_main") {
            println!("thinking time: --model {model}");
        }
    } else {
        println!("agents off: dictation only, everything said goes to the chat box");
    }
    main.setup = agent::setup(addons);
    voice::Roster::read(&file).publish();
    let companion = Companion::new(addons, main);
    let mut owner = None;
    let mut early = None;
    let take_over = |_: voice::MicOpened| {
        owner = Some(crate::restart::acquire(addons, agents)?);
        let (dir, migrated) = crate::data::open()?;
        if migrated > 0 {
            println!("migrated {migrated} legacy player file(s) into {}", dir.display());
            if agents {
                let installed = addons.join(crate::context::AGENT).is_dir().then_some(addons);
                crate::install::rebuild_modules(installed)?;
            }
        }
        let lifetime = match lifecycle::Lifetime::acquire() {
            Ok(life) => life,
            Err(reason) => {
                early = Some(reason);
                voice::close();
                return Ok(());
            }
        };
        takeover::take_over(&companion, agents)?;
        watch(addons, lifetime)
    };
    // the voice loop is this thread: the companion cannot go on without it
    let _essential = crash::Essential;
    voice::listen(options, take_over, voice_events::start(companion.clone(), agents, crate::audit::note)?)?;
    if let Some(reason) = early {
        lifecycle::exited(reason);
        return Ok(());
    }
    // The watch thread is ending the process (`leave`).
    if voice::SHUTDOWN.load(Ordering::SeqCst) {
        loop {
            thread::park();
        }
    }
    Ok(())
}

/// Only speech that has not yet reached the ledger blocks a restart.
fn idle() -> bool {
    !voice::HOLDING.load(Ordering::SeqCst)
        && voice::PENDING.load(Ordering::SeqCst) == 0
        && lifecycle::gathering() == 0
        && channel::queued() == 0
}

/// How every clean exit ends: deaf to the pad, then everything already said
/// handed to an agent, the agents still working left to the next companion,
/// what is queued for the game sent, and nothing sent after.
fn wind_down() {
    voice::DEAF.store(true, Ordering::SeqCst);
    while !idle() {
        thread::sleep(Duration::from_millis(100));
    }
    agent::execution::hand_over();
    // The stream first: its worker withdraws its advertisement, so the
    // channel's last writes name no stream, and a kept hold's step drained
    // below streams nothing. Its hold is in inbox.json, which the next
    // companion's first write carries (its carrier numbers past it). Then what
    // is queued for the game goes out; from here this copy sends nothing,
    // since the next one may.
    stream::close();
    if let Err(err) = channel::close() { eprintln!("{err}"); }
}

/// Wind down and exit cleanly (`logfile::exit` closes the mic).
fn leave(reason: &str) -> ! {
    wind_down();
    lifecycle::exited(reason);
    println!("exiting: {reason}");
    logfile::exit(0);
}

/// Stop, the game closed and a restart's hand-over, acted on: essential, since
/// nothing else ends the companion.
fn watch(addons: &Path, lifetime: lifecycle::Lifetime) -> io::Result<()> {
    let addons = addons.to_path_buf();
    crash::essential("lifecycle", Box::new(move || {
        let mut requests = crate::restart::Requests::default();
        let mut told_clients = false;
        let mut last_clients_check = Instant::now() - Duration::from_secs(60);
        loop {
            thread::sleep(Duration::from_millis(500));
            let paused = lifecycle::pause_file().map(|path| path.exists()).unwrap_or(false);
            if voice::PAUSED.swap(paused, Ordering::SeqCst) != paused {
                println!("{}", if paused { "paused: the talk button does nothing until resumed" } else { "listening again" });
            }
            if let Some(reason) = lifetime.exit() { leave(reason); }
            if idle() && let Some(next) = requests.replace(&lifetime) { leave(&lifecycle::handover(next)); }
            if last_clients_check.elapsed() < Duration::from_secs(5) {
                continue;
            }
            last_clients_check = Instant::now();
            let clients = game::clients(&addons);
            if clients > 1 && !told_clients {
                told_clients = true;
                let text = format!(
                    "{clients} game clients are running: every message goes to all of them. One client per install for now."
                );
                println!("{text}");
                channel::post(&addons, Line::new("", "error", &text));
            } else if clients <= 1 {
                told_clients = false;
            }
        }
    }))
}
