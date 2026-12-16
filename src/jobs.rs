//! The clip worker records speech using press and release times from the pad.
//! Once gathered, the ledger owns the words and every request transition.

use std::{collections::BTreeMap, sync::{atomic::{AtomicU64, Ordering}, Mutex}, time::{Duration, Instant, SystemTime, UNIX_EPOCH}};

struct Gathering {
    slot: String,
    text: String,
    clips: u32,
    last_release: Instant,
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

pub(crate) fn released(slot: wow_companion_voice::Slot, start: Instant, end: Instant) -> (u64, bool) {
    let join = slot != wow_companion_voice::Slot::DICTATION;
    record(slot.key(), join, start, end)
}

fn record(slot: &str, join: bool, start: Instant, end: Instant) -> (u64, bool) {
    let (id, new, count) = clips(|jobs| {
        let joinable = jobs
            .iter()
            .find(|(_, job)| join && job.slot == slot && !job.sealed && start.saturating_duration_since(job.last_release) <= JOIN)
            .map(|(&id, _)| id);
        let (id, new) = match joinable {
            Some(id) => (id, false),
            None => {
                let id = next_id();
                jobs.insert(id, Gathering { slot: slot.into(), text: String::new(), clips: 0,
                    last_release: end, sealed: false, cancelled: false });
                (id, true)
            }
        };
        let job = jobs.get_mut(&id).unwrap();
        job.clips += 1;
        job.last_release = end;
        (id, new, job.clips)
    });
    crate::audit::note("hear", slot, &format!("{id} clip {count}"));
    (id, new)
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

#[derive(Debug, PartialEq)]
pub(crate) enum Gather {
    Pending,
    Until(Instant),
    Ready(String),
    Cancelled,
}

/// The next press or recognizer result wakes a pending job. Once quiet,
/// seal its words until the ledger accepts or cancels it.
pub(crate) fn gathered(id: u64, quiet: Duration, press: Option<Instant>) -> Gather {
    clips(|jobs| {
        let Some(job) = jobs.get_mut(&id).filter(|j| !j.cancelled) else { return Gather::Cancelled };
        let due = job.last_release + quiet;
        if job.clips > 0 || press.is_some_and(|at| (job.last_release..=due).contains(&at)) {
            return Gather::Pending;
        }
        if Instant::now() < due { return Gather::Until(due) }
        job.sealed = true;
        Gather::Ready(job.text.clone())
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
    /// (`start_thinking`), submitted via `ponder`.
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
    fn pad_events_return_while_request_owns_the_clip_map() {
        use wow_companion_voice::{Event, Slot};
        let companion = crate::companion::Companion::new(std::path::Path::new("."), crate::agent::Session::resumed());
        let publish = crate::voice_events::start(companion, true).unwrap();
        let (sent, done) = std::sync::mpsc::channel();
        let result = clips(|_| {
            std::thread::spawn(move || {
                let slot = Slot::conversation("c239").unwrap();
                let at = Instant::now();
                publish(Event::Release(slot, at, at)).unwrap();
                publish(Event::Empty("empty".into())).unwrap();
                sent.send(()).unwrap();
            });
            done.recv_timeout(Duration::from_secs(2))
        });
        result.unwrap();
    }

    #[test]
    fn voice_release_gathers_without_waiting_on_lua() {
        let (id, new) = released(wow_companion_voice::Slot::MAIN, Instant::now(), Instant::now());
        assert!(new);
        assert_eq!(words(id, "", "check my bags"), Some((id, true)));
        assert_eq!(gathered(id, Duration::ZERO, None), Gather::Ready("check my bags".into()));
        release(id, "");
    }

    #[test]
    fn long_continuation_joins_original_job_by_start_time() {
        let (id, new) = record("test", true, Instant::now(), Instant::now());
        assert!(new);
        let start = clips(|all| {
            let j = all.get_mut(&id).unwrap();
            j.last_release -= Duration::from_secs(2);
            j.last_release + Duration::from_millis(100)
        });
        words(id, "test", "one");
        assert_eq!(gathered(id, JOIN, Some(start)), Gather::Pending);
        assert_eq!(record("test", true, start, Instant::now()), (id, false));
        words(id, "test", "two");
        assert_eq!(gathered(id, Duration::ZERO, None), Gather::Ready("one two".into()));
        release(id, "test");
    }

    #[test]
    fn failed_joined_clip_releases_only_its_own_job() {
        let (first, _) = record("t-worker", true, Instant::now(), Instant::now());
        assert_eq!(record("t-worker", true, Instant::now(), Instant::now()), (first, false));
        assert_eq!(words(first, "t-worker", "one"), Some((first, true)));
        let (next, _) = record("t-worker", false, Instant::now(), Instant::now());
        assert_eq!(words(next, "t-worker", "two"), Some((next, true)));
        assert_eq!(gathered(first, Duration::ZERO, None), Gather::Pending);
        assert_eq!(empty(first, "t-worker"), None);
        assert_eq!(gathered(first, Duration::ZERO, None), Gather::Ready("one".into()));
        assert_eq!(release(next, "t-worker").as_deref(), Some("two"));
        release(first, "t-worker");
    }

    #[test]
    fn two_clips_in_flight_stay_two_and_a_cancel_names_its_own() {
        let (first, new) = record("t-two", true, Instant::now(), Instant::now());
        assert!(new);
        assert_eq!(record("t-two", true, Instant::now(), Instant::now()), (first, false), "a clip let go at once joins");
        clips(|jobs| jobs.get_mut(&first).unwrap().last_release -= Duration::from_millis(1600));
        let (second, new) = record("t-two", true, Instant::now(), Instant::now());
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
        let (id, _) = record("t-hear", true, Instant::now(), Instant::now());
        assert_eq!(record("t-hear", true, Instant::now(), Instant::now()), (id, false), "a second clip joins the first");
        assert_eq!(words(id, "t-hear", "open my"), Some((id, true)));
        release(id, "t-hear");
        assert_eq!(words(id, "t-hear", "bags"), None);
        // the next clip is a new job
        assert_ne!(record("t-hear", true, Instant::now(), Instant::now()).0, id);
    }

    #[test]
    fn gathering_waits_for_every_clip_then_seals() {
        let (id, _) = record("t-gather", true, Instant::now(), Instant::now());
        record("t-gather", true, Instant::now(), Instant::now());
        words(id, "t-gather", "one");
        assert_eq!(gathered(id, Duration::ZERO, None), Gather::Pending, "a clip is still out");
        words(id, "t-gather", "two");
        assert_eq!(gathered(id, Duration::ZERO, None), Gather::Ready("one two".to_string()));
        assert_eq!(release(id, "t-gather").as_deref(), Some("one two"));
    }

    #[test]
    fn a_clip_with_no_words_ends_its_job() {
        let (id, _) = record("t-empty", true, Instant::now(), Instant::now());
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
        let (id, _) = record("say", false, Instant::now(), Instant::now());
        assert_eq!(words(id, "say", "hello"), Some((id, true)));
        assert!(release(id, "say").is_none());
        let (next, _) = record("say", false, Instant::now(), Instant::now());
        release(next, "say");
        assert_eq!(words(next, "say", "too late"), None);
    }

    #[test]
    fn dictation_clips_never_join() {
        let (first, _) = record("t-dictate", false, Instant::now(), Instant::now());
        assert_eq!(words(first, "t-dictate", "hello"), Some((first, true)));
        let (second, new) = record("t-dictate", false, Instant::now(), Instant::now());
        assert!(new && second != first, "each dictation clip is its own job");
    }
}
