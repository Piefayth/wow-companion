//! The ledger: every conversation line until the game has saved it, and every
//! request's state, on disk (docs/proposals/ledger.md).
//!
//! - A line is numbered in its conversation here (1, 2, 3..., no gaps) and kept
//!   until a save shows the game holds it (`WowCompanionAgentDB.lines[conversation]`,
//!   the highest number it holds with none missing below).
//! - The book is the only request table. A transition changes a private copy.
//!   Only a successful replacement makes its state and effects visible.
//! - The inbox (src/inbox.rs), the mailbox addon's `Mail.lua`, which the game
//!   reads at every login and reload, carries every unconfirmed line and every
//!   job's state: lines made while the game was closed are in the window when it
//!   opens.

use std::{fs, io, path::{Path, PathBuf}, sync::Mutex};
use crate::{context::AGENT, session::{self, Key, Mailbox}, jobs};
use std::collections::{BTreeMap, BTreeSet};

use wow_companion_voice::Slot;
use crate::message::{Line, Msg, Reply, State};
use crate::wire::Steps;
use crate::savedvars::{self, Lua};

/// Main's accepted request to look after the save changes. Before the first
/// observed session, any save satisfies the wait.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
struct Look {
    since: Option<u128>,
    reply: u64,
}

/// Each receipt covers the queued prefix through its ticket, even if the ticket is later cancelled.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
struct Launch {
    lead: u64,
    attempt: u32,
    interrupted: bool,
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pickups: BTreeMap<u64, u64>,
}

impl Launch {
    fn first(lead: u64) -> Self {
        Self { lead, attempt: 1, interrupted: false, pickups: BTreeMap::new() }
    }
}

pub(crate) enum Work {
    Reset(String),
    Resume(u64),
    Launch { lead: u64, said: String, think: Option<String> },
}

#[derive(Clone, Copy)]
pub(crate) enum Submission<'a> {
    Claim(&'a str),
    Voice(u64),
    Automatic,
}

/// What the ledger holds; pure, so its rules are tested without files.
#[derive(Clone, Default, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Book {
    look: Option<Look>,
    /// An accepted answer and its resume point share a single replacement.
    /// Materialize under the conversation lock before the slot can run again.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    cursors: BTreeMap<String, (String, crate::conversation::Conversation)>,
    account: Option<Mailbox>,
    claims: BTreeMap<String, u64>,
    /// A claim retains its exact input until confirmation so a reused nonce cannot accept different words.
    words: BTreeMap<u64, (jobs::Sender, String)>,
    /// Queued inputs retain their line number across saves. A reply follows the
    /// last delivery, even if its receipt never comes back and the inputs stay queued.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    through: BTreeMap<u64, u64>,
    leaders: BTreeMap<String, Launch>,
    withdrawn: BTreeMap<String, Vec<String>>,
    #[serde(default)]
    module_rev: u64,
    /// Accepted module revisions still to be written to the player's files.
    modules: BTreeMap<String, Option<String>>,
    /// An accepted reset must finish on its recorded engine before this slot runs again.
    resets: BTreeMap<String, BTreeSet<String>>,
    /// Promised live actions awaiting a receipt or a final explanation.
    actions: BTreeSet<(String, u64)>,
    /// The next number per conversation.
    next: BTreeMap<String, u64>,
    /// Every line the game has not saved yet, in the order they were numbered.
    lines: Vec<Line>,
    /// Every request the game has not saved an end for, and its state.
    jobs: Vec<(u64, String, State)>,
}

/// What a save says the game holds.
#[derive(Default, Debug)]
pub(crate) struct Held {
    /// Per conversation, the highest number held with none missing below; None
    /// when the save records no lines at all (its addon predates the ledger).
    pub(crate) lines: Option<BTreeMap<String, u64>>,
    /// Requests whose end the save records.
    pub(crate) ended: Vec<u64>,
}

impl Book {
    fn bind(&mut self, account: Option<&Mailbox>) -> io::Result<()> {
        if self.account.is_some() && self.account.as_ref() != account {
            return Err(io::Error::other("Link account differs from the request ledger, refusing reconciliation"));
        }
        // Accepted module revisions are the player's files, no account's history.
        if self.account.is_none() && *self != (Book { modules: self.modules.clone(), ..Book::default() }) {
            return Err(io::Error::other("unbound history cannot be assigned to a new account"));
        }
        self.account = account.cloned();
        Ok(())
    }

    /// Bind to `account` and number above the lines its Agent save holds, so
    /// lines numbered after binding never reuse numbers the game already has.
    fn bind_above(&mut self, account: Option<&Mailbox>) -> io::Result<()> {
        self.bind(account)?;
        if let Some(owner) = account && let Some(path) = owner.account.save(AGENT)? {
            let held = held_in(&savedvars::read(&path)?, &owner.id).map_err(|err| io::Error::other(format!("{}: {err}", path.display())))?;
            if let Some(lines) = &held.lines { self.continue_above(lines); }
        }
        Ok(())
    }

    pub(crate) fn module_rev(&self) -> u64 { self.module_rev }

    pub(crate) fn number(&mut self, mut line: Line) -> Line {
        let next = self.next.entry(line.slot.clone()).or_insert(1);
        line.n = *next;
        *next += 1;
        self.lines.push(line.clone());
        line
    }

    pub(crate) fn reply(&mut self, line: Line, steps: Steps) -> io::Result<Reply> {
        if steps.live() { self.actions.insert((line.slot.clone(), line.n)); }
        let act = steps.act(&line, |name, code| {
            self.modules.insert(name, code);
            self.module_rev += 1;
            self.module_rev
        })?;
        Ok(Reply { line, act })
    }

    fn outcome(&mut self, id: &(String, u64), why: Option<&str>) -> Option<Line> {
        if !self.actions.remove(id) { return None }
        if why.is_some() && id.0.is_empty() && self.look.as_ref().is_some_and(|look| look.reply == id.1) {
            self.look = None;
        }
        why.map(|why| self.number(Line::new(&id.0, "error", &format!("The action on reply {} {why}. Ask again if you still need it.", id.1))))
    }

    /// Numbers continue above what the game holds: a ledger lost or newer than
    /// the game's record never hands out a number the game already has.
    pub(crate) fn continue_above(&mut self, held: &BTreeMap<String, u64>) {
        for (slot, n) in held {
            let next = self.next.entry(slot.clone()).or_insert(1);
            *next = (*next).max(n + 1);
        }
    }

    /// Forget only lines and terminal jobs the game actually saved.
    pub(crate) fn confirm(&mut self, held: &Held) -> Vec<u64> {
        if let Some(lines) = &held.lines {
            self.continue_above(lines);
            self.lines.retain(|line| line.n > lines.get(&line.slot).copied().unwrap_or(0));
        }
        let ended: Vec<u64> = self
            .jobs
            .iter()
            .filter(|(id, _, state)| state.ended() && held.ended.contains(id))
            .map(|(id, _, _)| *id)
            .collect();
        self.jobs.retain(|(id, _, _)| !ended.contains(id));
        self.claims.retain(|_, id| !ended.contains(id));
        self.words.retain(|id, _| !ended.contains(id));
        self.through.retain(|id, _| !ended.contains(id));
        ended
    }

    fn state(&self, id: u64, slot: &str) -> Option<State> {
        self.jobs.iter().find(|(job, key, _)| *job == id && key == slot).map(|j| j.2)
    }

    pub(crate) fn owns_conversation(&self, slot: &str) -> bool {
        self.leaders.contains_key(slot) || self.cursors.contains_key(slot) || self.resets.contains_key(slot)
    }

    pub(crate) fn leader(&self, slot: &str) -> Option<(u64, u32)> {
        let l = self.leaders.get(slot)?;
        self.active(l.lead, slot).then_some((l.lead, l.attempt))
    }

    fn active(&self, id: u64, slot: &str) -> bool {
        self.leaders.get(slot).is_some_and(|l| l.lead == id && !l.interrupted) && self.state(id, slot) == Some(State::Running)
    }

    pub(crate) fn queue(&mut self, id: u64, slot: &str, from: jobs::Sender, words: &str, claim: Option<&str>) -> Line {
        if slot.is_empty() { self.look = None; }
        self.jobs.push((id, slot.into(), State::Queued));
        self.words.insert(id, (from, words.into()));
        if let Some(key) = claim { self.claims.insert(key.to_owned(), id); }
        let line = self.number(Line::new(slot, "you", &from.shown(words)).job(id));
        self.through.insert(id, line.n);
        line
    }

    pub(crate) fn reset(&mut self, slot: &str, engine: &str) {
        self.resets.entry(slot.into()).or_default().insert(engine.into());
        self.withdrawn.remove(slot);
        if slot.is_empty() { self.look = None; }
    }

    pub(crate) fn reset_done(&mut self, slot: &str, engine: &str) -> Option<Line> {
        let pending = self.resets.get_mut(slot)?;
        if !pending.remove(engine) || !pending.is_empty() { return None }
        self.resets.remove(slot);
        Some(self.number(Line::new(slot, "reset", "")))
    }

    pub(crate) fn begin(&mut self, slot: &str) -> io::Result<Option<Work>> {
        if let Some((lead, _)) = self.leader(slot) { return Ok(Some(Work::Resume(lead))) }
        if let Some(engine) = self.resets.get(slot).and_then(|s| s.first()) {
            return Ok(Some(Work::Reset(engine.clone())));
        }
        let interrupted = self.leaders.contains_key(slot);
        let lead = if let Some(launch) = self.leaders.get_mut(slot) {
            launch.attempt = launch.attempt.checked_add(1).ok_or_else(|| io::Error::other("launch attempts exhausted"))?;
            launch.interrupted = false;
            launch.pickups.clear();
            launch.lead
        } else {
            let Some(&(id, ..)) = self.jobs.iter().find(|(_, key, s)| key == slot && *s == State::Queued) else { return Ok(None) };
            self.leaders.insert(slot.into(), Launch::first(id));
            id
        };
        self.through.insert(lead, self.next[slot] - 1);
        let compact = self.words[&lead].1 == jobs::COMPACT;
        let mut messages = Vec::new();
        let mut think = None;
        for (id, key, state) in &mut self.jobs {
            if key != slot || !matches!(state, State::Running | State::Queued) { continue }
            let (from, text) = &self.words[id];
            if *id != lead && (compact || text == jobs::COMPACT) { continue }
            if *state == State::Queued && *from == jobs::Sender::Think && think.is_none() {
                think = Some(from.said(text));
            }
            *state = State::Running;
            messages.push(from.said(text));
        }
        let mut said = if messages.len() == 1 {
            messages.pop().unwrap()
        } else {
            let mut all = jobs::Sender::Companion.said(if interrupted {
                "the player pressed Send now while you were on the first of these: that run was interrupted, not cancelled. Answer them all together:"
            } else {
                "several messages came one after another while you were busy; answer them together:"
            });
            for (i, message) in messages.iter().enumerate() {
                all.push_str(&format!("\n{}. {message}", i + 1));
            }
            all
        };
        if !compact {
            if let Some(words) = self.withdrawn.remove(slot) {
                let list: Vec<_> = words.iter().map(|s| format!("- \"{}\"", s.replace('\n', " "))).collect();
                let note = jobs::Sender::Companion.said(&format!(
                    "these earlier messages were cancelled while you were on them; they are withdrawn: do not answer or act on them, and do not count them as said:\n{}",
                    list.join("\n")
                ));
                said = format!("{note}\n\n{said}");
            }
        }
        Ok(Some(Work::Launch { lead, said, think }))
    }

