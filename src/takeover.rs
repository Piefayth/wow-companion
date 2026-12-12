//! Taking over, once this copy is the only companion (a restart's old copy has exited)
//! and before the pad is read: every line until the game has saved it, and every job's
//! state, are on disk and in the mailbox the game reads at load (src/ledger.rs); the runs
//! a companion left going are followed to their answers (src/runs.rs), the requests it
//! left queued are queued again, and the jobs it left with no run end, each with a line.
//! Then what serves the game starts.

use std::{io, path::Path, thread, time::Duration};

use wow_companion_voice as voice;

use crate::{
    backups,
    channel::{post, send, tend_bells},
    companion::Companion,
    crash, harvest, inbox,
    jobs::{self, Sender, COMPACT},
    ledger,
    lifecycle::InFlight,
    market,
    message::{Line, State},
    requests::{follow, watch_commands, watch_for_looks},
    runs, session, strip,
    typed,
};

pub(crate) fn take_over(companion: &Companion, agents: bool) -> io::Result<()> {
    let addons = companion.addons.clone();
    let left = runs::left();
    let (recovered, queued) = inbox::recover(
        &addons,
        agents,
        &left.iter().map(|run| run.job).collect::<Vec<_>>(),
        ledger::Outlet { rewrite: inbox::rewrite, post, numbered: crate::channel::numbered },
    ).map_err(|err| io::Error::new(err.kind(), format!("mailbox recovery failed, publication stopped: {err}")))?;
    crate::channel::start(&addons, |name, work| {
        thread::Builder::new().name(name.into()).spawn(work)
            .map(|_| ()).map_err(|err| io::Error::new(err.kind(), format!("starting {name}: {err}")))
    })?;
    if let Err(err) = ledger::apply_modules(&addons) {
        post(&addons, Line::new("", "error", &format!("Committed module files are still pending: {err}")));
    }
    {
        let addons = addons.clone();
        thread::Builder::new().name("recovery".into()).spawn(move || {
            for line in recovered {
                send_line_now(line);
            }
            crash::after_start(&addons);
        })?;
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
        if jobs::state(run.job) != Some(State::Running) || !jobs::set_pid(&run.slot, run.pid) {
            runs::finished(run.job);
            continue;
        }
        println!("following request {} [{}] where the last companion left it", run.job, voice::Slot::named(&run.slot));
        let (addons, session, took) = (addons.clone(), companion.session(&run.slot), took.clone());
        let in_flight = InFlight::start();
        following += 1;
        thread::Builder::new().name("run follower".into()).spawn(move || {
            let _in_flight = in_flight;
            let mut held = session.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
            let _ = took.send(());
            follow(&addons, &mut held, run.job, run);
        })?;
    }
    drop(took);
    for _ in 0..following {
        taken.recv_timeout(Duration::from_secs(10)).map_err(|err| io::Error::other(format!("starting run follower: {err}")))?;
    }
    for (job, slot, from, text) in queued {
        if jobs::state(job) != Some(State::Queued) {
            continue;
        }
        println!("queueing request {job} [{}] again where the last companion left it", voice::Slot::named(&slot));
        companion.begin(&slot, from, text, job)?;
    }
    // a save landed: what the game now holds, and copies of what it saved
    {
        let addons = addons.clone();
        thread::Builder::new().name("saves".into()).spawn(move || keep_saves(&addons))?;
    }
    // the main conversation's look, resumed after the reload it asked for
    if agents {
        let companion = companion.clone();
        thread::Builder::new().name("looks".into()).spawn(move || watch_for_looks(|job, text| {
            if let Err(err) = companion.begin("", Sender::Companion, text, job) {
                eprintln!("starting look {job}: {err}");
            }
        }))?;
    }
    // Cancel and Send now in the window, the request box and the settings
    // page: the game's commands, read off the data strip
    {
        let companion = companion.clone();
        thread::Builder::new().name("commands".into()).spawn(move || {
            let sessions = companion.clone();
            watch_commands(&companion.addons, move |slot| sessions.session(slot), |slot, from, text| {
                if let Err(err) = companion.typed(None, slot, from, text) { eprintln!("typed request: {err}"); }
            })
        })?;
    }
    // the bells of the sets no session uses, emptied (docs/proposals/reliable-channel.md)
    {
        let addons = addons.clone();
        thread::Builder::new().name("bells".into()).spawn(move || tend_bells(&addons))?;
    }
    // Compact an idle conversation before the player's next request.
    if agents {
        let companion = companion.clone();
        thread::Builder::new().name("compaction".into()).spawn(move || loop {
            thread::sleep(Duration::from_secs(60));
            for (slot, session) in companion.sessions() {
                // held: a request of its own is under way
                let due = session.try_lock().map(|session| session.idle_compaction_due()).unwrap_or(false);
                if due && !jobs::busy(&slot) {
                    if let Err(err) = companion.typed(None, &slot, Sender::Companion, COMPACT.to_string()) {
                        eprintln!("starting compaction: {err}");
                    }
                }
            }
        })?;
    }
    // other processes' asks to read the game (an agent's `strip --chat`)
    strip::serve_asks()?;
    if agents {
        let root = wow_companion_settings::made_dir()?.join("typed");
        let companion = companion.clone();
        thread::Builder::new().name("typed requests".into()).spawn(move || loop {
            if let Err(err) = typed::receive(&root, |id, slot, from, text| {
                companion.typed(Some(id), slot, from, text)
            }) {
                eprintln!("typed request: {err}");
            }
            thread::sleep(Duration::from_secs(2));
        })?;
    }
    Ok(())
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
        harvest::upload_pending();
        // Kept, never a wake (the player, 2026-12-09): a reload after a manual scan
        // woke Trade too often, on data older than Blizzard's hourly snapshot. Only
        // the snapshot (auctions.rs `wake`) wakes the scan_watch conversation.
        if let Some(ids) = market::keep(addons) {
            println!("  market: kept {}", ids.join(", "));
        }
    }
}

/// A line the ledger has numbered already (the ones it made at the start):
/// sent live if the game runs; it is in the mailbox either way.
fn send_line_now(line: Line) {
    if crate::game::running() {
        send(&line.msg(false));
    }
}
