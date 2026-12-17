//! Offline market research & scan math:
//!   wow-companion market sales [house] [n]
//!   wow-companion market gaps [n]
//!   wow-companion market dips [house]
//!   wow-companion market board [house] [--stdout]
//!   wow-companion market history <id|name>... [--house H]

use std::{
    collections::{BTreeMap, HashMap, HashSet},
    fs,
    io::{self, Write},
    path::{Path, PathBuf},
    sync::OnceLock,
};

use crate::auctions::{self, DEMAND_COLUMNS};
use crate::market::{
    DIP, Good, MED_H, MIN_SEEN, PAIR_MAX, RATE, RawRow, ScanData, as_of_env, capitalize,
    decode_lua_scan_data, default_house, house_cut, money, now_as_of, py_float_str, py_round,
    read_archive_headers,
};

// --- Scan representation & lazy decoding --------------------------------------------------------

enum ScanSource {
    LuaRaw { raw: String },
    ApiSnap { path: PathBuf },
}

pub(crate) struct ScanView {
    pub(crate) id: String,
    pub(crate) house: String,
    pub(crate) taken: i64,
    pub(crate) bands: HashMap<i64, i64>,
    source: ScanSource,
    decoded: OnceLock<Result<ScanData, String>>,
}

impl ScanView {
    pub(crate) fn data(&self) -> io::Result<&ScanData> {
        let res = self.decoded.get_or_init(|| match &self.source {
            ScanSource::LuaRaw { raw } => decode_lua_scan_data(raw, &self.id).map_err(|e| e.to_string()),
            ScanSource::ApiSnap { path } => decode_api_snap_data(path).map_err(|e| e.to_string()),
        });
        res.as_ref()
            .map_err(|msg| io::Error::new(io::ErrorKind::InvalidData, msg.clone()))
    }
}

