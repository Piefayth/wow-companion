//! The auction house scans the Market addon saves (addon/WowCompanion_Market),
//! kept for good. The game keeps only the last two scans per house, enough for
//! one comparison. The archive holds numeric batch filenames alongside Blizzard's snapshots
//! (src/auctions.rs fetches, `keep_snap` writes, `load_snap` reads). `research_scans` is the one reader of
//! both, `newest` a house's last; below src/auctions.rs, src/market_report.rs and
//! src/crafts.rs, with the money and house words they share.

use crate::savedvars::{self, Lua};
use base64::prelude::*;
use flate2::{Decompress, FlushDecompress, Status, read::GzDecoder};
use std::{
    collections::{BTreeMap, BTreeSet, HashMap},
    fs,
    io::{self, BufRead},
    path::{Path, PathBuf},
    sync::OnceLock,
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

/// One scan's listings: each item's rows, and each version's (an item listed under bonus
/// lists) when the scan tells versions apart.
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

    /// An item's rows, each with its bonus lists ("" for none); versions kept when `versioned`.
    fn add(&mut self, id: u32, rows: Vec<(RawRow, String)>, versioned: bool) {
        if versioned && rows.iter().any(|(_, bonus)| !bonus.is_empty()) {
            for (row, bonus) in &rows {
                let key = (id, bonus.clone());
                if !self.versions.contains_key(&key) {
                    self.version_order.push(key.clone());
                }
                self.versions.entry(key).or_default().push(*row);
            }
            self.has_versions = true;
        }
        self.item_order.push(id);
        self.items.entry(id).or_default().extend(rows.into_iter().map(|(row, _)| row));
    }

    /// The same listings, in whatever order they were written.
    fn same(&self, other: &ScanData) -> bool {
        self.items == other.items && self.versions == other.versions
    }
}

fn invalid(message: String) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, message)
}

/// One item's listings, `count,buyout,band[,bonus]` each, `;` between them.
fn parse_lua_item_rows(item_id: u32, raw: &str) -> io::Result<Vec<(RawRow, String)>> {
    let mut out = Vec::new();
    for listing in raw.split(';') {
        let mut fields = listing.split(',');
        let (Some(count), Some(buyout), Some(band)) = (fields.next(), fields.next(), fields.next()) else {
            return Err(invalid(format!("malformed market listing for item {item_id}: {listing:?}")));
        };
        let number = |what: &str, text: &str| {
            text.parse::<u64>().map_err(|_| invalid(format!("invalid listing {what} for item {item_id}: {text:?}")))
        };
        let band = u8::try_from(number("band", band)?).map_err(|_| invalid(format!("invalid listing band for item {item_id}")))?;
        out.push(((number("count", count)?, number("buyout", buyout)?, band), fields.next().unwrap_or("").to_owned()));
    }
    Ok(out)
}

const PAGE_BYTES: usize = 48_000;

/// Keep every item whole, including a single listing longer than a page.
pub(crate) fn encode_pages<'a>(rows: impl IntoIterator<Item = (&'a u32, &'a String)>) -> io::Result<String> {
    use std::fmt::Write;
    let (mut pages, mut directory) = (String::new(), String::new());
    let mut flush = |lines: &mut String, ids: &mut String| -> io::Result<()> {
        if !lines.is_empty() {
            for (out, raw) in [(&mut pages, lines), (&mut directory, ids)] {
                if !out.is_empty() { out.push(',') }
                write!(out, "\"{}\"", encode_market_page(raw)?).unwrap();
                raw.clear();
            }
        }
        Ok(())
    };
    let (mut lines, mut ids) = (String::new(), String::new());
    for (item, text) in rows {
        let id = item.to_string();
        if lines.len() + id.len() + text.len() + 2 > PAGE_BYTES {
            flush(&mut lines, &mut ids)?;
        }
        if !ids.is_empty() { ids.push(',') }
        ids.push_str(&id);
        writeln!(lines, "{id}\t{text}").unwrap();
    }
    flush(&mut lines, &mut ids)?;
    Ok(format!("pages={{{pages}}},directory={{{directory}}}"))
}

