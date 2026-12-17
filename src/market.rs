//! The auction house scans the Market addon saves (addon/WowCompanion_Market),
//! kept for good. The game keeps only the last two scans per house, enough for
//! one comparison. Publish complete batches under numeric filenames, as
//! tools/scans.py reads them. `newest` reads a house's newest scan, these or Blizzard's
//! snapshots (`src/auctions.rs`), and shared scan decoding, money/number formatting, and
//! house defaults live here at the bottom of the acyclic market/auctions/reports hierarchy.

use crate::savedvars::{self, Lua};
use flate2::read::{GzDecoder, ZlibDecoder};
use std::{
    collections::{BTreeMap, BTreeSet, HashMap},
    fs,
    io::{self, BufRead, Read},
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};

pub(crate) const DIP: f64 = 0.2;
pub(crate) const RATE: f64 = 100.0;
pub(crate) const MED_H: i64 = 48;
pub(crate) const MIN_SEEN: usize = 5;
pub(crate) const PAIR_MAX: i64 = 12 * 3600;

pub(crate) fn house_cut(house: &str) -> f64 {
    if house.eq_ignore_ascii_case("Neutral") {
        0.15
    } else {
        0.05
    }
}

pub(crate) fn capitalize(s: &str) -> String {
    let mut chars = s.chars();
    match chars.next() {
        None => String::new(),
        Some(first) => first.to_uppercase().collect::<String>() + &chars.as_str().to_lowercase(),
    }
}

/// Python 3 `round(x)` (IEEE 754 ties-to-even).
pub(crate) fn py_round(x: f64) -> i64 {
    x.round_ties_even() as i64
}

/// Python 3 `round(x, 1)` (ties-to-even to 1 decimal place).
pub(crate) fn py_round_1(x: f64) -> f64 {
    let v = (x * 10.0).round_ties_even() / 10.0;
    if v == 0.0 { 0.0 } else { v }
}

/// Format a float as Python `str(float)` (adds `.0` for exact integers).
pub(crate) fn py_float_str(x: f64) -> String {
    let x = if x == 0.0 { 0.0 } else { x };
    let s = x.to_string();
    if !s.contains('.') && !s.contains('e') && !s.contains('E') {
        format!("{s}.0")
    } else {
        s
    }
}

/// Format copper as named coins (matching `tools/game.py` `money()` and `Coins.lua`).
pub(crate) fn money(copper: f64) -> String {
    let c = (copper + 0.5).floor() as i64;
    let sign = if c < 0 { "-" } else { "" };
    let a = c.unsigned_abs();
    let g = a / 10000;
    let s = (a / 100) % 100;
    let k = a % 100;
    let mut out = String::new();
    if g > 0 {
        out.push_str(&format!("{g}g"));
    }
    if s > 0 {
        out.push_str(&format!("{s}s"));
    }
    if k > 0 || out.is_empty() {
        out.push_str(&format!("{k}c"));
    }
    format!("{sign}{out}")
}

pub(crate) fn as_of_env() -> Option<i64> {
    std::env::var("WC_MARKET_AS_OF")
        .ok()
        .filter(|s| !s.is_empty())
        .and_then(|s| s.parse::<i64>().ok())
}

pub(crate) fn now_as_of() -> i64 {
    as_of_env().unwrap_or_else(|| {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs() as i64)
            .unwrap_or(0)
    })
}

/// The faction of the character played last (`character-<slot>.txt` then `character.txt`).
pub(crate) fn faction(base: &Path) -> Option<String> {
    let mut names = Vec::new();
    if let Ok(slot) = std::env::var(wow_companion_settings::AGENT_SLOT)
        && !slot.is_empty()
    {
        names.push(format!("character-{slot}.txt"));
    }
    names.push("character.txt".into());
    for name in names {
        let Ok(text) = fs::read_to_string(base.join(&name)) else { continue };
        for line in text.lines() {
            if let Some(rest) = line.strip_prefix("faction: ") {
                let word: String = rest.chars().take_while(|c| c.is_alphanumeric() || *c == '_').collect();
                if !word.is_empty() {
                    return Some(word);
                }
            }
        }
    }
    None
}

pub(crate) fn default_house(base: &Path) -> io::Result<String> {
    faction(base).ok_or_else(|| {
        io::Error::other(
            "no character exported yet, so no house is the player's: pass the house (Horde, Alliance or Neutral)",
        )
    })
}

/// `(units, total_buyout_copper, band_1_to_4)`
pub(crate) type RawRow = (u64, u64, u8);

#[derive(Clone, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub(crate) enum Good {
    Item(u32),
    Version(u32, String),
}

#[derive(Default)]
pub(crate) struct ScanData {
    pub(crate) items: HashMap<u32, Vec<RawRow>>,
    pub(crate) item_order: Vec<u32>,
    pub(crate) versions: HashMap<(u32, String), Vec<RawRow>>,
    pub(crate) version_order: Vec<(u32, String)>,
    pub(crate) has_versions: bool,
}

impl ScanData {
    pub(crate) fn rows_of(&self, good: &Good) -> &[RawRow] {
        match good {
            Good::Item(id) => self.items.get(id).map(Vec::as_slice).unwrap_or(&[]),
            Good::Version(id, b) => self.versions.get(&(*id, b.clone())).map(Vec::as_slice).unwrap_or(&[]),
        }
    }

    pub(crate) fn goods_order(&self) -> Vec<Good> {
        let versioned: std::collections::HashSet<u32> = self.version_order.iter().map(|(id, _)| *id).collect();
        let mut out = Vec::with_capacity(self.item_order.len() + self.version_order.len());
        for &id in &self.item_order {
            if !versioned.contains(&id) {
                out.push(Good::Item(id));
            }
        }
        for (id, b) in &self.version_order {
            out.push(Good::Version(*id, b.clone()));
        }
        out
    }
}

