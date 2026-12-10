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
    load().get("token").map(str::trim).filter(|s| !s.is_empty()).map(str::to_string)
}

pub fn url() -> String {
    load().get("url").map(str::trim).filter(|s| !s.is_empty()).unwrap_or(DEFAULT_URL).to_string()
}

pub fn save(token: &str) -> io::Result<PathBuf> {
    let path = path().ok_or_else(|| io::Error::other("LOCALAPPDATA is not set"))?;
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir)?;
    }
    let mut s = load();
    s.set("token", token.trim());
    let mut out = String::from("# Harvest data sharing, this PC only (the setup window writes this)\n");
    if let Some(tok) = s.get("token").filter(|v| !v.is_empty()) {
        out.push_str(&format!("token = \"{tok}\"\n"));
    }
    if let Some(url) = s.get("url").filter(|v| !v.is_empty()) {
        out.push_str(&format!("url = \"{url}\"\n"));
    }
    fs::write(&path, out)?;
    Ok(path)
}
