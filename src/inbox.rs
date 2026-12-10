//! The inbox (docs/proposals/reliable-channel.md): one file, the mailbox's
//! `Mail.lua`, which the game reads at every load and every slot reads during a
//! session (each slot's Slot.xml names it).
//!
//! It holds all the game may not have applied: every batch sent this session as
//! a numbered write, steps included, and every conversation line the game has
//! not saved and every request's state (the ledger, src/ledger.rs). A write
//! keeps its number for the session but not what the game will never read
//! again (`Writes::add`): a message a newer one outdates (a progress line, the
//! last dev_load), one past its due, and every message up to an ask the game
//! has answered, since it answers only as it applies that write. So a write's
//! size burdens the slot loads only until the game has it (a dev_load's 31.8 MB
//! stayed for the session, every slot load 65-70 ms, 2026-12-10).
//!
//! It is replaced whole (written beside, renamed over) at every send and every
//! change of the ledger, so the
//! game never opens half of it and never finds it empty: an empty Lua file is a
//! Lua error in game, which opens its error window. A send then rings bell n of
//! the session's set.
//!
//! The game asks the bell after the last write it applied; a ring loads its next
//! slot, which reads the inbox and applies every write newer than that. A false
//! ring (the game reads an empty bell as playing at a busy moment) finds none
//! newer: a slot spent, nothing lost.
//!
//! The session's writes are kept in `inbox.json` in the companion's folder, so a
//! companion that takes over goes on numbering where the last one stopped.
//!
//! The writes are one game process's. A game killed or crashed saves nothing, so
//! its relaunch loads with the same count and the same session number: the game
//! would take a dead process's writes as its own and run them again (its Lua,
//! its presses), then wait for bells past them (2026-12-05: a relaunched game
//! re-ran writes 1-15 at its load, and the new companion's 1-15 went unheard).
//! So at every new session, as the session watcher sees it (`settle`), the inbox
//! keeps no other session's messages, only a dead process's count when the next
//! session has its number.

use std::{fs, io, path::{Path, PathBuf}, sync::{atomic::Ordering, Mutex}, time::{SystemTime, UNIX_EPOCH}};
use crate::{bells::{self, SLOTS}, context::LINK};
use wow_companion_voice as voice;
use crate::message::{self, Msg};
use crate::session::Session;
use serde_json::{json, Value};

/// The mailbox addon's folder in AddOns; the inbox is its `Mail.lua`.
pub(crate) const MAILBOX: &str = "WowCompanion_Mailbox";

pub(crate) fn path(addons: &Path) -> PathBuf {
    addons.join(MAILBOX).join("Mail.lua")
}

/// Sends and ledger changes write the inbox one at a time. Taken before the
/// ledger's lock, never while holding it.
static WRITING: Mutex<()> = Mutex::new(());

/// One message of a write, as the inbox keeps it.
#[derive(Clone, Debug, PartialEq)]
struct Kept {
    /// What a newer message outdates it by (`message::outdated_by`).
    outdated_by: Option<String>,
    /// Unix seconds past which the game runs none of it (a `dev_load`'s `due`).
    due: Option<u64>,
    lua: String,
}

/// This session's writes; pure, so its rules are tested without files.
#[derive(Clone, Debug, Default, PartialEq)]
struct Writes {
    /// The session they are for (`Session::key`).
    session: String,
    /// The live actions issued in these writes; receipts never enter replayable mail.
    actions: std::collections::BTreeSet<(String, u64)>,
    /// Its number, which the game checks (`Session::number`).
    number: u64,
    /// Write n is `writes[n - 1]`.
    writes: Vec<Vec<Kept>>,
    /// The asks still unanswered (`Msg::answer`): the read each is answered
    /// under, and the write it rode in.
    asks: std::collections::BTreeMap<String, u32>,
}

