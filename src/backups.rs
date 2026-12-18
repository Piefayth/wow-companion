//! Keep the latest distinct saves and a separate undo history per source
//! and owner. Load counts warn of resets but never select a restore point.

use crate::{context::{Account, LINK}, session, savedvars};
use std::{
    fs, io,
    path::{Path, PathBuf},
};

/// Copies kept per save file, and separately per kind (game saves, our edits).
const KEEP: usize = 10;
/// Smaller copy cap for large Harvest.lua journal saves (chunks are archived individually too).
const KEEP_HARVEST: usize = 2;
/// Warn when any SavedVariables file crosses this percentage of Lua 5.1's 262,143 constant ceiling.
const CONST_WARN_PCT: usize = 50;

/// Account and character saves beneath the account selected by Link.
fn saves(account: &Account) -> Vec<PathBuf> {
    let mut found = Vec::new();
    walk(&account.0, 1, &mut found);
    found.sort();
    found
}

fn walk(dir: &Path, depth: usize, found: &mut Vec<PathBuf>) {
    let Ok(entries) = fs::read_dir(dir) else { return };
    for entry in entries.flatten() {
        let path = entry.path();
        if entry.file_type().is_ok_and(|kind| kind.is_dir()) {
            if depth < 4 {
                walk(&path, depth + 1, found);
            }
        } else if path.parent().and_then(Path::file_name).is_some_and(|name| name == "SavedVariables") {
            let name = path.file_name().map(|name| name.to_string_lossy().into_owned()).unwrap_or_default();
            if name.ends_with(".lua")
                && (name.starts_with("WowCompanion") || name.starts_with("Harvest") || name.starts_with("SimpleController"))
            {
                found.push(path);
            }
        }
    }
}

/// Mirror the canonical source path, including its volume. Encode the
/// Windows prefix separately because it cannot itself be a directory name.
fn folder_for(save: &Path, owner: &str) -> io::Result<PathBuf> {
    let mut folder = wow_companion_settings::made_dir()?.canonicalize()?.join("backups").join("saves").join(owner);
    for component in save.canonicalize()?.components() {
        match component {
            std::path::Component::Prefix(p) => {
                let volume: String = p.as_os_str().as_encoded_bytes().iter().map(|b| format!("{b:02x}")).collect();
                folder.push(volume);
            }
            std::path::Component::Normal(name) => folder.push(name),
            _ => {}
        }
    }
    if folder.try_exists()? && folder.canonicalize()? != folder {
        return Err(io::Error::other("backup directory redirects outside the selected save history"));
    }
    Ok(folder)
}

/// Only complete, numeric generations count. Staging files never enter
/// retention or restore. Automatic snapshots and undo copies have separate histories.
fn generations(folder: &Path) -> io::Result<Vec<u64>> {
    let mut found = vec![];
    for entry in fs::read_dir(folder)? {
        let entry = entry?;
        let path = entry.path();
        if path.extension().is_some_and(|ext| ext == "lua")
            && let Some(n) = path.file_stem().and_then(|s| s.to_str()).and_then(|s| s.parse().ok())
            && entry.file_type()?.is_file()
        {
            found.push(n);
        }
    }
    found.sort_unstable();
    Ok(found)
}

fn archive_limit(folder: &Path, bytes: &[u8], keep: usize) -> io::Result<(PathBuf, Option<Vec<u8>>)> {
    fs::create_dir_all(folder)?;
    let lock = fs::File::options().read(true).write(true).create(true).truncate(false).open(folder.join("write.lock"))?;
    lock.lock()?;
    let all = generations(folder)?;
    let last = all.last().copied().unwrap_or(0);
    let previous = all.last().map(|n| fs::read(folder.join(format!("{n}.lua")))).transpose()?;
    if previous.as_deref() == Some(bytes) { return Ok((folder.join(format!("{last}.lua")), None)) }
    let next = last.checked_add(1).ok_or_else(|| io::Error::other("backup generations exhausted"))?;
    let path = folder.join(format!("{next}.lua"));
    wow_companion_settings::replace_file(&path, bytes)?;
    for n in all.iter().rev().skip(keep.saturating_sub(1)) { fs::remove_file(folder.join(format!("{n}.lua")))?; }
    Ok((path, previous))
}

