//! Read the installed addon without a checkout or a running game.
#[path = "../shared/config.rs"]
mod config;
#[path = "../shared/receipts.rs"]
mod receipts;
#[path = "../shared/stamp.rs"]
mod stamp;

use serde_json::{Value, json};
use std::{fs, io, path::{Component, Path}};

pub fn status() -> io::Result<Value> {
    report(&config::resolve_dir()?)
}

pub fn report(data: &Path) -> io::Result<Value> {
    let path = data.join(config::SETTINGS_FILE);
    let settings = fs::read_to_string(&path).and_then(|s| config::parse(&s))
        .map_err(|err| io::Error::other(format!("{}: {err}", path.display())))?;
    let addons = settings.get("addons").map(Path::new).filter(|p| p.is_absolute())
        .ok_or_else(|| io::Error::other(format!("{} needs an absolute addons folder", path.display())))?;
    let commit = match installed(addons, data) {
        Err(err) if err.kind() == io::ErrorKind::NotFound => None,
        result => result.map_err(|err| io::Error::other(format!("{}: {err}", addons.display())))?,
    };
    Ok(match commit {
        Some(id) => json!({"live": [id], "working": true, "line": format!("Installed {}", &id[..10])}),
        None => json!({"live": [], "working": false, "line": "Missing or incomplete install"}),
    })
}

fn installed(addons: &Path, data: &Path) -> io::Result<Option<String>> {
    let build = stamp::read(addons)?;
    let commit = stamp::commit(&build)?;
    let inventory = fs::read(addons.join(stamp::LINK).join(stamp::INVENTORY))?;
    if stamp::build_id(commit, &inventory) != build {
        return Err(io::Error::other("install inventory does not match the stamped build"));
    }
    let files: Vec<receipts::Entry> = serde_json::from_slice(&inventory)?;
    if files.is_empty() || files.iter().any(|(p, _)| p.as_os_str().is_empty() || p.components().any(|c| !matches!(c, Component::Normal(_)))) {
        return Err(io::Error::other("invalid install inventory"));
    }
    let mut receipts = receipts::Receipts::load(&data.join(receipts::CACHE));
    for (path, content) in files {
        let path = addons.join(path);
        let meta = fs::symlink_metadata(&path)
            .map_err(|err| io::Error::new(err.kind(), format!("{}: {err}", path.display())))?;
        if !meta.is_file() { return Ok(None); }
        if let receipts::Content::Fixed(hash) = content && !receipts.matches(&path, hash)
            .map_err(|err| io::Error::other(format!("{}: {err}", path.display())))? {
            return Ok(None);
        }
    }
    // An install may have started while the files were being checked.
    if stamp::read(addons)? != build {
        return Err(io::Error::other("install changed while checking it"));
    }
    Ok(Some(commit.to_owned()))
}
