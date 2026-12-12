//! The message channel to the game: the sender, the slots and the bells. What
//! is sent goes into the one inbox (src/inbox.rs), which every slot reads. One
//! sender thread takes everything pending into one write and one bell.

use std::{io, path::Path, sync::{atomic::{AtomicUsize, Ordering}, mpsc, Mutex}, thread, time::Duration};
use crate::{bells::{bell_name, empty_rung, SETS, SLOTS}, context::{ADDON, LINK}, game, message::progress_job};
use wow_companion_voice as voice;
use crate::message::{Line, Msg, Out};

/// Progress lines stop this many bells before the session's last: those are
/// for replies.
pub(crate) const PROGRESS_STOP: u32 = 14;
/// A slot's .toc. Each slot is its own group in a category of its own, so the
/// AddOns list folds all of them under one collapsible line (Blizzard_AddOnList:
/// only categories collapse, and the game remembers which; a group's children
/// always show). Slot.xml loads the inbox.
pub(crate) fn slot_toc(slot: u32) -> String {
    format!(
        "## Interface: 16001\n## Title: WoW Companion message slot\n## LoadOnDemand: 1\n## Group: {}\n## Category: WoW Companion: message slots\n\nSlot.xml\n",
        slot_name(slot)
    )
}
/// Every slot loads the one inbox, outside its folder (a path from the game's
/// root is taken inside the slot's folder and fails).
pub(crate) const SLOT_XML: &str =
    "<Ui xmlns=\"http://www.blizzard.com/wow/ui/\">\n\t<Script file=\"..\\WowCompanion_Mailbox\\Mail.lua\"></Script>\n</Ui>\n";

/// What waits for the next write, in the order it was posted: lines (numbered
/// and kept by the ledger first) and messages about now.
enum Pending {
    Line(Line),
    Now(Msg),
}

impl Pending {
    fn msg(&self) -> Msg {
        match self {
            Pending::Line(line) => line.msg(true),
            Pending::Now(msg) => msg.clone(),
        }
    }

    fn progress_of(&self) -> Option<i128> {
        match self {
            Pending::Now(msg) => progress_job(msg),
            Pending::Line(_) => None,
        }
    }
}

struct Queue {
    waiting: Vec<Pending>,
    /// A batch is being delivered (taken off `waiting`, its bell not yet silent).
    delivering: bool,
    /// This copy is leaving (lifecycle::wind_down): it sends nothing more, since
    /// the companion taking over may already be sending.
    closed: bool,
}

static QUEUE: Mutex<Queue> = Mutex::new(Queue { waiting: Vec::new(), delivering: false, closed: false });
static MOVED: std::sync::Condvar = std::sync::Condvar::new();

fn queue() -> std::sync::MutexGuard<'static, Queue> {
    QUEUE.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

/// Everything goes through one sender thread (one per process), which takes
/// all that is waiting when it is free: one write and one bell per batch, not
/// per message.
fn enqueue(item: Pending) {
    let mut queue = queue();
    if queue.closed {
        println!("  not sent (this companion is leaving): {}", item.msg().lua().chars().take(120).collect::<String>());
        return;
    }
    queue.waiting.push(item);
    MOVED.notify_all();
}

/// A conversation line: numbered and kept by the ledger (src/ledger.rs), then
/// queued. A line that cannot go out live (the game closed, the bells spent)
/// is in the inbox, which the game takes at its next load. With no ledger
/// there is no conversation (the agents are off): the line is a notice, which
/// the Link addon shows on its own.
pub(crate) fn post(addons: &Path, line: Line) {
    match crate::ledger::number(addons, line) {
        Ok(line) => numbered(line),
        Err(line) => enqueue(Pending::Now(Msg::new("notice").text("text", &line.text))),
    }
}

/// Enqueue a line whose transcript is already committed.
pub(crate) fn numbered(line: Line) {
    enqueue(Pending::Line(line));
}

/// A message about now (progress, a stop's answer, steps of chat): lost when
/// the game is closed, since nothing would read it.
pub(crate) fn send(msg: &Msg) {
    enqueue(Pending::Now(msg.clone()));
}