fn decode_api_snap_data(path: &Path) -> io::Result<ScanData> {
    let (_, rows) = auctions::load_snap(path)?;
    let gear: HashSet<u32> = rows.iter().filter(|r| !r.bonuses.is_empty()).map(|r| r.item).collect();
    let mut data = ScanData {
        has_versions: !gear.is_empty(),
        ..Default::default()
    };
    for r in rows {
        let row: RawRow = (r.units, r.units * r.each, auctions::band_num(&r.band));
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
    Ok(data)
}

fn read_archive_file(path: &Path) -> io::Result<Vec<ScanView>> {
    Ok(read_archive_headers(path)?
        .into_iter()
        .map(|h| ScanView {
            id: h.id,
            house: h.house,
            taken: h.taken,
            bands: h.bands,
            source: ScanSource::LuaRaw { raw: h.raw },
            decoded: OnceLock::new(),
        })
        .collect())
}

/// Combined game scans (`market/*.lua`) and Blizzard API snapshots (`api/snap/<house>/*.tsv.gz`),
/// thinned per house within 60 seconds (matching `market.py:scans` / `research_series`).
pub(crate) fn research_scans(base: &Path, since: i64, until: Option<i64>) -> io::Result<Vec<ScanView>> {
    let mut found: HashMap<String, ScanView> = HashMap::new();
    let market_dir = base.join("market");
    if let Ok(entries) = fs::read_dir(&market_dir) {
        let mut files: Vec<PathBuf> = entries
            .flatten()
            .map(|e| e.path())
            .filter(|p| {
                p.extension().is_some_and(|e| e == "lua")
                    && p.file_stem()
                        .and_then(|s| s.to_str())
                        .and_then(|s| s.parse::<i64>().ok())
                        .is_some_and(|n| n >= since)
            })
            .collect();
        files.sort();
        for path in files {
            for view in read_archive_file(&path)? {
                if until.is_some_and(|u| view.taken > u) {
                    continue;
                }
                found.insert(view.id.clone(), view);
            }
        }
    }
    if let Some(cfg) = auctions::load_config(base)
        && let Ok(houses) = cfg.houses()
    {
        for (house, faction) in houses {
            for (first, path) in auctions::snaps(base, house) {
                if first < since || until.is_some_and(|u| first > u) {
                    continue;
                }
                let before = auctions::load_snap_before(&path)?;
                let lag = if before > 0 { Some(first - before) } else { None };
                let mut bands = HashMap::new();
                for b in ["SHORT", "MEDIUM", "LONG", "VERY_LONG"] {
                    let k = (auctions::band_num(b) as i64) - 1;
                    let v = match lag {
                        Some(l) => (auctions::least_band(b) - l).max(0),
                        None => 0,
                    };
                    bands.insert(k, v);
                }
                let sid = format!("api:{house}@{first}");
                found.insert(
                    sid.clone(),
                    ScanView {
                        id: sid,
                        house: faction.to_owned(),
                        taken: first,
                        bands,
                        source: ScanSource::ApiSnap { path },
                        decoded: OnceLock::new(),
                    },
                );
            }
        }
    }
    // Thin close observations per house (keep latest within 60 seconds), matching `market.py:research_series`.
    let mut all: Vec<ScanView> = found.into_values().collect();
    all.sort_by(|a, b| a.taken.cmp(&b.taken).then_with(|| a.id.cmp(&b.id)));
    let mut keep: Vec<Option<ScanView>> = Vec::with_capacity(all.len());
    let mut latest: HashMap<String, usize> = HashMap::new();
    for scan in all {
        if let Some(&prev_idx) = latest.get(&scan.house)
            && let Some(prev) = keep[prev_idx].as_ref()
            && scan.taken - prev.taken <= 60
        {
            keep[prev_idx] = None;
        }
        let idx = keep.len();
        latest.insert(scan.house.clone(), idx);
        keep.push(Some(scan));
    }
    Ok(keep.into_iter().flatten().collect())
}

// --- Pure scan math (matching tools/scan_math.py) -----------------------------------------------

/// `[(each_copper, units)]` cheapest first.
pub(crate) fn levels(rows: &[RawRow]) -> Vec<(i64, u64)> {
    let mut d: BTreeMap<i64, u64> = BTreeMap::new();
    for &(n, buyout, _) in rows {
        if n > 0 && buyout > 0 {
            let each = py_round(buyout as f64 / n as f64);
            *d.entry(each).or_insert(0) += n;
        }
    }
    d.into_iter().collect()
}

pub(crate) fn gone_between(a: &ScanView, b: &ScanView) -> io::Result<HashMap<u32, (u64, f64)>> {
    let gap = b.taken - a.taken;
    let ad = a.data()?;
    let bd = b.data()?;
    let mut out = HashMap::new();
    for (&item, rows) in &ad.items {
        let mut still: HashMap<(u64, u64), usize> = HashMap::new();
        if let Some(b_rows) = bd.items.get(&item) {
            for &(n, bo, _) in b_rows {
                *still.entry((n, bo)).or_insert(0) += 1;
            }
        }
        let mut units = 0u64;
        let mut copper = 0.0f64;
        for &(n, buyout, band) in rows {
            if n == 0 || buyout == 0 {
                continue;
            }
            if let Some(c) = still.get_mut(&(n, buyout))
                && *c > 0
            {
                *c -= 1;
            } else if a.bands.get(&((band as i64) - 1)).copied().unwrap_or(0) > gap {
                units += n;
                copper += buyout as f64;
            }
        }
        if units > 0 {
            out.insert(item, (units, copper));
        }
    }
    Ok(out)
}

pub(crate) fn buyers(a: &ScanView, b: &ScanView, good: &Good) -> io::Result<Option<u64>> {
    let gap = b.taken - a.taken;
    let ad = a.data()?;
    let bd = b.data()?;
    let mut still: HashMap<(u64, u64), usize> = HashMap::new();
    for &(n, bo, _) in bd.rows_of(good) {
        if n > 0 && bo > 0 {
            *still.entry((n, bo)).or_insert(0) += 1;
        }
    }
    let mut stayed_min: Option<f64> = None;
    let mut left: Vec<(f64, u64)> = Vec::new();
    for &(n, bo, band) in ad.rows_of(good) {
        if n == 0 || bo == 0 {
            continue;
        }
        if let Some(c) = still.get_mut(&(n, bo))
            && *c > 0
        {
            *c -= 1;
            let each = bo as f64 / n as f64;
            stayed_min = Some(stayed_min.map_or(each, |m| m.min(each)));
        } else if a.bands.get(&((band as i64) - 1)).copied().unwrap_or(0) > gap {
            left.push((bo as f64 / n as f64, n));
        }
    }
    let Some(s) = stayed_min else {
        return Ok(None);
    };
    let mut new_stacks: HashMap<u64, usize> = HashMap::new();
    for ((n, _), c) in still {
        if c > 0 {
            *new_stacks.entry(n).or_insert(0) += c;
        }
    }
    left.sort_by(|x, y| x.0.total_cmp(&y.0).then_with(|| x.1.cmp(&y.1)));
    let mut sold = 0u64;
    for (each, n) in left {
        if let Some(c) = new_stacks.get_mut(&n)
            && *c > 0
        {
            *c -= 1;
        } else if each <= s + 0.5 {
            sold += n;
        }
    }
    Ok(Some(sold))
}

pub(crate) fn buyer_pairs<'a>(window: &[&'a ScanView]) -> Vec<(&'a ScanView, &'a ScanView)> {
    window
        .windows(2)
        .filter(|w| {
            let dt = w[1].taken - w[0].taken;
            dt > 600 && dt <= PAIR_MAX
        })
        .map(|w| (w[0], w[1]))
        .collect()
}

