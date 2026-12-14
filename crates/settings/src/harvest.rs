//! Harvest data sharing: `%LOCALAPPDATA%\wow-companion\harvest.toml`, written by the
//! setup window and read by `tools/harvest_upload.py` (triggered by `src/harvest.rs`
//! when new chunks land). This PC only: the token is never logged or shown.

use std::{fs, io, path::PathBuf};

use crate::Settings;

pub const DEFAULT_URL: &str = "https://harvest.piefayth.dev";

pub fn path() -> Option<PathBuf> {
    Some(Settings::path()?.with_file_name("harvest.toml"))
}

pub fn load() -> Settings {
    path()
        .and_then(|path| fs::read_to_string(path).ok())
        .and_then(|text| Settings::parse(&text).ok())
        .unwrap_or_default()
}

pub fn token() -> Option<String> {
    let config = load();
    config.get("install")?;
    config.get("token").map(str::to_string)
}

pub fn url() -> String {
    load().get("url").map(str::trim).filter(|s| !s.is_empty()).unwrap_or(DEFAULT_URL).to_string()
}

/// Pending closed chunks and their uncompressed size by Harvest install ID.
pub fn pending() -> io::Result<Vec<(String, usize, u64)>> {
    let store = crate::made_dir()?.join("harvest");
    if !store.try_exists()? { return Ok(Vec::new()) }
    let ledger = store.join("uploaded.txt");
    let text = if ledger.try_exists()? { fs::read_to_string(ledger)? } else { String::new() };
    let done: std::collections::HashSet<_> = text.lines().collect();
    let mut installs = Vec::new();
    for entry in fs::read_dir(store)? {
        let entry = entry?;
        let id = entry.file_name().to_string_lossy().into_owned();
        if !entry.file_type()?.is_dir() || !id.bytes().all(|b| b.is_ascii_alphanumeric()) { continue }
        let (mut count, mut size) = (0, 0);
        for chunk in fs::read_dir(entry.path())? {
            let chunk = chunk?;
            let name = chunk.file_name().to_string_lossy().into_owned();
            let Some(n) = name.strip_suffix(".txt").filter(|n| n.parse::<u64>().is_ok()) else { continue };
            if chunk.file_type()?.is_file() && !done.contains(format!("{id}/{n}").as_str()) {
                count += 1;
                size += chunk.metadata()?.len();
            }
        }
        installs.push((id, count, size));
    }
    installs.sort();
    Ok(installs)
}

pub fn save(token: &str, install: &str, destination: &str) -> io::Result<Settings> {
    Settings::update_at(&crate::made_dir()?.join("harvest.toml"), |file| {
        let enabled = !token.trim().is_empty();
        if enabled && (install.is_empty() || !install.bytes().all(|b| b.is_ascii_alphanumeric())
            || file.get("url").unwrap_or(DEFAULT_URL).trim() != destination) {
            return Err(io::Error::other("Review the sharing destination and choose an install."));
        }
        file.set("token", token.trim());
        file.set("install", if enabled { install } else { "" });
        Ok(())
    })
}
