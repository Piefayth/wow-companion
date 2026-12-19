//! A run shares one immutable pack. Simulator-derived files and CASC assets have independent keys.
use super::{Result, extract, fixtures, ui};
use crate::installation;
use anyhow::Context;
use std::{
    fs::{self, File},
    path::{Path, PathBuf},
    sync::LazyLock,
};
use wc_casc::Build;

struct Inputs {
    build: Build,
    ui: ui::Sources,
    data: PathBuf,
    census: PathBuf,
    tables: Vec<PathBuf>,
}

fn fingerprint(parts: &[&[u8]], files: impl IntoIterator<Item = PathBuf>) -> Result<String> {
    let mut hash = blake3::Hasher::new();
    for part in parts {
        hash.update(blake3::hash(part).as_bytes());
    }
    for path in files {
        crate::record::file(&path);
        hash.update(blake3::hash(path.file_name().unwrap().as_encoded_bytes()).as_bytes());
        hash.update(
            blake3::hash(&fs::read(&path).with_context(|| path.display().to_string())?).as_bytes(),
        );
    }
    Ok(hash.finalize().to_hex().to_string())
}

#[test]
fn identity_includes_code_and_input_contents() -> Result<()> {
    let path = std::env::temp_dir().join(format!("wowsim-input-{}", std::process::id()));
    let key = |code: &[u8]| fingerprint(&[b"same build", code], [path.clone()]);
    fs::write(&path, "first")?;
    let original = key(b"extract")?;
    assert_eq!(original, key(b"extract")?);
    assert_ne!(original, key(b"changed")?);
    fs::write(&path, "other")?;
    assert_ne!(original, key(b"extract")?);
    fs::remove_file(&path)?;
    assert!(key(b"extract").is_err());
    Ok(())
}

impl Inputs {
    fn load() -> Result<Self> {
        let build = installation::build()?;
        let ui = ui::Sources::load()?;
        let data = installation::gamedata(&build.version)?;
        let tables = fixtures::tables(&data, &build.version)?;
        let census = fixtures::census()?;
        Ok(Self {
            build,
            ui,
            data,
            census,
            tables,
        })
    }

    fn assets_key(&self) -> Result<String> {
        fingerprint(
            &[
                self.build.key.as_bytes(),
                self.build.version.as_bytes(),
                include_bytes!("extract.rs"),
                include_bytes!("fixtures.rs"),
                include_bytes!("../assets/format.rs"),
                include_bytes!("../installation.rs"),
                &wc_casc::decoder_id(),
                include_bytes!("../../Cargo.lock"),
            ],
            self.tables.iter().chain([&self.census]).cloned(),
        )
    }

    fn docs_key(&self) -> Result<String> {
        fingerprint(
            &[
                include_bytes!("ui.rs"),
                include_bytes!("documentation.lua"),
                include_bytes!("fonts.lua"),
                include_bytes!("../assets.rs"),
                include_bytes!("../boot.rs"),
                include_bytes!("../tree.rs"),
                include_bytes!("../vm.rs"),
                include_bytes!("../offline/mod.rs"),
                include_bytes!("../api.rs"),
                include_bytes!("../widgets.lua"),
                include_bytes!("../secure.lua"),
                include_bytes!("../world.lua"),
                include_bytes!("../inventory.lua"),
                include_bytes!("../menu.lua"),
                include_bytes!("../../Cargo.lock"),
                ui::ENGINE.as_bytes(),
            ],
            self.ui.files().cloned(),
        )
    }

    fn write(&self, old: &[PathBuf], assets: &str, docs: &str, tmp: &Path) -> Result<()> {
        if let Some(source) = old
            .iter()
            .find(|p| keys(p).is_some_and(|(key, _)| key == assets))
        {
            link_assets(source, tmp)?;
        } else {
            extract::assets(&self.build, &self.data, &self.census, tmp)?;
            if self.assets_key()? != assets || installation::build()?.key != self.build.key {
                return Err("client inputs changed during WoWSim extraction".into());
            }
        }
        if let Some(source) = old
            .iter()
            .find(|p| keys(p).is_some_and(|(_, key)| key == docs))
        {
            for file in ui::OUTPUTS {
                fs::hard_link(source.join(file), tmp.join(file))?;
            }
        } else {
            ui::extract(&self.ui, tmp)?;
            if self.docs_key()? != docs {
                return Err("UI sources changed during WoWSim extraction".into());
            }
        }
        Ok(())
    }
}