pub(crate) fn buyer_rate(pairs: &[(&ScanView, &ScanView)], good: &Good) -> io::Result<Option<f64>> {
    let mut seconds = 0i64;
    let mut units = 0u64;
    for &(a, b) in pairs {
        if let Some(left) = buyers(a, b, good)? {
            units += left;
            seconds += b.taken - a.taken;
        }
    }
    Ok((seconds > 0).then(|| (units as f64) * 86400.0 / (seconds as f64)))
}

// --- Reports: sales, gaps, dips, board, history -------------------------------------------------

fn last_two<'a>(all: &'a [ScanView]) -> BTreeMap<String, (&'a ScanView, &'a ScanView)> {
    let mut by_house: BTreeMap<String, Vec<&'a ScanView>> = BTreeMap::new();
    for s in all {
        by_house.entry(s.house.clone()).or_default().push(s);
    }
    let mut pairs = BTreeMap::new();
    for (house, mut lst) in by_house {
        lst.sort_by_key(|s| s.taken);
        if lst.len() >= 2 {
            pairs.insert(house, (lst[lst.len() - 2], lst[lst.len() - 1]));
        }
    }
    pairs
}

pub(crate) fn sales_text(base: &Path, house: Option<&str>, n: usize) -> io::Result<String> {
    let all = research_scans(base, 0, as_of_env())?;
    let pairs = last_two(&all);
    let census = crate::items::load()?;
    let mut out = String::new();
    use std::fmt::Write as _;
    for (h, (a, b)) in pairs {
        if let Some(want) = house
            && !h.eq_ignore_ascii_case(want)
        {
            continue;
        }
        let left = gone_between(a, b)?;
        let hours = (b.taken - a.taken) as f64 / 3600.0;
        let total_units: u64 = left.values().map(|&(u, _)| u).sum();
        let total_copper: f64 = left.values().map(|&(_, c)| c).sum();
        let _ = writeln!(
            out,
            "{h}: scans {hours:.1} h apart, {} items gone, {total_units} units, {}",
            left.len(),
            money(total_copper)
        );
        let mut sorted: Vec<(u32, u64, f64)> = left.into_iter().map(|(id, (u, c))| (id, u, c)).collect();
        sorted.sort_by(|x, y| y.2.total_cmp(&x.2));
        for (item, units, copper) in sorted.into_iter().take(n) {
            let name = census.name(item).map(str::to_owned).unwrap_or_else(|| item.to_string());
            let _ = writeln!(
                out,
                "   {name}: {units} gone, {} ({} each)",
                money(copper),
                money(copper / units as f64)
            );
        }
    }
    Ok(out)
}

pub(crate) fn gaps_text(base: &Path, n: usize) -> io::Result<String> {
    let all = research_scans(base, 0, as_of_env())?;
    let pairs = last_two(&all);
    let (Some(&(ha, hb)), Some(&(aa, ab))) = (pairs.get("Horde"), pairs.get("Alliance")) else {
        return Ok("needs two scans of both the Horde and the Alliance house\n".into());
    };
    let mut stacks: HashSet<u32> = HashSet::new();
    for s in &all {
        for (&item, rows) in &s.data()?.items {
            if rows.iter().any(|&(cnt, _, _)| cnt > 1) {
                stacks.insert(item);
            }
        }
    }
    let h = gone_between(ha, hb)?;
    let a = gone_between(aa, ab)?;
    let mut rows: Vec<(f64, u32, f64, u64, f64, u64)> = Vec::new();
    for (&item, &(hu, hg)) in &h {
        if !stacks.contains(&item) {
            continue;
        }
        let Some(&(au, ag)) = a.get(&item) else { continue };
        if hu < 2 || au < 2 {
            continue;
        }
        let hp = hg / hu as f64;
        let ap = ag / au as f64;
        let lo = hp.min(ap);
        let hi = hp.max(ap);
        rows.push(((hi * 0.95 - lo) * (hu.min(au) as f64), item, hp, hu, ap, au));
    }
    rows.sort_by(|x, y| {
        y.0.total_cmp(&x.0)
            .then_with(|| y.1.cmp(&x.1))
    });
    let close = rows
        .iter()
        .filter(|r| (r.2.max(r.4) - r.2.min(r.4)) / r.2.min(r.4) <= 0.15)
        .count();
    let census = crate::items::load()?;
    let mut out = String::new();
    use std::fmt::Write as _;
    let _ = writeln!(
        out,
        "stackable goods gone 2+ units on both faction houses: {}; within 15%: {close}",
        rows.len()
    );
    for &(_, item, hp, hu, ap, au) in rows.iter().take(n) {
        let way = if ap < hp {
            "Alliance -> Horde"
        } else {
            "Horde -> Alliance"
        };
        let name = census.name(item).map(str::to_owned).unwrap_or_else(|| item.to_string());
        let _ = writeln!(
            out,
            "   {name}: Horde {} each x{hu}, Alliance {} each x{au} ({way})",
            money(hp),
            money(ap)
        );
    }
    Ok(out)
}

