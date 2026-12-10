//! The game's combat log file, read by the watcher (`start`, src/watcher.rs): every `TICK`
//! while Wow.exe runs, and once more after it closes (its last lines), it runs `python -I tools/guard.py
//! tools/combatlog.py read`, which reads what the game wrote since the last read and keeps
//! each creature's health and spells (the tool holds the offsets and the store), so they
//! accumulate without anyone asking. Each run is the watcher's `tool`, waited for on this
//! thread alone; a failure goes to failures.log once until it changes (a layout the tool
//! does not know stops it at every tick).

use std::{thread, time::Duration};
use wow_companion_settings::platform;

const TICK: Duration = Duration::from_secs(300);

pub fn start() {
    thread::spawn(|| {
        let mut was = false;
        let mut said = String::new();
        loop {
            let game = platform::process_count("Wow.exe") > 0;
            if game || was {
                let failed = match wow_companion_settings::tool("combatlog.py", &["read"]).output() {
                    Ok(out) if out.status.success() => String::new(),
                    Ok(out) => format!("{}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr)),
                    Err(err) => format!("python: {err}"),
                };
                if failed != said {
                    for line in failed.lines() {
                        crate::logfile::failed(&format!("combat log: {line}"));
                    }
                    said = failed;
                }
            }
            was = game;
            thread::sleep(TICK);
        }
    });
}
