//! A player's own extensions: programs that run beside the companion for as long as the
//! watcher does, kept in `player/extensions/<name>/` (the player's private data, never
//! released). Each folder with a `main.py` is started through the Python job launcher from that
//! folder, hidden and below normal priority, with `WOW_COMPANION_PARENT` set to the
//! watcher's pid: an extension exits by itself when that process is gone (a Quit, a
//! watcher restart). One that exits is started again, at most once a minute.
//! Empty or missing folder: nothing runs.

use std::{fs, path::{Path, PathBuf}, thread, time::{Duration, Instant}};

pub(crate) const PARENT: &str = "WOW_COMPANION_PARENT";

fn found(last_err: &mut String) -> Vec<PathBuf> {
    let folder = match crate::data::dir() {
        Ok(dir) => {
            last_err.clear();
            dir.join("extensions")
        }
        Err(err) => {
            let msg = err.to_string();
            if *last_err != msg {
                crate::logfile::failed(&format!("extensions: {msg}"));
                *last_err = msg;
            }
            return Vec::new();
        }
    };
    let Ok(entries) = fs::read_dir(folder) else { return Vec::new() };
    let mut out: Vec<PathBuf> = entries
        .flatten()
        .map(|entry| entry.path())
        .filter(|path| path.join("main.py").is_file())
        .collect();
    out.sort();
    out
}

fn spawn(dir: &Path) -> Option<std::process::Child> {
    let mut command = std::process::Command::new("pythonw");
    command.arg(wow_companion_settings::home().join("tools/guard.py")).arg(dir.join("main.py")).current_dir(dir).env(PARENT, std::process::id().to_string());
    wow_companion_settings::platform::background(&mut command);
    match command.spawn() {
        Ok(child) => Some(child),
        Err(err) => {
            crate::logfile::failed(&format!("extension {}: could not start ({err})", dir.display()));
            None
        }
    }
}

/// Starts every extension found and keeps them running, on a thread of its own.
pub(crate) fn start() {
    thread::spawn(|| {
        let mut running: Vec<(PathBuf, Option<std::process::Child>, Option<Instant>)> = Vec::new();
        let mut last_err = String::new();
        loop {
            for dir in found(&mut last_err) {
                if !running.iter().any(|(known, _, _)| *known == dir) {
                    running.push((dir, None, None));
                }
            }
            for (dir, child, started) in running.iter_mut() {
                let alive = match child {
                    Some(c) => matches!(c.try_wait(), Ok(None)),
                    None => false,
                };
                if alive || !dir.join("main.py").is_file() {
                    continue;
                }
                if started.is_some_and(|at| at.elapsed() < Duration::from_secs(60)) {
                    continue;
                }
                *child = spawn(dir);
                *started = Some(Instant::now());
            }
            thread::sleep(Duration::from_secs(5));
        }
    });
}
