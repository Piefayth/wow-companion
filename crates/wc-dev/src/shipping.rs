//! Files inspected by the release text check.
use anyhow::{Result, ensure};
use std::{path::Path, process::Command};

pub fn files(root: &Path) -> Result<Vec<String>> {
    let result = Command::new("powershell")
        .current_dir(root)
        .args(["-NoProfile", "-Command",
            "$ErrorActionPreference='Stop'; . ./packaging/shipped.ps1; (Get-ShippedFiles $PWD).From"])
        .output()?;
    ensure!(result.status.success(), "{result:?}");
    let files = String::from_utf8(result.stdout)?;
    ensure!(!files.is_empty(), "empty shipped file list");
    // Client item names and recorded quest text are the game's own words.
    Ok(files.lines().filter(|&path| path != "addon/WowCompanion_Items/Data.lua"
        && !path.starts_with("addon/Compendium_EGLink/Data_questText_")).map(String::from).collect())
}
