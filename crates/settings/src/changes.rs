//! What the companion put on this PC, so the setup window can show it and take it
//! all back out.
//!
//! Install registers an AddOns root before writing there. Each managed folder carries
//! its own ownership file from creation until retirement. Uninstall removes:
//! - marked addon folders in registered roots.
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

fn ledger() -> Option<PathBuf> {
    Some(crate::dir()?.join("changes.txt"))
}

pub const OWNER: &str = ".wow-companion-owner";
/// A generation interrupted before promotion lives outside AddOns.
pub const STREAM_STAGE: &str = ".wow-companion-stream";

/// Keep one open throughout install. A staged folder is ours before its name
/// becomes visible, and a retired folder leaves its name before it is erased.
pub struct Install {
    _lock: fs::File,
    root: PathBuf,
    stage: PathBuf,
}

impl Install {
    pub fn open(root: &Path) -> io::Result<Self> {
        Self::open_in(root, &crate::made_dir()?)
    }

    fn open_in(root: &Path, data: &Path) -> io::Result<Self> {
        let lock = crate::lock_file(&data.join("changes.lock"))?;
        fs::create_dir_all(root)?;
        let root = root.canonicalize()?;
        let path = data.join("changes.txt");
        let mut roots = match fs::read_to_string(&path) {
            Ok(text) => roots_in(&text),
            Err(err) if err.kind() == io::ErrorKind::NotFound => Vec::new(),
            Err(err) => return Err(err),
        };
        if !roots.contains(&root) {
            roots.push(root.clone());
            let text: String = roots.iter().map(|dir| format!("root\t{}\n", dir.display())).collect();
            crate::replace_file(&path, text.as_bytes())?;
        }
        let stage = root.join(OWNER);
        let install = Self { _lock: lock, root, stage };
        install.clear_stage()?;
        Ok(install)
    }

    fn clear_stage(&self) -> io::Result<()> {
        if self.stage.join(OWNER).try_exists()? {
            let tree = self.stage.join("tree");
            if tree.try_exists()? { fs::remove_dir_all(tree)?; }
            fs::remove_file(self.stage.join(OWNER))?;
            fs::remove_dir(&self.stage)?;
        } else if self.stage.try_exists()? {
            fs::remove_dir(&self.stage)?;
        }
        Ok(())
    }

    fn stage(&self) -> io::Result<PathBuf> {
        fs::create_dir(&self.stage)?;
        fs::write(self.stage.join(OWNER), [])?;
        Ok(self.stage.join("tree"))
    }

    pub fn claim(&self, name: &str) -> io::Result<PathBuf> {
        let path = self.root.join(name);
        if path.parent() != Some(&self.root) || !in_addons(&path) || path == self.stage {
            return Err(io::Error::other("invalid addon folder"));
        }
        if path.try_exists()? {
            if !fs::symlink_metadata(&path)?.file_type().is_dir() {
                return Err(io::Error::other("addon path is not a directory"));
            }
            if !path.join(OWNER).try_exists()? { fs::write(path.join(OWNER), [])?; }
        } else {
            let tree = self.stage()?;
            fs::create_dir(&tree)?;
            fs::write(tree.join(OWNER), [])?;
            fs::rename(tree, &path)?;
            self.clear_stage()?;
        }
        Ok(path)
    }

    pub fn retire(&self, written: &[PathBuf]) -> io::Result<()> {
        for folder in owned(&self.root)? {
            if !written.contains(&folder) {
                fs::rename(&folder, self.stage()?)?;
                self.clear_stage()?;
            }
        }
        Ok(())
    }
}

fn roots_in(text: &str) -> Vec<PathBuf> {
    text.lines().filter_map(|line| line.strip_prefix("root\t")).map(PathBuf::from)
        .filter(|path| path.file_name().is_some_and(|name| name.eq_ignore_ascii_case("AddOns"))).collect()
}

fn owned(root: &Path) -> io::Result<Vec<PathBuf>> {
    let mut folders = Vec::new();
    for entry in fs::read_dir(root)? {
        let entry = entry?;
        if entry.file_name() != OWNER && entry.file_type()?.is_dir() && entry.path().join(OWNER).is_file() {
            folders.push(entry.path());
        }
    }
    Ok(folders)
}

/// A folder directly inside an AddOns folder: the only kind a ledger line may name.
fn in_addons(path: &Path) -> bool {
    let plain = path.file_name().and_then(|name| name.to_str()).is_some_and(|name| name != "." && name != "..");
    plain && path.parent().and_then(Path::file_name).is_some_and(|parent| parent.eq_ignore_ascii_case("AddOns"))
}

