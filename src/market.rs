//! The auction house scans the Market addon saves (addon/WowCompanion_Market),
//! kept for good. The game keeps only the last two scans per house, enough for
//! one comparison; each scan not kept yet is written to
//! `%LOCALAPPDATA%\wow-companion\market\<seconds>.lua`, and the scans' ids are
//! noted in `kept.txt` beside them. A scan kept at a reload wakes no one (the
//! player, 2026-12-09); Blizzard's hourly snapshot reaches `scan_watch` (`tell_watcher`):
//! a planning session each 6 hours, a peek between.

use crate::jobs::Sender;
use crate::savedvars::{self, Lua};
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
    let full: Vec<_> = scans(&text)?.into_iter().filter(|(id, _)| !kept.lines().any(|line| line == id)).collect();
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
    wow_companion_settings::replace_file(dir.join(format!("{seconds}.lua")), out).ok()?;
    let mut all = kept;
    for (id, _) in &full {
        all.push_str(id);
        all.push('\n');
    }
    wow_companion_settings::replace_file(&index, all).ok()?;
    Some(full.into_iter().map(|(id, _)| id).collect())
}

/// The conversation `scan_watch` names (settings.toml), on each new snapshot (`wake`). On its own
/// thread: the peek takes a minute. One wake decides at a time (two close wakes never both begin a
/// planning session), and the last session's time is the one it holds since its note was delivered
/// (`PLANNED`), written to its stamp for the next companion: a stamp that cannot be written is said,
/// and this companion still plans once each 6 hours.
pub(crate) fn tell_watcher(ids: &[String]) {
    let Some(slot) = wow_companion_settings::Settings::load().get("scan_watch").map(str::to_string) else { return };
    let ids = ids.join(", ");
    std::thread::spawn(move || {
        let stamp = wow_companion_settings::dir().map(|dir| dir.join("scan_watch_planned.txt"));
        let mut planned = PLANNED.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
        let last = *planned.get_or_insert_with(|| stamp.as_ref().and_then(|p| fs::read_to_string(p).ok()).and_then(|t| t.trim().parse().ok()).unwrap_or(0));
        let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
        match wake(now, last, &ids, peek, |from, words| crate::typed::tell(from, &slot, words)) {
            Ok(Some(at)) => {
                *planned = Some(at);
                if let Some(Err(err)) = stamp.as_ref().map(|p| wow_companion_settings::replace_file(p, at.to_string())) {
                    eprintln!("market: scan_watch's planning stamp not written: {err}");
                }
            }
            Ok(None) => {}
            Err(err) => eprintln!("market: scan_watch {slot}: {err}"),
        }
    });
}

/// The last planning session begun (seconds), read from its stamp at the first wake.
static PLANNED: std::sync::Mutex<Option<u64>> = std::sync::Mutex::new(None);

/// What a new snapshot (`ids`) tells the watcher, `last` the last planning session's time: a planning
/// session when 6 hours have passed: a note from `Sender::Think`, so its run begins with the
/// conversation's thinking time on the new data, then its own turn (requests.rs `ask`), both from
/// `python tools/guard.py tools/market.py visit`. Between them only the peek (the player, 2026-12-09: "always run
/// your checks on the new scans"): the player's own `player/tools/scanpeek.py`, when there is one,
/// prints a `WAKE <reason>` line for each thing that needs the conversation now, and only then is it
/// told, as a plain companion note with the reasons. Gives the planning session's time once its note
/// is delivered; a note not delivered is the error, and the session is still due.
fn wake(now: u64, last: u64, ids: &str, peek: impl FnOnce() -> Vec<String>, tell: impl FnOnce(Sender, &str) -> std::io::Result<()>) -> std::io::Result<Option<u64>> {
    if now.saturating_sub(last) >= PLAN_EVERY {
        tell(Sender::Think, &format!("A new auction house scan was kept: {ids}. Your planning session (one each 6 hours): `python tools/guard.py tools/market.py visit` has your predictions due, scored, and your journal with your thinking time's brief."))?;
        return Ok(Some(now));
    }
    let reasons = peek();
    if reasons.is_empty() {
        println!("  market: {ids} peeked, nothing to wake for");
        return Ok(None);
    }
    tell(Sender::Companion, &format!("A new auction house scan was kept: {ids}. The peek (no planning session for 6 hours since the last) wakes you for:\n- {}", reasons.join("\n- ")))?;
    Ok(None)
}