fn link_assets(from: &Path, to: &Path) -> Result<()> {
    for entry in fs::read_dir(from)? {
        let entry = entry?;
        let dest = to.join(entry.file_name());
        if entry.file_type()?.is_dir() {
            fs::create_dir(&dest)?;
            link_assets(&entry.path(), &dest)?;
        } else if !ui::OUTPUTS.iter().any(|name| entry.file_name() == *name) {
            fs::hard_link(entry.path(), dest)?;
        }
    }
    Ok(())
}

fn keys(dir: &Path) -> Option<(&str, &str)> {
    dir.file_name()?.to_str()?.split_once('-')
}

// Only directories published by WoWSim are eligible for reclamation.
fn generations(root: &Path) -> Result<Vec<PathBuf>> {
    let digest = |s: &str| s.len() == 64 && s.bytes().all(|b| b.is_ascii_hexdigit());
    let mut old = vec![];
    for entry in fs::read_dir(root)? {
        let entry = entry?;
        let path = entry.path();
        let name = entry.file_name();
        if (name.to_str().is_some_and(digest)
            || keys(&path).is_some_and(|(a, b)| digest(a) && digest(b)))
            && entry.file_type()?.is_dir()
            && path.with_extension("lock").is_file()
            && path.join("native.json").is_file()
        {
            old.push(path);
        }
    }
    Ok(old)
}

fn lock_file(path: &Path) -> std::io::Result<File> {
    File::options()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(path)
}

// The runner's temporary directory outlives all of its children, including gaps
// between test binaries. Standalone simulators hold their own shared file lock.
fn retire(root: &Path, old: &[PathBuf], current: &Path, run: Option<&Path>) -> Result<()> {
    let list = root.join("wowsim-runs.json");
    let previous: Vec<PathBuf> = if list.try_exists()? {
        serde_json::from_slice(&fs::read(&list)?)?
    } else {
        vec![]
    };
    let mut live = vec![];
    let mut runs = vec![];
    for path in previous {
        if !path.with_file_name("live").try_exists()? {
            continue;
        }
        match fs::read_to_string(&path) {
            Ok(pack) => {
                live.push(PathBuf::from(pack));
                runs.push(path);
            }
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => (),
            Err(e) => return Err(e.into()),
        }
    }
    if let Some(path) = run {
        runs.push(path.to_owned());
    }
    let tmp = root.join("wowsim-runs.part");
    fs::write(&tmp, serde_json::to_vec(&runs)?)?;
    fs::rename(tmp, list)?;
    for path in old {
        if path == current || live.contains(path) {
            continue;
        }
        let lock = path.with_extension("lock");
        let file = lock_file(&lock)?;
        match file.try_lock() {
            Ok(()) => (),
            Err(std::fs::TryLockError::WouldBlock) => continue,
            Err(std::fs::TryLockError::Error(e)) => return Err(e.into()),
        }
        fs::remove_dir_all(path)?;
        drop(file);
        fs::remove_file(lock)?;
    }
    Ok(())
}

