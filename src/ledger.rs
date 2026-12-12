//! The ledger: every conversation line until the game has saved it, and every
//! request's state, on disk (docs/proposals/ledger.md).
//!
//! - A line is numbered in its conversation here (1, 2, 3..., no gaps) and kept
//!   until a save shows the game holds it (`WowCompanionAgentDB.lines[conversation]`,
//!   the highest number it holds with none missing below).
//! - The jobs (src/jobs.rs) are mirrored here at every change, so their states
//!   survive the companion; a job not ended when the companion starts, and not
//!   carried on by a run or a queue it left (src/runs.rs), ended with the
//!   companion, and says so.
//! - The inbox (src/inbox.rs), the mailbox addon's `Mail.lua`, which the game
//!   reads at every login and reload, carries every unconfirmed line and every
//!   job's state: lines made while the game was closed are in the window when it
//!   opens.
//!
//! Both are rewritten whole (a temporary file, then a rename) at every change,
//! so neither is ever half written. A failure is reported (the window, `doctor`,
//! the tray), never retried in the dark.

use std::{fs, io, path::{Path, PathBuf}, sync::Mutex};
use crate::{context::{AGENT, saved_variables_text}, jobs};
use std::collections::{BTreeMap, BTreeSet};

use crate::message::State;
use crate::message::{job_entry, Line, Msg};
use crate::savedvars::{self, Lua};

/// Main's accepted request to look after the save changes. Before the first
/// observed session, any save satisfies the wait.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
struct Look {
    since: Option<u128>,
    reply: u64,
}

pub(crate) type Queued = (u64, String, jobs::Sender, String);

/// What the ledger holds; pure, so its rules are tested without files.
#[derive(Clone, Default, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Book {
    look: Option<Look>,
    /// The typed consumer retires one claim before accepting the next.
    last_typed: Option<String>,
    /// Queued requests with words ready to run, indexed by job ID.
    queued: BTreeMap<u64, (jobs::Sender, String)>,
    /// Accepted module revisions still to be written to the player's files.
    modules: BTreeMap<String, Option<String>>,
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
    /// Give `line` the next number in its conversation and keep it (its steps
    /// are never kept: they run live or not at all).
    pub(crate) fn number(&mut self, mut line: Line) -> Line {
        let next = self.next.entry(line.slot.clone()).or_insert(1);
        line.n = *next;
        *next += 1;
        if line.steps.is_some() { self.actions.insert((line.slot.clone(), line.n)); }
        let mut kept = line.clone();
        kept.steps = None;
        self.lines.push(kept);
        line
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

    /// A save landed: drop what it holds. Returns the ended requests it saved,
    /// which the jobs table forgets.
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
        ended
    }

    fn enqueue(&mut self, id: u64, slot: &str, from: jobs::Sender, words: &str, state: State) -> Line {
        if state == State::Queued { self.queued.insert(id, (from, words.to_owned())); }
        self.number(Line::new(slot, "you", &from.shown(words)).queued().job(id, state))
    }

    /// The jobs as they stand now (src/jobs.rs), mirrored.
    pub(crate) fn mirror(&mut self, jobs: Vec<(u64, String, State)>) {
        if jobs.iter().any(|(_, slot, state)| slot.is_empty() && matches!(state, State::Queued | State::Running)) {
            self.look = None;
        }
        self.queued.retain(|id, _| jobs.iter().any(|(job, _, state)| job == id && *state == State::Queued));
        self.jobs = jobs;
    }

    /// At a start: every job not ended ended with the companion, unless it goes
    /// on (src/runs.rs): a running one whose conversation's run was left for the
    /// next companion to follow (`runs`, by the job that leads each; the run
    /// answers every running job of its conversation, src/jobs.rs), or one
    /// waiting with its words in this ledger. An ended one's line
    /// says so; the job itself becomes failed.
    pub(crate) fn recover(&mut self, runs: &[u64]) -> Vec<Line> {
        let running: Vec<String> = self
            .jobs
            .iter()
            .filter(|(id, _, state)| *state == State::Running && runs.contains(id))
            .map(|(_, slot, _)| slot.clone())
            .collect();
        let mut lines = Vec::new();
        for (id, slot, state) in self.jobs.iter_mut() {
            if state.ended() || (*state == State::Running && running.contains(slot)) || (*state == State::Queued && self.queued.contains_key(id)) {
                continue;
            }
            let text = format!(
                "That request ended when the companion stopped, while it was {}. Ask again.",
                state.name()
            );
            *state = State::Failed;
            lines.push(Line::new(slot, "error", &text).job(*id, State::Failed).ended(vec![(*id, slot.clone(), State::Failed)]));
        }
        lines.into_iter().map(|line| self.number(line)).collect()
    }

    pub(crate) fn jobs(&self) -> &[(u64, String, State)] {
        &self.jobs
    }

    /// How many lines the game has not saved yet.
    pub(crate) fn waiting(&self) -> usize {
        self.lines.len()
    }

    /// What the inbox carries for the ledger: every unconfirmed line, without
    /// its steps, and every job's state.
    pub(crate) fn mail(&self) -> (Vec<Msg>, Vec<Msg>) {
        (
            self.lines.iter().map(|line| line.msg(false)).collect(),
            self.jobs.iter().map(|(id, slot, state)| job_entry(*id, slot, *state)).collect(),
        )
    }
}