pub(crate) fn decode_lua_scan_data(raw_scan: &str, target_id: &str) -> io::Result<ScanData> {
    let (scan, _) = Lua::parse(raw_scan)
        .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, format!("invalid market scan {target_id}: {e}")))?;
    let items_tbl = scan
        .get("items")
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "missing items table"))?;
    let has_unlinked = scan.get("unlinked").is_some();
    let versions_flag = scan.get("versions").is_some_and(|v| !matches!(v, Lua::Nil | Lua::Bool(false)));
    let has_pages = items_tbl.get("pages").is_some() || items_tbl.get("directory").is_some();
    let mut data = ScanData::default();
    let mut total_listings = 0usize;
    let mut unlinked = 0usize;

    let mut ingest = |id: u32, raw: &str| -> io::Result<()> {
        if id == 0 && has_unlinked {
            unlinked += raw.split(';').count();
            return Ok(());
        }
        if id == 0 || data.items.contains_key(&id) {
            return Err(io::Error::new(io::ErrorKind::InvalidData, format!("invalid market item ID {id}")));
        }
        let mut rows = Vec::new();
        let mut any_bonus = false;
        let mut bonuses_list: Vec<String> = Vec::new();
        for listing in raw.split(';') {
            let parts: Vec<&str> = listing.split(',').collect();
            if parts.len() < 3 {
                return Err(io::Error::new(io::ErrorKind::InvalidData, format!("malformed listing for {id}")));
            }
            let count: u64 = parts[0]
                .parse()
                .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "invalid count"))?;
            let buyout: u64 = parts[1]
                .parse()
                .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "invalid buyout"))?;
            let band: u8 = parts[2]
                .parse()
                .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "invalid band"))?;
            rows.push((count, buyout, band));
            if parts.len() > 3 {
                any_bonus = true;
                bonuses_list.push(parts[3].to_owned());
            } else {
                bonuses_list.push(String::new());
            }
        }
        total_listings += rows.len();
        data.item_order.push(id);
        if versions_flag && any_bonus {
            for (bon, &row) in bonuses_list.into_iter().zip(rows.iter()) {
                let key = (id, bon);
                if !data.versions.contains_key(&key) {
                    data.version_order.push(key.clone());
                }
                data.versions.entry(key).or_default().push(row);
            }
            data.has_versions = true;
        }
        data.items.insert(id, rows);
        Ok(())
    };

    if has_pages {
        let (Some(pages), Some(directory)) = (items_tbl.get("pages"), items_tbl.get("directory")) else {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "paged market scan missing pages or directory"));
        };
        let pe = pages.entries();
        let de = directory.entries();
        if pe.len() != de.len() {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "mismatched market page/directory count"));
        }
        for ((_, pv), (_, dv)) in pe.iter().zip(de.iter()) {
            let pt = decode_market_page(&pv.text())?;
            let dt = decode_market_page(&dv.text())?;
            let rows: Vec<&str> = pt.lines().collect();
            let keys: Vec<&str> = if dt.is_empty() { Vec::new() } else { dt.split(',').collect() };
            if rows.len() != keys.len() {
                return Err(io::Error::new(io::ErrorKind::InvalidData, "mismatched market page row/directory length"));
            }
            for (row, key) in rows.into_iter().zip(keys.into_iter()) {
                let Some((name, raw)) = row.split_once('\t') else {
                    return Err(io::Error::new(io::ErrorKind::InvalidData, "malformed market page row"));
                };
                if name != key {
                    return Err(io::Error::new(io::ErrorKind::InvalidData, "invalid market page directory"));
                }
                let id: u32 = name
                    .parse()
                    .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "invalid market item ID"))?;
                ingest(id, raw)?;
            }
        }
    } else {
        let mut bare_idx = 0u32;
        for (k, v) in items_tbl.entries() {
            let id = match k {
                None => {
                    bare_idx += 1;
                    bare_idx
                }
                Some(Lua::Number(n)) if *n >= 0.0 && n.fract() == 0.0 => *n as u32,
                Some(Lua::Text(s)) => s
                    .parse::<u32>()
                    .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "invalid market item ID"))?,
                _ => return Err(io::Error::new(io::ErrorKind::InvalidData, "invalid market item key")),
            };
            ingest(id, &v.text())?;
        }
    }
    if has_pages || scan.get("n").is_some() {
        let expected = scan
            .get("n")
            .and_then(Lua::number)
            .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "incomplete market scan"))?;
        if (total_listings + unlinked) != expected as usize {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "incomplete market scan"));
        }
    }
    Ok(data)
}

fn parse_bands_table(val: &Lua) -> HashMap<i64, i64> {
    let mut out = HashMap::new();
    let mut bare = 0i64;
    for (k, v) in val.entries() {
        let key = match k {
            None => {
                bare += 1;
                bare
            }
            Some(Lua::Number(n)) => *n as i64,
            _ => continue,
        };
        if let Some(n) = v.number() {
            out.insert(key, n as i64);
        }
    }
    out
}

pub(crate) struct ArchivedScanHeader {
    pub(crate) id: String,
    pub(crate) house: String,
    pub(crate) taken: i64,
    pub(crate) bands: HashMap<i64, i64>,
    pub(crate) raw: String,
}

pub(crate) fn read_archive_headers(path: &Path) -> io::Result<Vec<ArchivedScanHeader>> {
    let text = savedvars::read(path)?;
    let mut out = Vec::new();
    savedvars::assignments(&text, |name, db| {
        if name != "WowCompanionMarketDB" {
            return savedvars::skip_value(db);
        }
        savedvars::table(db, &mut |key, value| {
            if key != Some(Lua::Text("scans".into())) {
                return savedvars::skip_value(value);
            }
            savedvars::table(value, &mut |_, scan_src| {
                let mut id = String::new();
                let mut scan_house = String::new();
                let mut taken = 0i64;
                let mut bands = HashMap::new();
                let after = savedvars::table(scan_src, &mut |k, v| match k {
                    Some(Lua::Text(ref f)) if f == "id" => {
                        let (val, rest) = Lua::parse(v)?;
                        id = val.text();
                        Ok(rest)
                    }
                    Some(Lua::Text(ref f)) if f == "house" => {
                        let (val, rest) = Lua::parse(v)?;
                        scan_house = val.text().trim().to_owned();
                        Ok(rest)
                    }
                    Some(Lua::Text(ref f)) if f == "taken" => {
                        let (val, rest) = Lua::parse(v)?;
                        taken = val.number().unwrap_or(0.0) as i64;
                        Ok(rest)
                    }
                    Some(Lua::Text(ref f)) if f == "bands" => {
                        let (val, rest) = Lua::parse(v)?;
                        bands = parse_bands_table(&val);
                        Ok(rest)
                    }
                    _ => savedvars::skip_value(v),
                })?;
                let raw_scan = &scan_src[..scan_src.len() - after.len()];
                if scan_house.is_empty() && !id.is_empty() {
                    scan_house = id
                        .split('@')
                        .next()
                        .unwrap_or("")
                        .split_whitespace()
                        .last()
                        .unwrap_or("")
                        .to_owned();
                }
                out.push(ArchivedScanHeader {
                    id,
                    house: scan_house,
                    taken,
                    bands,
                    raw: raw_scan.to_owned(),
                });
                Ok(after)
            })
        })
    })
    .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, format!("{}: {e}", path.display())))?;
    Ok(out)
}