fn archive(folder: &Path, bytes: &[u8]) -> io::Result<(PathBuf, Option<Vec<u8>>)> {
    archive_limit(folder, bytes, KEEP)
}

fn constant_warning(name: &str, bytes: &[u8]) -> Option<String> {
    let count = savedvars::constant_count(bytes);
    let pct = count * 100 / savedvars::LUA51_CONST_LIMIT;
    if pct >= CONST_WARN_PCT {
        Some(format!(
            "Your companion's saved file {name} is at {pct}% of WoW's {} Lua constant limit ({count} constants). Run wow-companion triage --sv-only to inspect.",
            savedvars::LUA51_CONST_LIMIT
        ))
    } else {
        None
    }
}

fn snapshot_one(save: &Path, owner: &session::Mailbox) -> io::Result<Vec<String>> {
    let bytes = fs::read(save)?;
    let name = save.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let mut notes = Vec::new();
    if let Some(warn) = constant_warning(&name, &bytes) {
        notes.push(warn);
    }
    let keep = if name.starts_with("WowCompanion") {
        Some(KEEP)
    } else if name == "Harvest.lua" {
        Some(KEEP_HARVEST)
    } else {
        None
    };
    let Some(keep) = keep else { return Ok(notes) };
    let folder = folder_for(save, &owner.id)?;
    let is_link = name == "WowCompanion_Link.lua";
    if is_link && link_owner(&bytes)? != owner.id { return Err(io::Error::other("Link mailOwner changed")) }
    let (_, previous) = archive_limit(&folder, &bytes, keep)?;
    if is_link && let Some(before) = previous
        && let Some(why) = reset_suspected(&savedvars::source(&before), &savedvars::source(&bytes))
    {
        notes.push(format!("Your companion's saved data looks reset ({why}). Review the last {KEEP} saves in {} before restoring with the game closed.", folder.display()));
    }
    Ok(notes)
}

pub(crate) fn snapshot(owner: &session::Mailbox) -> Vec<String> {
    let mut out = Vec::new();
    for save in saves(&owner.account) {
        match snapshot_one(&save, owner) {
            Ok(notes) => out.extend(notes),
            Err(err) => out.push(format!("save backup failed for {}: {err}", save.display())),
        }
    }
    out
}

fn loads(save: &str) -> Option<u64> {
    let n = crate::savedvars::global(save, "WowCompanionLinkDB")?.get("loads")?.number()?;
    session::count(n)
}

/// Why `now` is a reset of `before`, if it is: the addon's load count went
/// down (it restarts at 1 when the addon loaded empty), or the table is gone.
/// Nothing is said for a save from before the counter existed.
pub(crate) fn reset_suspected(before: &str, now: &str) -> Option<String> {
    if before.contains("WowCompanionLinkDB = {") && !now.contains("WowCompanionLinkDB = {") {
        return Some("the addon's table is missing".into());
    }
    match (loads(before), loads(now)) {
        (Some(was), Some(is)) if is < was => Some(format!("the addon had loaded {was} times; this save counts {is}")),
        (Some(was), None) => Some(format!("the addon had loaded {was} times; this save has no count")),
        _ => None,
    }
}

fn link_owner(bytes: &[u8]) -> io::Result<String> {
    let globals = savedvars::globals(&savedvars::source(bytes)).map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "invalid Link save"))?;
    match globals.as_slice() {
        [(name, db)] if name == "WowCompanionLinkDB" => session::link(db).and_then(|link| link.id),
        _ => None,
    }.ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "Link save needs valid loads and mailOwner"))
}

fn link_copy(folder: &Path, path: &Path, owner: &str) -> io::Result<Vec<u8>> {
    let path = path.canonicalize()?;
    let folder = folder.canonicalize()?;
    if ![folder.clone(), folder.join("undo")].iter().any(|dir| path.parent() == Some(dir))
        || path.extension().is_none_or(|ext| ext != "lua")
    {
        return Err(io::Error::other("choose a Link backup for this installation and account"));
    }
    let bytes = fs::read(path)?;
    if link_owner(&bytes)? != owner { return Err(io::Error::new(io::ErrorKind::InvalidData, "backup mailOwner differs from Link")) }
    Ok(bytes)
}

