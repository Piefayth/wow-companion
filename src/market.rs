//! The auction house scans the Market addon saves (addon/WowCompanion_Market),
//! kept for good. The game keeps only the last two scans per house, enough for
//! one comparison; every save holding a scan not kept yet is copied whole to
//! `%LOCALAPPDATA%\wow-companion\market\<seconds>.lua`, and the scans' ids are
//! noted in `kept.txt` beside them.

use std::{fs, path::Path};

/// Copy the Market save when it holds a scan not kept yet. Cheap otherwise:
/// called when a save lands. Says what it kept.
pub(crate) fn keep(addons: &Path) -> Option<String> {
    let save = crate::context::saved_variables(addons, "WowCompanion_Market")?;
    let text = crate::savedvars::read(&save).ok()?;
    let dir = std::path::PathBuf::from(std::env::var_os("LOCALAPPDATA")?).join("wow-companion").join("market");
    fs::create_dir_all(&dir).ok()?;
    let index = dir.join("kept.txt");
    let kept = fs::read_to_string(&index).unwrap_or_default();
    let new: Vec<&str> = ids(&text).into_iter().filter(|id| !kept.lines().any(|line| line == *id)).collect();
    if new.is_empty() {
        return None;
    }
    let seconds = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).ok()?.as_secs();
    fs::copy(&save, dir.join(format!("{seconds}.lua"))).ok()?;
    let mut all = kept;
    for id in &new {
        all.push_str(id);
        all.push('\n');
    }
    fs::write(&index, all).ok()?;
    Some(format!("market: kept {}", new.join(", ")))
}

/// Every scan's id in a save: `["id"] = "<house>@<time>"`.
fn ids(text: &str) -> Vec<&str> {
    const KEY: &str = "[\"id\"] = \"";
    text.match_indices(KEY)
        .filter_map(|(at, _)| {
            let rest = &text[at + KEY.len()..];
            rest.find('"').map(|end| &rest[..end])
        })
        .collect()
}

#[cfg(test)]
mod tests {
    #[test]
    fn finds_every_scan_id() {
        let save = "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Realm Horde@100\",\n},\n{\n[\"id\"] = \"Realm Neutral@200\",\n},\n},\n}\n";
        assert_eq!(super::ids(save), ["Realm Horde@100", "Realm Neutral@200"]);
    }
}
