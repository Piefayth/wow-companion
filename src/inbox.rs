//! The inbox (docs/proposals/reliable-channel.md): one file, the mailbox's
//! `Mail.lua`, which the game reads at every load and every slot reads during a
//! session (each slot's Slot.xml names it).
//!
//! It holds all the game may not have applied: every batch sent this session as
//! a numbered write, steps included, and every conversation line the game has
//! not saved and every request's state (the ledger, src/ledger.rs). Beside those
//! events it holds state (`Batch::holds`, channel::hold): the newest value of
//! each key (the settings page's status, the usage footer), numbered, kept
//! across sessions and applied by the game at every load and slot, newest only,
//! so nothing that holds one tracks whether the game has it. And it is stamped
//! with the game's load (`stamp`): each load names itself in the screen's corner, the PC stamps the
//! writes for it, and the game runs writes only from an inbox stamped for its
//! own load, so a dead process's writes never run in a relaunched game. A write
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
use crate::ledger;

/// The mailbox addon's folder in AddOns; the inbox is its `Mail.lua`.
pub(crate) const EMPTY: &[u8] = b"WowCompanion_Mail = {}\n";
pub(crate) const MAILBOX: &str = "WowCompanion_Mailbox";

pub(crate) fn path(addons: &Path) -> PathBuf {
    addons.join(MAILBOX).join("Mail.lua")
}

/// Sends and ledger changes write the inbox one at a time. Taken before the
/// ledger's lock, never while holding it.
static WRITING: Mutex<Option<Join>> = Mutex::new(None);

/// This cursor belongs to the current writer alone. It never enters Writes.
#[derive(Clone)]
pub(crate) struct Join {
    pub addons: PathBuf,
    pub account: crate::context::Account,
    pub pid: u32,
    pub created: u64,
    pub generation: u32,
    pub capacity: u16,
    pub next_slot: u16,
    pub next_seq: u16,
    pub on_write: fn(u64),
}

pub(crate) fn advertise_stream(join: Option<Join>) {
    *WRITING.lock().unwrap_or_else(|p| p.into_inner()) = join;
}

impl Join {
    fn matches(&self, addons: &Path, key: &crate::session::Key) -> bool {
        addons == self.addons && key.account.as_ref().map(|m| &m.account) == Some(&self.account)
            && key.game == Some(self.created)
            && self.live()
    }

    pub(crate) fn live(&self) -> bool {
        crate::context::Account::sole(&self.addons).as_ref().ok() == Some(&self.account)
            && crate::game::identity(&self.addons) == crate::game::Identity::Single { pid: self.pid, created: self.created }
    }

    // Check the installation at render time. Bump v for incompatible
    // changes to the stream envelope or records, not for UI edits.
    fn lua(&self) -> Option<String> {
        let build = crate::context::stream_build(&self.addons).ok()?;
        Some(format!("stream = {{ v = 2, build = {}, generation = {}, capacity = {}, next_slot = {}, next_seq = {} }}, ",
            message::lua_string(&build), self.generation, self.capacity, self.next_slot, self.next_seq))
    }
}

/// Outdating key, Lua message and expiry time, in disk order.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
struct Kept(Option<String>, String, Option<u64>);

/// This session's writes; pure, so its rules are tested without files.
#[derive(Clone, Debug, Default, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Writes {
    /// The session they are for (`Session::key`).
    session: crate::session::Key,
    /// The live actions issued in these writes; receipts never enter replayable mail.
    actions: std::collections::BTreeSet<(String, u64)>,
    /// Write n is `writes[n - 1]`.
    writes: Vec<Vec<Kept>>,
    /// The asks still unanswered (`Msg::answer`): the read each is answered
    /// under, and the write it rode in.
    asks: std::collections::BTreeMap<String, u32>,
    /// The pad has been told this session's bells are all rung: a refusal is
    /// final for its session, so it is said once (the review 2026-12-15:
    /// every later send buzzed it again).
    #[serde(default)]
    alerted: bool,
    /// State (`hold`): the newest value of each key (the settings page's
    /// status, the usage footer), numbered by its owner's revision, kept across sessions
    /// and carried in Mail.lua at every load and every slot until a newer value
    /// replaces it, so no sender tracks whether the game has it.
    #[serde(default)]
    state: std::collections::BTreeMap<String, Held>,
    /// The game's load these writes are for, as its corner named it (`stamp`):
    /// the game applies only writes stamped with its own load, so a dead
    /// process's writes never run in a relaunched game, however the race with
    /// the PC's settle goes (F11). None until the PC has seen this session's load.
    #[serde(default)]
    load: Option<String>,
    /// The highest revision ever held (`hold`), kept when its key is retired:
    /// a starting companion numbers past it (channel::revision), so its values
    /// are newer than every one a game still open has applied.
    #[serde(default)]
    revision: u64,
}

/// A held value: its number and its Lua message.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub(crate) struct Held {
    v: u64,
    lua: String,
}

impl Writes {
    /// The highest revision ever held (`revision`).
    pub(crate) fn revision(&self) -> u64 {
        self.revision
    }

    /// The writes for `key`, numbered `number`, from those kept: the same
    /// session's as they are; another's with its number (the game relaunched
    /// after a crash, or closed: the next process loads with that number) its
    /// count with every message dropped, so the game runs none again and goes on
    /// from there; else none.
    fn for_session(kept: Option<Writes>, session: &Session) -> Writes {
        let key = session.key();
        match kept {
            Some(writes) if writes.session == key => writes,
            Some(writes) if writes.session.account.is_none() || writes.session.account == key.account => {
                // the held state outlives the session; its writes do not
                let count = if writes.session.number == key.number { writes.writes.len() } else { 0 };
                Writes { session: key, writes: vec![Vec::new(); count], state: writes.state, revision: writes.revision, ..Writes::default() }
            }
            _ => Writes { session: key, ..Writes::default() },
        }
    }

