//! Work the watcher repeats in its own process. `every` runs each pass inside one
//! gate and `pause` closes it, so a watcher that hands over to a new build
//! (src/watcher.rs) leaves no pass half done and begins none beside its successor's.

use std::{sync::{RwLock, RwLockWriteGuard}, thread, time::Duration};

static GATE: RwLock<()> = RwLock::new(());

/// Run `pass` now and again `interval` after each time it ends, on a thread of its own.
pub(crate) fn every(interval: Duration, mut pass: impl FnMut() + Send + 'static) {
    thread::spawn(move || loop {
        {
            let _open = GATE.read().unwrap_or_else(|poisoned| poisoned.into_inner());
            pass();
        }
        thread::sleep(interval);
    });
}

/// While held, no pass begins. None while one runs.
pub(crate) fn pause() -> Option<RwLockWriteGuard<'static, ()>> {
    GATE.try_write().ok()
}
