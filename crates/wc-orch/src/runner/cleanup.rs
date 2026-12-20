//! The runner consumes releases before launching the next jobs. Only detached
//! directories cross into the deletion thread.
use super::View;
use crate::schedule::{MERGE_SLOT, slot_names};
use std::{collections::BTreeSet, path::PathBuf, thread::{self, JoinHandle}};
use wc_build_cache::{Checkout, Retired, Scope};

#[derive(Default)]
pub(super) struct Cleanup {
    repo: PathBuf,
    pool: PathBuf,
    released: BTreeSet<String>,
    recover: Vec<String>,
    evict: Vec<String>,
    pending: Vec<Retired>,
    worker: Option<JoinHandle<Vec<Retired>>>,
}

impl Cleanup {
    /// Measure the shortfall only after the preceding eviction has finished.
    pub(super) fn ready(&self) -> bool {
        self.worker.as_ref().is_none_or(JoinHandle::is_finished)
    }

    /// Only store state here. Startup and a low-space hold are the only reasons
    /// to look beyond the slots handed back by the writer.
    pub(super) fn prepare(&mut self, view: &View, releases: Vec<String>, pressure: bool) {
        let policy = &view.queue.policy;
        if self.pool != PathBuf::from(&policy.pool) || self.repo != PathBuf::from(&policy.repo) {
            self.pool = policy.pool.clone().into();
            self.repo = policy.repo.clone().into();
            self.recover = slots(view);
            self.released = self.recover.iter().cloned().collect();
        }
        self.released.extend(releases);
        if pressure {
            self.evict = slots(view);
        }
        if self.released.is_empty() && self.evict.is_empty() {
            return;
        }
        for state in &view.states {
            if state.holds_slot() && let Some(slot) = &state.slot {
                self.released.remove(slot);
            }
            if let Some(job) = &state.running {
                self.released.remove(&job.slot);
                self.evict.retain(|slot| slot != &job.slot);
            }
        }
        if view.landing.is_some() {
            self.released.remove(MERGE_SLOT);
            self.evict.retain(|slot| slot != MERGE_SLOT);
        }
    }

    pub(super) fn run(&mut self) {
        let checkout = |name: &str| Checkout::linked(&self.repo, &self.pool.join(name));
        for slot in self.recover.drain(..) {
            if let Some(c) = checkout(&slot) {
                self.pending.extend(c.pending());
            }
        }
        self.released.retain(|slot| {
            let Some(c) = checkout(slot) else { return false };
            c.release(Scope::Incremental, &mut self.pending).is_err()
        });
        if self.pending.is_empty() {
            for slot in self.evict.drain(..) {
                if let Some(c) = checkout(&slot)
                    && c.release(Scope::Debug, &mut self.pending).is_ok()
                    && !self.pending.is_empty()
                {
                    break;
                }
            }
        }
        self.evict.clear();
        if !self.ready() {
            return;
        }
        if let Some(worker) = self.worker.take() {
            self.pending.extend(worker.join().unwrap_or_default());
        }
        if !self.pending.is_empty() {
            let work = std::mem::take(&mut self.pending);
            self.worker = thread::Builder::new().spawn(move || {
                work.into_iter().filter_map(|batch| batch.remove().err()).collect()
            }).ok();
        }
    }
}

fn slots(view: &View) -> Vec<String> {
    let mut slots = slot_names(&view.queue.policy);
    slots.push(MERGE_SLOT.into());
    slots
}

impl Drop for Cleanup {
    fn drop(&mut self) {
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}
