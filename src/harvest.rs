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
    collections::{BTreeMap, HashMap},
    fs, io,
    path::{Path, PathBuf},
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

/// Newest SavedVariables file for `addon` across all accounts (`WTF\Account\*\SavedVariables\{addon}.lua`),
/// matching `tools/saves.py` (`newest`, rejecting ties).
pub(crate) fn newest_save(addon: &str) -> io::Result<Option<PathBuf>> {
    let Some(client) = crate::items::gamedata::client_dir() else {
        return Ok(None);
    };
    let account_dir = client.join("WTF").join("Account");
    let entries = match fs::read_dir(&account_dir) {
        Ok(e) => e,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(e),
    };
    let mut found: Vec<(std::time::SystemTime, PathBuf)> = Vec::new();
    let filename = format!("{addon}.lua");
    for entry in entries {
        let entry = entry?;
        if !entry.file_type()?.is_dir() {
            continue;
        }
        let path = entry.path().join("SavedVariables").join(&filename);
        if path.is_file() {
            found.push((fs::metadata(&path)?.modified()?, path));
        }
    }
    if found.is_empty() {
        return Ok(None);
    }
    found.sort_by(|a, b| b.0.cmp(&a.0));
    if found.len() > 1 && found[0].0 == found[1].0 {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            format!("ambiguous account: simultaneous {addon} saves"),
        ));
    }
    Ok(Some(found.swap_remove(0).1))
}

#[derive(Clone, Debug)]
pub(crate) struct VendorOffer {
    pub(crate) price: Option<i64>,
    pub(crate) stack: Option<i64>,
    pub(crate) stock: Option<i64>,
    pub(crate) has_items: bool,
    pub(crate) has_currencies: bool,
}

#[derive(Clone, Debug)]
pub(crate) struct TrainerOffer {
    pub(crate) rank: Option<i64>,
    pub(crate) state: Option<String>,
}

pub(crate) struct HarvestLists {
    pub(crate) vendors: Vec<(i64, BTreeMap<i64, VendorOffer>)>,
    pub(crate) trainers: BTreeMap<i64, BTreeMap<i64, TrainerOffer>>,
}

/// Vendors (in journal encounter order) and trainers `{npc -> {spell -> TrainerOffer}}`
/// from the player's Harvest journal (save + archived chunks, matching `harvest.py:vendors`/`trainers`).
pub(crate) fn vendors_and_trainers() -> io::Result<HarvestLists> {
    let Some(save_path) = newest_save("Harvest")? else {
        return Ok(HarvestLists { vendors: Vec::new(), trainers: BTreeMap::new() });
    };
    let base = crate::items::gamedata::home_dir()?;
    vendors_and_trainers_from(&save_path, &base.join("harvest"))
}

pub(crate) fn vendors_and_trainers_from(
    save_path: &Path,
    archive_root: &Path,
) -> io::Result<HarvestLists> {
    let text = crate::savedvars::read(save_path)?;
    let Some(db) = crate::savedvars::global(&text, "HarvestDB") else {
        return Ok(HarvestLists { vendors: Vec::new(), trainers: BTreeMap::new() });
    };
    let install = db.text_of("install");
    let mut chunks: BTreeMap<u64, String> = BTreeMap::new();
    for (n, val) in numbered(db.get("chunks")) {
        if matches!(val, Lua::Text(_) | Lua::Bytes(_)) {
            chunks.insert(n as u64, val.text());
        }
    }
    if !install.is_empty() {
        let dir = archive_root.join(&install);
        if let Ok(entries) = fs::read_dir(&dir) {
            for entry in entries {
                let path = entry?.path();
                if path.extension().is_some_and(|e| e == "txt")
                    && let Some(stem) = path.file_stem().and_then(|s| s.to_str())
                    && let Ok(n) = stem.parse::<u64>()
                    && stem == n.to_string()
                    && !chunks.contains_key(&n)
                {
                    let raw = fs::read(&path)?;
                    chunks.insert(n, String::from_utf8_lossy(&raw).into_owned());
                }
            }
        }
    }
    // Live open chunk if present (harvest.py includes `db.get("open")`? No, harvest.py reads `journal_chunks` only:
    // closed chunks 0..=seq in `chunks`, matching `tools/harvest.py` (`read()`).
    let texts: Vec<&str> = chunks.values().map(String::as_str).collect();
    Ok(parse_vendors_and_trainers(&texts))
}