fn choose(folder: &Path, owner: &str, current: &[u8], chosen: Option<&Path>) -> io::Result<(PathBuf, Vec<u8>)> {
    if let Some(path) = chosen { return Ok((path.into(), link_copy(folder, path, owner)?)) }
    for n in generations(folder)?.into_iter().rev() {
        let path = folder.join(format!("{n}.lua"));
        match link_copy(folder, &path, owner) {
            Ok(bytes) if bytes != current => return Ok((path, bytes)),
            Ok(_) => {}
            Err(err) if err.kind() == io::ErrorKind::InvalidData => {}
            Err(err) => return Err(err),
        }
    }
    Err(io::Error::other("no different, verified Link snapshot for this installation and owner"))
}

fn destination(addons: &Path) -> io::Result<PathBuf> {
    let account = Account::sole(addons).map_err(|_| io::Error::other("restore requires exactly one Link account"))?;
    let save = account.save(LINK)?.ok_or_else(|| io::Error::other("missing Link save"))?.canonicalize()?;
    let root = addons.ancestors().nth(2).ok_or_else(|| io::Error::other("no game folder above AddOns"))?.canonicalize()?;
    if addons.canonicalize()? != root.join("Interface").join("AddOns") {
        return Err(io::Error::other("AddOns is outside the selected installation"));
    }
    let expected = root.join("WTF").join("Account").join(account.0.file_name().unwrap()).join("SavedVariables").join("WowCompanion_Link.lua");
    if save != expected { return Err(io::Error::other("Link destination escapes the selected installation or account")) }
    Ok(save)
}