/// What a save holds, read from its text.
pub(crate) fn held_in(save: &str) -> Result<Held, String> {
    let db = savedvars::global(save, "WowCompanionAgentDB").ok_or("no WowCompanionAgentDB in the save")?;
    if !matches!(db, Lua::Table(_)) { return Err("invalid WowCompanionAgentDB".into()) }
    let lines = db.get("lines").map(|lines| {
        let Lua::Table(entries) = lines else { return Err("invalid lines table") };
        let mut out = BTreeMap::new();
        for (key, val) in entries {
            match (key, val) {
                // JobsModel.lua stores out-of-order line numbers past a gap under `lines.above`.
                (Some(Lua::Text(k)), Lua::Table(_)) if k == "above" => continue,
                (Some(Lua::Text(slot)), v) => match v.number() {
                    Some(n) if n >= 0.0 && n < u64::MAX as f64 && n.fract() == 0.0 => {
                        out.insert(slot.clone(), n as u64);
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
                    Some(Lua::Number(id)) if State::from_name(&job.text_of("state")).is_some_and(State::ended) => Some(*id as u64),
                    _ => None,
                })
                .collect()
        })
        .unwrap_or_default();
    Ok(Held { lines, ended })
}

// ------------------------------------------------------------- the files

struct Store {
    book: Book,
    ledger: PathBuf,
    addons: PathBuf,
    outlet: Outlet,
}

/// Where the ledger is published, given at `open` by what sits above it: the inbox
/// rewritten with its mail after each change, and a problem said as a line of the
/// main conversation. Breaks the `channel -> inbox -> ledger` module cycle.
#[derive(Clone, Copy)]
pub(crate) struct Outlet {
    pub(crate) rewrite: fn(&Path, fn() -> (Vec<Msg>, Vec<Msg>)) -> io::Result<()>,
    pub(crate) post: fn(&Path, Line),
    pub(crate) numbered: fn(Line),
}

fn outlet() -> Option<Outlet> {
    LEDGER.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).as_ref().map(|store| store.outlet)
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

/// Write the ledger from the book; report what fails. Returns a problem new
/// since the last write, to say in the window (the caller does, outside the lock).
fn persist(path: &Path, book: &Book) -> io::Result<()> {
    let bytes = serde_json::to_vec_pretty(book).map_err(io::Error::other)?;
    wow_companion_settings::replace_file(path, &bytes)
}

fn save(store: &Store) -> Vec<String> {
    let ledger = persist(&store.ledger, &store.book);
    problem(
        "ledger",
        ledger.err().map(|err| format!("the ledger ({}) could not be written: {err}. Lines are not safe while the game is closed.", store.ledger.display())),
    )
    .into_iter()
    .collect()
}

/// The ledger as the running companion holds it, for the inbox: nothing when
/// there is none (the agents are off, or this is not the running companion).
pub(crate) fn running_mail() -> (Vec<Msg>, Vec<Msg>) {
    LEDGER.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).as_ref().map(|store| store.book.mail()).unwrap_or_default()
}

/// The inbox rewritten with the ledger as it stands then: called after each
/// change, with the ledger's lock let go (the inbox takes its own first).
/// Returns a problem new since the last write, to say in the window.
fn publish(addons: &Path) -> Vec<String> {
    let Some(outlet) = outlet() else { return Vec::new() };
    let written = (outlet.rewrite)(addons, running_mail);
    problem(
        "mailbox",
        written.err().map(|err| {
            let mut held: BTreeMap<String, (u64, u64)> = BTreeMap::new();
            if let Some(store) = LEDGER.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).as_ref() {
                for line in &store.book.lines {
                    let range = held.entry(line.slot.clone()).or_insert((line.n, line.n));
                    range.0 = range.0.min(line.n);
                    range.1 = range.1.max(line.n);
                }
            }
            let named: Vec<String> = held.iter().map(|(slot, (a, b))| format!("{} {a}-{b}", crate::settings_page::name(slot))).collect();
            format!("the mailbox could not be written: {err}. It should hold lines {}.", if named.is_empty() { "(none yet)".into() } else { named.join(", ") })
        }),
    )
    .into_iter()
    .collect()
}

