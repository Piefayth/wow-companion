//! Compile the watcher's launch and game-exit path independently of the companion's wire and stream modules.
#![cfg(windows)]

#[macro_use]
extern crate wc_tickets;

#[path = "../src/restart/build.rs"]
mod restart;
#[path = "../src/watcher/session.rs"]
mod session;

use serde_json::{Value, json};
use std::{env, fs, io, path::Path, process::Command};
use wow_companion_settings::{DATA_DIR, Settings, changes::OWNER};

const COMPANION: &str = env!("CARGO_BIN_EXE_wow-companion");

#[test]
fn game_exit_uses_the_build_installed_during_play() -> io::Result<()> {
    let data = tempfile::tempdir()?;
    let addons = data.path().join("Interface/AddOns");
    let link = addons.join("WowCompanion_Link");
    let agent = addons.join("WowCompanion_Agent");
    fs::File::create(data.path().join("Wow.exe"))?;
    fs::create_dir_all(link.join("Signals"))?;
    fs::create_dir_all(&agent)?;
    fs::write(agent.join(OWNER), "")?;
    fs::write(link.join(OWNER), "")?;
    fs::write(link.join("Build.lua"), "WowCompanion_Build = \"updated\"")?;
    let mut settings = Settings::default();
    settings.set("addons", addons.to_str().unwrap());
    fs::write(data.path().join("settings.toml"), settings.render())?;

    let journal = data.path().join("stream.json");
    const OLD_VERSION: u8 = 10;
    fs::write(&journal, json!({"v": OLD_VERSION}).to_string())?;

    let ready = Command::new(COMPANION).env(DATA_DIR, data.path())
        .arg("sim-stream").arg(data.path()).output()?;
    assert!(ready.status.success(), "{ready:?}");
    let version = serde_json::from_slice::<Value>(&ready.stdout)?["join"]["v"].as_u64().unwrap();
    assert!(version > u64::from(OLD_VERSION));

    // The watcher's executable copies and the companion's journal share this private data home.
    let output = Command::new(env::current_exe()?).env(DATA_DIR, data.path()).current_dir(data.path())
        .args(["--exact", "play", "--ignored", "--nocapture"]).output()?;
    assert!(output.status.success(), "{output:?}");
    let state: Value = serde_json::from_slice(&fs::read(&journal)?)?;
    assert_eq!(state["v"], version);
    assert_eq!(state["mode"], "ready");
    assert_eq!(state["build"], "updated");
    assert_eq!(state["generation"], 1);
    assert!(link.join("Stream/00000001/Bank/00001.ttf").is_file());
    assert_eq!(fs::metadata(link.join("Signals/s-01.wav"))?.len(), 0);
    Ok(())
}

#[test]
fn a_start_answers_the_requests_made_before_it() -> io::Result<()> {
    let data = tempfile::tempdir()?;
    let request = data.path().join("restart.request");
    let bin = data.path().join("bin");
    let asked = Command::new(COMPANION).env(DATA_DIR, data.path()).arg("restart").output()?;
    assert!(asked.status.success(), "{asked:?}");
    assert!(String::from_utf8_lossy(&asked.stdout).contains("no companion is running"), "{asked:?}");
    assert!(request.is_file(), "a companion still starting claims it");
    let output = Command::new(env::current_exe()?).env(DATA_DIR, data.path()).current_dir(data.path())
        .args(["--exact", "launch", "--ignored", "--nocapture"]).output()?;
    assert!(output.status.success(), "{output:?}");
    let copy = fs::read_dir(bin)?.next().unwrap()?.path();
    assert_eq!(fs::read_to_string(copy.join("answered.request"))?, fs::read_to_string(&request)?, "the copy is the newest build already");
    Ok(())
}

#[test]
#[ignore = "spawned with an isolated data home by a_start_answers_the_requests_made_before_it"]
fn launch() -> io::Result<()> {
    assert_eq!(wow_companion_settings::resolve_dir()?.canonicalize()?, env::current_dir()?.canonicalize()?);
    let status = session::Session::new(Path::new(COMPANION)).start(|command| command.arg(session::GAME_EXIT))?.wait()?;
    assert!(status.success(), "{status}");
    Ok(())
}

#[test]
#[ignore = "spawned with an isolated data home by game_exit_uses_the_build_installed_during_play"]
fn play() -> io::Result<()> {
    assert_eq!(wow_companion_settings::resolve_dir()?.canonicalize()?, env::current_dir()?.canonicalize()?);
    let source = tempfile::Builder::new().suffix(".exe")
        .tempfile_in(Path::new(COMPANION).parent().unwrap())?.into_temp_path();
    let mut watcher = session::Session::new(&source);
    fs::copy(COMPANION, &source)?;
    watcher.stopped()?;
    fs::remove_file(&source)?;
    watcher.stopped()?;
    watcher.playing();
    assert!(watcher.stopped().is_err(), "another session needs the build again");
    Ok(())
}