pub(crate) fn restore(addons: &Path, chosen: Option<&Path>) -> io::Result<()> {
    let closed = || crate::game::identity(addons) == crate::game::Identity::None;
    if !closed() { return Err(io::Error::other("cannot confirm the game is closed")) }
    let save = destination(addons)?;
    let current = fs::read(&save)?;
    let owner = link_owner(&current)?;
    let folder = folder_for(&save, &owner)?;
    let (pick, bytes) = choose(&folder, &owner, &current, chosen)?;
    let history = folder.join("undo");
    if history.try_exists()? && history.canonicalize()? != history {
        return Err(io::Error::other("undo directory redirects outside the selected save history"));
    }
    let (undo, _) = archive(&history, &current)?;
    if fs::read(&undo)? != current || destination(addons)? != save || fs::read(&save)? != current || !closed() {
        return Err(io::Error::other("could not verify the undo copy or unchanged restore destination"));
    }
    wow_companion_settings::replace_file(&save, bytes)?;
    println!("restored {} from {}", save.display(), pick.display());
    println!("the file it replaced is kept as {}", undo.display());
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn restore_requires_this_accounts_link_snapshot_and_keeps_its_bytes() {
        let dir = std::env::temp_dir().join(format!("wc-link-copy-{}", std::process::id()));
        let other = dir.join("other");
        fs::create_dir_all(&other).unwrap();
        let copy = dir.join("1.lua");
        let valid = b"WowCompanionLinkDB = {[\"mailOwner\"]=\"Player-A\",[\"loads\"]=3,[\"cut\"]=\"\xff\"}";
        fs::write(other.join("1.lua"), valid).unwrap();
        assert!(link_copy(&dir, &other.join("1.lua"), "Player-A").is_err());
        for invalid in ["WowCompanionAgentDB = {}", "WowCompanionLinkDB = {}", "WowCompanionLinkDB = {"] {
            fs::write(&copy, invalid).unwrap();
            assert!(link_copy(&dir, &copy, "Player-A").is_err());
        }
        fs::write(&copy, valid).unwrap();
        assert!(link_copy(&dir, &copy, "Player-B").is_err());
        assert_eq!(link_copy(&dir, &copy, "Player-A").unwrap(), valid);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_save_parses_and_each_kind_of_break_is_caught() {
        let good = "\nWowCompanionDB = {\n[\"log\"] = {\n{\n[\"who\"] = \"claude\",\n[\"text\"] = \"a \\\"quoted\\\" (line) }\\n\",\n}, -- [1]\n},\n}\nOtherDB = nil\n";
        assert!(crate::savedvars::globals(good).is_ok());
        // a raw newline inside a string
        assert!(crate::savedvars::globals("x = {\n[\"text\"] = \"one\ntwo\",\n}\n").unwrap_err().contains("string is not closed"));
        assert!(crate::savedvars::globals("x = {\n1, 2\n").unwrap_err().contains("table is not closed"));
        // a save holds assignments only
        assert!(crate::savedvars::globals("if x then\n y = 1\nend\n").is_err());
    }

    #[test]
    fn a_reset_is_the_load_count_going_down() {
        // nested tables are written without indentation: a nested "loads" and
        // one inside a string must not be read as the addon's
        let save = |count: u64| {
            format!(
                "WowCompanionLinkDB = {{\n[\"log\"] = {{\n{{\n[\"text\"] = \"[\\\"loads\\\"] = 999\",\n[\"loads\"] = 7,\n}},\n}},\n[\"loads\"] = {count},\n}}\n"
            )
        };
        assert_eq!(loads(&save(41)), Some(41));
        assert_eq!(reset_suspected(&save(41), &save(42)), None);
        assert!(reset_suspected(&save(41), &save(1)).unwrap().contains("41"));
        assert!(reset_suspected(&save(41), "").unwrap().contains("missing"));
        // a save from before the counter existed says nothing
        assert_eq!(reset_suspected("WowCompanionLinkDB = {\n}\n", &save(1)), None);
    }

    /// The check must pass what the game itself writes, or every closed-game
    /// line would be refused: run on this PC's real saves (`--ignored`).
    #[test]
    #[ignore]
    fn the_games_own_saves_are_sound() {
        let addons = wow_companion_settings::Settings::load().get("addons").map(PathBuf::from).expect("addons set");
        let found = saves(&crate::context::Account::link(&addons).unwrap().unwrap().0);
        assert!(!found.is_empty());
        for save in found {
            let text = crate::savedvars::read(&save).unwrap();
            assert!(crate::savedvars::globals(&text).is_ok(), "{}", save.display());
            println!("sound: {} ({} bytes, loads {:?})", save.display(), text.len(), loads(&text));
        }
    }

    #[test]
    fn identical_account_names_in_different_installs_have_distinct_histories() {
        let root = std::env::temp_dir().join(format!("wc-backups-{}", std::process::id()));
        let make = |install: &str| {
            let addons = root.join(install).join("Interface").join("AddOns");
            fs::create_dir_all(&addons).unwrap();
            let dir = root.join(install).join("WTF/Account/A/SavedVariables");
            fs::create_dir_all(&dir).unwrap();
            fs::write(dir.join("WowCompanion_Link.lua"), "").unwrap();
            folder_for(&destination(&addons).unwrap(), "Player-A").unwrap()
        };
        assert_ne!(make("first"), make("second"));
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn restores_the_latest_generation_even_when_loads_decrease() {
        let root = std::env::temp_dir().join(format!("wc-generations-{}", std::process::id()));
        let folder = root.join("copies");
        let save = |n| format!(r#"WowCompanionLinkDB = {{["mailOwner"]="Player-A",["loads"]={n}}}"#);
        let first = archive(&folder, save(90).as_bytes()).unwrap().0;
        let second = archive(&folder, save(4).as_bytes()).unwrap().0;
        assert_ne!(first, second);
        fs::write(folder.join("3.lua.part"), "torn").unwrap();
        fs::write(folder.join("4.lua"), "invalid").unwrap();
        fs::write(folder.join("5.lua"), save(999).replace("Player-A", "Player-B")).unwrap();
        assert_eq!(choose(&folder, "Player-A", b"", None).unwrap().0, second);
        assert_eq!(choose(&folder, "Player-A", save(4).as_bytes(), None).unwrap().0, first);
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn harvest_backup_retention_and_constant_warning() {
        let root = std::env::temp_dir().join(format!("wc-harvest-keep-{}", std::process::id()));
        let folder = root.join("harvest");
        for i in 1..=4 {
            let body = format!("HarvestDB = {{ [\"seq\"] = {i} }}\n");
            archive_limit(&folder, body.as_bytes(), KEEP_HARVEST).unwrap();
        }
        assert_eq!(generations(&folder).unwrap(), vec![3, 4]);
        assert!(constant_warning("Harvest_Checklist.lua", b"DB = { [\"a\"] = 1 }\n").is_none());
        fs::remove_dir_all(root).unwrap();
    }
}