pub(crate) fn dips_text(base: &Path, house: Option<&str>) -> io::Result<String> {
    let house = capitalize(&match house {
        Some(h) => h.to_owned(),
        None => default_house(base)?,
    });
    let all = research_scans(base, 0, as_of_env())?;
    let mut lst: Vec<&ScanView> = all.iter().filter(|s| s.house.eq_ignore_ascii_case(&house)).collect();
    lst.sort_by_key(|s| s.taken);
    if lst.len() < 2 {
        return Ok(format!("{house}: fewer than two scans archived\n"));
    }
    let now = now_as_of();
    let latest = lst[lst.len() - 1];
    let age = (now - latest.taken) as f64 / 3600.0;
    let back: Vec<&ScanView> = lst[..lst.len() - 1]
        .iter()
        .copied()
        .filter(|s| latest.taken - s.taken <= MED_H * 3600)
        .collect();
    let mut floors: HashMap<u32, Vec<i64>> = HashMap::new();
    for s in &back {
        for (&item, rows) in &s.data()?.items {
            let lv = levels(rows);
            if !lv.is_empty() {
                floors.entry(item).or_default().push(lv[0].0);
            }
        }
    }
    let mut window = back.clone();
    window.push(latest);
    let pairs = buyer_pairs(&window);
    let hours: f64 = pairs.iter().map(|&(a, b)| (b.taken - a.taken) as f64).sum::<f64>() / 3600.0;
    let mut out = String::new();
    use std::fmt::Write as _;
    let _ = writeln!(
        out,
        "{house}: newest scan {age:.1} h old; {} scans in the {MED_H} h before it, {} pairs covering {hours:.1} h",
        back.len(),
        pairs.len()
    );
    if hours < 12.0 {
        let _ = writeln!(out, "   under 12 h of scan pairs: no rate to trust; scan again under 2 h apart");
        return Ok(out);
    }
    let mut stack: HashSet<u32> = HashSet::new();
    for s in &lst {
        for (&item, rows) in &s.data()?.items {
            if rows.iter().any(|&(cnt, _, _)| cnt > 1) {
                stack.insert(item);
            }
        }
    }
    let cut = house_cut(&house);
    struct DipRow {
        edge: f64,
        item: u32,
        low: i64,
        med: i64,
        rate: f64,
        units: u64,
        cost: i64,
        line: i64,
        relist: i64,
        gain: f64,
        ahead: u64,
    }
    let mut found = Vec::new();
    for (&item, rows) in &latest.data()?.items {
        if !stack.contains(&item) {
            continue;
        }
        let Some(fl) = floors.get_mut(&item) else { continue };
        if fl.len() < MIN_SEEN {
            continue;
        }
        fl.sort_unstable();
        let med = fl[fl.len() / 2];
        let lv = levels(rows);
        if lv.is_empty() || (lv[0].0 as f64) > (1.0 - DIP) * (med as f64) {
            continue;
        }
        let Some(rate) = buyer_rate(&pairs, &Good::Item(item))? else { continue };
        if rate < RATE {
            continue;
        }
        let line = ((1.0 - DIP) * (med as f64)) as i64;
        let mut units = 0u64;
        let mut cost = 0i64;
        let mut ahead = 0u64;
        for &(each, n) in &lv {
            if each <= line {
                units += n;
                cost += each * (n as i64);
            } else if each <= med {
                ahead += n;
            }
        }
        let gain = (units as f64) * (med as f64) * (1.0 - cut) - (cost as f64);
        found.push(DipRow {
            edge: gain / (cost as f64),
            item,
            low: lv[0].0,
            med,
            rate,
            units,
            cost,
            line,
            relist: med,
            gain,
            ahead,
        });
    }
    found.sort_by(|a, b| b.edge.total_cmp(&a.edge).then_with(|| b.item.cmp(&a.item)));
    let census = crate::items::load()?;
    let _ = writeln!(
        out,
        "   {} dips (floor {:.0}%+ under its median, {}+ a day buying); prices each:",
        found.len(),
        DIP * 100.0,
        RATE as i64
    );
    for d in found {
        let name = census.name(d.item).map(str::to_owned).unwrap_or_else(|| d.item.to_string());
        let pct_under = (1.0 - (d.low as f64) / (d.med as f64)) * 100.0;
        let sign = if d.gain >= 0.0 { "+" } else { "" };
        let _ = writeln!(
            out,
            "   {name} ({}): floor {}, median {} ({pct_under:.0}% under), {:.0} a day; {} listed under {} ({:.1} days of buyers) for {} in all; at the median {}: {sign}{} in all after the {:.0}% cut; {} more listed from {} to it ({:.1} days)",
            d.item,
            money(d.low as f64),
            money(d.med as f64),
            d.rate,
            d.units,
            money(d.line as f64),
            d.units as f64 / d.rate,
            money(d.cost as f64),
            money(d.relist as f64),
            money(d.gain),
            cut * 100.0,
            d.ahead,
            money(d.line as f64),
            d.ahead as f64 / d.rate,
        );
    }
    let _ = writeln!(out, "   before the deposit, which the house names per item at posting: lost if it does not sell");
    Ok(out)
}