/// Market.lua stores listings and price history with the same item directory.
pub(crate) fn read_items(store: &Lua, mut ingest: impl FnMut(u32, &str) -> io::Result<()>) -> io::Result<()> {
    let id = |s: &str| s.parse::<u32>().map_err(|_| invalid(format!("invalid market item ID {s:?}")));
    let Lua::Table(entries) = store else { return Err(invalid("expected a market item table".into())) };
    match (store.get("pages"), store.get("directory")) {
        (None, None) => {
            let mut bare = 0;
            for (key, value) in entries {
                let item = match key {
                    None => { bare += 1; bare }
                    Some(Lua::Number(n)) if *n == *n as u32 as f64 => *n as u32,
                    Some(Lua::Text(s)) => id(s)?,
                    _ => return Err(invalid("invalid market item key".into())),
                };
                let Lua::Text(raw) = value else { return Err(invalid(format!("invalid market item {item}"))) };
                ingest(item, raw)?;
            }
        }
        (Some(Lua::Table(pages)), Some(Lua::Table(directory))) if pages.len() == directory.len() => {
            for (i, ((p, page), (d, keys))) in pages.iter().zip(directory).enumerate() {
                let index = Some(Lua::Number((i + 1) as f64));
                if (p.is_some() && p != &index) || (d.is_some() && d != &index) {
                    return Err(invalid("mismatched market page/directory index".into()));
                }
                let (Lua::Text(page), Lua::Text(keys)) = (page, keys) else {
                    return Err(invalid("invalid market page".into()));
                };
                let page = decode_market_page(page)?;
                let rows = page.strip_suffix('\n').ok_or_else(|| invalid("unterminated market page".into()))?;
                let keys = decode_market_page(keys)?;
                let mut names = keys.split(',');
                for row in rows.split('\n') {
                    let (name, raw) = row.split_once('\t').ok_or_else(|| invalid("malformed market page row".into()))?;
                    let item = id(name)?;
                    if names.next() != Some(name) || name.starts_with(['0', '+']) {
                        return Err(invalid("invalid market page directory".into()));
                    }
                    ingest(item, raw)?;
                }
                if names.next().is_some() {
                    return Err(invalid("invalid market page directory".into()));
                }
            }
        }
        _ => return Err(invalid("mismatched market page/directory".into())),
    }
    Ok(())
}

/// Check the scan's listing count against its header, including unlinked listings.
fn decode_lua_scan(scan: &Lua, target_id: &str) -> io::Result<ScanData> {
    let items_tbl = scan.get("items").ok_or_else(|| invalid(format!("market scan {target_id}: missing items table")))?;
    let has_unlinked = scan.get("unlinked").is_some();
    let versioned = scan.get("versions").is_some_and(|v| !matches!(v, Lua::Nil | Lua::Bool(false)));
    let mut data = ScanData::default();
    let mut total_listings = 0usize;
    let mut unlinked = 0usize;

    read_items(items_tbl, |id, raw| {
        if id == 0 && has_unlinked {
            // listings the client could not tie to an item: counted in n, not a good
            unlinked += raw.split(';').count();
            return Ok(());
        }
        if id == 0 {
            return Err(invalid("invalid market item ID 0".into()));
        }
        if data.items.contains_key(&id) {
            return Err(invalid(format!("duplicate market item ID {id}")));
        }
        let rows = parse_lua_item_rows(id, raw)?;
        total_listings += rows.len();
        data.add(id, rows, versioned);
        Ok(())
    })?;
    if items_tbl.get("pages").is_some() || scan.get("n").is_some() {
        let expected = scan
            .get("n")
            .and_then(Lua::number)
            .ok_or_else(|| invalid(format!("incomplete market scan {target_id}: missing listing count n")))?;
        if expected.fract() != 0.0 || expected < 0.0 || total_listings + unlinked != expected as usize {
            return Err(invalid(format!(
                "incomplete market scan {target_id}: decoded {total_listings} listings + {unlinked} unlinked, expected {expected}"
            )));
        }
    }
    Ok(data)
}