/// Column indices for the subset of Harvest journal lines needed by `vendors()` and `trainers()`,
/// derived directly from `addon/Harvest/Model.lua`'s `journalSchema`.
fn vendor_cols(schema: u32) -> &'static [&'static str] {
    if schema <= 2 {
        &["npc", "map", "x", "y", "filtered", "hid", "rows"]
    } else if schema <= 11 {
        &["npc", "map", "x", "y", "hid", "rows"]
    } else if schema <= 15 {
        &["npc", "map", "x", "y", "hid", "rows", "reaction"]
    } else {
        &["npc", "map", "x", "y", "hid", "rows", "reaction", "repair"]
    }
}

fn trainer_cols(schema: u32) -> &'static [&'static str] {
    if schema <= 11 {
        &["npc", "map", "x", "y", "filtered", "hid", "rows"]
    } else if schema <= 16 {
        &["npc", "map", "x", "y", "filtered", "hid", "rows", "reaction"]
    } else {
        &["npc", "map", "x", "y", "filtered", "hid", "rows", "reaction", "type"]
    }
}

fn parse_opt_int(word: &str) -> Option<i64> {
    if word == "-" || word.is_empty() {
        None
    } else {
        word.parse::<i64>().ok()
    }
}

fn parse_opt_bool(word: &str) -> Option<bool> {
    match word {
        "1" => Some(true),
        "0" => Some(false),
        _ => None,
    }
}

fn non_empty_table(word: &str, schema: u32) -> bool {
    !(word == "." || (word == "-" && schema < 12) || word == "-")
}