    /// Offer only the uninterrupted prefix of player speech. Automatic work,
    /// developer messages and compaction retain their position in the queue.
    fn followups(&self, slot: &str, lead: u64, attempt: u32) -> impl Iterator<Item = u64> {
        let eligible = self.leader(slot) == Some((lead, attempt)) && self.words[&lead].1 != jobs::COMPACT;
        self.jobs.iter().filter(move |(_, key, state)| eligible && key == slot && *state == State::Queued)
            .map_while(|(id, ..)| {
                let (from, text) = self.words.get(id)?;
                (*from == jobs::Sender::Player && text != jobs::COMPACT).then_some(*id)
            })
    }

    fn undelivered(&self, lead: u64, ticket: u64) -> Option<u64> {
        let n = *self.through.get(&ticket)?;
        (n > *self.through.get(&lead)?).then_some(n)
    }

    pub(crate) fn ticket(&self, slot: &str, lead: u64, attempt: u32) -> Option<u64> {
        let id = self.followups(slot, lead, attempt).last()?;
        self.undelivered(lead, id).map(|_| id)
    }

    fn pickup(&mut self, slot: &str, lead: u64, attempt: u32, ticket: u64) -> io::Result<String> {
        let unavailable = || io::Error::other("That ticket is no longer available.");
        let through = self.undelivered(lead, ticket).ok_or_else(unavailable)?;
        let mut text = String::new();
        let found = self.followups(slot, lead, attempt).any(|id| {
            let (from, words) = &self.words[&id];
            text.push_str(&from.said(words));
            text.push('\n');
            id == ticket
        });
        if !found { return Err(unavailable()) }
        self.leaders.get_mut(slot).unwrap().pickups.insert(ticket, through);
        self.through.insert(lead, through);
        Ok(text)
    }

    fn join(&mut self, slot: &str, receipt: &str) -> Option<()> {
        let (lead, attempt) = self.leader(slot)?;
        let ticket = receipt.strip_prefix(&format!("{lead}:{attempt}:"))?.parse::<u64>().ok()?;
        let through = self.leaders.get_mut(slot)?.pickups.remove(&ticket)?;
        // Only cancellations can remove delivered inputs. A later pickup can
        // advance the reply further than the receipt the agent returns.
        for (id, key, state) in &mut self.jobs {
            if key == slot && *state == State::Queued && self.through.get(id).is_some_and(|n| *n <= through) {
                *state = State::Running;
            }
        }
        Some(())
    }

    fn interrupt(&mut self, slot: &str, req: u64) -> bool {
        if self.state(req, slot) != Some(State::Queued) { return false }
        if self.jobs.iter().any(|(id, key, state)| key == slot && *state == State::Running && self.words[id].1 != jobs::COMPACT) {
            if let Some(l) = self.leaders.get_mut(slot) { l.interrupted = true; }
        }
        true
    }

    fn end_run(&mut self, slot: &str, to: State) {
        self.leaders.remove(slot);
        for job in &mut self.jobs {
            if job.1 != slot || job.2 != State::Running { continue }
            if let Some((_, words)) = self.words.get(&job.0) {
                if to == State::Cancelled {
                    self.withdrawn.entry(slot.to_owned()).or_default().push(words.clone());
                }
            }
            job.2 = to;
        }
    }

    fn cancel(&mut self, slot: &str, req: u64) {
        let Some(job) = self.jobs.iter_mut().find(|(id, key, _)| *id == req && key == slot) else { return };
        if job.2 == State::Running {
            self.end_run(slot, State::Cancelled);
        } else if !job.2.ended() {
            job.2 = State::Cancelled;
        }
    }

    pub(crate) fn finish(&mut self, mut line: Line, lead: u64, to: State) -> Option<Line> {
        if !self.active(lead, &line.slot) { return None }
        line.through = self.through.get(&lead).copied();
        self.end_run(&line.slot, to);
        Some(self.number(line.job(lead)))
    }

    /// A published round belongs to an exact leader and conversation.
    /// Interrupted groups need only their words. Unpublished launches fail
    /// explicitly, since their external effects cannot be inferred.
    fn recover(&mut self, runs: &[(u64, String, u32)]) -> Vec<Line> {
        let missing: BTreeSet<_> = self.leaders.iter()
            .filter(|(slot, lead)| !lead.interrupted && !runs.iter().any(|(id, key, attempt)| (*id, *attempt) == (lead.lead, lead.attempt) && key == *slot))
            .map(|(slot, _)| slot.clone()).collect();
        self.leaders.retain(|key, _| !missing.contains(key));
        let mut lines = Vec::new();
        for (id, slot, state) in self.jobs.iter_mut() {
            if state.ended() || (*state == State::Running && !missing.contains(slot)) || (*state == State::Queued && self.words.contains_key(id)) {
                continue;
            }
            let text = format!(
                "That request ended when the companion stopped, while it was {}. Ask again.",
                state.name()
            );
            *state = State::Failed;
            lines.push(Line::new(slot, "error", &text).job(*id));
        }
        lines.into_iter().map(|line| self.number(line)).collect()
    }

    pub(crate) fn jobs(&self) -> &[(u64, String, State)] {
        &self.jobs
    }

    #[cfg(test)]
    pub(crate) fn lines(&self) -> &[Line] { &self.lines }

    /// How many lines the game has not saved yet.
    pub(crate) fn waiting(&self) -> usize {
        self.lines.len()
    }

    /// Every unconfirmed line and the current state of each job.
    pub(crate) fn mail(&self) -> (Vec<Msg>, Vec<Msg>) {
        let claims: BTreeMap<_, _> = self.claims.iter().map(|(key, &id)| (id, key.as_str())).collect();
        (
            self.lines.iter().map(Line::msg).collect(),
            self.jobs.iter().map(|(id, slot, state)| {
                let launch = self.leaders.get(slot).filter(|_| *state == State::Running)
                    .map(|l| (l.lead, l.attempt, self.through.get(&l.lead).copied()));
                crate::wire::job(*id, slot, *state, launch, claims.get(id).copied())
            }).collect(),
        )
    }
}

/// What a save holds, read from its text.
fn held_in(save: &str, owner: &str) -> Result<Held, String> {
    let db = savedvars::global(save, "WowCompanionAgentDB").ok_or("no WowCompanionAgentDB in the save")?;
    if !matches!(db, Lua::Table(_)) { return Err("invalid WowCompanionAgentDB".into()) }
    if db.text_of("mailOwner") != owner { return Err("unverified Agent save owner".into()) }
    let lines = db.get("lines").map(|lines| {
        let Lua::Table(entries) = lines else { return Err("invalid lines table") };
        let mut out = BTreeMap::new();
        for (key, val) in entries {
            match (key, val) {
                // JobsModel.lua stores out-of-order line numbers past a gap under `lines.above`.
                (Some(Lua::Text(k)), Lua::Table(_)) if k == "above" => continue,
                (Some(Lua::Text(slot)), v) => match v.number() {
                    Some(n) => {
                        out.insert(slot.clone(), crate::session::count(n).ok_or("invalid saved line number")?);
                    }
                    _ => return Err("invalid saved line number"),
                },
                _ => return Err("invalid saved line number"),
            }
        }
        Ok(out)
    }).transpose()?;
    let ended = db
        .get("jobModel")
        .and_then(|model| model.get("jobs"))
        .map(|jobs| {
            jobs.entries()
                .iter()
                .filter_map(|(key, job)| match key {
                    Some(Lua::Number(id)) if State::from_name(&job.text_of("state")).is_some_and(State::ended) => Some(crate::session::count(*id).filter(|id| *id > 0).ok_or("invalid saved job number")),
                    _ => None,
                })
                .collect::<Result<Vec<_>, _>>()
        }).transpose()?
        .unwrap_or_default();
    Ok(Held { lines, ended })
}

// ------------------------------------------------------------- the files

struct Store {
    book: Book,
    // A dictation-only install has Link but no Agent save or conversation file.
    ledger: Option<PathBuf>,
    outlet: Outlet,
}

/// The writer takes the latest snapshot after the ledger lock is released.
#[derive(Clone, Copy)]
pub(crate) struct Outlet {
    pub(crate) changed: fn(),
    pub(crate) post: fn(&Path, Line),
    pub(crate) numbered: fn(Option<Key>, Line),
    pub(crate) retire: fn(&str, u64, u32),
}

fn outlet() -> Option<Outlet> {
    LEDGER.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).as_ref().filter(|s| s.ledger.is_some()).map(|store| store.outlet)
}

static LEDGER: Mutex<Option<Store>> = Mutex::new(None);
/// What is wrong now, by kind; written to `ledger-problems.txt` for `doctor`
/// and the tray. Empty when all is well.
static PROBLEMS: Mutex<BTreeMap<&'static str, String>> = Mutex::new(BTreeMap::new());

fn problems_path() -> Option<PathBuf> {
    wow_companion_settings::made_dir().ok().map(|dir| dir.join("ledger-problems.txt"))
}

/// What is wrong with the ledger now, one line each, as `doctor` and the
/// tray show it (read from the file: they run in other processes).
pub(crate) fn problems() -> Vec<String> {
    problems_path()
        .and_then(|path| fs::read_to_string(path).ok())
        .map(|text| text.lines().filter(|line| !line.trim().is_empty()).map(str::to_string).collect())
        .unwrap_or_default()
}

/// Set (Some) or clear (None) one kind of problem. A new one is also said in
/// the window, once, unless it is about the window's own lines.
fn problem(kind: &'static str, text: Option<String>) -> Option<String> {
    let mut problems = PROBLEMS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let changed = match &text {
        Some(text) => problems.insert(kind, text.clone()).as_ref() != Some(text),
        None => problems.remove(kind).is_some(),
    };
    if changed {
        if let Some(path) = problems_path() {
            let all: String = problems.values().map(|text| format!("{text}\n")).collect();
            let _ = if all.is_empty() { fs::remove_file(path) } else { wow_companion_settings::replace_file(path, all) };
        }
        if let Some(text) = &text {
            eprintln!("ledger: {text}");
        }
    }
    text.filter(|_| changed)
}

