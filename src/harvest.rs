//! Harvest's journal (addon/Harvest), copied off the game's save for good. A chunk
//! in `HarvestDB.chunks` is closed and never changed, so each one not copied yet is
//! written to `%LOCALAPPDATA%\wow-companion\harvest\<install>\<n>.txt` (beside, then
//! renamed over, and read back to check), using the save reader's text representation.
//! This is the copies' one writer. The companion never edits the save:
//! `tools/harvest_archive.py --prune` takes copied chunks out of it offline with the game
//! closed, and tools/harvest.py then reads these copies in place of the pruned chunks. With
//! sharing enabled in `harvest.toml`, `tools/harvest_upload.py` sends unsent copies' bytes for
//! the selected install.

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

/// Copy the save's chunks not copied yet; gives how many it copied. Cheap otherwise:
/// called when a save lands.
pub(crate) fn keep(account: &crate::context::Account) -> Result<usize, String> {
    let Some(save) = account.save("Harvest").map_err(|e| e.to_string())? else { return Ok(0) };
    let base = wow_companion_settings::dir().ok_or("LOCALAPPDATA is not set")?;
    copy(&save, &base.join("harvest"))
}

/// The chunks of the save at `save` not in `store\<install>` yet, copied there.
fn copy(save: &Path, store: &Path) -> Result<usize, String> {
    let text = crate::savedvars::read(save).map_err(|e| e.to_string())?;
    let Some(db) = crate::savedvars::global(&text, "HarvestDB") else { return Ok(0) };
    let install = db.text_of("install");
    if install.is_empty() || !install.chars().all(|c| c.is_ascii_alphanumeric()) {
        return Err(format!("no install id to file the chunks under ({install})"));
    }
    let dir = store.join(&install);
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let mut copied = 0;
    for (n, chunk) in numbered(db.get("chunks")) {
        if !matches!(chunk, Lua::Text(_) | Lua::Bytes(_)) { continue }
        let path = dir.join(format!("{}.txt", n as u64));
        if path.exists() {
            continue;
        }
        let chunk = chunk.text();
        let part = path.with_extension("part");
        fs::write(&part, &chunk).map_err(|e| format!("{}: {e}", part.display()))?;
        if fs::read_to_string(&part).map_err(|e| e.to_string())? != chunk {
            return Err(format!("{}: read back differs", part.display()));
        }
        fs::rename(&part, &path).map_err(|e| format!("{}: {e}", path.display()))?;
        copied += 1;
    }
    Ok(copied)
}

/// A table's entries by number: `[n] = value`, and a bare entry (the game writes a
/// table numbered 1, 2, 3... as a list) by its place among the bare ones.
fn numbered(table: Option<&Lua>) -> Vec<(f64, &Lua)> {
    let mut bare = 0.0;
    let mut out = Vec::new();
    for (key, value) in table.map(Lua::entries).unwrap_or(&[]) {
        match key {
            None => {
                bare += 1.0;
                out.push((bare, value));
            }
            Some(key) => {
                if let Some(n) = key.number() {
                    out.push((n, value));
                }
            }
        }
    }
    out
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
    ["chunks"] = {
        "line1\nline2",
        [5] = "chunk five\twith tabs",
        [7] = "cut\226",
    },
}
"#;
        std::fs::write(&save, lua).unwrap();
        assert_eq!(super::copy(&save, &store), Ok(3));
        assert_eq!(super::copy(&save, &store), Ok(0));
        assert_eq!(std::fs::read_to_string(store.join("abc123").join("1.txt")).unwrap(), "line1\nline2");
        assert_eq!(std::fs::read_to_string(store.join("abc123").join("5.txt")).unwrap(), "chunk five\twith tabs");

        assert_eq!(std::fs::read_to_string(store.join("abc123/7.txt")).unwrap(), r"cut\226");

        let bad = base.join("Bad.lua");
        std::fs::write(&bad, "HarvestDB = { [\"install\"] = \"../escape\", [\"chunks\"] = { \"x\" } }\n").unwrap();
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
        let chunks = super::numbered(db.get("chunks"));
        assert!(!chunks.is_empty());
        assert_eq!(first, Ok(chunks.len()));
        assert_eq!(second, Ok(0));
        let dir = tmp.join(db.text_of("install"));
        for (n, chunk) in chunks {
            let n = n as u64;
            assert_eq!(std::fs::read_to_string(dir.join(format!("{n}.txt"))).unwrap(), chunk.text());
        }
        let _ = std::fs::remove_dir_all(&tmp);
    }
}