impl Writes {
    /// The writes for `key`, numbered `number`, from those kept: the same
    /// session's as they are; another's with its number (the game relaunched
    /// after a crash, or closed: the next process loads with that number) its
    /// count with every message dropped, so the game runs none again and goes on
    /// from there; else none.
    fn for_session(kept: Option<Writes>, key: &str, number: u64) -> Writes {
        match kept {
            Some(writes) if writes.session == key => writes,
            Some(writes) if writes.number == number => {
                Writes { session: key.to_string(), number, writes: vec![Vec::new(); writes.writes.len()], ..Writes::default() }
            }
            _ => Writes { session: key.to_string(), number, ..Writes::default() },
        }
    }

    /// Add a batch as the next write, at unix second `now`, and return its
    /// number. What the game will never read again leaves the earlier writes
    /// first, so no later slot load reads it:
    /// - every message a newer one outdates (a progress line its request's, a
    ///   dev_load the last dev_load: `message::outdated_by`);
    /// - every write up to an ask's, once the PC has read the game's answer to
    ///   it (`message::read_of`): the game draws that answer only as it runs the
    ///   ask, so it has applied that write and every one before;
    /// - every message past its due, which the game would not run.
    fn add(&mut self, messages: &[Msg], now: u64) -> u32 {
        for key in messages.iter().filter_map(message::outdated_by) {
            for write in &mut self.writes {
                write.retain(|kept| kept.outdated_by.as_ref() != Some(&key));
            }
        }
        for id in messages.iter().filter_map(message::read_of) {
            if let Some(applied) = self.asks.remove(id) {
                self.writes.iter_mut().take(applied as usize).for_each(Vec::clear);
                self.asks.retain(|_, n| *n > applied);
            }
        }
        for write in &mut self.writes {
            write.retain(|kept| kept.due.is_none_or(|due| due >= now));
        }
        let n = self.writes.len() as u32 + 1;
        self.asks.extend(messages.iter().filter_map(|msg| Some((msg.answer()?.to_string(), n))));
        self.actions.extend(messages.iter().filter_map(Msg::action_receipt));
        self.writes.push(
            messages
                .iter()
                .map(|msg| Kept { outdated_by: message::outdated_by(msg), due: message::due(msg), lua: msg.lua() })
                .collect(),
        );
        n
    }

    /// The whole file: the session, its last write and every write (a write
    /// left with nothing still says its number), then the ledger's `lines` and
    /// `jobs`.
    fn lua(&self, lines: &[Msg], jobs: &[Msg]) -> String {
        let list = |items: Vec<String>| if items.is_empty() { "{ }".to_string() } else { format!("{{ {} }}", items.join(", ")) };
        let writes: Vec<String> = self
            .writes
            .iter()
            .enumerate()
            .map(|(at, write)| format!("{{ n = {}, messages = {} }}", at + 1, list(write.iter().map(|kept| kept.lua.clone()).collect())))
            .collect();
        let written = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis()).unwrap_or_default();
        format!(
            "-- Written by the companion (src/inbox.rs) at every send and every change of\n\
             -- the ledger: this session's writes, every conversation line the game has\n\
             -- not saved yet, and every request's state. Do not edit.\n\
             WowCompanion_Mail = {{ written = {written}, session = {}, bell = {}, writes = {}, lines = {}, jobs = {} }}\n",
            self.number,
            self.writes.len(),
            list(writes),
            list(lines.iter().map(Msg::lua).collect()),
            list(jobs.iter().map(Msg::lua).collect()),
        )
    }

    fn receipts<'a>(&'a self, session: &'a Session) -> impl Iterator<Item = (&'a (String, u64), Option<&'static str>)> {
        self.actions.iter().map(|id| {
            let missing = self.number != session.loads || !session.actions.contains(id);
            (id, missing.then_some("expired without a saved receipt"))
        })
    }

    fn to_json(&self) -> Value {
        json!({
            "session": self.session,
            "number": self.number,
            "actions": self.actions,
            "asks": self.asks,
            "writes": self.writes.iter().map(|write| write.iter().map(|kept| json!([kept.outdated_by, kept.lua, kept.due])).collect::<Vec<_>>()).collect::<Vec<_>>(),
        })
    }

    fn from_json(value: &Value) -> Option<Writes> {
        let writes = value["writes"]
            .as_array()?
            .iter()
            .map(|write| {
                write
                    .as_array()?
                    .iter()
                    .map(|message| Some(Kept { outdated_by: message[0].as_str().map(str::to_string), lua: message[1].as_str()?.to_string(), due: message[2].as_u64() }))
                    .collect()
            })
            .collect::<Option<Vec<_>>>()?;
        let actions = value.get("actions").map(|v| serde_json::from_value(v.clone())).transpose().ok()?.unwrap_or_default();
        let asks = value.get("asks").map(|v| serde_json::from_value(v.clone())).transpose().ok()?.unwrap_or_default();
        Some(Writes {
            actions,
            asks,
            session: value["session"].as_str()?.to_string(),
            number: value["number"].as_u64()?,
            writes,
        })
    }
}

