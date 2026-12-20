//! Compile the watcher's game-exit path independently of the companion's wire and stream modules.
#![cfg(windows)]

#[macro_use]
extern crate wc_tickets;

#[path = "../src/watcher/session.rs"]
mod session;

use serde_json::{Value, json};
use std::{env, fs, io, path::Path, process::Command};
use wow_companion_settings::{DATA_DIR, Settings, changes::OWNER, platform::Process};

#[test]
fn game_exit_uses_the_build_installed_during_play() -> io::Result<()> {
    let data = tempfile::tempdir()?;
    let addons = data.path().join("Interface/AddOns");
    let link = addons.join("WowCompanion_Link");
    let agent = addons.join("WowCompanion_Agent");
    fs::create_dir_all(link.join("Signals"))?;
    fs::create_dir_all(&agent)?;
    fs::write(agent.join(OWNER), "")?;
    fs::write(link.join(OWNER), "")?;
    fs::write(link.join("Build.lua"), "WowCompanion_Build = \"updated\"")?;
    let mut settings = Settings::default();
    settings.set("addons", addons.to_str().unwrap());
    fs::write(data.path().join("settings.toml"), settings.render())?;

    let companion = Path::new(env!("CARGO_BIN_EXE_wow-companion"));
    // Replace the target beside the build's own DLLs.
    let source = tempfile::Builder::new().suffix(".exe")
        .tempfile_in(companion.parent().unwrap())?.into_temp_path();
    fs::copy(env::current_exe()?, &source)?;
    let command = || {
        let mut cmd = Command::new(&source);
        cmd.env(DATA_DIR, data.path());
        cmd
    };
    let mut watcher = session::Session::new(command());
    let journal = data.path().join("stream.json");
    const OLD_VERSION: u8 = 10;
    fs::write(&journal, json!({"v": OLD_VERSION}).to_string())?;
    watcher.stopped()?;
    watcher.playing();

    fs::copy(companion, &source)?;
    let ready = command().arg("sim-stream").arg(data.path()).output()?;
    assert!(ready.status.success(), "{ready:?}");
    let version = serde_json::from_slice::<Value>(&ready.stdout)?["join"]["v"].as_u64().unwrap();
    assert!(version > u64::from(OLD_VERSION));
    let live = Process::find("Wow.exe");
    watcher.stopped()?;
    source.close()?;
    watcher.stopped()?;
    let state: Value = serde_json::from_slice(&fs::read(&journal)?)?;
    if live.is_some_and(|game| game.running()) {
        assert_eq!(state, json!({"v": OLD_VERSION}));
        assert!(!link.join("Stream").exists());
    } else {
        assert_eq!(state["v"], version);
        assert_eq!(state["mode"], "ready");
        assert_eq!(state["build"], "updated");
        assert_eq!(state["generation"], 1);
        assert!(link.join("Stream/00000001/Bank/00001.ttf").is_file());
        assert_eq!(fs::metadata(link.join("Signals/s-01.wav"))?.len(), 0);
    }
    Ok(())
}
