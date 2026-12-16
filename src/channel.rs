//! The message channel to the game: the sender, the slots and the bells. What
//! is sent goes into the one inbox (src/inbox.rs), which every slot reads. One
//! sender thread takes everything pending into one write and one bell.

use std::{io, path::Path, sync::{atomic::{AtomicUsize, Ordering}, mpsc, Mutex}, thread, time::{Duration, Instant}};
use crate::{bells::{bell_name, empty_rung, SETS, SLOTS}, context::{ADDON, LINK}, game};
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
    Progress(Summary),
    /// State (`hold`): a key's value with its owner's revision; the inbox keeps
    /// the highest.
    Hold(String, Msg, u64),
    /// A held key gone (`release`).
    Retire(String),
}

impl Pending {
    fn msg(&self) -> Msg {
        match self {
            Pending::Line(line) => line.msg(true),
            Pending::Now(msg) | Pending::Hold(_, msg, _) => msg.clone(),
            Pending::Progress(s) => s.message(),
            Pending::Retire(key) => Msg::new("retire").text("key", key),
        }
    }

    /// A message the game applies as it arrives: not a held value, not the opening.
    fn event(&self) -> bool {
        !matches!(self, Pending::Hold(..) | Pending::Retire(_))
    }

    fn progress_of(&self) -> Option<u64> {
        if let Pending::Progress(s) = self { Some(s.lead) } else { None }
    }
}

struct Summary {
    due: Option<Instant>,
    slot: String,
    lead: u64,
    attempt: u32,
    order: (u32, u32),
    text: String,
}

impl Summary {
    fn message(&self) -> Msg {
        Msg::new("progress").text("slot", &self.slot).int("job", self.lead)
            .launch(self.lead, self.attempt).int("round", self.order.0)
            .int("revision", self.order.1).text("text", &self.text)
    }
}

#[derive(Default)]
struct Cell {
    latest: Option<Summary>,
    retired: Option<(u64, u32)>,
}

impl Cell {
    fn accepts(&self, s: &Summary) -> bool {
        self.retired.is_none_or(|key| (s.lead, s.attempt) > key)
    }

    fn update(&mut self, mut new: Summary) {
        if !self.accepts(&new) { return }
        if let Some(old) = &self.latest {
            if old.due.is_none() { return }
            new.due = new.due.min(old.due);
        }
        self.latest = Some(new);
    }
}

pub(crate) fn progress(slot: &str, lead: u64, attempt: u32, order: (u32, u32), text: String, immediate: bool) {
    let Some(conv) = crate::stream::conversation(slot) else { return };
    let mut q = queue();
    if q.closed { return }
    let due = (!immediate).then(|| Instant::now() + Duration::from_secs(15));
    q.progress[conv as usize].update(Summary { slot: slot.into(), lead, attempt, order, text, due });
    MOVED.notify_one();
}

/// Called by the ledger on the committed transition, before any terminal post.
pub(crate) fn retire(slot: &str, lead: u64, attempt: u32) {
    let Some(conv) = crate::stream::conversation(slot) else { return };
    crate::stream::retire(conv, lead, attempt);
    let mut q = queue();
    let cell = &mut q.progress[conv as usize];
    cell.retired = Some((lead, attempt));
    cell.latest = None;
    q.waiting.retain(|p| p.progress_of() != Some(lead));
}

struct Queue {
    progress: [Cell; voice::Slot::COUNT],
    waiting: Vec<Pending>,
    /// A batch is being delivered (taken off `waiting`, its bell not yet silent).
    delivering: bool,
    /// This copy is leaving (run::wind_down): it sends nothing more, since
    /// the companion taking over may already be sending.
    closed: bool,
}

static QUEUE: Mutex<Queue> = Mutex::new(Queue { progress: [const { Cell { latest: None, retired: None } }; voice::Slot::COUNT], waiting: Vec::new(), delivering: false, closed: false });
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

/// The next revision for a held value, taken by its owner as it makes the value
/// (never by a carrier): numbers only grow, past every earlier one in this
/// process and past the clock, so a restarted companion's values are newer.
pub(crate) fn revision() -> u64 {
    static LAST: Mutex<u64> = Mutex::new(0);
    let mut last = LAST.lock().unwrap_or_else(|p| p.into_inner());
    let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or_default();
    *last = (*last + 1).max(now);
    *last
}