fn state() -> io::Result<PathBuf> {
    Ok(wow_companion_settings::made_dir()?.join("inbox.json"))
}

/// The writes kept on disk, whichever session they are for.
fn kept() -> Option<Writes> {
    let bytes = fs::read(state().ok()?).ok()?;
    Writes::from_json(&serde_json::from_slice::<Value>(&bytes).ok()?)
}

pub(crate) fn issued() -> std::collections::BTreeSet<(String, u64)> {
    kept().map(|writes| writes.actions).unwrap_or_default()
}

fn keep(writes: &Writes) -> io::Result<()> {
    replace(&state()?, &serde_json::to_vec(&writes.to_json()).map_err(io::Error::other)?)
}

/// Why a send did not go out: `Later` is a moment's (the game writing its save
/// at a reload, the inbox held by the game's read), and the batch is sent again;
/// `Never` is not (the bells spent, the mailbox missing), and it is set aside.
#[derive(Debug)]
pub(crate) enum Refused {
    Later(io::Error),
    Never(io::Error),
}

impl std::fmt::Display for Refused {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Refused::Later(err) | Refused::Never(err) => err.fmt(f),
        }
    }
}

/// Send `messages` as the session's next write and ring its bell; returns its
/// number. Every bell up to it is rung after, so one that could not be rung at
/// its own send rings with the next and the game, asking it, goes on.
pub(crate) fn send(addons: &Path, messages: &[Msg]) -> Result<u32, Refused> {
    let _one = WRITING.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let session = Session::now(addons).map_err(Refused::Later)?;
    if !path(addons).parent().is_some_and(Path::is_dir) {
        return Err(Refused::Never(io::Error::other(format!("the {MAILBOX} addon is not installed (`wow-companion install`)"))));
    }
    let signals = addons.join(LINK).join("Signals");
    let set = session.set();
    let mut writes = settled(addons, &session).map_err(Refused::Later)?;
    if writes.writes.len() as u32 >= SLOTS {
        // nothing can reach the game to say so; the pad can
        voice::ALERT.store(true, Ordering::SeqCst);
        return Err(Refused::Never(io::Error::other(format!("all {SLOTS} bells of this UI session are rung: `send reload`, or Reload in game"))));
    }
    let before = writes.clone();
    let n = writes.add(messages, SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or_default());
    let (lines, jobs) = crate::ledger::running_mail();
    keep(&writes).map_err(Refused::Later)?;
    // the inbox never got this write: neither has the record of it
    if let Err(err) = publish(addons, &writes, &lines, &jobs) {
        return Err(match keep(&before) {
            Ok(()) => Refused::Later(err),
            Err(undo) => Refused::Never(io::Error::other(format!("{err}; and inbox.json could not be put back: {undo}"))),
        });
    }
    for bell in 1..=n {
        let path = signals.join(bells::bell_name(set, bell));
        if bell == n || fs::metadata(&path).is_ok_and(|meta| meta.len() == 0) {
            if let Err(err) = bells::ring(&path) {
                // the write is in the inbox: it is read at the next ring
                println!("  {err}: it rings with the next send");
                crate::audit::note("bell", "", &format!("could not ring {}: {err}", bells::bell_name(set, bell)));
            }
        }
    }
    crate::audit::note("bell", "", &format!("ring {} (write {n})", bells::bell_name(set, n)));
    Ok(n)
}

