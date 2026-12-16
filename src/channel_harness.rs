//! The channel harness: the real channel and inbox code (`deliver_batch`,
//! `inbox::send_with`, `settle_with`, `rewrite_with`, `sent_with`) driven over
//! seeded random histories of game events in an in-memory world that
//! implements both `Io` traits, with the properties checked after every step
//! and a failing history shrunk to its shortest (S:\wc-think\channel-design\
//! requirements.md, P; interface.md, step 2). The world models the PC's files,
//! the game's save and process, and the bells; it decides nothing the channel
//! decides. What the game then applies is checked by replaying the trace
//! through the real Link.lua (stage B).

use super::{deliver_batch, Io as ChannelIo, Pending};
use crate::cells::Named;
use crate::inbox::{self, Io as InboxIo, Refused, Writes};
use crate::message::{Line, Msg};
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
    /// The session watcher settles the session the save now shows.
    Settle,
    /// `/reload`: the save written (the load count up; the first one also
    /// records the owner), the UI loads again in the same process.
    Reload,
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
    /// event: the heartbeat's snapshot racing an answer's.
    StatusLate(u32),
    /// A settings answer: the status it depends on held, then the answer
    /// (`channel::answer`).
    Answer(u32),
    /// The PC sees the game's current load named in the screen's corner
    /// (Strip.lua `Name`), at whatever moment.
    Seen,
    /// The PC sees the load before the current one named: a reload's last
    /// frame, read after the next session began.
    SeenStale,
    Complete,
    FalseRing,
    /// A held key is no longer held (`channel::release`: the usage footer when
    /// agents go off).
    Retire,
    /// The companion restarts while the game runs: its owners number past what
    /// inbox.json has held (`channel::start`, inbox::held_revision).
    Restart,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum Fault {
    WriteMail,
    Keep,
    Load,
    Ring,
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
    clock: u64,
    /// The ledger's unsaved lines.
    lines: Vec<Line>,
    /// Alerts, by the UI session they fell in.
    alerts: BTreeMap<(u64, Option<u64>), u32>,
    violations: Vec<String>,
    /// Actions the sender reported as not run (ledger::withheld).
    withheld: Vec<u64>,
    /// Every Mail.lua published and every ring, for the Lua replay (stage B).
    trace: Vec<Step>,
    /// The newest status id the published mail has carried, and the highest
    /// revision it has carried for it.
    mail_status: u32,
    mail_v: u64,
    /// The current load's token, and how many loads there have been.
    token: Option<String>,
    /// The current load and the one before it, as the corner names them.
    named: Option<Named>,
    named_before: Option<Named>,
    loads_seen: u32,
    /// A status made but not yet delivered (`StatusLate`).
    late: Option<(u32, u64)>,
    /// The owners' revision counter (channel::revision's role).
    revision: u64,
    retry: Vec<Pending>,
    outstanding: Vec<u32>,
    next_line: u64,
    mail_value: Option<u32>,
}