/// Hold `msg` as the game's `key` at its owner's revision `rev`: state, not an
/// event (the settings page's status, the usage footer). The inbox keeps the
/// highest revision and carries it at every load and every slot
/// (src/inbox.rs), so no caller tracks whether the game has it, and a value
/// made earlier never replaces one made later, whatever order they travel in.
/// Through the sender: off the caller's thread, drained at a handover, kept
/// while the game is closed.
pub(crate) fn hold(key: &str, msg: Msg, rev: u64) {
    enqueue(Pending::Hold(key.to_string(), msg, rev));
}

/// `key` is no longer held: the game's next load has no value for it.
pub(crate) fn release(key: &str) {
    enqueue(Pending::Retire(key.to_string()));
}

/// The answer to one of the game's commands, after the state it depends on:
/// the held values first, in the same batch, so the game applies them before
/// the answer and the two never disagree.
pub(crate) fn answer(msg: Msg, state: Vec<(&str, Msg, u64)>) {
    let mut queue = queue();
    if queue.closed { return }
    for (key, value, rev) in state {
        queue.waiting.push(Pending::Hold(key.to_string(), value, rev));
    }
    queue.waiting.push(Pending::Now(msg));
    MOVED.notify_all();
}

/// Messages handed to the courier and not yet sent: an exit waits for none
/// (run::idle).
static COURIER: AtomicUsize = AtomicUsize::new(0);
/// The courier's mailbox, published only after all delivery workers start.
static MAILBOX: Mutex<Option<mpsc::Sender<Out>>> = Mutex::new(None);

