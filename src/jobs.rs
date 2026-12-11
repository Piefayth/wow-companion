//! The request ledger: the one record of every request, and the only truth about
//! where each one stands.
//!
//! A request moves one way: hearing -> queued -> running -> one end (answered,
//! cancelled or failed), and an end is final. Every change goes through this
//! table under one lock, so a cancel and a reply racing each other resolve to
//! exactly one of them, and the loser learns it from the table. Ids come from
//! the clock and only grow, so they never repeat across restarts.
//!
//! The game is told each change as (job, state) on the message that carries it.
//! It keeps, per job, the furthest state it has seen and ignores anything
//! behind it, so a late, repeated or reordered message can't undo a newer one.
//! A cancel from the game names a job and is idempotent, so the game may repeat
//! it until it sees an end.
//!
//! A conversation runs one agent at a time, and that run answers every job of
//! the conversation that is running: they start together (the queued ones it
//! takes), end together, and a cancel of one ends them all. That is all that
//! ties them, so the states alone, kept by the ledger, say it after a restart
//! (a run's own list, held only here, was lost in a hand-over and left one job
//! running for good, 2026-11-13). The game reads it the same way (JobsModel.lua,
//! `Work`).
//!
//! Every change is mirrored into the ledger (src/ledger.rs), which keeps the
//! states on disk and in the mailbox; a job leaves this table when a save shows
//! the game has its end (`forget`).

use std::{sync::{atomic::Ordering, Mutex}, thread, time::{Duration, Instant, SystemTime, UNIX_EPOCH}};
use std::collections::BTreeMap;
use crate::message::State;



#[derive(Clone, Debug)]
pub(crate) struct Job {
    pub(crate) id: u64,
    pub(crate) slot: String,
    pub(crate) state: State,
    /// Words heard so far (while hearing), then the request's text.
    pub(crate) text: String,
    /// Who the words are from.
    pub(crate) from: Sender,
    /// Clips released into it whose words have not come back yet.
    clips: u32,
    /// When its newest clip was let go: only a clip let go soon after joins.
    last_release: Instant,
    /// Cancelled while the agent had it: its words are in the conversation the
    /// agent keeps, so the next request tells it they were withdrawn. Cleared
    /// once told.
    withdraw: bool,
    /// Its run was interrupted by Send now: still running, it joins the next run
    /// with the queued messages (take_queued), never cancelled.
    pub(crate) interrupted: bool,
    /// A `Sender::Think` note's: the run that takes it begins with the
    /// conversation's thinking time, once (take_thinking).
    think: bool,
    /// When words last arrived (gathering waits for a quiet moment).
    last_words: Instant,
    pid: Option<u32>,
}

static JOBS: Mutex<BTreeMap<u64, Job>> = Mutex::new(BTreeMap::new());
static LAST_ID: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

/// The table as it stands after a change, and the changes' audit lines: what the
/// writer thread takes. Only the newest table matters (each is the whole of it).
#[derive(Default)]
struct Written {
    changed: bool,
    audit: Vec<(String, String)>,
}

static WRITTEN: Mutex<Written> = Mutex::new(Written { changed: false, audit: Vec::new() });
static WROTE: std::sync::Condvar = std::sync::Condvar::new();
static WRITER: std::sync::Once = std::sync::Once::new();
/// Where the writer hands each table: the ledger once it is open (`mirror_to`; a
/// test puts its own here); none until then.
static MIRROR: Mutex<Option<fn()>> = Mutex::new(None);

/// Every table from now on goes to `mirror` (the ledger, at its opening).
pub(crate) fn mirror_to(mirror: fn()) {
    *MIRROR.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(mirror);
}

/// Every state change, whichever function made it, goes to the audit trail and
/// the ledger, both written by one thread of their own: nothing that holds the
/// table touches a file or the inbox's lock (a send holds that for seconds, and
/// the voice loop calls in here: the pad stalled behind a send, the code review
/// 2026-12-04, 1.1).
fn read<R>(f: impl FnOnce(&BTreeMap<u64, Job>) -> R) -> R {
    let jobs = JOBS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    f(&jobs)
}