/// Messages handed to the courier and not yet sent: an exit waits for none
/// (lifecycle::idle).
static COURIER: AtomicUsize = AtomicUsize::new(0);
/// The courier's mailbox, published only after all delivery workers start.
static MAILBOX: Mutex<Option<mpsc::Sender<Out>>> = Mutex::new(None);

/// The courier: one thread delivering, in order, what the voice loop and the request
/// threads hand it (`deliver`). The voice loop never sends anything itself: a send waits
/// for any other send, and for a bell file the game may hold, and the voice loop is
/// what reads the pad, so a send from it would freeze the buttons and the cues.
pub(crate) fn start(addons: &Path, spawn: impl Fn(&str, Box<dyn FnOnce() + Send>) -> io::Result<()>) -> io::Result<()> {
    let destination = addons.to_path_buf();
    spawn("sender", Box::new(move || sender(&destination)))?;
    let (out, waiting) = mpsc::channel::<Out>();
    let addons = addons.to_path_buf();
    spawn("courier", Box::new(move || {
        for message in waiting {
            match message {
                Out::Line(line) => post(&addons, line),
                Out::Now(msg) => send(&msg),
                Out::Dictation { job, words } => {
                    let slot = voice::Slot::Dictation.key();
                    match crate::ledger::dictate(job) {
                        Ok(true) => send(&crate::message::dictated(&words).int("job", job).text("slot", slot).text("state", "answered")),
                        Ok(false) => {}
                        Err(err) => send(&Msg::new("notice").int("job", job).text("slot", slot).text("state", "failed")
                            .text("text", &format!("Dictation was withheld because its job could not be saved ({err})."))),
                    }
                }
            }
            COURIER.fetch_sub(1, Ordering::SeqCst);
        }
    }))?;
    *MAILBOX.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(out);
    Ok(())
}

/// `message` handed to the courier, counted until it is delivered.
pub(crate) fn deliver(message: Out) -> io::Result<()> {
    let mailbox = MAILBOX.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).clone();
    let mailbox = mailbox.ok_or_else(|| io::Error::other("the courier has not started"))?;
    COURIER.fetch_add(1, Ordering::SeqCst);
    mailbox.send(message).map_err(|_| {
        COURIER.fetch_sub(1, Ordering::SeqCst);
        io::Error::other("the courier thread has stopped")
    })
}

/// Messages handed to the courier and not yet delivered.
pub(crate) fn queued() -> usize {
    COURIER.load(Ordering::SeqCst)
}

/// Stop accepting work and give the sender its retry window to drain.
pub(crate) fn close() -> io::Result<()> {
    let mut queue = queue();
    queue.closed = true;
    let (_guard, timeout) = MOVED.wait_timeout_while(queue, RETRY_FOR + Duration::from_secs(5),
        |queue| !queue.waiting.is_empty() || queue.delivering).unwrap_or_else(|p| p.into_inner());
    if timeout.timed_out() {
        return Err(io::Error::new(io::ErrorKind::TimedOut, "sender failed to drain before shutdown"));
    }
    Ok(())
}

/// How long a batch the game cannot take *now* is tried again before it is set
/// aside: a reload's save is written in well under this; a save that stays
/// unreadable longer is no moment's, and a process leaving must not wait on it.
const RETRY_FOR: Duration = Duration::from_secs(60);

fn sender(addons: &Path) {
    let mut refused_since: Option<std::time::Instant> = None;
    loop {
        let batch = {
            let mut queue = queue();
            while queue.waiting.is_empty() {
                queue = MOVED.wait(queue).unwrap_or_else(|poisoned| poisoned.into_inner());
            }
            queue.delivering = true;
            std::mem::take(&mut queue.waiting)
        };
        let since = *refused_since.get_or_insert_with(std::time::Instant::now);
        match deliver_batch(addons, batch, since.elapsed() < RETRY_FOR) {
            // tried again, first, with whatever was posted meanwhile behind it
            Some(again) => {
                let mut queue = queue();
                let newer = std::mem::take(&mut queue.waiting);
                queue.waiting = again;
                queue.waiting.extend(newer);
                queue.delivering = false;
                drop(queue);
                thread::sleep(Duration::from_millis(250));
            }
            None => {
                refused_since = None;
                queue().delivering = false;
            }
        }
        MOVED.notify_all();
    }
}