/// A Blizzard snapshot's rows as a scan; an item listed under bonus lists anywhere is read by version.
fn snap_data(rows: Vec<SnapRow>) -> ScanData {
    let gear: std::collections::HashSet<u32> = rows.iter().filter(|r| !r.bonuses.is_empty()).map(|r| r.item).collect();
    let mut data = ScanData { has_versions: !gear.is_empty(), ..Default::default() };
    for r in rows {
        let row: RawRow = (r.units, r.units * r.each, band_num(&r.band));
        if !data.items.contains_key(&r.item) {
            data.item_order.push(r.item);
        }
        data.items.entry(r.item).or_default().push(row);
        if gear.contains(&r.item) {
            let key = (r.item, r.bonuses);
            if !data.versions.contains_key(&key) {
                data.version_order.push(key.clone());
            }
            data.versions.entry(key).or_default().push(row);
        }
    }
    data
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

/// Every scan of one archived batch (`market/<n>.lua`), read by its header; its listings are
/// decoded when first asked (`ScanView::data`).
fn archived(path: &Path) -> io::Result<Vec<ScanView>> {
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
                let mut house = String::new();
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
                        house = val.text().trim().to_owned();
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
                if house.is_empty() {
                    // older copies wrote no house: the id's last word before the @
                    house = id.split('@').next().unwrap_or("").split_whitespace().last().unwrap_or("").to_owned();
                }
                out.push(ScanView {
                    id,
                    house,
                    taken,
                    bands,
                    source: Source::Lua(scan_src[..scan_src.len() - after.len()].to_owned()),
                    decoded: OnceLock::new(),
                });
                Ok(after)
            })
        })
    })
    .map_err(|e| invalid(format!("{}: {e}", path.display())))?;
    Ok(out)
}

/// The archived batches, `market/<n>.lua`, in order.
fn batch_files(base: &Path) -> io::Result<Vec<PathBuf>> {
    let entries = match fs::read_dir(base.join("market")) {
        Ok(e) => e,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(e) => return Err(e),
    };
    let mut files = Vec::new();
    for entry in entries {
        let path = entry?.path();
        if path.extension().is_some_and(|e| e == "lua") && path.file_stem().and_then(|s| s.to_str()?.parse::<u64>().ok()).is_some() {
            files.push(path);
        }
    }
    files.sort_by_key(|p| p.file_stem().and_then(|s| s.to_str()?.parse::<u64>().ok()));
    Ok(files)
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


// --- Blizzard's snapshots: the files src/auctions.rs keeps under api/ -------------------------

/// Blizzard's time-left bands: their number in a scan's rows and the least time each promises.
const BANDS: [(&str, u8, i64); 4] = [("SHORT", 1, 0), ("MEDIUM", 2, 1800), ("LONG", 3, 7200), ("VERY_LONG", 4, 43200)];

/// Time remaining at first sight, allowing for the snapshot's entire possible age.
pub(crate) fn snapshot_bands(first: i64, before: i64) -> [(i64, i64); 4] {
    BANDS.map(|(_, n, least)| {
        let remaining = if before > 0 { (least - (first - before)).max(0) } else { 0 };
        (i64::from(n) - 1, remaining)
    })
}

pub(crate) fn band_num(band: &str) -> u8 {
    BANDS.iter().find(|(name, _, _)| *name == band).map_or(0, |(_, n, _)| *n)
}

pub(crate) fn least_band(band: &str) -> i64 {
    BANDS.iter().find(|(name, _, _)| *name == band).map_or(0, |(_, _, least)| *least)
}

pub(crate) fn api_dir(base: &Path) -> PathBuf {
    base.join("api")
}

/// The houses whose snapshots are kept, by faction: api/houses.json, which each fetch writes
/// from the client's ruleset (src/auctions.rs); empty before the first.
pub(crate) fn houses(base: &Path) -> io::Result<BTreeMap<String, u32>> {
    match fs::read_to_string(api_dir(base).join("houses.json")) {
        Ok(text) => serde_json::from_str(&text).map_err(|e| invalid(format!("api/houses.json: {e}"))),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(BTreeMap::new()),
        Err(e) => Err(e),
    }
}

/// The house of a faction, whose snapshots are kept under its id.
pub(crate) fn house_id(base: &Path, faction: &str) -> io::Result<Option<u32>> {
    Ok(houses(base)?.into_iter().find(|(f, _)| f.eq_ignore_ascii_case(faction)).map(|(_, id)| id))
}

/// One Blizzard auction row.
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub(crate) struct SnapRow {
    pub(crate) id: u64,
    pub(crate) item: u32,
    pub(crate) bonuses: String,
    pub(crate) units: u64,
    pub(crate) each: u64,
    pub(crate) band: String,
}

/// A house's kept snapshots, `(first fetch returning it, path)`, oldest first.
pub(crate) fn snaps(base: &Path, house: u32) -> Vec<(i64, PathBuf)> {
    let dir = api_dir(base).join("snap").join(house.to_string());
    let Ok(entries) = fs::read_dir(&dir) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        let Some(name) = path.file_name().and_then(|n| n.to_str()) else { continue };
        let Some(stem) = name.strip_suffix(".tsv.gz") else { continue };
        if !stem.is_empty()
            && stem.bytes().all(|b| b.is_ascii_digit())
            && let Ok(ts) = stem.parse::<i64>()
        {
            out.push((ts, path));
        }
    }
    out.sort_by_key(|(ts, _)| *ts);
    out
}