pub(crate) const BOARD_COLUMNS: [&str; 21] = [
    "item", "version", "name", "stacks", "floor_copper", "median48_copper", "min7_copper", "max7_copper",
    "listed", "under48", "buyers_day", "copper_day", "days_listed", "next_level", "scans7",
    "filled_day", "cheap_day", "dear_day", "alone_day", "bc_mean_copper", "bc_median_copper",
];

pub(crate) fn board_text(base: &Path, house: Option<&str>, stdout_mode: bool) -> io::Result<String> {
    let house = capitalize(&match house {
        Some(h) => h.to_owned(),
        None => default_house(base)?,
    });
    let all = research_scans(base, 0, as_of_env())?;
    let mut lst: Vec<&ScanView> = all.iter().filter(|s| s.house.eq_ignore_ascii_case(&house)).collect();
    lst.sort_by_key(|s| s.taken);
    if lst.len() < 2 {
        return Ok(format!("{house}: fewer than two scans archived\n"));
    }
    let last = lst[lst.len() - 1];
    let week: Vec<&ScanView> = lst
        .iter()
        .copied()
        .filter(|s| last.taken - s.taken <= 7 * 86400)
        .collect();
    let back: Vec<&ScanView> = week
        .iter()
        .copied()
        .filter(|s| last.taken - s.taken <= MED_H * 3600)
        .collect();
    let pairs = buyer_pairs(&back);
    let hours: f64 = pairs.iter().map(|&(a, b)| (b.taken - a.taken) as f64).sum::<f64>() / 3600.0;

    let mut floors7: HashMap<Good, Vec<i64>> = HashMap::new();
    let mut floors48: HashMap<Good, Vec<i64>> = HashMap::new();
    let mut stack: HashSet<Good> = HashSet::new();
    for &s in &week {
        let recent = last.taken - s.taken <= MED_H * 3600;
        let d = s.data()?;
        for good in d.goods_order() {
            let rows = d.rows_of(&good);
            if rows.iter().any(|&(cnt, _, _)| cnt > 1) {
                stack.insert(good.clone());
            }
            let lv = levels(rows);
            if !lv.is_empty() {
                floors7.entry(good.clone()).or_default().push(lv[0].0);
                if recent {
                    floors48.entry(good).or_default().push(lv[0].0);
                }
            }
        }
    }
    let now = now_as_of();
    let (api, api_hours) = match auctions::house_of(base, &house) {
        Some(hid) => auctions::demand(base, hid, 24.0, Some(now)),
        None => (BTreeMap::new(), 0.0),
    };
    let census = crate::items::load()?;
    let mut header = String::new();
    use std::fmt::Write as _;
    let _ = writeln!(
        header,
        "{house}: newest scan {:.1} h old; {} scans in 7 days, {} pairs covering {hours:.1} h of the last 48 h (the buyers come from those)",
        (now - last.taken) as f64 / 3600.0,
        week.len(),
        pairs.len()
    );
    let _ = writeln!(
        header,
        "   {}: Blizzard's data, {api_hours:.1} h of the last 24 in pairs under 2 h",
        DEMAND_COLUMNS.join(", ")
    );

    let last_data = last.data()?;
    let last_goods = last_data.goods_order();
    let mut tsv = String::new();
    tsv.push_str(&BOARD_COLUMNS.join("\t"));
    tsv.push('\n');
    for good in &last_goods {
        let rows = last_data.rows_of(good);
        let lv = levels(rows);
        if lv.is_empty() {
            continue;
        }
        let med = floors48.get_mut(good).and_then(|v| {
            if v.is_empty() {
                None
            } else {
                v.sort_unstable();
                Some(v[v.len() / 2])
            }
        });
        let rate = buyer_rate(&pairs, good)?;
        let listed: u64 = lv.iter().map(|&(_, n)| n).sum();
        let (item_id, version) = match good {
            Good::Item(id) => (*id, ""),
            Good::Version(id, v) => (*id, v.as_str()),
        };
        let name = census.name(item_id).unwrap_or("");
        let is_stack = if stack.contains(good) { 1 } else { 0 };
        let f7 = &floors7[good];
        let min7 = f7.iter().copied().min().unwrap_or(0);
        let max7 = f7.iter().copied().max().unwrap_or(0);
        let med_s = med.map(|m| m.to_string()).unwrap_or_default();
        let under48_s = med
            .map(|m| lv.iter().filter(|&&(e, _)| e < m).map(|&(_, n)| n).sum::<u64>().to_string())
            .unwrap_or_default();
        let rate_s = rate.map(|r| format!("{r:.1}")).unwrap_or_default();
        let copper_day_s = rate.map(|r| py_round(r * lv[0].0 as f64).to_string()).unwrap_or_default();
        let days_listed_s = rate
            .filter(|&r| r != 0.0)
            .map(|r| format!("{:.1}", listed as f64 / r))
            .unwrap_or_default();
        let next_level_s = if lv.len() > 1 {
            format!("{:.2}", lv[1].0 as f64 / lv[0].0 as f64)
        } else {
            String::new()
        };
        let dr = auctions::demand_row(api.get(&item_id), api_hours);
        let opt_f = |v: Option<f64>| v.map(py_float_str).unwrap_or_default();
        let opt_i = |v: Option<i64>| v.map(|x| x.to_string()).unwrap_or_default();
        let opt_u = |v: Option<u64>| v.map(|x| x.to_string()).unwrap_or_default();
        let _ = writeln!(
            tsv,
            "{item_id}\t{version}\t{name}\t{is_stack}\t{}\t{med_s}\t{min7}\t{max7}\t{listed}\t{under48_s}\t{rate_s}\t{copper_day_s}\t{days_listed_s}\t{next_level_s}\t{}\t{}\t{}\t{}\t{}\t{}\t{}",
            lv[0].0,
            f7.len(),
            opt_f(dr.filled_day),
            opt_f(dr.cheap_day),
            opt_f(dr.dear_day),
            opt_f(dr.alone_day),
            opt_i(dr.bc_mean_copper),
            opt_u(dr.bc_median_copper),
        );
    }

    if stdout_mode {
        Ok(header + &tsv)
    } else {
        let path = base.join(format!("board-{}-{}.tsv", house.to_lowercase(), last.taken));
        let mut f = fs::File::create(&path)?;
        f.write_all(tsv.as_bytes())?;
        let _ = writeln!(header, "   {} goods, one row each: {}", last_goods.len(), path.display());
        let _ = writeln!(header, "   columns: {}", BOARD_COLUMNS.join(", "));
        Ok(header)
    }
}