fn with<R>(f: impl FnOnce(&mut BTreeMap<u64, Job>) -> R) -> R {
    let mut jobs = JOBS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let before: BTreeMap<u64, State> = jobs.values().map(|job| (job.id, job.state)).collect();
    let out = f(&mut jobs);
    let mut audit = Vec::new();
    for job in jobs.values() {
        match before.get(&job.id) {
            Some(was) if *was == job.state => {}
            Some(was) => audit.push((job.slot.clone(), format!("{} {} -> {}", job.id, was.name(), job.state.name()))),
            None => audit.push((job.slot.clone(), format!("{} new {}", job.id, job.state.name()))),
        }
    }
    if !audit.is_empty() || before.len() != jobs.len() {
        let mut written = WRITTEN.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        written.changed = true;
        written.audit.extend(audit);
        WROTE.notify_one();
        WRITER.call_once(|| {
            let _ = thread::Builder::new().name("ledger writer".into()).spawn(write_changes);
        });
    }
    out
}

fn write_changes() {
    loop {
        let audit = {
            let mut written = WRITTEN.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
            while !written.changed {
                written = WROTE.wait(written).unwrap_or_else(|poisoned| poisoned.into_inner());
            }
            written.changed = false;
            std::mem::take(&mut written.audit)
        };
        for (slot, line) in audit {
            crate::audit::note("job", &slot, &line);
        }
        let mirror = *MIRROR.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        if let Some(mirror) = mirror {
            mirror();
        }
    }
}

pub(crate) fn now_ms() -> u128 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis()).unwrap_or_default()
}

/// Unique and growing across restarts: the clock in ms, or one past the last.
pub(crate) fn next_id() -> u64 {
    let now = now_ms() as u64;
    let mut last = LAST_ID.load(Ordering::SeqCst);
    loop {
        let id = now.max(last + 1);
        match LAST_ID.compare_exchange(last, id, Ordering::SeqCst, Ordering::SeqCst) {
            Ok(_) => return id,
            Err(seen) => last = seen,
        }
    }
}

fn insert(jobs: &mut BTreeMap<u64, Job>, slot: &str, state: State, from: Sender, text: &str) -> u64 {
    let id = next_id();
    put(jobs, id, slot, state, from, text);
    id
}

fn put(jobs: &mut BTreeMap<u64, Job>, id: u64, slot: &str, state: State, from: Sender, text: &str) {
    let now = Instant::now();
    jobs.insert(
        id,
        Job {
            id,
            slot: slot.to_string(),
            state,
            text: text.to_string(),
            from,
            clips: 0,
            last_release: now,
            withdraw: false,
            interrupted: false,
            think: from == Sender::Think,
            last_words: now,
            pid: None,
        },
    );
}

/// At a start: the jobs the ledger kept, as they stand (the ledger has already
/// ended the ones left running). Ids keep growing above them.
pub(crate) fn restore(kept: &[(u64, String, State)], mut words: BTreeMap<u64, (Sender, String)>) -> Vec<(u64, String, Sender, String)> {
    with(|jobs| {
        let mut queued = Vec::new();
        for (id, slot, state) in kept {
            let (from, text) = words.remove(id).unwrap_or((Sender::Player, String::new()));
            put(jobs, *id, slot, *state, from, &text);
            LAST_ID.fetch_max(*id, Ordering::SeqCst);
            if *state == State::Queued { queued.push((*id, slot.clone(), from, text)); }
        }
        queued
    })
}

/// The ledger has committed a new follow-up and its words in one replacement.
pub(crate) fn add_queued(id: u64, slot: &str, from: Sender, words: &str) {
    with(|jobs| put(jobs, id, slot, State::Queued, from, words));
}

/// Requests whose end the game has saved (the ledger's confirmation): gone.
pub(crate) fn forget(ids: &[u64]) {
    if ids.is_empty() {
        return;
    }
    with(|jobs| {
        for id in ids {
            if jobs.get(id).is_some_and(|job| job.state.ended()) {
                jobs.remove(id);
            }
        }
    })
}

