//! The PC half of WoW Companion: its commands are src/commands.rs, and `run`, the
//! companion itself, is src/run.rs.

mod agent;
mod commands;
mod companion;
mod conversation;
mod bells;
mod doctor;
mod heartbeat;
mod usage;
mod modules;
mod data;
mod cells;
mod channel;
mod game;
mod requests;
mod typed;
mod context;
mod restart;
mod install;
mod jobs;
mod ledger;
mod compendium;
mod mcp;
mod inbox;
mod message;
mod savedvars;
mod session;
mod stream;
mod audit;
mod strip;
mod dev_load;
#[cfg(windows)]
mod duplication;
#[cfg(windows)]
mod composited;
#[cfg(windows)]
mod video;
mod crash;
mod lifecycle;
mod logfile;
mod takeover;
mod tray;
mod turn;
mod watcher;
mod backups;
mod market;
mod harvest;
mod auctions;
mod combatlog;
mod extensions;
mod settings_page;
mod run;
mod runs;
mod hook;
mod voice_events;

use std::env;

use wow_companion_settings::Settings;

// Win32 ERROR_SHARING_VIOLATION and ERROR_LOCK_VIOLATION are temporary
// file conflicts. PermissionDenied alone can also be a permanent ACL.
fn transient(error: &std::io::Error) -> bool {
    use std::io::ErrorKind::{Interrupted, TimedOut, WouldBlock};
    matches!(error.kind(), Interrupted | TimedOut | WouldBlock)
        || cfg!(windows) && matches!(error.raw_os_error(), Some(32 | 33))
}

// set on a build started by another to honour `engine`, so it does not hand off again
const ENGINE_CHOSEN: &str = "WOW_COMPANION_ENGINE";

fn main() {
    // Refuse descendants of settings::tool before selecting or starting another engine.
    if let Some(script) = env::var_os(wow_companion_settings::TOOL) {
        eprintln!("error: tools/{} was run by our Rust and cannot run wow-companion in turn (Rust -> Python -> Rust)", script.to_string_lossy());
        crate::logfile::exit(1);
    }
    // A release ships a CPU build beside the GPU one. Settings `engine = "cpu"`
    // (the setup window's self-test picks it when the GPU build cannot run on
    // this machine) hands every command to that one.
    if Settings::load().get("engine") == Some("cpu") && env::var_os(ENGINE_CHOSEN).is_none() {
        let cpu = env::current_exe().ok().map(|exe| exe.with_file_name("wow-companion-cpu.exe")).filter(|cpu| cpu.exists());
        if let Some(cpu) = cpu {
            let status = std::process::Command::new(cpu).args(env::args().skip(1)).env(ENGINE_CHOSEN, "cpu").status();
            crate::logfile::exit(status.ok().and_then(|status| status.code()).unwrap_or(1));
        }
    }
    if let Err(err) = wow_companion_settings::find_home() {
        eprintln!("error: {err}");
        crate::logfile::exit(1);
    }
    let args: Vec<String> = env::args().skip(1).collect();
    let Some(result) = commands::dispatch(&args) else {
        eprintln!("{}", commands::usage());
        crate::logfile::exit(2);
    };
    if let Err(err) = result {
        eprintln!("error: {err}");
        crate::logfile::exit(1);
    }
}
