//! Taking over, once this copy is the only companion (a restart's old copy has exited)
//! and before the pad is read: every line until the game has saved it, and every job's
//! state, are on disk and in the mailbox the game reads at load (src/ledger.rs); the runs
//! a companion left going are followed to their answers (src/runs.rs), the requests it
//! left queued are queued again, and the jobs it left with no run end, each with a line.
//! Then what serves the game starts.

use std::{io, path::Path, thread, time::Duration};

use crate::{
    backups,
    channel::{post, send, tend_bells},
    companion::Companion,
    crash, harvest, inbox,
    jobs::{Sender, COMPACT},
    ledger::{self, Submission},
    market,
    message::Line,
    requests::{watch_commands, watch_for_looks},
    runs, session, strip,
    typed,
};

pub(crate) fn take_over(companion: &Companion, agents: bool) -> io::Result<()> {
    let addons = companion.addons.clone();
    let left = runs::inventory(&wow_companion_settings::made_dir()?)?;
    let (recovered, queued) = inbox::recover(
        &addons,
        agents,
        &left.iter().filter_map(runs::Run::request).collect::<Vec<_>>(),
        ledger::Outlet { retire: crate::channel::retire, rewrite: inbox::rewrite, post, numbered: crate::channel::numbered },
    ).map_err(|err| io::Error::new(err.kind(), format!("mailbox recovery failed, publication stopped: {err}")))?;
    if agents {
        if let Err(err) = crate::stream::start(&addons) { eprintln!("stream unavailable: {err}"); }
    }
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
    if agents {
        runs::reconcile(left)?;
        for slot in queued { companion.begin(&slot)?; }
    }
    // a save landed: what the game now holds, and copies of what it saved
    {
        let addons = addons.clone();
        thread::Builder::new().name("saves".into()).spawn(move || keep_saves(&addons))?;
    }
    // the main conversation's look, resumed after the reload it asked for
    if agents {
        let companion = companion.clone();
        thread::Builder::new().name("looks".into()).spawn(move || watch_for_looks(|job| {
            if let Err(err) = companion.begin("") {
                eprintln!("starting look {job}: {err}");
            }
        }))?;
    }
    // Cancel and Send now in the window, the request box and the settings
    // page: the game's existing command uplink (streaming downlink is strip-free)
    {
        let companion = companion.clone();
        thread::Builder::new().name("commands".into()).spawn(move || {
            watch_commands(|slot| companion.begin(slot), |key, slot, text| {
                companion.submit(Submission::Claim(key), slot, Sender::Player, text)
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
                if due && !ledger::busy(&slot) {
                    if let Err(err) = companion.submit(Submission::Automatic, &slot, Sender::Companion, COMPACT) {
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
                companion.submit(Submission::Claim(id), slot, from, &text).map(|_| ())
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
    let mut market = market::Index::new();
    let mut began = None;
    for session in session::subscribe() {
        let Some(owner) = &session.account else { continue };
        let account = &owner.account;
        let save = (account.clone(), session.began, session.loads);
        if began.as_ref() == Some(&save) { continue }
        if let Err(err) = ledger::bind(&session) {
            eprintln!("save ignored: {err}");
            continue;
        }
        began = Some(save);
        ledger::confirm(addons, owner);
        for note in backups::snapshot(owner) {
            println!("  {note}");
            if note.starts_with("Your companion") {
                let _ = post(addons, Line::new("", "error", &note));
            }
        }
        match harvest::keep(account) {
            Ok(0) => {}
            Ok(n) => println!("  harvest: copied {n} chunk{}", if n == 1 { "" } else { "s" }),
            Err(err) => eprintln!("  harvest: {err}"),
        }
        harvest::upload_pending();
        // Kept, never a wake (the player, 2026-12-09): a reload after a manual scan
        // woke Trade too often, on data older than Blizzard's hourly snapshot. Only
        // the snapshot (auctions.rs `wake`) wakes the scan_watch conversation.
        match market::keep(account, &mut market) {
            Ok(ids) if !ids.is_empty() => println!("  market: kept {}", ids.join(", ")),
            Err(err) => eprintln!("  market: {err}"),
            _ => {}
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