/// A new request that skipped hearing (typed, or a resumed look).
pub(crate) fn create(slot: &str, from: Sender, text: &str, state: State) -> u64 {
    with(|jobs| insert(jobs, slot, state, from, text))
}

/// A clip was let go in this conversation. With `join`, a clip let go within
/// JOIN of the one before, still being heard, joins it (you let go too early and
/// went on); otherwise, and always for dictation (sent clip by clip), a new job
/// starts. Only within JOIN: joining every clip while one is still heard would
/// merge separate messages whenever Whisper is slow.
/// Returns the job and whether it is new: a new job's first message to the
/// game is `heard`, which names it, so a cancel of the clip names its job (an
/// exact identity both sides share; docs/proposals/conversation-sync.md).
pub(crate) const JOIN: Duration = Duration::from_millis(1500);
pub(crate) fn hear(slot: &str, join: bool) -> (u64, bool) {
    with(|jobs| {
        let joinable = jobs
            .values()
            .find(|job| join && job.slot == slot && job.state == State::Hearing && job.last_release.elapsed() <= JOIN)
            .map(|job| job.id);
        let (id, new) = match joinable {
            Some(id) => (id, false),
            None => (insert(jobs, slot, State::Hearing, Sender::Player, ""), true),
        };
        let job = jobs.get_mut(&id).unwrap();
        job.clips += 1;
        job.last_release = Instant::now();
        crate::audit::note("hear", slot, &format!("{id} clip {}", job.clips));
        job.last_words = Instant::now();
        (id, new)
    })
}

/// A clip's words came back (empty when it held none). Returns the job they
/// joined and whether this was the first words in it (so its gatherer starts),
/// or None when the job was cancelled meanwhile and the words are dropped.
pub(crate) fn words(slot: &str, text: &str) -> Option<(u64, bool)> {
    with(|jobs| {
        let job = jobs.values_mut().filter(|job| job.slot == slot && job.clips > 0).min_by_key(|job| job.id)?;
        job.clips -= 1;
        crate::audit::note("words", slot, &format!("{} [{}] {}", job.id, job.state.name(), text.trim()));
        if job.state != State::Hearing {
            return None;
        }
        let first = job.text.is_empty() && !text.trim().is_empty();
        if !text.trim().is_empty() {
            if !job.text.is_empty() {
                job.text.push(' ');
            }
            job.text.push_str(text.trim());
            job.last_words = Instant::now();
        }
        // every clip came back empty: nothing to ask, it just ends
        if job.clips == 0 && job.text.is_empty() {
            job.state = State::Failed;
            return None;
        }
        if slot == wow_companion_voice::Slot::Dictation.key() {
            job.state = State::Answered;
        }
        Some((job.id, first))
    })
}

/// A clip of `slot` came back with no words: Some(its job) when that ended the
/// job (every clip of it was empty), so the notice can name it to the game.
pub(crate) fn empty(slot: &str) -> Option<u64> {
    let id = with(|jobs| jobs.values().filter(|job| job.slot == slot && job.clips > 0).min_by_key(|job| job.id).map(|job| job.id))?;
    words(slot, "");
    (state(id) == Some(State::Failed)).then_some(id)
}

/// Gathering: Some(Ok(words)) once no clip is out and none came for `quiet`
/// (the job then stops hearing and is the caller's to queue or run), None to
/// keep waiting, Some(Err) when it was cancelled.
pub(crate) fn gathered(id: u64, quiet: Duration, holding: bool) -> Option<Result<String, State>> {
    with(|jobs| {
        let job = jobs.get_mut(&id)?;
        if job.state != State::Hearing {
            return Some(Err(job.state));
        }
        if job.clips > 0 || holding || job.last_words.elapsed() < quiet {
            return None;
        }
        // out of hearing; queued until the caller says it runs
        job.state = State::Queued;
        Some(Ok(job.text.clone()))
    })
}

/// Move a job forward. Ok(previous) when it moved; Err(current) when the move
/// would go backwards or the job had already ended (the race's loser).
pub(crate) fn advance(id: u64, to: State) -> Result<State, State> {
    with(|jobs| {
        let job = jobs.get_mut(&id).ok_or(State::Failed)?;
        if job.state.ended() || to.rank() < job.state.rank() {
            return Err(job.state);
        }
        let was = job.state;
        job.state = to;
        Ok(was)
    })
}

