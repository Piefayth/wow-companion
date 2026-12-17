//! One writer owns Mail and its bells from takeover through shutdown.
//! inbox.json commits numbered live batches and held values. Mail is a
//! projection of that record and the ledger. A failed projection leaves work
//! for the writer, never an event batch to append a second time.

use std::{fs, io, path::{Path, PathBuf}, sync::{atomic::Ordering, Mutex}, time::{SystemTime, UNIX_EPOCH}};
use crate::{bells::{self, SLOTS}, context::LINK};
use wow_companion_voice as voice;
use wow_companion_settings::replace_file;
use crate::message::{self, Msg};
use crate::session::{Cursor, Fact, Key, Session};
use crate::ledger;

/// The mailbox addon's folder in AddOns; the inbox is its `Mail.lua`.
pub(crate) const EMPTY: &[u8] = b"WowCompanion_Mail = {}\n";
pub(crate) const MAILBOX: &str = "WowCompanion_Mailbox";
pub(crate) const PANEL_PREFIX: &str = "panel.";

pub(crate) fn path(addons: &Path) -> PathBuf {
    addons.join(MAILBOX).join("Mail.lua")
}

static STREAM: Mutex<Option<Join>> = Mutex::new(None);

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
    *STREAM.lock().unwrap_or_else(|p| p.into_inner()) = join;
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

    // Check the installation at render time.
    fn lua(&self) -> Option<String> {
        let build = crate::context::stream_build(&self.addons).ok()?;
        Some(format!("m.stream = {{ v = m.v, build = {}, generation = {}, capacity = {}, next_slot = {}, next_seq = {} }}\n",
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
    /// Unissued work for this owner and game process. An empty batch wakes
    /// Link for held state that could not be published before the reload.
    #[serde(skip_serializing_if = "Option::is_none")]
    pending: Option<Vec<Msg>>,
    /// The asks still unanswered (`Msg::answer`): the read each is answered
    /// under, and the write it rode in.
    asks: std::collections::BTreeMap<String, u32>,
    /// One exhaustion alert per destination.
    #[serde(default)]
    alerted: bool,
    /// Every key keeps its winning revision, including a retired key.
    #[serde(default)]
    held: std::collections::BTreeMap<String, Held>,
}

#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
struct Held {
    v: u64,
    lua: Option<String>,
}

/// How a held value reaches the game, stated by its producer as it holds it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) enum Delivery {
    /// A changed value wakes the game now: a write of its own, a bell, a slot.
    Wake,
    /// A changed value is published in Mail and reaches the game with the next
    /// write or load, spending no bell or slot of its own.
    Ride,
}

/// What a batch's held values need: nothing, a new record and Mail without a
/// write (an equal value at a new revision, or a changed value that rides), or
/// a write (a changed value that wakes).
#[derive(Debug, PartialEq)]
enum Change { None, Quiet, Wake }

impl Writes {
    pub(crate) fn revision(&self) -> u64 {
        self.held.values().map(|h| h.v).max().unwrap_or(0)
    }

    /// Only the same load keeps issued writes. Preserve the count across
    /// a crash so the next process cannot replay them.
    fn for_session(kept: Option<Writes>, session: &Session) -> Writes {
        let key = session.key();
        match kept {
            Some(writes) if writes.session == key => writes,
            Some(writes) if writes.session.account.is_none() || writes.session.account == key.account => {
                let count = if writes.session.number == key.number { writes.writes.len() } else { 0 };
                Writes { session: key, writes: vec![Vec::new(); count], held: writes.held, ..Writes::default() }
            }
            _ => Writes { session: key, ..Writes::default() },
        }
    }

    /// Reduce once against the durable winner. Only a final change in visible
    /// content whose winning revision wakes needs a slot, even if several
    /// versions arrived together.
    fn reduce(&mut self, batch: &[Pending]) -> io::Result<Change> {
        let mut before = std::collections::BTreeMap::new();
        for item in batch {
            let Pending::Hold(key, value, v, delivery, _) = item else { continue };
            if !(1..1 << 53).contains(v) {
                return Err(io::Error::other("held revision outside Lua's exact range"));
            }
            let was = self.held.get(key);
            if was.is_some_and(|old| old.v > *v) { continue }
            let lua = value.as_ref().map(Msg::lua);
            if let Some(old) = was.filter(|old| old.v == *v) {
                if old.lua != lua { return Err(io::Error::other("conflicting values for one revision")); }
                continue;
            }
            before.entry(key).or_insert_with(|| (was.and_then(|old| old.lua.clone()), *delivery)).1 = *delivery;
            self.held.insert(key.clone(), Held { v: *v, lua });
        }
        Ok(if before.is_empty() { Change::None }
            else if before.into_iter().any(|(key, (old, delivery))| delivery == Delivery::Wake && self.held[key].lua != old) { Change::Wake }
            else { Change::Quiet })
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
    fn append<'a>(&mut self, messages: impl IntoIterator<Item = &'a Msg>, now: u64) -> u32 {
        let n = self.writes.len() as u32 + 1;
        let mut write = Vec::new();
        for msg in messages {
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
        self.append(messages, now)
    }

    #[cfg(test)]
    fn lua(&self, lines: &[Msg], jobs: &[Msg], stream: Option<&str>) -> String {
        self.lua_at(lines, jobs, stream, 0, 0)
    }

    fn lua_at(&self, lines: &[Msg], jobs: &[Msg], stream: Option<&str>, written: u128, set: u64) -> String {
        // The save describes the preceding load. Check the running Link when
        // Mail executes, leaving only the position header on a mismatch.
        let version = crate::wire::VERSION;
        let stream = stream.unwrap_or_default();
        let owner = self.session.account.as_ref().map(|m| message::lua_string(&m.id)).unwrap_or_else(|| "nil".into());
        let list = |items: Vec<String>| if items.is_empty() { "{ }".to_string() } else { format!("{{ {} }}", items.join(", ")) };
        let writes: Vec<String> = self
            .writes
            .iter()
            .enumerate()
            .map(|(at, write)| format!("{{ n = {}, messages = {} }}", at + 1, list(write.iter().map(|Kept(_, lua, _)| lua.clone()).collect())))
            .collect();
        format!(
            "WowCompanion_Mail = {{ set = {set}, session = {}, bell = {},\n\
             v = {version}, written = {written}, owner = {owner} }}\n\
             local m = WowCompanion_Mail\n\
             if not WC.Wire or WC.Wire.Version ~= m.v then return end\n\
             {stream}m.writes = {}\nm.state = {}\nm.lines = {}\nm.jobs = {}\n",
            self.session.number,
            self.writes.len(),
            list(writes),
            list(self.held.iter().map(|(key, held)| format!("{{ key = {}, v = {}, msg = {} }}",
                message::lua_string(key), held.v, held.lua.as_deref().unwrap_or("false"))).collect()),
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
    if !(1..1 << 53).contains(&writes.session.number) || writes.held.values().any(|h| !(1..1 << 53).contains(&h.v))
        || writes.writes.len() > SLOTS as usize
        || writes.pending.is_some() && (writes.session.account.is_none() || writes.session.game.is_none())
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
        None => {
            if read_mail(addons)? != EMPTY {
                return Err(io::Error::other("Mail exists without inbox.json; recover the journal before publishing"));
            }
            (None, None)
        }
        Some(record) => {
            let mut old = record.body;
            validate(&path, &old)?;
            Publication::read(&read_mail(addons)?, &old)?;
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
    // Establish journal compatibility independently of the running client.
    prepare(local, addons, &Session::saved(addons)?, agents)?;
    Session::now(addons).map(drop)
}

/// Re-read under exclusive ownership. Both original files must be recoverable
/// before either replacement. A mixed pair after a crash follows the same path.
pub(crate) fn recover(addons: &Path, agents: bool, runs: &[(u64, String, u32)], outlet: ledger::Outlet)
    -> io::Result<(Vec<crate::message::Line>, Vec<String>, Writer)>
{
    open(&mut Disk::new(addons), agents, runs, outlet)
}

fn open(disk: &mut Disk<'_>, agents: bool, runs: &[(u64, String, u32)], outlet: ledger::Outlet)
    -> io::Result<(Vec<crate::message::Line>, Vec<String>, Writer)>
{
    let addons = disk.addons;
    let session = disk.session()?;
    let Recovery { ledger, old, backup } = prepare(&wow_companion_settings::made_dir()?, addons, &session, agents)?;
    for snapshot in [ledger.backup.as_ref(), backup.as_ref()].into_iter().flatten() { snapshot.save()?; }
    let mut recorded = old.as_ref().map(|w| w.actions.clone()).unwrap_or_default();
    if let Some(batch) = old.as_ref().and_then(|w| w.pending.as_ref()) {
        recorded.extend(batch.iter().filter_map(Msg::action_receipt));
    }
    let (lines, queued) = ledger.open(agents, runs, &recorded, outlet)?;
    if backup.is_some() && let Some(old) = old.as_ref() { keep(old)?; }
    let mut writer = Writer::default();
    if let Completion::Repair(err) = writer.step(disk, &[], |_| true)? {
        ledger::mailbox_problem(Some(err.to_string()));
    }
    Ok((lines, queued, writer))
}

fn keep(writes: &Writes) -> io::Result<()> {
    ledger::disk::write(&state()?, writes)
}

/// The revision the inbox.json in `local` (the companion's folder) holds for
/// `key` (0 for none) and its value as the game reads it (`Msg::lua`): where
/// the panels carrier starts a slot (src/turn/draft.rs `start`).
pub(crate) fn held_of(local: &Path, key: &str) -> io::Result<(u64, Option<String>)> {
    Ok(kept(&local.join("inbox.json"))?.and_then(|mut writes| writes.held.remove(key).map(|held| (held.v, held.lua))).unwrap_or((0, None)))
}

/// A test's inbox.json in `local`, holding `value` as `key` at revision `v`.
#[cfg(test)]
pub(crate) fn hold_in(local: &Path, key: &str, value: Msg, v: u64) {
    let session = Session { account: None, loads: 1, began: 0, game: None, actions: Default::default() };
    let mut writes = Writes::for_session(None, &session);
    writes.reduce(&[Pending::Hold(key.into(), Some(value), v, Delivery::Ride, None)]).unwrap();
    ledger::disk::write(&local.join("inbox.json"), &writes).unwrap();
}

/// External operations only. The harness supplies the same boundary as Disk.
pub(crate) trait Io {
    /// The game's UI session as its save says now.
    fn session(&mut self) -> io::Result<Session>;
    /// inbox.json, validated; None when there is none.
    fn load(&mut self) -> io::Result<Option<Writes>>;
    fn keep(&mut self, writes: &Writes) -> io::Result<()>;
    fn read_mail(&self) -> io::Result<Vec<u8>>;
    fn write_mail(&mut self, bytes: &[u8]) -> io::Result<()>;
    /// The stream's join cursor as Lua, when a live writer matches `key`.
    fn stream(&mut self, key: &crate::session::Key) -> Option<String>;
    /// A numbered stream advertisement has been published and rung.
    fn joined(&mut self, number: u64);
    /// Bell `n` of `set` reads as rung (a sound in its file).
    fn rung(&self, set: u64, n: u32) -> io::Result<bool>;
    fn outcome(&mut self, msg: &Msg, result: Result<u32, &str>);
    fn ring(&mut self, set: u64, n: u32) -> io::Result<()>;
    /// Keep exactly the committed prefix of this set.
    fn empty(&mut self, set: u64, count: u32) -> io::Result<()>;
    /// The pad's alert: nothing can reach the game to say what it must.
    fn alert(&mut self);
    fn bind(&mut self, session: &Session) -> io::Result<()>;
    fn settle_ledger(&mut self, session: &Session, receipts: Vec<(&(String, u64), Option<&'static str>)>) -> io::Result<()>;
    /// The ledger's unsaved lines and its jobs.
    fn mail(&mut self) -> (Vec<Msg>, Vec<Msg>);
    fn cursor_problem(&mut self, error: Option<String>);
    fn paused(&mut self, paused: bool);
    fn note(&mut self, kind: &str, text: &str);
    /// Unix time: seconds, milliseconds.
    fn now(&self) -> (u64, u128);
    /// What the last step read has changed since: a failed step's retry.
    fn changed(&self) -> bool;
}

pub(crate) struct Disk<'a> {
    addons: &'a Path,
    identity: fn(&Path) -> crate::game::Identity,
    stamp: Option<crate::session::Stamp>,
    journal: Option<SystemTime>,
    cursor: Option<Join>,
}

fn modified() -> Option<SystemTime> {
    fs::metadata(state().ok()?).ok()?.modified().ok()
}

impl<'a> Disk<'a> {
    pub(crate) fn new(addons: &'a Path) -> Self {
        Self { addons, identity: crate::game::identity, stamp: None, journal: modified(),
            cursor: STREAM.lock().unwrap_or_else(|p| p.into_inner()).clone() }
    }
}

impl Io for Disk<'_> {
    fn session(&mut self) -> io::Result<Session> {
        let (stamp, session) = crate::session::Stamp::observe(self.addons, self.identity);
        self.stamp = Some(stamp);
        session
    }
    fn load(&mut self) -> io::Result<Option<Writes>> { kept(&state()?) }
    fn keep(&mut self, writes: &Writes) -> io::Result<()> {
        keep(writes)?;
        self.journal = modified();
        Ok(())
    }
    fn read_mail(&self) -> io::Result<Vec<u8>> { read_mail(self.addons) }
    fn write_mail(&mut self, bytes: &[u8]) -> io::Result<()> { replace_file(path(self.addons), bytes) }
    fn stream(&mut self, key: &crate::session::Key) -> Option<String> {
        self.cursor.as_ref().filter(|j| j.matches(self.addons, key)).and_then(Join::lua)
    }
    fn joined(&mut self, number: u64) {
        if let Some(j) = &self.cursor { (j.on_write)(number) }
    }
    fn outcome(&mut self, msg: &Msg, result: Result<u32, &str>) {
        let label = msg.lua().chars().take(200).collect::<String>();
        match result {
            Ok(n) => self.note("send", &format!("committed {n}: {label}")),
            Err(why) => {
                self.note("refused", &format!("{why}: {label}"));
                if let Some((slot, n)) = msg.action_receipt() {
                    ledger::withheld(&slot, n, &format!("did not run because {why}"));
                }
            }
        }
    }
    fn rung(&self, set: u64, n: u32) -> io::Result<bool> {
        bells::rung(&self.addons.join(LINK).join("Signals").join(bells::bell_name(set, n)))
    }
    fn ring(&mut self, set: u64, n: u32) -> io::Result<()> {
        bells::ring(&self.addons.join(LINK).join("Signals").join(bells::bell_name(set, n)))
    }
    fn empty(&mut self, set: u64, count: u32) -> io::Result<()> {
        bells::clear_suffix(&self.addons.join(LINK).join("Signals"), set, count)
    }
    fn alert(&mut self) { voice::ALERT.store(true, Ordering::SeqCst) }
    fn bind(&mut self, session: &Session) -> io::Result<()> { crate::ledger::bind(session) }
    fn settle_ledger(&mut self, session: &Session, receipts: Vec<(&(String, u64), Option<&'static str>)>) -> io::Result<()> {
        crate::ledger::settle(session, receipts.into_iter())
    }
    fn mail(&mut self) -> (Vec<Msg>, Vec<Msg>) { crate::ledger::running_mail() }
    fn cursor_problem(&mut self, error: Option<String>) { ledger::cursor_problem(error) }
    fn paused(&mut self, paused: bool) { ledger::pause_delivery(paused) }
    fn note(&mut self, kind: &str, text: &str) { crate::audit::note(kind, "", text) }
    fn now(&self) -> (u64, u128) {
        let d = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default();
        (d.as_secs(), d.as_millis())
    }
    fn changed(&self) -> bool {
        self.journal != modified() || self.stamp.as_ref().is_some_and(|s| s.changed(self.addons, crate::game::latest()))
    }
}

/// What runs on the sender once inbox.json keeps the hold it travels with,
/// whether or not that hold changed what inbox.json holds.
pub(crate) type Then = Box<dyn FnOnce() + Send>;

pub(crate) enum Pending {
    Event(Option<Key>, Msg),
    /// A key's value (None: no value) at its owner's revision, delivered as
    /// stated, and what runs once inbox.json keeps it.
    Hold(String, Option<Msg>, u64, Delivery, Option<Then>),
    Observed(Fact),
    Refresh,
}

/// An error before commit leaves the inputs pending. After commit the only
/// work left is projecting the journal and completing its bells.
pub(crate) enum Completion {
    Done,
    Repair(io::Error),
}

fn read_mail(addons: &Path) -> io::Result<Vec<u8>> {
    match fs::read(path(addons)) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(EMPTY.into()),
        result => result,
    }
}

// Only a successful rename advances the rotation. A journal can be many
// destinations ahead after failed replacements. Recover from Mail itself.
#[derive(Clone, Copy, Default)]
struct Publication {
    set: u64,
    session: u64,
    bell: u32,
}

impl Publication {
    fn read(bytes: &[u8], journal: &Writes) -> io::Result<Self> {
        if bytes == EMPTY { return Ok(Self::default()) }
        let header = || {
            let line = std::str::from_utf8(bytes.split(|b| *b == b'\n').next()?).ok()?;
            let (set, rest) = line.strip_prefix("WowCompanion_Mail = { set = ")?.split_once(", session = ")?;
            let (session, bell) = rest.split_once(", bell = ")?;
            let p = Self { set: set.parse().ok()?, session: session.parse().ok()?, bell: bell.strip_suffix(',')?.parse().ok()? };
            (p.set < bells::SETS && p.bell <= SLOTS && (1..1 << 53).contains(&p.session)).then_some(p)
        };
        let p = header().ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "invalid Mail.lua publication"))?;
        if (p.session, p.bell as usize) > (journal.session.number, journal.writes.len()) {
            return Err(io::Error::other("Mail.lua ahead of inbox.json"));
        }
        Ok(p)
    }

    fn set_for(self, session: u64) -> u64 {
        if self.session == session || self.bell == 0 { self.set } else { (self.set + 1) % bells::SETS }
    }
}

#[derive(Default)]
pub(crate) struct Writer {
    // A failed projection must still remember the committed position.
    committed: Option<(Key, usize, u64)>,
    set: Option<u64>,
    verified: u32,
    advertised: Option<Key>,
    compatible: Option<Key>,
    // Capture can precede the new save. No second frame is guaranteed.
    waiting: Option<Fact>,
}

impl Writer {
    pub(crate) fn revision(&self) -> u64 {
        self.committed.as_ref().map_or(0, |(_, _, v)| *v)
    }

    pub(crate) fn step(&mut self, io: &mut impl Io, batch: &[Pending], allow: fn(&Msg) -> bool) -> io::Result<Completion> {
        let session = io.session()?;
        let key = session.key();
        let mut old = io.load()?;
        if let Some((last, n, v)) = &self.committed
            && old.as_ref().is_none_or(|w| w.session != *last || w.writes.len() != *n || w.revision() != *v)
        {
            return Err(io::Error::other("inbox.json changed outside the writer; restore the journal"));
        }
        if let Some(saved) = &old {
            if saved.session.account.is_some() && saved.session.account != key.account {
                return Err(io::Error::other("inbox belongs to another Link account"));
            }
            if saved.session.number > key.number {
                return Err(io::Error::other("Link save went backwards; restore the matching save"));
            }
        }
        io.bind(&session)?;
        let changed = old.as_ref().is_none_or(|w| w.session != key);
        if changed && let Some(old) = &old {
            io.settle_ledger(&session, old.receipts(&session).collect())?;
        }
        let pending = old.as_mut().and_then(|w| w.pending.take().map(|batch| (w.session.game == key.game, batch)));
        let mut writes = Writes::for_session(old, &session);
        let mut discarded = Vec::new();
        if self.committed.is_none() {
            writes.held.retain(|key, held| {
                let (Some(slot), Some(lua)) = (key.strip_prefix(PANEL_PREFIX), &held.lua) else { return true };
                if crate::wire::held_panel(slot, held.v, lua) { return true }
                discarded.push(key.clone());
                false
            });
        }
        let held = writes.reduce(batch)?;
        let count = writes.writes.len() as u32;
        let mut wake = false;
        if changed { io.cursor_problem(None); }
        let mut waiting: Option<&Fact> = None;
        let observed = batch.iter().filter_map(|item| match item {
            Pending::Observed(fact) => Some(fact),
            _ => None,
        });
        for fact in self.waiting.iter().chain(observed) {
            if Some(fact.game) != key.game || fact.session < key.number || key.account.as_ref().is_some_and(|a| a.id != fact.owner) { continue }
            if fact.session > key.number || key.account.is_none() {
                if waiting.is_none_or(|old| (old.session, old.cursor) < (fact.session, fact.cursor)) {
                    waiting = Some(fact);
                }
                continue;
            }
            self.compatible = (fact.version == crate::wire::VERSION).then(|| key.clone());
            if self.compatible.is_none() { continue }
            let Cursor::Proof(count_read) = fact.cursor else { continue };
            let read = count_read.unwrap_or(0);
            io.cursor_problem((read > count).then(|| format!(
                "Link read {read} in session {}, journal has {count}. Restore the matching inbox.json or reload to start a new session.", key.number)));
            wake |= read == count;
        }
        // A report ahead of the save already proves the previous UI has gone.
        let paused = key.account.is_some() && key.game.is_some()
            && (waiting.is_some() || self.compatible.as_ref() != Some(&key));
        io.paused(paused);
        let unavailable = if key.game.is_none() { Some("game closed") }
            else if key.account.is_none() { Some("save the owner with /reload") }
            else if count == SLOTS { Some("all bells spent; reload") }
            else { None };
        let mut accepted = Vec::new();
        let mut results = Vec::new();
        let mut alert = false;
        let held_back = pending.iter().flat_map(|(same, items)| items.iter().map(move |msg| (*same, msg)));
        let incoming = batch.iter().filter_map(|item| match item {
            Pending::Event(destination, msg) => Some((destination.as_ref() == Some(&key), msg)),
            _ => None,
        });
        for (same, msg) in held_back.chain(incoming) {
            let refusal = if !same { Some("destination changed or unknown") }
                else if paused {
                    writes.pending.get_or_insert_default().push(msg.clone());
                    continue
                } else if let Some(reason) = unavailable {
                    alert |= count == SLOTS && key.game.is_some() && !writes.alerted;
                    Some(reason)
                } else if message::progress_job(msg).is_some() && count + PROGRESS_STOP >= SLOTS {
                    Some("last bells reserved for replies")
                } else if !allow(msg) { Some("authorization withdrawn") }
                else { accepted.push(msg); None };
            results.push((msg, refusal));
        }
        let resuming = matches!(pending, Some((true, _)));
        if paused && (resuming || held != Change::None) { writes.pending.get_or_insert_default(); }
        let stream = if paused { None } else { io.stream(&key) };
        let opening = stream.is_some() && self.advertised.as_ref() != Some(&key);
        let append = !paused && unavailable.is_none()
            && (held == Change::Wake || resuming || wake || opening || !accepted.is_empty());
        if append { writes.append(accepted, io.now().0); }
        writes.alerted |= alert;
        if changed || append || alert || held != Change::None || !discarded.is_empty()
            || pending.as_ref().map(|(_, msgs)| msgs) != writes.pending.as_ref() {
            io.keep(&writes)?;
            for key in discarded {
                eprintln!("inbox.json: discarded invalid held panel {key}");
            }
        } else if self.committed.is_some() && !batch.is_empty() && batch.iter().all(|p| matches!(p, Pending::Hold(..))) {
            return Ok(Completion::Done);
        }
        self.committed = Some((key.clone(), writes.writes.len(), writes.revision()));
        if changed { self.set = None; }
        self.waiting = waiting.cloned();
        if opening && append { self.advertised = Some(key); }
        if alert { io.alert(); }
        for (msg, why) in results {
            io.outcome(msg, why.map_or(Ok(count + 1), Err));
        }
        if paused { return Ok(Completion::Done) }
        Ok(match self.project(io, &writes, stream.as_deref()) {
            Ok(()) => Completion::Done,
            Err(error) => Completion::Repair(error),
        })
    }

    fn project(&mut self, io: &mut impl Io, writes: &Writes, stream: Option<&str>) -> io::Result<()> {
        let key = &writes.session;
        let bell = writes.writes.len() as u32;
        let set = if let Some(set) = self.set { set } else {
            let previous = Publication::read(&io.read_mail()?, writes)?;
            let set = previous.set_for(key.number);
            // A new load may already be waiting on the first ring of a late
            // publication. Finish that wake before retiring its Mail, even
            // across takeover. A zero-write file never consumes a set.
            if key.game.is_some() && previous.set != set && !io.rung(previous.set, 1)? {
                io.ring(previous.set, 1)?;
            }
            io.empty(set, if previous.set == set { previous.bell } else { 0 })?;
            io.empty((set + 1) % bells::SETS, 0)?;
            if key.game.is_none() { io.empty((set + 2) % bells::SETS, 0)?; }
            self.verified = 0;
            self.set = Some(set);
            set
        };
        let (lines, jobs) = io.mail();
        let mail = key.account.as_ref().map(|_| writes.lua_at(&lines, &jobs, stream, io.now().1, set));
        // Even takeover and repair authorize exactly one whole-file replacement.
        let current = io.session()?;
        if current.key() != *key {
            return Err(io::Error::new(io::ErrorKind::Interrupted, "destination changed before publication"));
        }
        io.write_mail(mail.as_ref().map_or(EMPTY, |s| s.as_bytes()))?;
        if key.game.is_none() || key.account.is_none() { return Ok(()) }
        while self.verified < bell {
            let n = self.verified + 1;
            if !io.rung(set, n)? {
                io.ring(set, n)?;
                io.note("bell", &format!("rang {}", bells::bell_name(set, n)));
            }
            self.verified = n;
        }
        if stream.is_some() && self.advertised.as_ref() == Some(key) {
            io.joined(key.number);
        }
        Ok(())
    }
}

/// The final 14 bells are reserved for replies.
const PROGRESS_STOP: u32 = 14;

pub(crate) fn sent(addons: &Path, session: &Session) -> Option<(u64, u32)> {
    let journal = kept(&state().ok()?).ok()??;
    let p = Publication::read(&read_mail(addons).ok()?, &journal).ok()?;
    (journal.session == session.key() && p.session == session.number() && p.bell as usize == journal.writes.len())
        .then_some((p.set, p.bell))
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
        let signals = addons.join(LINK).join("Signals");
        fs::create_dir_all(&signals).unwrap();
        for set in 0..bells::SETS {
            for n in 1..=SLOTS { fs::write(signals.join(bells::bell_name(set, n)), []).unwrap(); }
        }
        let outlet = ledger::Outlet { retire: |_,_,_| {}, changed: || {}, post: |_,_| {}, numbered: |_, _| unreachable!() };
        let start = || open(&mut Disk { identity: |_| crate::game::Identity::None, ..Disk::new(&addons) }, true, &[], outlet);
        let ledger = local.join("ledger.json");
        let inbox = local.join("inbox.json");
        let json = |path: &Path| serde_json::from_slice::<serde_json::Value>(&fs::read(path).unwrap()).unwrap();
        start().unwrap();
        let initial = fs::read(&ledger).unwrap();
        assert!(ledger::dictate(123).unwrap());
        let at = std::time::Instant::now();
        let (job, ..) = crate::jobs::released(voice::Slot::MAIN, at, at);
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
        let ui = Session::saved(&addons).unwrap();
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
        let mail = super::path(&addons);
        fs::write(&mail, "WowCompanion_Mail = { session = 8 }").unwrap();
        rejected(&book, &journal);
        fs::write(&mail, "WowCompanion_Mail = { set = 0, session = 8, bell = 3,\n}").unwrap();
        rejected(&book, &journal);
        fs::write(&mail, EMPTY).unwrap();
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
        assert!(prepare(&local, &addons, &ui, true).is_err());
        fs::remove_file(ledger.with_extension("json.bak")).unwrap();
        prepare(&local, &addons, &ui, true).unwrap();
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
        let mut writes = kept(&inbox).unwrap().unwrap();
        let flat = Msg::new("panel").text("slot", "").int("rev", 1).int("page", 1)
            .int("job", 0).int("writer", 0).text("to", "item:1");
        let (valid, _) = crate::wire::panel("l1", 2, 1, 0, 0, &serde_json::json!({"to":"item:2"})).unwrap();
        writes.reduce(&[
            Pending::Hold("panel.".into(), Some(flat), 1, Delivery::Ride, None),
            Pending::Hold("panel.l1".into(), Some(valid.clone()), 2, Delivery::Ride, None),
        ]).unwrap();
        keep(&writes).unwrap();
        start().unwrap();
        let cleaned = fs::read(&inbox).unwrap();
        assert_eq!(held_of(&local, "panel.").unwrap(), (0, None));
        assert_eq!(held_of(&local, "panel.l1").unwrap(), (2, Some(valid.lua())));
        let rendered = fs::read_to_string(&mail).unwrap();
        assert!(!rendered.contains("item:1") && rendered.contains(&valid.lua()));
        start().unwrap();
        assert_eq!(fs::read(&inbox).unwrap(), cleaned);
        assert_eq!(json(&ledger), after);
        crate::session::before_watch(None, || panic!("queued cancellation read the session"), || {
            assert!(!ledger::cancel("", 42).unwrap().is_empty());
        });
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
        assert!(live.contains(r#"stream = { v = m.v, build = "a-b", generation = 7, capacity = 8192, next_slot = 12, next_seq = 5 }"#));
        crate::install::stamp(&join.addons, "b-c").unwrap();
        assert!(render().contains(r#"stream = { v = m.v, build = "b-c", generation = 7, capacity = 8192, next_slot = 12, next_seq = 5 }"#));
        crate::install::stamp(&join.addons, "").unwrap();
        assert!(!render().contains("stream"));
        fs::remove_file(join.addons.join(crate::context::AGENT).join(OWNER)).unwrap();
        crate::install::stamp(&join.addons, "agent-off").unwrap();
        assert!(!render().contains("stream"));
        fs::remove_dir_all(&join.addons).unwrap();
        assert!(!writes.lua(&[], &[], None).contains("stream"));
        assert!(!serde_json::to_string(&writes).unwrap().contains("stream"));
    }

    fn mail_fixture(session: u64, bell: u32, content: &str) -> String {
        format!("WowCompanion_Mail = {{ set = 0, session = {session}, bell = {bell},\n\
            v = {}, written = 0, owner = nil }}\nlocal m = WowCompanion_Mail\n\
            if not WC.Wire or WC.Wire.Version ~= m.v then return end\n{content}", crate::wire::VERSION)
    }

    #[test]
    fn mail_exposes_only_its_position_until_the_loaded_link_matches() {
        let mut w = sent_in(&session(7, Some(1)), 1);
        let panel = crate::wire::panel("", 1, 1, 0, 0, &serde_json::json!({"to":"item:1"})).unwrap().0;
        w.reduce(&[Pending::Hold("panel.main".into(), Some(panel), 1, Delivery::Ride, None)]).unwrap();
        let mail = w.lua(&[Msg::new("log")], &[Msg::new("job")], Some("m.stream = { v = m.v }\n"));
        let lua = mlua::Lua::new();
        lua.load("WC = {}").exec().unwrap();
        lua.globals().set("version", crate::wire::VERSION).unwrap();
        lua.globals().set("loadMail", lua.load(&mail).into_function().unwrap()).unwrap();
        lua.load(r#"
            local function refused()
                loadMail()
                local m = WowCompanion_Mail
                assert(m.v == version and m.bell == 1 and m.session == 8)
                assert(not (m.state or m.writes or m.lines or m.jobs or m.stream))
            end
            refused()
            WC.Wire = {Version = version + 1}
            refused()
            WC.Wire.Version = version
            loadMail()
            local m = WowCompanion_Mail
            assert(m.state[1].msg.body.to == "item:1" and #m.writes == 1)
            assert(#m.lines == 1 and #m.jobs == 1 and m.stream.v == version)
        "#).exec().unwrap();
    }

    fn progress(job: u64, text: &str) -> Msg {
        Msg::new("progress").text("text", text).int("job", job)
    }

    #[test]
    fn writes_are_numbered_and_a_progress_line_leaves_the_earlier_writes() {
        let mut writes = Writes::for_session(None, &session(7, Some(1)));
        assert_eq!(writes.add(&[progress(1, "reading"), Msg::new("heard").int("job", 2)], 0), 1);
        assert_eq!(writes.add(&[Msg::new("progress").flag("started", true).int("job", 1)], 0), 2);
        assert_eq!(writes.add(&[progress(1, "writing")], 0), 3);
        assert_eq!(
            writes.lua(&[], &[], None),
            mail_fixture(8, 3, "m.writes = { \
             { n = 1, messages = { { kind = \"heard\", job = 2 } } }, \
             { n = 2, messages = { { kind = \"progress\", started = true, job = 1 } } }, \
             { n = 3, messages = { { kind = \"progress\", text = \"writing\", job = 1 } } } }\nm.state = { }\nm.lines = { }\nm.jobs = { }\n")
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
            writes.lua(&[], &[], None),
            mail_fixture(8, 6, "m.writes = { { n = 1, messages = { } }, { n = 2, messages = { } }, { n = 3, messages = { } }, \
             { n = 4, messages = { { kind = \"stopped\" } } }, \
             { n = 5, messages = { { kind = \"read\", key = \"17969287765925\" } } }, \
             { n = 6, messages = { { kind = \"read\", key = \"42\" } } } }\nm.state = { }\nm.lines = { }\nm.jobs = { }\n")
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
            Writes::default().lua(&[line], &[job], None),
            mail_fixture(0, 0, "m.writes = { }\nm.state = { }\nm.lines = { { kind = \"log\", slot = \"l1\", n = 0, who = \"you\", text = \"hi\" } }\nm.jobs = { { job = 5, slot = \"l1\", state = \"running\" } }\n")
        );
        let mut w = sent_in(&session(7, Some(1)), 3);
        for set in 0..bells::SETS {
            let lua = w.lua_at(&[], &[], None, 0, set);
            let p = Publication::read(lua.as_bytes(), &w).unwrap();
            assert_eq!((p.set, p.session, p.bell), (set, 8, w.writes.len() as u32));
            w.add(&[Msg::new("heard")], 0);
        }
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
    fn retired_versions_survive_restart_and_inconsistent_history_is_rejected() {
        let mut w = sent_in(&session(7, Some(1)), 0);
        assert_eq!(w.reduce(&[Pending::Hold("k".into(), None, 3, Delivery::Wake, None)]).unwrap(), Change::Quiet);
        let mut w: Writes = serde_json::from_value(serde_json::to_value(w).unwrap()).unwrap();
        assert_eq!(w.reduce(&[Pending::Hold("k".into(), Some(Msg::new("usage")), 2, Delivery::Wake, None)]).unwrap(), Change::None);
        assert_eq!(w.revision(), 3);
        assert!(w.reduce(&[Pending::Hold("k".into(), Some(Msg::new("usage")), 3, Delivery::Wake, None)]).is_err());
        let mut bad = serde_json::to_value(&w).unwrap();
        bad["state"] = serde_json::json!({"k":{"v":2,"lua":"{}"}});
        assert!(serde_json::from_value::<Writes>(bad).is_err());
        for bad in [0, 1 << 53] {
            w.held.get_mut("k").unwrap().v = bad;
            assert!(validate(Path::new("journal"), &w).is_err());
        }
    }

    #[test]
    fn only_a_changed_value_that_wakes_needs_a_write() {
        let hold = |key: &str, text: &str, v, delivery| Pending::Hold(key.into(), Some(Msg::new("held").text("text", text)), v, delivery, None);
        let mut w = sent_in(&session(7, Some(1)), 0);
        assert_eq!(w.reduce(&[hold("panel", "a", 1, Delivery::Ride)]).unwrap(), Change::Quiet);
        assert_eq!(w.reduce(&[hold("panel", "b", 2, Delivery::Ride), hold("panel", "c", 3, Delivery::Ride)]).unwrap(), Change::Quiet);
        assert_eq!(w.reduce(&[hold("status", "s", 4, Delivery::Wake)]).unwrap(), Change::Wake);
        assert_eq!(w.reduce(&[hold("status", "s", 5, Delivery::Wake)]).unwrap(), Change::Quiet, "equal content: a new revision only");
        // a riding change never holds back a waking one, and rides with it
        assert_eq!(w.reduce(&[hold("panel", "d", 6, Delivery::Ride), hold("status", "t", 7, Delivery::Wake)]).unwrap(), Change::Wake);
        assert_eq!(w.held["panel"].v, 6);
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
        #[cfg(windows)]
        {
            use std::os::windows::fs::OpenOptionsExt;
            use wow_companion_settings::platform::transient;
            use windows::Win32::Storage::FileSystem::{FILE_SHARE_READ, FILE_SHARE_WRITE};
            for share in [FILE_SHARE_READ.0, FILE_SHARE_READ.0 | FILE_SHARE_WRITE.0] {
                let held = fs::File::options().read(true).share_mode(share).open(&path).unwrap();
                let err = replace_file(&path, b"new").unwrap_err();
                drop(held);
                assert!(transient(&err), "{err}");
                assert_eq!(fs::read(&path).unwrap(), b"old");
            }
            let original = fs::metadata(&path).unwrap().permissions();
            let mut denied = original.clone();
            denied.set_readonly(true);
            fs::set_permissions(&path, denied).unwrap();
            let err = replace_file(&path, b"new").unwrap_err();
            fs::set_permissions(&path, original).unwrap();
            assert_eq!(err.kind(), io::ErrorKind::PermissionDenied);
            assert!(!transient(&err));
        }
        replace_file(&path, b"new").unwrap();
        assert_eq!(fs::read_to_string(&path).unwrap(), "new");
        assert_eq!(fs::read_dir(&dir).unwrap().count(), 1, "no temporary file left behind");
        let _ = fs::remove_dir_all(dir);
    }
}
