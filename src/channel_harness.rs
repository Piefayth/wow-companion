//! Run the sender and writer against simulated external operations. Record
//! whole snapshots, actual bell changes and read opportunities for Link replay.

use super::{deliver_batch, Delivery, Pending};
use crate::session::Fact;
use crate::bells::{SETS, SLOTS};
use crate::inbox::{self, Io as InboxIo, Writes};
use crate::ledger::{Book, Held};
use crate::message::{Line, Msg, State};
use crate::wire::{Response, Setting};
use crate::session::{Key, Mailbox, Session};
use std::collections::{BTreeMap, BTreeSet};
use std::io;

/// A deterministic stream of numbers from a seed (SplitMix64).
struct Seeded(u64);

impl Seeded {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    fn below(&mut self, n: u64) -> u64 {
        self.next() % n
    }
}

/// One thing that happens. Messages carry a unique `id` so the world can tell
/// which process's message a file holds.
#[derive(Clone, Debug, PartialEq)]
enum Ev {
    /// An event about now.
    Now(u32),
    /// A conversation line, with an action or not.
    Line(u32, bool),
    Request(u32),
    Launch,
    Finish(u32, State),
    /// The session watcher settles the session the save now shows.
    Settle,
    /// `/reload`: the save written (the load count up; the first one also
    /// records the owner), the UI loads again in the same process.
    Reload,
    /// Reload this many times during the next Mail replacement, before rename.
    ReloadDuringMail(u64),
    /// The game process dies and is relaunched: nothing saved.
    Crash,
    /// Logout: the save written, the game closed.
    Close,
    /// The game started.
    Open,
    /// The next operation of this kind fails.
    Fail(Fault),
    /// So many events about now, one after another.
    Burst(u32),
    /// A new status held (`channel::hold`).
    Status(u32),
    /// A status made now (its revision taken) but delivered only after the next
    /// event: the heartbeat's snapshot racing a receipt's.
    StatusLate(u32),
    /// Hold status before a settings receipt in the same batch.
    Receipt(u32),
    Seen,
    SeenStale,
    Complete,
    FalseRing,
    /// A held key is no longer held (`channel::release`: the usage footer when
    /// agents go off).
    Retire,
    /// The panel file written (src/turn/draft.rs) and read by the panels
    /// reader: a page `id`, the page before it grown, or (`Closed`) closed.
    Panel(u32, Write),
    /// The panel file lost: its next write is unnumbered until the carrier
    /// numbers it past what the inbox holds or the game saved.
    PanelLost,
    /// The companion restarts while the game runs: its owners number past what
    /// inbox.json has held (`Courier::start`).
    Restart,
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Write { Page, Grow, Closed }

/// The conversation the harness's panel belongs to (the main one).
const PANEL_SLOT: &str = "";

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum Fault {
    WriteMail,
    Keep,
    Load,
    Ring,
    /// The game writing its save as a starting panels carrier reads it: the
    /// slot waits for a later pass (`draft::carry_new`).
    Save,
}

const ACCOUNT: &str = "Account";
/// WoWSim's player (tools/wowsim/world.py), so the Lua replay's Link is this owner.
const OWNER: &str = "Player-5827-00000001";

/// The PC's files, the game's save and process, the bells; and what happened.
#[derive(Default)]
struct World {
    owner: Option<String>,
    loads: u64,
    game: Option<u64>,
    next_process: u64,
    receipts: BTreeSet<(String, u64)>,
    inbox: Option<Writes>,
    mail: Vec<u8>,
    rung: BTreeSet<(u64, u32)>,
    faults: BTreeSet<Fault>,
    reloads_during_mail: u64,
    clock: u64,
    book: Book,
    /// Alerts, by the UI session they fell in.
    alerts: BTreeMap<(u64, Option<u64>), u32>,
    violations: Vec<String>,
    /// Actions the sender reported as not run (ledger::withheld).
    withheld: Vec<u64>,
    /// Every Mail.lua published and every ring, for the Lua replay (stage B).
    trace: Vec<Step>,
    /// Each held key's revision and value as the mail last carried them.
    mail_held: BTreeMap<String, (u64, String)>,
    cursor_problem: Option<String>,
    writer: inbox::Writer,
    read: Option<u32>,
    set: u64,
    stale: bool,
    needed: u32,
    slots: u32,
    previous: Option<Fact>,
    published_lines: Vec<(u64, String)>,
    received_lines: u64,
    saved_lines: u64,
    /// A status made but not yet delivered (`StatusLate`).
    late: Option<(u32, u64)>,
    /// The owners' revision counter (channel::revision's role).
    revision: u64,
    retry: Vec<Pending>,
    outstanding: Vec<u32>,
    mail_value: Option<u32>,
    /// The mail's held panel: its revision, and its page's id (none: closed).
    mail_panel: Option<(u64, Option<u32>)>,
    /// The panel file (src/turn/draft.rs): its last revision (0: lost or
    /// never written), its page, and whether it is closed.
    panel_file: u64,
    panel_page: u64,
    panel_closed: bool,
    /// The page's id the file holds.
    panel_id: u32,
    /// The panels carrier's last carried revision and value (`draft::Seen`).
    panel_seen: Option<(u64, Option<String>)>,
    /// The panel revision the running game applied (from any slot or load)
    /// and the one its save keeps (`WowCompanionPanelsDB.panels[slot].rev`).
    panel_applied: u64,
    panel_saved: u64,
}

#[derive(Clone, Debug)]
enum Step {
    Mail(Vec<u8>, Vec<(u64, u8)>),
    Ring(u64, u32),
    Clear(u64, u32),
    Checkpoint(&'static str),
    Quiet,
    Slot { slot: u32, set: u64, due: u32, read: Option<u32>, false_ring: bool, admitted: bool, status: Option<u32>, panel: Option<(u64, Option<u32>)> },
    Observed(Fact, bool),
    Outcome(u32, Option<u32>),
    /// The game's UI loads anew, after a `/reload` (saved), a crash (nothing
    /// saved) or the game opening; or the game closes (saved).
    Game(&'static str, Vec<String>, Option<u32>, Option<(u64, Option<u32>)>),
    /// Message `id` was sent in UI session `number` of game process `process`.
    Sent { id: u32, kind: &'static str, number: u64, process: Option<u64> },
}

/// A history's trace as JSON, for the Lua replay: every Mail.lua published,
/// every ring, every UI load, in order.
fn trace_json(trace: &[Step]) -> serde_json::Value {
    serde_json::Value::Array(trace.iter().map(|step| match step {
        Step::Mail(bytes, jobs) => {
            let mut record = serde_json::json!({ "mail": String::from_utf8_lossy(bytes) });
            if !jobs.is_empty() { record["ranks"] = serde_json::json!(jobs); }
            record
        }
        Step::Clear(set, count) => serde_json::json!({ "clear": set, "after": count }),
        Step::Checkpoint(end) => serde_json::json!({ "end": end }),
        Step::Quiet => serde_json::json!({ "quiet": true }),
        Step::Slot { slot, set, due, read, false_ring, admitted, status, panel } =>
            serde_json::json!({ "slot": slot, "set": set, "due": due, "read": read, "falseRing": false_ring, "admitted": admitted, "status": status, "panel": panel }),
        Step::Observed(Fact { owner, session, count }, delayed) =>
            serde_json::json!({ "observed": [owner, session, count], "delayed": delayed }),
        Step::Outcome(id, n) => serde_json::json!({ "outcome": id, "write": n }),
        Step::Ring(set, n) => serde_json::json!({ "ring": [set, n] }),
        Step::Game(what, lines, status, panel) => serde_json::json!({ "game": what, "startup": lines, "status": status, "panel": panel }),
        Step::Sent { id, kind, number, process } => serde_json::json!({ "sent": id, "kind": kind, "session": number, "process": process }),
    }).collect())
}

/// Each held value of a published Mail.lua: its key, revision and value as
/// Lua (`false`: the key's absence), as src/inbox.rs `lua_at` writes them.
fn held_values(mail: &str) -> Vec<(String, u64, String)> {
    let Some(state) = mail.split_once("\nstate = ").and_then(|(_, rest)| rest.split_once("\nlines = ")).map(|(state, _)| state) else { return Vec::new() };
    state.split("{ key = \"").skip(1).filter_map(|entry| {
        let (key, rest) = entry.split_once("\", v = ")?;
        let (v, msg) = rest.split_once(", msg = ")?;
        // its own closing braces and the list's, whichever entry it is
        let msg = msg.trim_end_matches(|c: char| c == '}' || c == ',' || c.is_whitespace());
        Some((key.to_string(), v.parse().ok()?, msg.to_string()))
    }).collect()
}

/// The number after `mark` in `text`.
fn number_after(text: &str, mark: &str) -> Option<u32> {
    let at = text.find(mark)? + mark.len();
    text[at..].split(|c: char| !c.is_ascii_digit()).next()?.parse().ok()
}

fn field(mail: &str, name: &str) -> Option<u64> {
    let at = mail.find(&format!(" {name} = "))? + name.len() + 4;
    mail[at..].split(|c: char| !c.is_ascii_digit()).next()?.parse().ok()
}

impl World {
    fn session_now(&self) -> Session {
        Session {
            account: self.owner.as_ref().map(|id| Mailbox { account: crate::context::Account(ACCOUNT.into()), id: id.clone() }),
            loads: self.loads,
            began: self.loads as u128,
            game: self.game,
            actions: self.receipts.clone(),
            agent: None,
        }
    }

    fn fail(&mut self, fault: Fault) -> io::Result<()> {
        if self.faults.remove(&fault) { Err(io::Error::other(format!("{fault:?} failed"))) } else { Ok(()) }
    }

    fn mail_text(&self) -> String {
        String::from_utf8_lossy(&self.mail).into_owned()
    }

    /// The properties that hold after every step, PC side.
    fn check(&mut self, step: usize) {
        let now = self.session_now();
        let mail = self.mail_text();

        // rule 12: what the game reads and what the PC keeps agree on the count
        if self.retry.is_empty() && let Some(kept) = self.inbox.as_ref()
            && let Ok(v) = serde_json::to_value(kept)
            && serde_json::from_value::<Key>(v["session"].clone()).ok().as_ref() == Some(&now.key())
            && mail.contains("owner = \"")
            && field(&mail, "session") == Some(now.number())
        {
            let count = v["writes"].as_array().map_or(0, Vec::len) as u64;
            if field(&mail, "bell") != Some(count) {
                self.violations.push(format!("K1 step {step}: Mail.lua's bell {:?} differs from inbox.json's {count} writes", field(&mail, "bell")));
            }
        }
    }

    fn send(&mut self, items: Vec<Pending>) {
        let mut batch = std::mem::take(&mut self.retry);
        batch.extend(items);
        if batch.is_empty() { return }
        let mut writer = std::mem::take(&mut self.writer);
        self.retry = deliver_batch(&mut writer, self, batch, |_| true).0;
        self.writer = writer;
    }

    fn line(&mut self, id: u32, line: Line, action: bool) {
        let mut steps = crate::wire::Steps::default();
        if action { steps.push(&serde_json::json!({"kind":"chat","text":format!("a{id}")})).unwrap(); }
        let reply = self.book.reply(line, steps).unwrap();
        self.admit(id, if action { "action" } else { "line" });
        self.send(vec![Pending::reply(Some(self.session_now().key()), reply)]);
    }

    fn admit(&mut self, id: u32, kind: &'static str) {
        self.trace.push(Step::Sent { id, kind, number: self.session_now().number(), process: self.game });
        self.outstanding.push(id);
    }

    fn next_revision(&mut self) -> u64 {
        self.revision += 1;
        self.revision
    }

    /// The panel file written: one past its last revision, a lost file
    /// unnumbered (0); then the panels carrier's pass over it.
    fn carried(&mut self, id: u32, write: Write) -> Option<Pending> {
        let rev = if self.panel_file == 0 { 0 } else { self.panel_file + 1 };
        if write == Write::Page || self.panel_closed || self.panel_file == 0 { self.panel_page = rev; }
        (self.panel_file, self.panel_closed, self.panel_id) = (rev, write == Write::Closed, id);
        self.carry()
    }

    /// The panels carrier's pass (`draft::carry_new`) through its own rule: a
    /// starting carrier `start`s from the inbox and the game's save, or waits
    /// while the save is refused. A file needing a new revision
    /// is numbered past it; what is newer is held at the panels' word
    /// (`draft::DELIVERY`).
    fn carry(&mut self) -> Option<Pending> {
        use crate::turn::draft;
        let key = draft::held_key(PANEL_SLOT);
        let carried = match self.panel_seen.clone() {
            Some(carried) => carried,
            None => {
                self.fail(Fault::Save).ok()?;
                let inbox = self.inbox.as_ref().and_then(|w| serde_json::to_value(w).ok()).map(|w| w["held"][&key].clone())
                    .map_or((0, None), |held| (held["v"].as_u64().unwrap_or(0), held["lua"].as_str().map(str::to_string)));
                draft::start(inbox, self.panel_saved)
            }
        };
        self.panel_seen = Some(carried.clone());
        let body = if self.panel_closed { serde_json::Value::Null }
            else { serde_json::json!({ "title": format!("p{}", self.panel_id), "to": format!("item:{}", self.panel_id) }) };
        let mut snapshot = draft::Snapshot::default();
        (snapshot.rev, snapshot.page, snapshot.body) = (self.panel_file, self.panel_page, body);
        let (mut msg, _) = snapshot.encode(PANEL_SLOT).unwrap();
        if snapshot.needs_number(&msg, &carried) {
            (snapshot.rev, snapshot.page) = (carried.0 + 1, carried.0 + 1);
            (self.panel_file, self.panel_page) = (snapshot.rev, snapshot.page);
            msg = snapshot.encode(PANEL_SLOT).unwrap().0;
        }
        if snapshot.rev <= carried.0 { return None }
        // K14: the game never refuses a new value as old
        if snapshot.rev <= self.panel_applied {
            self.violations.push(format!("K14 panel v{} carried with the game at v{}", snapshot.rev, self.panel_applied));
        }
        self.panel_seen = Some((snapshot.rev, Some(msg.lua())));
        Some(Pending::Hold(key, Some(msg), snapshot.rev, draft::DELIVERY, None))
    }

    /// The carrier's pass sent on its own (the watcher's).
    fn panel(&mut self, id: u32, write: Write) {
        let Some(hold) = self.carried(id, write) else { return };
        let Pending::Hold(_, _, rev, ..) = &hold else { unreachable!() };
        let rev = *rev;
        // K13: a panel revision rides: alone in its batch, it appends no write
        let alone = self.retry.is_empty();
        let before = self.journal_position();
        self.send(vec![hold]);
        let after = self.journal_position();
        if alone && before.0 == after.0 && after.1 > before.1 {
            self.violations.push(format!("K13 panel v{rev} rang: write {} became {}", before.1, after.1));
        }
    }

    /// inbox.json's session and its count of writes (bells).
    fn journal_position(&self) -> (serde_json::Value, usize) {
        let v = self.inbox.as_ref().and_then(|w| serde_json::to_value(w).ok()).unwrap_or_default();
        (v["session"].clone(), v["writes"].as_array().map_or(0, Vec::len))
    }

    fn status(&mut self, id: u32, rev: u64) {
        self.send(vec![Pending::Hold("status".into(), Some(Msg::new("status").text("text", &format!("s{id}"))), rev, Delivery::Wake, None)]);
    }

    fn apply(&mut self, ev: &Ev, ids: &mut u32) {
        // a status made at the last step arrives after this step's own events
        let late = self.late.take();
        match ev {
            Ev::Now(id) => {
                self.admit(*id, "notice");
                self.send(vec![Pending::Event(Some(self.session_now().key()), Msg::new("notice").text("text", &format!("m{id}")))]);
            }
            Ev::Line(id, action) => {
                let line = self.book.number(Line::new("", "claude", &format!("m{id}")));
                self.line(*id, line, *action);
            }
            Ev::Request(id) => {
                let line = self.book.queue(u64::from(*id), "", crate::jobs::Sender::Player, &format!("m{id}"), Some(&id.to_string()));
                self.line(*id, line, false);
            }
            Ev::Launch => {
                self.book.begin("").unwrap();
                self.send(vec![Pending::Refresh]);
            }
            Ev::Finish(id, state) => {
                if let Some((lead, _)) = self.book.leader("") {
                    let line = self.book.finish(Line::new("", "claude", &format!("m{id}")), lead, *state).unwrap();
                    self.line(*id, line, false);
                }
            }
            Ev::Settle => self.send(vec![Pending::Refresh]),
            Ev::Status(id) => {
                let rev = self.next_revision();
                self.status(*id, rev);
            }
            Ev::StatusLate(id) => {
                let rev = self.next_revision();
                self.late = Some((*id, rev));
            }
            Ev::Receipt(id) => {
                self.admit(*id, "receipt");
                let rev = self.next_revision();
                self.send(vec![
                    Pending::Hold("status".into(), Some(Msg::new("status").text("text", &format!("s{id}"))), rev, Delivery::Wake, None),
                    Pending::Event(Some(self.session_now().key()), Response::Changed(Setting::Binding(format!("s{id}"))).receipt(&format!("n{id}"))),
                ]);
            }
            Ev::ReloadDuringMail(n) => self.reloads_during_mail = *n,
            Ev::Reload | Ev::Crash | Ev::Close | Ev::Open => {
                if self.game.is_some() == matches!(ev, Ev::Open) { return }
                if self.game.is_some() {
                    self.checkpoint();
                    self.previous = self.cursor();
                }
                if matches!(ev, Ev::Reload | Ev::Close) { self.save(); }
                if matches!(ev, Ev::Crash | Ev::Open) {
                    self.next_process += 1;
                    self.game = Some(self.next_process);
                }
                if matches!(ev, Ev::Close) { self.game = None; }
                self.slots = 0;
                self.stale = false;
                self.set = self.poll_set();
                self.received_lines = self.published_lines.last().map_or(self.saved_lines, |(n, _)| self.saved_lines.max(*n));
                self.read = if matches!(ev, Ev::Reload) { Some(0) } else { self.published() };
                self.needed = if matches!(ev, Ev::Reload) { 0 } else { 2 };
                // the load restores the saved panel and applies the mail's if newer
                self.panel_applied = self.panel_saved.max(self.mail_panel.map_or(0, |(v, _)| v));
                self.trace.push(Step::Game(match ev {
                    Ev::Reload => "reload", Ev::Crash => "crash", Ev::Close => "close", _ => "open",
                }, self.published_lines.iter().map(|(_, text)| text.clone()).collect(), self.mail_value, self.mail_panel));
            }
            Ev::Complete => self.send(Vec::new()),
            Ev::FalseRing => self.poll(true),
            Ev::Seen | Ev::SeenStale => {
                let delayed = *ev == Ev::SeenStale;
                if let Some(fact) = if delayed { self.previous.clone() } else { self.cursor() } {
                    self.trace.push(Step::Observed(fact.clone(), delayed));
                    self.send(vec![Pending::Observed(fact)]);
                }
            }
            Ev::Panel(id, write) => self.panel(*id, *write),
            Ev::PanelLost => self.panel_file = 0,
            Ev::Retire => {
                let rev = self.next_revision();
                self.send(vec![Pending::Hold("status".into(), None, rev, Delivery::Wake, None)]);
            }
            Ev::Restart => {
                self.writer = inbox::Writer::default();
                self.send(vec![Pending::Refresh]);
                if self.retry.is_empty() {
                    self.revision = self.inbox.as_ref().map_or(0, Writes::revision);
                    // a new panels carrier, from what the inbox holds
                    self.panel_seen = None;
                }
            }
            Ev::Fail(fault) => {
                self.faults.insert(*fault);
            }
            Ev::Burst(count) => {
                for _ in 0..*count {
                    *ids += 1;
                    self.apply(&Ev::Now(1_000_000 + *ids), ids);
                }
            }
        }
        if let Some((id, rev)) = late { self.status(id, rev); }
        if !matches!(ev, Ev::FalseRing | Ev::Fail(_)) { self.poll(false); }
        self.clock += 1;
    }

    fn published(&self) -> Option<u32> {
        let mail = self.mail_text();
        if field(&mail, "session")? != self.session_now().number() { return None }
        field(&mail, "bell")?.try_into().ok()
    }

    fn cursor(&self) -> Option<Fact> {
        self.game?;
        let remaining = self.needed + u32::from(self.read.is_none());
        if self.needed == 0 || self.slots + remaining > SLOTS || self.read.unwrap_or(0) + remaining > SLOTS { return None }
        Some(Fact { owner: self.owner.clone()?, session: self.session_now().number(), count: self.read })
    }

    fn poll_set(&self) -> u64 {
        let mail = self.mail_text();
        let set = field(&mail, "set").unwrap_or(0);
        let prior = field(&mail, "session") != Some(self.session_now().number());
        if prior && field(&mail, "bell").unwrap_or(0) > 0 { (set + 1) % SETS } else { set }
    }

    fn poll(&mut self, false_ring: bool) {
        let set = self.set;
        let n = self.read.unwrap_or(0) + 1;
        if self.game.is_none() || self.owner.is_none() || self.slots == SLOTS || n > SLOTS { return }
        if !false_ring && !self.rung.contains(&(set, n)) {
            if matches!(self.trace.last(), Some(Step::Game(..))) { self.trace.push(Step::Quiet); }
            return
        }
        self.slots += 1;
        let count = self.published();
        self.set = self.poll_set();
        if !false_ring && count <= self.read {
            if self.stale || self.set == set || n != 1 {
                self.violations.push(format!("K10 repeated or stationary stale wake at {set}/{n}"));
            }
            self.stale = true;
        }
        if count > self.read {
            if self.read.is_some() { self.needed = self.needed.saturating_sub(1); }
            self.read = count;
        }
        self.panel_applied = self.panel_applied.max(self.mail_panel.map_or(0, |(v, _)| v));
        self.trace.push(Step::Slot {
            slot: self.slots, set, due: n, read: count, false_ring, admitted: self.needed == 0, status: self.mail_value, panel: self.mail_panel,
        });
    }

    fn checkpoint(&mut self) {
        if self.game.is_none() || self.owner.is_none() { return }
        let end = if self.needed > 0 && self.cursor().is_none() { "capacity" }
            else if !self.retry.is_empty() || self.reloads_during_mail > 0 { "pending IO" }
            else if self.needed > 0 { "before proof" }
            else if self.slots == SLOTS && self.read < self.published() { "capacity" }
            else { "ready" };
        self.trace.push(Step::Checkpoint(end));
    }

    fn drain(&mut self) {
        self.faults.clear();
        self.apply(&Ev::Complete, &mut 0);
        while self.cursor().is_some() {
            let before = self.read;
            self.apply(&Ev::Seen, &mut 0);
            if self.read == before {
                self.violations.push(format!("K0 stalled at {:?}", self.read));
                break;
            }
        }
        self.checkpoint();
    }

    /// The game's save: the load count up, the owner recorded at the first,
    /// the lines the mail carried held, the panel revision it applied.
    fn save(&mut self) {
        self.loads += 1;
        self.owner.get_or_insert_with(|| OWNER.into());
        self.saved_lines = self.received_lines;
        self.panel_saved = self.panel_applied;
        self.book.confirm(&Held { lines: Some([(String::new(), self.saved_lines)].into()), ended: Vec::new() });
    }
}

impl InboxIo for World {
    fn session(&mut self) -> io::Result<Session> { Ok(self.session_now()) }
    fn load(&mut self) -> io::Result<Option<Writes>> {
        self.fail(Fault::Load)?;
        Ok(self.inbox.clone())
    }
    fn keep(&mut self, writes: &Writes) -> io::Result<()> {
        self.fail(Fault::Keep)?;
        self.inbox = Some(writes.clone());
        Ok(())
    }
    fn read_mail(&self) -> io::Result<Vec<u8>> {
        Ok(if self.mail.is_empty() { inbox::EMPTY.to_vec() } else { self.mail.clone() })
    }
    fn write_mail(&mut self, bytes: &[u8]) -> io::Result<()> {
        // The Writer has checked the destination. The game can still load
        // the previous complete file while the replacement is staged.
        while self.reloads_during_mail > 0 {
            self.apply(&Ev::Reload, &mut 0);
            self.reloads_during_mail -= 1;
        }
        self.fail(Fault::WriteMail)?;
        self.mail = bytes.to_vec();
        if self.owner.is_some() {
            self.published_lines = self.book.lines().iter().map(|l| (l.n, l.text.clone())).collect();
        }
        // For every held key, at every write, across a retirement and a
        // companion's restart (the open game applies only a number past the
        // one it holds, Link.lua `hold`):
        // K5: what the game can read never goes back;
        // K9: one revision of a key is one value.
        let mail = self.mail_text();
        for (key, v, msg) in held_values(&mail) {
            if let Some((was, old)) = self.mail_held.get(&key) {
                if v < *was {
                    self.violations.push(format!("K5 write: held {key} went back from v{was} to v{v}"));
                } else if v == *was && msg != *old {
                    self.violations.push(format!("K9 write: held {key} has two values at v{v}"));
                }
            }
            if key == "status" { self.mail_value = number_after(&msg, "text = \"s"); }
            if key == crate::turn::draft::held_key(PANEL_SLOT) {
                self.mail_panel = Some((v, number_after(&msg, "title = \"p")));
            }
            let newest = self.mail_held.get(&key).is_none_or(|(was, _)| v >= *was);
            if newest { self.mail_held.insert(key, (v, msg)); }
        }
        // The replay oracle uses the Book directly, independently of the wire builder.
        let ranks = self.book.jobs().iter().filter(|_| self.owner.is_some()).map(|(id, _, state)| (*id, state.rank())).collect();
        self.trace.push(Step::Mail(self.mail.clone(), ranks));
        Ok(())
    }
    fn stream(&mut self, _: &Key) -> Option<String> { None }
    fn joined(&mut self, _: u64) {}
    fn rung(&self, set: u64, n: u32) -> io::Result<bool> { Ok(self.rung.contains(&(set, n))) }
    fn outcome(&mut self, msg: &Msg, result: Result<u32, &str>) {
        if result.is_err() && let Some((_, n)) = msg.action_receipt() { self.withheld.push(n); }
        let id = self.outstanding.remove(0);
        if msg.kind() == Some("receipt") && msg.receipt_key() != Some(&format!("n{id}")) {
            self.violations.push(format!("P5 expected key n{id}, got {:?}", msg.receipt_key()));
        }
        self.trace.push(Step::Outcome(id, result.ok()));
    }
    fn ring(&mut self, set: u64, n: u32) -> io::Result<()> {
        self.fail(Fault::Ring)?;
        // nothing is written for a closed game: no slot can read it
        if self.game.is_none() {
            self.violations.push(format!("K6 ring {set}-{n}: a bell rung while the game is closed"));
        }
        let mail = self.mail_text();
        if !mail.contains("owner = \"") || field(&mail, "set") != Some(set) || field(&mail, "bell").is_none_or(|bell| bell < n as u64) {
            self.violations.push(format!("K2 ring {set}-{n}: the mail it loads has no owner or no write {n}"));
        }
        self.rung.insert((set, n));
        self.trace.push(Step::Ring(set, n));
        Ok(())
    }
    fn empty(&mut self, set: u64, count: u32) -> io::Result<()> {
        let due = self.read.unwrap_or(0) + 1;
        if self.game.is_some() && self.owner.is_some() && self.set == set && due > count && self.rung.contains(&(set, due)) {
            self.violations.push(format!("K11 emptied a polled ring {set}/{due}"));
        }
        self.trace.push(Step::Clear(set, count));
        self.rung.retain(|(s, n)| *s != set || *n <= count);
        Ok(())
    }
    fn alert(&mut self) {
        let s = self.session_now();
        let count = self.alerts.entry((s.number(), s.game)).or_default();
        *count += 1;
        // P6: a refusal is final for its session; the pad hears it once
        if *count == 2 {
            self.violations.push("K3 alert: the pad's alert fired again in the same UI session".into());
        }
    }
    fn bind(&mut self, _: &Session) -> io::Result<()> { Ok(()) }
    fn settle_ledger(&mut self, _: &Session, _: Vec<(&(String, u64), Option<&'static str>)>) -> io::Result<()> { Ok(()) }
    fn mail(&mut self) -> (Vec<Msg>, Vec<Msg>) { self.book.mail() }
    fn cursor_problem(&mut self, error: Option<String>) { self.cursor_problem = error; }
    fn note(&mut self, _: &str, _: &str) {}
    fn now(&self) -> (u64, u128) { (self.clock, self.clock as u128 * 1000) }
    /// The world moves only by its events, never under a retry's wait.
    fn changed(&self) -> bool { false }
}

/// A history from `seed`, `len` events long. Spending every bell (a burst of
/// 520 sends) costs a whole session's renders, so the gate's histories take
/// one at a seeded place only every `BURST_EVERY`th seed; a long run
/// (`WC_HARNESS_SEEDS`) draws them as often as any other event.
fn history(seed: u64, len: usize, bursts: bool) -> Vec<Ev> {
    let mut r = Seeded(seed);
    let mut id = 0;
    let mut out = vec![Ev::Open];
    for _ in 0..len {
        id += 1;
        out.push(match r.below(if bursts { 100 } else { 97 }) {
            0..=19 => Ev::Now(id),
            20..=23 => Ev::Request(id),
            24..=26 => Ev::Launch,
            27 => Ev::Finish(id, State::Answered),
            28 => Ev::Finish(id, State::Cancelled),
            29 => Ev::Finish(id, State::Failed),
            30..=32 => Ev::Status(id),
            33..=34 => Ev::StatusLate(id),
            35..=39 => Ev::Receipt(id),
            40..=59 => Ev::Line(id, r.below(2) == 0),
            60..=62 => Ev::Settle,
            63 => Ev::Retire,
            64 => if r.below(2) == 0 { Ev::Restart } else { Ev::SeenStale },
            65 => Ev::Complete,
            66 => Ev::FalseRing,
            67..=69 => Ev::Seen,
            70..=77 => Ev::Reload,
            78..=81 => Ev::Crash,
            82..=84 => Ev::Close,
            85..=88 => Ev::Open,
            89..=96 => Ev::Fail([Fault::WriteMail, Fault::Keep, Fault::Load, Fault::Ring][r.below(4) as usize]),
            _ => Ev::Burst(520),
        });
    }
    if !bursts && seed % BURST_EVERY == 0 {
        let at = 1 + r.below(len as u64) as usize;
        out.insert(at, Ev::Burst(520));
    }
    // The panel file's writes, drawn apart so the rest of the history stays
    // the one this seed has always drawn.
    let mut p = Seeded(!seed);
    let mut at = 0;
    while at < out.len() {
        let write = match p.below(16) {
            0 => Some(Ev::Panel(id + at as u32, Write::Page)),
            1 => Some(Ev::Panel(id + at as u32, Write::Grow)),
            2 => Some(Ev::Panel(id + at as u32, Write::Closed)),
            3 => match p.below(4) { 0 => Some(Ev::PanelLost), 1 => Some(Ev::Fail(Fault::Save)), _ => None },
            _ => None,
        };
        if let Some(write) = write { out.insert(at, write); at += 1; }
        at += 1;
    }
    // Vary the first capture independently of process and save changes.
    let mut at = 0;
    while at < out.len() {
        if matches!(out[at], Ev::Open | Ev::Reload | Ev::Crash) {
            let later = (at + 1 + r.below(6) as usize).min(out.len());
            out.insert(later, Ev::Seen);
        }
        at += 1;
    }
    out
}

/// The histories a run checks: the gate's fixed ones, or a long run's.
fn histories() -> impl Iterator<Item = (u64, Vec<Ev>)> {
    let long: Option<u64> = std::env::var("WC_HARNESS_SEEDS").ok().and_then(|n| n.parse().ok());
    (0..long.unwrap_or(SEEDS)).map(move |seed| (seed, history(seed, EVENTS, long.is_some())))
}

/// Run a history; the violations it produced, each named by its property.
fn run(events: &[Ev]) -> (Vec<String>, Vec<Step>) {
    let mut world = World::default();
    let mut ids = 0;
    for (at, ev) in events.iter().enumerate() {
        world.apply(ev, &mut ids);
        world.check(at);
    }
    world.drain();
    assert!(world.outstanding.is_empty() && world.retry.is_empty());
    (world.violations, world.trace)
}

fn property(violation: &str) -> &str {
    violation.split_whitespace().next().unwrap_or_default()
}

/// The shortest history found that still violates `prop`: events removed one
/// at a time, and bursts halved, while it keeps failing.
fn shrink(mut events: Vec<Ev>, prop: &str) -> Vec<Ev> {
    let fails = |h: &[Ev]| run(h).0.iter().any(|v| property(v) == prop);
    loop {
        let mut smaller = false;
        let mut at = 0;
        while at < events.len() {
            let mut fewer = events.clone();
            fewer.remove(at);
            if fails(&fewer) { events = fewer; smaller = true; } else { at += 1; }
        }
        for at in 0..events.len() {
            if let Ev::Burst(n) = events[at] && n > 1 {
                let mut halved = events.clone();
                halved[at] = Ev::Burst(n.div_ceil(2));
                if fails(&halved) { events = halved; smaller = true; }
            }
        }
        if !smaller { return events }
    }
}

/// Replay these histories and the regressions through Link.lua. The harness
/// generates the traces in tools/channel_traces and checks they stay current.
const REPLAYED: &[u64] = &[6, 9, 100, 118];

#[test]
fn the_replayed_traces_are_the_harness_s_own() {
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("tools/channel_traces");
    let write = std::env::var_os("WC_HARNESS_WRITE_TRACES").is_some();
    let histories = REPLAYED.iter().map(|seed| (*seed, history(*seed, EVENTS, false))).chain(regressions());
    for (seed, trace) in histories.map(|(seed, events)| (seed, run(&events).1))
        .chain([(219, capture(SLOTS, false)), (220, capture(SLOTS, true))]) {
        let text = trace_json(&trace).to_string() + "\n";
        let path = dir.join(format!("seed-{seed}.json"));
        if write {
            std::fs::create_dir_all(&dir).unwrap();
            std::fs::write(&path, &text).unwrap();
        } else {
            assert_eq!(std::fs::read_to_string(&path).unwrap_or_default().replace("\r\n", "\n"), text,
                "{} is stale: WC_HARNESS_WRITE_TRACES=1 rewrites it from the harness", path.display());
        }
    }
}

#[test]
fn a_status_made_earlier_never_replaces_one_made_later() {
    // the heartbeat's snapshot (made first, delivered last) racing a receipt's
    let history = [Ev::Open, Ev::Reload, Ev::Seen, Ev::StatusLate(1), Ev::Receipt(2), Ev::Now(3), Ev::Now(4)];
    let (violations, trace) = run(&history);
    let last_mail = trace.iter().rev().find_map(|s| match s { Step::Mail(m, _) => Some(String::from_utf8_lossy(m).into_owned()), _ => None }).unwrap_or_default();
    assert!(violations.is_empty(), "{violations:?}");
    assert!(last_mail.contains("text = \"s2\""), "the newer status is what the game reads: {last_mail}");
}

fn last_mail(trace: &[Step]) -> String {
    trace.iter().rev().find_map(|s| match s { Step::Mail(m, _) => Some(String::from_utf8_lossy(m).into_owned()), _ => None }).unwrap_or_default()
}

#[test]
fn a_reload_s_last_frame_preserves_the_next_session() {
    let history = [Ev::Open, Ev::Reload, Ev::Crash, Ev::Reload, Ev::SeenStale, Ev::Now(1), Ev::Seen, Ev::Now(2)];
    let (violations, trace) = run(&history);
    assert!(violations.is_empty(), "{violations:?}");
    let mail = last_mail(&trace);
    assert!(mail.contains("\"m1\"") && mail.contains("\"m2\""), "{mail}");
}

#[test]
fn a_restarted_companion_numbers_past_a_retired_key() {
    // the highest-numbered value retired (usage, as agents go off), then a new
    // companion while the game stays open: its values still number past it
    let history = [Ev::Open, Ev::Reload, Ev::Seen, Ev::Status(1), Ev::Status(2), Ev::Retire, Ev::Restart, Ev::Status(3)];
    let (violations, trace) = run(&history);
    assert!(violations.is_empty(), "{violations:?}");
    assert!(last_mail(&trace).contains("key = \"status\", v = 4,"), "{}", last_mail(&trace));
}

#[test]
fn a_held_value_survives_a_failed_write() {
    // the inbox could not be written as the status was held: it is tried again
    for fault in [Fault::WriteMail, Fault::Keep] {
        let history = [Ev::Open, Ev::Reload, Ev::Seen, Ev::Fail(fault), Ev::Status(7)];
        let (violations, trace) = run(&history);
        assert!(violations.is_empty(), "{violations:?}");
        assert!(last_mail(&trace).contains("text = \"s7\""), "{fault:?}: the held status reached the mail: {}", last_mail(&trace));
    }
}

#[test]
fn the_record_and_the_mail_hold_the_same_value_after_a_failed_write() {
    // held while the game is closed (nothing written, only the value kept), with
    // the mail held by the game's read: tried again, the record and the mail agree
    let mut world = World::default();
    let mut ids = 0;
    for ev in [Ev::Open, Ev::Reload, Ev::Seen, Ev::Close, Ev::Settle, Ev::Fail(Fault::WriteMail), Ev::Status(7)] {
        world.apply(&ev, &mut ids);
    }
    world.apply(&Ev::Complete, &mut ids);
    let kept = serde_json::to_string(&world.inbox).unwrap();
    let mail = world.mail_text();
    assert_eq!(kept.contains("s7"), mail.contains("\"s7\""), "inbox.json and Mail.lua disagree: {mail}");
    assert!(mail.contains("\"s7\""), "the held status reached the mail: {mail}");
}

#[test]
fn a_closed_game_s_events_are_set_aside_and_its_values_kept() {
    // the save says the game closed, whatever the sender last saw: the inbox,
    // the one decider, keeps the held value and refuses the events, which the
    // sender sets aside like every refusal (an action reported as not run)
    let mut world = World::default();
    let mut ids = 0;
    for ev in [Ev::Open, Ev::Reload, Ev::Seen] {
        world.apply(&ev, &mut ids);
    }
    let rings = world.trace.iter().filter(|s| matches!(s, Step::Ring(..))).count();
    world.game = None;
    world.apply(&Ev::Now(8), &mut ids);
    assert!(world.trace.iter().any(|step| matches!(step, Step::Outcome(8, None))));
    world.apply(&Ev::Line(9, true), &mut ids);
    world.apply(&Ev::Status(7), &mut ids);
    assert_eq!(world.trace.iter().filter(|s| matches!(s, Step::Ring(..))).count(), rings, "no bell rung for a closed game");
    assert_eq!(world.withheld.len(), 1, "the line's action is reported as not run");
    assert!(world.mail_text().contains("text = \"s7\""), "the held value is kept for the next load");
    assert!(world.violations.is_empty(), "{:?}", world.violations);
}

#[test]
fn a_fact_can_arrive_before_the_save_but_never_choose_a_destination() {
    let mut w = World::default();
    w.apply(&Ev::Open, &mut 0);
    let read = |count| Pending::Observed(Fact { owner: OWNER.into(), session: 2, count: Some(count) });
    w.send(vec![read(0)]);
    w.apply(&Ev::Reload, &mut 0);
    w.apply(&Ev::Settle, &mut 0);
    assert_eq!(field(&w.mail_text(), "bell"), Some(1));
    w.send(vec![read(0), read(2)]);
    assert!(w.cursor_problem.is_some());
    assert_eq!(field(&w.mail_text(), "bell"), Some(1));
    w.send(vec![read(1), read(1)]);
    assert!(w.cursor_problem.is_none());
    assert_eq!(field(&w.mail_text(), "bell"), Some(2));
}

#[test]
fn a_foreign_or_late_read_cannot_replace_a_future_loads_fact() {
    let mut w = World::default();
    for e in [Ev::Open, Ev::Reload, Ev::Settle] { w.apply(&e, &mut 0); }
    let read = |owner: &str, session| Pending::Observed(Fact { owner: owner.into(), session, count: Some(0) });
    w.send(vec![read(OWNER, 3), read(OWNER, 1), read("Player-other", 4)]);
    assert_eq!(w.published(), Some(0));
    w.apply(&Ev::Reload, &mut 0);
    w.apply(&Ev::Settle, &mut 0);
    assert_eq!(w.published(), Some(1));
}

fn regressions() -> [(u64, Vec<Ev>); 21] {
    use Ev::*;
    [
        (201, vec![Open, Reload, Crash, Settle, Crash, Settle, SeenStale, Now(42), Seen]),
        (202, vec![Open, Reload, Seen, Fail(Fault::WriteMail), Now(8), Crash, Complete, Seen]),
        (203, vec![Open, Reload, Seen, Fail(Fault::Ring), Now(7), Complete, Restart]),
        (204, vec![Open, Reload, Seen, Now(6), Crash, FalseRing, Settle, Seen]),
        (206, vec![Open, Reload, Fail(Fault::Ring), Now(9), Restart]),
        (207, vec![Open, Reload, Fail(Fault::Keep), Line(10, true), Crash, Complete, Now(11)]),
        (208, vec![Open, Reload, Status(1), Line(2, true), Crash, Seen, Seen, Now(3), Reload, Now(4)]),
        (209, vec![Open, Reload, Status(1), StatusLate(2), Status(1), Now(3), Restart, Reload, Now(4)]),
        (210, vec![Open, Reload, Status(1), Fail(Fault::Keep), Status(2), Retire, Restart, Reload, Status(3)]),
        (205, vec![Open, Reload, Crash, Settle, Reload, Settle, SeenStale, Now(42), Seen]),
        (211, vec![Open, Reload, Now(1), Reload, Settle, Reload, Settle, Reload, Settle]),
        (212, vec![Open, Reload, Now(1), Reload, Settle, Reload, Settle, Close, Open, Settle]),
        (213, vec![Open, Reload, Now(53), Reload, Reload, Reload]),
        (214, vec![Open, Reload, Settle, ReloadDuringMail(SETS), Status(1)]),
        (215, vec![Open, Reload, Now(1), Reload, Reload, ReloadDuringMail(1), Settle, Now(2)]),
        (216, vec![Open, Reload, Now(1), Reload, Reload, Settle, Reload, Now(2)]),
        (217, vec![Open, Reload, Settle, ReloadDuringMail(SETS), Fail(Fault::Ring), Now(1), Restart, Now(2)]),
        (218, vec![Open, Reload, Now(1), Reload, Fail(Fault::WriteMail), Now(2), Reload, Fail(Fault::WriteMail), Now(3), Reload, Restart, Now(4)]),
        // a conversation's panel through reloads, a crash, a close, a lost file and a restart
        (221, vec![Open, Reload, Seen, Panel(1, Write::Page), Panel(2, Write::Grow), Reload, Panel(3, Write::Closed), Crash, Seen, Seen,
            Panel(4, Write::Grow), Fail(Fault::WriteMail), Panel(5, Write::Grow), PanelLost, Restart, Panel(6, Write::Page), Reload, Now(7)]),
        (222, vec![Open, Reload, Request(1), Request(2), Launch, Launch, Request(3), Fail(Fault::WriteMail),
            Finish(4, State::Answered), Complete, Crash, Launch, Seen, Finish(5, State::Failed), Reload,
            Request(6), Launch, Finish(7, State::Cancelled)]),
        // P2 and P3. Lose one bell, deliver the next reply live, then lose the game's save.
        (223, vec![Open, Reload, Seen, Fail(Fault::Ring), Line(1, true), Reload, Restart, Seen,
            Line(2, true), Crash, Restart, Seen, Seen, Reload]),
    ]
}

#[test]
fn fresh_survives_crash_and_reload_and_clears_only_older_lines_once() {
    use Ev::*;
    let mut w = World::default();
    for e in [Open, Reload, Line(1, false), Line(2, false)] { w.apply(&e, &mut 0); }
    w.book.reset("", "claude");
    let restart = |book: &Book| serde_json::from_slice::<Book>(&serde_json::to_vec(book).unwrap()).unwrap();
    w.book = restart(&w.book);
    assert_eq!(w.book.reset_done("", "claude").unwrap().n, 3);
    // Crash between the ledger commit and admission to the live channel.
    assert!(!w.mail_text().contains(r#"who = "reset""#));
    w.book = restart(&w.book);
    assert!(w.book.reset_done("", "claude").is_none());
    for e in [Crash, Restart] { w.apply(&e, &mut 0); }
    assert!(w.mail_text().contains(r#"who = "reset""#));
    w.apply(&Line(4, false), &mut 0);

    let lua = mlua::Lua::new();
    lua.load(r#"
        local function noop() end
        time = os.time
        function CreateFrame() return {Hide=noop, RegisterEvent=noop, SetScript=noop} end
        WC = {
            Saved=noop, Kept=function() return {} end, Module=function() return {On=noop} end,
            Link={Handle=function(kind, f) WC[kind]=f end, Slash=noop, SetUnread=noop},
            WindowStore={Built=noop}, Conversations={Agent=noop, Serve=noop},
            Perf={Wrap=function(_,f) return f end}, Board={SetPoster=noop}, Jobs={}
        }
    "#).exec().unwrap();
    for file in ["AgentStore", "JobsModel", "Agent"] {
        let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join(format!("addon/WowCompanion_Agent/{file}.lua"));
        lua.load(std::fs::read_to_string(path).unwrap()).set_name(file).exec().unwrap();
    }
    lua.load(w.mail_text()).exec().unwrap();
    lua.load(r#"
        local lines = WowCompanion_Mail.lines
        assert(#lines == 4 and lines[3].who == "reset" and lines[3].text == nil)
        local changes = 0
        local function load(save)
            WowCompanionAgentDB = save
            local model = WC.JobsModel.new({store={}, lines=save.lines, wall=time,
                changed=function() changes=changes+1 end})
            WC.Jobs.Model = function() return model end
        end
        for _, crash in ipairs({false, true}) do
            local save = {lines={}, log={{slot="l1", text="other"}}}
            load(save)
            WC.line(lines[1])
            WC.line(lines[4])
            if crash then
                -- Lost the unsaved cursor. Startup Mail is the only surviving copy.
                load({lines={}, log={{slot="l1", text="other"}}})
                for _, line in ipairs(lines) do WC.line(line) end
            else
                load(save)
                WC.line(lines[3])
                WC.line(lines[2])
            end
            local before = changes
            load(WowCompanionAgentDB)
            for _, line in ipairs(lines) do WC.line(line) end
            local log = WC.AgentStore.Log()
            assert(changes == before and WowCompanionAgentDB.lines[""] == 4)
            assert(#log == 2 and log[1].text == "other" and log[2].text == "m4")
        end
    "#).exec().unwrap();
}

#[test]
fn turn_progress_spends_no_mail_writes_and_usage_rides() {
    use crate::agent::{Progress::*, Tool, preview_turn};
    let mut w = World::default();
    for e in [Ev::Open, Ev::Reload, Ev::Request(1), Ev::Launch] { w.apply(&e, &mut 0); }
    assert_eq!(w.published(), Some(2));
    let live = w.session_now();
    crate::session::before_watch(None, move || Some(live.clone()), || {
        let view = preview_turn([Ready, Thinking("planning"),
            Start { id: "1", tool: Tool::Read, label: "Reading", row: None },
            End { id: "1", failed: false, secs: Some(18) }, Draft("writing", false), Compacting]);
        assert!(view.valid() && view.phase == 5);
        assert!(super::queue().waiting.is_empty());
        crate::usage::context("", "claude", crate::usage::Context::Measured(80, 100));
        preview_turn([Compacted(20), Finishing(None)]);
        w.send(std::mem::take(&mut super::queue().waiting));
    });
    assert_eq!(w.published(), Some(2));
    assert!(w.mail_text().contains("context = { tokens = 20, window = 100, estimated = false }"));
}

#[test]
fn only_a_changed_projection_spends_a_write_on_refresh() {
    use Ev::*;
    let mut w = World::default();
    for e in [Open, Reload, Request(1)] { w.apply(&e, &mut 0); }
    assert_eq!(w.published(), Some(1));
    for e in [Launch, Launch, Restart, Settle] { w.apply(&e, &mut 0); }
    assert_eq!(w.published(), Some(2));
    w.book.finish(crate::message::Line::new("", "claude", "done"), 1, State::Answered).unwrap();
    for e in [Fail(Fault::Keep), Settle, Complete, Settle] { w.apply(&e, &mut 0); }
    assert_eq!(w.published(), Some(3));
    w.book.confirm(&Held { ended: vec![1], lines: None });
    w.apply(&Settle, &mut 0);
    assert_eq!(w.published(), Some(4));
}

#[test]
fn early_poll_on_reuse() {
    let errors: Vec<_> = regressions().into_iter()
        .flat_map(|(seed, events)| run(&events).0.into_iter().map(move |error| (seed, error)))
        .collect();
    assert!(errors.is_empty(), "{errors:?}");
}

#[test]
fn a_lost_panel_file_numbers_past_what_the_mail_carried() {
    use Ev::*;
    let (violations, trace) = run(&[Open, Reload, Seen, Panel(1, Write::Page), Panel(2, Write::Grow), PanelLost, Restart, Panel(3, Write::Page)]);
    assert!(violations.is_empty(), "{violations:?}");
    assert!(last_mail(&trace).contains("title = \"p3\""), "the lost file's next page reaches the mail: {}", last_mail(&trace));
}

#[test]
fn a_starting_panels_carrier_waits_for_the_game_s_save_and_numbers_past_it() {
    // the inbox and the panel file both lost: the game's saved revision is the
    // only record of what it holds; while its save cannot be read, the slot waits
    use Ev::*;
    let mut w = World::default();
    for e in [Open, Reload, Seen, Panel(1, Write::Page), Panel(2, Write::Grow), Reload, Reload, Seen] { w.apply(&e, &mut 0); }
    let saved = w.panel_saved;
    assert!(saved > 0, "the second reload saved the panel the first applied");
    w.inbox = None;
    for e in [Restart, PanelLost, Fail(Fault::Save), Panel(3, Write::Page)] { w.apply(&e, &mut 0); }
    assert_eq!((w.panel_seen.clone(), w.panel_file), (None, 0), "the slot waits, its file unnumbered");
    w.apply(&Panel(4, Write::Grow), &mut 0);
    assert_eq!(w.panel_file, saved + 1);
    assert!(w.mail_text().contains("title = \"p4\""), "{}", w.mail_text());
    w.drain();
    assert!(w.violations.is_empty(), "{:?}", w.violations);
}

#[test]
fn a_hold_s_step_travels_with_it_and_runs_once_it_is_kept() {
    // the panels' stream follows its hold into inbox.json (`channel::hold_then`): a
    // revision the game took from the stream is one a restarted carrier finds there
    use std::sync::{Arc, atomic::{AtomicU32, Ordering}};
    let mut w = World::default();
    for e in [Ev::Open, Ev::Reload, Ev::Seen] { w.apply(&e, &mut 0); }
    let ran = Arc::new(AtomicU32::new(0));
    let Some(Pending::Hold(key, msg, rev, delivery, None)) = w.carried(1, Write::Page) else { unreachable!() };
    let hold = |ran: &Arc<AtomicU32>| { let ran = ran.clone();
        Pending::Hold(key.clone(), msg.clone(), rev, delivery, Some(Box::new(move || { ran.fetch_add(1, Ordering::SeqCst); }))) };
    w.faults.insert(Fault::Keep);
    let mut writer = std::mem::take(&mut w.writer);
    let (pending, error) = deliver_batch(&mut writer, &mut w, vec![hold(&ran)], |_| true);
    assert!(error.is_some() && ran.load(Ordering::SeqCst) == 0, "nothing runs before the hold is kept");
    // the failed batch back into the queue, as the sender's `finish` puts it
    let channel = super::Channel::new();
    channel.queue().delivering = true;
    channel.finish(pending, error, || true);
    let pending = std::mem::take(&mut channel.queue().waiting);
    w.faults.clear();
    let (pending, error) = deliver_batch(&mut writer, &mut w, pending, |_| true);
    assert!(error.is_none() && pending.is_empty());
    assert_eq!(ran.load(Ordering::SeqCst), 1, "the retried hold carried its step");
    // the same hold again changes nothing in inbox.json; its step still runs
    let (_, error) = deliver_batch(&mut writer, &mut w, vec![hold(&ran)], |_| true);
    assert!(error.is_none());
    assert_eq!(ran.load(Ordering::SeqCst), 2, "a hold that commits nothing still runs its step");
}

#[test]
fn a_panicking_step_ends_its_sender_and_the_next_companion_carries_its_hold() {
    // a step's panic is not caught: it unwinds the sender, whose thread is
    // essential (crash::essential), so the process ends; the hold it followed is
    // already kept, and the next companion's first write carries it
    use Ev::*;
    let mut w = World::default();
    for e in [Open, Reload, Seen, Settle] { w.apply(&e, &mut 0); }
    let Some(Pending::Hold(key, msg, rev, delivery, None)) = w.carried(1, Write::Page) else { unreachable!() };
    let mut writer = std::mem::take(&mut w.writer);
    let broken = Pending::Hold(key, msg, rev, delivery, Some(Box::new(|| panic!("a broken step"))));
    let unwound = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| deliver_batch(&mut writer, &mut w, vec![broken], |_| true)));
    assert!(unwound.is_err(), "the sender went on past a panicking step");
    let mut id = 0;
    w.apply(&Restart, &mut id);
    w.apply(&Line(100, false), &mut id);
    let Some(Step::Slot { panel, .. }) = w.trace.iter().rev().find(|s| matches!(s, Step::Slot { .. })) else { panic!("no slot read the first write") };
    assert_eq!(panel.map(|(_, page)| page), Some(Some(1)));
    w.drain();
    assert!(w.violations.is_empty(), "{:?}", w.violations);
}

#[test]
fn a_panel_kept_at_a_handover_rides_the_next_companion_s_first_write() {
    // run.rs wind_down closes the stream before the channel drains: a step drained
    // there streams nothing, and its hold, kept in inbox.json, reaches the game
    // with the next companion's first write
    use Ev::*;
    let mut w = World::default();
    for e in [Open, Reload, Seen, Settle] { w.apply(&e, &mut 0); }
    let mut id = 0;
    w.apply(&Panel(1, Write::Page), &mut id);
    w.apply(&Restart, &mut id);
    w.apply(&Line(100, false), &mut id);
    let Some(Step::Slot { panel, .. }) = w.trace.iter().rev().find(|s| matches!(s, Step::Slot { .. })) else { panic!("no slot read the first write") };
    assert_eq!(panel.map(|(_, page)| page), Some(Some(1)));
    w.drain();
    assert!(w.violations.is_empty(), "{:?}", w.violations);
}

#[test]
fn the_carrier_streams_a_revision_only_once_its_hold_is_kept() {
    // the daemon's own step (`draft::stream_after`) on a channel of the test's own
    use std::sync::{Arc, Mutex};
    let mut w = World::default();
    for e in [Ev::Open, Ev::Reload, Ev::Seen] { w.apply(&e, &mut 0); }
    let Some(Pending::Hold(key, msg, rev, ..)) = w.carried(1, Write::Page) else { unreachable!() };
    let conv = crate::stream::conversation(PANEL_SLOT).unwrap();
    let streamed = Arc::new(Mutex::new(Vec::new()));
    let channel = super::Channel::new();
    let step = crate::turn::draft::stream_after((conv, crate::stream::Panel { rev, ..Default::default() }), {
        let streamed = streamed.clone();
        move |conv, panel| streamed.lock().unwrap().push((conv, panel.rev))
    });
    channel.hold_then(&key, msg.unwrap(), rev, crate::turn::draft::DELIVERY, step);
    let hold = std::mem::take(&mut channel.queue().waiting);
    assert!(matches!(hold.as_slice(), [Pending::Hold(k, _, v, _, Some(_))] if *k == key && *v == rev), "the hold is queued with its step");
    assert!(streamed.lock().unwrap().is_empty(), "nothing streamed before the hold is kept");
    w.faults.insert(Fault::Keep);
    let mut writer = std::mem::take(&mut w.writer);
    let (pending, error) = deliver_batch(&mut writer, &mut w, hold, |_| true);
    assert!(error.is_some());
    assert!(streamed.lock().unwrap().is_empty(), "nothing streamed while the hold is not kept");
    w.faults.clear();
    let (_, error) = deliver_batch(&mut writer, &mut w, pending, |_| true);
    assert!(error.is_none());
    assert_eq!(*streamed.lock().unwrap(), [(conv, rev)], "streamed once, once kept");
}

#[test]
fn panel_revisions_ride_the_reply_write_and_a_reload_while_status_wakes_at_once() {
    use Ev::*;
    let mut w = World::default();
    for e in [Open, Reload, Seen, Settle] { w.apply(&e, &mut 0); }
    let at = field(&w.mail_text(), "bell").unwrap();
    let rung = w.rung.len();
    let mut id = 0;
    w.apply(&Panel(1, Write::Page), &mut id);
    for n in 2..40 { w.apply(&Panel(n, Write::Grow), &mut id); }
    assert_eq!((field(&w.mail_text(), "bell"), w.rung.len()), (Some(at), rung), "a stream of panel revisions spends no bell");
    assert!(w.mail_text().contains("title = \"p39\""), "each revision is published: {}", w.mail_text());
    assert!(!w.trace.iter().rev().take_while(|s| !matches!(s, Step::Slot { .. })).any(|s| matches!(s, Step::Ring(..))));
    // the turn's reply: one write, and the slot it wakes reads the newest panel
    w.apply(&Line(100, false), &mut id);
    assert_eq!(field(&w.mail_text(), "bell"), Some(at + 1));
    let Some(Step::Slot { panel, .. }) = w.trace.iter().rev().find(|s| matches!(s, Step::Slot { .. })) else { panic!("no slot read the reply") };
    assert_eq!(panel.map(|(_, page)| page), Some(Some(39)));
    // a later revision rides to the reload, which restores it
    w.apply(&Panel(41, Write::Grow), &mut id);
    assert_eq!(field(&w.mail_text(), "bell"), Some(at + 1));
    w.apply(&Reload, &mut id);
    let Some(Step::Game(_, _, _, panel)) = w.trace.iter().rev().find(|s| matches!(s, Step::Game(..))) else { unreachable!() };
    assert_eq!(panel.map(|(_, page)| page), Some(Some(41)));
    // status wakes the game at once
    w.apply(&Settle, &mut id);
    let at = field(&w.mail_text(), "bell").unwrap();
    w.apply(&Status(200), &mut id);
    assert_eq!(field(&w.mail_text(), "bell"), Some(at + 1));
    let Some(Step::Slot { status, .. }) = w.trace.iter().rev().find(|s| matches!(s, Step::Slot { .. })) else { panic!("status rang no slot") };
    assert_eq!(*status, Some(200));
    w.drain();
    assert!(w.violations.is_empty(), "{:?}", w.violations);
}

#[test]
fn a_turn_s_last_panel_reaches_its_reply_s_write_only_when_queued_ahead_of_it() {
    // review F1: the reply's write carries the turn's last panel only when its hold is
    // in the sender queue first, which a turn's end makes so (`draft::carry` on the
    // request thread, before the reply is queued); queued after, it rides the next write
    use Ev::*;
    let reply_reads = |ahead: bool| {
        let mut w = World::default();
        for e in [Open, Reload, Seen, Settle] { w.apply(&e, &mut 0); }
        let mut id = 0;
        w.apply(&Panel(1, Write::Page), &mut id);
        let mut last = w.carried(2, Write::Grow);
        let at = field(&w.mail_text(), "bell").unwrap();
        if ahead { w.send(last.take().into_iter().collect()); }
        w.apply(&Line(100, false), &mut id);
        let Some(Step::Slot { panel, .. }) = w.trace.iter().rev().find(|s| matches!(s, Step::Slot { .. })) else { panic!("no slot read the reply") };
        let read = panel.map(|(_, page)| page);
        w.send(last.into_iter().collect());
        assert_eq!(field(&w.mail_text(), "bell"), Some(at + 1), "only the reply rang");
        w.drain();
        assert!(w.violations.is_empty(), "{:?}", w.violations);
        read
    };
    assert_eq!(reply_reads(true), Some(Some(2)), "queued first, the reply's write carries the turn's last panel");
    assert_eq!(reply_reads(false), Some(Some(1)), "queued after, the reply's slot reads the panel before it");
}

#[test]
fn a_late_prefix_wakes_both_sides_of_the_capture_even_at_capacity() {
    for extent in [1, SLOTS] {
        capture(extent, false);
        capture(extent, true);
    }
}

fn capture(extent: u32, take: bool) -> Vec<Step> {
    use Ev::*;
    let mut w = World::default();
    for event in [Open, Reload, Settle] { w.apply(&event, &mut 0); }
    // A single replacement can publish several committed writes together.
    for id in 1..extent {
        w.apply(&Fail(Fault::WriteMail), &mut 0);
        w.apply(&Status(id), &mut 0);
    }
    let publication = |w: &World| {
        let mail = w.mail_text();
        (field(&mail, "session").unwrap(), field(&mail, "bell").unwrap())
    };
    let boot = publication(&w);
    w.apply(&ReloadDuringMail(SETS), &mut 0);
    // Split the send from its poll so the strip can be sampled in between.
    let rev = w.next_revision();
    w.status(extent, rev);
    let load = w.session_now();
    assert_eq!(load.number(), boot.0 + SETS);
    assert_eq!(w.slots, 0);
    let first = w.set;
    assert!(w.rung.contains(&(first, 1)));
    let visible = |w: &World| (w.session_now(), w.inbox.clone(), w.mail.clone(), w.rung.clone());
    let before = visible(&w);

    // The same captured frame can reach the sender on either side of this
    // slot. Only Link knows which publication it has now loaded.
    if take {
        w.poll(false);
        assert!(matches!(w.trace.last(), Some(Step::Slot { slot: 1, due: 1, false_ring: false, read: None, .. })));
        assert_ne!(first, w.set);
        w.poll(false);
        assert_eq!(w.slots, 1);
    }
    assert_eq!(before, visible(&w));
    let loaded = publication(&w);
    assert_eq!(loaded.0, boot.0);
    assert_eq!((boot.1, loaded.1), (0, u64::from(extent)));
    w.apply(&Now(1), &mut 0);
    assert_eq!(w.read, Some(1));
    assert_eq!(w.slots, 1 + u32::from(take));
    assert_ne!(first, w.set);
    assert!(w.rung.contains(&(first, 1)) && w.rung.contains(&(w.set, 1)));
    assert!(w.violations.is_empty(), "{:?}", w.violations);
    w.drain();
    w.trace
}

#[test]
fn early_logout_clears_idle_sets() {
    let mut w = World::default();
    for event in [Ev::Open, Ev::Reload, Ev::Now(1), Ev::Close, Ev::Settle] { w.apply(&event, &mut 0); }
    assert!(w.rung.is_empty(), "{:?}", w.rung);
}

fn before_watch(reloaded: bool, admit: impl FnOnce()) -> World {
    let mut w = World::default();
    for event in [Ev::Open, Ev::Reload, Ev::Settle] { w.apply(&event, &mut 0); }
    let watched = reloaded.then(|| w.session_now());
    if reloaded { w.apply(&Ev::Reload, &mut 0); }
    let live = w.session_now();
    let batch = crate::session::before_watch(watched, move || Some(live.clone()), || {
        admit();
        std::mem::take(&mut super::queue().waiting)
    });
    w.outstanding.extend(1..=batch.iter().filter(|p| matches!(p, Pending::Event(..) | Pending::Reply(..))).count() as u32);
    w.send(batch);
    w
}

#[test]
fn p5_every_receipt_names_its_strip_item() {
    let w = before_watch(true, || {
        let replies = [
            Response::Read,
            Response::Changed(Setting::Applied),
            Response::Changed(Setting::Binding("capture".into())),
            Response::Changed(Setting::Created("c1".into())),
            Response::Changed(Setting::Restored("c2".into())),
            Response::Refused { field: Some("mic".into()), why: "missing".into() },
            Response::Refused { field: None, why: "invalid".into() },
        ];
        for (i, response) in replies.into_iter().enumerate() {
            super::answer(&format!("n{}", i + 1), response, || (Msg::new("status"), 1));
        }
    });
    assert!(w.violations.is_empty(), "{:?}", w.violations);
    assert_eq!(w.mail_text().matches("kind = \"receipt\"").count(), 7);
    assert!(w.mail_text().contains("kind = \"status\""), "{:?}", w.trace);
}

#[test]
fn early_action() {
    let w = before_watch(true, || {
        let mut book = Book::default();
        let line = book.number(Line::new("", "claude", "reply"));
        let mut steps = crate::wire::Steps::default();
        steps.reload();
        super::reply(book.reply(line, steps).unwrap());
    });
    assert!(w.withheld.is_empty() && w.mail_text().contains(r#"text = "reply" }, { kind = "act", slot = "", of = 1"#), "withheld {:?}", w.withheld);
}

#[test]
fn early_takeover_line() {
    let w = before_watch(false, || super::send(&Book::default().number(Line::new("", "error", "recovered")).msg()));
    assert!(w.mail_text().contains("recovered"), "{}", w.mail_text());
}

#[test]
fn delayed_observation_preserves_new_process_events() {
    let mail = last_mail(&run(&regressions()[0].1).1);
    assert!(mail.contains("\"m42\""), "{mail}");
}

#[test]
fn failed_publication_cannot_follow_a_crash() {
    let mail = last_mail(&run(&regressions()[1].1).1);
    assert!(!mail.contains("\"m8\""), "{mail}");
}

#[test]
fn takeover_repairs_even_the_last_available_bell() {
    let mut w = World::default();
    for event in [Ev::Open, Ev::Reload, Ev::Burst(SLOTS-1), Ev::Fail(Fault::Ring), Ev::Now(7)] {
        w.apply(&event, &mut 0);
    }
    assert_eq!(field(&w.mail_text(), "bell"), Some(SLOTS.into()));
    assert!(!w.rung.contains(&(w.set, SLOTS)));
    w.apply(&Ev::Restart, &mut 0);
    assert!(w.rung.contains(&(w.set, SLOTS)));
    assert_eq!(w.mail_text().matches("\"m7\"").count(), 1);
}

#[test]
fn a_failed_admission_cannot_carry_an_action_into_another_process() {
    let mut w = World::default();
    for event in [Ev::Open, Ev::Reload, Ev::Fail(Fault::Keep), Ev::Line(8, true), Ev::Crash, Ev::Now(9)] {
        w.apply(&event, &mut 0);
    }
    assert_eq!(w.withheld, [1]);
    let mail = w.mail_text();
    assert!(mail.contains("\"m8\"") && mail.contains("\"m9\"") && !mail.contains("\"a8\""), "{mail}");
}

#[test]
fn idle_last_ring_is_completed() {
    let mut world = World::default();
    for event in &regressions()[2].1 { world.apply(event, &mut 0); }
    let n = field(&world.mail_text(), "bell").unwrap() as u32;
    assert_eq!(n, 1);
    assert!(world.rung.contains(&(world.set, n)), "bell {n} missing from {:?}", world.rung);
}

#[test]
fn equal_content_advances_order_without_spending_a_bell() {
    let mut w = World::default();
    for e in [Ev::Open, Ev::Reload, Ev::Seen, Ev::Status(1)] { w.apply(&e, &mut 0); }
    let n = field(&w.mail_text(), "bell");
    w.apply(&Ev::StatusLate(2), &mut 0);
    w.apply(&Ev::Status(1), &mut 0);
    assert!(w.mail_text().contains("\"s1\""), "{}", w.mail_text());
    assert_eq!(field(&w.mail_text(), "bell"), n);
    assert_eq!(w.inbox.unwrap().revision(), 3);
}

#[test]
fn a_superseded_hold_writes_neither_file() {
    let mut w = World::default();
    for e in [Ev::Open, Ev::Reload, Ev::Status(1), Ev::Status(2), Ev::Fail(Fault::Keep)] {
        w.apply(&e, &mut 0);
    }
    let before = w.trace.len();
    w.status(1, 1);
    assert!(w.faults.contains(&Fault::Keep));
    assert_eq!(before, w.trace.len());
    assert!(w.retry.is_empty());
}

#[test]
fn retirement_wins_over_an_earlier_value_in_the_same_batch() {
    let mut w = World::default();
    w.apply(&Ev::Open, &mut 0);
    w.apply(&Ev::Reload, &mut 0);
    w.send(vec![Pending::Hold("status".into(), Some(Msg::new("status").text("text", "s1")), 1, Delivery::Wake, None),
        Pending::Hold("status".into(), None, 2, Delivery::Wake, None)]);
    assert!(!w.mail_text().contains("\"s1\""), "{}", w.mail_text());
}

/// The gate's fixed histories.
const SEEDS: u64 = 200;
const EVENTS: usize = 60;
const BURST_EVERY: u64 = 100;

#[test]
fn the_channel_holds_its_properties_over_seeded_histories() {
    let mut found: BTreeMap<String, (u64, Vec<Ev>)> = BTreeMap::new();
    let dir = std::env::var_os("WC_HARNESS_TRACE").map(std::path::PathBuf::from);
    if let Some(dir) = &dir { std::fs::create_dir_all(dir).unwrap(); }
    for (seed, events) in histories() {
        let (violations, trace) = run(&events);
        for violation in violations {
            found.entry(property(&violation).to_string()).or_insert((seed, events.clone()));
        }
        if let Some(dir) = &dir {
            std::fs::write(dir.join(format!("seed-{seed}.json")), trace_json(&trace).to_string()).unwrap();
        }
    }
    if let Some((prop, (seed, events))) = found.first_key_value() {
        let shown = shrink(events.clone(), prop);
        let said = run(&shown).0.into_iter().find(|v| property(v) == prop).unwrap();
        panic!("{prop} (seed {seed}): {said} {shown:?}");
    }
}