/// Say new problems in the window, as lines of the main conversation (a
/// ledger that cannot be written still numbers in memory, so the line goes
/// out; only one new since the last write is said, so this ends).
fn say(addons: &Path, news: Vec<String>) {
    let Some(outlet) = outlet() else { return };
    for text in news {
        (outlet.post)(addons, Line::new("", "error", &format!("The companion's ledger: {text}")));
    }
}

/// Only absence permits initialization. A broken store stays at its original
/// path so a second startup cannot mistake failed recovery for a fresh install.
pub(crate) fn read_store<T: serde::de::DeserializeOwned>(path: &Path) -> io::Result<Option<T>> {
    let bytes = match fs::read(path) {
        Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(None),
        result => result.map_err(|err| io::Error::new(err.kind(), format!("{}: {err}", path.display())))?,
    };
    serde_json::from_slice(&bytes).map(Some)
        .map_err(|err| io::Error::new(io::ErrorKind::InvalidData, format!("{}: {err}", path.display())))
}

fn load(path: &Path) -> io::Result<Option<Book>> {
    let Some(book) = read_store::<Book>(path)? else { return Ok(None) };
    let numbered = |slot: &String, n: u64| n > 0 && book.next.get(slot).is_some_and(|next| n < *next);
    if book.jobs.iter().any(|(id, _, _)| *id == 0 || *id == u64::MAX)
        || book.next.values().any(|n| *n == 0 || *n == u64::MAX)
        || book.lines.iter().any(|line| !numbered(&line.slot, line.n))
        || book.actions.iter().any(|(slot, n)| !numbered(slot, *n))
    {
        return Err(io::Error::new(io::ErrorKind::InvalidData, format!("{}: inconsistent job or line numbers", path.display())));
    }
    Ok(Some(book))
}

/// Called with the inbox locked. Its owner publishes only after reconciling
/// the recovered ledger with the current session.
pub(crate) fn open(addons: &Path, agents: bool, runs: &[u64], issued: &BTreeSet<(String, u64)>, outlet: Outlet) -> io::Result<(Vec<Line>, Vec<Queued>)> {
    if !agents {
        return Ok((Vec::new(), Vec::new()));
    }
    let ledger_path = wow_companion_settings::made_dir()?.join("ledger.json");
    let mut book = load(&ledger_path)?.unwrap_or_default();
    if let Some(path) = crate::context::save_path(addons, AGENT)? {
        let held = held_in(&savedvars::read(&path)?).map_err(|err| io::Error::other(format!("{}: {err}", path.display())))?;
        if let Some(lines) = &held.lines {
            book.continue_above(lines);
        }
    }
    for id in book.actions.difference(issued).cloned().collect::<Vec<_>>() {
        book.outcome(&id, Some("expired before the companion recorded its delivery"));
    }
    let recovered = book.recover(runs);
    persist(&ledger_path, &book)?;
    let queued = jobs::restore(book.jobs(), book.queued.clone());
    let store = Store { book, ledger: ledger_path, addons: addons.to_path_buf(), outlet };
    *LEDGER.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(store);
    if let Some(path) = problems_path() {
        let _ = fs::remove_file(path);
    }
    Ok((recovered, queued))
}

/// Number `line` in its conversation and keep it; handed back unnumbered when
/// there is no ledger (the agents are off, so there is no conversation, or this
/// is not the running companion).
pub(crate) fn number(addons: &Path, line: Line) -> Result<Line, Line> {
    let mut guard = LEDGER.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let Some(store) = guard.as_mut() else { return Err(line) };
    let line = store.book.number(line);
    let mut news = save(store);
    drop(guard);
    news.extend(publish(addons));
    say(addons, news);
    Ok(line)
}