/// The inbox made `session`'s (`Writes::for_session`), written at once when that
/// changed it: before the game loads, so it never reads a dead process's writes.
/// A new session's set starts empty: a ring left there by a send across a reload
/// would be heard as a write. Holds the inbox; returns the writes.
fn settled(addons: &Path, session: &Session) -> io::Result<Writes> {
    let kept = kept();
    if kept.as_ref().is_some_and(|writes| writes.session == session.key()) {
        return Ok(kept.expect("checked above"));
    }
    if let Some(old) = &kept {
        crate::ledger::outcomes(old.receipts(session))?;
    }
    let writes = Writes::for_session(kept, &session.key(), session.number());
    let signals = addons.join(LINK).join("Signals");
    bells::empty_rung(&signals, (1..=SLOTS).map(|n| bells::bell_name(session.set(), n)), "left rung at the session's start")?;
    // published first: a failure leaves the kept writes another session's, and
    // the next call does it all again
    let (lines, jobs) = crate::ledger::running_mail();
    publish(addons, &writes, &lines, &jobs)?;
    keep(&writes)?;
    Ok(writes)
}

/// For the session watcher: the inbox is `session`'s from its start (`settled`).
pub(crate) fn settle(addons: &Path, session: &Session) -> io::Result<()> {
    let _one = WRITING.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    settled(addons, session).map(|_| ())
}

/// The ledger changed: the inbox rewritten with its lines and jobs (`mail`,
/// asked once this holds the inbox, so a send between cannot be undone by an
/// older ledger) and this session's writes as they stand; no bell (the game
/// reads it at its next ring or load).
pub(crate) fn rewrite(addons: &Path, mail: impl FnOnce() -> (Vec<Msg>, Vec<Msg>)) -> io::Result<()> {
    let _one = WRITING.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let (lines, jobs) = mail();
    publish(addons, &kept().unwrap_or_default(), &lines, &jobs)
}

/// How many writes this UI session has had; None while the game's save does
/// not read.
pub(crate) fn sent(addons: &Path) -> Option<u32> {
    let session = Session::now(addons).ok()?;
    Some(kept().filter(|writes| writes.session == session.key()).map_or(0, |writes| writes.writes.len() as u32))
}

fn publish(addons: &Path, writes: &Writes, lines: &[Msg], jobs: &[Msg]) -> io::Result<()> {
    let at = path(addons);
    if !at.parent().is_some_and(Path::is_dir) {
        return Err(io::Error::other(format!("the {MAILBOX} addon is not installed (`wow-companion install`)")));
    }
    replace(&at, writes.lua(lines, jobs).as_bytes())
}

