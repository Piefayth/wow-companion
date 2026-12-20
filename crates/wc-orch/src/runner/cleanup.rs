//! The locked schedule authorizes renames only until this tick starts its jobs.
//! Only paths already detached from Cargo can cross into the background worker.
use crate::{model::Policy, os::Hold, schedule::{self, Pool}};
use std::{path::Path, thread::{self, JoinHandle}};
use wc_build_cache::{Checkout, Scope};

#[derive(Default)]
pub(super) struct Cleanup {
    worker: Option<JoinHandle<()>>,
}

impl Drop for Cleanup {
    fn drop(&mut self) {
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}

impl Cleanup {
    pub(super) fn release(&mut self, policy: &Policy, slots: Pool, pressure: bool, probe: impl Fn(&Path) -> Option<Hold>) {
        let pool = Path::new(&policy.pool);
        let checkouts = Checkout::pool(Path::new(&policy.repo), pool, schedule::pool_slot);
        let busy = self.worker.as_ref().is_some_and(|w| !w.is_finished());
        let mut retired = Vec::new();
        let mut fresh = false;
        for (name, checkout) in &checkouts {
            if !busy {
                retired.extend(checkout.pending());
            }
            if slots.released(name) {
                let batches = checkout.release(Scope::Incremental);
                fresh |= !batches.is_empty();
                retired.extend(batches);
            }
        }
        // New batches stay discoverable on disk until the worker can take them.
        if busy {
            return;
        }
        // Drain startup leftovers first. A failed deletion must not strand other candidates.
        if pressure && !fresh && (retired.is_empty() || self.worker.is_some())
            && matches!(probe(pool), Some(Hold::Pool(_)))
        {
            for (name, checkout) in &checkouts {
                if slots.idle(name) {
                    let batch = checkout.release(Scope::Debug);
                    if !batch.is_empty() {
                        retired.extend(batch);
                        break;
                    }
                }
            }
        }
        if !retired.is_empty() {
            self.worker = thread::Builder::new().spawn(move || {
                for batch in retired {
                    if let Err(e) = batch.remove() {
                        eprintln!("[wc-orch] retiring build: {e}");
                    }
                }
            }).ok();
        }
    }
}
