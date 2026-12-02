//! What the companion put on this PC, so the setup window can show it and take it
//! all back out.
//!
//! `install` records each addon folder it writes in a ledger,
//! `%LOCALAPPDATA%\wow-companion\changes.txt`, one `folder<TAB><path>` line each.
//! The ledger is what is ours. Uninstall removes exactly:
//! - the ledger's addon folders (a line naming anything not directly inside an
//!   AddOns folder is ignored). Install removes a folder it wrote before and no
//!   longer writes.
//! - those addons' saved data in the game's WTF folder (`<folder>.lua` and the
//!   game's `.bak` copies).
//! - addons the agent installed (`addons.json`), only when asked to.
//! - `%LOCALAPPDATA%\wow-companion`: settings, conversations, logs, backups.
//! - starting with Windows (the setup window's checkbox), if it was ticked.
//!
//! The program folder (the unzipped release, with any model in it) is left for
//! the player to delete: a program can't delete the folder it runs from.

use std::{
    fs, io,
    path::{Path, PathBuf},
};

/// `%LOCALAPPDATA%\wow-companion`.
pub fn data_dir() -> Option<PathBuf> {
    Some(PathBuf::from(std::env::var_os("LOCALAPPDATA")?).join("wow-companion"))
}

fn ledger() -> Option<PathBuf> {
    Some(data_dir()?.join("changes.txt"))
}

/// Add these addon folders to the ledger (ones already in it are kept once).
pub fn record_folders(folders: &[PathBuf]) -> io::Result<()> {
    let path = ledger().ok_or_else(|| io::Error::other("LOCALAPPDATA is not set"))?;
    let mut text = fs::read_to_string(&path).unwrap_or_default();
    let mut added = false;
    for folder in folders {
        let line = format!("folder\t{}", folder.display());
        if !text.lines().any(|known| known == line) {
            text.push_str(&line);
            text.push('\n');
            added = true;
        }
    }
    if added {
        fs::create_dir_all(path.parent().unwrap())?;
        fs::write(&path, text)?;
    }
    Ok(())
}

/// Remove the addon folders an earlier install wrote into `addons` that this one
/// did not (`written`): an addon retired or replaced (WowCompanion_Wheel by
/// SimpleController_Wheels) would otherwise stay installed beside its
/// replacement. Returns each removed, and each the game holds.
pub fn retire(addons: &Path, written: &[PathBuf]) -> (Vec<PathBuf>, Vec<String>) {
    let ledger = ledger().and_then(|path| fs::read_to_string(path).ok()).unwrap_or_default();
    retire_in(&ledger, addons, written)
}

fn retire_in(ledger: &str, addons: &Path, written: &[PathBuf]) -> (Vec<PathBuf>, Vec<String>) {
    let (mut removed, mut failed) = (Vec::new(), Vec::new());
    for folder in ledger.lines().filter_map(|line| line.strip_prefix("folder\t")).map(PathBuf::from) {
        if folder.parent() != Some(addons) || written.contains(&folder) || !folder.is_dir() {
            continue;
        }
        match fs::remove_dir_all(&folder) {
            Ok(()) => removed.push(folder),
            Err(err) => failed.push(format!("{}: {err}", folder.display())),
        }
    }
    (removed, failed)
}

/// A folder directly inside an AddOns folder: the only kind a ledger line may name.
fn in_addons(path: &Path) -> bool {
    let plain = path.file_name().and_then(|name| name.to_str()).is_some_and(|name| name != "." && name != "..");
    plain && path.parent().and_then(Path::file_name).is_some_and(|parent| parent.eq_ignore_ascii_case("AddOns"))
}

/// Everything uninstall would remove, found on disk now.
#[derive(Default, Debug)]
pub struct Changes {
    /// Our addon folders, the ledger's (the 512 message slots among them).
    pub folders: Vec<PathBuf>,
    /// Those addons' saved data in WTF.
    pub saved: Vec<PathBuf>,
    /// Addons the agent installed: name, and its folders that exist.
    pub agent_addons: Vec<(String, Vec<PathBuf>)>,
    /// What starts with the user's session (the setup window's "Start with
    /// Windows"), and where that is kept.
    pub startup: Option<(String, String)>,
    /// `%LOCALAPPDATA%\wow-companion`, if it exists.
    pub data: Option<PathBuf>,
}

