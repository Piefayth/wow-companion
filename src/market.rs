//! The auction house scans the Market addon saves (addon/WowCompanion_Market),
//! kept for good. The game keeps only the last two scans per house, enough for
//! one comparison; each scan not kept yet is written to
//! `%LOCALAPPDATA%\wow-companion\market\<seconds>.lua`, and the scans' ids are
//! noted in `kept.txt` beside them. A scan kept at a reload wakes no one (the
//! player, 2026-12-09); Blizzard's hourly snapshot reaches `scan_watch` (`tell_watcher`):
//! a planning session each 6 hours, a peek between.

use crate::savedvars::{skip, Lua};
use std::{fs, path::Path};

/// Write out the scans of the Market save not kept yet. Cheap otherwise:
/// called when a save lands. Gives the ids it kept.
pub(crate) fn keep(addons: &Path) -> Option<Vec<String>> {
    let save = crate::context::saved_variables(addons, "WowCompanion_Market")?;
    let text = crate::savedvars::read(&save).ok()?;
    let dir = wow_companion_settings::dir()?.join("market");
    fs::create_dir_all(&dir).ok()?;
    let index = dir.join("kept.txt");
    let kept = fs::read_to_string(&index).unwrap_or_default();
    let fresh = |key: &str| -> Vec<(String, &str)> {
        scans(&text, key).unwrap_or_default().into_iter().filter(|(id, _)| !kept.lines().any(|line| line == id)).collect()
    };
    let full = fresh("scans");
    if full.is_empty() {
        return None;
    }
    let seconds = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).ok()?.as_secs();
    let mut out = String::from("WowCompanionMarketDB = {\n");
    out.push_str("[\"scans\"] = {\n");
    for (_, scan) in full.iter() {
        out.push_str(scan);
        out.push_str(",\n");
    }
    out.push_str("},\n}\n");
    fs::write(dir.join(format!("{seconds}.lua")), out).ok()?;
    let mut all = kept;
    for (id, _) in &full {
        all.push_str(id);
        all.push('\n');
    }
    fs::write(&index, all).ok()?;
    Some(full.into_iter().map(|(id, _)| id).collect())
}

/// The conversation `scan_watch` names (settings.toml), on each new snapshot. A planning
/// session when 6 hours have passed since the last one: a note from `Sender::Think`, so
/// its run begins with the conversation's thinking time on the new data, then its own
/// turn (requests.rs `ask`), both from `python tools/market.py visit`. Between them only
/// the peek (the player, 2026-12-09: "always run your checks on the new scans"): the
/// player's own `player/tools/scanpeek.py`, when there is one, prints a `WAKE <reason>`
/// line for each thing that needs the conversation now, and only then is it told, as a
/// plain companion note with the reasons. On its own thread: the peek takes a minute.
pub(crate) fn tell_watcher(ids: &[String]) {
    let Some(slot) = wow_companion_settings::Settings::load().get("scan_watch").map(str::to_string) else { return };
    let ids = ids.join(", ");
    std::thread::spawn(move || {
        let stamp = wow_companion_settings::dir().map(|dir| dir.join("scan_watch_planned.txt"));
        let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
        let last = stamp.as_ref().and_then(|p| fs::read_to_string(p).ok()).and_then(|t| t.trim().parse::<u64>().ok()).unwrap_or(0);
        let (from, words) = if now.saturating_sub(last) >= PLAN_EVERY {
            if let Some(p) = &stamp {
                let _ = fs::write(p, now.to_string());
            }
            (
                crate::jobs::Sender::Think,
                format!("A new auction house scan was kept: {ids}. Your planning session (one each 6 hours): `python tools/market.py visit` has your predictions due, scored, and your journal with your thinking time's brief."),
            )
        } else {
            let reasons = peek();
            if reasons.is_empty() {
                println!("  market: {ids} peeked, nothing to wake for");
                return;
            }
            (
                crate::jobs::Sender::Companion,
                format!("A new auction house scan was kept: {ids}. The peek (no planning session for 6 hours since the last) wakes you for:\n- {}", reasons.join("\n- ")),
            )
        };
        if let Err(err) = crate::typed::tell(from, &slot, &words) {
            eprintln!("market: scan_watch {slot}: {err}");
        }
    });
}

/// Planning sessions at most this often (seconds); peeks between.
const PLAN_EVERY: u64 = 6 * 3600;

/// `player/tools/scanpeek.py`'s reasons to wake (its `WAKE ` lines); none without the
/// script. A peek that fails is a reason (said), never a silent hour.
fn peek() -> Vec<String> {
    let script = wow_companion_settings::home().join("player").join("tools").join("scanpeek.py");
    if !script.exists() {
        return Vec::new();
    }
    let mut command = std::process::Command::new("python");
    command.arg("-I").arg(&script).current_dir(wow_companion_settings::home());
    wow_companion_settings::platform::background(&mut command);
    match command.output() {
        Ok(out) => {
            let mut reasons: Vec<String> = String::from_utf8_lossy(&out.stdout).lines().filter_map(|l| l.strip_prefix("WAKE ").map(str::to_string)).collect();
            if !out.status.success() {
                reasons.push(format!("the peek failed: {}", String::from_utf8_lossy(&out.stderr).lines().last().unwrap_or("")));
            }
            reasons
        }
        Err(err) => vec![format!("the peek could not run: {err}")],
    }
}

/// Every scan in a save under `key` ("scans"): its id and its text as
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
        assert_eq!(found[0], ("Horde@100".to_string(), "{\n[\"id\"] = \"Horde@100\",\n[\"items\"] = {\n[7] = \"1,2,3\",\n},\n}"));
        assert_eq!(found[1].0, "Neutral@200");
        assert_eq!(found.len(), 2);
    }
}
