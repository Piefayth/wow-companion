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
/// conversation's name), on a thread of its own, since this takes minutes and the caller
/// is the heartbeat. A scan is new data, so first the conversation's thinking time
/// (agent.rs `reflect`): `market.py visit` scores what came due and gives it the ledger
/// and its journal, it works on its questions and leaves a brief; then `visit` again, now
/// with that brief, into a file the note names (the note is also the line the player
/// sees in the window), and the conversation is woken.
pub(crate) fn tell_watcher(addons: &Path, ids: &[String]) {
    let Some(slot) = wow_companion_settings::Settings::load().get("scan_watch").map(str::to_string) else { return };
    let ids = ids.join(", ");
    let setup = crate::agent::setup(addons);
    std::thread::spawn(move || {
        let out = crate::restart::companion_dir().ok().map(|dir| dir.join("visit.txt"));
        let started = std::time::Instant::now();
        let thought = match out.as_ref().map(|path| fs::write(path, visit(&slot)).map(|()| path)) {
            Some(Ok(path)) => crate::agent::reflect(
                &slot,
                &setup,
                &format!("A new auction house scan was kept: {ids}. This is your thinking time: {} holds what came due, scored, the fund's ledger and your journal.", path.display()),
            ),
            _ => Err(std::io::Error::other("visit.txt could not be written")),
        };
        let note = match &thought {
            Ok(()) => format!("after {} min of thinking time", started.elapsed().as_secs() / 60),
            Err(err) => {
                eprintln!("market: thinking time for {slot}: {err}");
                format!("the thinking time failed ({err})")
            }
        };
        let words = match out.as_ref().map(|path| fs::write(path, visit(&slot)).map(|()| path)) {
            Some(Ok(path)) => format!(
                "A new auction house scan was kept: {ids}, {note}. Your predictions now due, scored, the fund's ledger and your journal with its brief are in {}.",
                path.display()
            ),
            _ => format!("A new auction house scan was kept: {ids}, {note}. Run `python tools/market.py visit {slot}`: your predictions due, the ledger, your journal."),
        };
        if let Err(err) = crate::requests::tell(crate::agent::Sender::Companion, &slot, &words) {
            eprintln!("market: scan_watch {slot}: {err}");
        }
    });
}

/// `python tools/market.py visit <conversation>`'s output, or why there is none. Not `-I`:
/// the ledger runs Ledger.lua through lupa, a package of the user's own site.
fn visit(slot: &str) -> String {
    let tool = crate::home().join("tools").join("market.py");
    if !tool.is_file() {
        return "(no tools/market.py here: read the ledger through the strip and your journal yourself)".into();
    }
    let mut command = std::process::Command::new("python");
    command.arg(&tool).arg("visit").arg(slot).current_dir(crate::home());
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