/// Atomically replace the durable book before exposing any transition effects.
fn persist(path: &Path, book: &Book) -> io::Result<()> {
    disk::write(path, book)
}

/// Link receives the same projection with or without the conversation window.
pub(crate) fn running_mail() -> (Vec<Msg>, Vec<Msg>) {
    LEDGER.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).as_ref().map(|store| store.book.mail()).unwrap_or_default()
}

pub(crate) fn cursor_problem(error: Option<String>) {
    problem("cursor", error);
}

pub(crate) fn mailbox_problem(error: Option<String>) {
    problem("mailbox", error);
}

/// Report a newly observed problem once, after releasing the store lock.
fn say(addons: &Path, news: Vec<String>) {
    let Some(outlet) = outlet() else { return };
    for text in news {
        (outlet.post)(addons, Line::new("", "error", &format!("The companion's ledger: {text}")));
    }
}

/// The three PC records carry one top-level version (`v`). A record without one
/// is v0.6.4's: its reader's `older` says what of it carries over, and the original
/// stays beside it as `.json.bak`, saved only after every record passes.
pub(crate) mod disk {
    use std::{fs, io, path::{Path, PathBuf}};
    use serde_json::Value;

    #[derive(serde::Serialize)]
    struct Current<'a, T> {
        v: u8,
        #[serde(flatten)]
        body: &'a T,
    }

    pub fn write(path: &Path, body: &impl serde::Serialize) -> io::Result<()> {
        wow_companion_settings::replace_file(path, serde_json::to_vec(&Current { v: 1, body })?)
    }

    pub struct Snapshot {
        path: PathBuf,
        bytes: Vec<u8>,
    }

    impl Snapshot {
        pub fn verify(&self) -> io::Result<bool> {
            match fs::read(&self.path) {
                Ok(bytes) if bytes == self.bytes => Ok(true),
                Ok(_) => Err(io::Error::other(format!("{} contains a different recovery snapshot", self.path.display()))),
                Err(err) if err.kind() == io::ErrorKind::NotFound => Ok(false),
                Err(err) => Err(err),
            }
        }

        pub fn save(&self) -> io::Result<()> {
            if !self.verify()? {
                wow_companion_settings::replace_file(&self.path, &self.bytes)?;
                if !self.verify()? { return Err(io::Error::other("migration snapshot disappeared")) }
            }
            Ok(())
        }
    }

    /// `body` is None for no file, or for an older record nothing of which carries over.
    pub struct Record<T> {
        pub body: Option<T>,
        pub backup: Option<Snapshot>,
    }

    pub fn read<T: serde::de::DeserializeOwned>(path: &Path, older: impl FnOnce(Value) -> Result<Option<T>, String>)
        -> io::Result<Record<T>>
    {
        let bytes = match fs::read(path) {
            Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(Record { body: None, backup: None }),
            result => result?,
        };
        let invalid = |why: &str| io::Error::new(io::ErrorKind::InvalidData, format!("{}: {why}", path.display()));
        let mut json: Value = serde_json::from_slice(&bytes).map_err(|_| invalid("invalid or incomplete JSON"))?;
        match json.as_object_mut().ok_or_else(|| invalid("expected an object"))?.remove("v") {
            Some(v) if v.as_u64() == Some(1) => {
                let body = serde_json::from_value(json).map_err(|_| invalid("invalid record fields"))?;
                Ok(Record { body: Some(body), backup: None })
            }
            Some(v) => Err(invalid(&format!("unsupported version {}", v.as_u64().map_or("invalid".into(), |n| n.to_string())))),
            None => {
                let body = older(json).map_err(|why| invalid(&why))?;
                let backup = Snapshot { path: path.with_extension("json.bak"), bytes };
                backup.verify()?;
                Ok(Record { body, backup: Some(backup) })
            }
        }
    }

    /// Whether `json` has every one of `keys`: the shape an older writer always wrote.
    pub fn has_all(json: &Value, keys: &[&str]) -> bool {
        keys.iter().all(|key| json.get(key).is_some())
    }
}

fn valid_claim(key: &str) -> bool {
    !key.is_empty() && key.len() <= u16::MAX as usize && key.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'-')
}

fn load(path: &Path) -> io::Result<Option<Book>> {
    let book = disk::read(path, from_v064)?.body;
    if let Some(book) = &book { validate(path, book)?; }
    Ok(book)
}

/// v0.6.4's ledger names no account, so its lines, jobs and promised actions are
/// delivered to none (the player accepted dropping them, 2026-12-15); its accepted
/// module revisions are the player's files and carry over.
fn from_v064(json: serde_json::Value) -> Result<Option<Book>, String> {
    if !disk::has_all(&json, &["next", "modules", "actions", "lines", "jobs"]) {
        return Err("an unversioned ledger that is not v0.6.4's".into());
    }
    let modules = serde_json::from_value(json["modules"].clone()).map_err(|_| "v0.6.4's modules are invalid")?;
    Ok(Some(Book { modules, ..Book::default() }))
}

fn validate(path: &Path, book: &Book) -> io::Result<()> {
    let jobs: BTreeSet<_> = book.jobs.iter().map(|(id, ..)| *id).collect();
    let mut lines = BTreeSet::new();
    let numbered = |slot: &String, n: u64| n > 0 && book.next.get(slot).is_some_and(|next| n < *next);
    if book.cursors.iter().any(|(slot, (engine, cursor))| Slot::conversation(slot).map(Slot::key) != Some(slot)
            || !crate::conversation::catalogs().any(|e| e.cli == engine) || cursor.thread.as_ref().is_none_or(|s| s.is_empty()))
        || jobs.len() != book.jobs.len()
        || book.jobs.iter().any(|(id, slot, state)| *id == 0 || *id > crate::wire::UINT
            || !(Slot::conversation(slot).map(Slot::key) == Some(slot) || (slot == Slot::DICTATION.key() && state.ended())))
        || book.words.keys().any(|id| !jobs.contains(id))
        || book.through.keys().any(|id| !book.words.contains_key(id))
        || book.jobs.iter().any(|(id, slot, _)| book.through.get(id).is_some_and(|n| !numbered(slot, *n)))
        || book.claims.iter().any(|(key, id)| !valid_claim(key) || !book.words.contains_key(id))
        || book.leaders.iter().any(|(slot, l)| l.attempt == 0 || book.state(l.lead, slot) != Some(State::Running))
        || book.jobs.iter().any(|(id, slot, state)| *state == State::Running && (!book.words.contains_key(id) || !book.leaders.contains_key(slot)))
        || book.module_rev > crate::wire::UINT
        || book.next.values().any(|n| *n == 0 || *n > crate::wire::UINT + 1)
        || book.lines.iter().any(|line| !numbered(&line.slot, line.n) || !lines.insert((&line.slot, line.n)))
        || book.actions.iter().any(|(slot, n)| !numbered(slot, *n))
    {
        return Err(io::Error::new(io::ErrorKind::InvalidData, format!("{}: inconsistent job or line numbers", path.display())));
    }
    for line in &book.lines { line.try_msg()?; }
    Ok(())
}

pub(crate) struct Recovery {
    path: PathBuf,
    book: Book,
    pub backup: Option<disk::Snapshot>,
}

pub(crate) fn prepare(path: PathBuf, session: &crate::session::Session, agents: bool) -> io::Result<Recovery> {
    let disk::Record { body, backup } = disk::read(&path, from_v064)?;
    let mut book = body.unwrap_or_default();
    validate(&path, &book)?;
    if agents { book.bind_above(session.account.as_ref())? } else { book.bind(session.account.as_ref())? }
    Ok(Recovery { path, book, backup })
}

