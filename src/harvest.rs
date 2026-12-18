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

pub(crate) fn newest_save(addon: &str) -> io::Result<Option<PathBuf>> {
    let Some(client) = crate::items::gamedata::client_dir() else {
        return Ok(None);
    };
    newest_in(&client, addon)
}

fn newest_in(client: &Path, addon: &str) -> io::Result<Option<PathBuf>> {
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
    pub(crate) currencies: BTreeMap<i64, i64>,
    prices: HashMap<Option<i64>, i64>,
}

#[derive(Clone, Debug)]
pub(crate) struct TrainerOffer {
    pub(crate) rank: Option<i64>,
    pub(crate) state: Option<String>,
}

#[derive(Default)]
pub(crate) struct HarvestLists {
    pub(crate) vendors: Vec<(i64, BTreeMap<i64, VendorOffer>)>,
    pub(crate) trainers: BTreeMap<i64, BTreeMap<i64, TrainerOffer>>,
    reactions: HashMap<String, HashMap<i64, i64>>,
    handins: BTreeMap<i64, (i64, BTreeMap<i64, i64>)>,
}

impl HarvestLists {
    pub(crate) fn price(&self, who: &str, npc: i64, offer: &VendorOffer) -> Option<i64> {
        let reaction = self.reactions.get(who).and_then(|r| r.get(&npc)).copied();
        offer.prices.get(&reaction).copied().or(offer.price)
    }

    pub(crate) fn reward(&self, item: i64, currency: i64) -> Option<i64> {
        let (count, rewards) = self.handins.get(&item)?;
        let amount = *rewards.get(&currency)?;
        (*count > 0 && amount > 0 && amount % count == 0).then(|| amount / count)
    }
}

/// Vendors (in journal encounter order) and trainers `{npc -> {spell -> TrainerOffer}}`
/// from the player's Harvest journal (save + archived chunks, matching `harvest.py:vendors`/`trainers`).
pub(crate) fn vendors_and_trainers() -> io::Result<HarvestLists> {
    let chunks = journal()?;
    Ok(parse_vendors_and_trainers(&chunks.iter().map(String::as_str).collect::<Vec<_>>()))
}

fn journal() -> io::Result<Vec<String>> {
    let Some(path) = newest_save("Harvest")? else {
        return Ok(vec![]);
    };
    let archive = crate::items::gamedata::home_dir()?.join("harvest");
    read_chunks(&crate::savedvars::read(&path)?, &archive)
}

fn digest(data: &[u8], root: u64) -> u64 {
    data.iter().fold(root, |n, &b| (n * 65599 + u64::from(b)) % 4_294_967_291)
}