/// The answer, its job ends and the desired module files become durable in one rename.
pub(crate) fn accept(line: Line, lead: u64, edits: &[(String, Option<String>)], look: bool) -> io::Result<Option<Line>> {
    let mut guard = LEDGER.lock().unwrap_or_else(|p| p.into_inner());
    let store = guard.as_mut().ok_or_else(|| io::Error::other("the request ledger is closed"))?;
    let look = look.then(|| crate::session::current().map(|s| s.began));
    let line = store.accept(line, lead, edits, jobs::snapshot(), look)?;
    if let Some(line) = &line { jobs::finish(&line.slot, State::Answered); }
    Ok(line)
}

impl Store {
    fn commit(&mut self, next: Book) -> io::Result<()> {
        persist(&self.ledger, &next)?;
        self.book = next;
        Ok(())
    }

    fn accept(&mut self, line: Line, lead: u64, edits: &[(String, Option<String>)], snapshot: Vec<(u64, String, State)>, look: Option<Option<u128>>) -> io::Result<Option<Line>> {
        let mut next = self.book.clone();
        next.mirror(snapshot);
        if !next.jobs.iter().any(|(id, slot, state)| *id == lead && slot == &line.slot && *state == State::Running) {
            return Ok(None);
        }
        let mut ended = Vec::new();
        for job in &mut next.jobs {
            if job.1 == line.slot && job.2 == State::Running {
                job.2 = State::Answered;
                ended.push(job.clone());
            }
        }
        for (name, code) in edits {
            if !crate::modules::valid_name(name) { return Err(io::Error::other(format!("{name:?} is not a module name"))); }
            next.modules.insert(name.clone(), code.clone());
        }
        let numbered = next.number(line.job(lead, State::Answered).ended(ended));
        if numbered.slot.is_empty() && !next.jobs.iter().any(|(_, slot, state)| slot.is_empty() && *state == State::Queued) {
            next.look = look.map(|since| Look { since, reply: numbered.n });
        }
        self.commit(next)?;
        Ok(Some(numbered))
    }
}

/// Publish a queued request's words with the job that will consume them.
pub(crate) fn queue(job: u64, slot: &str, from: jobs::Sender, words: &str) -> io::Result<Option<Line>> {
    let mut guard = LEDGER.lock().unwrap_or_else(|p| p.into_inner());
    let store = guard.as_mut().ok_or_else(|| io::Error::other("the request ledger is closed"))?;
    let mut next = store.book.clone();
    next.mirror(jobs::snapshot());
    let Some((_, _, state)) = next.jobs.iter().find(|(id, ..)| *id == job) else { return Ok(None) };
    let line = next.enqueue(job, slot, from, words, *state);
    store.commit(next)?;
    Ok(Some(line))
}

impl Store {
    /// Exchange the wait for a recoverable job and its queued transcript line.
    fn resume_look(&mut self, began: u128, words: &str) -> io::Result<Option<(u64, Line)>> {
        if !self.book.look.as_ref().is_some_and(|look| look.since != Some(began)) { return Ok(None); }
        self.request("", jobs::Sender::Companion, words, None)
    }

    /// A claim and its queued job commit in the same ledger replacement.
    fn request(&mut self, slot: &str, from: jobs::Sender, words: &str, claim: Option<&str>) -> io::Result<Option<(u64, Line)>> {
        if claim.is_some() && self.book.last_typed.as_deref() == claim { return Ok(None) }
        let mut next = self.book.clone();
        let id = jobs::next_id();
        if let Some(claim) = claim { next.last_typed = Some(claim.to_owned()); }
        if slot.is_empty() { next.look = None; }
        next.jobs.push((id, slot.into(), State::Queued));
        let line = next.enqueue(id, slot, from, words, State::Queued);
        self.commit(next)?;
        Ok(Some((id, line)))
    }
}

pub(crate) fn typed(claim: Option<&str>, slot: &str, from: jobs::Sender, words: &str) -> io::Result<Option<u64>> {
    enqueue(slot, from, words, |store| store.request(slot, from, words, claim))
}