/// Fold immutable archived `market/*.lua` batches not yet in `batches`, yielding `(house, item_id, taken)`.
pub(crate) fn game_listings(base: &Path, batches: &mut BTreeSet<String>) -> io::Result<Vec<(String, u32, i64)>> {
    let dir = base.join("market");
    let entries = match fs::read_dir(&dir) {
        Ok(e) => e,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(e) => return Err(e),
    };
    let mut paths = Vec::new();
    for entry in entries {
        let path = entry?.path();
        if path.extension().is_some_and(|e| e == "lua") {
            paths.push(path);
        }
    }
    paths.sort();
    let mut out = Vec::new();
    for path in paths {
        let Some(name) = path.file_name().and_then(|n| n.to_str()).map(str::to_owned) else { continue };
        if batches.contains(&name) {
            continue;
        }
        for hdr in read_archive_headers(&path)? {
            let data = decode_lua_scan_data(&hdr.raw, &hdr.id)?;
            for (&item, rows) in &data.items {
                if rows.iter().any(|&(n, _, _)| n > 0) {
                    out.push((hdr.house.clone(), item, hdr.taken));
                }
            }
        }
        batches.insert(name);
    }
    Ok(out)
}

/// Batches are immutable. Cache only their IDs and derive membership from
/// the committed files on each save, so a partial publish cannot hide a scan.
pub(crate) type Index = BTreeMap<u64, Vec<String>>;

pub(crate) fn keep(account: &crate::context::Account, index: &mut Index) -> io::Result<Vec<String>> {
    let Some(save) = account.save("WowCompanion_Market")? else { return Ok(vec![]) };
    let seconds = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_err(io::Error::other)?.as_secs();
    archive(index, &wow_companion_settings::made_dir()?.join("market"), &savedvars::read(&save)?, seconds)
}

fn archive(index: &mut Index, dir: &Path, text: &str, mut generation: u64) -> io::Result<Vec<String>> {
    fs::create_dir_all(dir)?;
    let lock = fs::File::options().read(true).write(true).create(true).truncate(false).open(dir.join("write.lock"))?;
    lock.lock()?;
    let mut kept = std::collections::BTreeSet::new();
    let invalid = || io::Error::new(io::ErrorKind::InvalidData, "invalid Market scans");
    for entry in fs::read_dir(dir)? {
        let path = entry?.path();
        if !path.extension().is_some_and(|ext| ext == "lua") { continue }
        let n = path.file_stem().and_then(|s| s.to_str()?.parse::<u64>().ok()).ok_or_else(invalid)?;
        generation = generation.max(n.checked_add(1).ok_or_else(invalid)?);
        let batch = match index.entry(n) {
            std::collections::btree_map::Entry::Occupied(e) => e.into_mut(),
            std::collections::btree_map::Entry::Vacant(e) => {
                let text = savedvars::read(&path)?;
                e.insert(scans(&text).ok_or_else(invalid)?.into_iter().map(|(id, _)| id).collect())
            }
        };
        kept.extend(batch.iter().cloned());
    }
    let mut ids = vec![];
    let mut out = String::from("WowCompanionMarketDB = {\n[\"scans\"] = {\n");
    for (id, scan) in scans(text).ok_or_else(invalid)? {
        if id.is_empty() { return Err(invalid()) }
        if kept.insert(id.clone()) {
            ids.push(id);
            out.push_str(scan);
            out.push_str(",\n");
        }
    }
    if !ids.is_empty() {
        out.push_str("},\n}\n");
        wow_companion_settings::replace_file(dir.join(format!("{generation}.lua")), out)?;
        index.insert(generation, ids.clone());
    }
    Ok(ids)
}

/// Every Market scan with its original Lua text, after the entire save parses.
fn scans(text: &str) -> Option<Vec<(String, &str)>> {
    let mut found = Vec::new();
    savedvars::assignments(text, |name, db| {
        if name != "WowCompanionMarketDB" { return Lua::parse(db).map(|(_, end)| end) }
        savedvars::table(db, &mut |key, value| {
            if key != Some(Lua::Text("scans".into())) { return Lua::parse(value).map(|(_, end)| end) }
            savedvars::table(value, &mut |_, start| {
                let (scan, end) = Lua::parse(start)?;
                found.push((scan.text_of("id"), &start[..start.len() - end.len()]));
                Ok(end)
            })
        })
    }).ok()?;
    Some(found)
}


/// One item's listings in a scan.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub(crate) struct ListingSummary {
    /// Copper each.
    pub(crate) lowest_buyout: u64,
    pub(crate) units: u64,
    listings: u32,
    /// Bonus-list string -> (lowest_buyout, listing_count)
    pub(crate) variants: BTreeMap<String, (u64, u32)>,
}

impl ListingSummary {
    pub(crate) fn record(&mut self, each: u64, units: u64, bonus: &str) {
        if each == 0 || units == 0 {
            return;
        }
        if self.listings == 0 || each < self.lowest_buyout {
            self.lowest_buyout = each;
        }
        self.units = self.units.saturating_add(units);
        self.listings = self.listings.saturating_add(1);
        if !bonus.is_empty() {
            let entry = self.variants.entry(bonus.to_owned()).or_insert((each, 0));
            if each < entry.0 {
                entry.0 = each;
            }
            entry.1 = entry.1.saturating_add(1);
        }
    }
}

/// A house's listings at one time, each item's summed.
#[derive(Debug)]
pub(crate) struct MarketScan {
    pub(crate) id: String,
    pub(crate) house: String,
    pub(crate) taken: u64,
    pub(crate) items: BTreeMap<u32, ListingSummary>,
}

/// The snapshot folder of a faction's house, as `src/auctions.rs` records it at each fetch.
fn api_house_id(base: &Path, house: &str) -> io::Result<Option<u32>> {
    let text = match fs::read_to_string(base.join("api").join("houses.json")) {
        Ok(t) => t,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(e),
    };
    let houses: BTreeMap<String, u32> = serde_json::from_str(&text)
        .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, format!("api/houses.json: {e}")))?;
    Ok(houses.get(house).copied())
}