/// Planning sessions at most this often (seconds); peeks between.
const PLAN_EVERY: u64 = 6 * 3600;

/// `player/tools/scanpeek.py`'s reasons to wake (its `WAKE ` lines); none without the
/// script. A peek that fails is a reason (said), never a silent hour.
fn peek() -> Vec<String> {
    let script = crate::data::dir().join("tools").join("scanpeek.py");
    if !script.exists() {
        return Vec::new();
    }
    let mut command = std::process::Command::new("python");
    command.arg("-I").arg("tools/guard.py").arg(&script).current_dir(wow_companion_settings::home());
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

/// Every Market scan with its original Lua text, after the entire save parses.
fn scans(text: &str) -> Option<Vec<(String, &str)>> {
    let mut found = Vec::new();
    savedvars::assignments(text, |name, db| {
        if name != "WowCompanionMarketDB" { return Lua::parse(db).map(|(_, end)| end) }
        savedvars::table(db, &mut |key, value| {
            if key != Some(Lua::Text("scans".into())) { return Lua::parse(value).map(|(_, end)| end) }
            savedvars::table(value, &mut |_, start| {
                let (scan, end) = Lua::parse(start)?;
                found.push((scan.text_of("id"), &start[..start.len() - end.len()]));
                Ok(end)
            })
        })
    }).ok()?;
    Some(found)
}

#[cfg(test)]
mod tests {
    use super::{wake, Sender, PLAN_EVERY};
    use std::cell::RefCell;

    /// A planning session is the time it holds only once its note is delivered: a note that fails leaves
    /// it due at the next snapshot, never skipped for 6 hours.
    #[test]
    fn a_planning_session_is_kept_only_once_delivered() {
        let now = 10 * PLAN_EVERY;
        let failed = wake(now, 0, "s1", Vec::new, |_, _| Err(std::io::Error::other("no typed folder")));
        assert!(failed.is_err());
        let sent = RefCell::new(Vec::new());
        let planned = wake(now + 60, 0, "s2", Vec::new, |from, words| {
            sent.borrow_mut().push((from, words.to_string()));
            Ok(())
        });
        assert_eq!(planned.unwrap(), Some(now + 60));
        assert!(matches!(sent.borrow()[0].0, Sender::Think));
        // within 6 hours of it: the peek's reasons alone, and no planning session
        let peeked = wake(now + 120, now + 60, "s3", || vec!["a reason".into()], |from, words| {
            sent.borrow_mut().push((from, words.to_string()));
            Ok(())
        });
        assert_eq!(peeked.unwrap(), None);
        assert!(matches!(sent.borrow()[1].0, Sender::Companion));
        assert!(sent.borrow()[1].1.contains("a reason"));
    }

    #[test]
    fn finds_every_scan_whole() {
        let save = "WowCompanionMarketDB = {\n[\"prices\"] = {\n[\"id\"] = \"not a scan\",\n},\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@100\",\n[\"items\"] = {\n[7] = \"1,2,3\",\n},\n}, -- [1]\n{\n[\"id\"] = \"Neutral@200\",\n}, -- [2]\n},\n}\n";
        assert!(super::scans(&format!("{save}OtherDB = {{")).is_none());
        let found = super::scans(save).unwrap();
        assert_eq!(found[0], ("Horde@100".to_string(), "{\n[\"id\"] = \"Horde@100\",\n[\"items\"] = {\n[7] = \"1,2,3\",\n},\n}"));
        assert_eq!(found[1].0, "Neutral@200");
        assert_eq!(found.len(), 2);
    }
}
