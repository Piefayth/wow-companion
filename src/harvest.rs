//! Harvest's journal (addon/Harvest), copied off the game's save for good. A chunk
//! in `HarvestDB.chunks` is closed and never changed, so each one not copied yet is
//! written to `%LOCALAPPDATA%\wow-companion\harvest\<install>\<n>.txt` (beside, then
//! renamed over, and read back to check), using the save reader's text representation.
//! This is the copies' one writer. The companion never edits the save: after a copy it holds
//! `harvest` for the game (install, and `through`, the save's last chunk: every chunk the save
//! held is copied), and Harvest drops a chunk only once copied and covered by the Compendium's
//! checkpoint (Journal.lua's H.Copied, H.Covered); tools/harvest.py reads these copies in place
//! of dropped chunks. With sharing enabled in `harvest.toml`, `tools/harvest_upload.py` sends
//! unsent copies' bytes for the selected install.

use crate::savedvars::Lua;
use std::{
    fs,
    path::Path,
    sync::atomic::{AtomicBool, Ordering},
};

static UPLOADING: AtomicBool = AtomicBool::new(false);

/// Start at most one background upload pass at a time.
pub(crate) fn upload_pending() {
    if wow_companion_settings::harvest::token().is_none() {
        return;
    }
    if UPLOADING.swap(true, Ordering::AcqRel) {
        return;
    }
    std::thread::spawn(|| {
        let out = wow_companion_settings::tool("harvest_upload.py", &[]).output();
        match out {
            Ok(out) => {
                let stdout = String::from_utf8_lossy(&out.stdout);
                for line in stdout.lines().filter(|l| !l.trim().is_empty()) {
                    println!("  {line}");
                }
                let stderr = String::from_utf8_lossy(&out.stderr);
                for line in stderr.lines().filter(|l| !l.trim().is_empty()) {
                    eprintln!("  {line}");
                }
            }
            Err(err) => eprintln!("  harvest_upload: {err}"),
        }
        UPLOADING.store(false, Ordering::Release);
    });
}

/// What one copy did: the save's install, its last chunk's number (every chunk the save held is
/// copied through it), and how many chunks were new.
#[derive(Debug, PartialEq)]
pub(crate) struct Copied {
    install: String,
    generation: String,
    through: u64,
    root: u64,
    pub(crate) new: usize,
}

/// Confirm every retained chunk against the PC copy when a save lands.
pub(crate) fn keep(account: &crate::context::Account) -> Result<Option<Copied>, String> {
    let Some(save) = account.save("Harvest").map_err(|e| e.to_string())? else { return Ok(None) };
    let base = wow_companion_settings::dir().ok_or("LOCALAPPDATA is not set")?;
    copy(&save, &base.join("harvest"))
}

/// The game's `harvest`: how far this install's journal is copied.
impl Copied {
    pub(crate) fn message(self) -> std::io::Result<crate::message::Msg> {
        crate::wire::harvest(self.install, self.generation, self.through, self.root)
    }
}

/// The chunks of the save at `save` not in `store\<install>` yet, copied there.
fn copy(save: &Path, store: &Path) -> Result<Option<Copied>, String> {
    let text = crate::savedvars::read(save).map_err(|e| e.to_string())?;
    let Some(db) = crate::savedvars::global(&text, "HarvestDB") else { return Ok(None) };
    let install = db.text_of("install");
    if install.is_empty() || !install.chars().all(|c| c.is_ascii_alphanumeric()) {
        return Err(format!("no install id to file the chunks under ({install})"));
    }
    let through = integer(db.get("seq")).ok_or("invalid journal sequence")?;
    if through == 0 { return Ok(None) }
    let manifest = db.get("manifest").ok_or("missing journal manifest")?;
    let generation = manifest.text_of("generation");
    if generation.is_empty() || !generation.chars().all(|c| c.is_ascii_alphanumeric())
        || manifest.text_of("install") != install || integer(manifest.get("cut")) != Some(through)
    {
        return Err("incomplete journal manifest".into());
    }
    let root = integer(manifest.get("root")).ok_or("invalid journal root")?;
    let dir = store.join(&install);
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let mut copied = 0;
    for (n, chunk) in chunks(&db, through)? {
        let path = dir.join(format!("{n}.txt"));
        let chunk = chunk.text();
        if path.try_exists().map_err(|e| e.to_string())? {
            if fs::read_to_string(&path).map_err(|e| e.to_string())? != chunk {
                return Err(format!("{}: conflicting copy", path.display()));
            }
            continue;
        }
        let part = path.with_extension("part");
        fs::write(&part, &chunk).map_err(|e| format!("{}: {e}", part.display()))?;
        if fs::read_to_string(&part).map_err(|e| e.to_string())? != chunk {
            return Err(format!("{}: read back differs", part.display()));
        }
        fs::rename(&part, &path).map_err(|e| format!("{}: {e}", path.display()))?;
        copied += 1;
    }
    Ok(Some(Copied { install, generation, through, root, new: copied }))
}

