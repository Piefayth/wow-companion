//! Blizzard's auction data, fetched while the companion runs (docs/proposals/auction-api.md):
//! every `TICK` it runs `python -I tools/auctions.py tick`, which fetches whatever is due
//! and derives what left; the tool holds the schedule, the store and Blizzard's 30 days.
//! Nothing runs without a client in `%LOCALAPPDATA%\wow-companion\blizzard.toml`. Each run is
//! a hidden process below normal priority, waited for on this thread alone.

use std::{path::PathBuf, process::Command, thread, time::Duration};

const TICK: Duration = Duration::from_secs(300);

pub fn start() {
    thread::spawn(|| loop {
        let client = std::env::var_os("LOCALAPPDATA")
            .map(|base| PathBuf::from(base).join("wow-companion").join("blizzard.toml"))
            .is_some_and(|path| path.exists());
        if client {
            let mut tick = Command::new("python");
            tick.args(["-I", "tools/auctions.py", "tick"]).current_dir(crate::home());
            #[cfg(windows)]
            {
                use std::os::windows::process::CommandExt;
                // CREATE_NO_WINDOW | BELOW_NORMAL_PRIORITY_CLASS: the game keeps the CPU
                tick.creation_flags(0x0800_0000 | 0x0000_4000);
            }
            match tick.output() {
                Ok(out) => {
                    for line in String::from_utf8_lossy(&out.stdout).lines().chain(String::from_utf8_lossy(&out.stderr).lines()) {
                        println!("  auctions: {line}");
                    }
                }
                Err(err) => eprintln!("  auctions: python: {err}"),
            }
        }
        thread::sleep(TICK);
    });
}