/// The engine subprocess fixtures have their own synthetic game and profile.
#[cfg(test)]
pub(crate) fn open(session: &crate::session::Session, agents: bool, runs: &[(u64, String, u32)], issued: &BTreeSet<(String, u64)>, outlet: Outlet) -> io::Result<(Vec<Line>, Vec<String>)> {
    let local = wow_companion_settings::made_dir()?;
    let addons = local.join("Interface/AddOns");
    let saves = local.join("WTF/Account/Test/SavedVariables");
    fs::create_dir_all(&saves)?;
    fs::write(saves.join("WowCompanion_Link.lua"), format!(r#"WowCompanionLinkDB = {{["mailOwner"]="Player-Test",["loads"]={}}}"#, session.loads))?;
    let verified = crate::session::Session::saved(&addons).unwrap();
    prepare(local.join("ledger.json"), &verified, agents)?.open(agents, runs, issued, outlet)
}

impl Recovery {
    pub fn open(self, agents: bool, runs: &[(u64, String, u32)], issued: &BTreeSet<(String, u64)>, outlet: Outlet) -> io::Result<(Vec<Line>, Vec<String>)> {
        let Self { path: ledger_path, mut book, backup } = self;
        if !agents {
            if backup.is_some() { persist(&ledger_path, &book)?; }
            let book = Book { account: book.account, ..Book::default() };
            *LEDGER.lock().unwrap_or_else(|p| p.into_inner()) = Some(Store { book, ledger: None, outlet });
            return Ok((Vec::new(), Vec::new()));
        }
        for id in book.actions.difference(issued).cloned().collect::<Vec<_>>() {
            book.outcome(&id, Some("expired before the companion recorded its delivery"));
        }
        let recovered = book.recover(runs);
        persist(&ledger_path, &book)?;
        let mut queued: BTreeSet<_> = book.resets.keys().chain(book.cursors.keys()).cloned().collect();
        for (id, slot, state) in book.jobs() {
            jobs::resume_above(*id);
            if !state.ended() { queued.insert(slot.clone()); }
        }
        let store = Store { book, ledger: Some(ledger_path), outlet };
        *LEDGER.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(store);
        if let Some(path) = problems_path() {
            let _ = fs::remove_file(path);
        }
        Ok((recovered, queued.into_iter().collect()))
    }
}

/// Only an Agent ledger keeps conversation lines.
pub(crate) fn number(line: Line) -> Result<Line, Line> {
    let mut guard = LEDGER.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let Some(store) = guard.as_mut().filter(|s| s.ledger.is_some() && s.book.account.is_some()) else { return Err(line) };
    let mut next = store.book.clone();
    let numbered = next.number(line.clone());
    if let Err(err) = store.commit(next) {
        eprintln!("cannot keep transcript line: {err}");
        return Err(line);
    }
    drop(guard);
    Ok(numbered)
}

impl Store {
    fn commit(&mut self, next: Book) -> io::Result<()> {
        if next == self.book { return Ok(()) }
        if next.account.is_none() { return Err(io::Error::other("save Link with /reload before recording requests")); }
        // A committed line must be deliverable even if its live write is lost.
        for line in next.lines.iter().rev() {
            if self.book.next.get(&line.slot).is_some_and(|n| line.n < *n) { break }
            line.try_msg()?;
        }
        if let Some(path) = &self.ledger { persist(path, &next)?; }
        let previous = std::mem::replace(&mut self.book, next);
        (self.outlet.changed)();
        for (slot, old) in &previous.leaders {
            if !old.interrupted && !self.book.active(old.lead, slot) {
                (self.outlet.retire)(slot, old.lead, old.attempt);
            }
        }
        let states: BTreeMap<_, _> = previous.jobs.iter().map(|(id, _, state)| (*id, *state)).collect();
        for (id, slot, state) in &self.book.jobs {
            let before = states.get(id).copied();
            if before != Some(*state) {
                crate::audit::note("job", slot, &format!("{id} {} -> {}", before.map_or("new", State::name), state.name()));
            }
        }
        Ok(())
    }

    fn change<T>(&mut self, transition: impl FnOnce(&mut Book) -> T) -> io::Result<T> {
        let mut next = self.book.clone();
        let effect = transition(&mut next);
        self.commit(next)?;
        Ok(effect)
    }

    fn accept(&mut self, line: Line, (lead, attempt): (u64, u32), steps: Steps,
        look: Option<Option<u128>>, reset: Option<&str>, receipt: Option<&str>, cursor: Option<(&str, crate::conversation::Conversation)>,
    ) -> io::Result<Option<Reply>> {
        if self.book.leader(&line.slot) != Some((lead, attempt)) { return Ok(None) }
        let mut next = self.book.clone();
        if let Some(receipt) = receipt { next.join(&line.slot, receipt); }
        if let Some((engine, state)) = cursor {
            next.cursors.insert(line.slot.clone(), (engine.to_owned(), state));
        }
        let Some(numbered) = next.finish(line, lead, State::Answered) else { return Ok(None) };
        if let Some(engine) = reset {
            next.reset(&numbered.slot, engine);
        }
        if numbered.slot.is_empty() && !next.resets.contains_key("") && !next.jobs.iter().any(|(_, slot, state)| slot.is_empty() && *state == State::Queued) {
            next.look = look.map(|since| Look { since, reply: numbered.n });
        }
        let reply = next.reply(numbered, steps)?;
        self.commit(next)?;
        Ok(Some(reply))
    }

    fn resume_look(&mut self, began: u128, words: &str) -> io::Result<Option<(u64, Line)>> {
        if !self.book.look.as_ref().is_some_and(|look| look.since != Some(began)) { return Ok(None); }
        let (id, line) = self.request("", jobs::Sender::Companion, words, Submission::Automatic)?;
        Ok(line.map(|line| (id, line)))
    }

    fn request(&mut self, slot: &str, from: jobs::Sender, words: &str, submission: Submission) -> io::Result<(u64, Option<Line>)> {
        // Already accepted work keeps its canonical ID across recovery and roster edits.
        if Slot::conversation(slot).map(Slot::key) != Some(slot) || words.trim().is_empty() {
            return Err(io::Error::other("invalid conversation or empty request"));
        }
        let (id, claim) = match submission {
            Submission::Claim(key) => {
                if !valid_claim(key) { return Err(io::Error::other("invalid submission id")) }
                if let Some(&id) = self.book.claims.get(key) {
                    if self.book.state(id, slot).is_none() || !self.book.words.get(&id).is_some_and(|(sender, text)| *sender == from && text == words) {
                        return Err(io::Error::other("submission id already belongs to another request"));
                    }
                    return Ok((id, None));
                }
                (jobs::next_id(), Some(key))
            }
            Submission::Voice(id) => {
                if self.book.state(id, slot) == Some(State::Cancelled) { return Ok((id, None)) }
                if crate::typed::conversation(slot) != Some(slot) { return Err(io::Error::other("Voice destination is no longer active")) }
                if jobs::heard(id, slot).as_deref() != Some(words) { return Err(io::Error::other("unknown voice request")) }
                (id, None)
            }
            Submission::Automatic => (jobs::next_id(), None),
        };
        self.change(|next| (id, Some(next.queue(id, slot, from, words, claim))))
    }
}

fn with_store<T>(f: impl FnOnce(&mut Store) -> io::Result<T>) -> io::Result<T> {
    let mut guard = LEDGER.lock().unwrap_or_else(|p| p.into_inner());
    f(guard.as_mut().filter(|s| s.ledger.is_some()).ok_or_else(|| io::Error::other("the request ledger is closed"))?)
}

/// No writes or receipt settlement against a different account.
pub(crate) fn bind(session: &crate::session::Session) -> io::Result<()> {
    let mut guard = LEDGER.lock().unwrap_or_else(|p| p.into_inner());
    if let Some(store) = guard.as_mut().filter(|s| s.book.account != session.account) {
        let mut next = store.book.clone();
        if store.ledger.is_some() { next.bind_above(session.account.as_ref())?; }
        else { next.bind(session.account.as_ref())?; }
        store.commit(next)?;
    }
    Ok(())
}

pub(crate) fn begin(slot: &str) -> io::Result<Option<Work>> {
    apply_cursor(slot)?;
    with_store(|store| store.change(|book| book.begin(slot))?)
}

fn apply_cursor(slot: &str) -> io::Result<()> {
    with_store(|store| {
        let Some((engine, cursor)) = store.book.cursors.get(slot) else { return Ok(()) };
        cursor.save(engine, slot)?;
        store.change(|book| { book.cursors.remove(slot); })
    })
}

#[derive(Clone, Copy, PartialEq, serde::Serialize, serde::Deserialize)]
pub(crate) enum RunOwner {
    Command,
    Request(u32),
}

/// Bind the command before spawn and check the same launch again while suspended.
pub(crate) fn with_owner<T>(slot: &str, id: u64, f: impl FnOnce(RunOwner) -> io::Result<T>) -> io::Result<T> {
    let guard = LEDGER.lock().unwrap_or_else(|p| p.into_inner());
    match guard.as_ref() {
        None => f(RunOwner::Command),
        Some(store) if store.book.active(id, slot) => f(RunOwner::Request(store.book.leaders[slot].attempt)),
        Some(_) => Err(io::Error::other("request stopped before launch")),
    }
}

pub(crate) fn pickup(slot: &str, lead: u64, attempt: u32, ticket: u64) -> io::Result<String> {
    with_store(|store| store.change(|book| book.pickup(slot, lead, attempt, ticket))?)
}

pub(crate) fn position(slot: &str, lead: u64, attempt: u32) -> Option<u64> {
    let ledger = LEDGER.lock().unwrap_or_else(|p| p.into_inner());
    let book = &ledger.as_ref()?.book;
    if book.leader(slot) != Some((lead, attempt)) { return None }
    book.through.get(&lead).copied()
}

pub(crate) fn leader(slot: &str) -> Option<(u64, u32)> {
    LEDGER.lock().unwrap_or_else(|p| p.into_inner()).as_ref()?.book.leader(slot)
}

#[cfg(test)]
pub(crate) fn state(slot: &str, id: u64) -> Option<State> {
    LEDGER.lock().unwrap_or_else(|p| p.into_inner()).as_ref()?.book.state(id, slot)
}

pub(crate) fn busy(slot: &str) -> bool {
    jobs::hearing(slot) || with_store(|store| Ok(store.book.jobs.iter().any(|(_, key, state)| key == slot && !state.ended()))).unwrap_or(false)
}

pub(crate) fn interrupt(slot: &str, req: u64) -> io::Result<bool> {
    with_store(|store| store.change(|book| book.interrupt(slot, req)))
}

pub(crate) fn cancel(slot: &str, req: u64) -> io::Result<()> {
    let mut destination = None;
    loop {
        let mut guard = LEDGER.lock().unwrap_or_else(|p| p.into_inner());
        if let Some(store) = guard.as_mut().filter(|s| s.book.state(req, slot).is_some()) {
            return store.change(|book| book.cancel(slot, req));
        }
        let Some(words) = jobs::heard(req, slot) else { return Ok(()) };
        if let Some(store) = guard.as_mut().filter(|s| s.book.account.is_some()) {
            // Only spoken words need a new line. Recheck ownership in case
            // submission finished while we were reading its destination.
            if !words.is_empty() && destination.is_none() {
                drop(guard);
                destination = Some(session::destination());
                continue;
            }
            let line = store.change(|book| {
                book.jobs.push((req, slot.into(), State::Cancelled));
                (!words.is_empty()).then(|| book.number(Line::new(slot, "you", &words).job(req)))
            })?;
            if let Some(line) = line { (store.outlet.numbered)(destination.flatten(), line); }
        }
        jobs::release(req, slot);
        return Ok(())
    }
}

pub(crate) fn finish_clip(job: u64, slot: &str, state: State) -> io::Result<bool> {
    let mut guard = LEDGER.lock().unwrap_or_else(|p| p.into_inner());
    if let Some(store) = guard.as_mut().filter(|s| s.book.account.is_some()) {
        if store.book.state(job, slot).is_some() { return Ok(false) }
        store.change(|book| book.jobs.push((job, slot.into(), state)))?;
    }
    Ok(true)
}

pub(crate) struct Completion<'a> {
    pub slot: &'a str,
    pub job: u64,
    pub attempt: u32,
    pub engine: &'a str,
    pub line: Line,
    pub steps: Steps,
    pub look: bool,
    pub fresh: bool,
    pub receipt: Option<&'a str>,
    pub cursor: crate::conversation::Conversation,
}

pub(crate) fn accept(c: Completion<'_>, can_commit: impl FnOnce() -> io::Result<bool>) -> io::Result<Option<Reply>> {
    let look = c.look.then(|| crate::session::current().map(|s| s.began));
    let accepted = with_store(|store| {
        if !can_commit()? {
            return Ok(None);
        }
        store.accept(c.line, (c.job, c.attempt), c.steps, look, c.fresh.then_some(c.engine), c.receipt, (!c.fresh).then_some((c.engine, c.cursor)))
    })?;
    if accepted.is_some() && let Err(err) = apply_cursor(c.slot) {
        eprintln!("accepted conversation cursor still pending: {err}");
    }
    Ok(accepted)
}

#[cfg(test)]
pub(crate) fn accept_fixture(line: Line, lead: u64, receipt: Option<&str>) -> io::Result<Option<Reply>> {
    with_store(|store| store.accept(line, (lead, 1), Steps::default(), None, None, receipt, None))
}

pub(crate) fn reset(slot: &str, engine: &str) -> io::Result<()> {
    with_store(|store| store.change(|book| book.reset(slot, engine)))
}

pub(crate) fn reset_done(slot: &str, engine: &str) -> io::Result<()> {
    let destination = session::destination();
    with_store(|store| {
        if let Some(line) = store.change(|book| book.reset_done(slot, engine))? {
            (store.outlet.numbered)(destination, line);
        }
        Ok(())
    })
}

pub(crate) fn fail(lead: u64, quota: bool) -> io::Result<Option<Line>> {
    with_store(|store| store.change(|book| {
        let (_, slot, _) = book.jobs.iter().find(|(id, ..)| *id == lead)?;
        let text = if quota { "The agent reached its usage limit. Try again later." }
            else { "That request failed. See the companion's local failure log for details." };
        book.finish(Line::new(slot, "error", text), lead, State::Failed)
    }))
}

// An archive's busy check and commit must be indivisible to admission.
// Neither the ledger nor the pad snapshot is locked during the settings write.
static ADMISSION: Mutex<()> = Mutex::new(());

pub(crate) fn edit_roster(save: impl FnOnce() -> io::Result<wow_companion_settings::Settings>) -> io::Result<()> {
    let _admission = ADMISSION.lock().unwrap_or_else(|p| p.into_inner());
    wow_companion_voice::Roster::update(save)
}

pub(crate) fn submit(submission: Submission, slot: &str, from: jobs::Sender, words: &str) -> io::Result<u64> {
    let destination = session::destination();
    let _admission = ADMISSION.lock().unwrap_or_else(|p| p.into_inner());
    with_store(|store| {
        let request = if store.book.account.is_none() || destination.as_ref().is_some_and(|key| key.account != store.book.account) {
            Err(io::Error::other("save Link with /reload before submitting requests"))
        } else {
            store.request(slot, from, words, submission)
        };
        if let Submission::Voice(id) = submission { jobs::release(id, slot); }
        let (id, line) = request?;
        if let Some(line) = line { (store.outlet.numbered)(destination, line); }
        Ok(id)
    })
}

pub(crate) fn resume_look(words: &str) -> io::Result<Option<u64>> {
    let Some(session) = crate::session::current() else { return Ok(None) };
    bind(&session)?;
    with_store(|store| {
        let Some((id, line)) = store.resume_look(session.began, words)? else { return Ok(None) };
        (store.outlet.numbered)(Some(session.key()), line);
        Ok(Some(id))
    })
}

/// Idempotent after an interruption. Startup and answer delivery serialize application.
pub(crate) fn apply_modules(addons: &Path) -> io::Result<()> {
    let mut guard = LEDGER.lock().unwrap_or_else(|p| p.into_inner());
    let Some(store) = guard.as_mut() else { return Ok(()) };
    if store.book.modules.is_empty() { return Ok(()) }
    crate::modules::apply(addons, &store.book.modules, store.book.module_rev)?;
    let mut next = store.book.clone();
    next.modules.clear();
    store.commit(next)
}

/// A dictation-only companion leaves the Agent ledger on disk. Settle any outstanding
/// receipts on disk before replacing the journal that proves issuance.
pub(crate) fn settle<'a>(session: &crate::session::Session, items: impl Iterator<Item = (&'a (String, u64), Option<&'static str>)>) -> io::Result<()> {
    let mut items = items.peekable();
    if items.peek().is_none() { return Ok(()) }
    if outlet().is_some() { return outcomes(items).map(drop); }
    let path = wow_companion_settings::made_dir()?.join("ledger.json");
    if let Some(mut book) = load(&path)? {
        book.bind(session.account.as_ref())?;
        for (id, why) in items { book.outcome(id, why); }
        persist(&path, &book)?;
    }
    Ok(())
}