impl Changes {
    pub fn find(addons: Option<&Path>) -> Changes {
        let ledger = ledger().and_then(|path| fs::read_to_string(path).ok()).unwrap_or_default();
        let agent = data_dir().and_then(|dir| fs::read_to_string(dir.join("addons.json")).ok()).unwrap_or_default();
        let mut changes = Changes::find_in(addons, &ledger, &agent, data_dir());
        changes.startup = crate::platform::autostart().map(|command| (command, crate::platform::autostart_place()));
        changes
    }

    /// `find` with the ledger, the agent's addons.json and the data folder given.
    fn find_in(addons: Option<&Path>, ledger: &str, agent: &str, data: Option<PathBuf>) -> Changes {
        let mut changes = Changes::default();
        let mut folders: Vec<PathBuf> = ledger
            .lines()
            .filter_map(|line| line.strip_prefix("folder\t"))
            .map(PathBuf::from)
            .filter(|folder| in_addons(folder))
            .collect();
        folders.sort();
        folders.dedup();
        if let Some(addons) = addons {
            changes.saved = saved_data(addons, &folders);
            changes.agent_addons = agent_addons(addons, agent);
        }
        folders.retain(|folder| folder.is_dir());
        changes.folders = folders;
        changes.data = data.filter(|dir| dir.is_dir());
        changes
    }

    pub fn is_empty(&self) -> bool {
        self.folders.is_empty() && self.saved.is_empty() && self.agent_addons.is_empty() && self.data.is_none() && self.startup.is_none()
    }

    /// Remove it all (the agent's addons only if `agent_addons`). Returns what
    /// could not be removed; empty means everything went. Check that neither
    /// the game nor the companion is running first: both hold these files.
    pub fn remove(&self, agent_addons: bool) -> Vec<String> {
        let mut failed = Vec::new();
        let mut gone = |path: &Path, result: io::Result<()>| {
            if let Err(err) = result {
                if err.kind() != io::ErrorKind::NotFound {
                    failed.push(format!("{}: {err}", path.display()));
                }
            }
        };
        for folder in &self.folders {
            gone(folder, fs::remove_dir_all(folder));
        }
        for file in &self.saved {
            gone(file, fs::remove_file(file));
        }
        if agent_addons {
            for folder in self.agent_addons.iter().flat_map(|(_, folders)| folders) {
                gone(folder, fs::remove_dir_all(folder));
            }
        }
        if let Some((_, place)) = &self.startup {
            gone(Path::new(place), crate::platform::set_autostart(None));
        }
        if let Some(data) = &self.data {
            gone(data, fs::remove_dir_all(data));
        }
        failed
    }
}

/// The saved data of the addons in `folders` (`<folder>.lua`, and the game's
/// `.bak` copies) in every SavedVariables folder of the install: per account,
/// and per character.
fn saved_data(addons: &Path, folders: &[PathBuf]) -> Vec<PathBuf> {
    let Some(accounts) = addons.parent().and_then(Path::parent).map(|root| root.join("WTF").join("Account")) else {
        return Vec::new();
    };
    let mut places = Vec::new();
    for account in children(&accounts) {
        places.push(account.join("SavedVariables"));
        for realm in children(&account) {
            for character in children(&realm) {
                places.push(character.join("SavedVariables"));
            }
        }
    }
    let names: Vec<String> = folders.iter().filter_map(|folder| folder.file_name()).map(|name| name.to_string_lossy().into_owned()).collect();
    let mut files = Vec::new();
    for place in places {
        for file in fs::read_dir(&place).into_iter().flatten().flatten() {
            let name = file.file_name().to_string_lossy().to_string();
            let addon = name.strip_suffix(".lua.bak").or_else(|| name.strip_suffix(".lua"));
            if addon.is_some_and(|addon| names.iter().any(|ours| ours == addon)) {
                files.push(file.path());
            }
        }
    }
    files
}

fn children(dir: &Path) -> Vec<PathBuf> {
    fs::read_dir(dir).into_iter().flatten().flatten().map(|entry| entry.path()).filter(|path| path.is_dir()).collect()
}