/// End the conversation's run: every job of it still running answered, or
/// failed. Returns them, as a reply or a failure tells the game which messages
/// it ended (tools/test_jobs.py, invariant 1); none when a cancel ended them
/// first (then the reply or the error is dropped: the game already shows it
/// cancelled).
pub(crate) fn finish(slot: &str, to: State) -> Vec<(u64, String, State)> {
    with(|jobs| {
        jobs.values_mut()
            .filter(|job| job.slot == slot && job.state == State::Running)
            .map(|job| {
                job.state = to;
                (job.id, job.slot.clone(), to)
            })
            .collect()
    })
}

/// Whether a conversation has a job not yet ended (heard, queued or running).
pub(crate) fn busy(slot: &str) -> bool {
    read(|jobs| jobs.values().any(|job| job.slot == slot && !job.state.ended()))
}

pub(crate) fn snapshot() -> Vec<(u64, String, State)> {
    read(|jobs| jobs.values().map(|j| (j.id, j.slot.clone(), j.state)).collect())
}

pub(crate) fn state(id: u64) -> Option<State> {
    read(|jobs| jobs.get(&id).map(|job| job.state))
}

/// Take every queued job of this conversation as one run, in order, led by
/// `lead` (whose thread got the conversation), and with it any interrupted by
/// Send now (marked true), which come first. They become running together. A
/// compaction is a run of its own: the command is the whole message. None when
/// `lead` is neither queued nor interrupted (another thread took it, or it was
/// cancelled).
pub(crate) fn take_queued(slot: &str, lead: u64) -> Option<Vec<Job>> {
    with(|jobs| {
        let leader = jobs.get(&lead)?;
        if !(leader.state == State::Queued || (leader.state == State::Running && leader.interrupted)) {
            return None;
        }
        let compaction = leader.text == crate::jobs::COMPACT;
        let taken: Vec<Job> = jobs
            .values()
            .filter(|job| job.slot == slot && (job.state == State::Queued || (job.state == State::Running && job.interrupted)))
            .filter(|job| if compaction { job.id == lead } else { job.text != crate::jobs::COMPACT })
            .cloned()
            .collect();
        for taken in &taken {
            let job = jobs.get_mut(&taken.id).unwrap();
            job.state = State::Running;
            job.interrupted = false;
        }
        Some(taken).filter(|taken| !taken.is_empty())
    })
}

/// The words of a scan the conversation's run now answers whose thinking time has not
/// run, marked as run: a run Send now interrupted, or one after a cancel, never thinks twice.
pub(crate) fn take_thinking(slot: &str) -> Option<String> {
    with(|jobs| {
        let job = jobs.values_mut().find(|job| job.slot == slot && job.state == State::Running && job.think)?;
        job.think = false;
        Some(job.text.clone())
    })
}

/// Send now: the conversation's running jobs stop being worked on but stay
/// running, to join the next run (take_queued). Returns the agent processes to
/// end.
pub(crate) fn interrupt(slot: &str) -> Vec<u32> {
    with(|jobs| {
        let mut pids = Vec::new();
        // a compaction under way finishes: it holds no message to carry over
        for job in jobs.values_mut().filter(|job| job.slot == slot && job.state == State::Running && job.text != crate::jobs::COMPACT) {
            job.interrupted = true;
            if let Some(pid) = job.pid.take() {
                if !pids.contains(&pid) {
                    pids.push(pid);
                }
            }
        }
        pids
    })
}

/// Whether the conversation's run was interrupted (its jobs wait for the next
/// run): its thread ends without an answer or a failure.
pub(crate) fn interrupted(slot: &str) -> bool {
    read(|jobs| jobs.values().any(|job| job.slot == slot && job.state == State::Running && job.interrupted))
}