fn read_chunks(text: &str, archive_root: &Path) -> io::Result<Vec<String>> {
    let invalid = || io::Error::other("invalid Harvest journal generation");
    let db = crate::savedvars::global(text, "HarvestDB").ok_or_else(invalid)?;
    let install = db.text_of("install");
    let manifest = db.get("manifest").ok_or_else(invalid)?;
    let seq = db.get("seq").and_then(Lua::number).ok_or_else(invalid)? as u64;
    let roots: BTreeMap<_, _> = numbered(manifest.get("roots"))
        .into_iter()
        .map(|(k, v)| (k as u64, v.number()))
        .collect();
    if install.is_empty()
        || !install.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-'))
        || manifest.text_of("install") != install
        || manifest.text_of("generation").is_empty()
        || manifest.get("cut").and_then(Lua::number) != Some(seq as f64)
        || roots.len() as u64 != seq
    {
        return Err(invalid());
    }
    let mut chunks: BTreeMap<u64, String> = BTreeMap::new();
    for (n, val) in numbered(db.get("chunks")) {
        if matches!(val, Lua::Text(_) | Lua::Bytes(_)) {
            chunks.insert(n as u64, val.text());
        }
    }
    let dir = archive_root.join(&install);
    if dir.try_exists()? {
        for entry in fs::read_dir(dir)? {
            let path = entry?.path();
            if path.extension().is_some_and(|e| e == "txt")
                && let Some(stem) = path.file_stem().and_then(|s| s.to_str())
                && let Ok(n) = stem.parse::<u64>()
            {
                let data = fs::read_to_string(&path)?;
                if stem != n.to_string() || n > seq || chunks.get(&n).is_some_and(|v| v != &data) {
                    return Err(io::Error::other(format!("archive conflict at chunk {stem}")));
                }
                chunks.insert(n, data);
            }
        }
    }
    if chunks.keys().any(|&n| n > seq) {
        return Err(invalid());
    }
    if let Some(text) = chunks.get(&0) {
        if text.is_empty() {
            return Err(invalid());
        }
        for (i, line) in text.lines().enumerate() {
            if i == 0 || line.split(' ').nth(1) == Some("session") {
                if line.split(' ').nth(1) != Some("session")
                    || !line.split(' ').any(|w| w == "start=carried")
                    || line
                        .split(' ')
                        .filter_map(|s| s.strip_prefix("install="))
                        .any(|v| v != install)
                {
                    return Err(invalid());
                }
            }
        }
    }
    let (mut size, mut root) = (0, 1);
    for n in 1..=seq {
        let text = chunks
            .get(&n)
            .ok_or_else(|| io::Error::other(format!("missing Harvest chunk {n}")))?;
        let mut lines = text.split('\n');
        let head = lines.next().ok_or_else(invalid)?;
        let field = |prefix: &str| head.split(' ').find_map(|v| v.strip_prefix(prefix));
        if !head.starts_with("0 session ")
            || field("install=") != Some(&install)
            || field("time=").and_then(parse_opt_int).is_none()
            || !matches!(field("schema=").unwrap_or("1").parse::<u32>(), Ok(1..=33))
            || lines.next_back().and_then(|l| l.split(' ').nth(1)) != Some("count")
            || lines.any(|l| matches!(l.split(' ').nth(1), Some("session" | "count")))
        {
            return Err(invalid());
        }
        size += text.len();
        root = digest(format!("{n}:{}:{};", text.len(), digest(text.as_bytes(), 1)).as_bytes(), root);
        if roots.get(&n) != Some(&Some(root as f64)) {
            return Err(io::Error::other(format!("Harvest digest mismatch at chunk {n}")));
        }
    }
    if manifest.get("bytes").and_then(Lua::number) != Some(size as f64)
        || seq > 0 && manifest.get("root").and_then(Lua::number) != Some(root as f64)
    {
        return Err(invalid());
    }
    Ok(chunks.into_values().collect())
}

