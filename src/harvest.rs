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

/// Only bare entries advance Lua's implicit index. A retained suffix can start at any explicit key.
fn indexed<'a, T>(table: Option<&'a Lua>, through: u64, decode: impl Fn(&'a Lua) -> Option<T>) -> Result<BTreeMap<u64, T>, String> {
    let Some(Lua::Table(entries)) = table else { return Err("missing journal table".into()) };
    let mut out = BTreeMap::new();
    let mut bare = 0;
    for (key, value) in entries {
        let n = match key {
            None => { bare += 1; bare }
            Some(key) => integer(Some(key)).ok_or("invalid journal index")?,
        };
        if !(1..=through).contains(&n) || out.insert(n, decode(value).ok_or("invalid journal entry")?).is_some() {
            return Err(format!("invalid journal index {n}"));
        }
    }
    Ok(out)
}

fn chunks(db: &Lua, through: u64) -> Result<BTreeMap<u64, &Lua>, String> {
    indexed(db.get("chunks"), through, |v| matches!(v, Lua::Text(_) | Lua::Bytes(_)).then_some(v))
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
    let seq = integer(db.get("seq")).ok_or_else(invalid)?;
    let roots = indexed(manifest.get("roots"), seq, |v| integer(Some(v))).map_err(io::Error::other)?;
    // Covered roots are dropped together. The remaining chain must run through the final chunk.
    let first = roots.keys().next().copied().unwrap_or(1);
    if install.is_empty()
        || !install.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-'))
        || manifest.text_of("install") != install
        || manifest.text_of("generation").is_empty()
        || manifest.get("cut").and_then(Lua::number) != Some(seq as f64)
        || roots.len() as u64 != seq + 1 - first
    {
        return Err(invalid());
    }
    let mut chunks: BTreeMap<_, _> = chunks(&db, seq).map_err(io::Error::other)?
        .into_iter().map(|(n, v)| (n, v.text())).collect();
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
        if n >= first && roots.get(&n) != Some(&root) {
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

    #[test]
    fn retained_roots_authenticate_dropped_chunks() {
        let archive = std::env::temp_dir().join(format!("wc-harvest-suffix-{}", std::process::id()));
        let dir = archive.join("test");
        std::fs::create_dir_all(&dir).unwrap();
        let chunk = "0 session install=test schema=33 time=100\n1 count";
        let size = chunk.len();
        let hash = super::digest(chunk.as_bytes(), 1);
        let mut root = 1;
        for n in 1..=3 {
            root = super::digest(format!("{n}:{size}:{hash};").as_bytes(), root);
            std::fs::write(dir.join(format!("{n}.txt")), chunk).unwrap();
        }
        let save = format!(r#"HarvestDB = {{
            ["install"]="test", ["seq"]=3, ["chunks"]={{}},
            ["manifest"]={{ ["install"]="test", ["generation"]="a", ["cut"]=3, ["bytes"]={},
                           ["roots"]={{ [3]={root} }}, ["root"]={root} }},
        }}"#, 3 * size);
        assert_eq!(super::read_chunks(&save, &archive).unwrap(), [chunk; 3]);
        assert!(super::read_chunks(&save.replace("[3]", "[1]=1,[3]"), &archive).is_err());
        std::fs::write(dir.join("1.txt"), chunk.replace("100", "101")).unwrap();
        let error = super::read_chunks(&save, &archive).unwrap_err();
        assert!(error.to_string().contains("digest mismatch at chunk 3"), "{error}");
        std::fs::remove_dir_all(archive).unwrap();
    }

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

        for invalid in [lua.replace("chunks", "missing"), lua.replace("[7]", "[8]"),
            lua.replace("[5]", "[1.5]"), lua.replace("[5]", "[1]")] {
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