    /// Hold `lua` as `key`'s value at its owner's revision `rev`
    /// (channel::revision): kept only when newer than what is held, so a value
    /// made earlier never replaces one made later. True when what the game
    /// would read changed.
    fn hold(&mut self, key: &str, lua: String, rev: u64) -> bool {
        self.revision = self.revision.max(rev);
        match self.state.get_mut(key) {
            Some(held) if held.v >= rev => false,
            Some(held) if held.lua == lua => { held.v = rev; false }
            _ => { self.state.insert(key.to_string(), Held { v: rev, lua }); true }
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
    fn add_with(&mut self, messages: &[Msg], now: u64, allow: fn(&Msg) -> bool) -> u32 {
        let n = self.writes.len() as u32 + 1;
        let mut write = Vec::new();
        for msg in messages.iter().filter(|msg| allow(msg)) {
            let outdated = message::outdated_by(msg);
            if outdated.is_some() {
                for previous in &mut self.writes {
                    previous.retain(|Kept(key, ..)| key != &outdated);
                }
            }
            if let Some(id) = message::read_of(msg) && let Some(applied) = self.asks.remove(id) {
                self.writes.iter_mut().take(applied as usize).for_each(Vec::clear);
                self.asks.retain(|_, n| *n > applied);
            }
            if let Some(id) = msg.answer() { self.asks.insert(id.to_string(), n); }
            self.actions.extend(msg.action_receipt());
            write.push(Kept(outdated, msg.lua(), message::due(msg)));
        }
        for previous in &mut self.writes {
            previous.retain(|Kept(.., due)| due.is_none_or(|due| due >= now));
        }
        self.writes.push(write);
        n
    }

    #[cfg(test)]
    fn add(&mut self, messages: &[Msg], now: u64) -> u32 {
        self.add_with(messages, now, |_| true)
    }

    /// The whole file: the session, its last write and every write (a write
    /// left with nothing still says its number), the held state, then the
    /// ledger's `lines` and `jobs`.
    #[cfg(test)]
    fn lua(&self, lines: &[Msg], jobs: &[Msg], stream: Option<&str>) -> String {
        self.lua_at(lines, jobs, stream, SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis()).unwrap_or_default())
    }

    /// `lua`, written at unix millisecond `written`.
    fn lua_at(&self, lines: &[Msg], jobs: &[Msg], stream: Option<&str>, written: u128) -> String {
        let stream = stream.unwrap_or_default();
        let load = self.load.as_ref().map(|token| format!("load = {}, ", message::lua_string(token))).unwrap_or_default();
        let owner = self.session.account.as_ref().map(|m| message::lua_string(&m.id)).unwrap_or_else(|| "nil".into());
        let list = |items: Vec<String>| if items.is_empty() { "{ }".to_string() } else { format!("{{ {} }}", items.join(", ")) };
        let writes: Vec<String> = self
            .writes
            .iter()
            .enumerate()
            .map(|(at, write)| format!("{{ n = {}, messages = {} }}", at + 1, list(write.iter().map(|Kept(_, lua, _)| lua.clone()).collect())))
            .collect();
        format!(
            "-- Written by the companion (src/inbox.rs) at every send and every change of\n\
             -- the ledger: this session's writes, every conversation line the game has\n\
             -- not saved yet, and every request's state. Do not edit.\n\
             WowCompanion_Mail = {{ {stream}written = {written}, owner = {owner}, session = {}, {load}bell = {}, writes = {}, state = {}, lines = {}, jobs = {} }}\n",
            self.session.number,
            self.writes.len(),
            list(writes),
            list(self.state.iter().map(|(key, held)| format!("{{ key = {}, v = {}, msg = {} }}", message::lua_string(key), held.v, held.lua)).collect()),
            list(lines.iter().map(Msg::lua).collect()),
            list(jobs.iter().map(Msg::lua).collect()),
        )
    }

    fn receipts<'a>(&'a self, session: &'a Session) -> impl Iterator<Item = (&'a (String, u64), Option<&'static str>)> {
        self.actions.iter().map(|id| {
            let missing = self.session.account != session.account
                || self.session.number != session.loads || !session.actions.contains(id);
            (id, missing.then_some("expired without a saved receipt"))
        })
    }
}

fn state() -> io::Result<PathBuf> {
    Ok(wow_companion_settings::made_dir()?.join("inbox.json"))
}

fn kept(path: &Path) -> io::Result<Option<Writes>> {
    let Some(record) = ledger::disk::read::<Writes>(path, None)? else { return Ok(None) };
    validate(path, &record.body)?;
    Ok(Some(record.body))
}

fn validate(path: &Path, writes: &Writes) -> io::Result<()> {
    if writes.session.number == 0 || writes.writes.len() > SLOTS as usize
        || writes.asks.values().any(|n| *n == 0 || *n as usize > writes.writes.len())
        || writes.actions.iter().any(|(_, n)| *n == 0)
    {
        return Err(io::Error::new(io::ErrorKind::InvalidData, format!("{}: inconsistent inbox session or write numbers", path.display())));
    }
    Ok(())
}

struct Recovery {
    ledger: ledger::Recovery,
    old: Option<Writes>,
    backup: Option<ledger::disk::Snapshot>,
}

fn prepare(local: &Path, addons: &Path, session: &Session, agents: bool) -> io::Result<Recovery> {
    if !addons.join(MAILBOX).is_dir() {
        return Err(io::Error::other(format!("missing {MAILBOX} addon")));
    }
    let path = local.join("inbox.json");
    let (old, backup) = match ledger::disk::read::<Writes>(&path, Some((addons, session)))? {
        None => (None, None),
        Some(record) => {
            let mut old = record.body;
            validate(&path, &old)?;
            if old.session.account.is_some() && old.session.account != session.account {
                return Err(io::Error::other("inbox.json belongs to another Link account or mailOwner"));
            }
            if record.path_only || (old.session.account.is_none() && session.account.is_some()) {
                if old.session.number > session.number() || (old.session.account.is_none() && !old.actions.is_empty()) {
                    return Err(io::Error::other("inbox.json has unverified session or action ownership"));
                }
                // A pre-owner journal proves the bell position, never that
                // executable messages may be delivered to the new owner.
                old.writes.iter_mut().for_each(Vec::clear);
                old.asks.clear();
            }
            (Some(old), record.backup)
        }
    };
    let ledger = ledger::prepare(local.join("ledger.json"), addons, session, agents)?;
    Ok(Recovery { ledger, old, backup })
}

