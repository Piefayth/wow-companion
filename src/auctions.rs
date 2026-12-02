//! Blizzard's auction data, fetched by the watcher (`start`, src/watcher.rs), game open
//! or not (docs/proposals/auction-api.md): every `TICK` it runs `python -I
//! tools/auctions.py tick`, which fetches whatever is due, derives what left and writes
//! the tooltip's Sales.lua; the tool holds the schedule, the store and Blizzard's 30
//! days. Nothing runs without a whole client in `%LOCALAPPDATA%\wow-companion\blizzard.toml`
//! (crates/settings' `blizzard`, the setup window's Auction data). Each run is a hidden
//! process below normal priority, waited for on this thread alone; a failed one is noted
//! in crash.log (the watcher has no console), its fetches are in the tool's logs.

use std::{process::Command, thread, time::Duration};

const TICK: Duration = Duration::from_secs(300);

pub fn start() {
    thread::spawn(|| loop {
        if wow_companion_settings::blizzard::is_set() {
            let mut tick = python(&["tick"]);
            match tick.output() {
                Ok(out) if out.status.success() => {}
                Ok(out) => {
                    for line in String::from_utf8_lossy(&out.stdout).lines().chain(String::from_utf8_lossy(&out.stderr).lines()) {
                        crate::crash::note(&format!("auctions: {line}"));
                    }
                }
                Err(err) => crate::crash::note(&format!("auctions: python: {err}")),
            }
        }
        thread::sleep(TICK);
    });
}

/// When each house was last fetched (`auctions.py last`), for doctor.
pub fn last() -> String {
    match python(&["last"]).output() {
        Ok(out) => String::from_utf8_lossy(&out.stdout).trim().to_string(),
        Err(err) => format!("python: {err}"),
    }
}

fn python(args: &[&str]) -> Command {
    let mut command = Command::new("python");
    command.args(["-I", "tools/auctions.py"]).args(args).current_dir(crate::home());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        // CREATE_NO_WINDOW | BELOW_NORMAL_PRIORITY_CLASS: the game keeps the CPU
        command.creation_flags(0x0800_0000 | 0x0000_4000);
    }
    command
}