fn latest_api_snap(base: &Path, house: &str, as_of: Option<u64>) -> io::Result<Option<(u64, u32, PathBuf)>> {
    let Some(house_id) = api_house_id(base, house)? else {
        return Ok(None);
    };
    let dir = base.join("api").join("snap").join(house_id.to_string());
    let entries = match fs::read_dir(&dir) {
        Ok(e) => e,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(e),
    };
    let mut best: Option<(u64, PathBuf)> = None;
    for entry in entries {
        let path = entry?.path();
        let Some(name) = path.file_name().and_then(|n| n.to_str()) else { continue };
        let Some(stem) = name.strip_suffix(".tsv.gz") else { continue };
        let Ok(ts) = stem.parse::<u64>() else { continue };
        if as_of.is_some_and(|cap| ts > cap) { continue }
        if best.as_ref().is_none_or(|(prev, _)| ts > *prev) {
            best = Some((ts, path));
        }
    }
    Ok(best.map(|(ts, path)| (ts, house_id, path)))
}

fn read_api_snap(house: &str, house_id: u32, taken: u64, path: &Path) -> io::Result<MarketScan> {
    let file = fs::File::open(path)?;
    let mut reader = io::BufReader::new(GzDecoder::new(file));
    let mut line = String::new();
    // Line 1: `before\t<ts>`
    if reader.read_line(&mut line)? == 0 {
        return Err(io::Error::new(io::ErrorKind::InvalidData, format!("empty snapshot {}", path.display())));
    }
    if !line.starts_with("before\t") {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            format!("invalid snapshot header in {}", path.display()),
        ));
    }
    let mut items: BTreeMap<u32, ListingSummary> = BTreeMap::new();
    let mut seen_auctions: BTreeSet<u64> = BTreeSet::new();
    let mut line_no = 1usize;
    loop {
        line.clear();
        if reader.read_line(&mut line)? == 0 {
            break;
        }
        line_no += 1;
        let trimmed = line.trim_end_matches(['\r', '\n']);
        if trimmed.is_empty() { continue }
        let mut cols = trimmed.split('\t');
        let (Some(auction_id_str), Some(item_str), Some(bonuses), Some(units_str), Some(each_str)) =
            (cols.next(), cols.next(), cols.next(), cols.next(), cols.next())
        else {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                format!("malformed snapshot row at {}:{}", path.display(), line_no),
            ));
        };
        let auction_id = auction_id_str.parse::<u64>().map_err(|_| {
            io::Error::new(io::ErrorKind::InvalidData, format!("bad auction ID at {}:{}", path.display(), line_no))
        })?;
        if !seen_auctions.insert(auction_id) {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                format!("duplicate auction ID {auction_id} at {}:{}", path.display(), line_no),
            ));
        }
        let item_id = item_str.parse::<u32>().map_err(|_| {
            io::Error::new(io::ErrorKind::InvalidData, format!("bad item ID at {}:{}", path.display(), line_no))
        })?;
        let units = units_str.parse::<u64>().map_err(|_| {
            io::Error::new(io::ErrorKind::InvalidData, format!("bad units at {}:{}", path.display(), line_no))
        })?;
        let each = each_str.parse::<u64>().map_err(|_| {
            io::Error::new(io::ErrorKind::InvalidData, format!("bad buyout at {}:{}", path.display(), line_no))
        })?;
        if each > 0 && units > 0 {
            items.entry(item_id).or_default().record(each, units, bonuses);
        }
    }
    Ok(MarketScan {
        id: format!("api:{house_id}@{taken}"),
        house: house.to_owned(),
        taken,
        items,
    })
}

#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum CanonicalLua {
    Nil,
    Bool(bool),
    Number(u64),
    Text(String),
    Bytes(Vec<u8>),
    Table(BTreeMap<CanonicalLua, CanonicalLua>),
}

impl CanonicalLua {
    fn from_lua(v: &Lua) -> Self {
        match v {
            Lua::Nil => Self::Nil,
            Lua::Bool(b) => Self::Bool(*b),
            Lua::Number(n) => {
                let norm = if *n == 0.0 { 0.0 } else { *n };
                Self::Number(norm.to_bits())
            }
            Lua::Text(s) => Self::Text(s.clone()),
            Lua::Bytes(b) => Self::Bytes(b.clone()),
            Lua::Table(entries) => {
                let mut map = BTreeMap::new();
                let mut idx = 1u64;
                for (k, val) in entries {
                    let key = match k {
                        Some(k) => Self::from_lua(k),
                        None => {
                            let k = Self::Number((idx as f64).to_bits());
                            idx += 1;
                            k
                        }
                    };
                    map.insert(key, Self::from_lua(val));
                }
                Self::Table(map)
            }
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct LuaScanObservation {
    unlinked: usize,
    /// Scan-wide band duration table (`scan["bands"]`), canonically normalized for equality.
    bands: Option<CanonicalLua>,
    /// Per-item decoded listings: `(count, total_buyout, band, bonus)`.
    rows: BTreeMap<u32, Vec<(u64, u64, String, String)>>,
}

struct SeenLuaScan {
    taken: u64,
    house: String,
    raw: String,
    decoded: Option<LuaScanObservation>,
}

fn latest_lua_scan_source(base: &Path, house: &str, as_of: Option<u64>) -> io::Result<Option<(u64, String, String)>> {
    let dir = base.join("market");
    let entries = match fs::read_dir(&dir) {
        Ok(e) => e,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(e),
    };
    let mut files: Vec<PathBuf> = Vec::new();
    for entry in entries {
        let path = entry?.path();
        if path.extension().is_some_and(|ext| ext == "lua")
            && path.file_stem().and_then(|s| s.to_str()?.parse::<u64>().ok()).is_some()
        {
            files.push(path);
        }
    }
    files.sort();
    let mut best: Option<(u64, String, String)> = None;
    let mut seen_ids: BTreeMap<String, SeenLuaScan> = BTreeMap::new();
    for path in files {
        let text = savedvars::read(&path)?;
        savedvars::assignments(&text, |name, db| {
            if name != "WowCompanionMarketDB" {
                return savedvars::skip_value(db);
            }
            savedvars::table(db, &mut |key, value| {
                if key != Some(Lua::Text("scans".into())) {
                    return savedvars::skip_value(value);
                }
                savedvars::table(value, &mut |_, scan_src| {
                    let mut id = String::new();
                    let mut scan_house = String::new();
                    let mut taken = 0u64;
                    let after = savedvars::table(scan_src, &mut |k, v| match k {
                        Some(Lua::Text(ref field)) if field == "id" => {
                            let (val, rest) = Lua::parse(v)?;
                            id = val.text();
                            Ok(rest)
                        }
                        Some(Lua::Text(ref field)) if field == "house" => {
                            let (val, rest) = Lua::parse(v)?;
                            scan_house = val.text().trim().to_owned();
                            Ok(rest)
                        }
                        Some(Lua::Text(ref field)) if field == "taken" => {
                            let (val, rest) = Lua::parse(v)?;
                            taken = val.number().unwrap_or(0.0) as u64;
                            Ok(rest)
                        }
                        _ => savedvars::skip_value(v),
                    })?;
                    let raw_scan = &scan_src[..scan_src.len() - after.len()];
                    if scan_house.is_empty() && !id.is_empty() {
                        scan_house = id.split('@').next().unwrap_or("").split_whitespace().last().unwrap_or("").to_owned();
                    }
                    if !id.is_empty() && as_of.is_none_or(|cap| taken <= cap) {
                        if let Some(prev) = seen_ids.get_mut(&id) {
                            if prev.taken != taken || !prev.house.eq_ignore_ascii_case(&scan_house) {
                                return Err(format!("conflicting market scan {id}"));
                            }
                            if prev.raw != raw_scan {
                                if prev.decoded.is_none() {
                                    prev.decoded = Some(
                                        decode_lua_scan_source(&prev.raw, &id).map_err(|e| e.to_string())?,
                                    );
                                }
                                let current =
                                    decode_lua_scan_source(raw_scan, &id).map_err(|e| e.to_string())?;
                                if prev.decoded.as_ref() != Some(&current) {
                                    return Err(format!("conflicting market scan {id}"));
                                }
                            }
                        } else {
                            seen_ids.insert(
                                id.clone(),
                                SeenLuaScan {
                                    taken,
                                    house: scan_house.clone(),
                                    raw: raw_scan.to_owned(),
                                    decoded: None,
                                },
                            );
                        }
                    }
                    if scan_house.eq_ignore_ascii_case(house)
                        && taken > 0
                        && as_of.is_none_or(|cap| taken <= cap)
                        && best.as_ref().is_none_or(|(prev, _, _)| taken > *prev)
                    {
                        best = Some((taken, id, raw_scan.to_owned()));
                    }
                    Ok(after)
                })
            })
        })
        .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, format!("{}: {e}", path.display())))?;
    }
    Ok(best)
}

fn decode_base64(input: &str) -> io::Result<Vec<u8>> {
    let val = |b: u8| -> Option<u8> {
        match b {
            b'A'..=b'Z' => Some(b - b'A'),
            b'a'..=b'z' => Some(b - b'a' + 26),
            b'0'..=b'9' => Some(b - b'0' + 52),
            b'+' => Some(62),
            b'/' => Some(63),
            _ => None,
        }
    };
    let bytes: Vec<u8> = input.bytes().filter(|b| !b.is_ascii_whitespace()).collect();
    if bytes.len() % 4 != 0 {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "invalid base64 length"));
    }
    let mut out = Vec::with_capacity(bytes.len() * 3 / 4);
    for chunk in bytes.chunks_exact(4) {
        let a = val(chunk[0]).ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "bad base64 char"))?;
        let b = val(chunk[1]).ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "bad base64 char"))?;
        out.push((a << 2) | (b >> 4));
        if chunk[2] != b'=' {
            let c = val(chunk[2]).ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "bad base64 char"))?;
            out.push((b << 4) | (c >> 2));
            if chunk[3] != b'=' {
                let d = val(chunk[3]).ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "bad base64 char"))?;
                out.push((c << 6) | d);
            }
        }
    }
    Ok(out)
}

