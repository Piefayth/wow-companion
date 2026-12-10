//! Blizzard's auction data, fetched by the watcher (`start`, src/watcher.rs), game open
//! or not (docs/proposals/auction-api.md): every `TICK` it runs `python -I tools/guard.py
//! tools/auctions.py tick`, which fetches whatever is due, derives what left and writes
//! the tooltip's Sales.lua; the tool holds the schedule, the store and Blizzard's 30
//! days. Nothing runs without a whole client in `%LOCALAPPDATA%\wow-companion\blizzard.toml`
//! (crates/settings' `blizzard`, the setup window's Auction data). Each run is the
//! watcher's `tool` (hidden, below normal priority), every 5 minutes until `stop` or the
//! icon's Quit, waited for on this thread alone; a failed one goes to failures.log
//! (`logfile::failed`; the watcher has no console), its fetches are in the tool's logs.
//! Doctor says how long since each house was fetched (`last`, `auctions.py last`).

use std::{process::Command, thread, time::Duration};

const TICK: Duration = Duration::from_secs(300);

pub fn start() {
    thread::spawn(|| loop {
        if wow_companion_settings::blizzard::is_set() {
            match python(&["tick"]).output() {
                Ok(out) if out.status.success() => wake(&out.stdout),
                Ok(out) => {
                    wake(&out.stdout);
                    for line in String::from_utf8_lossy(&out.stdout).lines().chain(String::from_utf8_lossy(&out.stderr).lines()) {
                        crate::logfile::failed(&format!("auctions: {line}"));
                    }
                }
                Err(err) => crate::logfile::failed(&format!("auctions: python: {err}")),
            }
        }
        thread::sleep(TICK);
    });
}

/// A new snapshot of the house of the faction played (the tick's `WAKE <id>` lines)
/// wakes the `scan_watch` conversation as a scan kept in the game does, only while the
/// game runs (the player, 2026-12-02: L2 woken at every new Horde scan while logged in).
fn wake(stdout: &[u8]) {
    let ids: Vec<String> = String::from_utf8_lossy(stdout)
        .lines()
        .filter_map(|line| line.strip_prefix("WAKE ").map(|id| format!("{id} (Blizzard's snapshot)")))
        .collect();
    if !ids.is_empty() && crate::game::running() {
        crate::market::tell_watcher(&ids);
    }
}

/// When each house was last fetched (`auctions.py last`), for doctor.
pub fn last() -> String {
    match python(&["last"]).output() {
        Ok(out) => String::from_utf8_lossy(&out.stdout).trim().to_string(),
        Err(err) => format!("python: {err}"),
    }
}

fn python(args: &[&str]) -> Command {
    wow_companion_settings::tool("auctions.py", args)
}