fn enqueue(slot: &str, from: jobs::Sender, words: &str,
           commit: impl FnOnce(&mut Store) -> io::Result<Option<(u64, Line)>>) -> io::Result<Option<u64>> {
    let mut guard = LEDGER.lock().unwrap_or_else(|p| p.into_inner());
    let store = guard.as_mut().ok_or_else(|| io::Error::other("the request ledger is closed"))?;
    store.book.mirror(jobs::snapshot());
    let Some((id, line)) = commit(store)? else { return Ok(None) };
    jobs::add_queued(id, slot, from, words);
    let outlet = store.outlet;
    drop(guard);
    (outlet.numbered)(line);
    Ok(Some(id))
}

/// Starting Main over also withdraws its old conversation's follow-up.
pub(crate) fn forget_look() -> io::Result<()> {
    let mut guard = LEDGER.lock().unwrap_or_else(|p| p.into_inner());
    if let Some(store) = guard.as_mut().filter(|s| s.book.look.is_some()) {
        let mut next = store.book.clone();
        next.look = None;
        store.commit(next)?;
    }
    Ok(())
}

pub(crate) fn resume_look(words: &str) -> io::Result<Option<u64>> {
    let Some(session) = crate::session::current() else { return Ok(None) };
    enqueue("", jobs::Sender::Companion, words, |store| store.resume_look(session.began, words))
}

/// Idempotent after an interruption. Startup and answer delivery serialize application.
pub(crate) fn apply_modules(addons: &Path) -> io::Result<()> {
    let mut guard = LEDGER.lock().unwrap_or_else(|p| p.into_inner());
    let Some(store) = guard.as_mut() else { return Ok(()) };
    if store.book.modules.is_empty() { return Ok(()) }
    crate::modules::apply(addons, &store.book.modules)?;
    let mut next = store.book.clone();
    next.modules.clear();
    store.commit(next)
}

/// Resolve each promise and record its explanation in the same ledger replacement.
pub(crate) fn withheld(addons: &Path, slot: &str, n: u64, why: &str) {
    let id = (slot.to_owned(), n);
    match outcomes(std::iter::once((&id, Some(why)))) {
        Ok(lines) => {
            say(addons, publish(addons));
            if let Some(outlet) = outlet() {
                for line in lines { (outlet.numbered)(line); }
            }
        }
        Err(err) => eprintln!("reply {n}: could not record the withheld action ({why}): {err}"),
    }
}

/// Retiring a session holds the inbox. Its normal rewrite picks up these lines.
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

/// Persist job transitions before launching a process or acknowledging an end.
pub(crate) fn checkpoint_jobs() -> io::Result<()> {
    let mut guard = LEDGER.lock().unwrap_or_else(|p| p.into_inner());
    if let Some(store) = guard.as_mut() {
        store.book.mirror(jobs::snapshot());
        persist(&store.ledger, &store.book)?;
    }
    Ok(())
}

/// The jobs table changed (src/jobs.rs, from its writer thread, never under its
/// lock): mirror it and write both files.
pub(crate) fn mirror() {
    let mut guard = LEDGER.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let Some(store) = guard.as_mut() else { return };
    store.book.mirror(jobs::snapshot());
    let _ = save(store);
    let addons = store.addons.clone();
    drop(guard);
    let _ = publish(&addons);
}