/// The addons the agent installed, from its `addons.json` (a list of objects
/// with `name` and `folders`), with the folders still in `addons`.
fn agent_addons(addons: &Path, text: &str) -> Vec<(String, Vec<PathBuf>)> {
    parse_agent_addons(text)
        .into_iter()
        .map(|(name, folders)| {
            let folders = folders
                .iter()
                // a plain folder name only: never a path out of AddOns
                .filter(|folder| !folder.is_empty() && !folder.contains(['/', '\\', ':']) && *folder != "." && *folder != "..")
                .map(|folder| addons.join(folder))
                .filter(|path| path.is_dir())
                .collect();
            (name, folders)
        })
        .filter(|(_, folders): &(String, Vec<PathBuf>)| !folders.is_empty())
        .collect()
}

/// Just enough JSON for `addons.json`: each `"name"` string and the strings of
/// the `"folders"` array after it.
fn parse_agent_addons(text: &str) -> Vec<(String, Vec<String>)> {
    let mut out: Vec<(String, Vec<String>)> = Vec::new();
    let mut rest = text;
    while let Some(at) = rest.find('"') {
        let Some((key, after)) = string(&rest[at..]) else { break };
        let after = after.trim_start().strip_prefix(':').map(str::trim_start);
        rest = after.unwrap_or(&rest[at + 1..]);
        let Some(after) = after else { continue };
        match key.as_str() {
            "name" => {
                if let Some((name, next)) = string(after) {
                    out.push((name, Vec::new()));
                    rest = next;
                }
            }
            "folders" => {
                let Some(list) = after.strip_prefix('[') else { continue };
                let end = list.find(']').unwrap_or(list.len());
                let mut items = &list[..end];
                while let Some(start) = items.find('"') {
                    let Some((folder, next)) = string(&items[start..]) else { break };
                    if let Some((_, folders)) = out.last_mut() {
                        folders.push(folder);
                    }
                    items = next;
                }
                rest = &list[end..];
            }
            _ => {}
        }
    }
    out
}