pub(crate) fn parse_vendors_and_trainers(chunks: &[&str]) -> HarvestLists {
    let mut v_out: BTreeMap<i64, BTreeMap<i64, VendorOffer>> = BTreeMap::new();
    let mut v_order: Vec<i64> = Vec::new();
    let mut t_out: BTreeMap<i64, BTreeMap<i64, TrainerOffer>> = BTreeMap::new();
    // (npc, ident, trainer_type) -> {reaction -> money}
    let mut v_by: HashMap<(i64, i64), HashMap<Option<i64>, i64>> = HashMap::new();
    let mut t_by: HashMap<(i64, String, Option<String>), HashMap<Option<i64>, i64>> = HashMap::new();

    let mut react: HashMap<i64, i64> = HashMap::new();

    for text in chunks {
        let mut schema: u32 = 1;
        for line in text.split('\n') {
            if line.is_empty() {
                continue;
            }
            let mut parts = line.split(' ');
            let _dt = parts.next();
            let Some(kind) = parts.next() else { continue };
            match kind {
                "session" => {
                    react.clear();
                    schema = 1;
                    for word in parts {
                        if let Some((k, v)) = word.split_once('=')
                            && k == "schema"
                            && let Ok(s) = v.parse::<u32>()
                        {
                            schema = s;
                        }
                    }
                }
                "unit" => {
                    // Across every schema 1..=33, `unit` has `via` at 0, `npc` at 1, `level` at 2, `class` at 3, `reaction` at 4.
                    let words: Vec<&str> = parts.collect();
                    if let (Some(npc), Some(r)) = (
                        words.get(1).and_then(|w| parse_opt_int(w)),
                        words.get(4).and_then(|w| parse_opt_int(w)),
                    ) {
                        react.insert(npc, r);
                    }
                }
                "vendor" => {
                    let cols = vendor_cols(schema);
                    let words: Vec<&str> = parts.collect();
                    let get = |name: &str| -> Option<&str> {
                        cols.iter().position(|&c| c == name).and_then(|i| words.get(i).copied())
                    };
                    let Some(npc) = get("npc").and_then(parse_opt_int) else { continue };
                    let Some(rows_word) = get("rows") else { continue };
                    if rows_word == "-" && schema >= 12 {
                        continue;
                    }
                    let reaction = get("reaction").and_then(parse_opt_int).or_else(|| react.get(&npc).copied());
                    let hid = get("hid").and_then(parse_opt_int).unwrap_or(0);
                    let whole = hid == 0;
                    let mut rows_map = if whole { BTreeMap::new() } else { v_out.remove(&npc).unwrap_or_default() };
                    if rows_word != "." && rows_word != "-" {
                        for row_s in rows_word.split(',') {
                            // ROWS.vendor = item, price, stack, stock, usable, items, currencies, purchasable, queststart
                            let f: Vec<&str> = row_s.split('/').collect();
                            let Some(item) = f.first().and_then(|w| parse_opt_int(w)) else { continue };
                            let price = f.get(1).and_then(|w| parse_opt_int(w));
                            let stack = f.get(2).and_then(|w| parse_opt_int(w));
                            let stock = f.get(3).and_then(|w| parse_opt_int(w));
                            let has_items = f.get(5).is_some_and(|w| non_empty_table(w, schema));
                            let has_currencies = f.get(6).is_some_and(|w| non_empty_table(w, schema));
                            let seen = v_by.entry((npc, item)).or_default();
                            if let Some(p) = price {
                                seen.insert(reaction, p);
                            }
                            let max_price = seen.values().copied().max();
                            rows_map.insert(item, VendorOffer { price: max_price, stack, stock, has_items, has_currencies });
                        }
                    }
                    if !v_out.contains_key(&npc) && !v_order.contains(&npc) {
                        v_order.push(npc);
                    }
                    v_out.insert(npc, rows_map);
                }
                "trainer" => {
                    let cols = trainer_cols(schema);
                    let words: Vec<&str> = parts.collect();
                    let get = |name: &str| -> Option<&str> {
                        cols.iter().position(|&c| c == name).and_then(|i| words.get(i).copied())
                    };
                    let Some(npc) = get("npc").and_then(parse_opt_int) else { continue };
                    let Some(rows_word) = get("rows") else { continue };
                    if rows_word == "-" && schema >= 12 {
                        continue;
                    }
                    let reaction = get("reaction").and_then(parse_opt_int).or_else(|| react.get(&npc).copied());
                    let hid = get("hid").and_then(parse_opt_int).unwrap_or(0);
                    let filtered = get("filtered").and_then(parse_opt_bool);
                    let ttype = get("type").filter(|&w| w != "-").map(str::to_owned);
                    let whole = hid == 0 && filtered == Some(false);
                    let mut rows_map = if whole { BTreeMap::new() } else { t_out.remove(&npc).unwrap_or_default() };
                    if rows_word != "." && rows_word != "-" {
                        for row_s in rows_word.split(',') {
                            // ROWS.trainer = spell, cost, level, rank, state, item
                            let f: Vec<&str> = row_s.split('/').collect();
                            let spell = f.first().and_then(|w| parse_opt_int(w));
                            let cost = f.get(1).and_then(|w| parse_opt_int(w));
                            let rank = f.get(3).and_then(|w| parse_opt_int(w));
                            let state = f.get(4).filter(|&&w| w != "-").map(|&w| w.to_owned());
                            let item = f.get(5).and_then(|w| parse_opt_int(w));
                            let ident = match spell {
                                Some(s) => s.to_string(),
                                None => format!("item:{}", item.map(|i| i.to_string()).unwrap_or_else(|| "None".into())),
                            };
                            let seen = t_by.entry((npc, ident, ttype.clone())).or_default();
                            if let Some(c) = cost {
                                seen.insert(reaction, c);
                            }
                            if let Some(spell_id) = spell {
                                rows_map.insert(spell_id, TrainerOffer { rank, state });
                            }
                        }
                    }
                    t_out.insert(npc, rows_map);
                }
                _ => {}
            }
        }
    }
    // Filter out `state == "used"` on trainers (matching `harvest.py:trainers`).
    for rows in t_out.values_mut() {
        rows.retain(|_, r| r.state.as_deref() != Some("used"));
    }
    let vendors = v_order
        .into_iter()
        .filter_map(|npc| v_out.remove(&npc).map(|rows| (npc, rows)))
        .collect();
    HarvestLists { vendors, trainers: t_out }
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