/// The batch without what it supersedes, exactly: of the progress lines about
/// one request, only the newest stays. Order is kept.
fn supersede(batch: Vec<Pending>) -> Vec<Pending> {
    let mut newest: std::collections::HashMap<i128, usize> = std::collections::HashMap::new();
    for (at, item) in batch.iter().enumerate() {
        if let Some(job) = item.progress_of() {
            newest.insert(job, at);
        }
    }
    batch
        .into_iter()
        .enumerate()
        .filter(|(at, item)| item.progress_of().is_none_or(|job| newest.get(&job) == Some(at)))
        .map(|(_, item)| item)
        .collect()
}

/// What could not go out: a line is in the mailbox already; the changes a
/// reply carried run only as it arrives live, so an error line says they did
/// not, and they never run later.
fn set_aside(addons: &Path, items: Vec<Pending>, why: &str) {
    if let Err(err) = crate::inbox::rewrite(addons, crate::ledger::running_mail) { eprintln!("mailbox: {err}"); }
    for item in items {
        match item {
            Pending::Line(line) => {
                println!("  line {} of [{}] waits in the mailbox for the next load ({why})", line.n, wow_companion_voice::Slot::named(&line.slot));
                if line.steps.is_some() {
                    crate::ledger::withheld(addons, &line.slot, line.n, &format!("did not run because {why}"));
                }
            }
            Pending::Now(msg) => println!("  not sent ({why}): {}", msg.lua().chars().take(120).collect::<String>()),
        }
    }
}

/// Deliver `batch`, or set it aside; handed back to be tried again when the game
/// cannot take it now (`inbox::Refused::Later`) and `retry` allows (the code
/// review 2026-12-04, 1.6: a reply's steps were dropped at the reload its look
/// asked for).
fn deliver_batch(addons: &Path, batch: Vec<Pending>, retry: bool) -> Option<Vec<Pending>> {
    let mut batch = supersede(batch);
    if !game::running() {
        set_aside(addons, batch, "the game is closed");
        return None;
    }
    // the last bells are for replies: what a request is doing can go unsaid
    if crate::inbox::sent(addons).is_some_and(|sent| sent + PROGRESS_STOP >= SLOTS) {
        batch.retain(|item| item.progress_of().is_none());
    }
    if batch.is_empty() {
        return None;
    }
    // every message of the batch in order: the game applies each as if it came alone
    let messages: Vec<Msg> = batch.iter().map(Pending::msg).collect();
    // a message as the logs say it: its start (a dev_load's files are megabytes)
    let said: Vec<String> = messages.iter().map(|msg| msg.lua().chars().take(200).collect()).collect();
    for msg in &said {
        crate::audit::note("send", "", msg);
    }
    voice::mark("send has the channel");
    match crate::inbox::send(addons, &messages) {
        Ok(n) => {
            println!("sent as write {n}: {}", said.join(", "));
            voice::mark(&format!("bell rung, write {n}"));
            None
        }
        Err(crate::inbox::Refused::Later(err)) if retry => {
            println!("  not sent yet ({err}): tried again");
            Some(batch)
        }
        Err(err) => {
            set_aside(addons, batch, &err.to_string());
            None
        }
    }
}

pub(crate) fn slot_name(slot: u32) -> String {
    format!("{ADDON}_S{slot:03}")
}

/// Empty the rung bells of every set but `keep` (none while the game is closed):
/// nothing polls those, so nothing holds them.
fn empty_idle_sets(signals: &Path, keep: Option<u64>) -> io::Result<()> {
    for set in (0..SETS).filter(|set| Some(*set) != keep) {
        empty_rung(signals, (1..=SLOTS).map(|n| bell_name(set, n)), "idle set")?;
    }
    Ok(())
}