pub(crate) fn preflight(local: &Path, addons: &Path) -> io::Result<()> {
    let agents = wow_companion_settings::Settings::read()
        .ok()
        .is_none_or(|s| s.get("agent") != Some(wow_companion_settings::AGENT_OFF));
    prepare(local, addons, &Session::now(addons)?, agents).map(drop)
}

/// Re-read under exclusive ownership. Both original files must be recoverable
/// before either replacement. A mixed pair after a crash follows the same path.
pub(crate) fn recover(addons: &Path, agents: bool, runs: &[(u64, String, u32)], outlet: ledger::Outlet)
    -> io::Result<(Vec<crate::message::Line>, Vec<String>)>
{
    let cursor = WRITING.lock().unwrap_or_else(|p| p.into_inner());
    let session = Session::now(addons)?;
    let Recovery { ledger, old, backup } = prepare(&wow_companion_settings::made_dir()?, addons, &session, agents)?;
    for snapshot in [ledger.backup.as_ref(), backup.as_ref()].into_iter().flatten() { snapshot.save()?; }
    let empty = Default::default();
    let issued = old.as_ref().map_or(&empty, |w| &w.actions);
    let recovered = ledger.open(agents, runs, issued, outlet)?;
    if let Some(current) = old.as_ref().filter(|w| w.session == session.key()) {
        if backup.is_some() { keep(current)?; }
        let mut io = Disk { addons, cursor: cursor.as_ref() };
        let (lines, jobs) = io.mail();
        publish(&mut io, current, &lines, &jobs)?;
    } else {
        settled(&mut Disk { addons, cursor: cursor.as_ref() }, &session, old)?;
    }
    Ok(recovered)
}

fn keep(writes: &Writes) -> io::Result<()> {
    ledger::disk::write(&state()?, writes)
}

/// The highest revision inbox.json has held (`Writes::revision`): a starting
/// companion numbers its values past it (channel::revision).
pub(crate) fn held_revision() -> io::Result<u64> {
    Ok(kept(&state()?)?.map_or(0, |writes| writes.revision()))
}

