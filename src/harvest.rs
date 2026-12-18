//! Harvest's journal (addon/Harvest), copied off the game's save for good. A chunk
//! in `HarvestDB.chunks` is closed and never changed, so each one not copied yet is
//! written to `%LOCALAPPDATA%\wow-companion\harvest\<install>\<n>.txt` (beside, then
//! renamed over, and read back to check), using the save reader's text representation.
//! The offline compiler can prune verified copies while WoW is closed.

mod analysis;
mod inbox;
mod records;
use crate::market::money;
pub(crate) use analysis::analyze;
pub(crate) use inbox::{feedback, pull, upload};
pub(crate) use records::{Record, records, stamp};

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
        if let Err(err) = upload() {
            eprintln!("Harvest upload failed: {err}");
        }
        UPLOADING.store(false, Ordering::Release);
    });
}

/// Copy the save's chunks not copied yet; gives how many it copied. Cheap otherwise:
/// called when a save lands.
pub(crate) fn keep(account: &crate::context::Account) -> Result<usize, String> {
    let Some(save) = account.save("Harvest").map_err(|e| e.to_string())? else {
        return Ok(0);
    };
    let base = wow_companion_settings::dir().ok_or("LOCALAPPDATA is not set")?;
    copy(&save, &base.join("harvest"))
}