pub(crate) fn history_text(base: &Path, wanted: &[String], house: Option<&str>, last_n: usize) -> io::Result<String> {
    let house = capitalize(&match house {
        Some(h) => h.to_owned(),
        None => default_house(base)?,
    });
    let all = research_scans(base, 0, as_of_env())?;
    let mut lst: Vec<&ScanView> = all.iter().filter(|s| s.house.eq_ignore_ascii_case(&house)).collect();
    lst.sort_by_key(|s| s.taken);
    if lst.is_empty() {
        return Ok(format!("{house}: no scans archived\n"));
    }
    let newest = lst[lst.len() - 1];
    let now = now_as_of();
    let (api, api_hours) = match auctions::house_of(base, &house) {
        Some(hid) => auctions::demand(base, hid, 24.0, Some(now)),
        None => (BTreeMap::new(), 0.0),
    };
    let census = crate::items::load()?;
    let mut out = String::new();
    use std::fmt::Write as _;
    let _ = writeln!(
        out,
        "{house}: {} scans from {}; newest {}",
        lst.len(),
        auctions::local_d_hm(lst[0].taken),
        auctions::local_d_hm(newest.taken)
    );
    let newest_data = newest.data()?;
    let newest_goods = newest_data.goods_order();
    let window = &lst[lst.len().saturating_sub(last_n)..];
    let pairs = buyer_pairs(window);

    for w in wanted {
        let item = if !w.is_empty() && w.bytes().all(|b| b.is_ascii_digit()) {
            w.parse::<u32>().ok()
        } else {
            census.named(w).into_iter().next()
        };
        let Some(item) = item else {
            let _ = writeln!(out, "== {w}: no item by that name");
            continue;
        };
        let mut versions: Vec<Good> = newest_goods
            .iter()
            .filter(|g| matches!(g, Good::Version(id, _) if *id == item))
            .cloned()
            .collect();
        versions.sort();
        let mut goods_list = vec![Good::Item(item)];
        goods_list.extend(versions.iter().cloned());
        let name = census.name(item).map(str::to_owned).unwrap_or_else(|| item.to_string());
        for good in goods_list {
            let suffix = match &good {
                Good::Version(_, b) => {
                    if b.is_empty() {
                        " version without bonuses".to_owned()
                    } else {
                        format!(" version {b}")
                    }
                }
                Good::Item(_) => {
                    if !versions.is_empty() {
                        ", every version".to_owned()
                    } else {
                        String::new()
                    }
                }
            };
            let _ = writeln!(out, "== {name} ({item}){suffix}");
            let mut row_parts = Vec::new();
            for &s in window {
                let sd = s.data()?;
                if matches!(good, Good::Version(_, _)) && !sd.has_versions {
                    row_parts.push(format!("{} versions not read", auctions::local_d_hm(s.taken)));
                    continue;
                }
                let lv = levels(sd.rows_of(&good));
                let floor_s = lv.first().map(|&(e, _)| money(e as f64)).unwrap_or_else(|| "-".into());
                let total_n: u64 = lv.iter().map(|&(_, n)| n).sum();
                row_parts.push(format!("{} floor {floor_s} n{total_n}", auctions::local_d_hm(s.taken)));
            }
            let _ = writeln!(out, "   {}", row_parts.join(" | "));
            let book_parts: Vec<String> = levels(newest_data.rows_of(&good))
                .into_iter()
                .take(14)
                .map(|(e, n)| format!("{} x{n}", money(e as f64)))
                .collect();
            let _ = writeln!(out, "   book now, each x units: {}", book_parts.join(", "));
            let mut pair_parts = Vec::new();
            for &(a, b) in &pairs {
                let dt = (b.taken - a.taken) as f64 / 3600.0;
                let bv = match buyers(a, b, &good)? {
                    Some(v) => v.to_string(),
                    None => "None".into(),
                };
                pair_parts.push(format!("{dt:.1}h:{bv}"));
            }
            let _ = writeln!(out, "   buyers per pair: {}", pair_parts.join(" "));
        }
        if !api.is_empty() || api_hours != 0.0 {
            let got = auctions::demand_row(api.get(&item), api_hours);
            let opt_f = |v: Option<f64>| v.map(py_float_str).unwrap_or_else(|| "None".into());
            let bc_mean = got
                .bc_mean_copper
                .map(|v| format!("bc_mean {} each", money(v as f64)))
                .unwrap_or_else(|| "bc_mean_copper None".into());
            let bc_med = got
                .bc_median_copper
                .map(|v| format!("bc_median {} each", money(v as f64)))
                .unwrap_or_else(|| "bc_median_copper None".into());
            let _ = writeln!(
                out,
                "   Blizzard's data, last 24 h ({api_hours:.1} h in pairs under 2 h): filled_day {}, cheap_day {}, dear_day {}, alone_day {}, {bc_mean}, {bc_med} (market_query gone, item {item})",
                opt_f(got.filled_day),
                opt_f(got.cheap_day),
                opt_f(got.dear_day),
                opt_f(got.alone_day),
            );
        }
    }
    Ok(out)
}