pub(crate) fn encode_base64(raw: &[u8]) -> String {
    const ALPH: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(raw.len().div_ceil(3) * 4);
    for c in raw.chunks(3) {
        let b0 = c[0] as u32;
        let b1 = if c.len() > 1 { c[1] as u32 } else { 0 };
        let b2 = if c.len() > 2 { c[2] as u32 } else { 0 };
        let n = (b0 << 16) | (b1 << 8) | b2;
        out.push(ALPH[((n >> 18) & 63) as usize] as char);
        out.push(ALPH[((n >> 12) & 63) as usize] as char);
        out.push(if c.len() > 1 { ALPH[((n >> 6) & 63) as usize] as char } else { '=' });
        out.push(if c.len() > 2 { ALPH[(n & 63) as usize] as char } else { '=' });
    }
    out
}

pub(crate) fn decode_market_page(encoded: &str) -> io::Result<String> {
    let compressed = decode_base64(encoded)?;
    let mut decoder = ZlibDecoder::new(&compressed[..]);
    let mut out = String::new();
    decoder.read_to_string(&mut out)?;
    Ok(out)
}

fn parse_lua_item_rows(item_id: u32, raw: &str) -> io::Result<Vec<(u64, u64, String, String)>> {
    if raw.is_empty() {
        return Err(io::Error::new(io::ErrorKind::InvalidData, format!("empty market listing row for item {item_id}")));
    }
    let mut out = Vec::new();
    for listing in raw.split(';') {
        let mut fields = listing.split(',');
        let (Some(count_str), Some(buyout_str)) = (fields.next(), fields.next()) else {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                format!("malformed market listing for item {item_id}: {listing:?}"),
            ));
        };
        let band = fields.next().unwrap_or("").to_owned();
        let bonus = fields.next().unwrap_or("").to_owned();
        let count = count_str.parse::<u64>().map_err(|_| {
            io::Error::new(io::ErrorKind::InvalidData, format!("invalid listing count for item {item_id}: {count_str:?}"))
        })?;
        let total_buyout = buyout_str.parse::<u64>().map_err(|_| {
            io::Error::new(io::ErrorKind::InvalidData, format!("invalid listing buyout for item {item_id}: {buyout_str:?}"))
        })?;
        out.push((count, total_buyout, band, bonus));
    }
    Ok(out)
}