/// Resolve each promise and record its explanation in the same ledger replacement.
pub(crate) fn withheld(slot: &str, n: u64, why: &str) {
    let id = (slot.to_owned(), n);
    match outcomes(std::iter::once((&id, Some(why)))) {
        Ok(lines) => {
            if let Some(outlet) = outlet() {
                for line in lines { (outlet.numbered)(session::destination(), line); }
            }
        }
        Err(err) => eprintln!("reply {n}: could not record the withheld action ({why}): {err}"),
    }
}

/// A committed outcome wakes the writer to project the resulting lines.
pub(crate) fn outcomes<'a, 'b>(items: impl Iterator<Item = (&'a (String, u64), Option<&'b str>)>) -> io::Result<Vec<Line>> {
    let mut guard = LEDGER.lock().unwrap_or_else(|p| p.into_inner());
    let Some(store) = guard.as_mut() else { return Ok(Vec::new()) };
    let mut pending = items.filter(|(id, _)| store.book.actions.contains(*id)).peekable();
    if pending.peek().is_none() { return Ok(Vec::new()) }
    let mut next = store.book.clone();
    let lines = pending.filter_map(|(id, why)| next.outcome(id, why)).collect();
    store.commit(next)?;
    Ok(lines)
}

/// Confirm only against the account that owns this ledger.
pub(crate) fn confirm(addons: &Path, account: &Mailbox) {
    if outlet().is_none() { return }
    let save = account.account.save(AGENT)
        .and_then(|file| file.ok_or_else(|| io::Error::other("no save file found")))
        .and_then(|path| savedvars::read(&path));
    let mut held = match save.map_err(|e| e.to_string()).and_then(|save| held_in(&save, &account.id)) {
        Ok(held) => held,
        Err(err) => {
            let news = problem("save", Some(format!("the save could not be read at a confirmation ({err}): nothing was dropped; the mailbox keeps every line.")));
            if let Some(text) = news {
                say(addons, vec![text]);
            }
            return;
        }
    };
    problem(
        "unrecorded",
        held.lines.is_none().then(|| "the game's save records no conversation lines (its addon predates the ledger): nothing can be confirmed, so the ledger and the mailbox keep every line.".to_string()),
    );
    let mut guard = LEDGER.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let Some(store) = guard.as_mut() else { return };
    let mut next = store.book.clone();
    // A file may still be claimed across a crash after its acceptance.
    // Keep that claim until its consumer has retired it, even across a save.
    let Some(path) = &store.ledger else { return };
    let local = path.parent().unwrap();
    for (key, id) in &next.claims {
        if held.ended.contains(id) && crate::typed::outstanding(local, key).unwrap_or(true) {
            held.ended.retain(|saved| saved != id);
        }
    }
    if let Err(err) = next.bind(Some(account)).and_then(|()| { next.confirm(&held); store.commit(next) }) {
        problem("save", Some(err.to_string()));
        return;
    }
    drop(guard);
    problem("save", None);
}