pub(crate) fn item_observations(mut add: impl FnMut(u32, i64, &str, &str)) -> io::Result<usize> {
    let chunks = journal()?;
    for chunk in &chunks {
        let mut time = 0;
        let mut schema = 1;
        for line in chunk.lines() {
            let mut parts = line.split(' ');
            let dt = parts.next().and_then(parse_opt_int).unwrap_or_default();
            let Some(kind) = parts.next() else { continue };
            if kind == "session" {
                schema = 1;
                for word in parts {
                    match word.split_once('=') {
                        Some(("time", t)) => time = t.parse().map_err(io::Error::other)?,
                        Some(("schema", s)) => schema = s.parse().map_err(io::Error::other)?,
                        _ => {}
                    }
                }
                continue;
            }
            if !matches!(kind, "container" | "loot" | "made" | "variant" | "vendor" | "handin") {
                continue;
            }
            let fields = parts.collect::<Vec<_>>();
            let get = |i: usize| fields.get(i).copied().unwrap_or_default();
            let mut item = |raw: &str, key: &str, why: &str| {
                if let Ok(id) = raw.parse() {
                    add(id, time + dt, key, why)
                }
            };
            match kind {
                "container" | "loot" => {
                    if kind == "container" {
                        item(get(0), "opened", "Container opened")
                    }
                    for row in get(if kind == "container" { 2 } else { 8 }).split(',') {
                        if let Some((id, _)) = row.split_once(':') {
                            item(id, "loot", "Recorded in loot")
                        }
                    }
                }
                "variant" => item(get(2), kind, "Loot variant seen"),
                "made" => item(get(0), kind, "Crafted"),
                "vendor" => {
                    let index = vendor_cols(schema).iter().position(|&s| s == "rows").unwrap();
                    for row in get(index).split(',') {
                        if let Some((id, _)) = row.split_once('/') {
                            item(id, kind, &format!("Listed by vendor {}", get(0)))
                        }
                    }
                }
                "handin" => {
                    for i in [4, 5] {
                        for row in get(i).split(',') {
                            if let Some((id, _)) = row.split_once(':') {
                                item(id, "quest", &format!("Reward offered by quest {}", get(0)))
                            }
                        }
                    }
                }
                _ => unreachable!(),
            }
        }
    }
    Ok(chunks.len())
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

fn quantities(word: &str, separator: char, pair: char) -> BTreeMap<i64, i64> {
    word.split(separator)
        .filter_map(|s| {
            let (id, amount) = s.split_once(pair)?;
            Some((id.parse().ok()?, amount.parse().ok()?))
        })
        .collect()
}

pub(crate) fn parse_vendors_and_trainers(chunks: &[&str]) -> HarvestLists {
    let mut v_out: BTreeMap<i64, BTreeMap<i64, VendorOffer>> = BTreeMap::new();
    let mut v_order: Vec<i64> = Vec::new();
    let mut t_out: BTreeMap<i64, BTreeMap<i64, TrainerOffer>> = BTreeMap::new();
    let mut lists = HarvestLists::default();
    let mut v_by: HashMap<(i64, i64), HashMap<Option<i64>, i64>> = HashMap::new();
    let mut react: HashMap<i64, i64> = HashMap::new();

    for text in chunks {
        let mut who = "";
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
                    who = "";
                    for word in parts {
                        match word.split_once('=') {
                            Some(("schema", v)) => schema = v.parse().unwrap_or(1),
                            Some(("character", v)) => who = v,
                            _ => {}
                        }
                    }
                }
                "handin" => {
                    let items = quantities(parts.nth(2).unwrap_or(""), ',', ':');
                    if items.len() == 1 {
                        let (&item, &n) = items.first_key_value().unwrap();
                        lists
                            .handins
                            .insert(item, (n, quantities(parts.next().unwrap_or(""), ',', ':')));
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
                        lists.reactions.entry(who.into()).or_default().insert(npc, r);
                    }
                }
                "vendor" => {
                    let cols = vendor_cols(schema);
                    let words: Vec<&str> = parts.collect();
                    let get =
                        |name: &str| -> Option<&str> { cols.iter().position(|&c| c == name).and_then(|i| words.get(i).copied()) };
                    let Some(npc) = get("npc").and_then(parse_opt_int) else {
                        continue;
                    };
                    if let Some(r) = get("reaction").and_then(parse_opt_int) {
                        lists.reactions.entry(who.into()).or_default().insert(npc, r);
                    }
                    let Some(rows_word) = get("rows") else { continue };
                    if rows_word == "-" && schema >= 12 {
                        continue;
                    }
                    let reaction = get("reaction").and_then(parse_opt_int).or_else(|| react.get(&npc).copied());
                    let hid = get("hid").and_then(parse_opt_int).unwrap_or(0);
                    let whole = hid == 0;
                    let mut rows_map = if whole {
                        BTreeMap::new()
                    } else {
                        v_out.remove(&npc).unwrap_or_default()
                    };
                    if rows_word != "." && rows_word != "-" {
                        for row_s in rows_word.split(',') {
                            // ROWS.vendor = item, price, stack, stock, usable, items, currencies, purchasable, queststart
                            let f: Vec<&str> = row_s.split('/').collect();
                            let Some(item) = f.first().and_then(|w| parse_opt_int(w)) else {
                                continue;
                            };
                            let price = f.get(1).and_then(|w| parse_opt_int(w));
                            let stack = f.get(2).and_then(|w| parse_opt_int(w));
                            let stock = f.get(3).and_then(|w| parse_opt_int(w));
                            let has_items = f.get(5).is_some_and(|w| !matches!(*w, "." | "-"));
                            let currencies = quantities(f.get(6).copied().unwrap_or(""), '+', '*');
                            let seen = v_by.entry((npc, item)).or_default();
                            if let Some(p) = price {
                                seen.insert(reaction, p);
                            }
                            let max_price = seen.values().copied().max();
                            rows_map.insert(
                                item,
                                VendorOffer {
                                    price: max_price,
                                    stack,
                                    stock,
                                    has_items,
                                    currencies,
                                    prices: seen.clone(),
                                },
                            );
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
                    let get =
                        |name: &str| -> Option<&str> { cols.iter().position(|&c| c == name).and_then(|i| words.get(i).copied()) };
                    let Some(npc) = get("npc").and_then(parse_opt_int) else {
                        continue;
                    };
                    if let Some(r) = get("reaction").and_then(parse_opt_int) {
                        lists.reactions.entry(who.into()).or_default().insert(npc, r);
                    }
                    let Some(rows_word) = get("rows") else { continue };
                    if rows_word == "-" && schema >= 12 {
                        continue;
                    }
                    let hid = get("hid").and_then(parse_opt_int).unwrap_or(0);
                    let filtered = get("filtered").and_then(parse_opt_bool);
                    let whole = hid == 0 && filtered == Some(false);
                    let mut rows_map = if whole {
                        BTreeMap::new()
                    } else {
                        t_out.remove(&npc).unwrap_or_default()
                    };
                    if rows_word != "." && rows_word != "-" {
                        for row_s in rows_word.split(',') {
                            // ROWS.trainer = spell, cost, level, rank, state, item
                            let f: Vec<&str> = row_s.split('/').collect();
                            let spell = f.first().and_then(|w| parse_opt_int(w));
                            let rank = f.get(3).and_then(|w| parse_opt_int(w));
                            let state = f.get(4).filter(|&&w| w != "-").map(|&w| w.to_owned());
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
    HarvestLists {
        vendors,
        trainers: t_out,
        ..lists
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn market_saves() {
        use crate::savedvars::{self, Lua};
        use std::fs;
        let client = std::env::temp_dir().join(format!("market-saves-{}", std::process::id()));
        let folder = client.join("WTF/Account/Test/SavedVariables");
        let second = client.join("WTF/Account/Other/SavedVariables");
        fs::create_dir_all(&folder).unwrap();
        fs::create_dir_all(&second).unwrap();
        let link = folder.join("WowCompanion_Link.lua");
        fs::write(&link, "").unwrap();
        fs::hard_link(&link, second.join("WowCompanion_Link.lua")).unwrap();
        assert!(
            super::newest_in(&client, "WowCompanion_Link")
                .unwrap_err()
                .to_string()
                .contains("ambiguous account")
        );
        let path = folder.join("Market.lua");
        let mut bytes =
            br#"WowCompanionMarketDB = { ["trades"] = { ["Tester"] = { { ["at"] = 10, ["note"] = ""#.to_vec();
        bytes.extend_from_slice(&"→".as_bytes()[..2]);
        bytes.extend_from_slice(br#"\124\226\134\146\0007\12\255\a\b\f\n\r\t\v\\\"\'\q"#);
        bytes.extend_from_slice(b"\\\r\nend\" } } } }");
        fs::write(&path, bytes).unwrap();

        let found = super::newest_in(&client, "Market").unwrap().unwrap();
        assert_eq!(found, path);
        let db = savedvars::global(&savedvars::read(&found).unwrap(), "WowCompanionMarketDB").unwrap();
        let rows = db
            .get("trades")
            .unwrap()
            .entries()
            .iter()
            .flat_map(|(_, v)| v.entries())
            .collect::<Vec<_>>();
        assert_eq!(rows.len(), 1);
        let row = &rows[0].1;
        assert_eq!(row.entries().len(), 2);
        assert_eq!(row.get("at"), Some(&Lua::Number(10.)));
        let Some(Lua::Bytes(note)) = row.get("note") else {
            panic!("{row:?}")
        };
        assert_eq!(
            String::from_utf8_lossy(note),
            "�|→\x007\x0c�\x07\x08\x0c\n\r\t\x0b\\\"'q\nend"
        );
        let incomplete = folder.join("Incomplete.lua");
        for bad in [
            r#"DB = {"\256"}"#,
            r#"DB = {["gold"]=123,"#,
            r#"DB = {["gold" = 123}"#,
            "DB = {1 2}",
            "DB = {1, junk}",
            "DB = {[nil]=2}",
            "DB = {1e999}",
            r#"GoldDB = {["gold"]=123} OtherDB = {"#,
        ] {
            fs::write(&incomplete, bad).unwrap();
            assert!(
                savedvars::globals(&savedvars::read(&incomplete).unwrap()).is_err(),
                "{bad}"
            );
        }
        fs::remove_dir_all(client).unwrap();
    }

    #[test]
    fn verified_chunks_reject_corrupt_evidence() {
        let archive = std::env::temp_dir().join(format!("wc-harvest-verify-{}", std::process::id()));
        let chunk = "0 session install=test schema=33 time=100\n1 count";
        let size = chunk.len();
        let hash = super::digest(chunk.as_bytes(), 1);
        let root = super::digest(format!("1:{size}:{hash};").as_bytes(), 1);
        let save = format!(r#"HarvestDB = {{
            ["install"]="test", ["seq"]=1, ["chunks"]={{ {chunk:?} }},
            ["manifest"]={{ ["install"]="test", ["generation"]="a", ["cut"]=1, ["bytes"]={size},
                           ["roots"]={{ {root} }}, ["root"]={root} }},
        }}"#);
        assert_eq!(super::read_chunks(&save, &archive).unwrap(), [chunk]);
        let error = super::read_chunks(&save.replace("time=100", "time=101"), &archive).unwrap_err();
        assert!(error.to_string().contains("digest mismatch"), "{error}");
    }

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