/// A save landed (a reload, a logout) or the companion started: drop what the
/// game holds, report what it should hold and does not, forget the requests
/// whose end it saved.
pub(crate) fn confirm(addons: &Path) {
    if LEDGER.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).is_none() {
        return;
    }
    let held = match saved_variables_text(addons, AGENT).ok_or_else(|| "no save file found".to_string()).and_then(|save| held_in(&save)) {
        Ok(held) => held,
        Err(err) => {
            let news = problem("save", Some(format!("the save could not be read at a confirmation ({err}): nothing was dropped; the mailbox keeps every line.")));
            if let Some(text) = news {
                say(addons, vec![text]);
            }
            return;
        }
    };
    problem("save", None);
    problem(
        "unrecorded",
        held.lines.is_none().then(|| "the game's save records no conversation lines (its addon predates the ledger): nothing can be confirmed, so the ledger and the mailbox keep every line.".to_string()),
    );
    let mut guard = LEDGER.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let Some(store) = guard.as_mut() else { return };
    let forget = store.book.confirm(&held);
    let mut news = save(store);
    drop(guard);
    news.extend(publish(addons));
    say(addons, news);
    jobs::forget(&forget);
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

    fn held(lines: &[(&str, u64)], ended: &[u64]) -> Held {
        Held { lines: Some(lines.iter().map(|(slot, n)| (slot.to_string(), *n)).collect()), ended: ended.to_vec() }
    }

    #[test]
    fn takeover_recovers_a_committed_typed_claim_once() {
        let root = env::temp_dir().join(format!("wc-claim-{}", std::process::id()));
        fs::create_dir(&root).unwrap();
        let mut store = Store { ledger: root.join("ledger.json"), addons: root.clone(), book: Book::default(),
            outlet: Outlet { rewrite: |_, _| unreachable!(), post: |_, _| unreachable!(), numbered: |_| unreachable!() } };
        let submit = |store: &mut Store| store.request("l2", jobs::Sender::Dev, "héllo", Some("claim")).unwrap();
        let (job, _) = submit(&mut store).unwrap();
        store.book = load(&store.ledger).unwrap().unwrap();
        assert!(store.book.recover(&[]).is_empty());
        assert!(submit(&mut store).is_none());
        assert_eq!(store.book.jobs, [(job, "l2".into(), State::Queued)]);
        assert_eq!(store.book.queued[&job].1, "héllo");
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn only_a_durably_accepted_answer_owns_module_changes() {
        let root = env::temp_dir().join(format!("wc-accept-{}", std::process::id()));
        let mut store = Store { ledger: root.join("ledger.json"), addons: root.clone(), book: Book::default(),
            outlet: Outlet { rewrite: |_, _| unreachable!(), post: |_, _| unreachable!(), numbered: |_| unreachable!() } };
        let answer = || Line::new("l2", "claude", "installed");
        let edit = [("Example".into(), Some("return 1".into()))];
        let state = |s| vec![(42, "l2".into(), s)];
        assert!(store.accept(answer(), 42, &edit, state(State::Cancelled), None).unwrap().is_none());
        assert!(store.accept(answer(), 42, &edit, state(State::Running), None).is_err());
        assert_eq!(store.book, Book::default());
        fs::create_dir(&root).unwrap();
        let reply = store.accept(answer(), 42, &edit, state(State::Running), None).unwrap().unwrap();
        let book = load(&store.ledger).unwrap().unwrap();
        assert_eq!(book.jobs, state(State::Answered));
        assert_eq!(book.lines, vec![reply]);
        assert_eq!(book.modules["Example"].as_deref(), Some("return 1"));
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn a_reload_exchanges_the_accepted_look_for_one_recoverable_request() {
        let root = env::temp_dir().join(format!("wc-look-{}", std::process::id()));
        fs::create_dir_all(&root).unwrap();
        let mut store = Store { ledger: root.join("ledger.json"), addons: root.clone(), book: Book::default(),
            outlet: Outlet { rewrite: |_, _| unreachable!(), post: |_, _| unreachable!(), numbered: |_| unreachable!() } };
        let answer = || Line::new("", "claude", "Reload to see the result").steps(Some(Msg::new("reload")));
        let state = |state| vec![(1, String::new(), state)];
        let wait = Some(Look { since: Some(10), reply: 1 });
        assert!(store.accept(answer(), 1, &[], state(State::Cancelled), Some(Some(10))).unwrap().is_none());
        assert!(store.book.look.is_none());
        store.accept(answer(), 1, &[], state(State::Running), Some(Some(10))).unwrap().unwrap();
        let reopen = |path: &Path| load(path).unwrap().unwrap();
        let waiting = reopen(&store.ledger);
        assert_eq!(waiting.look, wait);
        store.book = waiting.clone();
        assert!(store.resume_look(10, "continue").unwrap().is_none());
        let (job, line) = store.resume_look(11, "continue").unwrap().unwrap();
        store.book = reopen(&store.ledger);
        assert!(store.book.recover(&[]).is_empty());
        assert_eq!(store.book.queued[&job], (jobs::Sender::Companion, "continue".into()));
        assert_eq!(store.book.lines.last(), Some(&line));
        assert!(store.resume_look(12, "continue").unwrap().is_none());

        store.book = waiting.clone();
        store.book.outcome(&(String::new(), 1), Some("was withheld"));
        assert!(store.resume_look(11, "continue").unwrap().is_none());
        store.book = waiting;
        store.book.mirror(vec![(2, "l1".into(), State::Queued)]);
        assert_eq!(store.book.look, wait);
        store.book.mirror(vec![(3, String::new(), State::Queued)]);
        assert!(store.resume_look(11, "continue").unwrap().is_none());
        store.book.look = Some(Look { since: None, reply: 1 });
        assert!(store.resume_look(0, "first save").unwrap().is_some());
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn promised_actions_survive_restart_without_replaying_and_get_one_outcome() {
        let mut book = Book::default();
        let line = book.number(Line::new("l1", "claude", "Ready").steps(Some(Msg::new("reload"))));
        let id = (line.slot, line.n);
        let mut saved = serde_json::from_slice::<Book>(&serde_json::to_vec(&book).unwrap()).unwrap();
        assert!(saved.actions.contains(&id));
        assert!(saved.mail().0.iter().all(|msg| !msg.has("andThen")));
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
    fn every_unconfirmed_line_is_in_the_mail_without_its_steps() {
        let mut book = Book::default();
        let sent = book.number(Line::new("l1", "claude", "Done \"it\"\nC:\\x").steps(Some(Msg::new("reload"))));
        assert!(sent.steps.is_some(), "the live line keeps its steps");
        book.number(Line::new("", "you", "second"));
        let lines: Vec<String> = book.mail().0.iter().map(Msg::lua).collect();
        assert_eq!(lines[0], r#"{ kind = "log", slot = "l1", n = 1, who = "claude", text = "Done \"it\"\nC:\\x" }"#);
        assert_eq!(lines[1], r#"{ kind = "log", slot = "", n = 1, who = "you", text = "second" }"#);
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
        let parsed = held_in(save).expect("lines.above table is valid SavedVariables");
        assert_eq!(
            parsed.lines,
            Some(BTreeMap::from([("".into(), 42), ("l1".into(), 3)]))
        );
        let corrupt = r#"
WowCompanionAgentDB = {
    ["lines"] = {
        ["l1"] = "not a number",
    },
}
"#;
        assert!(held_in(corrupt).is_err());
    }

    #[test]
    fn a_job_running_at_a_start_ended_with_the_companion_unless_its_run_goes_on() {
        let mut book = Book::default();
        book.mirror(vec![
            (5, "r2".into(), State::Running),
            (6, "r2".into(), State::Running),
            (7, "l1".into(), State::Running),
            (8, "".into(), State::Answered),
            (9, "".into(), State::Queued),
            (10, "".into(), State::Queued),
        ]);
        book.queued.insert(10, (jobs::Sender::Player, "waiting".into()));
        let lines = book.recover(&[6]);
        assert_eq!(lines.len(), 2);
        assert_eq!((lines[0].slot.as_str(), lines[0].job, lines[0].n), ("l1", Some((7, State::Failed)), 1));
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
        book.mirror(vec![(1, "".into(), State::Answered), (2, "".into(), State::Running), (3, "l1".into(), State::Cancelled)]);
        // 2 is still running here: a save naming it ended changes nothing yet
        assert_eq!(book.confirm(&held(&[], &[1, 2])), vec![1]);
        assert_eq!(book.jobs().iter().map(|(id, _, _)| *id).collect::<Vec<_>>(), vec![2, 3]);
    }

    #[test]
    fn the_ledger_survives_a_round_trip_through_its_file() {
        let mut book = Book::default();
        book.number(Line::new("l1", "you", "a \"quoted\" line").job(5, State::Queued).queued().pending("thinking"));
        book.number(Line::new("l1", "claude", "done").job(5, State::Answered).ended(vec![(5, "l1".into(), State::Answered)]));
        book.mirror(vec![(5, "l1".into(), State::Answered)]);
        book.confirm(&held(&[], &[]));
        let text = serde_json::to_string(&book).unwrap();
        let back = serde_json::from_str::<Book>(&text).unwrap();
        assert_eq!(back, book);
    }

    #[test]
    fn the_save_says_what_it_holds() {
        let save = "WowCompanionAgentDB = {\n[\"lines\"] = {\n[\"\"] = 12,\n[\"l1\"] = 3,\n},\n[\"jobModel\"] = {\n[\"jobs\"] = {\n[1794357313662] = {\n[\"state\"] = \"answered\",\n[\"slot\"] = \"r1\",\n},\n[1794357203688] = {\n[\"state\"] = \"running\",\n},\n},\n},\n}\n";
        let held = held_in(save).unwrap();
        assert_eq!(held.lines.unwrap(), [("".to_string(), 12), ("l1".to_string(), 3)].into_iter().collect());
        assert_eq!(held.ended, vec![1794357313662]);
        assert!(held_in("WowCompanionAgentDB = {\n}\n").unwrap().lines.is_none());
    }

}