// --- CLI dispatch (`wow-companion market ...`) --------------------------------------------------

pub(crate) fn run_cli_text(base: &Path, args: &[String]) -> io::Result<String> {
    match args.first().map(String::as_str) {
        Some("sales") => {
            let mut house = None;
            let mut n = 12usize;
            for a in &args[1..] {
                if !a.is_empty() && a.bytes().all(|b| b.is_ascii_digit()) {
                    n = a.parse().unwrap_or(12);
                } else if house.is_none() {
                    house = Some(a.as_str());
                }
            }
            sales_text(base, house, n)
        }
        Some("gaps") => {
            let n = args.get(1).and_then(|s| s.parse().ok()).unwrap_or(20);
            gaps_text(base, n)
        }
        Some("dips") => {
            let house = args.get(1).map(String::as_str);
            dips_text(base, house)
        }
        Some("board") => {
            let stdout_mode = args[1..].iter().any(|a| a == "--stdout");
            let house = args[1..].iter().find(|a| a.as_str() != "--stdout").map(String::as_str);
            board_text(base, house, stdout_mode)
        }
        Some("history") if args.len() > 1 => {
            let mut wanted = Vec::new();
            let mut house: Option<String> = None;
            let mut i = 1;
            while i < args.len() {
                if args[i] == "--house" {
                    i += 1;
                    house = args.get(i).cloned();
                } else {
                    wanted.push(args[i].clone());
                }
                i += 1;
            }
            history_text(base, &wanted, house.as_deref(), 30)
        }
        _ => Err(io::Error::other(
            "usage: wow-companion market <sales [house] [n] | gaps [n] | dips [house] | board [house] [--stdout] | history <id|name>... [--house H]>",
        )),
    }
}

