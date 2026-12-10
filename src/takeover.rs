//! Taking over, once this copy is the only companion (a restart's old copy has exited)
//! and before the pad is read: every line until the game has saved it, and every job's
//! state, are on disk and in the mailbox the game reads at load (src/ledger.rs); the runs
//! a companion left going are followed to their answers (src/runs.rs), the requests it
//! left queued are queued again, and the jobs it left with no run end, each with a line.
//! Then what serves the game starts.

use std::{fs, path::Path, thread, time::Duration};

use wow_companion_voice as voice;

use crate::{
    backups,
    channel::{post, send, tend_bells},
    companion::Companion,
    crash, harvest, inbox,
    jobs::{self, Sender, COMPACT},
    ledger,
    lifecycle::{self, InFlight},
    market,
    message::{Line, State},
    requests::{follow, look_after_reload, watch_commands, watch_for_looks},
    runs, session, strip,
    typed::{typed_dir, typed_request},
};

pub(crate) fn take_over(companion: &Companion, agents: bool) {
    let addons = companion.addons.clone();
    lifecycle::wait_until_alone();
    let left = runs::left();
    let queued = runs::queued();
    let recovered = ledger::open(
        &addons,
        agents,
        &left.iter().map(|run| run.job).collect::<Vec<_>>(),
        &queued.iter().map(|(job, ..)| *job).collect::<Vec<_>>(),
        &inbox::issued(),
        ledger::Outlet { rewrite: inbox::rewrite, post, numbered: crate::channel::numbered },
    );
    if let Err(err) = ledger::apply_modules(&addons) {
        post(&addons, Line::new("", "error", &format!("Committed module files are still pending: {err}")));
    }
    {
        let addons = addons.clone();
        thread::spawn(move || {
            for line in recovered {
                send_line_now(&addons, line);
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
        if jobs::state(run.job) != Some(State::Running) || !jobs::set_pid(&run.slot, run.pid) {
            runs::finished(run.job);
            continue;
        }
        println!("following request {} [{}] where the last companion left it", run.job, voice::Slot::named(&run.slot));
        let (addons, session, took) = (addons.clone(), companion.session(&run.slot), took.clone());
        let in_flight = InFlight::start();
        following += 1;
        thread::spawn(move || {
            let _in_flight = in_flight;
            let slot = run.slot.clone();
            let mut held = session.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
            let _ = took.send(());
            if follow(&addons, &mut held, run.job, run) && slot.is_empty() {
                look_after_reload();
            }
        });
    }
    for _ in 0..following {
        let _ = taken.recv();
    }
    for (job, slot, from, text) in queued {
        if jobs::state(job) != Some(State::Queued) {
            runs::finished(job);
            continue;
        }
        println!("queueing request {job} [{}] again where the last companion left it", voice::Slot::named(&slot));
        jobs::requeue(job, from, &text);
        companion.begin(&slot, from, text, job, true);
    }
    // a save landed: what the game now holds, and copies of what it saved
    {
        let addons = addons.clone();
        thread::spawn(move || keep_saves(&addons));
    }
    // the main conversation's look, resumed after the reload it asked for
    {
        let companion = companion.clone();
        thread::spawn(move || watch_for_looks(|slot: &str, from: Sender, text: String| companion.typed(slot, from, text)));
    }
    // Cancel and Send now in the window, the request box and the settings
    // page: the game's commands, read off the data strip
    {
        let companion = companion.clone();
        thread::spawn(move || {
            let sessions = companion.clone();
            watch_commands(&companion.addons, move |slot: &str| sessions.session(slot), |slot: &str, from: Sender, text: String| companion.typed(slot, from, text))
        });
    }
    // the bells of the sets no session uses, emptied (docs/proposals/reliable-channel.md)
    {
        let addons = addons.clone();
        thread::spawn(move || tend_bells(&addons));
    }
    // an idle conversation compacts now, not inside the player's next request
    {
        let companion = companion.clone();
        thread::spawn(move || loop {
            thread::sleep(Duration::from_secs(60));
            for (slot, session) in companion.sessions() {
                // held: a request of its own is under way
                let due = session.try_lock().map(|session| session.idle_compaction_due()).unwrap_or(false);
                if due && !jobs::busy(&slot) {
                    companion.typed(&slot, Sender::Companion, COMPACT.to_string());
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
        let companion = companion.clone();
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
                companion.typed(&slot, from, text);
            }
        });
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
fn send_line_now(addons: &Path, line: Line) {
    if crate::game::running() {
        send(addons, &line.msg(false));
    }
}