#[derive(Clone, Debug)]
enum Step {
    Mail(Vec<u8>),
    Ring(u64, u32),
    Clear(u64),
    Checkpoint,
    FalseRing,
    Outcome(u32, Option<u32>),
    /// The game's UI loads anew, after a `/reload` (saved), a crash (nothing
    /// saved) or the game opening; or the game closes (saved).
    Game(&'static str, Option<String>),
    /// Message `id` was sent in UI session `number` of game process `process`.
    Sent { id: u32, kind: &'static str, number: u64, process: Option<u64> },
    /// Status `id` was held.
    Held(u32),
}



/// A history's trace as JSON, for the Lua replay: every Mail.lua published,
/// every ring, every UI load, in order.
fn trace_json(trace: &[Step]) -> serde_json::Value {
    serde_json::Value::Array(trace.iter().map(|step| match step {
        Step::Mail(bytes) => serde_json::json!({ "mail": String::from_utf8_lossy(bytes) }),
        Step::Clear(set) => serde_json::json!({ "clear": set }),
        Step::Checkpoint => serde_json::json!({ "ready": true }),
        Step::FalseRing => serde_json::json!({ "falseRing": true }),
        Step::Outcome(id, n) => serde_json::json!({ "outcome": id, "write": n }),
        Step::Ring(set, n) => serde_json::json!({ "ring": [set, n] }),
        Step::Game(what, token) => serde_json::json!({ "game": what, "token": token }),
        Step::Sent { id, kind, number, process } => serde_json::json!({ "sent": id, "kind": kind, "session": number, "process": process }),
        Step::Held(id) => serde_json::json!({ "held": id }),
    }).collect())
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
        if let Some(kept) = self.inbox.as_ref()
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
        self.retry = deliver_batch(self, batch, true, |_| true).unwrap_or_default();
    }

    fn admit(&mut self, id: u32, kind: &'static str) {
        self.trace.push(Step::Sent { id, kind, number: self.session_now().number(), process: self.game });
        self.outstanding.push(id);
    }

    fn next_revision(&mut self) -> u64 {
        self.revision += 1;
        self.revision
    }

    fn apply(&mut self, ev: &Ev, ids: &mut u32) {
        // a status made at the last step arrives after this step's own events
        let late = self.late.take();
        match ev {
            Ev::Now(id) => {
                self.admit(*id, "notice");
                self.send(vec![Pending::Now(Msg::new("notice").text("text", &format!("m{id}")))]);
            }
            Ev::Line(id, action) => {
                self.admit(*id, if *action { "action" } else { "line" });
                self.next_line += 1;
                let n = self.next_line;
                let mut line = Line::new("", "claude", &format!("m{id}")).steps(action.then(|| Msg::new("macro").text("text", &format!("a{id}"))));
                line.n = n;
                self.lines.push(line.clone());
                self.send(vec![Pending::Line(line)]);
            }
            Ev::Settle => {
                // as tend_bells
                let session = self.session_now();
                let _ = inbox::settle_with(self, &session);
            }
            Ev::Status(id) => {
                let rev = self.next_revision();
                self.trace.push(Step::Held(*id));
                self.send(vec![Pending::Hold("status".into(), Some(Msg::new("status").text("text", &format!("s{id}"))), rev)]);
            }
            Ev::StatusLate(id) => {
                let rev = self.next_revision();
                self.trace.push(Step::Held(*id));
                self.late = Some((*id, rev));
            }
            Ev::Answer(id) => {
                self.trace.push(Step::Held(*id));
                self.admit(*id, "answer");
                let rev = self.next_revision();
                self.send(vec![
                    Pending::Hold("status".into(), Some(Msg::new("status").text("text", &format!("s{id}"))), rev),
                    Pending::Now(Msg::new("answer").text("text", &format!("n{id}")).text("after", &format!("s{id}"))),
                ]);
            }
            Ev::Reload => {
                if self.game.is_none() { return }
                self.save();
                let token = self.new_load();
                self.trace.push(Step::Game("reload", token));
            }
            Ev::Crash => {
                if self.game.is_none() { return }
                self.next_process += 1;
                self.game = Some(self.next_process);
                let token = self.new_load();
                self.trace.push(Step::Game("crash", token));
            }
            Ev::Close => {
                if self.game.is_none() { return }
                self.save();
                self.game = None;
                self.token = None;
                self.named_before = self.named.take();
                self.trace.push(Step::Game("close", None));
            }
            Ev::Open => {
                if self.game.is_some() { return }
                self.next_process += 1;
                self.game = Some(self.next_process);
                let token = self.new_load();
                self.trace.push(Step::Game("open", token));
            }
            Ev::Complete => self.send(Vec::new()),
            Ev::FalseRing => self.trace.push(Step::FalseRing),
            Ev::Seen => {
                if let Some(load) = self.named {
                    self.send(vec![Pending::Stamp(load)]);
                }
            }
            Ev::SeenStale => {
                if let Some(load) = self.named_before {
                    self.send(vec![Pending::Stamp(load)]);
                }
            }
            Ev::Retire => {
                let rev = self.next_revision();
                self.send(vec![Pending::Hold("status".into(), None, rev)]);
            }
            Ev::Restart => {
                self.late = None;
                self.revision = self.inbox.as_ref().map_or(0, Writes::revision);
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
        if let Some((id, rev)) = late {
            self.send(vec![Pending::Hold("status".into(), Some(Msg::new("status").text("text", &format!("s{id}"))), rev)]);
        }
        self.clock += 1;
    }

    /// A new UI load: its token, as Link names it.
    fn new_load(&mut self) -> Option<String> {
        self.loads_seen += 1;
        let load = Named { session: self.session_now().number(), name: u64::from(self.loads_seen) * 1000 };
        self.named_before = self.named.replace(load);
        self.token = Some(load.name.to_string());
        self.token.clone()
    }

    /// The game's save: the load count up, the owner recorded at the first,
    /// the lines the mail carried held.
    fn save(&mut self) {
        self.loads += 1;
        self.owner.get_or_insert_with(|| OWNER.into());
        let mail = self.mail_text();
        self.lines.retain(|line| !mail.contains(&format!("\"{}\"", line.text)));
    }
}

impl InboxIo for World {
    fn session(&mut self) -> io::Result<Session> { Ok(self.session_now()) }
    fn mailbox(&self) -> bool { true }
    fn load(&mut self) -> io::Result<Option<Writes>> {
        self.fail(Fault::Load)?;
        Ok(self.inbox.clone())
    }
    fn keep(&mut self, writes: &Writes) -> io::Result<()> {
        self.fail(Fault::Keep)?;
        self.inbox = Some(writes.clone());
        Ok(())
    }
    fn write_mail(&mut self, bytes: &[u8]) -> io::Result<()> {
        self.fail(Fault::WriteMail)?;
        self.mail = bytes.to_vec();
        // P4: what the game can read never goes back to an older status, at any write
        const MARK: &str = "kind = \"status\", text = \"s";
        let mail = self.mail_text();
        let mut value = None;
        if let Some(at) = mail.find(MARK) {
            let id: u32 = mail[at + MARK.len()..].split(|c: char| !c.is_ascii_digit()).next().and_then(|d| d.parse().ok()).unwrap_or(0);
            value = Some(id);
            if id < self.mail_status {
                self.violations.push(format!("K5 write: the mail went back from status s{} to s{id}", self.mail_status));
            }
            self.mail_status = self.mail_status.max(id);
        }
        // K9: a held value is numbered past every one the mail carried for its
        // key, across a retirement and a companion's restart: the open game
        // applies only a number past the one it holds (Link.lua `hold`)
        const V: &str = "key = \"status\", v = ";
        if let Some(at) = mail.find(V) {
            let v: u64 = mail[at + V.len()..].split(|c: char| !c.is_ascii_digit()).next().and_then(|d| d.parse().ok()).unwrap_or(0);
            if v < self.mail_v || (v == self.mail_v && self.mail_value != value) {
                self.violations.push(format!("K9 write: status numbered {v}, below the {} the mail carried", self.mail_v));
            }
            self.mail_value = value;
            self.mail_v = self.mail_v.max(v);
        }
        self.trace.push(Step::Mail(self.mail.clone()));
        Ok(())
    }
    fn stream(&mut self, _: &Key) -> Option<String> { None }
    fn joined(&mut self, _: u64) {}
    fn rung(&self, set: u64, n: u32) -> bool { self.rung.contains(&(set, n)) }
    fn ring(&mut self, set: u64, n: u32) -> io::Result<()> {
        self.fail(Fault::Ring)?;
        // nothing is written for a closed game: no slot can read it
        if self.game.is_none() {
            self.violations.push(format!("K6 ring {set}-{n}: a bell rung while the game is closed"));
        }
        // P7, C7: a ring loads a slot that reads the mail as it stands; it
        // must find this session's write n there for an owner
        let mail = self.mail_text();
        if !mail.contains("owner = \"") || field(&mail, "bell").is_none_or(|bell| bell < n as u64) {
            self.violations.push(format!("K2 ring {set}-{n}: the mail it loads has no owner or no write {n}"));
        }
        self.rung.insert((set, n));
        self.trace.push(Step::Ring(set, n));
        Ok(())
    }
    fn empty(&mut self, set: u64) -> io::Result<()> {
        self.trace.push(Step::Clear(set));
        self.rung.retain(|(s, _)| *s != set);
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
    fn mail(&mut self) -> (Vec<Msg>, Vec<Msg>) { (self.lines.iter().map(|l| l.msg(false)).collect(), Vec::new()) }
    fn note(&mut self, _: &str, _: &str) {}
    fn now(&self) -> (u64, u128) { (self.clock, self.clock as u128 * 1000) }
}

impl ChannelIo for World {
    fn sent(&mut self) -> Option<u32> { inbox::sent_with(self) }
    fn send(&mut self, batch: &inbox::Batch, allow: fn(&Msg) -> bool) -> Result<Option<u32>, Refused> {
        let result = inbox::send_with(self, batch, allow);
        if !matches!(result, Err(Refused::Later(_))) {
            for id in self.outstanding.drain(..) {
                self.trace.push(Step::Outcome(id, result.as_ref().ok().copied().flatten()));
            }
        }
        result
    }
    fn rewrite(&mut self) -> io::Result<()> {
        let mail = InboxIo::mail(self);
        inbox::rewrite_with(self, move || mail)
    }
    fn withheld(&mut self, _: &str, n: u64, _: &str) { self.withheld.push(n); }
    fn note(&mut self, _: &str, _: &str) {}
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
            0..=29 => Ev::Now(id),
            30..=32 => Ev::Status(id),
            33..=34 => Ev::StatusLate(id),
            35..=39 => Ev::Answer(id),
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
    // every load is named in the corner (Link: from the load while the companion
    // is heard); the PC sees it some steps later, before or after other events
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
    world.faults.clear();
    world.apply(&Ev::Complete, &mut ids);
    world.trace.push(Step::Checkpoint);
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

/// The properties today's channel is known to break, with the failure each
/// stands for (requirements.md, F). The harness must find each by itself; the
/// interface's steps turn them green, one by one, and remove them from here.
const KNOWN: &[(&str, &str)] = &[];

/// The seeds whose traces the gate replays through the real Link.lua
/// (tools/channel_traces/, tools/test_channel_replay.py): a crash with an
/// answer in flight, a crash with lines, a burst past the bells. Derived from
/// the harness and checked current here, never edited by hand.
const REPLAYED: &[u64] = &[6, 9, 100];

#[test]
fn the_replayed_traces_are_the_harness_s_own() {
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("tools/channel_traces");
    let write = std::env::var_os("WC_HARNESS_WRITE_TRACES").is_some();
    for (seed, events) in REPLAYED.iter().map(|seed| (*seed, history(*seed, EVENTS, false))).chain(regressions()) {
        let (_, trace) = run(&events);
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
    // the heartbeat's snapshot (made first, delivered last) racing an answer's
    let history = [Ev::Open, Ev::Reload, Ev::Seen, Ev::StatusLate(1), Ev::Answer(2), Ev::Now(3), Ev::Now(4)];
    let (violations, trace) = run(&history);
    let last_mail = trace.iter().rev().find_map(|s| match s { Step::Mail(m) => Some(String::from_utf8_lossy(m).into_owned()), _ => None }).unwrap_or_default();
    assert!(violations.is_empty(), "{violations:?}");
    assert!(last_mail.contains("text = \"s2\""), "the newer status is what the game reads: {last_mail}");
}

fn last_mail(trace: &[Step]) -> String {
    trace.iter().rev().find_map(|s| match s { Step::Mail(m) => Some(String::from_utf8_lossy(m).into_owned()), _ => None }).unwrap_or_default()
}

#[test]
fn a_reload_s_last_frame_preserves_the_next_session() {
    // the old load's name read after the reload's save: the next session's
    // writes before its own name is seen are kept, and reach its load
    let history = [Ev::Open, Ev::Reload, Ev::Seen, Ev::Reload, Ev::SeenStale, Ev::Now(1), Ev::Seen, Ev::Now(2)];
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
    assert!(last_mail(&trace).contains("v = 4,"), "{}", last_mail(&trace));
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
    let batch = inbox::Batch { messages: vec![Msg::new("notice").text("text", "late")], ..Default::default() };
    assert!(matches!(inbox::send_with(&mut world, &batch, |_| true), Err(inbox::Refused::Never(_))));
    world.apply(&Ev::Line(9, true), &mut ids);
    world.apply(&Ev::Status(7), &mut ids);
    assert_eq!(world.trace.iter().filter(|s| matches!(s, Step::Ring(..))).count(), rings, "no bell rung for a closed game");
    assert_eq!(world.withheld.len(), 1, "the line's action is reported as not run");
    assert!(world.mail_text().contains("text = \"s7\""), "the held value is kept for the next load");
    assert!(world.violations.is_empty(), "{:?}", world.violations);
}

fn regressions() -> [(u64, Vec<Ev>); 5] {
    use Ev::*;
    [
        (201, vec![Open, Reload, Seen, Crash, Settle, SeenStale, Now(42), Seen]),
        (202, vec![Open, Reload, Seen, Fail(Fault::WriteMail), Now(8), Crash, Complete, Seen]),
        (203, vec![Open, Reload, Seen, Fail(Fault::Ring), Now(7), Complete, Restart]),
        (204, vec![Open, Reload, Seen, Now(6), Crash, FalseRing, Settle, Seen]),
        (205, vec![Open, Reload, Seen, Reload, Settle, SeenStale, Now(42), Seen]),
    ]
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
fn idle_last_ring_is_completed() {
    let mut world = World::default();
    for event in &regressions()[2].1 { world.apply(event, &mut 0); }
    let n = field(&world.mail_text(), "bell").unwrap() as u32;
    assert!(world.rung.contains(&(2, n)), "bell {n} missing from {:?}", world.rung);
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
fn retirement_wins_over_an_earlier_value_in_the_same_batch() {
    let mut w = World::default();
    w.apply(&Ev::Open, &mut 0);
    w.apply(&Ev::Reload, &mut 0);
    w.send(vec![Pending::Hold("status".into(), Some(Msg::new("status").text("text", "s1")), 1),
        Pending::Hold("status".into(), None, 2)]);
    assert!(!w.mail_text().contains("\"s1\""), "{}", w.mail_text());
}

/// The gate's fixed histories.
const SEEDS: u64 = 200;
const EVENTS: usize = 60;
const BURST_EVERY: u64 = 100;

#[test]
fn the_channel_holds_its_properties_over_seeded_histories() {
    let mut found: BTreeMap<String, (u64, Vec<Ev>)> = BTreeMap::new();
    for (seed, events) in histories() {
        for violation in run(&events).0 {
            found.entry(property(&violation).to_string()).or_insert((seed, events.clone()));
        }
    }
    // WC_HARNESS_SHRINK=1 shrinks every finding; otherwise only the unexpected
    let shrink_all = std::env::var_os("WC_HARNESS_SHRINK").is_some();
    let mut report = Vec::new();
    for (prop, (seed, events)) in &found {
        let known = KNOWN.iter().any(|(k, _)| k == prop);
        let shown = if known && !shrink_all { events.clone() } else { shrink(events.clone(), prop) };
        let said = run(&shown).0.into_iter().find(|v| property(v) == prop).unwrap_or_default();
        report.push(format!("{prop} (seed {seed}, {} events): {said}", shown.len()));
        if !known || shrink_all { report.push(format!("    {shown:?}")); }
    }
    println!("{}", report.join("\n"));
    // WC_HARNESS_TRACE=<dir>: each seed's trace for the Lua replay (stage B)
    if let Some(dir) = std::env::var_os("WC_HARNESS_TRACE") {
        let dir = std::path::PathBuf::from(dir);
        std::fs::create_dir_all(&dir).unwrap();
        for (seed, events) in histories() {
            let (_, trace) = run(&events);
            std::fs::write(dir.join(format!("seed-{seed}.json")), trace_json(&trace).to_string()).unwrap();
        }
    }
    let unknown: Vec<_> = found.keys().filter(|p| !KNOWN.iter().any(|(k, _)| k == p)).collect();
    assert!(unknown.is_empty(), "properties broken that no known failure accounts for:\n{}", report.join("\n"));
    let missed: Vec<_> = KNOWN.iter().filter(|(k, _)| !found.contains_key(*k)).collect();
    assert!(missed.is_empty(), "known failures the harness did not find: {missed:?}");
}
