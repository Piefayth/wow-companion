//! The `Companion` every request is begun through: its AddOns folder and its
//! conversations' sessions, one per slot ("" the main one), each made on first use. Different slots run side by side; a
//! request waits for its own conversation (shown as queued) and runs on a thread of its
//! own, never the voice loop's.

use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
    thread,
};

use wow_companion_voice as voice;

use crate::{
    agent, channel,
    jobs::{self, Sender},
    lifecycle::{leaving, InFlight, Waiting},
    message::{Line, Out, State},
    requests::{ask, look_after_reload, run_queued, stop_looking, tell_failure},
    runs,
};

/// What every request is begun through: the AddOns folder and the conversations.
#[derive(Clone)]
pub(crate) struct Companion {
    pub(crate) addons: PathBuf,
    sessions: Arc<Mutex<HashMap<String, Arc<Mutex<agent::Session>>>>>,
    /// The main session's model, thinking model and setup, copied while nothing
    /// holds it: it is held for a whole request, so locking it to make a
    /// conversation would leave the voice loop waiting until that request finishes.
    base: Arc<(String, String, String)>,
}

impl Companion {
    pub(crate) fn new(addons: &Path, main: agent::Session) -> Companion {
        let base = Arc::new((main.model.clone(), main.thinking.clone(), main.setup.clone()));
        let sessions = HashMap::from([(String::new(), Arc::new(Mutex::new(main)))]);
        Companion { addons: addons.to_path_buf(), sessions: Arc::new(Mutex::new(sessions)), base }
    }

    /// The conversation `slot`'s session, made on first use.
    pub(crate) fn session(&self, slot: &str) -> Arc<Mutex<agent::Session>> {
        let mut map = self.sessions.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        if let Some(found) = map.get(slot) {
            return Arc::clone(found);
        }
        let mut fresh = agent::Session::resumed_slot(slot);
        let (model, thinking, setup) = &*self.base;
        (fresh.model, fresh.thinking, fresh.setup) = (model.clone(), thinking.clone(), setup.clone());
        let fresh = Arc::new(Mutex::new(fresh));
        map.insert(slot.to_string(), Arc::clone(&fresh));
        fresh
    }

    /// Every conversation made so far.
    pub(crate) fn sessions(&self) -> Vec<(String, Arc<Mutex<agent::Session>>)> {
        let map = self.sessions.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        map.iter().map(|(slot, session)| (slot.clone(), Arc::clone(session))).collect()
    }

    /// A typed request (the Chat tab's box, a compaction, a `tell`): a job in its
    /// conversation, run as a heard clip's words are.
    pub(crate) fn typed(&self, slot: &str, from: Sender, text: String) {
        println!("typed ({}, {}): {text}", from.name(), voice::Slot::named(slot));
        let job = jobs::create(slot, from, &text, State::Queued);
        self.begin(slot, from, text, job, false);
    }

    /// Job `job`'s request on a thread of its own, counted in flight from now.
    /// `requeued`: one a companion left waiting in a queue, already shown, put back
    /// by the one that took over.
    pub(crate) fn begin(&self, slot: &str, from: Sender, text: String, job: u64, requeued: bool) {
        let (companion, slot, in_flight) = (self.clone(), slot.to_string(), InFlight::start());
        thread::spawn(move || {
            let _in_flight = in_flight;
            companion.request(&slot, from, text, job, requeued);
        });
    }

    /// A request to the agent in conversation `slot`, as its job `job`, on the
    /// request's own thread: shown as waiting while one runs in the same
    /// conversation, its reply sent, a failure said. `from`: who said it.
    pub(crate) fn request(&self, slot: &str, from: Sender, text: String, job: u64, requeued: bool) {
        let addons = &self.addons;
        let session = self.session(slot);
        // only the main conversation looks; a new request there supersedes a look
        // still waiting for its reload
        if slot.is_empty() {
            stop_looking();
        }
        // Waiting means this conversation's lock is held (a request in another runs
        // beside it). Shown at once, as queued on its own line; the first to get the
        // conversation takes every queued one (jobs::take_queued).
        // Its words are kept on disk while it waits (src/runs.rs), so a companion
        // that takes over queues it again; a requeued one goes through the queue
        // even when the conversation is free, since its line already shows it.
        let (mut held, queued) = match session.try_lock() {
            Ok(guard) => (guard, requeued),
            Err(std::sync::TryLockError::Poisoned(poisoned)) => (poisoned.into_inner(), requeued),
            Err(std::sync::TryLockError::WouldBlock) => {
                if !requeued {
                    runs::queue(job, slot, from, &text);
                    let line = Line::new(slot, "you", &from.shown(&text)).queued().job(job, jobs::state(job).unwrap_or(State::Queued));
                    let _ = channel::deliver(Out::Line(line));
                }
                let _waiting = Waiting::start();
                let guard = session.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
                // this copy is leaving: the one taking over queues it again
                if leaving() {
                    return;
                }
                (guard, true)
            }
        };
        // a compaction runs alone, so messages Send now interrupted are answered first
        if text == jobs::COMPACT {
            while let Some(all) = jobs::first_interrupted(slot).and_then(|first| Some((first, run_queued(addons, slot, first)?))) {
                answer(addons, &mut held, slot, &all.1, None, all.0);
                if leaving() {
                    return;
                }
            }
        }
        if queued {
            match run_queued(addons, slot, job) {
                Some(all) => answer(addons, &mut held, slot, &all, None, job),
                // another waiting request already took this one, or it was cancelled
                None => runs::finished(job),
            }
        } else {
            answer(addons, &mut held, slot, &from.said(&text), Some(&from.shown(&text)), job);
        }
    }
}

/// `said`: the request as the agent is given it; `line`: its line for the
/// window, unless a queued one already shows it.
fn answer(addons: &Path, session: &mut agent::Session, slot: &str, said: &str, line: Option<&str>, job: u64) {
    match ask(addons, session, said, line, job) {
        Ok(true) if slot.is_empty() => look_after_reload(),
        Ok(_) => {}
        Err(err) => {
            eprintln!("  not delivered: {err}");
            tell_failure(addons, slot, &err);
        }
    }
}