fn decode_lua_scan_value(scan: &Lua, target_id: &str) -> io::Result<LuaScanObservation> {
    let items_tbl = scan.get("items")
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "missing items table"))?;
    let has_unlinked = scan.get("unlinked").is_some();
    let has_pages = items_tbl.get("pages").is_some() || items_tbl.get("directory").is_some();
    let mut rows_by_item: BTreeMap<u32, Vec<(u64, u64, String, String)>> = BTreeMap::new();
    let mut seen_ids = BTreeSet::new();
    let mut total_listings = 0usize;
    let mut unlinked = 0usize;

    let mut ingest = |id: u32, raw: &str| -> io::Result<()> {
        if id == 0 && has_unlinked {
            unlinked += raw.split(';').count();
            return Ok(());
        }
        if id == 0 {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "invalid market item ID 0"));
        }
        if !seen_ids.insert(id) {
            return Err(io::Error::new(io::ErrorKind::InvalidData, format!("duplicate market item ID {id}")));
        }
        let parsed = parse_lua_item_rows(id, raw)?;
        total_listings += parsed.len();
        rows_by_item.insert(id, parsed);
        Ok(())
    };

    if has_pages {
        let (Some(pages), Some(directory)) = (items_tbl.get("pages"), items_tbl.get("directory")) else {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "paged market scan missing pages or directory"));
        };
        let page_entries = pages.entries();
        let dir_entries = directory.entries();
        if page_entries.len() != dir_entries.len() {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                format!("mismatched market page/directory count ({} vs {})", page_entries.len(), dir_entries.len()),
            ));
        }
        for ((_, page_val), (_, dir_val)) in page_entries.iter().zip(dir_entries.iter()) {
            let page_text = decode_market_page(&page_val.text())?;
            let dir_text = decode_market_page(&dir_val.text())?;
            let rows: Vec<&str> = page_text.lines().collect();
            let keys: Vec<&str> = if dir_text.is_empty() { Vec::new() } else { dir_text.split(',').collect() };
            if rows.len() != keys.len() {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    format!("mismatched market page row/directory length ({} vs {})", rows.len(), keys.len()),
                ));
            }
            for (row, key) in rows.into_iter().zip(keys.into_iter()) {
                let Some((name, raw)) = row.split_once('\t') else {
                    return Err(io::Error::new(io::ErrorKind::InvalidData, "malformed market page row (missing tab)"));
                };
                if name != key {
                    return Err(io::Error::new(io::ErrorKind::InvalidData, "invalid market page directory"));
                }
                let id = name.parse::<u32>().map_err(|_| {
                    io::Error::new(io::ErrorKind::InvalidData, format!("invalid market item ID {name:?}"))
                })?;
                ingest(id, raw)?;
            }
        }
    } else {
        for (k, v) in items_tbl.entries() {
            let id = match k {
                Some(Lua::Number(n)) if *n >= 0.0 && n.fract() == 0.0 => *n as u32,
                Some(Lua::Text(s)) => s.parse::<u32>().map_err(|_| {
                    io::Error::new(io::ErrorKind::InvalidData, format!("invalid market item ID {s:?}"))
                })?,
                _ => return Err(io::Error::new(io::ErrorKind::InvalidData, "invalid market item key")),
            };
            ingest(id, &v.text())?;
        }
    }
    if has_pages || scan.get("n").is_some() {
        let expected = scan.get("n").and_then(Lua::number).ok_or_else(|| {
            io::Error::new(io::ErrorKind::InvalidData, format!("incomplete market scan {target_id}: missing listing count n"))
        })?;
        if expected.fract() != 0.0 || expected < 0.0 || (total_listings + unlinked) != expected as usize {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                format!(
                    "incomplete market scan {target_id}: decoded {} listings + {} unlinked, expected {expected}",
                    total_listings, unlinked
                ),
            ));
        }
    }
    let bands = scan.get("bands").map(CanonicalLua::from_lua);
    Ok(LuaScanObservation { unlinked, bands, rows: rows_by_item })
}

fn decode_lua_scan_source(raw_scan: &str, target_id: &str) -> io::Result<LuaScanObservation> {
    let (val, _) = Lua::parse(raw_scan)
        .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, format!("invalid market scan {target_id}: {e}")))?;
    decode_lua_scan_value(&val, target_id)
}

fn market_scan_from_lua(house: &str, target_id: &str, taken: u64, raw_scan: &str) -> io::Result<MarketScan> {
    let obs = decode_lua_scan_source(raw_scan, target_id)?;
    let mut items: BTreeMap<u32, ListingSummary> = BTreeMap::new();
    for (item_id, listings) in obs.rows {
        for (count, total_buyout, _, bonus) in listings {
            if count > 0 && total_buyout > 0 {
                // In Market's game scan rows, `buyout` is the whole listing's total (`agent/money.md`).
                let each = total_buyout / count;
                if each > 0 {
                    items.entry(item_id).or_default().record(each, count, &bonus);
                }
            }
        }
    }
    Ok(MarketScan {
        id: target_id.to_owned(),
        house: house.to_owned(),
        taken,
        items,
    })
}

/// The newest scan of a faction's house taken by `as_of`: a Blizzard API snapshot
/// (`api/snap/<house>/<time>.tsv.gz`) or a Market scan (`market/<n>.lua`), whichever is later.
/// Read again whenever a file it could come from changed (its name, size or write time).
pub(crate) fn newest(base: &Path, house: &str, as_of: Option<u64>) -> io::Result<std::sync::Arc<MarketScan>> {
    type Kept = Vec<((String, Option<u64>), Vec<(PathBuf, u64, std::time::SystemTime)>, std::sync::Arc<MarketScan>)>;
    static KEPT: std::sync::Mutex<Kept> = std::sync::Mutex::new(Vec::new());
    let mut stamp = Vec::new();
    if let Ok(meta) = fs::metadata(base.join("api").join("houses.json")) {
        stamp.push((base.join("api").join("houses.json"), meta.len(), meta.modified()?));
    }
    for dir in [base.join("market"), base.join("api").join("snap")] {
        let mut dirs = vec![dir];
        while let Some(dir) = dirs.pop() {
            let entries = match fs::read_dir(&dir) {
                Ok(e) => e,
                Err(e) if e.kind() == io::ErrorKind::NotFound => continue,
                Err(e) => return Err(e),
            };
            for entry in entries {
                let entry = entry?;
                let meta = entry.metadata()?;
                if meta.is_dir() {
                    dirs.push(entry.path());
                } else {
                    stamp.push((entry.path(), meta.len(), meta.modified()?));
                }
            }
        }
    }
    stamp.sort();
    let key = (house.to_owned(), as_of);
    if let Some((_, _, scan)) = KEPT.lock().unwrap().iter().find(|(k, s, _)| *k == key && *s == stamp) {
        return Ok(scan.clone());
    }
    let scan = std::sync::Arc::new(read_newest(base, house, as_of)?);
    let mut kept = KEPT.lock().unwrap();
    kept.retain(|(k, _, _)| *k != key);
    kept.push((key, stamp, scan.clone()));
    Ok(scan)
}

fn read_newest(base: &Path, house: &str, as_of: Option<u64>) -> io::Result<MarketScan> {
    let api = latest_api_snap(base, house, as_of)?;
    let lua = latest_lua_scan_source(base, house, as_of)?;
    match (api, lua) {
        (Some((api_ts, house_id, api_path)), Some((lua_ts, lua_id, lua_raw))) => {
            if api_ts >= lua_ts {
                read_api_snap(house, house_id, api_ts, &api_path)
            } else {
                market_scan_from_lua(house, &lua_id, lua_ts, &lua_raw)
            }
        }
        (Some((api_ts, house_id, api_path)), None) => read_api_snap(house, house_id, api_ts, &api_path),
        (None, Some((lua_ts, lua_id, lua_raw))) => market_scan_from_lua(house, &lua_id, lua_ts, &lua_raw),
        (None, None) => Err(io::Error::new(
            io::ErrorKind::NotFound,
            format!("no Market scans or Blizzard API snapshots found for {house} in {}", base.display()),
        )),
    }
}