/// The chunks of the save at `save` not in `store\<install>` yet, copied there.
fn copy(save: &Path, store: &Path) -> Result<usize, String> {
    let text = crate::savedvars::read(save).map_err(|e| e.to_string())?;
    let Some(db) = crate::savedvars::global(&text, "HarvestDB") else {
        return Ok(0);
    };
    let install = db.text_of("install");
    if install.is_empty() || !install.chars().all(|c| c.is_ascii_alphanumeric()) {
        return Err(format!("no install id to file the chunks under ({install})"));
    }
    let dir = store.join(&install);
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let mut copied = 0;
    for (n, chunk) in numbered(db.get("chunks")) {
        if !matches!(chunk, Lua::Text(_) | Lua::Bytes(_)) {
            continue;
        }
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
    pub(crate) currencies: BTreeMap<i64, i64>,
    prices: BTreeMap<Option<i64>, i64>,
    items: BTreeMap<i64, i64>,
    at: Option<i64>,
}

#[derive(Clone, Debug)]
pub(crate) struct TrainerOffer {
    pub(crate) rank: Option<i64>,
    pub(crate) state: Option<String>,
    costs: BTreeMap<Option<i64>, i64>,
    level: Option<i64>,
    at: Option<i64>,
    kind: Option<i64>,
    item: Option<i64>,
}

#[derive(Default)]
pub(crate) struct HarvestLists {
    pub(crate) vendors: Vec<(i64, BTreeMap<i64, VendorOffer>)>,
    pub(crate) trainers: BTreeMap<i64, BTreeMap<i64, TrainerOffer>>,
    lessons: BTreeMap<i64, BTreeMap<i64, TrainerOffer>>,
    reactions: HashMap<String, HashMap<i64, i64>>,
    handins: BTreeMap<i64, (i64, BTreeMap<i64, i64>)>,
}

impl VendorOffer {
    pub(crate) fn requires_items(&self) -> bool {
        !self.items.is_empty()
    }
}

fn display(value: Option<i64>) -> String {
    value.map(|n| n.to_string()).unwrap_or_else(|| "?".into())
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

    pub(crate) fn vendor_lines(&self, matches: impl Fn(i64, i64) -> bool) -> String {
        let mut out = Vec::new();
        for (npc, rows) in &self.vendors {
            for (item, row) in rows {
                if !matches(*npc, *item) {
                    continue;
                }
                out.push(format!("sold by vendor npc {npc}: item {item}, {} for {}, stock {}, extra items {:?}, currencies {:?}, copper by reaction {:?} (seen {})",
                    row.price.map(|n|money(n as f64)).unwrap_or_else(||"?".into()),display(row.stack),display(row.stock),
                    row.items,row.currencies,row.prices,stamp(row.at)));
            }
        }
        out.join("\n")
    }

    pub(crate) fn trainer_lines(&self, matches: impl Fn(i64, Option<i64>, Option<i64>) -> bool) -> String {
        let mut out = Vec::new();
        for (kind, trainers) in [("spell", &self.trainers), ("item", &self.lessons)] {
            for (npc, rows) in trainers {
                for (id, row) in rows {
                    if !matches(*npc, (kind == "spell").then_some(*id), row.item) {
                        continue;
                    }
                    let cost = row.costs.values().max().map(|&n| {
                        if row.kind == Some(3) {
                            format!("{n} training points")
                        } else {
                            money(n as f64)
                        }
                    });
                    out.push(format!("taught by trainer npc {npc}: {kind} {id}, {}, {}, level {}, skill {}, type {}, costs by reaction {:?} (seen {})",
                        cost.as_deref().unwrap_or("?"),row.state.as_deref().unwrap_or("?"),display(row.level),display(row.rank),display(row.kind),row.costs,stamp(row.at)));
                }
            }
        }
        out.join("\n")
    }
}

pub(crate) fn vendors_and_trainers() -> io::Result<HarvestLists> {
    let chunks = journal()?;
    Ok(parse_vendors_and_trainers(
        &chunks.iter().map(String::as_str).collect::<Vec<_>>(),
    ))
}

pub(crate) fn journal() -> io::Result<Vec<String>> {
    let Some(path) = newest_save("Harvest")? else {
        return Ok(vec![]);
    };
    let archive = crate::items::gamedata::home_dir()?.join("harvest");
    read_chunks(&crate::savedvars::read(&path)?, &archive)
}

fn digest(data: &[u8], root: u64) -> u64 {
    data.iter()
        .fold(root, |n, &b| (n * 65599 + u64::from(b)) % 4_294_967_291)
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
        || !install
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-'))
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
            || field("time=").and_then(|s| s.parse::<i64>().ok()).is_none()
            || !matches!(field("schema=").unwrap_or("1").parse::<u32>(), Ok(1..=records::VERSION))
            || lines.next_back().and_then(|l| l.split(' ').nth(1)) != Some("count")
            || lines.any(|l| matches!(l.split(' ').nth(1), Some("session" | "count")))
        {
            return Err(invalid());
        }
        size += text.len();
        root = digest(
            format!("{n}:{}:{};", text.len(), digest(text.as_bytes(), 1)).as_bytes(),
            root,
        );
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
    let refs = chunks.iter().map(String::as_str).collect::<Vec<_>>();
    for r in records(&refs) {
        let mut item = |raw: &str, key: &str, why: &str| {
            if let Ok(id) = raw.parse() {
                add(id, r.at.unwrap_or_default(), key, why);
            }
        };
        match r.kind {
            "container" | "loot" => {
                if r.kind == "container" {
                    item(r.get("id"), "opened", "Container opened");
                }
                for (id, _) in r.get("items").split(',').filter_map(|s| s.split_once(':')) {
                    item(id, "loot", "Recorded in loot");
                }
            }
            "variant" => item(r.get("item"), r.kind, "Loot variant seen"),
            "made" => item(r.get("item"), r.kind, "Crafted"),
            "vendor" => {
                for row in r.rows() {
                    item(row.get("item"), r.kind, &format!("Listed by vendor {}", r.get("npc")));
                }
            }
            "handin" => {
                for key in ["rewards", "choices"] {
                    for (id, _) in r.get(key).split(',').filter_map(|s| s.split_once(':')) {
                        item(id, "quest", &format!("Reward offered by quest {}", r.get("quest")));
                    }
                }
            }
            _ => {}
        }
    }
    Ok(chunks.len())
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
    let mut lists = HarvestLists::default();
    let mut vendors = HashMap::new();
    let mut prices = HashMap::<_, BTreeMap<Option<i64>, i64>>::new();
    let mut costs = HashMap::<_, BTreeMap<Option<i64>, i64>>::new();
    let mut seen = HashMap::new();
    for rec in records(chunks) {
        if rec.kind == "session" {
            seen.clear();
            continue;
        }
        if rec.kind == "handin" {
            let items = quantities(rec.get("items"), ',', ':');
            if items.len() == 1 {
                let (&id, &count) = items.first_key_value().unwrap();
                lists
                    .handins
                    .insert(id, (count, quantities(rec.get("currencies"), ',', ':')));
            }
            continue;
        }
        if !matches!(rec.kind, "unit" | "vendor" | "trainer") {
            continue;
        }
        let Some(npc) = rec.number("npc") else { continue };
        if let Some(value) = rec.number("reaction") {
            if rec.kind == "unit" {
                seen.insert(npc, value);
            }
            lists.reactions.entry(rec.who.into()).or_default().insert(npc, value);
        }
        if rec.kind == "unit" || rec.schema >= 12 && rec.get("rows") == "-" {
            continue;
        }
        let reaction = rec.number("reaction").or_else(|| seen.get(&npc).copied());
        let whole = rec.number("hid").unwrap_or(0) == 0;
        if rec.kind == "vendor" {
            let index = *vendors.entry(npc).or_insert_with(|| {
                lists.vendors.push((npc, BTreeMap::new()));
                lists.vendors.len() - 1
            });
            let rows = &mut lists.vendors[index].1;
            if whole {
                rows.clear();
            }
            for row in rec.rows() {
                let Some(id) = row.number("item") else { continue };
                let by = prices.entry((npc, id)).or_default();
                if let Some(price) = row.number("price") {
                    by.insert(reaction, price);
                }
                let items = quantities(row.get("items"), '+', '*');
                rows.insert(
                    id,
                    VendorOffer {
                        price: by.values().copied().max(),
                        prices: by.clone(),
                        at: rec.at,
                        stack: row.number("stack"),
                        stock: row.number("stock"),
                        items,
                        currencies: quantities(row.get("currencies"), '+', '*'),
                    },
                );
            }
        } else {
            let spells = lists.trainers.entry(npc).or_default();
            let items = lists.lessons.entry(npc).or_default();
            if whole && rec.get("filtered") == "0" {
                spells.clear();
                items.clear();
            }
            for row in rec.rows() {
                let spell = row.number("spell");
                let item = row.number("item");
                let Some(id) = spell.or(item) else { continue };
                let rows = if spell.is_some() { &mut *spells } else { &mut *items };
                if row.get("state") == "used" {
                    rows.remove(&id);
                    continue;
                }
                let kind = rec.number("type");
                let by = costs.entry((npc, spell.is_some(), id, kind)).or_default();
                if let Some(cost) = row.number("cost") {
                    by.insert(reaction, cost);
                }
                rows.insert(
                    id,
                    TrainerOffer {
                        rank: row.number("rank"),
                        level: row.number("level"),
                        item,
                        kind,
                        at: rec.at,
                        costs: by.clone(),
                        state: (row.get("state") != "-").then(|| row.get("state").into()),
                    },
                );
            }
        }
    }
    lists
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
        let save = format!(
            r#"HarvestDB = {{
            ["install"]="test", ["seq"]=1, ["chunks"]={{ {chunk:?} }},
            ["manifest"]={{ ["install"]="test", ["generation"]="a", ["cut"]=1, ["bytes"]={size},
                           ["roots"]={{ {root} }}, ["root"]={root} }},
        }}"#
        );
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
        assert_eq!(
            std::fs::read_to_string(store.join("abc123").join("1.txt")).unwrap(),
            "line1\nline2"
        );
        assert_eq!(
            std::fs::read_to_string(store.join("abc123").join("5.txt")).unwrap(),
            "chunk five\twith tabs"
        );

        assert_eq!(std::fs::read_to_string(store.join("abc123/7.txt")).unwrap(), r"cut\226");

        let bad = base.join("Bad.lua");
        std::fs::write(
            &bad,
            "HarvestDB = { [\"install\"] = \"../escape\", [\"chunks\"] = { \"x\" } }\n",
        )
        .unwrap();
        assert!(super::copy(&bad, &store).is_err());
        let _ = std::fs::remove_dir_all(&base);
    }

    /// The real save, when this PC has one: every chunk copied once, byte for byte as
    /// the save's decoded text, and a second run copies nothing.
    #[test]
    fn copies_the_real_save_once() {
        let Some(addons) = wow_companion_settings::Settings::load()
            .get("addons")
            .map(std::path::PathBuf::from)
        else {
            return;
        };
        let Some(save) = crate::context::saved_variables(&addons, "Harvest") else {
            return;
        };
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
            assert_eq!(
                std::fs::read_to_string(dir.join(format!("{n}.txt"))).unwrap(),
                chunk.text()
            );
        }
        let _ = std::fs::remove_dir_all(&tmp);
    }
}