/// The fetch before a snapshot's first (line 1, `before\t<t>`; 0 for none).
pub(crate) fn load_snap_before(path: &Path) -> io::Result<i64> {
    let mut reader = io::BufReader::new(GzDecoder::new(fs::File::open(path)?));
    snap_header(&mut reader, path)
}

fn snap_header(reader: &mut impl BufRead, path: &Path) -> io::Result<i64> {
    let mut line = String::new();
    reader.read_line(&mut line)?;
    line.trim_end_matches(['\r', '\n'])
        .strip_prefix("before\t")
        .and_then(|t| t.parse().ok())
        .ok_or_else(|| invalid(format!("invalid snapshot header in {}", path.display())))
}

/// A snapshot whole: the fetch before it and its rows, each auction once (a row repeated the same is one auction).
pub(crate) fn load_snap(path: &Path) -> io::Result<(i64, Vec<SnapRow>)> {
    let mut reader = io::BufReader::new(GzDecoder::new(fs::File::open(path)?));
    let before = snap_header(&mut reader, path)?;
    let mut rows = Vec::new();
    let mut ids: HashMap<u64, usize> = HashMap::new();
    let mut line = String::new();
    let mut line_no = 1usize;
    loop {
        line.clear();
        if reader.read_line(&mut line)? == 0 {
            break;
        }
        line_no += 1;
        let s = line.trim_end_matches(['\r', '\n']);
        if s.is_empty() {
            continue;
        }
        let bad = || invalid(format!("malformed snapshot row at {}:{line_no}", path.display()));
        let cols: Vec<&str> = s.split('\t').collect();
        let [id, item, bonuses, units, each, band] = cols[..] else { return Err(bad()) };
        let row = SnapRow {
            id: id.parse().map_err(|_| bad())?,
            item: item.parse().map_err(|_| bad())?,
            bonuses: bonuses.to_owned(),
            units: units.parse().map_err(|_| bad())?,
            each: each.parse().map_err(|_| bad())?,
            band: band.to_owned(),
        };
        match ids.get(&row.id) {
            // Blizzard's answer once listed an auction twice, the same (a kept snapshot, 2026-12-16)
            Some(&at) if rows[at] == row => continue,
            Some(_) => return Err(invalid(format!("conflicting auction ID {} at {}:{line_no}", row.id, path.display()))),
            None => {
                ids.insert(row.id, rows.len());
                rows.push(row);
            }
        }
    }
    Ok((before, rows))
}

