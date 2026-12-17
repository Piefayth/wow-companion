//! The message channel to the game: the sender, the slots and the bells. What
//! is sent goes into the one inbox (src/inbox.rs), which every slot reads. One
//! sender thread takes everything pending into one write and one bell.

use std::{io, path::Path, sync::{atomic::{AtomicUsize, Ordering}, mpsc, Condvar, Mutex, MutexGuard, OnceLock}, time::{Duration, Instant}};
use crate::{context::ADDON, inbox::{self, Completion, Pending}, message::{self, Line, Msg, Out}, session::{self, Fact, Key}};
pub(crate) use crate::inbox::Delivery;
use wow_companion_voice as voice;
use wow_companion_settings::platform::transient;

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

impl Pending {
    fn reply(key: Option<Key>, reply: message::Reply) -> Self {
        let line = reply.line.msg();
        match reply.act {
            Some(act) => Self::Reply(key, line, act),
            None => Self::Event(key, line),
        }
    }

    fn progress_of(&self) -> Option<u64> {
        if let Self::Event(_, msg) = self { message::progress_job(msg)?.try_into().ok() } else { None }
    }
}

struct Summary {
    destination: Option<Key>,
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
    let destination = session::destination();
    let mut q = queue();
    if q.closed { return }
    let due = (!immediate).then(|| Instant::now() + Duration::from_secs(15));
    q.progress[conv as usize].update(Summary { destination, slot: slot.into(), lead, attempt, order, text, due });
    CHANNEL.moved.notify_one();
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
    /// The sender owns a batch outside the queue lock.
    delivering: bool,
    /// Drain admissions before releasing ownership.
    closed: bool,
    failure: Option<io::Error>,
}

/// The queue and what wakes its sender.
struct Channel {
    queue: Mutex<Queue>,
    moved: Condvar,
}

/// The process's one channel. Everything goes through its one sender thread,
/// which takes all that is waiting when it is free: one write and one bell per
/// batch, not per message.
static CHANNEL: Channel = Channel::new();

fn queue() -> MutexGuard<'static, Queue> {
    CHANNEL.queue()
}

fn enqueue(item: Pending) {
    CHANNEL.enqueue(item)
}

/// A conversation line: numbered and kept by the ledger (src/ledger.rs), then
/// queued. A line that cannot go out live (the game closed, the bells spent)
/// is in the inbox, which the game takes at its next load. With no ledger
/// there is no conversation (the agents are off): the line is a notice, which
/// the Link addon shows on its own.
pub(crate) fn post(_: &Path, line: Line) {
    enqueue(Pending::Event(session::destination(), number(line)));
}

fn number(line: Line) -> Msg {
    match crate::ledger::number(line) {
        Ok(line) => line.msg(),
        Err(line) => Msg::new("notice").text("text", &line.text),
    }
}

pub(crate) fn reply(reply: message::Reply) {
    enqueue(Pending::reply(session::destination(), reply));
}

pub(crate) fn numbered(line: Line) {
    numbered_to(session::destination(), line);
}

pub(crate) fn numbered_to(key: Option<Key>, line: Line) {
    enqueue(Pending::Event(key, line.msg()));
}

pub(crate) fn send(msg: &Msg) {
    enqueue(Pending::Event(session::destination(), msg.clone()));
}

static LAST: Mutex<u64> = Mutex::new(0);

/// The next revision for a held value, taken by its owner as it makes the value
/// (never by a carrier): numbers only grow, past every earlier one in this
/// process and, from `Courier::start`, past every one an earlier companion held.
pub(crate) fn revision() -> u64 {
    let mut last = LAST.lock().unwrap_or_else(|p| p.into_inner());
    *last += 1;
    *last
}

/// Hold `msg` as the game's `key` at its owner's revision `rev`: state, not an
/// event (the settings page's status, the usage footer, a conversation's
/// panel). The inbox keeps the highest revision and carries it at every load
/// and every slot (src/inbox.rs), so no caller tracks whether the game has it,
/// and a value made earlier never replaces one made later, whatever order they
/// travel in. `delivery` is the owner's word on whether a change wakes the
/// game now or rides the next write or load. Through the sender: off the
/// caller's thread, drained at a handover, kept while the game is closed.
pub(crate) fn hold(key: &str, msg: Msg, rev: u64, delivery: Delivery) {
    enqueue(Pending::Hold(key.to_string(), Some(msg), rev, delivery, None));
}

/// `hold`, then `then` on the sender once inbox.json keeps this hold: what
/// reaches the game another way (the panels' stream) after it, never before,
/// so a restarted owner numbering past what inbox.json holds numbers past it.
/// The step travels with its hold, through retries and supersession, and runs
/// even when the hold changed nothing.
pub(crate) fn hold_then(key: &str, msg: Msg, rev: u64, delivery: Delivery, then: impl FnOnce() + Send + 'static) {
    CHANNEL.hold_then(key, msg, rev, delivery, then)
}

