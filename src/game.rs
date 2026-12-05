//! The game: whether it runs (its process, the clients open) and when it last wrote a file.

use std::{fs, path::Path, sync::Mutex, time::UNIX_EPOCH};

use wow_companion_settings::platform::Process;

/// The game, held while it runs: asking the held process costs microseconds,
/// where finding it walks every process (about 50 ms), so the walk happens only
/// when no game is held or it has exited.
static GAME: Mutex<Option<Process>> = Mutex::new(None);

/// When the running game started, or None when it does not run.
pub(crate) fn started() -> Option<u64> {
    let mut held = GAME.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    if !held.as_ref().is_some_and(Process::running) {
        *held = Process::find("Wow.exe");
    }
    held.as_ref().map(Process::started)
}

pub(crate) fn running() -> bool {
    started().is_some()
}

/// How many game clients are open (multiboxing: each reads every message).
pub(crate) fn clients() -> usize {
    wow_companion_settings::platform::windowed_count("Wow.exe")
}

pub(crate) fn modified_millis(path: &Path) -> Option<u128> {
    fs::metadata(path)
        .and_then(|meta| meta.modified())
        .ok()?
        .duration_since(UNIX_EPOCH)
        .ok()
        .map(|since| since.as_millis())
}