/// Everything uninstall would remove, found on disk now.
#[derive(Default, Debug)]
pub struct Changes {
    /// Marked addon folders in registered installs, including the message slots.
    pub folders: Vec<PathBuf>,
    /// Each saved file in WTF and the managed folder that owns it.
    pub saved: Vec<(PathBuf, PathBuf)>,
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
        let agent = crate::dir().and_then(|dir| fs::read_to_string(dir.join("addons.json")).ok()).unwrap_or_default();
        let mut changes = Changes::find_in(addons, &ledger, &agent, crate::dir());
        changes.startup = crate::platform::autostart().map(|command| (command, crate::platform::autostart_place()));
        changes
    }

    /// `find` with the ledger, the agent's addons.json and the data folder given.
    fn find_in(addons: Option<&Path>, ledger: &str, agent: &str, data: Option<PathBuf>) -> Changes {
        let mut changes = Changes::default();
        for root in roots_in(ledger) {
            let folders = owned(&root).unwrap_or_default();
            changes.saved.extend(saved_data(&root, &folders));
            changes.folders.extend(folders);
            if let Some(stage) = root.parent().map(|dir| dir.join(STREAM_STAGE)) {
                if fs::symlink_metadata(&stage).is_ok_and(|m| m.is_dir() && !m.is_symlink()) && stage.join(OWNER).is_file() {
                    changes.folders.push(stage);
                }
            }
        }
        changes.folders.sort();
        changes.folders.dedup();
        if let Some(addons) = addons {
            changes.agent_addons = agent_addons(addons, agent);
        }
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
            if folder.join(OWNER).is_file() {
                for (file, _) in self.saved.iter().filter(|(_, owner)| owner == folder) {
                    gone(file, fs::remove_file(file));
                }
                gone(folder, fs::remove_dir_all(folder));
            }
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
fn saved_data(addons: &Path, folders: &[PathBuf]) -> Vec<(PathBuf, PathBuf)> {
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
    let ours: std::collections::HashSet<_> = folders.iter().collect();
    let mut files = Vec::new();
    for place in places {
        for file in fs::read_dir(&place).into_iter().flatten().flatten() {
            let name = file.file_name().to_string_lossy().to_string();
            let addon = name.strip_suffix(".lua.bak").or_else(|| name.strip_suffix(".lua"));
            if let Some(owner) = addon.map(|name| addons.join(name)).filter(|path| ours.contains(path)) {
                files.push((file.path(), owner));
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

fn parse_agent_addons(text: &str) -> Vec<(String, Vec<String>)> {
    let Ok(records) = serde_json::from_str::<Vec<serde_json::Value>>(text) else { return Vec::new() };
    records.into_iter().filter_map(|record| {
        let name = record.get("name")?.as_str()?.to_owned();
        let folders = serde_json::from_value(record.get("folders")?.clone()).ok()?;
        Some((name, folders))
    }).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn agent_addons_are_read_from_their_ledger() {
        let text = r#"[
  { "folders": [ "Polestar", "Polestar_Nav" ], "version": "0.3.5", "name": "Polestar" },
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
        let install = Install::open_in(&addons, &root).unwrap();
        let kept = install.claim("WowCompanion").unwrap();
        let retired = install.claim("WowCompanion_Wheel").unwrap();
        let save = root.join("WTF/Account/Test/SavedVariables/WowCompanion_Wheel.lua");
        fs::create_dir_all(save.parent().unwrap()).unwrap();
        fs::write(&save, "WheelDB = {}").unwrap();
        let preview = Changes::find_in(Some(&addons), &fs::read_to_string(root.join("changes.txt")).unwrap(), "", None);
        install.retire(std::slice::from_ref(&kept)).unwrap();
        assert!(!retired.exists());
        fs::create_dir(&retired).unwrap();
        install.retire(&[kept]).unwrap();
        assert!(retired.is_dir() && addons.join("Polestar").is_dir());
        // An interrupted staging operation is reconciled by the next owner of the lock.
        let unfinished = install.stage().unwrap();
        fs::create_dir(&unfinished).unwrap();
        drop(install);
        drop(Install::open_in(&addons, &root).unwrap());
        assert!(!unfinished.exists());
        assert!(preview.remove(false).is_empty());
        assert!(retired.is_dir() && save.is_file());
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
        let ledger = format!("root\t{}\n", addons.display());
        for folder in ours { fs::write(addons.join(folder).join(OWNER), []).unwrap(); }
        let changes = Changes::find_in(Some(&addons), &ledger, r#"[{"folders":["Polestar","../x"],"name":"Polestar"}]"#, Some(data.clone()));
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