/// `key` is no longer held: the game's next load has no value for it.
pub(crate) fn release(key: &str, delivery: Delivery) {
    enqueue(Pending::Hold(key.to_string(), None, revision(), delivery, None));
}

pub(crate) fn observe(fact: Fact) {
    enqueue(Pending::Observed(fact));
}

pub(crate) fn changed() {
    enqueue(Pending::Refresh);
}

/// Apply the held settings snapshot before its receipt, in one batch.
pub(crate) fn answer(key: &str, response: crate::wire::Response, current: impl FnOnce() -> (Msg, u64)) {
    let destination = session::destination();
    let status = matches!(response, crate::wire::Response::Changed(_)).then(current);
    let msg = response.receipt(key);
    let mut queue = queue();
    if queue.closed { return }
    if let Some((value, rev)) = status {
        queue.waiting.push(Pending::Hold("status".into(), Some(value), rev, Delivery::Wake, None));
    }
    queue.waiting.push(Pending::Event(destination, msg));
    CHANNEL.moved.notify_all();
}

/// Handover waits for the courier to drain.
static QUEUED: AtomicUsize = AtomicUsize::new(0);

pub(crate) struct Courier(OnceLock<mpsc::Sender<Out>>);
pub(crate) static COURIER: Courier = Courier(OnceLock::new());

impl Courier {
    pub(crate) fn start(&self, addons: &Path, writer: inbox::Writer, allow: fn(&Msg) -> bool,
                        spawn: impl Fn(&str, Box<dyn FnOnce() + Send>) -> io::Result<()>) -> io::Result<()> {
        // Seed revisions and publish as one startup. A failed sender spawn
        // drops the only input, so the courier exits too.
        let mut last = LAST.lock().unwrap_or_else(|p| p.into_inner());
        if self.0.get().is_some() { return Err(io::Error::other("the courier already started")) }
        let revision = writer.revision();
        let (out, waiting) = mpsc::channel();
        spawn("courier", Box::new(move || {
            for message in waiting {
                dispatch(message);
                QUEUED.fetch_sub(1, Ordering::SeqCst);
            }
        }))?;
        let destination = addons.to_path_buf();
        spawn("sender", Box::new(move || CHANNEL.sender(writer, allow, || inbox::Disk::new(&destination))))?;
        *last = (*last).max(revision);
        self.0.set(out).unwrap();
        Ok(())
    }

    /// The voice loop hands off before any process, save or ledger access.
    pub(crate) fn deliver(&self, message: Out) -> io::Result<()> {
        let mailbox = self.0.get().ok_or_else(|| io::Error::other("the courier has not started"))?;
        QUEUED.fetch_add(1, Ordering::SeqCst);
        mailbox.send(message).map_err(|_| {
            QUEUED.fetch_sub(1, Ordering::SeqCst);
            io::Error::other("the courier thread has stopped")
        })
    }
}

fn dispatch(message: Out) {
    let key = session::destination();
    let msg = match message {
        Out::Line(line) => number(line),
        Out::Now(msg) => msg,
        Out::Clip { job, slot, result } => {
            let state = if result.is_ok() { message::State::Answered } else { message::State::Failed };
            match crate::ledger::finish_clip(job, slot, state) {
                Ok(false) => return,
                Err(err) => Msg::new("notice").text("text", &format!("Cannot save speech: {err}")),
                Ok(true) => match result {
                    Ok(msg) => msg,
                    Err(why) if slot == voice::Slot::DICTATION.key() => Msg::new("notice").text("text", &why),
                    Err(why) => number(Line::new(slot, "error", &why).job(job)),
                },
            }
        }
    };
    enqueue(Pending::Event(key, msg));
}

/// Messages handed to the courier and not yet delivered.
pub(crate) fn queued() -> usize {
    QUEUED.load(Ordering::SeqCst)
}

/// Drain accepted work. A pending disk error stays visible until resolved.
pub(crate) fn close() -> io::Result<()> {
    CHANNEL.close()
}

impl Channel {
    const fn new() -> Self {
        let progress = [const { Cell { latest: None, retired: None } }; voice::Slot::COUNT];
        Self { queue: Mutex::new(Queue { progress, waiting: Vec::new(), delivering: false, closed: false, failure: None }), moved: Condvar::new() }
    }

    fn queue(&self) -> MutexGuard<'_, Queue> {
        self.queue.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    fn hold_then(&self, key: &str, msg: Msg, rev: u64, delivery: Delivery, then: impl FnOnce() + Send + 'static) {
        self.enqueue(Pending::Hold(key.to_string(), Some(msg), rev, delivery, Some(Box::new(then))));
    }