/// Everything the inbox touches outside itself: the game's save, inbox.json,
/// Mail.lua, the bells, the pad, the ledger, the stream's cursor, the audit and
/// the clock. The decisions (`send`, `settled`, `rewrite`, `sent`, `publish`)
/// are written once, against this: `Disk` is the companion's, and a test or the
/// channel harness gives its own world, so they run the same code.
pub(crate) trait Io {
    /// The game's UI session as its save says now.
    fn session(&mut self) -> io::Result<Session>;
    /// The mailbox addon is installed (its folder exists).
    fn mailbox(&self) -> bool;
    /// inbox.json, validated; None when there is none.
    fn load(&mut self) -> io::Result<Option<Writes>>;
    fn keep(&mut self, writes: &Writes) -> io::Result<()>;
    /// Mail.lua replaced whole with `bytes`.
    fn write_mail(&mut self, bytes: &[u8]) -> io::Result<()>;
    /// The stream's join cursor as Lua, when a live writer matches `key`.
    fn stream(&mut self, key: &crate::session::Key) -> Option<String>;
    /// A write the stream's cursor rode in reached session `number`.
    fn joined(&mut self, number: u64);
    /// Bell `n` of `set` reads as rung (a sound in its file).
    fn rung(&self, set: u64, n: u32) -> bool;
    fn ring(&mut self, set: u64, n: u32) -> io::Result<()>;
    /// Every bell of `set` emptied.
    fn empty(&mut self, set: u64) -> io::Result<()>;
    /// The pad's alert: nothing can reach the game to say what it must.
    fn alert(&mut self);
    fn bind(&mut self, session: &Session) -> io::Result<()>;
    fn settle_ledger(&mut self, session: &Session, receipts: Vec<(&(String, u64), Option<&'static str>)>) -> io::Result<()>;
    /// The ledger's unsaved lines and its jobs.
    fn mail(&mut self) -> (Vec<Msg>, Vec<Msg>);
    fn note(&mut self, kind: &str, text: &str);
    /// Unix time: seconds, milliseconds.
    fn now(&self) -> (u64, u128);
}

/// The companion's `Io`: this PC's files, under the inbox's lock (`WRITING`,
/// held by the caller for as long as this lives).
struct Disk<'a> {
    addons: &'a Path,
    cursor: Option<&'a Join>,
}

impl Io for Disk<'_> {
    fn session(&mut self) -> io::Result<Session> { Session::now(self.addons) }
    fn mailbox(&self) -> bool { path(self.addons).parent().is_some_and(Path::is_dir) }
    fn load(&mut self) -> io::Result<Option<Writes>> { kept(&state()?) }
    fn keep(&mut self, writes: &Writes) -> io::Result<()> { keep(writes) }
    fn write_mail(&mut self, bytes: &[u8]) -> io::Result<()> { replace(&path(self.addons), bytes) }
    fn stream(&mut self, key: &crate::session::Key) -> Option<String> {
        self.cursor.filter(|j| j.matches(self.addons, key)).and_then(Join::lua)
    }
    fn joined(&mut self, number: u64) {
        if let Some(j) = self.cursor { (j.on_write)(number) }
    }
    fn rung(&self, set: u64, n: u32) -> bool {
        !fs::metadata(self.addons.join(LINK).join("Signals").join(bells::bell_name(set, n))).is_ok_and(|meta| meta.len() == 0)
    }
    fn ring(&mut self, set: u64, n: u32) -> io::Result<()> {
        bells::ring(&self.addons.join(LINK).join("Signals").join(bells::bell_name(set, n)))
    }
    fn empty(&mut self, set: u64) -> io::Result<()> {
        bells::empty_rung(&self.addons.join(LINK).join("Signals"), (1..=SLOTS).map(|n| bells::bell_name(set, n)), "left rung at the session's start")
    }
    fn alert(&mut self) { voice::ALERT.store(true, Ordering::SeqCst) }
    fn bind(&mut self, session: &Session) -> io::Result<()> { crate::ledger::bind(session) }
    fn settle_ledger(&mut self, session: &Session, receipts: Vec<(&(String, u64), Option<&'static str>)>) -> io::Result<()> {
        crate::ledger::settle(session, receipts.into_iter())
    }
    fn mail(&mut self) -> (Vec<Msg>, Vec<Msg>) { crate::ledger::running_mail() }
    fn note(&mut self, kind: &str, text: &str) { crate::audit::note(kind, "", text) }
    fn now(&self) -> (u64, u128) {
        let d = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default();
        (d.as_secs(), d.as_millis())
    }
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
pub(crate) fn send(addons: &Path, batch: &Batch, allow: fn(&Msg) -> bool) -> Result<Option<u32>, Refused> {
    let cursor = WRITING.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    send_with(&mut Disk { addons, cursor: cursor.as_ref() }, batch, allow)
}

/// What one delivery asks of the inbox.
#[derive(Default)]
pub(crate) struct Batch {
    /// Events, in order: each applied once, in this session or never.
    pub(crate) messages: Vec<Msg>,
    /// State: each key's value with its owner's revision.
    pub(crate) holds: Vec<(String, Msg, u64)>,
    /// Held keys gone.
    pub(crate) retire: Vec<String>,
}

/// `send`'s decisions, against any `Io`: the batch's values held, then a write
/// for its events when the game runs (as its save says, read under this lock:
/// the one place that decides), a bell is left and the game can read it.
/// Ok(None): nothing to write, or values held for the next slot or load. The
/// events of a batch the game cannot take are refused, never dropped: the
/// sender sets them aside (channel.rs `set_aside`).
pub(crate) fn send_with(io: &mut impl Io, batch: &Batch, allow: fn(&Msg) -> bool) -> Result<Option<u32>, Refused> {
    let session = io.session().map_err(Refused::Later)?;
    if !io.mailbox() {
        return Err(Refused::Never(io::Error::other(format!("the {MAILBOX} addon is not installed (`wow-companion install`)"))));
    }
    let set = session.set();
    let old = io.load().map_err(Refused::Later)?;
    let mut writes = settled(io, &session, old).map_err(Refused::Later)?;
    let before = writes.clone();
    let now = io.now();
    let retired = batch.retire.iter().fold(false, |any, key| writes.state.remove(key).is_some() | any);
    let held = batch.holds.iter().fold(retired, |any, (key, msg, rev)| writes.hold(key, msg.lua(), *rev) | any);
    let events = batch.messages.iter().any(|msg| allow(msg));
    let full = writes.writes.len() as u32 >= SLOTS;
    let closed = session.game.is_none();
    if session.account.is_none() || full || closed || !(events || held) {
        if held {
            // kept for the game's next slot or load; the record never holds
            // what the inbox does not
            let (lines, jobs) = io.mail();
            io.keep(&writes).map_err(Refused::Later)?;
            if let Err(err) = publish(io, &writes, &lines, &jobs) {
                io.keep(&before).map_err(Refused::Later)?;
                return Err(Refused::Later(err));
            }
        }
        if !events { return Ok(None) }
    }
    if closed {
        return Err(Refused::Never(io::Error::other("the game is closed")));
    }
    // no owner yet: the game reads an empty inbox, so no write is made and no
    // bell rung for it; lines wait in the ledger's mailbox until the first
    // /reload saves the owner
    if session.account.is_none() {
        return Err(Refused::Never(io::Error::other("the game has not saved its owner yet: its first /reload does, and the companion's messages reach it after that")));
    }
    if full {
        // nothing can reach the game to say so; the pad can, once a session
        if !writes.alerted {
            writes.alerted = true;
            io.keep(&writes).map_err(Refused::Later)?;
            io.alert();
        }
        return Err(Refused::Never(io::Error::other(format!("all {SLOTS} bells of this UI session are rung: `send reload`, or Reload in game"))));
    }
    let n = writes.add_with(&batch.messages, now.0, allow);
    let (lines, jobs) = io.mail();
    io.keep(&writes).map_err(Refused::Later)?;
    // the inbox never got this write: neither has the record of it
    if let Err(err) = publish(io, &writes, &lines, &jobs) {
        return Err(match io.keep(&before) {
            Ok(()) => Refused::Later(err),
            Err(undo) => Refused::Never(io::Error::other(format!("{err}; and inbox.json could not be put back: {undo}"))),
        });
    }
    for bell in 1..=n {
        if bell == n || !io.rung(set, bell) {
            if let Err(err) = io.ring(set, bell) {
                // the write is in the inbox: it is read at the next ring
                println!("  {err}: it rings with the next send");
                io.note("bell", &format!("could not ring {}: {err}", bells::bell_name(set, bell)));
            }
        }
    }
    io.note("bell", &format!("ring {} (write {n})", bells::bell_name(set, n)));
    Ok(Some(n))
}

/// The game's load `token`, seen named in the screen's corner (Strip.lua
/// `Name`: shown while the companion is heard and the load is unstamped).
pub(crate) fn stamp(addons: &Path, token: &str) -> io::Result<()> {
    let cursor = WRITING.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    stamp_with(&mut Disk { addons, cursor: cursor.as_ref() }, token)
}

/// `stamp`'s decisions, against any `Io`: the session's writes stamped with the
/// load, after dropping what another load of the same session number left (a
/// dead process's: a relaunch keeps the number), then answered with a write of
/// its own, which the game, polling past the bells it saw unstamped, takes.
pub(crate) fn stamp_with(io: &mut impl Io, token: &str) -> io::Result<()> {
    let session = io.session()?;
    let old = io.load()?;
    let mut writes = settled(io, &session, old)?;
    if writes.load.as_deref() == Some(token) {
        return Ok(());
    }
    let before = writes.clone();
    if writes.load.is_some() {
        writes.writes.iter_mut().for_each(Vec::clear);
        writes.asks.clear();
    }
    writes.load = Some(token.to_string());
    // the answer is this load's first write: the game, polling past the bells it
    // saw unstamped, takes it (none for an unbound, full or closed session)
    let n = (session.account.is_some() && session.game.is_some() && (writes.writes.len() as u32) < SLOTS)
        .then(|| writes.add_with(&[], io.now().0, |_| true));
    let (lines, jobs) = io.mail();
    io.keep(&writes)?;
    if let Err(err) = publish(io, &writes, &lines, &jobs) {
        io.keep(&before)?;
        return Err(err);
    }
    if let Some(n) = n {
        let set = session.set();
        for bell in 1..=n {
            if (bell == n || !io.rung(set, bell)) && let Err(err) = io.ring(set, bell) {
                io.note("bell", &format!("could not ring {}: {err}", bells::bell_name(set, bell)));
            }
        }
    }
    Ok(())
}

/// The inbox made `session`'s (`Writes::for_session`), written at once when that
/// changed it: before the game loads, so it never reads a dead process's writes.
/// A new session's set starts empty: a ring left there by a send across a reload
/// would be heard as a write. Holds the inbox; returns the writes.
fn settled(io: &mut impl Io, session: &Session, kept: Option<Writes>) -> io::Result<Writes> {
    if kept.as_ref().is_some_and(|w| w.session.account.is_some() && w.session.account != session.account) {
        return Err(io::Error::other("inbox.json belongs to another Link account"));
    }
    io.bind(session)?;
    if kept.as_ref().is_some_and(|writes| writes.session == session.key()) {
        return Ok(kept.expect("checked above"));
    }
    if let Some(old) = kept.as_ref().filter(|w| w.session.account == session.account) {
        io.settle_ledger(session, old.receipts(session).collect())?;
    }
    let writes = Writes::for_session(kept, session);
    io.empty(session.set())?;
    // published first: a failure leaves the kept writes another session's, and
    // the next call does it all again
    let (lines, jobs) = io.mail();
    publish(io, &writes, &lines, &jobs)?;
    io.keep(&writes)?;
    Ok(writes)
}

/// For the session watcher: the inbox is `session`'s from its start (`settled`).
pub(crate) fn settle(addons: &Path, session: &Session) -> io::Result<()> {
    let cursor = WRITING.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    settle_with(&mut Disk { addons, cursor: cursor.as_ref() }, session)
}

/// `settle`'s decisions, against any `Io`.
pub(crate) fn settle_with(io: &mut impl Io, session: &Session) -> io::Result<()> {
    // A newer send can have settled the next session while this notification waited.
    if io.session()? != *session {
        return Err(io::Error::other("session changed while waiting to settle the inbox"));
    }
    let kept = io.load()?;
    settled(io, session, kept).map(|_| ())
}

/// The ledger changed: the inbox rewritten with its lines and jobs (`mail`,
/// asked once this holds the inbox, so a send between cannot be undone by an
/// older ledger) and this session's writes as they stand; no bell (the game
/// reads it at its next ring or load).
pub(crate) fn rewrite(addons: &Path, mail: impl FnOnce() -> (Vec<Msg>, Vec<Msg>)) -> io::Result<()> {
    let cursor = WRITING.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    rewrite_with(&mut Disk { addons, cursor: cursor.as_ref() }, mail)
}

/// `rewrite`'s decisions, against any `Io`.
pub(crate) fn rewrite_with(io: &mut impl Io, mail: impl FnOnce() -> (Vec<Msg>, Vec<Msg>)) -> io::Result<()> {
    let session = io.session()?;
    io.bind(&session)?;
    let (lines, jobs) = mail();
    let old = io.load()?;
    if old.as_ref().is_some_and(|w| w.session.account.is_some() && w.session.account != session.account) {
        return Err(io::Error::other("mailbox belongs to another Link account"));
    }
    publish(io, &Writes::for_session(old, &session), &lines, &jobs)
}

/// How many writes this UI session has had; None while the game's save does
/// not read.
pub(crate) fn sent(addons: &Path) -> Option<u32> {
    sent_with(&mut Disk { addons, cursor: None })
}

/// `sent`'s decision, against any `Io`.
pub(crate) fn sent_with(io: &mut impl Io) -> Option<u32> {
    let session = io.session().ok()?;
    Some(io.load().ok()?.filter(|writes| writes.session == session.key()).map_or(0, |writes| writes.writes.len() as u32))
}

fn publish(io: &mut impl Io, writes: &Writes, lines: &[Msg], jobs: &[Msg]) -> io::Result<()> {
    if !io.mailbox() {
        return Err(io::Error::other(format!("the {MAILBOX} addon is not installed (`wow-companion install`)")));
    }
    if writes.session.account.is_none() {
        return io.write_mail(EMPTY);
    }
    let stream = io.stream(&writes.session);
    io.write_mail(writes.lua_at(lines, jobs, stream.as_deref(), io.now().1).as_bytes())?;
    if stream.is_some() && !writes.writes.is_empty() {
        io.joined(writes.session.number);
    }
    Ok(())
}

/// Written beside and renamed over, retried while the game's read is in the way.
fn replace(path: &Path, bytes: &[u8]) -> io::Result<()> {
    bells::patiently(path, "replace", || wow_companion_settings::replace_file(path, bytes))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::env;

    // Pre-mailOwner records from the path-only schema. Only the installation
    // path and process start vary with the isolated test environment.
    const LEDGER: &str = r#"{
        "look":null,"account":PATH,"claims":{"claim":42},"words":{"42":["player","hello"]},
        "leaders":{"":{"lead":42,"attempt":1,"interrupted":true,"sent":0,"last":[0,0]}},
        "withdrawn":{},"modules":{},"resets":{},"actions":[["",1]],"next":{"":2},
        "lines":[{"slot":"","n":1,"who":"claude","text":"answer","ended":[],"queued":false}],
        "jobs":[[42,"","running"]]
    }"#;
    const INBOX: &str = r#"{
        "session":{"account":PATH,"number":8,"game":GAME},"actions":[["",1]],
        "writes":[[[null,"{ kind = 'press' }",null]],[]],"asks":{"old":1}
    }"#;