/// The oldest job Send now interrupted, to lead the run that takes them.
pub(crate) fn first_interrupted(slot: &str) -> Option<u64> {
    read(|jobs| jobs.values().find(|job| job.slot == slot && job.state == State::Running && job.interrupted).map(|job| job.id))
}

/// The agent process now running the conversation. Returns false when its jobs
/// were cancelled before the process existed: then the caller ends it at once.
pub(crate) fn set_pid(slot: &str, pid: u32) -> bool {
    with(|jobs| {
        let mut live = false;
        for job in jobs.values_mut().filter(|job| job.slot == slot && job.state == State::Running) {
            job.pid = Some(pid);
            live = true;
        }
        live
    })
}

/// What a cancel changed: the jobs it ended, and agent processes to end.
pub(crate) struct Cancelled {
    pub(crate) ended: Vec<Job>,
    pub(crate) pids: Vec<u32>,
}

/// Cancel these jobs. A running one takes every running job of its
/// conversation with it (they share one agent run). Jobs already ended are left
/// as they are: cancelling is idempotent, and "too late" is simply a job that
/// had already ended.
pub(crate) fn cancel(ids: &[u64]) -> Cancelled {
    with(|jobs| {
        let mut targets: Vec<u64> = Vec::new();
        for id in ids {
            let Some(job) = jobs.get(id) else { continue };
            if job.state == State::Running {
                let slot = job.slot.clone();
                targets.extend(jobs.values().filter(|j| j.slot == slot && j.state == State::Running).map(|j| j.id));
            } else {
                targets.push(*id);
            }
        }
        let mut out = Cancelled { ended: Vec::new(), pids: Vec::new() };
        for id in targets {
            let job = jobs.get_mut(&id).unwrap();
            if job.state.ended() {
                continue;
            }
            if job.state == State::Running {
                job.withdraw = true;
                if let Some(pid) = job.pid {
                    if !out.pids.contains(&pid) {
                        out.pids.push(pid);
                    }
                }
            }
            job.state = State::Cancelled;
            out.ended.push(job.clone());
        }
        out
    })
}

/// The words of requests in this conversation that the agent saw and you then
/// cancelled, not yet told to it; each is told once, so a cancelled message is
/// not answered as if it had been said.
pub(crate) fn take_withdrawn(slot: &str) -> Vec<String> {
    with(|jobs| {
        jobs.values_mut()
            .filter(|job| job.slot == slot && job.withdraw)
            .map(|job| {
                job.withdraw = false;
                job.text.clone()
            })
            .filter(|text| !text.trim().is_empty())
            .collect()
    })
}

pub(crate) fn get(ids: &[u64]) -> Vec<Job> {
    read(|jobs| ids.iter().filter_map(|id| jobs.get(id).cloned()).collect())
}

/// Who a request's words are from, carried with them from where they enter (the
/// voice loop, a typed file) to the agent: the one place they are framed.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Deserialize, serde::Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Sender {
    /// Spoken by the player.
    Player,
    /// `wow-companion tell`: the Claude Code session building the companion
    /// with the player (agent/rules.md says how to take it).
    Dev,
    /// The companion's own note: a strip arrived, the step limit, a look's reload.
    Companion,
    /// The companion's note whose run begins with the conversation's thinking time
    /// (`start_thinking`): a scan kept, for the conversation `scan_watch` names
    /// (market::tell_watcher), or a question an agent asked to think on (`ponder`).
    Think,
}

impl Sender {
    pub fn name(self) -> &'static str {
        match self {
            Sender::Player => "player",
            Sender::Dev => "dev",
            Sender::Companion => "companion",
            Sender::Think => "think",
        }
    }

    pub fn named(name: &str) -> Option<Sender> {
        [Sender::Player, Sender::Dev, Sender::Companion, Sender::Think].into_iter().find(|sender| sender.name() == name)
    }

    /// The words as the agent is given them; a compaction is the command alone.
    pub fn said(self, words: &str) -> String {
        if words == COMPACT {
            return COMPACT.to_string();
        }
        match self {
            Sender::Player => format!("The player said: {words}"),
            Sender::Dev => format!("Dev said: {words}"),
            Sender::Companion | Sender::Think => format!("The companion (automatic; not the player): {words}"),
        }
    }

    /// The words as the game's window shows them, on the request's line.
    pub fn shown(self, words: &str) -> String {
        match self {
            Sender::Player => words.to_string(),
            Sender::Dev => format!("Dev: {words}"),
            Sender::Companion | Sender::Think => format!("Companion: {words}"),
        }
    }
}