#[cfg(test)]
mod tests {
    use super::newest;
    use std::fs;
    use flate2::{Compression, write::{GzEncoder, ZlibEncoder}};
    use std::io::Write;
    #[test]
    fn two_batches_in_one_second_survive_and_replay_is_idempotent() {
        let dir = std::env::temp_dir().join(format!("wc-market-{}", std::process::id()));
        let keep = |id| super::archive(&mut super::Index::new(), &dir, &format!(r#"WowCompanionMarketDB = {{["scans"]={{{{["id"]="{id}"}}}}}}"#), 42).unwrap();
        assert_eq!(keep("first"), ["first"]);
        assert_eq!(keep("second"), ["second"]);
        assert!(keep("first").is_empty());
        assert!(dir.join("42.lua").is_file() && dir.join("43.lua").is_file());
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn finds_every_scan_whole() {
        let save = "WowCompanionMarketDB = {\n[\"prices\"] = {\n[\"id\"] = \"not a scan\",\n},\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@100\",\n[\"items\"] = {\n[7] = \"1,2,3\",\n},\n}, -- [1]\n{\n[\"id\"] = \"Neutral@200\",\n}, -- [2]\n},\n}\n";
        assert!(super::scans(&format!("{save}OtherDB = {{")).is_none());
        let found = super::scans(save).unwrap();
        assert_eq!(found[0], ("Horde@100".to_string(), "{\n[\"id\"] = \"Horde@100\",\n[\"items\"] = {\n[7] = \"1,2,3\",\n},\n}"));
        assert_eq!(found[1].0, "Neutral@200");
        assert_eq!(found.len(), 2);
    }

    fn encode_b64_zlib(s: &str) -> String {
        let mut z = ZlibEncoder::new(Vec::new(), Compression::default());
        z.write_all(s.as_bytes()).unwrap();
        let raw = z.finish().unwrap();
        const ALPH: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        let mut out = String::new();
        for c in raw.chunks(3) {
            let b0 = c[0] as u32;
            let b1 = if c.len() > 1 { c[1] as u32 } else { 0 };
            let b2 = if c.len() > 2 { c[2] as u32 } else { 0 };
            let n = (b0 << 16) | (b1 << 8) | b2;
            out.push(ALPH[((n >> 18) & 63) as usize] as char);
            out.push(ALPH[((n >> 12) & 63) as usize] as char);
            out.push(if c.len() > 1 { ALPH[((n >> 6) & 63) as usize] as char } else { '=' });
            out.push(if c.len() > 2 { ALPH[(n & 63) as usize] as char } else { '=' });
        }
        out
    }

    #[test]
    fn reads_newest_scan_and_rejects_inconsistent_generations() {

        let dir = std::env::temp_dir().join(format!("wc-mgear-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("api/snap/114")).unwrap();
        fs::create_dir_all(dir.join("market")).unwrap();
        fs::write(dir.join("api/houses.json"), r#"{"Alliance": 111, "Horde": 114, "Neutral": 117}"#).unwrap();

        let snap_path = dir.join("api/snap/114/2000.tsv.gz");
        {
            let mut gz = GzEncoder::new(fs::File::create(&snap_path).unwrap(), Compression::fast());
            writeln!(gz, "before\t1900").unwrap();
            writeln!(gz, "1\t2246\t\t1\t630000\tLONG").unwrap();
            writeln!(gz, "2\t2246\t\t1\t650000\tLONG").unwrap();
            writeln!(gz, "3\t12027\t12741\t1\t29900\tVERY_LONG").unwrap();
            writeln!(gz, "4\t12027\t12739\t1\t34700\tLONG").unwrap();
            writeln!(gz, "5\t9999\t\t1\t0\tLONG").unwrap();
            gz.finish().unwrap();
        }
        fs::write(
            dir.join("market/1500.lua"),
            "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@1500\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 1500,\n[\"n\"] = 2,\n[\"items\"] = {\n[2246] = \"1,700000,3;2,1600000,4\",\n},\n},\n},\n}\n",
        ).unwrap();

        let latest = newest(&dir, "Horde", None).unwrap();
        assert_eq!(latest.id, "api:114@2000");
        assert_eq!(latest.items[&2246].lowest_buyout, 630_000);
        assert_eq!(latest.items[&2246].units, 2);
        assert_eq!(latest.items[&12027].variants["12741"], (29_900, 1));
        assert!(!latest.items.contains_key(&9999));

        let older = newest(&dir, "Horde", Some(1800)).unwrap();
        assert_eq!(older.id, "Horde@1500");
        assert_eq!(older.items[&2246].lowest_buyout, 700_000);
        assert_eq!(older.items[&2246].units, 3);

        // Complete paged scan with matching n=1 passes.
        let page = encode_b64_zlib("2246\t1,550000,3\n");
        let dir_b64 = encode_b64_zlib("2246");
        fs::write(
            dir.join("market/2500.lua"),
            format!(
                "WowCompanionMarketDB = {{\n[\"scans\"] = {{\n{{\n[\"id\"] = \"Horde@2500\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 2500,\n[\"n\"] = 1,\n[\"items\"] = {{\n[\"pages\"] = {{\"{page}\"}},\n[\"directory\"] = {{\"{dir_b64}\"}},\n}},\n}},\n}},\n}}\n"
            ),
        ).unwrap();
        let paged = newest(&dir, "Horde", None).unwrap();
        assert_eq!(paged.id, "Horde@2500");
        assert_eq!(paged.items[&2246].lowest_buyout, 550_000);

        // Partial paged scan (n=2 when only 1 listing decoded) MUST fail!
        fs::write(
            dir.join("market/2600.lua"),
            format!(
                "WowCompanionMarketDB = {{\n[\"scans\"] = {{\n{{\n[\"id\"] = \"Horde@2600\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 2600,\n[\"n\"] = 2,\n[\"items\"] = {{\n[\"pages\"] = {{\"{page}\"}},\n[\"directory\"] = {{\"{dir_b64}\"}},\n}},\n}},\n}},\n}}\n"
            ),
        ).unwrap();
        let err = newest(&dir, "Horde", None).unwrap_err();
        assert!(err.to_string().contains("incomplete market scan"), "{err}");

        // Mismatched page vs directory count MUST fail!
        fs::write(
            dir.join("market/2600.lua"),
            format!(
                "WowCompanionMarketDB = {{\n[\"scans\"] = {{\n{{\n[\"id\"] = \"Horde@2600\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 2600,\n[\"n\"] = 1,\n[\"items\"] = {{\n[\"pages\"] = {{\"{page}\", \"{page}\"}},\n[\"directory\"] = {{\"{dir_b64}\"}},\n}},\n}},\n}},\n}}\n"
            ),
        ).unwrap();
        let err = newest(&dir, "Horde", None).unwrap_err();
        assert!(err.to_string().contains("mismatched market page/directory"), "{err}");

        // Duplicate item ID across pages MUST fail!
        fs::write(
            dir.join("market/2600.lua"),
            format!(
                "WowCompanionMarketDB = {{\n[\"scans\"] = {{\n{{\n[\"id\"] = \"Horde@2600\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 2600,\n[\"n\"] = 2,\n[\"items\"] = {{\n[\"pages\"] = {{\"{page}\", \"{page}\"}},\n[\"directory\"] = {{\"{dir_b64}\", \"{dir_b64}\"}},\n}},\n}},\n}},\n}}\n"
            ),
        ).unwrap();
        let err = newest(&dir, "Horde", None).unwrap_err();
        assert!(err.to_string().contains("duplicate market item ID"), "{err}");

        // Conflicting scan ID across files with differing headers MUST fail!
        fs::write(
            dir.join("market/2600.lua"),
            "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@1500\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 1501,\n[\"items\"] = {},\n},\n},\n}\n",
        ).unwrap();
        let err = newest(&dir, "Horde", None).unwrap_err();
        assert!(err.to_string().contains("conflicting market scan"), "{err}");

        // Equal-header archives with conflicting prices for the same scan ID MUST fail!
        let _ = fs::remove_file(dir.join("market/2500.lua"));
        let _ = fs::remove_file(dir.join("market/2600.lua"));
        fs::write(
            dir.join("market/90.lua"),
            "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@90\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 90,\n[\"n\"] = 1,\n[\"items\"] = {\n[2246] = \"1,100,2\",\n},\n},\n},\n}\n",
        ).unwrap();
        fs::write(
            dir.join("market/91.lua"),
            "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@90\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 90,\n[\"n\"] = 1,\n[\"items\"] = {\n[2246] = \"1,200,2\",\n},\n},\n},\n}\n",
        ).unwrap();
        let err = newest(&dir, "Horde", Some(100)).unwrap_err();
        assert!(err.to_string().contains("conflicting market scan Horde@90"), "{err}");

        // Equal-header archives with identical observations (even paged vs unpaged) MUST pass!
        let page90 = encode_b64_zlib("2246\t1,100,2\n");
        let dir90 = encode_b64_zlib("2246");
        fs::write(
            dir.join("market/91.lua"),
            format!(
                "WowCompanionMarketDB = {{\n[\"scans\"] = {{\n{{\n[\"id\"] = \"Horde@90\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 90,\n[\"n\"] = 1,\n[\"items\"] = {{\n[\"pages\"] = {{\"{page90}\"}},\n[\"directory\"] = {{\"{dir90}\"}},\n}},\n}},\n}},\n}}\n"
            ),
        ).unwrap();
        let ok90 = newest(&dir, "Horde", Some(100)).unwrap();
        assert_eq!(ok90.id, "Horde@90");
        assert_eq!(ok90.items[&2246].lowest_buyout, 100);

        // Conflicting scan-wide band durations for the same scan ID MUST fail, while reordered identical bands pass.
        fs::write(
            dir.join("market/90.lua"),
            "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@90\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 90,\n[\"n\"] = 1,\n[\"bands\"] = { [0] = 30, [1] = 120 },\n[\"items\"] = {\n[2246] = \"1,100,2\",\n},\n},\n},\n}\n",
        ).unwrap();
        fs::write(
            dir.join("market/91.lua"),
            "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@90\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 90,\n[\"n\"] = 1,\n[\"bands\"] = { [0] = 30, [1] = 180 },\n[\"items\"] = {\n[2246] = \"1,100,2\",\n},\n},\n},\n}\n",
        ).unwrap();
        let err = newest(&dir, "Horde", Some(100)).unwrap_err();
        assert!(err.to_string().contains("conflicting market scan Horde@90"), "{err}");

        fs::write(
            dir.join("market/91.lua"),
            "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@90\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 90,\n[\"n\"] = 1,\n[\"bands\"] = { [1] = 120, [0] = 30 },\n[\"items\"] = {\n[2246] = \"1,100,2\",\n},\n},\n},\n}\n",
        ).unwrap();
        let reordered = newest(&dir, "Horde", Some(100)).unwrap();
        assert_eq!(reordered.taken, 90);
        assert_eq!(reordered.items[&2246].lowest_buyout, 100);
        let _ = fs::remove_file(dir.join("market/90.lua"));
        let _ = fs::remove_file(dir.join("market/91.lua"));

        // Replay cutoff MUST keep the exact selected observation when the same ID appears at 120 then 90.
        fs::write(
            dir.join("market/92.lua"),
            "WowCompanionMarketDB = {\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@dup\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 120,\n[\"n\"] = 1,\n[\"items\"] = {\n[2246] = \"1,200,2\",\n},\n},\n{\n[\"id\"] = \"Horde@dup\",\n[\"house\"] = \"Horde\",\n[\"taken\"] = 90,\n[\"n\"] = 1,\n[\"items\"] = {\n[2246] = \"1,100,2\",\n},\n},\n},\n}\n",
        ).unwrap();
        let replay = newest(&dir, "Horde", Some(100)).unwrap();
        assert_eq!(replay.id, "Horde@dup");
        assert_eq!(replay.taken, 90);
        assert_eq!(replay.items[&2246].lowest_buyout, 100);
        let _ = fs::remove_file(dir.join("market/92.lua"));

        // Duplicate auction ID in API snapshot MUST fail!
        let dup_snap = dir.join("api/snap/114/2100.tsv.gz");
        {
            let mut gz = GzEncoder::new(fs::File::create(&dup_snap).unwrap(), Compression::fast());
            writeln!(gz, "before\t2000").unwrap();
            writeln!(gz, "77\t2246\t\t1\t100\tLONG").unwrap();
            writeln!(gz, "77\t2246\t\t1\t200\tLONG").unwrap();
            gz.finish().unwrap();
        }
        let err = newest(&dir, "Horde", None).unwrap_err();
        assert!(err.to_string().contains("duplicate auction ID 77"), "{err}");

        let _ = fs::remove_dir_all(&dir);
    }
}