    #[test]
    fn upgrade_and_first_binding() {
        let root = env::temp_dir().join(format!("wc-upgrade-{}", std::process::id()));
        let output = std::process::Command::new(env::current_exe().unwrap())
            .args(["--exact", "inbox::tests::upgrade_fixture", "--ignored", "--nocapture"])
            .env("LOCALAPPDATA", &root).env("WC_UPGRADE_FIXTURE", &root).output().unwrap();
        fs::remove_dir_all(root).unwrap();
        assert!(output.status.success() && String::from_utf8_lossy(&output.stdout).contains("recovered twice"),
            "{}\n{}", String::from_utf8_lossy(&output.stdout), String::from_utf8_lossy(&output.stderr));
    }

    #[test]
    #[ignore = "isolated companion profile created by upgrade_and_first_binding"]
    fn upgrade_fixture() {
        let root = PathBuf::from(env::var_os("WC_UPGRADE_FIXTURE").unwrap());
        assert_eq!(PathBuf::from(env::var_os("LOCALAPPDATA").unwrap()), root);
        let local = wow_companion_settings::made_dir().unwrap();
        let addons = root.join("Interface/AddOns");
        fs::create_dir_all(addons.join(MAILBOX)).unwrap();
        let outlet = ledger::Outlet { retire: |_,_,_| {}, rewrite: |_,_| Ok(()), post: |_,_| {}, numbered: |_| unreachable!() };
        let start = || recover(&addons, true, &[], outlet);
        let ledger = local.join("ledger.json");
        let inbox = local.join("inbox.json");
        let json = |path: &Path| serde_json::from_slice::<serde_json::Value>(&fs::read(path).unwrap()).unwrap();
        start().unwrap();
        let initial = fs::read(&ledger).unwrap();
        assert!(ledger::dictate(123).unwrap());
        let (job, _) = crate::jobs::released(voice::Slot::MAIN, std::time::Instant::now());
        crate::jobs::words(job, "", "hello");
        assert_eq!(ledger::cancel("", job).unwrap().len(), 1);
        assert!(crate::jobs::heard(job, "").is_none());
        assert_eq!(fs::read(&ledger).unwrap(), initial);
        let account = root.join("WTF/Account/Test");
        let saves = account.join("SavedVariables");
        fs::create_dir_all(&saves).unwrap();
        let link = saves.join("WowCompanion_Link.lua");
        let agent = saves.join("WowCompanion_Agent.lua");
        let save = |loads| fs::write(&link, format!(r#"WowCompanionLinkDB = {{["mailOwner"]="Player-A",["loads"]={loads},["actionReceipts"]={{[""]={{["1"]=true}}}}}}"#)).unwrap();
        save(7);
        let ui = Session::now(&addons).unwrap();
        ledger::bind(&ui).unwrap();
        assert_eq!(json(&ledger)["account"]["id"], "Player-A");
        let path = serde_json::to_string(&account).unwrap();
        let book = LEDGER.replace("PATH", &path);
        let journal = INBOX.replace("PATH", &path).replace("GAME", &serde_json::to_string(&ui.game).unwrap());
        let rejected = |a: &str, b: &str| {
            fs::write(&ledger, a).unwrap();
            fs::write(&inbox, b).unwrap();
            assert!(start().is_err());
            for (file, text) in [(&ledger, a), (&inbox, b)] {
                assert_eq!(fs::read(file).unwrap(), text.as_bytes());
                assert!(!file.with_extension("json.bak").exists());
            }
        };
        fs::write(&agent, r#"WowCompanionAgentDB = {["mailOwner"]="Player-B"}"#).unwrap();
        rejected(&book, &journal);
        fs::write(&agent, r#"WowCompanionAgentDB = {["mailOwner"]="Player-A"}"#).unwrap();
        let other = root.join("WTF/Account/Other/SavedVariables");
        fs::create_dir_all(&other).unwrap();
        fs::copy(&link, other.join("WowCompanion_Link.lua")).unwrap();
        rejected(&book, &journal);
        fs::remove_dir_all(other).unwrap();
        let wrong = serde_json::json!({"account":account,"id":"Player-B"}).to_string();
        rejected(&book.replace(&path, &wrong), &journal);
        rejected(&book, &journal.replace(&path, &wrong));
        rejected(&book.replace(&path, "\"elsewhere\""), &journal);
        rejected(&book, &journal.replace(&path, "\"elsewhere\""));
        for bad in [r#"{"v":99}"#, r#"{"v":1,"account":"#, "{"] {
            rejected(bad, &journal);
            rejected(&book, bad);
        }
        rejected(&book.replacen('{', r#"{"v":1,"#, 1), &journal);
        rejected(&book, &journal.replacen('{', r#"{"v":1,"#, 1));
        fs::write(&ledger, &book).unwrap();
        fs::write(&inbox, &journal).unwrap();
        fs::write(ledger.with_extension("json.bak"), "unrelated").unwrap();
        assert!(preflight(&local, &addons).is_err());
        fs::remove_file(ledger.with_extension("json.bak")).unwrap();
        preflight(&local, &addons).unwrap();
        assert!(!ledger.with_extension("json.bak").exists());
        assert_eq!(start().unwrap().1, [""]);
        for (file, text) in [(&ledger, &book), (&inbox, &journal)] {
            assert_eq!(fs::read(file.with_extension("json.bak")).unwrap(), text.as_bytes());
            assert_eq!(json(file)["v"], 1);
        }
        assert_eq!(json(&ledger)["claims"]["claim"], 42);
        assert_eq!(json(&ledger)["account"]["id"], "Player-A");
        assert_eq!(json(&inbox)["writes"], serde_json::json!([[],[]]));
        assert_eq!(json(&inbox)["actions"], serde_json::json!([["",1]]));
        assert!(!fs::read_to_string(super::path(&addons)).unwrap().contains("press"));
        // A crash between replacements leaves the old inbox and new ledger.
        fs::write(&inbox, journal).unwrap();
        save(8);
        start().unwrap();
        assert_eq!(json(&inbox)["session"]["number"], 9);
        assert_eq!(json(&inbox)["writes"], serde_json::json!([]));
        assert_eq!(json(&ledger)["actions"], serde_json::json!([]));
        assert_eq!(json(&ledger)["next"][""], 2);
        let after = json(&ledger);
        start().unwrap();
        assert_eq!(json(&ledger), after);
        println!("recovered twice");
    }

    #[test]
    fn a_join_is_only_in_the_live_mail_render() {
        let writes = Writes::for_session(None, &session(3, Some(10)));
        let addons = env::temp_dir().join(format!("wc-join-{}", std::process::id()));
        fs::create_dir(&addons).unwrap();
        use wow_companion_settings::changes::OWNER;
        for name in [LINK, crate::context::AGENT] {
            fs::create_dir(addons.join(name)).unwrap();
            fs::write(addons.join(name).join(OWNER), []).unwrap();
        }
        let join = Join { addons, account: crate::context::Account("A".into()), pid: 3, created: 10,
            generation: 7, capacity: 8192, next_slot: 12, next_seq: 5, on_write: |_| {} };
        let render = || writes.lua(&[], &[], join.lua().as_deref());
        assert!(!render().contains("stream"));
        crate::install::stamp(&join.addons, "a-b").unwrap();
        let live = render();
        assert!(live.contains(r#"stream = { v = 2, build = "a-b", generation = 7, capacity = 8192, next_slot = 12, next_seq = 5 }"#));
        crate::install::stamp(&join.addons, "b-c").unwrap();
        assert!(render().contains(r#"stream = { v = 2, build = "b-c", generation = 7, capacity = 8192, next_slot = 12, next_seq = 5 }"#));
        crate::install::stamp(&join.addons, "").unwrap();
        assert!(!render().contains("stream"));
        fs::remove_file(join.addons.join(crate::context::AGENT).join(OWNER)).unwrap();
        crate::install::stamp(&join.addons, "agent-off").unwrap();
        assert!(!render().contains("stream"));
        fs::remove_dir_all(&join.addons).unwrap();
        assert!(!writes.lua(&[], &[], None).contains("stream"));
        assert!(!serde_json::to_string(&writes).unwrap().contains("stream"));
    }

    fn progress(job: u64, text: &str) -> Msg {
        Msg::new("progress").text("text", text).int("job", job)
    }

    /// The file without its `written` time.
    fn body(writes: &Writes, lines: &[Msg], jobs: &[Msg]) -> String {
        let lua = writes.lua(lines, jobs, None);
        let start = lua.find("session = ").unwrap();
        lua[start..].to_string()
    }

    #[test]
    fn writes_are_numbered_and_a_progress_line_leaves_the_earlier_writes() {
        let mut writes = Writes::for_session(None, &session(7, Some(1)));
        assert_eq!(writes.add(&[progress(1, "reading"), Msg::new("heard").int("job", 2)], 0), 1);
        assert_eq!(writes.add(&[Msg::new("progress").flag("started", true).int("job", 1)], 0), 2);
        assert_eq!(writes.add(&[progress(1, "writing")], 0), 3);
        assert_eq!(
            body(&writes, &[], &[]),
            "session = 8, bell = 3, writes = { \
             { n = 1, messages = { { kind = \"heard\", job = 2 } } }, \
             { n = 2, messages = { { kind = \"progress\", started = true, job = 1 } } }, \
             { n = 3, messages = { { kind = \"progress\", text = \"writing\", job = 1 } } } }, state = { }, lines = { }, jobs = { } }\n"
        );
        // a write left with nothing still says its number, so a gap is a loss
        writes.add(&[progress(1, "done")], 0);
        assert!(writes.lua(&[], &[], None).contains("{ n = 3, messages = { } }"));
    }

    #[test]
    fn a_dev_load_leaves_the_last_dev_load_alone_of_the_earlier_writes() {
        let mut writes = Writes::for_session(None, &session(7, Some(1)));
        let load = |text: &str| crate::message::dev_load(&[("WowCompanion/Style.lua".into(), text.into())], "1", 9);
        writes.add(&[load("first edit"), Msg::new("heard").int("job", 2)], 0);
        writes.add(&[load("installed")], 0);
        let lua = writes.lua(&[], &[], None);
        assert!(!lua.contains("first edit") && lua.contains("installed") && lua.contains("heard"), "{lua}");
        // kept as it was across a companion taking over
        assert_eq!(serde_json::from_slice::<Writes>(&serde_json::to_vec(&writes).unwrap()).unwrap(), writes);
    }

    /// An ask's dev_load, as src/strip.rs sends one: answered under `id`, due at `due`.
    fn ask_load(id: &str, bytes: usize, due: u64) -> Msg {
        crate::message::dev_load(&[("WowCompanion/Style.lua".into(), "x".repeat(bytes))], id, due)
    }

    #[test]
    fn a_dev_load_leaves_the_inbox_once_the_game_answers_and_the_inbox_is_back_to_its_size() {
        let ordinary = |writes: &mut Writes| {
            writes.add(&[Msg::new("heard").int("job", 2)], 0);
            writes.add(&[progress(1, "reading")], 0);
        };
        let mut writes = Writes::for_session(None, &session(7, Some(1)));
        ordinary(&mut writes);
        let baseline = writes.lua(&[], &[], None).len();
        assert_eq!(writes.add(&[ask_load("42", 1 << 20, 9)], 0), 3);
        // until the game answers, it waits for the game's slot like any write
        writes.add(&[Msg::new("stopped")], 0);
        assert!(writes.lua(&[], &[], None).len() > baseline + (1 << 20));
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
             { n = 6, messages = { { kind = \"read\", key = \"42\" } } } }, state = { }, lines = { }, jobs = { } }\n"
        );
        assert!(writes.lua(&[], &[], None).len() < baseline + 300, "the inbox is back to its size, give or take three numbered writes");
    }

    #[test]
    fn ordinary_messages_are_written_exactly_as_before_and_an_answer_keeps_what_came_after_its_ask() {
        let sequence = [
            vec![Msg::new("heard").int("job", 2)],
            vec![crate::message::Line::new("l1", "claude", "Done").msg(true).msg("andThen", Msg::new("press"))],
            vec![Msg::new("lua").text("code", "x()").int("job", 2)],
        ];
        let mut plain = Writes::for_session(None, &session(7, Some(1)));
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
        let mut writes = Writes::for_session(None, &session(7, Some(1)));
        writes.add(&[ask_load("42", 10, 100), Msg::new("heard").int("job", 2)], 99);
        writes.add(&[Msg::new("stopped")], 100);
        assert!(writes.lua(&[], &[], None).contains("dev_load"), "due at 100: still run at 100");
        writes.add(&[Msg::new("stopped")], 101);
        let lua = writes.lua(&[], &[], None);
        assert!(!lua.contains("dev_load") && lua.contains("heard"), "{lua}");
        let back = serde_json::from_slice::<Writes>(&serde_json::to_vec(&writes).unwrap()).unwrap();
        assert_eq!(back, writes);
    }

    #[test]
    fn the_inbox_carries_the_ledgers_lines_and_jobs_and_is_never_empty() {
        let line = crate::message::Line::new("l1", "you", "hi").msg(false);
        let job = crate::message::job_entry(5, "l1", crate::message::State::Running);
        assert_eq!(
            body(&Writes::default(), &[line], &[job]),
            "session = 0, bell = 0, writes = { }, state = { }, lines = { { kind = \"log\", slot = \"l1\", n = 0, who = \"you\", text = \"hi\" } }, \
             jobs = { { job = 5, slot = \"l1\", state = \"running\" } } }\n"
        );
        assert!(Writes::default().lua(&[], &[], None).contains("WowCompanion_Mail = { written = "));
    }

    /// A session's writes, as `Session::key` and `number` name it: `loads` in
    /// Link's save, the game started at `game` (None: closed).
    fn session(loads: u64, game: Option<u64>) -> Session {
        Session { account: None, loads, began: 0, game, actions: Default::default() }
    }

    fn settle(kept: &Writes, now: &Session) -> Writes {
        Writes::for_session(Some(kept.clone()), now)
    }

    fn sent_in(at: &Session, count: u64) -> Writes {
        let mut writes = Writes::for_session(None, at);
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
        let writes = serde_json::from_slice::<Writes>(&serde_json::to_vec(&writes).unwrap()).unwrap();
        let mut next = session(8, Some(100));
        next.actions.insert(("main".into(), 1));
        assert_eq!(writes.receipts(&next).filter_map(|(id, why)| why.map(|_| id.clone())).collect::<Vec<_>>(), [("main".into(), 2)]);
        next.account = Some(crate::session::Mailbox { account: crate::context::Account("another".into()), id: "Player-B".into() });
        assert_eq!(writes.receipts(&next).filter(|(_, why)| why.is_some()).count(), 2);
        next.account = None;
        next.loads = 7;
        assert_eq!(writes.receipts(&next).filter(|(_, why)| why.is_some()).count(), 2);
    }

    #[test]
    fn a_missing_cursor_cannot_relabel_mail_or_share_an_equal_load_count() {
        let account = |name: &str| {
            let mut now = session(7, Some(100));
            now.account = Some(crate::session::Mailbox {
                account: crate::context::Account(name.into()), id: format!("Player-{name}"),
            });
            now
        };
        let a = account("A");
        let mut writes = Writes::for_session(None, &a);
        writes.add(&[Msg::new("notice").text("text", "private")], 0);
        assert!(writes.lua(&[], &[], None).contains(r#"owner = "Player-A""#));
        let b = settle(&writes, &account("B"));
        assert_eq!(messages(&b), 0);
        assert!(!b.lua(&[], &[], None).contains("private"));
        let restored = Writes::for_session(None, &a);
        let mail = restored.lua(&[Msg::new("log").text("text", "private")], &[], None);
        assert!(mail.contains(r#"owner = "Player-A""#));
        assert_eq!(mail.matches("private").count(), 1);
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
        assert_eq!((&now.session, now.session.number, now.writes.len(), messages(&now)), (&relaunched.key(), 8, 15, 0));
        assert!(now.lua(&[], &[], None).contains("session = 8, bell = 15,"), "the game takes the count and runs nothing");
        let mut next = now;
        assert_eq!(next.add(&[Msg::new("stopped")], 0), 16, "the next write is one the game asks for");
    }

    #[test]
    fn a_reload_starts_its_writes_anew() {
        let before = sent_in(&session(7, Some(100)), 15);
        let now = settle(&before, &session(8, Some(100)));
        assert_eq!((now.session.number, now.writes.len()), (9, 0));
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
        assert_eq!((reopened.session.number, reopened.writes.len(), messages(&reopened)), (8, 15, 0));
        // a logout saves the count: the next process is a new number, its writes anew
        let logged_out = settle(&sent_in(&crashed, 15), &session(8, None));
        let opened = settle(&logged_out, &session(8, Some(300)));
        assert_eq!((opened.session.number, opened.writes.len()), (9, 0));
    }

    #[test]
    fn the_writes_survive_a_round_trip_through_their_file() {
        let mut writes = Writes::for_session(None, &session(7, Some(1)));
        writes.add(&[progress(1794631367206, "a \"quoted\"\nline"), Msg::new("stopped")], 0);
        writes.add(&[], 0);
        let back = serde_json::from_slice::<Writes>(&serde_json::to_vec(&writes).unwrap()).unwrap();
        assert_eq!(back, writes);
    }

    #[test]
    fn failed_read_preserves_the_inbox_and_next_write() {
        let dir = env::temp_dir().join(format!("wc-inbox-read-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("inbox.json");
        assert!(kept(&path).unwrap().is_none());
        let original = sent_in(&session(7, Some(100)), 20);
        fs::write(&path, serde_json::to_vec(&original).unwrap()).unwrap();
        #[cfg(windows)]
        {
            use std::os::windows::fs::OpenOptionsExt;
            let _held = fs::File::options().read(true).share_mode(0).open(&path).unwrap();
            assert!(kept(&path).is_err());
        }
        assert!(kept(&dir).is_err());
        let mut next = kept(&path).unwrap().unwrap();
        assert_eq!(next.add(&[progress(3, "again")], 0), 21);
        for bad in ["{", "{}", r#"{"number":8,"session":"7|1","writes":[]}"#] {
            fs::write(&path, bad).unwrap();
            assert_eq!(kept(&path).unwrap_err().kind(), io::ErrorKind::InvalidData);
            assert_eq!(fs::read_to_string(&path).unwrap(), bad);
        }
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_file_is_replaced_whole() {
        let dir = env::temp_dir().join(format!("wc-inbox-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("Mail.lua");
        fs::write(&path, "old").unwrap();
        replace(&path, b"new").unwrap();
        assert_eq!(fs::read_to_string(&path).unwrap(), "new");
        assert_eq!(fs::read_dir(&dir).unwrap().count(), 1, "no temporary file left behind");
        let _ = fs::remove_dir_all(dir);
    }
}
