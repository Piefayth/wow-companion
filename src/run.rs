//! `run`: the companion itself, the list of what it starts, in order: one companion at a
//! time, its log, the game's session watched, the heartbeat, the conversations
//! (src/companion.rs), then the voice loop, whose take-over
//! (src/takeover.rs) starts what serves the game and whose events become jobs
//! (src/voice_events.rs).

use std::{env, io, path::Path, sync::atomic::Ordering, thread};

use wow_companion_settings::Settings;
use wow_companion_voice as voice;

use crate::{
    agent, companion::Companion, context, crash, heartbeat, lifecycle, logfile,
    restart::{run_from_copy, watch_for_restart},
    session, takeover, voice_events,
};

/// Options given on the command line, then the settings file's: the first of a
/// key found counts.
pub(crate) fn with_settings(given: &[String]) -> Vec<String> {
    let mut all = given.to_vec();
    all.extend(Settings::load().options());
    all
}

/// The whole thing: controller, microphone, speech, the channel, and the
/// conversations with the agent. One talk button: a trigger held with it picks the
/// conversation, and L1+R1 dictates into the chat box. With speech off
/// (`speech=none`) the same companion runs on typed requests alone.
pub(crate) fn run(addons: &Path, options: &[String]) -> io::Result<()> {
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
    session::watch(addons)?;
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
    let agents = !options.iter().any(|option| option.strip_prefix("agent=") == Some(wow_companion_settings::AGENT_OFF));
    // the in-game "companion" mark: beats while the voice loop is up, and stops
    // when a restart hands over
    let ready = || voice::READY.load(Ordering::SeqCst) && !voice::SHUTDOWN.load(Ordering::SeqCst);
    heartbeat::start(addons, ready);
    if agents {
        crate::usage::start(ready);
    }
    // the same conversation as before a restart: it remembers what you were doing
    let mut main = agent::Session::resumed();
    if let Some(chosen) = options.iter().find_map(|option| option.strip_prefix("agent=")) {
        main.model = chosen.to_string();
    }
    if agents {
        let file = Settings::load();
        let choice = agent::engine::selection(&file, "main");
        println!("main agent: {} ({})", choice.cli, choice.model_or(&main.model).unwrap_or("default"));
        if !main.thinking.is_empty() {
            println!("thinking time: --model {}", main.thinking);
        }
    } else {
        println!("agents off: dictation only, everything said goes to the chat box");
    }
    main.setup = agent::setup(addons);
    let companion = Companion::new(addons, main);
    let mut owner = None;
    let take_over = || {
        owner = Some(lifecycle::hold()?);
        takeover::take_over(&companion, agents)?;
        lifecycle::watch(addons);
        let args = env::args().skip(1).collect();
        thread::Builder::new().name("restart".into()).spawn(move || watch_for_restart(args))?;
        Ok(())
    };
    voice::listen(options, take_over, |event| voice_events::on(&companion, agents, event))?;
    // a restart closed the voice loop; the restart thread starts the next copy and
    // exits this process, so do not let main return and end it first
    if voice::SHUTDOWN.load(Ordering::SeqCst) {
        loop {
            thread::park();
        }
    }
    Ok(())
}