/// Keep a snapshot, written beside and renamed over so no reader sees half.
pub(crate) fn keep_snap(base: &Path, house: u32, first: i64, before: i64, rows: &[SnapRow]) -> io::Result<()> {
    use std::io::Write as _;
    let dir = api_dir(base).join("snap").join(house.to_string());
    fs::create_dir_all(&dir)?;
    let path = dir.join(format!("{first}.tsv.gz"));
    let part = dir.join(format!("{first}.tsv.gz.part"));
    {
        let file = fs::File::create(&part)?;
        let mut gz = flate2::write::GzEncoder::new(io::BufWriter::new(file), flate2::Compression::default());
        writeln!(gz, "before\t{before}")?;
        for r in rows {
            writeln!(gz, "{}\t{}\t{}\t{}\t{}\t{}", r.id, r.item, r.bonuses, r.units, r.each, r.band)?;
        }
        gz.finish()?.flush()?;
    }
    fs::rename(&part, &path)
}

// --- Every scan: Market's and Blizzard's, read through one reader -----------------------------

enum Source {
    Lua(String),
    Snap(PathBuf),
}

/// One observation of a house: a Market scan or a Blizzard snapshot. `bands` maps a band
/// (number - 1) to the least time its auctions still had when seen.
pub(crate) struct ScanView {
    pub(crate) id: String,
    pub(crate) house: String,
    pub(crate) taken: i64,
    pub(crate) bands: HashMap<i64, i64>,
    source: Source,
    decoded: OnceLock<Result<ScanData, String>>,
}

impl ScanView {
    /// The listings, decoded once, when first asked.
    pub(crate) fn data(&self) -> io::Result<&ScanData> {
        self.decoded
            .get_or_init(|| {
                match &self.source {
                    Source::Lua(raw) => Lua::parse(raw)
                        .map_err(|e| invalid(format!("invalid market scan {}: {e}", self.id)))
                        .and_then(|(scan, _)| decode_lua_scan(&scan, &self.id)),
                    Source::Snap(path) => load_snap(path).map(|(_, rows)| snap_data(rows)),
                }
                .map_err(|e| e.to_string())
            })
            .as_ref()
            .map_err(|msg| invalid(msg.clone()))
    }

    #[cfg(test)]
    pub(crate) fn decoded(id: String, house: &str, taken: i64, bands: HashMap<i64, i64>, data: ScanData) -> ScanView {
        let decoded = OnceLock::new();
        let _ = decoded.set(Ok(data));
        ScanView { id, house: house.into(), taken, bands, source: Source::Snap(PathBuf::new()), decoded }
    }

    /// Two copies of one scan, which agree unless their headers or listings differ.
    fn agrees(&self, other: &ScanView) -> io::Result<bool> {
        if self.taken != other.taken || !self.house.eq_ignore_ascii_case(&other.house) {
            return Ok(false);
        }
        match (&self.source, &other.source) {
            (Source::Lua(a), Source::Lua(b)) if a == b => Ok(true),
            _ => Ok(self.bands == other.bands && self.data()?.same(other.data()?)),
        }
    }
}

fn game_scans(
    base: &Path,
    since: i64,
    until: Option<i64>,
    batches: &mut BTreeSet<String>,
) -> io::Result<HashMap<String, ScanView>> {
    let mut found: HashMap<String, ScanView> = HashMap::new();
    for path in batch_files(base)? {
        if path
            .file_stem()
            .and_then(|s| s.to_str()?.parse::<i64>().ok())
            .is_some_and(|n| n < since)
        {
            continue;
        }
        let Some(name) = path.file_name().and_then(|n| n.to_str()) else {
            continue;
        };
        if !batches.insert(name.to_owned()) {
            continue;
        }
        for view in archived(&path)? {
            if until.is_some_and(|u| view.taken > u) {
                continue;
            }
            match found.get(&view.id) {
                Some(prev) if !prev.agrees(&view)? => return Err(invalid(format!("conflicting market scan {}", view.id))),
                Some(_) => {}
                None => {
                    found.insert(view.id.clone(), view);
                }
            }
        }
    }
    Ok(found)
}

