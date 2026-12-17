//! Taking over, once this copy is the only companion (a restart's old copy has exited)
//! and before the pad is read: every line until the game has saved it, and every job's
//! state, are on disk and in the mailbox the game reads at load (src/ledger.rs); the runs
//! a companion left going are followed to their answers (src/runs.rs), the requests it
//! left queued are queued again, and the jobs it left with no run end, each with a line.
//! Then what serves the game starts.

use std::{io, path::Path, thread, time::Duration};

use crate::{
    backups,
    channel::{post, send},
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

/// Recheck launch ownership even when a disk failure delayed admission.
fn authorized(msg: &crate::message::Msg) -> bool {
    if let Some(job) = crate::message::progress_job(msg) {
        return msg.slot().and_then(ledger::leader).is_some_and(|(lead, attempt)|
            job == i128::from(lead) && msg.int_of("attempt") == Some(attempt.into()));
    }
    strip::authorized(msg)
}

pub(crate) fn take_over(companion: &Companion, agents: bool) -> io::Result<()> {
    crate::audit::open()?;
    let addons = companion.addons.clone();
    let left = runs::inventory(&wow_companion_settings::made_dir()?)?;
    let inbox::Opened { lines: recovered, queued, writer, upgraded } = inbox::recover(
        &addons,
        agents,
        &left.iter().filter_map(runs::Run::request).collect::<Vec<_>>(),
        ledger::Outlet { retire: crate::channel::retire, changed: crate::channel::changed, post, numbered: crate::channel::numbered_to },
    ).map_err(|err| io::Error::new(err.kind(), format!("mailbox recovery failed, publication stopped: {err}")))?;
    if upgraded { crate::restart::forget_request()?; }
    if agents {
        if let Err(err) = crate::stream::start(&addons) { eprintln!("stream unavailable: {err}"); }
    }
    // essential: a channel thread that died would leave nothing reaching the
    // game and a handover waiting on it forever
    crate::channel::COURIER.start(&addons, writer, authorized, crash::essential)?;
    if !agents { crate::channel::release("usage", crate::channel::Delivery::Wake); }
    // after the stream and the sender, the two carriers it feeds
    if agents && let Err(err) = crate::turn::draft::watch() {
        post(&addons, Line::new("", "error", &format!("Panels will not reach the game: {err}")));
    }
    if let Err(err) = ledger::apply_modules(&addons) {
        post(&addons, Line::new("", "error", &format!("Committed module files are still pending: {err}")));
    }
    {
        let addons = addons.clone();
        thread::Builder::new().name("recovery".into()).spawn(move || {
            for line in recovered {
                send(&line.msg());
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
                companion.submit(Submission::Claim(id), slot, from, &text)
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
            Ok(Some(copied)) => {
                let n = copied.new;
                if n > 0 { println!("  harvest: copied {n} chunk{}", if n == 1 { "" } else { "s" }) }
                match copied.message() {
                    Ok(msg) => crate::channel::hold("harvest", msg, crate::channel::revision(), crate::channel::Delivery::Wake),
                    Err(err) => eprintln!("  harvest: {err}"),
                }
            }
            Ok(None) => {}
            Err(err) => eprintln!("  harvest: {err}"),
        }
        harvest::upload_pending();
        match market::keep(account, &mut market) {
            Ok(ids) if !ids.is_empty() => println!("  market: kept {}", ids.join(", ")),
            Err(err) => eprintln!("  market: {err}"),
            _ => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use std::{env, fs, path::PathBuf, process::Command, sync::atomic::Ordering, thread, time::{Duration, Instant}};
    use wow_companion_voice as voice;

    /// Runs test `name` of this binary in a process of its own, ended within
    /// `deadline`: its exit code.
    fn alone(name: &str, marker: &PathBuf, deadline: Duration) -> Option<i32> {
        let mut child = Command::new(env::current_exe().unwrap())
            .args(["--exact", name, "--ignored", "--nocapture"])
            .env("WC_TEST_MARKER", marker)
            .spawn().unwrap();
        let since = Instant::now();
        loop {
            if let Some(status) = child.try_wait().unwrap() { return status.code() }
            if since.elapsed() > deadline {
                let _ = child.kill();
                let _ = child.wait();
                panic!("{name} still ran after {deadline:?}: the process went on without its thread");
            }
            thread::sleep(Duration::from_millis(50));
        }
    }

    /// A channel thread that panics ends the process (`crash::LOST`), so nothing
    /// waits on a sender that is gone, and the voice loop closes its mic first;
    /// the next start finds no clean exit and resumes.
    #[test]
    fn a_panic_on_a_channel_thread_closes_the_mic_and_ends_the_process() {
        let marker = env::temp_dir().join(format!("wc-mic-closed-{}", std::process::id()));
        let _ = fs::remove_file(&marker);
        let code = alone("takeover::tests::channel_thread_that_panics", &marker, Duration::from_secs(30));
        let closed = marker.exists();
        let _ = fs::remove_file(&marker);
        assert_eq!(code, Some(crate::crash::LOST));
        assert!(closed, "the process ended with the voice loop's mic open");
    }

    #[test]
    #[ignore]
    fn channel_thread_that_panics() {
        let marker = PathBuf::from(env::var_os("WC_TEST_MARKER").unwrap());
        voice::listen(&[], |_| crate::crash::essential("sender", Box::new(|| {
            while !voice::READY.load(Ordering::SeqCst) { thread::sleep(Duration::from_millis(10)) }
            panic!("a broken step")
        })), move |event| {
            if matches!(&event, voice::Event::Log(text) if text == voice::CLOSED) { fs::write(&marker, "")?; }
            Ok(())
        }).unwrap();
        // only the sender's end ends this: a sender lost without it would hang here
        loop { thread::park() }
    }
}