/// A request that compacts its conversation (the conversation menu's Compact):
/// Claude Code's own command, the whole message. A request like any other, so it
/// waits its turn behind the conversation's others and outlives a restart; its
/// answer is the compaction.
pub const COMPACT: &str = "/compact";


#[cfg(test)]
mod tests {
    use super::*;

    // the ledger is one static table, so each test uses its own conversation

    static GATE: Mutex<()> = Mutex::new(());
    fn held_writer() {
        let _gate = GATE.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        crate::ledger::mirror();
    }

    /// The voice loop's calls (a clip let go, its words, an empty clip) never
    /// wait on the ledger's writing: with the writer stuck (a send holding the
    /// inbox for seconds), they return at once.
    #[test]
    fn the_table_never_waits_on_the_ledgers_writing() {
        let gate = GATE.lock().unwrap();
        *MIRROR.lock().unwrap() = Some(held_writer);
        create("t-gate", Sender::Player, "first, to wake the writer", State::Running);
        std::thread::sleep(Duration::from_millis(100));
        let (done, finished) = std::sync::mpsc::channel();
        std::thread::spawn(move || {
            let (id, _) = hear("t-gate", true);
            words("t-gate", "words");
            advance(id, State::Answered).unwrap();
            empty("t-gate");
            let _ = done.send(());
        });
        let returned = finished.recv_timeout(Duration::from_secs(2)).is_ok();
        *MIRROR.lock().unwrap() = Some(crate::ledger::mirror);
        drop(gate);
        assert!(returned, "the table's calls waited on the ledger's writer");
    }

    /// A thinking time runs once, when a run takes it: not while it waits, and
    /// never again for the run Send now starts after interrupting it.
    #[test]
    fn a_thinking_time_runs_once_when_its_run_starts() {
        let scan = create("t-think", Sender::Think, "a scan was kept", State::Queued);
        create("t-think", Sender::Player, "hello", State::Running);
        assert_eq!(take_thinking("t-think"), None, "queued: no run has it yet");
        advance(scan, State::Running).unwrap();
        assert_eq!(take_thinking("t-think"), Some("a scan was kept".to_string()));
        interrupt("t-think");
        assert_eq!(take_thinking("t-think"), None);
        let restored = next_id();
        let words = [(restored, (Sender::Think, "kept before a restart".into()))].into();
        restore(&[(restored, "t-think-requeued".into(), State::Queued)], words);
        advance(restored, State::Running).unwrap();
        assert_eq!(take_thinking("t-think-requeued"), Some("kept before a restart".to_string()));
    }
    /// A message cancelled while the agent had it is told to the agent once;
    /// one cancelled while still queued never reached it and is not.
    #[test]
    fn a_cancelled_message_the_agent_saw_is_withdrawn_once() {
        let seen = create("t-withdraw", Sender::Player, "do the thing", State::Running);
        let unseen = create("t-withdraw", Sender::Player, "and this", State::Queued);
        cancel(&[seen, unseen]);
        assert_eq!(take_withdrawn("t-withdraw"), vec!["do the thing".to_string()]);
        assert!(take_withdrawn("t-withdraw").is_empty());
    }

    /// Two clips in flight, let go 1.6 s apart: separate jobs, each new one
    /// says so (its `heard` names it, so its cancel names its job), and each
    /// clip's words go to its own job.
    #[test]
    fn two_clips_in_flight_stay_two_and_a_cancel_names_its_own() {
        let (first, new) = hear("t-two", true);
        assert!(new);
        assert_eq!(hear("t-two", true), (first, false), "a clip let go at once joins");
        std::thread::sleep(Duration::from_millis(1600));
        let (second, new) = hear("t-two", true);
        assert!(new && first != second, "a clip let go later is its own message");
        // words come back in order: the first clip's (two clips) then the second's
        assert_eq!(words("t-two", "one"), Some((first, true)));
        assert_eq!(words("t-two", "more"), Some((first, false)));
        assert_eq!(words("t-two", "two"), Some((second, true)));
        // cancelling the first leaves the second alone
        cancel(&[first]);
        assert_eq!(state(first), Some(State::Cancelled));
        assert_eq!(state(second), Some(State::Hearing));
    }