    fn enqueue(&self, item: Pending) {
        let mut queue = self.queue();
        if queue.closed { return }
        queue.waiting.push(item);
        self.moved.notify_all();
    }

    fn close(&self) -> io::Result<()> {
        let mut q = self.queue();
        q.closed = true;
        self.moved.notify_all();
        while q.delivering || !q.waiting.is_empty() {
            q = self.moved.wait(q).unwrap_or_else(|p| p.into_inner());
        }
        q.failure.take().map_or(Ok(()), Err)
    }

    /// The sender: each batch through `io`, made afresh for it.
    fn sender<I: inbox::Io>(&self, mut writer: inbox::Writer, allow: fn(&Msg) -> bool, mut io: impl FnMut() -> I) {
        self.enqueue(Pending::Refresh);
        loop {
            let (mut batch, due) = {
                let mut q = self.queue();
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
                        Some(d) => self.moved.wait_timeout(q, d - now).unwrap_or_else(|p| p.into_inner()).0,
                        None => self.moved.wait(q).unwrap_or_else(|p| p.into_inner()),
                    };
                }
            };
            // Never acquire the ledger under the queue lock. Only the sender pays for persistence.
            for s in due {
                match crate::ledger::reserve_progress(&s.slot, s.lead, s.attempt, s.order) {
                    Ok(true) => batch.push(Pending::Event(s.destination.clone(), s.message())),
                    Ok(false) => {}
                    Err(err) => eprintln!("cannot reserve progress: {err}"),
                }
            }
            let mut disk = io();
            let (pending, error) = deliver_batch(&mut writer, &mut disk, batch, allow);
            crate::ledger::mailbox_problem(error.as_ref().map(ToString::to_string));
            self.finish(pending, error, || disk.changed());
        }
    }

    fn finish(&self, mut pending: Vec<Pending>, error: Option<io::Error>, mut changed: impl FnMut() -> bool) {
        let mut q = self.queue();
        if let Some(error) = error {
            let retry = transient(&error).then(|| Instant::now() + session::RETRY);
            while !q.closed {
                // Fold earlier refreshes into the retry. Any refresh arriving
                // during the unlocked check must wake us for another check.
                let refresh = |p: &Pending| matches!(p, Pending::Refresh);
                if q.waiting.iter().any(refresh) {
                    q.waiting.retain(|p| !refresh(p));
                    if !pending.iter().any(refresh) { pending.push(Pending::Refresh); }
                }
                drop(q);
                let moved = changed();
                q = self.queue();
                if moved || q.closed { break }
                let wait = retry.map_or(session::RETRY, |at| at.saturating_duration_since(Instant::now()));
                if wait.is_zero() { break }
                let (guard, timeout) = self.moved.wait_timeout_while(q, wait, |q|
                    !q.closed && !q.waiting.iter().any(refresh)).unwrap_or_else(|p| p.into_inner());
                q = guard;
                if timeout.timed_out() && retry.is_some() { break }
            }
            if q.closed { q.failure = Some(error); } else { q.waiting.splice(..0, pending); }
        }
        q.delivering = false;
        self.moved.notify_all();
    }
}

