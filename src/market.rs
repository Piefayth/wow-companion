//! The auction house scans the Market addon saves (addon/WowCompanion_Market),
//! kept for good. The game keeps only the last two scans per house, enough for
//! one comparison; each scan not kept yet is written to
//! `%LOCALAPPDATA%\wow-companion\market\<seconds>.lua`, and the scans' ids are
//! noted in `kept.txt` beside them. Quick scans (QuickScan.lua: each item's
//! lowest price and units, no listings; ids end in `/quick`) are kept the same
//! way, under `["quick"]` in the file.

use crate::savedvars::{skip, Lua};
use std::{fs, path::Path};

/// Write out the scans of the Market save not kept yet. Cheap otherwise:
/// called when a save lands. Gives the ids it kept.
pub(crate) fn keep(addons: &Path) -> Option<Vec<String>> {
    let save = crate::context::saved_variables(addons, "WowCompanion_Market")?;
    let text = crate::savedvars::read(&save).ok()?;
    let dir = std::path::PathBuf::from(std::env::var_os("LOCALAPPDATA")?).join("wow-companion").join("market");
    fs::create_dir_all(&dir).ok()?;
    let index = dir.join("kept.txt");
    let kept = fs::read_to_string(&index).unwrap_or_default();
    let fresh = |key: &str| -> Vec<(String, &str)> {
        scans(&text, key).unwrap_or_default().into_iter().filter(|(id, _)| !kept.lines().any(|line| line == id)).collect()
    };
    let (full, quick) = (fresh("scans"), fresh("quick"));
    if full.is_empty() && quick.is_empty() {
        return None;
    }
    let seconds = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).ok()?.as_secs();
    let mut out = String::from("WowCompanionMarketDB = {\n");
    for (key, list) in [("scans", &full), ("quick", &quick)] {
        if list.is_empty() {
            continue;
        }
        out.push_str(&format!("[\"{key}\"] = {{\n"));
        for (_, scan) in list.iter() {
            out.push_str(scan);
            out.push_str(",\n");
        }
        out.push_str("},\n");
    }
    out.push_str("}\n");
    fs::write(dir.join(format!("{seconds}.lua")), out).ok()?;
    let new: Vec<(String, &str)> = full.into_iter().chain(quick).collect();
    let mut all = kept;
    for (id, _) in &new {
        all.push_str(id);
        all.push('\n');
    }
    fs::write(&index, all).ok()?;
    Some(new.into_iter().map(|(id, _)| id).collect())
}

/// A conversation woken by every scan kept (`scan_watch` in settings.toml, a
/// conversation's name), told which, with what the visit starts from: `market.py
/// visit`'s output (the fund, its open positions, the dips sized to its gold, each
/// position's history), run on a thread of its own below normal priority, since it
/// reads every archived scan (about 25 s) and the caller is the heartbeat.
pub(crate) fn tell_watcher(ids: &[String]) {
    let Some(slot) = wow_companion_settings::Settings::load().get("scan_watch").map(str::to_string) else { return };
    let ids = ids.join(", ");
    std::thread::spawn(move || {
        // the output goes to a file the note names: the note is also the line the
        // player sees in the window
        let out = crate::restart::companion_dir().ok().map(|dir| dir.join("visit.txt"));
        let words = match out.as_ref().map(|path| fs::write(path, visit()).map(|()| path)) {
            Some(Ok(path)) => format!(
                "A new auction house scan was kept: {ids}. What this visit starts from (the fund, its positions, the dips sized to its gold, each position's history) is in {}: read it, then the ledger and your notes; tell the player only what needs them now.",
                path.display()
            ),
            _ => format!("A new auction house scan was kept: {ids}. Run `python -I tools/market.py visit`, read the ledger and your notes; tell the player only what needs them now."),
        };
        if let Err(err) = crate::requests::tell(crate::agent::Sender::Companion, &slot, &words) {
            eprintln!("market: scan_watch {slot}: {err}");
        }
    });
}

/// `python -I tools/market.py visit`'s output, or why there is none.
fn visit() -> String {
    let tool = crate::home().join("tools").join("market.py");
    if !tool.is_file() {
        return "(no tools/market.py here: run the dips and read the ledger yourself)".into();
    }
    let mut command = std::process::Command::new("python");
    command.arg("-I").arg(&tool).arg("visit").current_dir(crate::home());
    match wow_companion_settings::platform::background(&mut command).output() {
        Ok(out) if out.status.success() => format!("market.py visit:\n{}", String::from_utf8_lossy(&out.stdout).trim_end()),
        Ok(out) => format!("market.py visit failed: {}", String::from_utf8_lossy(&out.stderr).trim_end()),
        Err(err) => format!("market.py visit could not start ({err}): run it yourself"),
    }
}

/// Every scan in a save under `key` ("scans", "quick"): its id and its text as
/// the game wrote it.
fn scans<'a>(text: &'a str, key: &str) -> Option<Vec<(String, &'a str)>> {
    let key = format!("[\"{key}\"] = {{");
    let mut rest = skip(&text[text.find(&key)? + key.len()..]);
    let mut found = Vec::new();
    while !rest.starts_with('}') {
        let (scan, after) = Lua::parse(rest).ok()?;
        found.push((scan.text_of("id"), &rest[..rest.len() - after.len()]));
        rest = skip(after);
        rest = skip(rest.strip_prefix(',').unwrap_or(rest));
    }
    Some(found)
}

#[cfg(test)]
mod tests {
    #[test]
    fn finds_every_scan_whole() {
        let save = "WowCompanionMarketDB = {\n[\"prices\"] = {\n[\"id\"] = \"not a scan\",\n},\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@100\",\n[\"items\"] = {\n[7] = \"1,2,3\",\n},\n}, -- [1]\n{\n[\"id\"] = \"Neutral@200\",\n}, -- [2]\n},\n}\n";
        let found = super::scans(save, "scans").unwrap();
        assert!(super::scans(save, "quick").is_none());
        assert_eq!(found[0], ("Horde@100".to_string(), "{\n[\"id\"] = \"Horde@100\",\n[\"items\"] = {\n[7] = \"1,2,3\",\n},\n}"));
        assert_eq!(found[1].0, "Neutral@200");
        assert_eq!(found.len(), 2);
    }
}