    #[test]
    fn a_cancel_and_a_reply_racing_resolve_to_one() {
        let id = create("t-race", Sender::Player, "hello", State::Running);
        assert!(set_pid("t-race", 4242));
        let cancelled = cancel(&[id]);
        assert_eq!(cancelled.pids, vec![4242]);
        // the reply lost: it is dropped, the game already shows cancelled
        assert!(finish("t-race", State::Answered).is_empty());
        assert_eq!(state(id), Some(State::Cancelled));
        // and a repeated cancel changes nothing
        assert!(cancel(&[id]).ended.is_empty());
    }

    #[test]
    fn too_late_is_a_job_that_already_ended() {
        let id = create("t-late", Sender::Player, "hello", State::Running);
        assert_eq!(finish("t-late", State::Answered), vec![(id, "t-late".to_string(), State::Answered)]);
        assert!(cancel(&[id]).ended.is_empty());
        assert_eq!(state(id), Some(State::Answered));
        assert_eq!(advance(id, State::Running), Err(State::Answered));
    }

    #[test]
    fn a_cancel_before_the_agent_started_ends_it_when_it_does() {
        let id = create("t-early", Sender::Player, "hello", State::Running);
        assert!(cancel(&[id]).pids.is_empty());
        assert!(!set_pid("t-early", 7));
    }

    #[test]
    fn clips_gather_into_one_job_and_a_cancel_drops_late_words() {
        let (id, _) = hear("t-hear", true);
        assert_eq!(hear("t-hear", true), (id, false), "a second clip joins the first");
        assert_eq!(words("t-hear", "open my"), Some((id, true)));
        cancel(&[id]);
        assert_eq!(words("t-hear", "bags"), None);
        // the next clip is a new job
        assert_ne!(hear("t-hear", true).0, id);
    }

    #[test]
    fn gathering_waits_for_every_clip_then_queues() {
        let (id, _) = hear("t-gather", true);
        hear("t-gather", true);
        words("t-gather", "one");
        assert!(gathered(id, Duration::ZERO, false).is_none(), "a clip is still out");
        words("t-gather", "two");
        assert_eq!(gathered(id, Duration::ZERO, false), Some(Ok("one two".to_string())));
        assert_eq!(state(id), Some(State::Queued));
    }

    #[test]
    fn a_clip_with_no_words_ends_its_job() {
        let (id, _) = hear("t-empty", true);
        assert_eq!(words("t-empty", "  "), None);
        assert_eq!(state(id), Some(State::Failed));
    }

    #[test]
    fn queued_jobs_run_together_and_a_cancel_of_one_ends_the_run() {
        let a = create("t-queue", Sender::Player, "a", State::Queued);
        let b = create("t-queue", Sender::Player, "b", State::Queued);
        let gone = create("t-queue", Sender::Player, "c", State::Queued);
        cancel(&[gone]);
        let taken = take_queued("t-queue", b).unwrap();
        assert_eq!(taken.iter().map(|job| job.id).collect::<Vec<_>>(), vec![a, b]);
        assert!(take_queued("t-queue", a).is_none(), "already taken");
        set_pid("t-queue", 9);
        let cancelled = cancel(&[a]);
        assert_eq!(cancelled.ended.len(), 2);
        assert_eq!(cancelled.pids, vec![9]);
    }

