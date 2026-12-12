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

use crate::{agent::{self, execution}, jobs::Sender, ledger::{self, Submission}, requests};

/// What every request is begun through: the AddOns folder and the conversations.
#[derive(Clone)]
pub(crate) struct Companion {
    pub(crate) addons: PathBuf,
    sessions: Arc<Mutex<HashMap<String, Arc<Mutex<agent::Session>>>>>,
    /// The main session's model and setup, copied while nothing holds it: it is
    /// held for a whole request, so locking it to make a conversation would leave
    /// the voice loop waiting until that request finishes. (A conversation's
    /// thinking model is its own: `Session::resumed_slot`.)
    base: Arc<(String, String)>,
}

impl Companion {
    pub(crate) fn new(addons: &Path, main: agent::Session) -> Companion {
        let base = Arc::new((main.model.clone(), main.setup.clone()));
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
        let (model, setup) = &*self.base;
        (fresh.model, fresh.setup) = (model.clone(), setup.clone());
        let fresh = Arc::new(Mutex::new(fresh));
        map.insert(slot.to_string(), Arc::clone(&fresh));
        fresh
    }

    /// Every conversation made so far.
    pub(crate) fn sessions(&self) -> Vec<(String, Arc<Mutex<agent::Session>>)> {
        let map = self.sessions.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        map.iter().map(|(slot, session)| (slot.clone(), Arc::clone(session))).collect()
    }

    /// A receipt names the committed job even if the worker cannot start.
    pub(crate) fn submit(&self, key: Submission, slot: &str, from: Sender, text: &str) -> std::io::Result<u64> {
        let job = ledger::submit(key, slot, from, text)?;
        if let Err(err) = self.begin(slot) {
            crate::logfile::failed(&format!("request {job} stays queued for recovery: {err}"));
        }
        Ok(job)
    }

    pub(crate) fn begin(&self, slot: &str) -> std::io::Result<()> {
        let (session, addons) = (self.session(slot), self.addons.clone());
        thread::Builder::new().name(format!("requests [{slot}]")).spawn(move || {
            let mut held = session.lock().unwrap_or_else(|p| p.into_inner());
            if let Err(err) = execution::begin(&addons, &mut held, |line, fresh| requests::deliver(&addons, line, fresh)) {
                crate::logfile::failed(&format!("request in [{}] could not proceed: {err}", held.slot));
            }
        })?;
        Ok(())
    }
}