/// Written beside and renamed over, retried while the game's read is in the way.
fn replace(path: &Path, bytes: &[u8]) -> io::Result<()> {
    let part = path.with_extension("part");
    fs::write(&part, bytes)?;
    bells::patiently(path, "replace", || fs::rename(&part, path))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::env;

    fn progress(job: u64, text: &str) -> Msg {
        Msg::new("progress").text("text", text).int("job", job)
    }

    /// The file without its `written` time.
    fn body(writes: &Writes, lines: &[Msg], jobs: &[Msg]) -> String {
        let lua = writes.lua(lines, jobs);
        let start = lua.find("session = ").unwrap();
        lua[start..].to_string()
    }

    #[test]
    fn writes_are_numbered_and_a_progress_line_leaves_the_earlier_writes() {
        let mut writes = Writes { session: "7|1".into(), number: 8, ..Writes::default() };
        assert_eq!(writes.add(&[progress(1, "reading"), Msg::new("heard").int("job", 2)], 0), 1);
        assert_eq!(writes.add(&[Msg::new("progress").flag("started", true).int("job", 1)], 0), 2);
        assert_eq!(writes.add(&[progress(1, "writing")], 0), 3);
        assert_eq!(
            body(&writes, &[], &[]),
            "session = 8, bell = 3, writes = { \
             { n = 1, messages = { { kind = \"heard\", job = 2 } } }, \
             { n = 2, messages = { { kind = \"progress\", started = true, job = 1 } } }, \
             { n = 3, messages = { { kind = \"progress\", text = \"writing\", job = 1 } } } }, lines = { }, jobs = { } }\n"
        );
        // a write left with nothing still says its number, so a gap is a loss
        writes.add(&[progress(1, "done")], 0);
        assert!(writes.lua(&[], &[]).contains("{ n = 3, messages = { } }"));
    }

    #[test]
    fn a_dev_load_leaves_the_last_dev_load_alone_of_the_earlier_writes() {
        let mut writes = Writes { session: "7|1".into(), number: 8, ..Writes::default() };
        let load = |text: &str| crate::message::dev_load(&[("WowCompanion/Style.lua".into(), text.into())], "1", 9);
        writes.add(&[load("preview"), Msg::new("heard").int("job", 2)], 0);
        writes.add(&[load("installed")], 0);
        let lua = writes.lua(&[], &[]);
        assert!(!lua.contains("preview") && lua.contains("installed") && lua.contains("heard"), "{lua}");
        // kept as it was across a companion taking over
        assert_eq!(Writes::from_json(&writes.to_json()), Some(writes));
    }

    /// An ask's dev_load, as src/strip.rs sends one: answered under `id`, due at `due`.
    fn ask_load(id: &str, bytes: usize, due: u64) -> Msg {
        crate::message::dev_load(&[("WowCompanion/Style.lua".into(), "x".repeat(bytes))], id, due).answered_under(id)
    }

    #[test]
    fn a_dev_load_leaves_the_inbox_once_the_game_answers_and_the_inbox_is_back_to_its_size() {
        let ordinary = |writes: &mut Writes| {
            writes.add(&[Msg::new("heard").int("job", 2)], 0);
            writes.add(&[progress(1, "reading")], 0);
        };
        let mut writes = Writes { session: "7|1".into(), number: 8, ..Writes::default() };
        ordinary(&mut writes);
        let baseline = writes.lua(&[], &[]).len();
        assert_eq!(writes.add(&[ask_load("42", 1 << 20, 9)], 0), 3);
        // until the game answers, it waits for the game's slot like any write
        writes.add(&[Msg::new("stopped")], 0);
        assert!(writes.lua(&[], &[]).len() > baseline + (1 << 20));
        let unanswered = writes.clone();
        // another strip read (a command's nonce) is no answer to it
        writes.add(&[crate::message::read("17969287765925")], 0);
        assert_eq!(writes.writes[..4], unanswered.writes[..]);
        // the PC read the game's answer: the game has applied writes 1-3
        assert_eq!(writes.add(&[crate::message::read("42")], 0), 6);
        assert!(writes.asks.is_empty());
        assert_eq!(
            body(&writes, &[], &[]),
            "session = 8, bell = 6, writes = { { n = 1, messages = { } }, { n = 2, messages = { } }, { n = 3, messages = { } }, \
             { n = 4, messages = { { kind = \"stopped\" } } }, \
             { n = 5, messages = { { kind = \"read\", key = \"17969287765925\" } } }, \
             { n = 6, messages = { { kind = \"read\", key = \"42\" } } } }, lines = { }, jobs = { } }\n"
        );
        assert!(writes.lua(&[], &[]).len() < baseline + 300, "the inbox is back to its size, give or take three numbered writes");
    }

    #[test]
    fn ordinary_messages_are_written_exactly_as_before_and_an_answer_keeps_what_came_after_its_ask() {
        let sequence = [
            vec![Msg::new("heard").int("job", 2)],
            vec![crate::message::Line::new("l1", "claude", "Done").msg(true).msg("andThen", Msg::new("press"))],
            vec![Msg::new("lua").text("code", "x()").int("job", 2)],
        ];
        let mut plain = Writes { session: "7|1".into(), number: 8, ..Writes::default() };
        let mut asked = plain.clone();
        for batch in &sequence {
            plain.add(batch, 0);
        }
        // the same messages with an unanswered ask between: each write as it was
        asked.add(&sequence[0], 0);
        asked.add(&[ask_load("42", 10, 9)], 0);
        asked.add(&sequence[1], 0);
        asked.add(&sequence[2], 0);
        assert_eq!((&asked.writes[0], &asked.writes[2..]), (&plain.writes[0], &plain.writes[1..]));
        assert_eq!(asked.actions, plain.actions, "an action's receipt is the ledger's, never the writes'");
        // answered: the writes after the ask stay to be applied
        asked.add(&[crate::message::read("42")], 0);
        assert!(asked.writes[..2].iter().all(Vec::is_empty));
        assert_eq!(&asked.writes[2..4], &plain.writes[1..]);
        assert_eq!(asked.actions, plain.actions);
    }

    #[test]
    fn a_dev_load_past_its_due_leaves_at_the_next_write() {
        let mut writes = Writes { session: "7|1".into(), number: 8, ..Writes::default() };
        writes.add(&[ask_load("42", 10, 100), Msg::new("heard").int("job", 2)], 99);
        writes.add(&[Msg::new("stopped")], 100);
        assert!(writes.lua(&[], &[]).contains("dev_load"), "due at 100: still run at 100");
        writes.add(&[Msg::new("stopped")], 101);
        let lua = writes.lua(&[], &[]);
        assert!(!lua.contains("dev_load") && lua.contains("heard"), "{lua}");
        let back = Writes::from_json(&serde_json::from_slice(&serde_json::to_vec(&writes.to_json()).unwrap()).unwrap()).unwrap();
        assert_eq!(back, writes);
    }

    #[test]
    fn the_inbox_carries_the_ledgers_lines_and_jobs_and_is_never_empty() {
        let line = crate::message::Line::new("l1", "you", "hi").msg(false);
        let job = crate::message::job_entry(5, "l1", crate::message::State::Running);
        assert_eq!(
            body(&Writes::default(), &[line], &[job]),
            "session = 0, bell = 0, writes = { }, lines = { { kind = \"log\", slot = \"l1\", n = 0, who = \"you\", text = \"hi\" } }, \
             jobs = { { job = 5, slot = \"l1\", state = \"running\" } } }\n"
        );
        assert!(Writes::default().lua(&[], &[]).contains("WowCompanion_Mail = { written = "));
    }

    /// A session's writes, as `Session::key` and `number` name it: `loads` in
    /// Link's save, the game started at `game` (None: closed).
    fn session(loads: u64, game: Option<u64>) -> Session {
        Session { loads, began: 0, game, actions: Default::default() }
    }

    fn settle(kept: &Writes, now: &Session) -> Writes {
        Writes::for_session(Some(kept.clone()), &now.key(), now.number())
    }

    fn sent_in(at: &Session, count: u64) -> Writes {
        let mut writes = Writes::for_session(None, &at.key(), at.number());
        for job in 1..=count {
            writes.add(&[Msg::new("lua").text("code", "x").int("job", job)], 0);
        }
        writes
    }

    #[test]
    fn only_issued_actions_without_a_receipt_from_their_session_expire() {
        let mut writes = sent_in(&session(7, Some(100)), 0);
        for n in 1..=3 {
            let line = Msg::new("log").text("slot", "main").int("n", n);
            writes.add(&[if n == 3 { line } else { line.msg("andThen", Msg::new("press")) }], 0);
        }
        let writes = Writes::from_json(&writes.to_json()).unwrap();
        let mut next = session(8, Some(100));
        next.actions.insert(("main".into(), 1));
        assert_eq!(writes.receipts(&next).filter_map(|(id, why)| why.map(|_| id.clone())).collect::<Vec<_>>(), [("main".into(), 2)]);
        next.loads = 7;
        assert_eq!(writes.receipts(&next).filter(|(_, why)| why.is_some()).count(), 2);
    }

    fn messages(writes: &Writes) -> usize {
        writes.writes.iter().map(Vec::len).sum()
    }

    #[test]
    fn a_relaunch_after_a_crash_runs_none_of_the_dead_process_writes_and_goes_on_from_its_count() {
        let crashed = session(7, Some(100));
        let old = sent_in(&crashed, 15);
        // killed: no save, so the relaunch loads with the same count and number
        let relaunched = session(7, Some(200));
        assert_eq!(relaunched.number(), crashed.number());
        let now = settle(&old, &relaunched);
        assert_eq!((now.session.as_str(), now.number, now.writes.len(), messages(&now)), (relaunched.key().as_str(), 8, 15, 0));
        assert!(now.lua(&[], &[]).contains("session = 8, bell = 15,"), "the game takes the count and runs nothing");
        let mut next = now;
        assert_eq!(next.add(&[Msg::new("stopped")], 0), 16, "the next write is one the game asks for");
    }

    #[test]
    fn a_reload_starts_its_writes_anew() {
        let before = sent_in(&session(7, Some(100)), 15);
        let now = settle(&before, &session(8, Some(100)));
        assert_eq!((now.number, now.writes.len()), (9, 0));
    }

    #[test]
    fn a_companion_taking_over_the_same_game_keeps_every_write() {
        let at = session(7, Some(100));
        let before = sent_in(&at, 15);
        assert_eq!(settle(&before, &at), before);
    }

    #[test]
    fn a_game_closed_then_opened_again_runs_no_write_of_the_last() {
        // a crash, then the game closed: the next process loads with the same number
        let crashed = session(7, Some(100));
        let closed = settle(&sent_in(&crashed, 15), &session(7, None));
        assert_eq!((messages(&closed), closed.writes.len()), (0, 15));
        let reopened = settle(&closed, &session(7, Some(300)));
        assert_eq!((reopened.number, reopened.writes.len(), messages(&reopened)), (8, 15, 0));
        // a logout saves the count: the next process is a new number, its writes anew
        let logged_out = settle(&sent_in(&crashed, 15), &session(8, None));
        let opened = settle(&logged_out, &session(8, Some(300)));
        assert_eq!((opened.number, opened.writes.len()), (9, 0));
    }

    #[test]
    fn the_writes_survive_a_round_trip_through_their_file() {
        let mut writes = Writes { session: "7|1".into(), number: 8, ..Writes::default() };
        writes.add(&[progress(1794631367206, "a \"quoted\"\nline"), Msg::new("stopped")], 0);
        writes.add(&[], 0);
        let back = Writes::from_json(&serde_json::from_slice(&serde_json::to_vec(&writes.to_json()).unwrap()).unwrap()).unwrap();
        assert_eq!(back, writes);
    }

    #[test]
    fn a_file_is_replaced_whole() {
        let dir = env::temp_dir().join(format!("wc-inbox-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("Mail.lua");
        fs::write(&path, "old").unwrap();
        replace(&path, b"new").unwrap();
        assert_eq!(fs::read_to_string(&path).unwrap(), "new");
        assert!(!path.with_extension("part").exists(), "no temporary file left behind");
        let _ = fs::remove_dir_all(dir);
    }
}
