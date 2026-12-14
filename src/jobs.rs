//! Volatile speech gathering. The pad never takes a ledger or conversation lock.
//! Once gathered, the ledger owns the words and every request transition.

use std::{collections::BTreeMap, sync::{atomic::{AtomicU64, Ordering}, Mutex}, time::{Duration, Instant, SystemTime, UNIX_EPOCH}};
use crate::message::State;

struct Gathering {
    slot: String,
    text: String,
    clips: u32,
    last_release: Instant,
    unconfirmed: Vec<u64>,
    sealed: bool,
    cancelled: bool,
}

static LAST_ID: AtomicU64 = AtomicU64::new(0);

pub(crate) fn resume_above(id: u64) {
    LAST_ID.fetch_max(id, Ordering::SeqCst);
}

fn clips<R>(f: impl FnOnce(&mut BTreeMap<u64, Gathering>) -> R) -> R {
    static CLIPS: Mutex<BTreeMap<u64, Gathering>> = Mutex::new(BTreeMap::new());
    f(&mut CLIPS.lock().unwrap_or_else(|p| p.into_inner()))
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

/// Seal after 500 ms without a new press for this slot. A continuation is
/// admitted by its start time regardless of its duration or recognition time.
pub(crate) const JOIN: Duration = Duration::from_millis(500);

pub(crate) fn released(slot: wow_companion_voice::Slot, _press: u64, start: Instant) -> u64 {
    let join = slot != wow_companion_voice::Slot::DICTATION;
    record(slot.key(), join, start, None).0
}

pub(crate) fn confirm(job: u64, press: u64, slot: &str) {
    clips(|jobs| {
        if let Some(entry) = jobs.get_mut(&job).filter(|j| j.slot == slot && !j.sealed) {
            entry.unconfirmed.retain(|id| *id != press);
        }
    });
}

fn record(slot: &str, join: bool, start: Instant, press: Option<u64>) -> (u64, bool) {
    clips(|jobs| {
        let joinable = jobs
            .iter()
            .find(|(_, job)| join && job.slot == slot && !job.sealed && start.saturating_duration_since(job.last_release) <= JOIN)
            .map(|(&id, _)| id);
        let (id, new) = match joinable {
            Some(id) => (id, false),
            None => {
                let id = next_id();
                let now = Instant::now();
                jobs.insert(id, Gathering { slot: slot.into(), text: String::new(), clips: 0,
                    last_release: now, unconfirmed: Vec::new(), sealed: false, cancelled: false });
                (id, true)
            }
        };
        let job = jobs.get_mut(&id).unwrap();
        job.clips += 1;
        job.last_release = Instant::now();
        crate::audit::note("hear", slot, &format!("{id} clip {}", job.clips));
        if let Some(press) = press { job.unconfirmed.push(press); }
        (id, new)
    })
}

/// A clip's words came back (empty when it held none). Returns the job they
/// joined and whether this was the first words in it (so its gatherer starts),
/// or None when the job was cancelled meanwhile and the words are dropped.
pub(crate) fn words(id: u64, slot: &str, text: &str) -> Option<(u64, bool)> {
    clips(|jobs| {
        let job = jobs.get_mut(&id).filter(|job| job.slot == slot && job.clips > 0)?;
        job.clips -= 1;
        if job.cancelled {
            if job.clips == 0 { jobs.remove(&id); }
            return None;
        }
        let first = job.text.is_empty() && !text.trim().is_empty();
        if !text.trim().is_empty() {
            if !job.text.is_empty() {
                job.text.push(' ');
            }
            job.text.push_str(text.trim());
        }
        if job.clips == 0 && (job.text.is_empty() || slot == wow_companion_voice::Slot::DICTATION.key()) {
            jobs.remove(&id);
        }
        Some((id, first))
    })
}

pub(crate) fn empty(id: u64, slot: &str) -> Option<u64> {
    let (id, _) = words(id, slot, "")?;
    clips(|jobs| (!jobs.contains_key(&id)).then_some(id))
}

/// Seal the words against new clips. The ledger takes them under its own
/// lock so cancellation cannot slip between gathering and acceptance.
pub(crate) fn gathered(id: u64, quiet: Duration, press: Option<Instant>) -> Option<Result<String, State>> {
    clips(|jobs| {
        let Some(job) = jobs.get_mut(&id).filter(|j| !j.cancelled) else { return Some(Err(State::Cancelled)) };
        if job.clips > 0 || job.last_release.elapsed() < quiet
            || press.is_some_and(|at| at >= job.last_release && at.duration_since(job.last_release) <= quiet) {
            return None;
        }
        if !job.unconfirmed.is_empty() {
            if job.last_release.elapsed() < Duration::from_secs(5) { return None }
            job.sealed = true;
            return Some(Err(State::Failed));
        }
        job.sealed = true;
        Some(Ok(job.text.clone()))
    })
}

pub(crate) fn hearing(slot: &str) -> bool {
    clips(|jobs| jobs.values().any(|job| job.slot == slot && !job.cancelled))
}

pub(crate) fn heard(id: u64, slot: &str) -> Option<String> {
    clips(|jobs| jobs.get(&id).filter(|job| job.slot == slot && !job.cancelled).map(|job| job.text.clone()))
}

pub(crate) fn release(id: u64, slot: &str) -> Option<String> {
    clips(|jobs| {
        let job = jobs.get_mut(&id).filter(|job| job.slot == slot && !job.cancelled)?;
        let words = std::mem::take(&mut job.text);
        if job.clips == 0 {
            jobs.remove(&id);
        } else {
            // Consume the outstanding recognizer results in release order.
            job.cancelled = true;
            job.sealed = true;
        }
        Some(words)
    })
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

    #[test]
    fn voice_release_does_not_stall_without_lua_confirmation() {
        let id = released(wow_companion_voice::Slot::MAIN, 777, Instant::now());
        assert_eq!(words(id, "", "check my bags"), Some((id, true)));
        assert_eq!(gathered(id, Duration::ZERO, None), Some(Ok("check my bags".into())));
        release(id, "");
    }

    #[test]
    fn long_continuation_and_destination_confirmation_are_per_press() {
        let (id, _) = record("test", true, Instant::now(), Some(91));
        let start = clips(|all| {
            let j = all.get_mut(&id).unwrap();
            j.last_release -= Duration::from_secs(2);
            j.last_release + Duration::from_millis(100)
        });
        words(id, "test", "one");
        assert!(gathered(id, JOIN, Some(start)).is_none());
        assert_eq!(record("test", true, start, Some(92)), (id, false));
        words(id, "test", "two");
        confirm(id, 91, "test");
        confirm(id, 92, "other");
        assert!(gathered(id, Duration::ZERO, None).is_none());
        confirm(id, 92, "test");
        assert_eq!(gathered(id, Duration::ZERO, None), Some(Ok("one two".into())));
        release(id, "test");
    }

    #[test]
    fn failed_joined_clip_releases_only_its_own_job() {
        let (first, _) = record("t-worker", true, Instant::now(), None);
        assert_eq!(record("t-worker", true, Instant::now(), None), (first, false));
        assert_eq!(words(first, "t-worker", "one"), Some((first, true)));
        let (next, _) = record("t-worker", false, Instant::now(), None);
        assert_eq!(words(next, "t-worker", "two"), Some((next, true)));
        assert!(gathered(first, Duration::ZERO, None).is_none());
        assert_eq!(empty(first, "t-worker"), None);
        assert_eq!(gathered(first, Duration::ZERO, None), Some(Ok("one".into())));
        assert_eq!(release(next, "t-worker").as_deref(), Some("two"));
        release(first, "t-worker");
    }

    #[test]
    fn two_clips_in_flight_stay_two_and_a_cancel_names_its_own() {
        let (first, new) = record("t-two", true, Instant::now(), None);
        assert!(new);
        assert_eq!(record("t-two", true, Instant::now(), None), (first, false), "a clip let go at once joins");
        clips(|jobs| jobs.get_mut(&first).unwrap().last_release -= Duration::from_millis(1600));
        let (second, new) = record("t-two", true, Instant::now(), None);
        assert!(new && first != second, "a clip let go later is its own message");
        // words come back in order: the first clip's (two clips) then the second's
        assert_eq!(words(first, "t-two", "one"), Some((first, true)));
        assert_eq!(words(first, "t-two", "more"), Some((first, false)));
        assert_eq!(words(second, "t-two", "two"), Some((second, true)));
        // cancelling the first leaves the second alone
        assert!(release(first, "t-two").is_some());
        assert!(hearing("t-two"));
    }

    #[test]
    fn clips_gather_into_one_job_and_a_cancel_drops_late_words() {
        let (id, _) = record("t-hear", true, Instant::now(), None);
        assert_eq!(record("t-hear", true, Instant::now(), None), (id, false), "a second clip joins the first");
        assert_eq!(words(id, "t-hear", "open my"), Some((id, true)));
        release(id, "t-hear");
        assert_eq!(words(id, "t-hear", "bags"), None);
        // the next clip is a new job
        assert_ne!(record("t-hear", true, Instant::now(), None).0, id);
    }

    #[test]
    fn gathering_waits_for_every_clip_then_seals() {
        let (id, _) = record("t-gather", true, Instant::now(), None);
        record("t-gather", true, Instant::now(), None);
        words(id, "t-gather", "one");
        assert!(gathered(id, Duration::ZERO, None).is_none(), "a clip is still out");
        words(id, "t-gather", "two");
        assert_eq!(gathered(id, Duration::ZERO, None), Some(Ok("one two".to_string())));
        assert_eq!(release(id, "t-gather").as_deref(), Some("one two"));
    }

    #[test]
    fn a_clip_with_no_words_ends_its_job() {
        let (id, _) = record("t-empty", true, Instant::now(), None);
        assert_eq!(empty(id, "t-empty"), Some(id));
        assert!(!hearing("t-empty"));
    }

    #[test]
    fn restored_ids_are_never_reissued() {
        let restored = next_id() + 1_000_000;
        resume_above(restored);
        assert!(next_id() > restored);
    }

    #[test]
    fn ids_only_grow() {
        let a = next_id();
        let b = next_id();
        assert!(b > a);
    }

    #[test]
    fn accepting_dictated_words_ends_the_job_in_the_same_transition() {
        let (id, _) = record("say", false, Instant::now(), None);
        assert_eq!(words(id, "say", "hello"), Some((id, true)));
        assert!(release(id, "say").is_none());
        let (next, _) = record("say", false, Instant::now(), None);
        release(next, "say");
        assert_eq!(words(next, "say", "too late"), None);
    }

    #[test]
    fn dictation_clips_never_join() {
        let (first, _) = record("t-dictate", false, Instant::now(), None);
        assert_eq!(words(first, "t-dictate", "hello"), Some((first, true)));
        let (second, new) = record("t-dictate", false, Instant::now(), None);
        assert!(new && second != first, "each dictation clip is its own job");
    }
}