/// Availability needs every distinct listing, including bid-only items and closely spaced scans.
pub(crate) fn game_listings(
    base: &Path,
    batches: &mut BTreeSet<String>,
    mut record: impl FnMut(&str, u32, i64),
) -> io::Result<usize> {
    let scans = game_scans(base, 0, None, batches)?;
    let count = scans.len();
    for view in scans.into_values() {
        for (&item, rows) in &view.data()?.items {
            if rows.iter().any(|&(n, _, _)| n > 0) {
                record(&view.house, item, view.taken);
            }
        }
    }
    Ok(count)
}

/// Game batches saved since 'since' and snapshots first fetched since then, taken by 'until'.
/// Research keeps the later of any two observations of the same house within 60 seconds.
pub(crate) fn research_scans(base: &Path, since: i64, until: Option<i64>) -> io::Result<Vec<ScanView>> {
    let mut found = game_scans(base, since, until, &mut BTreeSet::new())?;
    for (faction, house) in houses(base)? {
        for (first, path) in snaps(base, house) {
            if first < since || until.is_some_and(|u| first > u) {
                continue;
            }
            let before = load_snap_before(&path)?;
            let bands = snapshot_bands(first, before).into();
            let id = format!("api:{house}@{first}");
            found.insert(
                id.clone(),
                ScanView { id, house: faction.clone(), taken: first, bands, source: Source::Snap(path), decoded: OnceLock::new() },
            );
        }
    }
    let mut all: Vec<ScanView> = found.into_values().collect();
    all.sort_by(|a, b| a.taken.cmp(&b.taken).then_with(|| a.id.cmp(&b.id)));
    let mut keep: Vec<Option<ScanView>> = Vec::with_capacity(all.len());
    let mut latest: HashMap<String, usize> = HashMap::new();
    for scan in all {
        if let Some(&prev) = latest.get(&scan.house)
            && keep[prev].as_ref().is_some_and(|p| scan.taken - p.taken <= 60)
        {
            keep[prev] = None;
        }
        latest.insert(scan.house.clone(), keep.len());
        keep.push(Some(scan));
    }
    Ok(keep.into_iter().flatten().collect())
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

impl MarketScan {
    fn of(view: &ScanView) -> io::Result<MarketScan> {
        let data = view.data()?;
        let mut items: BTreeMap<u32, ListingSummary> = BTreeMap::new();
        for good in data.goods_order() {
            let (item, bonus) = match &good {
                Good::Item(id) => (*id, ""),
                Good::Version(id, bonus) => (*id, bonus.as_str()),
            };
            for &(units, buyout, _) in data.rows_of(&good) {
                // a row's buyout is the whole listing's (`agent/money.md`)
                if units > 0 && buyout / units > 0 {
                    items.entry(item).or_default().record(buyout / units, units, bonus);
                }
            }
        }
        Ok(MarketScan { id: view.id.clone(), house: view.house.clone(), taken: view.taken.max(0) as u64, items })
    }
}

/// The newest scan of a faction's house taken by `as_of` (`research_scans`' last of it).
/// Read again whenever a file it could come from changed (its name, size or write time).
pub(crate) fn newest(base: &Path, house: &str, as_of: Option<u64>) -> io::Result<std::sync::Arc<MarketScan>> {
    type Kept = Vec<((String, Option<u64>), Vec<(PathBuf, u64, std::time::SystemTime)>, std::sync::Arc<MarketScan>)>;
    static KEPT: std::sync::Mutex<Kept> = std::sync::Mutex::new(Vec::new());
    let mut stamp = Vec::new();
    if let Ok(meta) = fs::metadata(api_dir(base).join("houses.json")) {
        stamp.push((api_dir(base).join("houses.json"), meta.len(), meta.modified()?));
    }
    for dir in [base.join("market"), api_dir(base).join("snap")] {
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
    let until = as_of.map(|t| i64::try_from(t).unwrap_or(i64::MAX));
    let all = research_scans(base, 0, until)?;
    let view = all.iter().rev().find(|s| s.taken > 0 && s.house.eq_ignore_ascii_case(house)).ok_or_else(|| {
        io::Error::new(
            io::ErrorKind::NotFound,
            format!("no Market scans or Blizzard API snapshots found for {house} in {}", base.display()),
        )
    })?;
    let scan = std::sync::Arc::new(MarketScan::of(view)?);
    let mut kept = KEPT.lock().unwrap();
    kept.retain(|(k, _, _)| *k != key);
    kept.push((key, stamp, scan.clone()));
    Ok(scan)
}

pub(crate) fn encode_market_page(raw: &str) -> io::Result<String> {
    use std::io::Write;
    let mut z = flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::new(4));
    z.write_all(raw.as_bytes())?;
    Ok(BASE64_STANDARD.encode(z.finish()?))
}

pub(crate) fn decode_market_page(encoded: &str) -> io::Result<String> {
    let compressed = BASE64_STANDARD.decode(encoded).map_err(|e| invalid(format!("invalid market page: {e}")))?;
    let mut decoder = Decompress::new(true);
    let mut out = Vec::new();
    // A truncated stream can yield every row before the missing checksum.
    loop {
        out.reserve(PAGE_BYTES);
        let rest = &compressed[decoder.total_in() as usize..];
        match decoder.decompress_vec(rest, &mut out, FlushDecompress::None) {
            Ok(Status::Ok) => continue,
            Ok(Status::StreamEnd) if decoder.total_in() as usize == compressed.len() =>
                return String::from_utf8(out).map_err(|e| invalid(format!("invalid market page: {e}"))),
            _ => return Err(invalid("invalid market page stream".into())),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{encode_market_page, newest};
    use std::fs;
    use flate2::{Compression, write::GzEncoder};
    use std::io::Write;

    #[test]
    fn money_words() {
        let lua = mlua::Lua::new();
        lua.load("WC={}").exec().unwrap();
        lua.load(include_str!("../addon/WowCompanion_Market/Coins.lua"))
            .exec()
            .unwrap();
        let coins: mlua::Function = lua.load("return WC.Trade.Coins").eval().unwrap();
        let pattern = regex::Regex::new(r"^(-?)(?:([0-9]+)g)?(?:([0-9]+)s)?(?:([0-9]+)c)?$").unwrap();
        let copper = |words: &str| {
            let parts = pattern
                .captures(words.trim())
                .filter(|m| m.iter().skip(2).any(|v| v.is_some()))?;
            let n = |i| parts.get(i).map_or(0, |v| v.as_str().parse::<i64>().unwrap());
            Some((if &parts[1] == "-" { -1 } else { 1 }) * (n(2) * 10000 + n(3) * 100 + n(4)))
        };
        for c in [
            0., 1., 99., 100., 101., 310., 9999., 10000., 10001., 31046., 62046., 1000000., 123456789.,
            -310., -1., 2.5, 99.5, -2.5, 0.4, 13759.5,
        ] {
            let words = super::money(c);
            assert_eq!(coins.call::<String>(c).unwrap(), words);
            assert_eq!(copper(&words), Some((c + 0.5).floor() as i64));
        }
        for bare in ["300", "3 10", "3g10", "", "g"] {
            assert_eq!(copper(bare), None)
        }
    }

    #[test]
    fn market_page_requires_one_complete_stream() {
        use base64::prelude::*;
        let page = "42\t1,100,2\n".repeat(10_000);
        let encoded = encode_market_page(&page).unwrap();
        assert_eq!(super::decode_market_page(&encoded).unwrap(), page);
        let mut bytes = BASE64_STANDARD.decode(encoded).unwrap();
        bytes.push(0);
        assert!(super::decode_market_page(&BASE64_STANDARD.encode(&bytes)).is_err());
        bytes.truncate(bytes.len() - 2);
        assert!(super::decode_market_page(&BASE64_STANDARD.encode(bytes)).is_err());
    }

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
        let page = encode_market_page("2246\t1,550000,3\n").unwrap();
        let dir_b64 = encode_market_page("2246").unwrap();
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
        let page90 = encode_market_page("2246\t1,100,2\n").unwrap();
        let dir90 = encode_market_page("2246").unwrap();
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

        // An auction listed twice the same is one; listed twice differently, the snapshot is refused.
        let dup_snap = dir.join("api/snap/114/2100.tsv.gz");
        {
            let mut gz = GzEncoder::new(fs::File::create(&dup_snap).unwrap(), Compression::fast());
            writeln!(gz, "before\t2000").unwrap();
            writeln!(gz, "77\t2246\t\t1\t100\tLONG").unwrap();
            writeln!(gz, "77\t2246\t\t1\t100\tLONG").unwrap();
            gz.finish().unwrap();
        }
        assert_eq!(newest(&dir, "Horde", None).unwrap().items[&2246].units, 1, "a row repeated the same is one auction");
        {
            let mut gz = GzEncoder::new(fs::File::create(&dup_snap).unwrap(), Compression::fast());
            writeln!(gz, "before\t2000").unwrap();
            writeln!(gz, "77\t2246\t\t1\t100\tLONG").unwrap();
            writeln!(gz, "77\t2246\t\t1\t200\tLONG").unwrap();
            gz.finish().unwrap();
        }
        let err = newest(&dir, "Horde", None).unwrap_err();
        assert!(err.to_string().contains("conflicting auction ID 77"), "{err}");

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn dedup_within_60s_keeps_later_and_packed_pages_decode_lazily() {
        let tmp = std::env::temp_dir().join(format!("wc-market-dedup-{}", std::process::id()));
        let _ = fs::remove_dir_all(&tmp);
        fs::create_dir_all(tmp.join("market")).unwrap();
        let t0 = 1_796_000_000i64;
        let rows_str = "100\t10,1000,4;13,1300,3\n200\t1,800,3;1,900,4,1:2\n";
        let keys_str = "100,200";
        let lua = format!(
            "WowCompanionMarketDB = {{\n[\"scans\"] = {{\n{{\n[\"id\"] = \"Horde@{t0}\",\n[\"house\"] = \"Horde\",\n[\"n\"] = 4,\n[\"versions\"] = 1,\n[\"bands\"] = {{ 1800, 7200, 43200, [0] = 0 }},\n[\"items\"] = {{ [\"pages\"] = {{ \"{}\" }}, [\"directory\"] = {{ \"{}\" }} }},\n[\"taken\"] = {t0},\n}},\n}},\n}}\n",
            encode_market_page(rows_str).unwrap(),
            encode_market_page(keys_str).unwrap(),
        );
        fs::write(tmp.join("market").join(format!("{t0}.lua")), lua).unwrap();
        let scans = super::research_scans(&tmp, 0, None).unwrap();
        assert_eq!(scans.len(), 1);
        assert!(scans[0].decoded.get().is_none());
        let d = scans[0].data().unwrap();
        assert_eq!(d.items[&100], vec![(10, 1000, 4), (13, 1300, 3)]);
        assert_eq!(d.versions[&(200, "".into())], vec![(1, 800, 3)]);
        assert_eq!(d.versions[&(200, "1:2".into())], vec![(1, 900, 4)]);

        fs::create_dir_all(tmp.join("api")).unwrap();
        fs::write(tmp.join("api/houses.json"), r#"{"Horde":114}"#).unwrap();
        let rows = [super::SnapRow { id: 1, item: 100, bonuses: String::new(), units: 5, each: 200, band: "LONG".into() }];
        for first in [t0 - 30, t0 + 3600] {
            super::keep_snap(&tmp, 114, first, first - 900, &rows).unwrap();
        }
        let mixed = super::research_scans(&tmp, 0, None).unwrap();
        assert_eq!(mixed.iter().map(|s| s.taken).collect::<Vec<_>>(), [t0, t0 + 3600]);
        assert_eq!(mixed[1].bands[&2], 6300);
        assert_eq!(mixed[1].data().unwrap().items[&100], [(5, 1000, 3)]);
        let replay = super::research_scans(&tmp, 0, Some(t0 - 1)).unwrap();
        assert_eq!(replay.len(), 1);
        assert_eq!(replay[0].taken, t0 - 30);
        let _ = fs::remove_dir_all(&tmp);
    }
}
