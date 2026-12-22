//! Only installer-created, marked folders are removable. A reviewed save list
//! is a separate opt-in, including accounts and characters in retired installs.
//! Local settings, backups and the removal ledger stay available for recovery.

use std::{
    fs, io,
    path::{Path, PathBuf},
};

fn optional(path: &Path) -> io::Result<String> {
    match fs::read_to_string(path) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(String::new()),
        result => result,
    }
}

fn linked(meta: &fs::Metadata) -> bool {
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        meta.file_attributes() & 0x400 != 0 // FILE_ATTRIBUTE_REPARSE_POINT
    }
    #[cfg(not(windows))]
    meta.is_symlink()
}

fn plain(path: &Path) -> io::Result<bool> {
    match fs::symlink_metadata(path) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(false),
        Ok(m) if m.is_dir() && !linked(&m) => Ok(true),
        Ok(_) => Err(io::Error::other(format!("Expected a plain directory at {}", path.display()))),
        Err(e) => Err(e),
    }
}

fn marked(path: &Path) -> io::Result<bool> {
    match fs::symlink_metadata(path.join(OWNER)) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(false),
        Ok(m) => Ok(m.is_file() && !linked(&m) && m.len() == 0),
        Err(e) => Err(e),
    }
}

// Never descend through a link to copy, prune or remove files.
fn check_tree(dir: &Path) -> io::Result<()> {
    for item in fs::read_dir(dir)? {
        let item = item?;
        let meta = item.metadata()?;
        if linked(&meta) {
            return Err(io::Error::other(format!("Move the linked entry {} outside this addon first.", item.path().display())));
        }
        if meta.is_dir() { check_tree(&item.path())?; }
    }
    Ok(())
}

