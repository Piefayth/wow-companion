//! Each reservation carries its policy and the writer's outstanding releases.
//! Only detached directories cross into the deletion thread.
use super::View;
use crate::{model::Policy, schedule::{MERGE_SLOT, slot_names}, store::Store};
use anyhow::Result;
use std::{io::ErrorKind, path::Path, thread::{self, JoinHandle}};
use wc_build_cache::{Checkout, Retired, Scope};

pub(super) struct Work {
    policy: Policy,
    released: Vec<String>,
    evict: Vec<String>,
}

impl Work {
    pub(super) fn prepare(view: View, mut released: Vec<String>, pressure: bool) -> Self {
        let policy = view.queue.policy;
        let mut evict = if pressure { slots(&policy) } else { Vec::new() };
        if !released.is_empty() || pressure {
            for state in view.states {
                if state.holds_slot() && let Some(slot) = &state.slot {
                    released.retain(|s| s != slot);
                }
                if let Some(job) = state.running {
                    released.retain(|s| s != &job.slot);
                    evict.retain(|s| s != &job.slot);
                }
            }
            if view.landing.is_some() {
                released.retain(|s| s != MERGE_SLOT);
                evict.retain(|s| s != MERGE_SLOT);
            }
        }
        Self { policy, released, evict }
    }

    fn checkout(&self, name: &str) -> Option<Checkout> {
        Checkout::linked(Path::new(&self.policy.repo), &Path::new(&self.policy.pool).join(name))
    }

    /// Startup only resumes deletions of previously detached builds.
    pub(super) fn recover(&self) -> Cleanup {
        let pending = slots(&self.policy).iter().filter_map(|slot| self.checkout(slot))
            .flat_map(|checkout| checkout.pending()).collect();
        Cleanup { pending, worker: None }
    }
}

fn slots(policy: &Policy) -> Vec<String> {
    let mut slots = slot_names(policy);
    slots.push(MERGE_SLOT.into());
    slots
}

pub(super) struct Cleanup {
    pending: Vec<Retired>,
    worker: Option<JoinHandle<()>>,
}

impl Cleanup {
    /// Measure the shortfall only after the preceding eviction has finished.
    pub(super) fn ready(&self) -> bool {
        self.worker.as_ref().is_none_or(JoinHandle::is_finished)
    }

    pub(super) fn run(&mut self, store: &Store, work: Work) -> Result<()> {
        // A pruned or unregistered checkout has nothing to retire. Only a busy lease needs a retry.
        let mut completed = Vec::new();
        for slot in &work.released {
            if let Some(c) = work.checkout(slot)
                && let Err(error) = c.release(Scope::Incremental, &mut self.pending)
            {
                if error.kind() == ErrorKind::WouldBlock {
                    continue;
                }
                eprintln!("[wc-orch] retiring incrementals for {slot}: {error}");
            }
            completed.push(slot);
        }
        if self.pending.is_empty() {
            for slot in &work.evict {
                if let Some(c) = work.checkout(slot)
                    && c.release(Scope::Debug, &mut self.pending).is_ok()
                    && !self.pending.is_empty()
                {
                    break;
                }
            }
        }
        if self.ready() && !self.pending.is_empty() {
            let batches = std::mem::take(&mut self.pending);
            self.worker = Some(thread::Builder::new().spawn(move || {
                for batch in batches {
                    if let Err((batch, error)) = batch.remove() {
                        eprintln!("[wc-orch] deleting {batch:?}: {error}. Will retry on restart.");
                    }
                }
            })?);
        }
        if !completed.is_empty() {
            store.locked(|writer| completed.into_iter().try_for_each(|slot| writer.acknowledge_release(slot)))?;
        }
        Ok(())
    }
}

impl Drop for Cleanup {
    fn drop(&mut self) {
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}