    /// A companion taking over has only the ledger's states: the run it follows
    /// still ends every job taken with it (one was left running for good when
    /// the run's own list was lost in a hand-over, 2026-11-13).
    #[test]
    fn a_run_restored_from_the_states_alone_ends_every_job_it_took() {
        let a = create("t-handover", Sender::Player, "a", State::Queued);
        let b = create("t-handover", Sender::Player, "b", State::Queued);
        take_queued("t-handover", a).unwrap();
        let mirrored = |id| (id, "t-handover".to_string(), state(id).unwrap());
        restore(&[mirrored(a), mirrored(b)], BTreeMap::new());
        assert_eq!(
            finish("t-handover", State::Answered),
            vec![(a, "t-handover".to_string(), State::Answered), (b, "t-handover".to_string(), State::Answered)]
        );
    }

    #[test]
    fn restored_jobs_answer_and_new_ids_grow_above_them() {
        let far = next_id() + 1_000_000;
        restore(&[(far, "t-restore".to_string(), State::Failed)], BTreeMap::new());
        assert_eq!(state(far), Some(State::Failed));
        assert!(cancel(&[far]).ended.is_empty(), "an ended job stays ended");
        assert!(next_id() > far);
        forget(&[far]);
        assert_eq!(state(far), None);
    }

    #[test]
    fn a_job_still_running_is_not_forgotten() {
        let id = create("t-forget", Sender::Player, "x", State::Running);
        forget(&[id]);
        assert_eq!(state(id), Some(State::Running));
    }

    #[test]
    fn ids_only_grow() {
        let a = next_id();
        let b = next_id();
        assert!(b > a);
    }

    #[test]
    fn a_compaction_runs_alone_after_the_interrupted_messages() {
        let slot = "t-compact";
        let running = create(slot, Sender::Player, "first", State::Running);
        set_pid(slot, 7);
        let compact = create(slot, Sender::Player, crate::jobs::COMPACT, State::Queued);
        let waiting = create(slot, Sender::Player, "second", State::Queued);
        interrupt(slot);
        let lead = first_interrupted(slot).unwrap();
        assert_eq!(lead, running);
        let taken: Vec<u64> = take_queued(slot, lead).unwrap().iter().map(|job| job.id).collect();
        assert_eq!(taken, vec![running, waiting], "the command is never joined");
        assert_eq!(state(compact), Some(State::Queued));
        finish(slot, State::Answered);
        let alone: Vec<(u64, String, bool)> = take_queued(slot, compact).unwrap().into_iter().map(|job| (job.id, job.text, job.interrupted)).collect();
        assert_eq!(alone, vec![(compact, crate::jobs::COMPACT.to_string(), false)]);
        assert!(interrupt(slot).is_empty(), "Send now leaves a compaction running");
    }

    #[test]
    fn send_now_joins_the_interrupted_message_to_the_queued_ones() {
        let running = create("t-now", Sender::Player, "first", State::Running);
        set_pid("t-now", 7);
        let waiting = create("t-now", Sender::Player, "second", State::Queued);
        assert_eq!(interrupt("t-now"), vec![7]);
        assert!(interrupted("t-now"), "the run's thread ends quietly");
        assert_eq!(state(running), Some(State::Running), "never cancelled");
        let taken: Vec<(u64, String, bool)> = take_queued("t-now", waiting).unwrap().into_iter().map(|job| (job.id, job.text, job.interrupted)).collect();
        assert_eq!(taken, vec![(running, "first".to_string(), true), (waiting, "second".to_string(), false)]);
        assert!(!interrupted("t-now"), "the new run, which has them both, goes on");
        assert!(take_withdrawn("t-now").is_empty(), "nothing is withdrawn");
    }

    #[test]
    fn accepting_dictated_words_ends_the_job_in_the_same_transition() {
        let (id, _) = hear("say", false);
        assert_eq!(words("say", "hello"), Some((id, true)));
        assert_eq!(state(id), Some(State::Answered));
        assert!(cancel(&[id]).ended.is_empty());
        let (next, _) = hear("say", false);
        cancel(&[next]);
        assert_eq!(words("say", "too late"), None);
    }

    #[test]
    fn dictation_clips_never_join() {
        let (first, _) = hear("t-dictate", false);
        assert_eq!(words("t-dictate", "hello"), Some((first, true)));
        let (second, new) = hear("t-dictate", false);
        assert!(new && second != first, "each dictation clip is its own job");
    }
}