fn destination(root: &Path, name: &str) -> io::Result<PathBuf> {
    let path = root.join(name);
    if path.parent() != Some(root) || !in_addons(&path) || name == OWNER || name.contains(['/', '\\', ':']) {
        return Err(io::Error::other("invalid addon folder"));
    }
    if plain(&path)? && !marked(&path)? {
        return Err(io::Error::other(format!("Unowned addon at {}. Move it outside AddOns before installing.", path.display())));
    }
    Ok(path)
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
    pub fn open(root: &Path, names: &[String]) -> io::Result<Self> {
        Self::open_in(root, &crate::made_dir()?, names)
    }

    fn open_in(root: &Path, data: &Path, names: &[String]) -> io::Result<Self> {
        let lock = crate::lock_file(&data.join("changes.lock"))?;
        for name in names { destination(root, name)?; }
        plain(root)?;
        fs::create_dir_all(root)?;
        let root = root.canonicalize()?;
        let existing = owned(&root)?;
        let mut planned = std::collections::HashMap::new();
        for name in names {
            if planned.insert(name.to_ascii_lowercase(), name).is_some() {
                return Err(io::Error::other(format!("Duplicate addon name: {name}")));
            }
        }
        for dir in &existing {
            let name = dir.file_name().unwrap();
            if planned.get(&name.to_string_lossy().to_ascii_lowercase()).is_some_and(|n| name != n.as_str()) {
                return Err(io::Error::other(format!("Addon name differs in case: {}", dir.display())));
            }
            check_tree(dir)?;
        }
        let path = data.join("changes.txt");
        let mut text = optional(&path)?;
        let before = text.len();
        if !roots_in(&text).contains(&root) {
            text.push_str(&format!("root\t{}\n", root.display()));
        }
        let mut known = save_owners(&text);
        for folder in existing.into_iter().chain(names.iter().map(|name| root.join(name))) {
            if known.insert(folder.clone()) {
                text.push_str(&format!("save\t{}\n", folder.display()));
            }
        }
        if text.len() != before { crate::replace_file(&path, text)?; }
        let stage = root.join(OWNER);
        let install = Self { _lock: lock, root, stage };
        install.clear_stage()?;
        Ok(install)
    }

    fn clear_stage(&self) -> io::Result<()> {
        if !plain(&self.stage)? { return Ok(()) }
        if marked(&self.stage)? {
            let tree = self.stage.join("tree");
            if plain(&tree)? { check_tree(&tree)?; fs::remove_dir_all(tree)?; }
            fs::remove_file(self.stage.join(OWNER))?;
        }
        // A stop on either side of the marker can leave an empty directory.
        // remove_dir refuses any unmarked contents.
        fs::remove_dir(&self.stage)
    }

    fn stage(&self) -> io::Result<PathBuf> {
        fs::create_dir(&self.stage)?;
        fs::write(self.stage.join(OWNER), [])?;
        Ok(self.stage.join("tree"))
    }

    pub fn claim(&self, name: &str) -> io::Result<PathBuf> {
        let path = destination(&self.root, name)?;
        if !path.try_exists()? {
            let tree = self.stage()?;
            fs::create_dir(&tree)?;
            fs::write(tree.join(OWNER), [])?;
            fs::rename(tree, &path)?;
            self.clear_stage()?;
        }
        Ok(path)
    }

    pub fn retire(&self, written: &[PathBuf]) -> io::Result<()> {
        let written: std::collections::HashSet<_> = written.iter().collect();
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

fn save_owners(text: &str) -> std::collections::BTreeSet<PathBuf> {
    text.lines().filter_map(|line| line.strip_prefix("save\t")).map(PathBuf::from)
        .filter(|path| in_addons(path)).collect()
}

fn owned(root: &Path) -> io::Result<Vec<PathBuf>> {
    let mut folders = Vec::new();
    for entry in fs::read_dir(root)? {
        let entry = entry?;
        if entry.file_name() != OWNER && entry.file_type()?.is_dir() && !linked(&entry.metadata()?) && marked(&entry.path())? {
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
#[derive(Default, Debug, PartialEq)]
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
    /// The companion's data home (`dir()`), if it exists.
    pub data: Option<PathBuf>,
}

impl Changes {
    pub fn find(addons: Option<&Path>) -> io::Result<Changes> {
        let data = crate::resolve_dir()?;
        let ledger = optional(&data.join("changes.txt"))?;
        let agent = optional(&data.join("addons.json"))?;
        let mut changes = Changes::find_in(addons, &ledger, &agent, Some(data))?;
        changes.startup = crate::platform::autostart().map(|command| (command, crate::platform::autostart_place()));
        Ok(changes)
    }

    /// `find` with the ledger, the agent's addons.json and the data folder given.
    fn find_in(addons: Option<&Path>, ledger: &str, agent: &str, data: Option<PathBuf>) -> io::Result<Changes> {
        let mut changes = Changes::default();
        for root in roots_in(ledger) {
            // Skip retired/deleted WoW installs cleanly instead of blocking uninstall forever.
            if matches!(fs::symlink_metadata(&root), Err(e) if e.kind() == io::ErrorKind::NotFound) {
                continue;
            }
            let folders = owned(&root).map_err(|err| io::Error::other(format!("{}: {err}", root.display())))?;
            let mut owners = save_owners(ledger);
            owners.extend(folders.iter().cloned());
            changes.saved.extend(saved_data(&root, &owners)?);
            changes.folders.extend(folders);
            let stage = root.join(OWNER);
            if plain(&stage)? && marked(&stage)? { changes.folders.push(stage); }
            if let Some(stage) = root.parent().map(|dir| dir.join(STREAM_STAGE)) {
                if plain(&stage)? && marked(&stage)? {
                    changes.folders.push(stage);
                }
            }
        }
        changes.saved.sort();
        changes.folders.sort();
        changes.folders.dedup();
        if let Some(addons) = addons {
            changes.agent_addons = agent_addons(addons, agent);
        }
        changes.data = data.filter(|dir| dir.is_dir());
        Ok(changes)
    }

    pub fn is_empty(&self) -> bool {
        self.folders.is_empty() && self.saved.is_empty() && self.agent_addons.is_empty() && self.startup.is_none()
    }

    pub fn remove(&self, addons: Option<&Path>, agent_addons: bool, erase_saves: bool) -> io::Result<()> {
        use crate::platform::{self, Process};
        let lock = |name| platform::take_lock(name, std::time::Duration::ZERO, || Ok(()));
        let _watcher = lock(platform::WATCHER_LOCK)?;
        let _companion = lock(platform::COMPANION_LOCK)?;
        let _install = crate::lock_file(&crate::made_dir()?.join("changes.lock"))?;
        if Self::find(addons)? != *self {
            return Err(io::Error::other("The installation changed. Review it again."));
        }
        if !Process::matching("Wow.exe")?.is_empty() {
            return Err(io::Error::other("Close WoW first."));
        }
        self.apply(agent_addons, erase_saves)
    }

    fn apply(&self, agent_addons: bool, erase_saves: bool) -> io::Result<()> {
        for folder in &self.folders {
            if !plain(folder)? || !marked(folder)? {
                return Err(io::Error::other(format!("Ownership changed at {}", folder.display())));
            }
            check_tree(folder)?;
        }
        if erase_saves {
            for (file, _) in &self.saved { fs::remove_file(file)?; }
        }
        for folder in &self.folders {
            // Keep proof of ownership through every fallible content removal.
            for item in fs::read_dir(folder)? {
                let item = item?;
                if item.file_name() == OWNER { continue }
                if item.file_type()?.is_dir() { fs::remove_dir_all(item.path())?; }
                else { fs::remove_file(item.path())?; }
            }
            fs::remove_file(folder.join(OWNER))?;
            fs::remove_dir(folder)?;
        }
        if agent_addons {
            for folder in self.agent_addons.iter().flat_map(|(_, folders)| folders) {
                if plain(folder)? { fs::remove_dir_all(folder)?; }
            }
        }
        if self.startup.is_some() { crate::platform::set_autostart(None)?; }
        Ok(())
    }
}

/// The saved data of the addons in `folders` (`<folder>.lua`, and the game's
/// `.bak` copies) in every SavedVariables folder of the install: per account,
/// and per character.
fn saved_data(addons: &Path, folders: &std::collections::BTreeSet<PathBuf>) -> io::Result<Vec<(PathBuf, PathBuf)>> {
    let Some(accounts) = addons.parent().and_then(Path::parent).map(|root| root.join("WTF").join("Account")) else {
        return Ok(Vec::new());
    };
    let mut places = Vec::new();
    for account in children(&accounts)? {
        places.push(account.join("SavedVariables"));
        for realm in children(&account)? {
            for character in children(&realm)? {
                places.push(character.join("SavedVariables"));
            }
        }
    }
    let mut files = Vec::new();
    for place in places {
        if !plain(&place)? { continue }
        for file in fs::read_dir(&place)? {
            let file = file?;
            if !file.file_type()?.is_file() { continue }
            let name = file.file_name().to_string_lossy().to_string();
            let addon = name.strip_suffix(".lua.bak").or_else(|| name.strip_suffix(".lua"));
            if let Some(owner) = addon.map(|name| addons.join(name)).filter(|path| folders.contains(path)) {
                files.push((file.path(), owner));
            }
        }
    }
    Ok(files)
}

fn children(dir: &Path) -> io::Result<Vec<PathBuf>> {
    let mut dirs = Vec::new();
    if plain(dir)? {
        for entry in fs::read_dir(dir)? {
            let entry = entry?;
            if entry.file_type()?.is_dir() && !linked(&entry.metadata()?) { dirs.push(entry.path()); }
        }
    }
    Ok(dirs)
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
        let stage = addons.join(OWNER);
        fs::create_dir_all(addons.join("Polestar")).unwrap();
        fs::create_dir(&stage).unwrap();
        let foreign = stage.join("other");
        fs::write(&foreign, "untouched").unwrap();
        assert!(Install::open_in(&addons, &root, &[]).is_err());
        assert_eq!(fs::read_to_string(&foreign).unwrap(), "untouched");
        fs::remove_file(foreign).unwrap();
        // Stopped between making the staging directory and marking it.
        let install = Install::open_in(&addons, &root, &[]).unwrap();
        let kept = install.claim("WowCompanion").unwrap();
        let retired = install.claim("WowCompanion_Wheel").unwrap();
        let save = root.join("WTF/Account/Test/SavedVariables/WowCompanion_Wheel.lua");
        fs::create_dir_all(save.parent().unwrap()).unwrap();
        fs::write(&save, "WheelDB = {}").unwrap();
        let preview = Changes::find_in(Some(&addons), &fs::read_to_string(root.join("changes.txt")).unwrap(), "", None).unwrap();
        install.retire(std::slice::from_ref(&kept)).unwrap();
        assert!(!retired.exists());
        fs::create_dir(&retired).unwrap();
        install.retire(&[kept]).unwrap();
        assert!(retired.is_dir() && addons.join("Polestar").is_dir());
        // An interrupted staging operation is reconciled by the next owner of the lock.
        let unfinished = install.stage().unwrap();
        fs::create_dir(&unfinished).unwrap();
        drop(install);
        drop(Install::open_in(&addons, &root, &[]).unwrap());
        assert!(!unfinished.exists());
        assert!(preview.apply(false, false).is_err());
        assert!(retired.is_dir() && save.is_file());
        fs::remove_dir_all(&root).unwrap();
    }

    #[test]
    fn collisions_refuse_the_whole_plan_and_uninstall_preserves_saves_by_default() {
        let root = std::env::temp_dir().join(format!("wc-preserve-{}", std::process::id()));
        let mut saves = Vec::new();
        let plan = ["First".into(), "Harvest".into()];
        for client in ["One", "Two"] {
            let game = root.join(client);
            let addons = game.join("Interface/AddOns");
            let harvest = addons.join("Harvest");
            fs::create_dir_all(&harvest).unwrap();
            fs::write(harvest.join("local.lua"), "original").unwrap();
            for scope in ["A", "B/Realm/Hero"] {
                let dir = game.join("WTF/Account").join(scope).join("SavedVariables");
                fs::create_dir_all(&dir).unwrap();
                for file in ["Harvest.lua", "Harvest.lua.bak"] {
                    saves.push(dir.join(file));
                    fs::write(dir.join(file), "mine").unwrap();
                }
            }
            assert!(Install::open_in(&addons, &root, &plan).is_err());
            assert!(!addons.join("First").exists() && !harvest.join(OWNER).exists());
            assert_eq!(fs::read(harvest.join("local.lua")).unwrap(), b"original");
            fs::rename(&harvest, game.join("moved")).unwrap();
            let install = Install::open_in(&addons, &root, &plan).unwrap();
            install.claim("Harvest").unwrap();
            if client == "One" { install.retire(&[]).unwrap(); }
        }
        let inventory = fs::read_to_string(root.join("changes.txt")).unwrap();
        let review = || Changes::find_in(None, &inventory, "", None).unwrap();
        assert_eq!(review().saved.len(), 8);
        review().apply(false, false).unwrap();
        for file in &saves { assert_eq!(fs::read(file).unwrap(), b"mine"); }
        review().apply(false, true).unwrap();
        assert!(saves.iter().all(|file| !file.exists()));
        fs::remove_dir_all(root).unwrap();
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
        let changes = Changes::find_in(Some(&addons), &ledger, r#"[{"folders":["Polestar","../x"],"name":"Polestar"}]"#, Some(data.clone())).unwrap();
        assert_eq!(changes.folders.len(), 4);
        assert_eq!(changes.saved.len(), 4);
        assert_eq!(changes.agent_addons, vec![("Polestar".to_string(), vec![addons.join("Polestar")])]);
        changes.apply(false, true).unwrap();
        assert!(addons.join("Polestar").is_dir());
        assert!(data.exists());
        let mut remaining = changes;
        remaining.folders.clear();
        remaining.apply(true, false).unwrap();
        assert!(!addons.join("Polestar").exists());
        // not in the ledger: someone else's, or one of the suite placed by hand
        assert!(addons.join("SomeoneElses").is_dir() && addons.join("SimpleController_Bars").is_dir());
        assert!(!addons.join("WowCompanion").exists() && !addons.join("Harvest").exists());
        assert!(saved.join("Other.lua").exists() && saved.join("SimpleController_Bars.lua").exists());
        assert!(!saved.join("WowCompanion.lua").exists() && !saved.join("Harvest.lua").exists());
        fs::remove_dir_all(root).unwrap();
    }
}