/// For the running companion: at every new session (a reload, the game closing
/// or starting, the companion starting) the inbox becomes that session's
/// (`inbox::settle`) and the sets the game is not using are emptied, each tried
/// again until it has worked.
pub(crate) fn tend_bells(addons: &Path) {
    let signals = addons.join(LINK).join("Signals");
    let sessions = crate::session::subscribe();
    let mut want: Option<crate::session::Session> = None;
    let mut tended: Option<crate::session::Session> = None;
    loop {
        let wait = if want != tended { Duration::from_millis(250) } else { Duration::from_secs(3600) };
        match sessions.recv_timeout(wait) {
            Ok(session) => want = Some(session),
            Err(std::sync::mpsc::RecvTimeoutError::Timeout) => {}
            Err(std::sync::mpsc::RecvTimeoutError::Disconnected) => return,
        }
        if let Some(session) = want.clone().filter(|session| tended.as_ref() != Some(session)) {
            let done = crate::inbox::settle(addons, &session)
                .map_err(|err| format!("the inbox: {err}"))
                .and_then(|()| empty_idle_sets(&signals, session.game.map(|_| session.set())).map_err(|err| format!("slot bells: {err}")));
            match done {
                Ok(()) => tended = Some(session),
                Err(err) => println!("{err}"),
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{bells, message::State};
    use std::fs;

    #[test]
    fn failed_worker_start_never_opens_delivery() {
        for failed in ["sender", "courier"] {
            let error = start(Path::new("."), |name, _| {
                if name == failed { Err(io::Error::other(name.to_owned())) } else { Ok(()) }
            }).unwrap_err();
            assert_eq!(error.to_string(), failed);
            assert!(deliver(Out::Now(Msg::new("test"))).is_err());
            assert_eq!(queued(), 0);
        }
    }

    #[test]
    fn only_the_idle_sets_bells_are_emptied() {
        let signals = std::env::temp_dir().join(format!("wc-bells-{}", std::process::id()));
        fs::create_dir_all(&signals).unwrap();
        let rung = |set, n| signals.join(bell_name(set, n));
        for set in 0..SETS {
            fs::write(rung(set, 7), bells::bell()).unwrap();
        }
        empty_idle_sets(&signals, Some(1)).unwrap();
        let size = |set| fs::metadata(rung(set, 7)).unwrap().len();
        assert_eq!((size(0), size(2)), (0, 0));
        assert!(size(1) > 0, "the running session's ring stays");
        // the game closed: every set
        empty_idle_sets(&signals, None).unwrap();
        assert_eq!(size(1), 0);
        fs::remove_dir_all(&signals).unwrap();
    }

    fn progress(job: u64, text: &str) -> Pending {
        Pending::Now(Msg::new("progress").text("text", text).int("job", job))
    }

    #[test]
    fn a_batch_keeps_only_the_newest_progress_per_request_and_everything_else() {
        let batch = vec![
            progress(1, "reading a"),
            Pending::Line(Line::new("l1", "you", "hi").job(2, State::Running)),
            progress(2, "thinking"),
            progress(1, "reading b"),
            Pending::Now(Msg::new("progress").flag("started", true).text("text", "thinking").int("job", 3)),
            Pending::Now(Msg::new("progress").flag("started", true).text("text", "thinking").int("job", 3)),
            progress(2, "writing"),
            Pending::Now(Msg::new("stopped").text("slot", "")),
        ];
        let kept: Vec<String> = supersede(batch).iter().map(|item| item.msg().lua()).collect();
        assert_eq!(kept.len(), 6, "{kept:#?}");
        assert!(kept[0].contains("who = \"you\""), "a line stays, in its place: {kept:#?}");
        assert!(kept[1].contains("reading b"), "job 1's newest only: {kept:#?}");
        assert!(kept[2].contains("started = true") && kept[3].contains("started = true"), "a started one is never superseded");
        assert!(kept[4].contains("writing"), "job 2's newest only: {kept:#?}");
        assert!(kept[5].contains("stopped"));
        assert!(!kept.iter().any(|lua| lua.contains("reading a") || lua.contains("\"thinking\", job = 2")));
    }
}