pub(crate) fn command(args: &[String]) -> io::Result<()> {
    let base = crate::items::gamedata::home_dir()?;
    print!("{}", run_cli_text(&base, args)?);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn money_and_levels_and_buyers_match_rules() {
        assert_eq!(money(0.0), "0c");
        assert_eq!(money(310.0), "3s10c");
        assert_eq!(money(31046.0), "3g10s46c");
        assert_eq!(money(50000.0), "5g");
        assert_eq!(money(-310.0), "-3s10c");
        assert_eq!(money(13759.5), "1g37s60c");

        let lv = levels(&[(2, 200, 3), (3, 300, 3), (1, 150, 3), (5, 0, 3)]);
        assert_eq!(lv, vec![(100, 5), (150, 1)]);

        // buyer_rate distinguishes measured zero from no evidence (None)
        let make = |taken: i64, prices: &[u64]| -> ScanView {
            let mut items = HashMap::new();
            items.insert(7u32, prices.iter().map(|&p| (1u64, p, 3u8)).collect::<Vec<_>>());
            let mut data = ScanData::default();
            data.items = items;
            data.item_order = vec![7];
            let cell = OnceLock::new();
            let _ = cell.set(Ok(data));
            ScanView {
                id: format!("Horde@{taken}"),
                house: "Horde".into(),
                taken,
                bands: HashMap::from([(2, 7200)]),
                source: ScanSource::ApiSnap { path: PathBuf::new() },
                decoded: cell,
            }
        };
        let t0 = 1_796_000_000i64;
        let s0 = make(t0, &[50, 100]);
        let s1 = make(t0 + 3600, &[100]);
        let s2 = make(t0 + 7200, &[]);
        let full = vec![&s0, &s1, &s2];
        assert_eq!(buyer_rate(&buyer_pairs(&full), &Good::Item(7)).unwrap(), Some(24.0));
        let tail = vec![&s1, &s2];
        assert_eq!(buyer_rate(&buyer_pairs(&tail), &Good::Item(7)).unwrap(), None);
    }

    #[test]
    fn dedup_within_60s_keeps_later_and_packed_pages_decode_lazily() {
        let tmp = std::env::temp_dir().join(format!("wc-market-dedup-{}", std::process::id()));
        let _ = fs::remove_dir_all(&tmp);
        fs::create_dir_all(tmp.join("market")).unwrap();
        let t0 = 1_796_000_000i64;
        let rows_str = "100\t10,1000,4;13,1300,3\n200\t1,800,3;1,900,4,1:2";
        let keys_str = "100,200";
        let enc = |s: &str| {
            use flate2::{Compression, write::ZlibEncoder};
            let mut e = ZlibEncoder::new(Vec::new(), Compression::default());
            e.write_all(s.as_bytes()).unwrap();
            crate::market::encode_base64(&e.finish().unwrap())
        };
        let lua = format!(
            "WowCompanionMarketDB = {{\n[\"scans\"] = {{\n{{\n[\"id\"] = \"Horde@{t0}\",\n[\"house\"] = \"Horde\",\n[\"n\"] = 4,\n[\"versions\"] = 1,\n[\"bands\"] = {{ 1800, 7200, 43200, [0] = 0 }},\n[\"items\"] = {{ [\"pages\"] = {{ \"{}\" }}, [\"directory\"] = {{ \"{}\" }} }},\n[\"taken\"] = {t0},\n}},\n}},\n}}\n",
            enc(rows_str),
            enc(keys_str),
        );
        fs::write(tmp.join("market").join(format!("{t0}.lua")), lua).unwrap();
        let scans = research_scans(&tmp, 0, None).unwrap();
        assert_eq!(scans.len(), 1);
        let d = scans[0].data().unwrap();
        assert_eq!(d.items[&100], vec![(10, 1000, 4), (13, 1300, 3)]);
        assert_eq!(d.versions[&(200, "".into())], vec![(1, 800, 3)]);
        assert_eq!(d.versions[&(200, "1:2".into())], vec![(1, 900, 4)]);
        let _ = fs::remove_dir_all(&tmp);
    }
}