fn publish(root: &Path, run: Option<&Path>) -> Result<(PathBuf, File)> {
    fs::create_dir_all(root)?;
    let writer = lock_file(&root.join("wowsim-publish.lock"))?;
    writer.lock()?;
    if let Some(selected) = selected(run)? {
        return Ok(selected);
    }
    let inputs = Inputs::load()?;
    let assets = inputs.assets_key()?;
    let docs = inputs.docs_key()?;
    let dir = root.join(format!("{assets}-{docs}"));
    let old = generations(root)?;
    if !dir.is_dir() {
        let tmp = root.join("wowsim-pack.part");
        if tmp.try_exists()? {
            fs::remove_dir_all(&tmp)?;
        }
        fs::create_dir(&tmp)?;
        let result = inputs
            .write(&old, &assets, &docs, &tmp)
            .and_then(|()| Ok(fs::rename(&tmp, &dir)?));
        if let Err(error) = result {
            let _ = fs::remove_dir_all(&tmp);
            return Err(error);
        }
    }
    let active = open(dir)?;
    retire(root, &old, &active.0, run)?;
    if let Some(path) = run {
        let tmp = path.with_extension("part");
        fs::write(&tmp, active.0.to_str().context("non-UTF8 pack path")?)?;
        fs::rename(tmp, path)?;
    }
    Ok(active)
}

fn open(dir: PathBuf) -> Result<(PathBuf, File)> {
    if !dir.is_dir() {
        return Err(format!("missing WoWSim pack {}", dir.display()).into());
    }
    let lock = lock_file(&dir.with_extension("lock"))?;
    lock.lock_shared()?;
    Ok((dir, lock))
}

fn selected(run: Option<&Path>) -> Result<Option<(PathBuf, File)>> {
    let Some(path) = run else { return Ok(None) };
    match fs::read_to_string(path) {
        Ok(dir) => Ok(Some(open(dir.into())?)),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e.into()),
    }
}

fn resolve() -> Result<(PathBuf, File)> {
    let run = std::env::var_os("WC_WOWSIM_RUN").map(|dir| PathBuf::from(dir).join("pack"));
    if let Some(active) = selected(run.as_deref())? {
        return Ok(active);
    }
    let cache = std::env::var_os("WC_UI_CACHE")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            crate::offline::addon()
                .parent()
                .unwrap()
                .join("target/wowsim")
        });
    publish(&std::path::absolute(cache)?, run.as_deref())
}

pub fn cache_dir() -> Result<&'static Path> {
    static ACTIVE: LazyLock<std::result::Result<(PathBuf, File), String>> =
        LazyLock::new(|| resolve().map_err(|e| e.to_string()));
    ACTIVE
        .as_ref()
        .map(|(dir, _)| dir.as_path())
        .map_err(|message| message.clone().into())
}

#[test]
fn a_run_keeps_its_pack_across_processes_and_releases_it_for_cleanup() -> Result<()> {
    let root = std::env::temp_dir().join(format!("wowsim-packs-{}", std::process::id()));
    fs::create_dir(&root)?;
    let run = root.join("pack");
    let lease = root.join("live");
    fs::write(&lease, "")?;
    let assets = "a".repeat(64);
    let old = root.join(format!("{assets}-{}", "b".repeat(64)));
    let next = root.join(format!("{assets}-{}", "c".repeat(64)));
    fs::create_dir_all(old.join("fonts"))?;
    fs::write(old.join("native.json"), b"{}")?;
    fs::write(old.join("fonts/test.ttf"), "font")?;
    fs::write(old.join("enums.json"), "old UI")?;
    fs::create_dir(&next)?;
    link_assets(&old, &next)?;
    assert_eq!(fs::read(next.join("fonts/test.ttf"))?, b"font");
    assert!(!next.join("enums.json").exists());
    drop(open(old.clone())?);
    retire(&root, &[], &old, Some(&run))?;
    fs::write(&run, old.to_str().unwrap())?;
    let packs = generations(&root)?;
    assert_eq!(packs, [old.clone()]);
    retire(&root, &packs, &next, None)?;
    let (path, reader) = publish(&root, Some(&run))?;
    assert_eq!(path, old);
    fs::remove_file(lease)?;
    retire(&root, &packs, &next, None)?;
    assert!(old.is_dir());
    drop(reader);
    retire(&root, &packs, &next, None)?;
    assert!(!old.exists() && !old.with_extension("lock").exists());
    assert_eq!(fs::read(next.join("fonts/test.ttf"))?, b"font");
    fs::remove_dir_all(root)?;
    Ok(())
}