/// The courier: one thread delivering, in order, what the voice loop and the request
/// threads hand it (`deliver`). The voice loop never sends anything itself: a send waits
/// for any other send, and for a bell file the game may hold, and the voice loop is
/// what reads the pad, so a send from it would freeze the buttons and the cues.
pub(crate) fn start(addons: &Path, allow: fn(&Msg) -> bool, spawn: impl Fn(&str, Box<dyn FnOnce() + Send>) -> io::Result<()>) -> io::Result<()> {
    let destination = addons.to_path_buf();
    spawn("sender", Box::new(move || sender(&destination, allow)))?;
    let (out, waiting) = mpsc::channel::<Out>();
    let addons = addons.to_path_buf();
    spawn("courier", Box::new(move || {
        for message in waiting {
            match message {
                Out::Line(line) => post(&addons, line),
                Out::Now(msg) => send(&msg),
                Out::Dictation { job, words } => {
                    let slot = voice::Slot::DICTATION.key();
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
    MOVED.notify_all();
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

fn sender(addons: &Path, allow: fn(&Msg) -> bool) {
    let mut refused_since: Option<Instant> = None;
    loop {
        let (mut batch, due) = {
            let mut q = queue();
            loop {
                let now = Instant::now();
                let deadline = q.progress.iter().filter_map(|c| c.latest.as_ref().map(|s| s.due.unwrap_or(now))).min();
                if !q.waiting.is_empty() || deadline.is_some_and(|d| d <= now) {
                    q.delivering = true;
                    let due = q.progress.iter_mut().filter_map(|cell|
                        cell.latest.take_if(|s| s.due.is_none_or(|d| d <= now))).collect::<Vec<_>>();
                    break (std::mem::take(&mut q.waiting), due);
                }
                if q.closed { return }
                q = match deadline {
                    Some(d) => MOVED.wait_timeout(q, d - now).unwrap_or_else(|p| p.into_inner()).0,
                    None => MOVED.wait(q).unwrap_or_else(|p| p.into_inner()),
                };
            }
        };
        // Never acquire the ledger under the queue lock. Only the sender pays for persistence.
        for s in due {
            match crate::ledger::reserve_progress(&s.slot, s.lead, s.attempt, s.order) {
                Ok(true) => batch.push(Pending::Progress(s)),
                Ok(false) => {}
                Err(err) => eprintln!("cannot reserve progress: {err}"),
            }
        }
        let since = *refused_since.get_or_insert_with(Instant::now);
        match deliver_batch(&mut Live { addons }, batch, since.elapsed() < RETRY_FOR, allow) {
            Some(mut again) => {
                let mut queue = queue();
                // A launch can end while the sender is outside the lock.
                again.retain(|item| match item {
                    Pending::Progress(s) => crate::stream::conversation(&s.slot)
                        .is_some_and(|i| queue.progress[i as usize].accepts(s)),
                    _ => true,
                });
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
    let mut newest: std::collections::HashMap<u64, usize> = std::collections::HashMap::new();
    let mut held: std::collections::HashMap<String, (usize, u64)> = std::collections::HashMap::new();
    for (at, item) in batch.iter().enumerate() {
        if let Some(job) = item.progress_of() {
            newest.insert(job, at);
        }
        // the highest revision of each key, wherever it sits in the batch
        if let Pending::Hold(key, _, rev) = item
            && held.get(key).is_none_or(|&(_, best)| *rev > best) {
            held.insert(key.clone(), (at, *rev));
        }
    }
    batch
        .into_iter()
        .enumerate()
        .filter(|(at, item)| item.progress_of().is_none_or(|job| newest.get(&job) == Some(at)))
        .filter(|(at, item)| match item { Pending::Hold(key, ..) => held.get(key).map(|&(i, _)| i) == Some(*at), _ => true })
        .map(|(_, item)| item)
        .collect()
}

/// The inbox's part of a batch: its events, its held values, its opening.
fn inbox_batch(batch: &[Pending], quiet: bool) -> crate::inbox::Batch {
    crate::inbox::Batch {
        messages: batch.iter().filter(|item| item.event()).map(Pending::msg).collect(),
        holds: batch.iter().filter_map(|item| match item { Pending::Hold(key, msg, rev) => Some((key.clone(), msg.clone(), *rev)), _ => None }).collect(),
        retire: batch.iter().filter_map(|item| match item { Pending::Retire(key) => Some(key.clone()), _ => None }).collect(),
        quiet,
    }
}

/// What could not go out: a line is in the mailbox already; the changes a
/// reply carried run only as it arrives live, so an error line says they did
/// not, and they never run later.
fn set_aside(io: &mut impl Io, items: Vec<Pending>, why: &str) {
    if let Err(err) = io.rewrite() { eprintln!("mailbox: {err}"); }
    for item in items {
        match item {
            Pending::Line(line) => {
                println!("  line {} of [{}] waits in the mailbox for the next load ({why})", line.n, wow_companion_voice::Slot::named(&line.slot));
                if line.steps.is_some() {
                    io.withheld(&line.slot, line.n, &format!("did not run because {why}"));
                }
            }
            Pending::Hold(..) | Pending::Retire(_) => {}
            item => println!("  not sent ({why}): {}", item.msg().lua().chars().take(120).collect::<String>()),
        }
    }
}

/// What delivering a batch touches outside the channel: whether the game runs,
/// the inbox (src/inbox.rs) and the ledger's note of an action that did not
/// run. `Live` is the companion's; the channel harness gives its own world, so
/// `deliver_batch` runs as the same code in both.
pub(crate) trait Io {
    fn game_running(&mut self) -> bool;
    /// The writes of this UI session so far (`inbox::sent`).
    fn sent(&mut self) -> Option<u32>;
    fn send(&mut self, batch: &crate::inbox::Batch, allow: fn(&Msg) -> bool) -> Result<Option<u32>, crate::inbox::Refused>;
    /// The inbox rewritten with the ledger's lines and jobs (`inbox::rewrite`).
    fn rewrite(&mut self) -> io::Result<()>;
    /// The ledger told that a line's action did not run (`ledger::withheld`).
    fn withheld(&mut self, slot: &str, n: u64, why: &str);
    fn note(&mut self, kind: &str, text: &str);
}

/// The companion's `Io`: this PC's game, inbox and ledger.
struct Live<'a> {
    addons: &'a Path,
}

impl Io for Live<'_> {
    fn game_running(&mut self) -> bool { game::running() }
    fn sent(&mut self) -> Option<u32> { crate::inbox::sent(self.addons) }
    fn send(&mut self, batch: &crate::inbox::Batch, allow: fn(&Msg) -> bool) -> Result<Option<u32>, crate::inbox::Refused> {
        crate::inbox::send(self.addons, batch, allow)
    }
    fn rewrite(&mut self) -> io::Result<()> { crate::inbox::rewrite(self.addons, crate::ledger::running_mail) }
    fn withheld(&mut self, slot: &str, n: u64, why: &str) { crate::ledger::withheld(self.addons, slot, n, why) }
    fn note(&mut self, kind: &str, text: &str) { crate::audit::note(kind, "", text) }
}

/// Deliver `batch`, or set it aside; handed back to be tried again when the game
/// cannot take it now (`inbox::Refused::Later`) and `retry` allows (the code
/// review 2026-12-04, 1.6: a reply's steps were dropped at the reload its look
/// asked for).
fn deliver_batch(io: &mut impl Io, batch: Vec<Pending>, retry: bool, allow: fn(&Msg) -> bool) -> Option<Vec<Pending>> {
    let mut batch = supersede(batch);
    if batch.is_empty() { return None }
    if !io.game_running() {
        // the held values wait for the game's next load, tried again while a
        // moment's refusal lasts; the rest is set aside
        let (state, rest): (Vec<Pending>, Vec<Pending>) = batch.into_iter().partition(|item| matches!(item, Pending::Hold(..) | Pending::Retire(_)));
        if !rest.is_empty() {
            set_aside(io, rest, "the game is closed");
        }
        if state.is_empty() { return None }
        return match io.send(&inbox_batch(&state, true), allow) {
            Err(crate::inbox::Refused::Later(err)) if retry => {
                println!("  held values not kept yet ({err}): tried again");
                Some(state)
            }
            Err(err) => {
                eprintln!("  held values not kept: {err}");
                None
            }
            Ok(_) => None,
        };
    }
    // the last bells are for replies: what a request is doing can go unsaid
    if io.sent().is_some_and(|sent| sent + PROGRESS_STOP >= SLOTS) {
        batch.retain(|item| item.progress_of().is_none());
    }
    if batch.is_empty() {
        return None;
    }
    // every message of the batch in order: the game applies each as if it came alone
    let parts = inbox_batch(&batch, false);
    // a message as the logs say it: its start (a dev_load's files are megabytes)
    let said: Vec<String> = parts.messages.iter().map(|msg| msg.lua().chars().take(200).collect()).collect();
    for msg in &said {
        io.note("send", msg);
    }
    voice::mark("send has the channel");
    match io.send(&parts, allow) {
        Ok(Some(n)) => {
            let held: Vec<&str> = parts.holds.iter().map(|(key, ..)| key.as_str()).collect();
            println!("sent as write {n}: {}{}", said.join(", "), if held.is_empty() { String::new() } else { format!(" (holding {})", held.join(", ")) });
            voice::mark(&format!("bell rung, write {n}"));
            None
        }
        Ok(None) => None,
        Err(crate::inbox::Refused::Later(err)) if retry => {
            println!("  not sent yet ({err}): tried again");
            Some(batch)
        }
        Err(err) => {
            set_aside(io, batch, &err.to_string());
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
    fn summaries_keep_the_first_deadline_and_latest_order_until_retirement() {
        let now = Instant::now();
        let summary = |n, due| Summary { due, slot: "r1".into(), lead: 8, attempt: 2, order: (1, n), text: n.to_string() };
        let mut cell = Cell::default();
        for n in 1..100 {
            cell.update(summary(n, Some(now + Duration::from_secs(14 + n as u64))));
        }
        let latest = cell.latest.as_ref().unwrap();
        assert_eq!(latest.due, Some(now + Duration::from_secs(15)));
        assert_eq!(latest.message().int_of("revision"), Some(99));
        assert_eq!(latest.message().int_of("attempt"), Some(2));
        cell.update(summary(100, None));
        cell.update(summary(101, Some(now)));
        assert_eq!(cell.latest.take().unwrap().order, (1, 100));
        cell.retired = Some((8, 2));
        cell.update(summary(101, Some(now)));
        assert!(cell.latest.is_none());
        let mut retry = summary(100, None);
        assert!(!cell.accepts(&retry));
        retry.attempt += 1;
        assert!(cell.accepts(&retry));
    }

    #[test]
    fn failed_worker_start_never_opens_delivery() {
        for failed in ["sender", "courier"] {
            let error = start(Path::new("."), |_| true, |name, _| {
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
        Pending::Progress(Summary { slot: "l1".into(), lead: job, attempt: 1, order: (0, 1), text: text.into(), due: None })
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

#[cfg(test)]
#[path = "channel_harness.rs"]
mod harness;