/// The batch without what it supersedes, exactly: of the progress lines about
/// one request, only the newest stays. Order is kept.
fn supersede(batch: Vec<Pending>) -> Vec<Pending> {
    let mut newest: std::collections::HashMap<u64, usize> = std::collections::HashMap::new();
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

/// The batch delivered: once its commit has kept its holds, each hold's step
/// runs; before, the batch stays pending with its steps.
fn deliver_batch(writer: &mut inbox::Writer, io: &mut impl inbox::Io, items: Vec<Pending>, allow: fn(&Msg) -> bool)
    -> (Vec<Pending>, Option<io::Error>)
{
    let items = supersede(items);
    let completion = match writer.step(io, &items, allow) {
        Ok(completion) => completion,
        Err(err) => return (items, Some(err)),
    };
    for item in items {
        if let Pending::Hold(.., Some(then)) = item { then() }
    }
    match completion {
        Completion::Done => (Vec::new(), None),
        Completion::Repair(err) => (vec![Pending::Refresh], Some(err)),
    }
}

pub(crate) fn slot_name(slot: u32) -> String {
    format!("{ADDON}_S{slot:03}")
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::message::State;

    #[test]
    fn sender_rechecks_a_refresh_even_if_it_arrives_during_the_disk_check() {
        for kind in [io::ErrorKind::PermissionDenied, io::ErrorKind::WouldBlock] {
            let (checks, waiting) = session::before_watch(None, || None, || {
                let mut checks = 0;
                queue().delivering = true;
                CHANNEL.finish(vec![progress(1, "pending")], Some(kind.into()), || {
                    checks += 1;
                    if checks == 1 { changed(); }
                    checks == 2
                });
                let mut q = queue();
                assert!(!q.delivering);
                (checks, std::mem::take(&mut q.waiting))
            });
            assert_eq!(waiting[0].progress_of(), Some(1));
            assert!(matches!(waiting[1], Pending::Refresh));
            assert_eq!(checks, 2, "{kind:?}");
        }
    }

    #[test]
    fn a_refusal_cannot_select_a_timed_retry() {
        use io::ErrorKind::*;
        for kind in [InvalidData, InvalidInput, PermissionDenied, Other, NotFound] {
            assert!(!transient(&io::Error::from(kind)));
        }
        for kind in [Interrupted, TimedOut, WouldBlock] {
            assert!(transient(&io::Error::from(kind)));
        }
        #[cfg(windows)]
        for code in [32, 33] { assert!(transient(&io::Error::from_raw_os_error(code))); }
    }

    #[test]
    fn summaries_keep_the_first_deadline_and_latest_order_until_retirement() {
        let now = Instant::now();
        let summary = |n, due| Summary { destination: None, due, slot: "r1".into(), lead: 8, attempt: 2, order: (1, n), text: n.to_string() };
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
    fn duplicate_start_cannot_launch_another_sender() {
        let mailbox = Courier(OnceLock::new());
        let start = |spawn| mailbox.start(Path::new("."), inbox::Writer::default(), |_| true, spawn);
        start((|_, _| Ok(())) as fn(&str, Box<dyn FnOnce() + Send>) -> io::Result<()>).unwrap();
        assert!(start(|_, _| panic!("spawned a duplicate worker")).is_err());
    }

    #[test]
    fn admission_starts_only_on_the_courier_after_both_workers_start() {
        let mailbox = Courier(OnceLock::new());
        for failed in ["sender", "courier"] {
            let error = mailbox.start(Path::new("."), inbox::Writer::default(), |_| true, |name, _| {
                if name == failed { Err(io::Error::other(name.to_owned())) } else { Ok(()) }
            }).unwrap_err();
            assert_eq!(error.to_string(), failed);
            assert!(mailbox.deliver(Out::Now(Msg::new("test"))).is_err());
            assert_eq!(queued(), 0);
        }
        let (tell, reads) = mpsc::channel();
        let worker = std::cell::OnceCell::new();
        let id = session::before_watch(None, move || {
            tell.send(std::thread::current().id()).unwrap();
            None
        }, || {
            mailbox.start(Path::new("."), inbox::Writer::default(), |_| true, |name, work| {
                if name == "courier" { assert!(worker.set(work).is_ok()); }
                Ok(())
            }).unwrap();
            mailbox.deliver(Out::Now(crate::wire::job(2, "", State::Hearing, None, None))).unwrap();
            assert_eq!(queued(), 1);
            drop(mailbox);
            let courier = std::thread::spawn(worker.into_inner().unwrap());
            let id = courier.thread().id();
            courier.join().unwrap();
            assert_eq!(queued(), 0);
            assert!(matches!(queue().waiting.pop(), Some(Pending::Event(_, _))));
            id
        });
        assert_eq!(reads.into_iter().collect::<Vec<_>>(), [id]);
    }

    fn progress(job: u64, text: &str) -> Pending {
        Pending::Event(None, Msg::new("progress").int("job", job).text("text", text))
    }

    #[test]
    fn a_batch_keeps_only_the_newest_progress_per_request_and_everything_else() {
        let batch = vec![
            progress(1, "reading a"),
            Pending::Event(None, crate::ledger::Book::default().number(Line::new("l1", "you", "hi").job(2)).msg()),
            progress(2, "thinking"),
            progress(1, "reading b"),
            progress(2, "writing"),
            Pending::Event(None, crate::wire::job(3, "", State::Hearing, None, None)),
        ];
        let kept: Vec<String> = supersede(batch).iter().map(|item| match item { Pending::Event(_, m) => m.lua(), _ => unreachable!() }).collect();
        assert_eq!(kept.len(), 4, "{kept:#?}");
        assert!(kept[0].contains("who = \"you\""), "a line stays, in its place: {kept:#?}");
        assert!(kept[1].contains("reading b"), "job 1's newest only: {kept:#?}");
        assert!(kept[2].contains("writing"), "job 2's newest only: {kept:#?}");
        assert!(kept[3].contains("hearing"));
        assert!(!kept.iter().any(|lua| lua.contains("reading a") || lua.contains("\"thinking\", job = 2")));
    }
}

#[cfg(test)]
#[path = "channel_harness.rs"]
mod harness;