/// A JSON string at the start of `text`, and what follows it.
fn string(text: &str) -> Option<(String, &str)> {
    let body = text.strip_prefix('"')?;
    let mut out = String::new();
    let mut chars = body.char_indices();
    while let Some((at, ch)) = chars.next() {
        match ch {
            '"' => return Some((out, &body[at + 1..])),
            '\\' => match chars.next()?.1 {
                'n' => out.push('\n'),
                't' => out.push('\t'),
                other => out.push(other),
            },
            ch => out.push(ch),
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn agent_addons_are_read_from_their_ledger() {
        let text = r#"[
  { "name": "Polestar", "version": "0.3.5", "folders": [ "Polestar", "Polestar_Nav" ] },
  { "name": "Auc \"tionator\"", "source": "x", "folders": ["Auctionator"] }
]"#;
        assert_eq!(
            parse_agent_addons(text),
            vec![
                ("Polestar".to_string(), vec!["Polestar".to_string(), "Polestar_Nav".to_string()]),
                ("Auc \"tionator\"".to_string(), vec!["Auctionator".to_string()]),
            ]
        );
    }

    #[test]
    fn a_ledger_line_names_a_folder_directly_in_an_addons_folder() {
        assert!(in_addons(Path::new(r"C:\Game\Interface\AddOns\WowCompanion")));
        assert!(in_addons(Path::new(r"C:\Game\Interface\AddOns\Harvest")));
        assert!(!in_addons(Path::new(r"C:\Windows\WowCompanion")));
        assert!(!in_addons(Path::new(r"C:\Game\Interface\AddOns\WowCompanionEvil\..")));
    }

    #[test]
    fn install_removes_the_ledger_folders_it_no_longer_writes() {
        let root = std::env::temp_dir().join(format!("wc-retire-{}", std::process::id()));
        let addons = root.join("Interface").join("AddOns");
        for folder in ["WowCompanion", "WowCompanion_Wheel", "Polestar"] {
            fs::create_dir_all(addons.join(folder)).unwrap();
        }
        let elsewhere = root.join("Other").join("AddOns").join("WowCompanion_Wheel");
        fs::create_dir_all(&elsewhere).unwrap();
        let ledger: String = [addons.join("WowCompanion"), addons.join("WowCompanion_Wheel"), elsewhere.clone()]
            .iter()
            .map(|folder| format!("folder\t{}\n", folder.display()))
            .collect();
        let (removed, failed) = retire_in(&ledger, &addons, &[addons.join("WowCompanion")]);
        assert_eq!(removed, vec![addons.join("WowCompanion_Wheel")]);
        assert!(failed.is_empty());
        assert!(addons.join("WowCompanion").is_dir() && addons.join("Polestar").is_dir() && elsewhere.is_dir());
        fs::remove_dir_all(&root).unwrap();
    }

    /// What uninstall would remove on this PC, listed and left alone.
    /// `cargo test -p wow-companion-settings -- --ignored --nocapture listed`
    #[test]
    #[ignore]
    fn listed_on_this_pc() {
        let settings = crate::Settings::load();
        let changes = Changes::find(settings.get("addons").map(Path::new));
        println!("{} folders, first {:?}", changes.folders.len(), changes.folders.first());
        println!("saved {:?}", changes.saved);
        println!("agent addons {:?}", changes.agent_addons.iter().map(|(name, f)| (name, f.len())).collect::<Vec<_>>());
        println!("data {:?}", changes.data);
    }

    #[test]
    fn a_whole_install_is_found_and_removed() {
        let root = std::env::temp_dir().join(format!("wc-changes-{}", std::process::id()));
        let addons = root.join("Interface").join("AddOns");
        let ours = ["WowCompanion", "WowCompanion_Wheel", "WowCompanion_S001", "Harvest"];
        for folder in ours.iter().chain(&["SomeoneElses", "SimpleController_Bars"]) {
            fs::create_dir_all(addons.join(folder)).unwrap();
        }
        let saved = root.join("WTF").join("Account").join("ME").join("SavedVariables");
        let character = root.join("WTF").join("Account").join("ME").join("Realm").join("Hero").join("SavedVariables");
        fs::create_dir_all(&saved).unwrap();
        fs::create_dir_all(&character).unwrap();
        for file in [
            saved.join("WowCompanion.lua"),
            saved.join("WowCompanion.lua.bak"),
            saved.join("Harvest.lua"),
            saved.join("Other.lua"),
            saved.join("SimpleController_Bars.lua"),
            character.join("WowCompanion_Wheel.lua"),
        ] {
            fs::write(file, "x").unwrap();
        }
        fs::create_dir_all(addons.join("Polestar")).unwrap();
        let data = root.join("data");
        fs::create_dir_all(&data).unwrap();
        // the ledger is what is ours; a line naming anything outside an AddOns folder is ignored
        let mut ledger: String = ours.iter().map(|folder| format!("folder\t{}\n", addons.join(folder).display())).collect();
        ledger.push_str(&format!("folder\t{}\n", root.join("WTF").display()));
        let changes = Changes::find_in(Some(&addons), &ledger, r#"[{"name": "Polestar", "folders": ["Polestar", "..\x"]}]"#, Some(data.clone()));
        assert_eq!(changes.folders.len(), 4);
        assert_eq!(changes.saved.len(), 4);
        assert_eq!(changes.agent_addons, vec![("Polestar".to_string(), vec![addons.join("Polestar")])]);
        assert!(changes.remove(false).is_empty());
        assert!(addons.join("Polestar").is_dir());
        assert!(!data.exists());
        assert!(changes.remove(true).is_empty());
        assert!(!addons.join("Polestar").exists());
        // not in the ledger: someone else's, or one of the suite placed by hand
        assert!(addons.join("SomeoneElses").is_dir() && addons.join("SimpleController_Bars").is_dir());
        assert!(!addons.join("WowCompanion").exists() && !addons.join("Harvest").exists());
        assert!(saved.join("Other.lua").exists() && saved.join("SimpleController_Bars.lua").exists());
        assert!(!saved.join("WowCompanion.lua").exists() && !saved.join("Harvest.lua").exists());
        fs::remove_dir_all(root).unwrap();
    }
}