/// The ledger as the running companion last wrote it, for other processes
/// (`install`, `doctor`); empty when there is none.
pub(crate) fn on_disk() -> io::Result<Book> {
    Ok(load(&wow_companion_settings::made_dir()?.join("ledger.json"))?.unwrap_or_default())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::env;

    #[test]
    fn unreadable_or_corrupt_ledger_is_never_a_new_book() {
        let dir = env::temp_dir().join(format!("wc-ledger-read-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        assert!(load(&dir).is_err());
        let file = dir.join("ledger.json");
        assert!(load(&file).unwrap().is_none());
        for bytes in ["{", "{}", r#"{"next":{},"lines":[],"jobs":[]}"#] {
            fs::write(&file, bytes).unwrap();
            assert_eq!(load(&file).unwrap_err().kind(), io::ErrorKind::InvalidData);
            assert_eq!(fs::read_to_string(&file).unwrap(), bytes);
        }
        let mut book = Book::default();
        book.continue_above(&BTreeMap::from([(String::new(), 20)]));
        persist(&file, &book).unwrap();
        #[cfg(windows)]
        {
            use std::os::windows::fs::OpenOptionsExt;
            let _held = fs::File::options().read(true).share_mode(0).open(&file).unwrap();
            assert!(load(&file).is_err());
        }
        assert_eq!(load(&file).unwrap().unwrap().number(Line::new("", "you", "test")).n, 21);
        fs::remove_dir_all(dir).unwrap();
    }

    fn bound() -> Book {
        Book { account: Some(Mailbox { account: crate::context::Account("A".into()), id: "Player-A".into() }), ..Book::default() }
    }

    fn held(lines: &[(&str, u64)], ended: &[u64]) -> Held {
        Held { lines: Some(lines.iter().map(|(slot, n)| (slot.to_string(), *n)).collect()), ended: ended.to_vec() }
    }

    #[test]
    fn speech_during_an_archive_is_checked_against_the_committed_roster() {
        use wow_companion_settings::Settings;
        use std::time::Instant;

        let root = env::temp_dir().join(format!("wc-admission-{}", std::process::id()));
        if env::var_os("WC_ARCHIVE_PROFILE").is_none() {
            let output = std::process::Command::new(env::current_exe().unwrap())
                .args(["--exact", std::thread::current().name().unwrap(), "--nocapture"])
                .env_remove(wow_companion_settings::DATA_DIR)
                .env("LOCALAPPDATA", &root).env("WC_ARCHIVE_PROFILE", &root).output().unwrap();
            fs::remove_dir_all(root).unwrap();
            assert!(output.status.success(), "{}", String::from_utf8_lossy(&output.stderr));
            return
        }
        assert_eq!(env::var_os("LOCALAPPDATA"), env::var_os("WC_ARCHIVE_PROFILE"));
        let outlet = Outlet { retire: |_,_,_| {}, changed: || {}, post: |_,_| {}, numbered: |_, _| {} };
        open(&session::Session::default(), true, &[], &Default::default(), outlet).unwrap();
        let slot = Slot::conversation("l2").unwrap();
        let record = || {
            let at = Instant::now();
            let (job, ..) = jobs::released(slot, at, at);
            assert_eq!(jobs::words(job, slot.key(), "hello"), Some((job, true)));
            job
        };
        let mut speech = None;
        edit_roster(|| Settings::update(|file| {
            assert!(!busy(slot.key()));
            assert!(LEDGER.try_lock().is_ok());
            assert!(ADMISSION.try_lock().is_err(), "admission raced the archive");
            file.set("conversations", "main -l2");
            let id = record();
            speech = Some(std::thread::spawn(move || submit(Submission::Voice(id), "l2", jobs::Sender::Player, "hello")));
            Ok(())
        })).unwrap();
        assert!(speech.unwrap().join().unwrap().is_err());
        assert!(!busy("l2"));
        edit_roster(|| Settings::update(|file| { file.set("conversations", "main l2"); Ok(()) })).unwrap();
        let id = record();
        assert_eq!(submit(Submission::Voice(id), "l2", jobs::Sender::Player, "hello").unwrap(), id);
        assert!(busy("l2"));
    }

    #[test]
    fn admission_reads_the_session_before_locking_the_ledger() {
        let (tell, result) = std::sync::mpsc::channel();
        crate::session::before_watch(None, move || {
            tell.send(()).unwrap();
            None
        }, || {
            let guard = LEDGER.lock().unwrap();
            let request = std::thread::spawn(|| submit(Submission::Automatic, "", jobs::Sender::Player, "closed"));
            let read = result.recv_timeout(std::time::Duration::from_secs(2));
            drop(guard);
            assert!(request.join().unwrap().is_err());
            read
        }).unwrap();
    }

    #[test]
    fn the_pad_can_gather_clips_while_a_commit_holds_the_ledger() {
        let guard = LEDGER.lock().unwrap_or_else(|p| p.into_inner());
        let (send, receive) = std::sync::mpsc::channel();
        let pad = std::thread::spawn(move || {
            let at = std::time::Instant::now();
            let (id, ..) = jobs::released(Slot::conversation("c235").unwrap(), at, at);
            assert_eq!(jobs::words(id, "c235", "hello"), Some((id, true)));
            assert_eq!(jobs::release(id, "c235").as_deref(), Some("hello"));
            send.send(()).unwrap();
        });
        let result = receive.recv_timeout(std::time::Duration::from_secs(2));
        drop(guard);
        pad.join().unwrap();
        result.unwrap();
    }

    #[test]
    fn a_failed_transition_exposes_no_state_or_effect_and_a_retry_commits_once() {
        let root = env::temp_dir().join(format!("wc-transition-{}", std::process::id()));
        let mut store = Store { ledger: Some(root.join("ledger.json")), book: bound(),
            outlet: Outlet { retire: |_,_,_| {}, changed: || {}, post: |_, _| unreachable!(), numbered: |_, _| unreachable!() } };
        let request = |s: &mut Store| s.request("l2", jobs::Sender::Player, "hello", Submission::Claim("17943"));
        assert!(request(&mut store).is_err());
        assert_eq!(store.book, bound());
        fs::create_dir(&root).unwrap();
        assert!(store.request("say", jobs::Sender::Player, "hello", Submission::Claim("17943")).is_err());
        let oversized = "x".repeat(u16::MAX as usize + 1);
        assert!(store.request("l2", jobs::Sender::Player, &oversized, Submission::Claim("17943")).is_err());
        assert_eq!(store.book, bound());
        let (job, Some(line)) = request(&mut store).unwrap() else { panic!() };
        assert_eq!(line.job, Some(job));
        assert_eq!(store.book.mail().1, [crate::wire::job(job, "l2", State::Queued, None, Some("17943"))]);
        assert_eq!(request(&mut store).unwrap(), (job, None));
        assert!(store.request("l2", jobs::Sender::Player, "different", Submission::Claim("17943")).is_err());
        assert_eq!(store.book.lines.len(), 1);
        store.change(|b| b.begin("l2")).unwrap().unwrap();
        let mut before_launch = load(store.ledger.as_ref().unwrap()).unwrap().unwrap();
        assert_eq!(before_launch.recover(&[]).len(), 1);
        assert_eq!(before_launch.state(job, "l2"), Some(State::Failed));
        assert!(before_launch.recover(&[]).is_empty());

        static RETIRED: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
        use std::sync::atomic::Ordering::SeqCst;
        store.outlet.retire = |slot, id, attempt| {
            assert_eq!((slot, attempt), ("l2", 1));
            RETIRED.store(id, SeqCst);
        };
        let good = store.ledger.replace(root.clone());
        assert!(store.change(|b| b.cancel("l2", job)).is_err());
        assert!(store.book.active(job, "l2"));
        store.ledger = good;
        assert_eq!(RETIRED.load(SeqCst), 0);
        store.change(|b| b.cancel("l2", job)).unwrap();
        assert_eq!(RETIRED.load(SeqCst), job);
        store.book = load(store.ledger.as_ref().unwrap()).unwrap().unwrap();
        assert!(store.accept(Line::new("l2", "claude", "late"), (job, 1), Steps::default(), None, None, None, None).unwrap().is_none());
        assert_eq!(store.book.state(job, "l2"), Some(State::Cancelled));
        assert_eq!(store.book.lines.len(), 1);
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn attempts_advance_across_handover_and_interruption_without_wrapping() {
        let mut book = Book::default();
        book.queue(1, "", jobs::Sender::Think, "first", None);
        book.begin("").unwrap();
        let mut book: Book = serde_json::from_slice(&serde_json::to_vec(&book).unwrap()).unwrap();
        assert!(matches!(book.begin("").unwrap(), Some(Work::Resume(1))));
        book.queue(2, "", jobs::Sender::Player, "now", None);
        assert!(book.interrupt("", 2));
        book.begin("").unwrap();
        let launch = book.leaders.get_mut("").unwrap();
        assert_eq!(launch.attempt, 2);
        launch.attempt = u32::MAX;
        launch.interrupted = true;
        assert!(book.begin("").is_err());
        assert_eq!(book.leaders[""].attempt, u32::MAX);
    }

    #[test]
    fn reset_waits_for_the_active_turn_and_precedes_the_next_launch() {
        let mut b = Book::default();
        b.queue(1, "", jobs::Sender::Player, "now", None);
        b.begin("").unwrap();
        b.queue(2, "", jobs::Sender::Player, "next", None);
        b.look = Some(Look { since: None, reply: 1 });
        b.reset("", "first");
        b.reset("", "second");
        assert!(b.look.is_none());
        let mut b: Book = serde_json::from_slice(&serde_json::to_vec(&b).unwrap()).unwrap();
        assert!(matches!(b.begin("").unwrap(), Some(Work::Resume(1))));
        b.finish(Line::new("", "claude", "done"), 1, State::Answered).unwrap();
        assert!(matches!(b.begin("").unwrap(), Some(Work::Reset(e)) if e == "first"));
        assert!(b.reset_done("", "first").is_none());
        assert!(matches!(b.begin("").unwrap(), Some(Work::Reset(e)) if e == "second"));
        let reset = b.reset_done("", "second").unwrap();
        assert_eq!((reset.n, reset.who.as_str()), (4, "reset"));
        assert!(matches!(b.begin("").unwrap(), Some(Work::Launch { lead: 2, .. })));
    }

    #[test]
    fn reply_position_survives_saves_and_advances_at_pickup() {
        let mut book = Book::default();
        let player = jobs::Sender::Player;
        book.queue(9, "", player, "same", None);
        book.queue(3, "", player, "same", None);
        book.begin("").unwrap();
        book.queue(4, "", player, "next", None);
        book.queue(5, "", player, "later", None);
        book.confirm(&held(&[("", 4)], &[]));
        let mut book: Book = serde_json::from_slice(&serde_json::to_vec(&book).unwrap()).unwrap();
        assert!(book.lines.is_empty());
        let position = |b: &Book| b.mail().1[0].int_of("through");
        assert_eq!(position(&book), Some(2));
        let answer = |mut b: Book| b.finish(Line::new("", "claude", "done"), 9, State::Answered).unwrap().msg();
        assert_eq!(answer(book.clone()).int_of("through"), Some(2));
        let mut now = book.clone();
        assert!(now.interrupt("", 5));
        now.begin("").unwrap();
        assert_eq!(position(&now), Some(4));
        assert!(book.join("", "9:1:5").is_none());
        assert_eq!(position(&book), Some(2));
        assert!(book.pickup("", 9, 1, 4).unwrap().contains("next"));
        assert_eq!(position(&book), Some(3));
        assert_eq!(book.ticket("", 9, 1), Some(5));
        assert!(book.pickup("", 9, 1, 4).is_err());
        let mut missing = book.clone();
        let line = missing.finish(Line::new("", "claude", "alone"), 9, State::Answered).unwrap();
        assert_eq!(line.through, Some(3));
        assert_eq!(missing.state(4, ""), Some(State::Queued));
        assert!(matches!(missing.begin("").unwrap(), Some(Work::Launch { lead: 4, .. })));
        let mut later = book.clone();
        assert!(later.pickup("", 9, 1, 5).unwrap().contains("next"));
        assert!(later.join("", "9:1:4").is_some());
        assert_eq!(later.state(5, ""), Some(State::Queued));
        assert_eq!(answer(later).int_of("through"), Some(4));
        assert!(book.join("", "9:1:4").is_some());
        let reply = answer(book);
        assert_eq!(reply.int_of("through"), Some(3));
        assert_eq!(reply.int_of("job"), Some(9));
        assert_eq!(reply.int_of("n"), Some(5));
    }

    #[test]
    fn pickup_is_scoped_ordered_and_survives_handover() {
        let mut book = Book::default();
        let player = jobs::Sender::Player;
        book.queue(1, "", player, "start", None);
        book.begin("").unwrap();
        book.queue(2, "l1", player, "other", None);
        book.queue(3, "", player, "one", None);
        book.queue(4, "", player, "two", None);
        book.queue(5, "", jobs::Sender::Think, "think", None);
        book.queue(6, "", player, "later", None);
        let ids = |b: &Book| b.followups("", 1, 1).collect::<Vec<_>>();
        assert_eq!(ids(&book), [3,4]);
        let mut unacknowledged = book.clone();
        unacknowledged.finish(Line::new("", "claude", "alone"), 1, State::Answered).unwrap();
        for id in [3, 4] { assert_eq!(unacknowledged.state(id, ""), Some(State::Queued)); }
        assert_eq!(book.ticket("", 1, 1), Some(4));
        for (slot, lead, attempt, ticket) in [
            ("l1",1,1,2), ("",1,2,3), ("",2,1,3), ("",1,1,5), ("",1,1,6),
        ] { assert!(book.pickup(slot, lead, attempt, ticket).is_err()); }
        book.pickup("", 1, 1, 3).unwrap();
        for receipt in ["1:2:3", "2:1:3", "1:1:4", "1:1:3,4,5", ""] {
            assert!(book.join("", receipt).is_none());
        }
        assert!(book.join("l1", "1:1:3").is_none());
        let mut interrupted = book.clone();
        assert!(interrupted.interrupt("", 3));
        assert!(interrupted.join("", "1:1:3").is_none());
        assert!(book.join("", "1:1:3").is_some());
        assert!(book.join("", "1:1:3").is_none());
        book.cancel("", 4);
        assert!(book.join("", "1:1:4").is_none());
        assert!(ids(&book).is_empty());
        let mut book: Book = serde_json::from_slice(&serde_json::to_vec(&book).unwrap()).unwrap();
        assert!(book.recover(&[(1, "".into(), 1)]).is_empty());
        assert_eq!(book.mail().1[2].int_of("lead"), Some(1));
        book.finish(Line::new("", "claude", "done"), 1, State::Answered).unwrap();
        assert_eq!(book.state(3, ""), Some(State::Answered));
        assert_eq!(book.state(4, ""), Some(State::Cancelled));
        assert_eq!(book.state(6, ""), Some(State::Queued));
        assert_eq!(book.state(2, "l1"), Some(State::Queued));
    }

    #[test]
    fn cancelled_pickups_leave_the_rest_of_the_offer_in_order() {
        let mut book = Book::default();
        let player = jobs::Sender::Player;
        book.queue(1, "", player, "start", None);
        book.begin("").unwrap();
        for (id, words) in [(2, "saved cancellation"), (3, "keep"), (4, "cancelled ticket"), (5, "later")] {
            book.queue(id, "", player, words, None);
        }
        book.pickup("", 1, 1, 4).unwrap();
        book.cancel("", 2);
        book.cancel("", 4);
        book.confirm(&held(&[], &[2]));
        assert!(book.join("", "1:1:2,5,3,4").is_none());
        assert!(book.join("", "1:1:5").is_none());
        assert!(book.join("", "1:1:4").is_some());
        let reply = book.finish(Line::new("", "claude", "combined"), 1, State::Answered).unwrap();
        assert_eq!(reply.job, Some(1));
        for id in [1, 3] { assert_eq!(book.state(id, ""), Some(State::Answered)); }
        assert_eq!(book.state(2, ""), None);
        assert_eq!(book.state(4, ""), Some(State::Cancelled));
        assert!(matches!(book.begin("").unwrap(), Some(Work::Launch { lead: 5, .. })));
    }

    #[test]
    fn interruption_survives_restart_and_the_whole_run_answers_once() {
        let mut book = Book::default();
        let slot = "r1";
        book.queue(1, slot, jobs::Sender::Think, "scan", None);
        assert!(matches!(book.begin(slot).unwrap(), Some(Work::Launch { think: Some(_), .. })));
        book.queue(2, slot, jobs::Sender::Player, jobs::COMPACT, None);
        book.queue(3, slot, jobs::Sender::Player, "hello", None);
        assert!(book.interrupt(slot, 3));
        assert!(book.finish(Line::new(slot, "claude", "old"), 1, State::Answered).is_none());
        let mut book: Book = serde_json::from_slice(&serde_json::to_vec(&book).unwrap()).unwrap();
        assert!(book.recover(&[]).is_empty());
        let Some(Work::Launch { lead, said, think }) = book.begin(slot).unwrap() else { panic!() };
        assert_eq!(book.state(2, slot), Some(State::Queued));
        let entries = book.mail().1;
        for index in [0, 2] {
            assert_eq!(entries[index].int_of("lead"), Some(1));
            assert_eq!(entries[index].int_of("attempt"), Some(2));
        }
        assert_eq!(book.clone().recover(&[(lead, slot.into(), 1)]).len(), 2);
        assert!(said.contains("scan") && said.contains("hello"));
        assert!(think.is_none(), "no second thinking period");
        assert!(book.recover(&[(lead, slot.into(), 2)]).is_empty());
        assert!(matches!(book.begin(slot).unwrap(), Some(Work::Resume(1))));
        assert_eq!(book.leaders[slot].attempt, 2);
        let reply = book.finish(Line::new(slot, "claude", "done"), lead, State::Answered).unwrap();
        for id in [1, 3] { assert_eq!(book.state(id, slot), Some(State::Answered)); }
        assert_eq!(reply.job, Some(lead));
        let mut after: Book = serde_json::from_slice(&serde_json::to_vec(&book).unwrap()).unwrap();
        assert!(after.recover(&[(lead, slot.into(), 2)]).is_empty());
        after.cancel(slot, lead);
        assert_eq!(after.state(lead, slot), Some(State::Answered));
        assert!(after.finish(Line::new(slot, "error", "late"), lead, State::Failed).is_none());
        assert_eq!(after.lines.iter().filter(|l| l.who == "claude").count(), 1);
        assert!(after.mail().0.iter().all(|line| line.kind() == Some("line")));
        assert!(matches!(after.begin(slot).unwrap(), Some(Work::Launch { lead: 2, .. })));
        assert!(!after.interrupt(slot, 1));
    }

    #[test]
    fn cancelling_a_group_withdraws_only_running_words_once_even_after_a_save() {
        let mut book = Book::default();
        for id in 1..=2 { book.queue(id, "", jobs::Sender::Player, "seen", None); }
        book.begin("").unwrap();
        book.queue(3, "", jobs::Sender::Player, "unseen", None);
        book.cancel("", 2);
        for id in [1, 2] { assert_eq!(book.state(id, ""), Some(State::Cancelled)); }
        book.cancel("", 3);
        book.confirm(&held(&[("", 3)], &[1, 2, 3]));
        assert!(book.words.is_empty());
        book.queue(4, "", jobs::Sender::Player, "new", None);
        let Some(Work::Launch { said, .. }) = book.begin("").unwrap() else { panic!() };
        assert_eq!(said.matches("seen").count(), 2);
        assert!(!said.contains("unseen"));
        assert!(book.withdrawn.is_empty());
    }

    /// A first binding waits for the Agent save to name the owner Link saved
    /// (session.rs wakes on its landing), then numbers above what it holds.
    #[test]
    fn a_first_binding_waits_for_the_agent_save_of_the_same_owner() {
        let root = env::temp_dir().join(format!("wc-bind-pair-{}", std::process::id()));
        let saves = root.join("SavedVariables");
        fs::create_dir_all(&saves).unwrap();
        let owner = Mailbox { account: crate::context::Account(root.clone()), id: "Player-A".into() };
        let agent = saves.join(format!("{AGENT}.lua"));
        fs::write(&agent, r#"WowCompanionAgentDB = {["lines"]={[""]=5}}"#).unwrap();
        let mut book = Book::default();
        assert!(book.clone().bind_above(Some(&owner)).is_err(), "the Agent save has not landed yet");
        fs::write(&agent, r#"WowCompanionAgentDB = {["mailOwner"]="Player-A",["lines"]={[""]=5}}"#).unwrap();
        book.bind_above(Some(&owner)).unwrap();
        assert_eq!((book.account.as_ref(), book.next.get("")), (Some(&owner), Some(&6)));
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn every_unowned_obligation_blocks_binding() {
        let owner = bound().account.unwrap();
        let empty = Book::default();
        for mut book in [
            Book { claims: BTreeMap::from([("claim".into(), 1)]), ..empty.clone() },
            Book { next: BTreeMap::from([(String::new(), 2)]), ..empty.clone() },
            Book { actions: BTreeSet::from([(String::new(), 1)]), ..empty.clone() },
            Book { resets: BTreeMap::from([(String::new(), BTreeSet::new())]), ..empty.clone() },
            Book { withdrawn: BTreeMap::from([(String::new(), vec!["hi".into()])]), ..empty.clone() },
            Book { look: Some(Look { since: None, reply: 1 }), ..empty },
        ] {
            assert!(book.bind(Some(&owner)).is_err());
        }
        // accepted module revisions are the player's files, no account's history
        let mut book = Book { modules: BTreeMap::from([("Example".into(), None)]), ..Book::default() };
        book.bind(Some(&owner)).unwrap();
    }

    #[test]
    fn running_jobs_need_their_own_leader_and_attempt() {
        let mut book = bound();
        book.queue(1, "r1", jobs::Sender::Player, "hello", None);
        book.begin("r1").unwrap();
        let path = env::temp_dir().join(format!("wc-orphan-{}.json", std::process::id()));
        persist(&path, &book).unwrap();
        assert_eq!(load(&path).unwrap().unwrap(), book);
        book.leaders.clear();
        persist(&path, &book).unwrap();
        assert!(load(&path).is_err());
        book.leaders.insert("l1".into(), Launch::first(1));
        persist(&path, &book).unwrap();
        assert!(load(&path).is_err());
        fs::remove_file(path).unwrap();
    }

    #[test]
    fn a_different_account_cannot_confirm_lines_or_jobs() {
        let a = Mailbox { account: crate::context::Account("A".into()), id: "Player-A".into() };
        let mut book = Book::default();
        book.bind(Some(&a)).unwrap();
        book.queue(1, "", jobs::Sender::Player, "keep", None);
        book.cancel("", 1);
        let before = book.clone();
        let mut book: Book = serde_json::from_slice(&serde_json::to_vec(&book).unwrap()).unwrap();
        assert!(book.bind(Some(&Mailbox { account: crate::context::Account("other root".into()), ..a.clone() })).is_err());
        assert!(book.bind(Some(&Mailbox { id: "Player-B".into(), ..a.clone() })).is_err());
        assert!(book.bind(None).is_err());
        assert_eq!(book, before);
        book.bind(Some(&a)).unwrap();
        assert_eq!(book.mail().0.len(), 1);
        book.confirm(&held(&[("", 1)], &[1]));
        assert!(book.mail().0.is_empty());
    }

    #[test]
    fn takeover_recovers_a_committed_typed_claim_once() {
        let root = env::temp_dir().join(format!("wc-claim-{}", std::process::id()));
        fs::create_dir(&root).unwrap();
        let mut store = Store { ledger: Some(root.join("ledger.json")), book: bound(),
            outlet: Outlet { retire: |_,_,_| {}, changed: || {}, post: |_, _| unreachable!(), numbered: |_, _| unreachable!() } };
        let submit = |store: &mut Store| store.request("l2", jobs::Sender::Dev, "héllo", Submission::Claim("claim")).unwrap();
        let (job, Some(_)) = submit(&mut store) else { panic!() };
        store.book = load(store.ledger.as_ref().unwrap()).unwrap().unwrap();
        assert!(store.book.recover(&[]).is_empty());
        assert_eq!(submit(&mut store), (job, None));
        assert_eq!(store.book.jobs, [(job, "l2".into(), State::Queued)]);
        assert_eq!(store.book.words[&job].1, "héllo");
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn only_a_durably_accepted_answer_owns_module_changes() {
        let root = env::temp_dir().join(format!("wc-accept-{}", std::process::id()));
        let mut store = Store { ledger: Some(root.join("ledger.json")), book: bound(),
            outlet: Outlet { retire: |_,_,_| {}, changed: || {}, post: |_, _| unreachable!(), numbered: |_, _| unreachable!() } };
        let answer = || Line::new("l2", "claude", "installed");
        let edit = || {
            let mut steps = Steps::default();
            steps.push(&serde_json::json!({"kind":"module","name":"Example","code":"return 1"})).unwrap();
            steps
        };
        let state = |s| vec![(42, "l2".into(), s)];
        store.book.jobs = state(State::Cancelled);
        assert!(store.accept(answer(), (42, 1), edit(), None, Some("claude"), None, None).unwrap().is_none());
        store.book.jobs = state(State::Running);
        store.book.leaders.insert("l2".into(), Launch::first(42));
        let before = store.book.clone();
        assert!(store.accept(answer(), (42, 1), edit(), None, Some("claude"), None, None).is_err());
        assert_eq!(store.book, before);
        fs::create_dir(&root).unwrap();
        let reply = store.accept(answer(), (42, 1), edit(), None, Some("claude"), None, None).unwrap().unwrap();
        let book = load(store.ledger.as_ref().unwrap()).unwrap().unwrap();
        assert_eq!(book.jobs, state(State::Answered));
        assert_eq!(book.lines, vec![reply.line]);
        assert_eq!(book.module_rev(), 1);
        assert!(reply.act.unwrap().lua().contains("rev = 1"));
        assert!(book.actions.is_empty());
        assert!(book.resets["l2"].contains("claude"));
        assert_eq!(book.modules["Example"].as_deref(), Some("return 1"));
        fs::remove_dir_all(root).unwrap();
    }

    fn reload() -> Steps {
        let mut steps = Steps::default();
        steps.reload();
        steps
    }

    #[test]
    fn a_reload_exchanges_the_accepted_look_for_one_recoverable_request() {
        let root = env::temp_dir().join(format!("wc-look-{}", std::process::id()));
        fs::create_dir_all(&root).unwrap();
        let mut store = Store { ledger: Some(root.join("ledger.json")), book: bound(),
            outlet: Outlet { retire: |_,_,_| {}, changed: || {}, post: |_, _| unreachable!(), numbered: |_, _| unreachable!() } };
        let answer = || Line::new("", "claude", "Reload to see the result");
        let state = |state| vec![(1, String::new(), state)];
        let wait = Some(Look { since: Some(10), reply: 1 });
        store.book.jobs = state(State::Cancelled);
        assert!(store.accept(answer(), (1, 1), reload(), Some(Some(10)), None, None, None).unwrap().is_none());
        assert!(store.book.look.is_none());
        store.book.jobs = state(State::Running);
        store.book.leaders.insert(String::new(), Launch::first(1));
        store.accept(answer(), (1, 1), reload(), Some(Some(10)), None, None, None).unwrap().unwrap();
        let reopen = |path: &Path| load(path).unwrap().unwrap();
        let waiting = reopen(store.ledger.as_ref().unwrap());
        assert_eq!(waiting.look, wait);
        store.book = waiting.clone();
        assert!(store.resume_look(10, "continue").unwrap().is_none());
        let (job, line) = store.resume_look(11, "continue").unwrap().unwrap();
        store.book = reopen(store.ledger.as_ref().unwrap());
        assert!(store.book.recover(&[]).is_empty());
        assert_eq!(store.book.words[&job], (jobs::Sender::Companion, "continue".into()));
        assert_eq!(store.book.lines.last(), Some(&line));
        assert!(store.resume_look(12, "continue").unwrap().is_none());

        store.book = waiting.clone();
        store.book.outcome(&(String::new(), 1), Some("was withheld"));
        assert!(store.resume_look(11, "continue").unwrap().is_none());
        store.book = waiting;
        store.book.queue(2, "l1", jobs::Sender::Player, "hello", None);
        assert_eq!(store.book.look, wait);
        store.book.queue(3, "", jobs::Sender::Player, "next", None);
        assert!(store.resume_look(11, "continue").unwrap().is_none());
        store.book.look = Some(Look { since: None, reply: 1 });
        assert!(store.resume_look(0, "first save").unwrap().is_some());
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn promised_actions_survive_restart_without_replaying_and_get_one_outcome() {
        let mut book = Book::default();
        let line = book.number(Line::new("l1", "claude", "Ready"));
        let reply = book.reply(line.clone(), reload()).unwrap();
        let id = reply.act.unwrap().action_receipt().unwrap();
        let mut saved = serde_json::from_slice::<Book>(&serde_json::to_vec(&book).unwrap()).unwrap();
        assert!(saved.actions.contains(&id));
        assert_eq!(saved.mail().0, [line.msg()]);
        assert!(saved.outcome(&id, Some("expired before delivery")).unwrap().text.contains("reply 1"));
        assert!(saved.outcome(&id, Some("expired before delivery")).is_none());
        assert!(book.outcome(&id, None).is_none());
        assert!(book.actions.is_empty());
    }

    #[test]
    fn lines_are_numbered_per_conversation_without_gaps() {
        let mut book = Book::default();
        let numbers: Vec<(String, u64)> = ["", "l1", "", "", "l1"]
            .iter()
            .map(|slot| book.number(Line::new(slot, "you", "hi")))
            .map(|line| (line.slot, line.n))
            .collect();
        assert_eq!(numbers, vec![("".into(), 1), ("l1".into(), 1), ("".into(), 2), ("".into(), 3), ("l1".into(), 2)]);
    }

    #[test]
    fn a_save_drops_exactly_the_lines_it_holds() {
        let mut book = Book::default();
        for _ in 0..5 {
            book.number(Line::new("", "you", "x"));
        }
        book.number(Line::new("r1", "claude", "y"));
        // the game holds main 1-3 (4 and 5 not yet), and nothing of R1
        book.confirm(&held(&[("", 3)], &[]));
        let kept: Vec<(String, u64)> = book.lines.iter().map(|line| (line.slot.clone(), line.n)).collect();
        assert_eq!(kept, vec![("".into(), 4), ("".into(), 5), ("r1".into(), 1)]);
    }

    #[test]
    fn every_unconfirmed_line_is_identical_on_both_carriers() {
        let mut book = Book::default();
        let sent = book.number(Line::new("l1", "claude", "Done \"it\"\nC:\\x"));
        assert_eq!(book.mail().0, [sent.msg()]);
        book.number(Line::new("", "you", "second"));
        let lines: Vec<String> = book.mail().0.iter().map(Msg::lua).collect();
        assert_eq!(lines[0], r#"{ kind = "line", slot = "l1", n = 1, who = "claude", text = "Done \"it\"\nC:\\x" }"#);
        assert_eq!(lines[1], r#"{ kind = "line", slot = "", n = 1, who = "you", text = "second" }"#);
        book.confirm(&held(&[("l1", 1), ("", 1)], &[]));
        assert!(book.mail().0.is_empty(), "confirmed lines leave the mail");
    }

    #[test]
    fn numbers_continue_above_what_the_game_holds() {
        // a ledger lost (or never written) must not hand out numbers the game has
        let mut book = Book::default();
        book.continue_above(&[("".to_string(), 41)].into_iter().collect());
        assert_eq!(book.number(Line::new("", "you", "x")).n, 42);
        assert_eq!(book.number(Line::new("l2", "you", "x")).n, 1);
    }

    #[test]
    fn a_save_without_lines_confirms_nothing() {
        let mut book = Book::default();
        book.number(Line::new("", "you", "x"));
        book.confirm(&Held { lines: None, ended: vec![] });
        assert_eq!(book.lines.len(), 1);
    }

    #[test]
    fn held_in_accepts_jobs_models_above_gap_table_and_rejects_corrupt_entries() {
        let save = r#"
WowCompanionAgentDB = {
    ["mailOwner"] = "Player-A",
    ["lines"] = {
        [""] = 42,
        ["above"] = {
            ["l1"] = {
                [5] = true,
            },
        },
        ["l1"] = 3,
    },
}
"#;
        assert!(held_in(save, "Player-B").is_err());
        let parsed = held_in(save, "Player-A").expect("lines.above table is valid SavedVariables");
        assert_eq!(
            parsed.lines,
            Some(BTreeMap::from([("".into(), 42), ("l1".into(), 3)]))
        );
        let corrupt = r#"
WowCompanionAgentDB = {
    ["mailOwner"] = "Player-A",
    ["lines"] = {
        ["l1"] = "not a number",
    },
}
"#;
        assert!(held_in(corrupt, "Player-A").is_err());
    }

    #[test]
    fn a_job_running_at_a_start_ended_with_the_companion_unless_its_run_goes_on() {
        let mut book = Book::default();
        book.jobs = vec![
            (5, "r2".into(), State::Running),
            (6, "r2".into(), State::Running),
            (7, "l1".into(), State::Running),
            (8, "".into(), State::Answered),
            (9, "".into(), State::Queued),
            (10, "".into(), State::Queued),
        ];
        book.words.insert(10, (jobs::Sender::Player, "waiting".into()));
        book.leaders = BTreeMap::from([("r2".into(), Launch::first(6)), ("l1".into(), Launch::first(7))]);
        let lines = book.recover(&[(6, "r2".into(), 1), (7, "r1".into(), 1)]);
        assert!(matches!(book.begin("r2").unwrap(), Some(Work::Resume(6))));
        assert_eq!(lines.len(), 2);
        assert_eq!((lines[0].slot.as_str(), lines[0].job, lines[0].n), ("l1", Some(7), 1));
        assert!(lines[0].text.contains("while it was running"), "{}", lines[0].text);
        assert!(lines[1].text.contains("while it was queued"), "{}", lines[1].text);
        // 6's run goes on, and answers 5, taken with it; 9 is queued with no
        // words kept; 10's were
        assert_eq!(
            book.jobs(),
            &[
                (5, "r2".to_string(), State::Running),
                (6, "r2".to_string(), State::Running),
                (7, "l1".to_string(), State::Failed),
                (8, "".to_string(), State::Answered),
                (9, "".to_string(), State::Failed),
                (10, "".to_string(), State::Queued),
            ]
        );
    }

    #[test]
    fn ended_jobs_leave_once_the_save_records_them() {
        let mut book = Book::default();
        book.jobs = vec![(1, "".into(), State::Answered), (2, "".into(), State::Running), (3, "l1".into(), State::Cancelled)];
        // 2 is still running here: a save naming it ended changes nothing yet
        assert_eq!(book.confirm(&held(&[], &[1, 2])), vec![1]);
        assert_eq!(book.jobs().iter().map(|(id, _, _)| *id).collect::<Vec<_>>(), vec![2, 3]);
    }

    #[test]
    fn the_ledger_survives_a_round_trip_through_its_file() {
        let mut book = Book::default();
        book.number(Line::new("l1", "you", "a \"quoted\" line").job(5));
        book.number(Line::new("l1", "claude", "done").job(5));
        book.jobs = vec![(5, "l1".into(), State::Answered)];
        book.confirm(&held(&[], &[]));
        let text = serde_json::to_string(&book).unwrap();
        let back = serde_json::from_str::<Book>(&text).unwrap();
        assert_eq!(back, book);
    }

    #[test]
    fn the_save_says_what_it_holds() {
        let save = "WowCompanionAgentDB = {\n[\"mailOwner\"] = \"Player-A\",\n[\"lines\"] = {\n[\"\"] = 12,\n[\"l1\"] = 3,\n},\n[\"jobModel\"] = {\n[\"jobs\"] = {\n[1794357313662] = {\n[\"state\"] = \"answered\",\n[\"slot\"] = \"r1\",\n},\n[1794357203688] = {\n[\"state\"] = \"running\",\n},\n},\n},\n}\n";
        let held = held_in(save, "Player-A").unwrap();
        assert_eq!(held.lines.unwrap(), [("".to_string(), 12), ("l1".to_string(), 3)].into_iter().collect());
        assert_eq!(held.ended, vec![1794357313662]);
        assert!(held_in("WowCompanionAgentDB = {\n[\"mailOwner\"] = \"Player-A\",\n}\n", "Player-A").unwrap().lines.is_none());
    }

}