fn integer(value: Option<&Lua>) -> Option<u64> {
    value.and_then(Lua::number)
        .filter(|n| n.fract() == 0.0 && (0.0..=crate::wire::UINT as f64).contains(n))
        .map(|n| n as u64)
}

/// Only bare entries advance Lua's implicit list index. Explicit keys can follow a dropped prefix.
fn chunks(db: &Lua, through: u64) -> Result<Vec<(u64, &Lua)>, String> {
    let Some(Lua::Table(entries)) = db.get("chunks") else { return Err("missing journal chunks".into()) };
    let mut bare = 0;
    entries.iter().map(|(key, value)| {
        let n = match key {
            None => { bare += 1; bare }
            Some(key) => integer(Some(key)).ok_or("invalid chunk index")?,
        };
        if !(1..=through).contains(&n) || !matches!(value, Lua::Text(_) | Lua::Bytes(_)) {
            return Err(format!("invalid chunk {n}"));
        }
        Ok((n, value))
    }).collect()
}

#[cfg(test)]
mod tests {
    /// Synthetic SavedVariables fixture that always runs (including CI without a local game):
    /// copies list and keyed chunks including incomplete UTF-8, skips on repeat,
    /// and rejects an invalid install id.
    #[test]
    fn copies_synthetic_chunks_once() {
        let base = std::env::temp_dir().join(format!("harvest-synth-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&base);
        std::fs::create_dir_all(&base).unwrap();
        let save = base.join("Harvest.lua");
        let store = base.join("store");
        let lua = r#"HarvestDB = {
    ["install"] = "abc123",
    ["seq"] = 7,
    ["manifest"] = { ["install"] = "abc123", ["generation"] = "g1", ["cut"] = 7, ["root"] = 123 },
    ["chunks"] = {
        "line1\nline2",
        [5] = "chunk five\twith tabs",
        [7] = "cut\226",
    },
}
"#;
        std::fs::write(&save, lua).unwrap();
        let copied = |new| Ok(Some(super::Copied { install: "abc123".into(), generation: "g1".into(), through: 7, root: 123, new }));
        assert_eq!(super::copy(&save, &store), copied(3));
        assert_eq!(super::copy(&save, &store), copied(0));
        assert_eq!(std::fs::read_to_string(store.join("abc123").join("1.txt")).unwrap(), "line1\nline2");
        assert_eq!(std::fs::read_to_string(store.join("abc123").join("5.txt")).unwrap(), "chunk five\twith tabs");

        assert_eq!(std::fs::read_to_string(store.join("abc123/7.txt")).unwrap(), r"cut\226");

        for invalid in [lua.replace("chunks", "missing"), lua.replace("[7]", "[8]"), lua.replace("[5]", "[1.5]")] {
            std::fs::write(&save, invalid).unwrap();
            assert!(super::copy(&save, &store).is_err());
        }
        std::fs::write(&save, lua).unwrap();
        std::fs::write(store.join("abc123/7.txt"), "conflict").unwrap();
        assert!(super::copy(&save, &store).unwrap_err().contains("conflicting copy"));

        let bad = base.join("Bad.lua");
        std::fs::write(&bad, "HarvestDB = { [\"install\"] = \"../escape\", [\"seq\"] = 1, [\"chunks\"] = { \"x\" } }\n").unwrap();
        assert!(super::copy(&bad, &store).is_err());
        let _ = std::fs::remove_dir_all(&base);
    }

    /// The real save, when this PC has one: every chunk copied once, byte for byte as
    /// the save's decoded text, and a second run copies nothing.
    #[test]
    fn copies_the_real_save_once() {
        let Some(addons) = wow_companion_settings::Settings::load().get("addons").map(std::path::PathBuf::from) else { return };
        let Some(save) = crate::context::saved_variables(&addons, "Harvest") else { return };
        let tmp = std::env::temp_dir().join(format!("harvest-keep-{}", std::process::id()));
        let first = super::copy(&save, &tmp);
        let second = super::copy(&save, &tmp);
        let db = crate::savedvars::global(&crate::savedvars::read(&save).unwrap(), "HarvestDB").unwrap();
        let through = super::integer(db.get("seq")).unwrap();
        let chunks = super::chunks(&db, through).unwrap();
        assert_eq!(first.map(|c| c.map(|c| c.new)), Ok((through > 0).then_some(chunks.len())));
        assert_eq!(second.map(|c| c.map(|c| c.new)), Ok((through > 0).then_some(0)));
        let dir = tmp.join(db.text_of("install"));
        for (n, chunk) in chunks {
            assert_eq!(std::fs::read_to_string(dir.join(format!("{n}.txt"))).unwrap(), chunk.text());
        }
        let _ = std::fs::remove_dir_all(&tmp);
    }
}
