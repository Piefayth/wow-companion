//! Offline market research over every scan (`market::research_scans`) and scan math:
//!   wow-companion market sales [house] [n]
//!   wow-companion market gaps [n]
//!   wow-companion market dips [house]
//!   wow-companion market board [house] [--top N] [--items ID]...
//!   wow-companion market history <id|name>... [--house H]

use std::{
    borrow::Cow,
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    io,
    path::Path,
};

use crate::auctions::{self, DEMAND_COLUMNS};
use crate::market::{
    DIP, Listed, MED_H, MIN_SEEN, PAIR_MAX, RATE, Row, ScanView, as_of_env, capitalize, default_house,
    house_cut, money, now_as_of, py_float_str, py_round, research_scans,
};

// --- Scan math ----------------------------------------------------------------------------------

fn each(r: &Row) -> i64 {
    py_round(r.buyout as f64 / r.units as f64)
}

/// `[(each_copper, units)]` cheapest first.
pub(crate) fn levels(rows: &[Row]) -> Vec<(i64, u64)> {
    let mut d: BTreeMap<i64, u64> = BTreeMap::new();
    for r in rows.iter().filter(|r| r.priced()) {
        *d.entry(each(r)).or_insert(0) += r.units * r.count;
    }
    d.into_iter().collect()
}

fn floor(rows: &[Row]) -> Option<i64> {
    rows.iter().filter(|r| r.priced()).map(each).min()
}

enum Seen<'a> {
    /// Listings of the first scan with an equal in the second.
    Stayed(&'a Row),
    /// Listings of the first without one, `count` of the row's.
    Left(&'a Row, u64),
    /// Listings of the second alone, `count` of `units` each.
    New(u64, u64),
}

/// Match an item's priced listings of two scans by units and buyout. The first scan's stay in its order.
fn matched<'a>(a: &'a [Row], b: &[Row], mut tell: impl FnMut(Seen<'a>)) {
    let lot = |r: &Row| (r.units, r.buyout);
    let mut now = b.iter().filter(|r| r.priced()).peekable();
    for group in a.chunk_by(|x, y| lot(x) == lot(y)).filter(|g| g[0].priced()) {
        while let Some(r) = now.next_if(|r| lot(r) < lot(&group[0])) {
            tell(Seen::New(r.units, r.count));
        }
        let mut still = 0;
        while let Some(r) = now.next_if(|r| lot(r) == lot(&group[0])) {
            still += r.count;
        }
        for r in group {
            let stayed = r.count.min(still);
            still -= stayed;
            if stayed > 0 {
                tell(Seen::Stayed(r));
            }
            if stayed < r.count {
                tell(Seen::Left(r, r.count - stayed));
            }
        }
        if still > 0 {
            tell(Seen::New(group[0].units, still));
        }
    }
    for r in now {
        tell(Seen::New(r.units, r.count));
    }
}

/// Whether a listing of `a` still had longer than the time to `b` when seen.
fn outlasts(a: &ScanView, b: &ScanView, r: &Row) -> bool {
    a.bands.get(&(i64::from(r.band) - 1)).copied().unwrap_or(0) > b.taken - a.taken
}

pub(crate) fn gone_between(a: &ScanView, b: &ScanView) -> io::Result<HashMap<u32, (u64, f64)>> {
    b.whole()?;
    let mut out = HashMap::new();
    for entry in a.whole()?.iter() {
        let (item, was) = entry?;
        let (mut units, mut copper) = (0u64, 0u64);
        matched(&was.rows, &b.item(item)?.rows, |seen| {
            if let Seen::Left(r, count) = seen
                && outlasts(a, b, r)
            {
                units += r.units * count;
                copper += r.buyout * count;
            }
        });
        if units > 0 {
            out.insert(item, (units, copper as f64));
        }
    }
    Ok(out)
}

/// An item's listings in each scan.
pub(crate) fn listed_in(scans: &[&ScanView], item: u32) -> io::Result<Vec<Listed>> {
    scans.iter().map(|s| s.item(item)).collect()
}

/// An item's listings in each scan (`listed_in`), its versions told apart.
pub(crate) struct Track<'a> {
    listed: &'a [Listed],
    versions: Vec<HashMap<&'a str, Cow<'a, [Row]>>>,
}

impl<'a> Track<'a> {
    pub(crate) fn new(listed: &'a [Listed]) -> Self {
        let apart = |l: &'a Listed| l.by_version().into_iter().filter_map(|(_, bonus, rows)| Some((bonus?, rows))).collect();
        Track { listed, versions: listed.iter().map(apart).collect() }
    }

    /// One version's listings in each scan, or the whole item's.
    pub(crate) fn of(&self, version: Option<&str>) -> Vec<&[Row]> {
        match version {
            None => self.listed.iter().map(|l| &l.rows[..]).collect(),
            Some(bonus) => self.versions.iter().map(|v| v.get(bonus).map_or(&[][..], |rows| &rows[..])).collect(),
        }
    }
}

/// Of one good's listings in each scan of a window: per pair of neighbouring scans, the time between
/// and the units bought; none where no listing stayed to tell a sale from a cancellation.
fn bought(window: &[&ScanView], good: &[&[Row]]) -> Vec<(i64, Option<u64>)> {
    buyer_pairs(window).map(|i| {
        let (a, b) = (window[i], window[i + 1]);
        (b.taken - a.taken, buyers(a, b, good[i], good[i + 1]))
    }).collect()
}

/// Units of it bought a day.
pub(crate) fn rate(window: &[&ScanView], good: &[&[Row]]) -> Option<f64> {
    let (mut seconds, mut units) = (0i64, 0u64);
    for (between, bought) in bought(window, good) {
        if let Some(n) = bought {
            units += n;
            seconds += between;
        }
    }
    (seconds > 0).then(|| (units as f64) * 86400.0 / (seconds as f64))
}

fn buyers(a: &ScanView, b: &ScanView, was: &[Row], is: &[Row]) -> Option<u64> {
    let mut stayed_min: Option<f64> = None;
    let mut left: Vec<(f64, u64, u64)> = Vec::new();
    let mut new_stacks: HashMap<u64, u64> = HashMap::new();
    matched(was, is, |seen| match seen {
        Seen::Stayed(r) => {
            let each = r.buyout as f64 / r.units as f64;
            stayed_min = Some(stayed_min.map_or(each, |m| m.min(each)));
        }
        Seen::Left(r, count) if outlasts(a, b, r) => left.push((r.buyout as f64 / r.units as f64, r.units, count)),
        Seen::Left(..) => {}
        Seen::New(units, count) => *new_stacks.entry(units).or_insert(0) += count,
    });
    let s = stayed_min?;
    left.sort_by(|x, y| x.0.total_cmp(&y.0).then_with(|| x.1.cmp(&y.1)));
    let mut sold = 0u64;
    for (each, units, count) in left {
        let relisted = new_stacks.get_mut(&units).map_or(0, |n| {
            let same = count.min(*n);
            *n -= same;
            same
        });
        if each <= s + 0.5 {
            sold += units * (count - relisted);
        }
    }
    Some(sold)
}

/// Where in a window two neighbouring scans are close enough to compare.
fn buyer_pairs(window: &[&ScanView]) -> impl Iterator<Item = usize> {
    (1..window.len()).filter(|&i| (601..=PAIR_MAX).contains(&(window[i].taken - window[i - 1].taken))).map(|i| i - 1)
}

/// How many pairs a window has, and the hours they cover.
fn covered(window: &[&ScanView]) -> (usize, f64) {
    let seconds: Vec<i64> = buyer_pairs(window).map(|i| window[i + 1].taken - window[i].taken).collect();
    (seconds.len(), seconds.iter().sum::<i64>() as f64 / 3600.0)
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
    let names = crate::items::names()?;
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
        sorted.sort_by(|x, y| y.2.total_cmp(&x.2).then_with(|| x.0.cmp(&y.0)));
        for (item, units, copper) in sorted.into_iter().take(n) {
            let name = names.name(item).map(str::to_owned).unwrap_or_else(|| item.to_string());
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
        stacks.extend(s.stacked()?);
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
    let names = crate::items::names()?;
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
        let name = names.name(item).map(str::to_owned).unwrap_or_else(|| item.to_string());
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
    let mut window = back.clone();
    window.push(latest);
    let (pairs, hours) = covered(&window);
    let mut out = String::new();
    use std::fmt::Write as _;
    let _ = writeln!(
        out,
        "{house}: newest scan {age:.1} h old; {} scans in the {MED_H} h before it, {} pairs covering {hours:.1} h",
        back.len(),
        pairs
    );
    if hours < 12.0 {
        let _ = writeln!(out, "   under 12 h of scan pairs: no rate to trust; scan again under 2 h apart");
        return Ok(out);
    }
    let mut stack: HashSet<u32> = HashSet::new();
    for s in &lst {
        stack.extend(s.stacked()?);
    }
    for s in &window {
        s.whole()?;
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
    for entry in latest.whole()?.iter() {
        let (item, now) = entry?;
        if !stack.contains(&item) {
            continue;
        }
        let lv = levels(&now.rows);
        if lv.is_empty() {
            continue;
        }
        let listed = listed_in(&window, item)?;
        let mut fl: Vec<i64> = listed[..back.len()].iter().filter_map(|l| floor(&l.rows)).collect();
        if fl.len() < MIN_SEEN {
            continue;
        }
        fl.sort_unstable();
        let med = fl[fl.len() / 2];
        if (lv[0].0 as f64) > (1.0 - DIP) * (med as f64) {
            continue;
        }
        let Some(rate) = rate(&window, &Track::new(&listed).of(None)) else { continue };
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
    let names = crate::items::names()?;
    let _ = writeln!(
        out,
        "   {} dips (floor {:.0}%+ under its median, {}+ a day buying); prices each:",
        found.len(),
        DIP * 100.0,
        RATE as i64
    );
    for d in found {
        let name = names.name(d.item).map(str::to_owned).unwrap_or_else(|| d.item.to_string());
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

/// The newest scan's goods in its order, an item's versions apart: `items` alone when given, the first `top`.
pub(crate) fn board_text(base: &Path, house: Option<&str>, top: Option<usize>, items: &BTreeSet<u32>) -> io::Result<String> {
    use std::fmt::Write as _;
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
    let since = |hours: i64| &lst[lst.partition_point(|s| last.taken - s.taken > hours * 3600)..];
    let (week, back) = (since(7 * 24), since(MED_H));
    let (pairs, hours) = covered(back);
    let now = now_as_of();
    let wanted = (!items.is_empty()).then_some(items);
    let (api, api_hours) = auctions::house_demand(base, &house, 24.0, now, wanted)?;
    let names = crate::items::names()?;

    let on_sale: BTreeMap<u32, Listed> = match wanted {
        Some(items) => items.iter().map(|&id| Ok((id, last.item(id)?))).collect::<io::Result<_>>()?,
        None => {
            for s in week {
                s.whole()?;
            }
            last.whole()?.iter().collect::<io::Result<_>>()?
        }
    };
    let mut goods: Vec<(bool, u32, u32, Option<&str>)> = Vec::new();
    for (&item, listed) in &on_sale {
        let priced = listed.by_version().into_iter().filter(|(_, _, rows)| rows.iter().any(Row::priced));
        goods.extend(priced.map(|(rank, version, _)| (version.is_some(), rank, item, version)));
    }
    goods.sort_unstable();
    let found = goods.len();
    goods.truncate(top.unwrap_or(found));

    let mut places: BTreeMap<u32, Vec<usize>> = BTreeMap::new();
    for (i, &(_, _, item, _)) in goods.iter().enumerate() {
        places.entry(item).or_default().push(i);
    }
    let places: Vec<(u32, Vec<usize>)> = places.into_iter().collect();
    let opt = |v: Option<String>| v.unwrap_or_default();
    let rows_of = |&(item, ref places): &(u32, Vec<usize>)| -> io::Result<Vec<(usize, String)>> {
        let listed = listed_in(week, item)?;
        let track = Track::new(&listed);
        let dr = auctions::demand_row(api.get(&item), api_hours);
        let mut rows = Vec::with_capacity(places.len());
        for &i in places {
            let version = goods[i].3;
            let good = track.of(version);
            let lv = levels(good[week.len() - 1]);
            let mut floors = Vec::with_capacity(week.len());
            let mut recent = Vec::with_capacity(back.len());
            let mut stacks = false;
            for (n, (l, listings)) in listed.iter().zip(&good).enumerate() {
                // A scan that tells this item's versions apart has no good that is all of them.
                if version.is_none() && !l.versions.is_empty() {
                    continue;
                }
                stacks |= listings.iter().any(|r| r.units > 1);
                if let Some(low) = floor(listings) {
                    floors.push(low);
                    if n >= week.len() - back.len() {
                        recent.push(low);
                    }
                }
            }
            recent.sort_unstable();
            let med = recent[recent.len() / 2];
            let rate = rate(back, &good[week.len() - back.len()..]);
            let total: u64 = lv.iter().map(|&(_, n)| n).sum();
            let under: u64 = lv.iter().filter(|&&(e, _)| e < med).map(|&(_, n)| n).sum();
            let mut row = String::new();
            let _ = writeln!(
                row,
                "{item}\t{}\t{}\t{}\t{}\t{med}\t{}\t{}\t{total}\t{under}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}",
                version.unwrap_or_default(),
                names.name(item).unwrap_or_default(),
                u8::from(stacks),
                lv[0].0,
                floors.iter().min().unwrap(),
                floors.iter().max().unwrap(),
                opt(rate.map(|r| format!("{r:.1}"))),
                opt(rate.map(|r| py_round(r * lv[0].0 as f64).to_string())),
                opt(rate.filter(|&r| r != 0.0).map(|r| format!("{:.1}", total as f64 / r))),
                opt(lv.get(1).map(|next| format!("{:.2}", next.0 as f64 / lv[0].0 as f64))),
                floors.len(),
                opt(dr.filled_day.map(py_float_str)),
                opt(dr.cheap_day.map(py_float_str)),
                opt(dr.dear_day.map(py_float_str)),
                opt(dr.alone_day.map(py_float_str)),
                opt(dr.bc_mean_copper.map(|x| x.to_string())),
                opt(dr.bc_median_copper.map(|x| x.to_string())),
            );
            rows.push((i, row));
        }
        Ok(rows)
    };
    // Each item is read alone, so a quarter of the processor's threads share them.
    let share = places.len().div_ceil(std::thread::available_parallelism()?.get().div_ceil(4)).max(1);
    let mut rows = std::thread::scope(|scope| {
        let rows_of = &rows_of;
        let shares: Vec<_> = places
            .chunks(share)
            .map(|items| scope.spawn(move || items.iter().map(rows_of).collect::<io::Result<Vec<_>>>()))
            .collect();
        shares.into_iter().map(|share| Ok(share.join().unwrap()?.concat())).collect::<io::Result<Vec<_>>>()
    })?
    .concat();
    rows.sort_unstable();

    let mut out = String::new();
    if goods.len() < found {
        let _ = writeln!(out, "Showing {} of {found} matching rows", goods.len());
    }
    let _ = writeln!(
        out,
        "{house}: newest scan {:.1} h old; {} scans in 7 days, {pairs} pairs covering {hours:.1} h of the last 48 h (the buyers come from those)",
        (now - last.taken) as f64 / 3600.0,
        week.len(),
    );
    let _ = writeln!(
        out,
        "   {}: Blizzard's data, {api_hours:.1} h of the last 24 in pairs under 2 h",
        DEMAND_COLUMNS.join(", ")
    );
    let _ = writeln!(out, "{}", BOARD_COLUMNS.join("\t"));
    out.extend(rows.into_iter().map(|(_, row)| row));
    Ok(out)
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
    let names = crate::items::names()?;
    let mut out = String::new();
    use std::fmt::Write as _;
    let _ = writeln!(
        out,
        "{house}: {} scans from {}; newest {}",
        lst.len(),
        auctions::local_d_hm(lst[0].taken),
        auctions::local_d_hm(newest.taken)
    );
    let window = &lst[lst.len().saturating_sub(last_n)..];
    let items: Vec<Option<u32>> = wanted.iter().map(|w| names.id_or_named(w)).collect();
    let known: BTreeSet<u32> = items.iter().copied().flatten().collect();
    let (api, api_hours) = auctions::house_demand(base, &house, 24.0, now, Some(&known))?;
    for (w, item) in wanted.iter().zip(items) {
        let Some(item) = item else {
            let _ = writeln!(out, "== {w}: no item by that name");
            continue;
        };
        let listed = listed_in(window, item)?;
        let track = Track::new(&listed);
        let mut versions: Vec<&str> = listed[listed.len() - 1].versions.iter().map(|(b, _)| b.as_str()).collect();
        versions.sort_unstable();
        let goods = [None].into_iter().chain(versions.iter().copied().map(Some));
        let name = names.name(item).map(str::to_owned).unwrap_or_else(|| item.to_string());
        for version in goods {
            let good = track.of(version);
            let suffix = match version {
                Some("") => " version without bonuses".to_owned(),
                Some(b) => format!(" version {b}"),
                None if !versions.is_empty() => ", every version".to_owned(),
                None => String::new(),
            };
            let _ = writeln!(out, "== {name} ({item}){suffix}");
            let mut row_parts = Vec::new();
            for (s, rows) in window.iter().zip(&good) {
                if version.is_some() && !s.versions {
                    row_parts.push(format!("{} versions not read", auctions::local_d_hm(s.taken)));
                    continue;
                }
                let lv = levels(rows);
                let floor_s = lv.first().map(|&(e, _)| money(e as f64)).unwrap_or_else(|| "-".into());
                let total_n: u64 = lv.iter().map(|&(_, n)| n).sum();
                row_parts.push(format!("{} floor {floor_s} n{total_n}", auctions::local_d_hm(s.taken)));
            }
            let _ = writeln!(out, "   {}", row_parts.join(" | "));
            let book_parts: Vec<String> = levels(good[good.len() - 1])
                .into_iter()
                .take(14)
                .map(|(e, n)| format!("{} x{n}", money(e as f64)))
                .collect();
            let _ = writeln!(out, "   book now, each x units: {}", book_parts.join(", "));
            let pair_parts: Vec<String> = bought(window, &good)
                .into_iter()
                .map(|(between, n)| {
                    format!("{:.1}h:{}", between as f64 / 3600.0, n.map_or_else(|| "None".into(), |n| n.to_string()))
                })
                .collect();
            let _ = writeln!(out, "   buyers per pair: {}", pair_parts.join(" "));
        }
        if api_hours != 0.0 || !api.is_empty() {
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
            let (mut house, mut top, mut items) = (None, None, BTreeSet::new());
            let mut rest = args[1..].iter();
            while let Some(a) = rest.next() {
                let mut number = || rest.next().and_then(|n| n.parse::<u32>().ok()).ok_or_else(|| io::Error::other(format!("{a} expects a number")));
                match a.as_str() {
                    "--top" => top = Some(number()? as usize),
                    "--items" => {
                        items.insert(number()?);
                    }
                    _ => house = Some(a.as_str()),
                }
            }
            board_text(base, house, top, &items)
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
            "usage: wow-companion market <sales [house] [n] | gaps [n] | dips [house] | board [house] [--top N] [--items ID]... | history <id|name>... [--house H]>",
        )),
    }
}

pub(crate) fn command(args: &[String]) -> io::Result<()> {
    let base = wow_companion_settings::resolve_dir()?;
    print!("{}", run_cli_text(&base, args)?);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::market::{self, RawRow};

    /// A house with one item's listings, and those of others.
    fn scan(taken: i64, listings: &[(u32, RawRow)]) -> ScanView {
        ScanView::made("Horde", taken, BTreeMap::from([(2, 7200)]), listings)
    }

    #[test]
    fn money_and_levels_and_buyers_match_rules() {
        assert_eq!(money(0.0), "0c");
        assert_eq!(money(310.0), "3s10c");
        assert_eq!(money(31046.0), "3g10s46c");
        assert_eq!(money(50000.0), "5g");
        assert_eq!(money(-310.0), "-3s10c");
        assert_eq!(money(13759.5), "1g37s60c");

        let some = scan(0, &[(1, (2, 200, 3)), (1, (3, 300, 3)), (1, (1, 150, 3)), (1, (5, 0, 3))]);
        assert_eq!(levels(&some.item(1).unwrap().rows), vec![(100, 5), (150, 1)]);

        // a rate distinguishes measured zero from no evidence (None)
        let make = |taken: i64, prices: &[u64]| scan(taken, &prices.iter().map(|&p| (7, (1, p, 3))).collect::<Vec<_>>());
        let t0 = 1_796_000_000i64;
        let s0 = make(t0, &[50, 100]);
        let s1 = make(t0 + 3600, &[100]);
        let s2 = make(t0 + 7200, &[]);
        let rate = |window: &[&ScanView]| rate(window, &Track::new(&listed_in(window, 7).unwrap()).of(None));
        assert_eq!(rate(&[&s0, &s1, &s2]), Some(24.0));
        assert_eq!(rate(&[&s1, &s2]), None);
    }

    #[test]
    fn a_relisted_stack_is_not_bought_and_the_first_listed_stay() {
        // Of three alike the first seen stays; the last, sure not to have expired, left.
        let a = scan(0, &[(7, (5, 100, 1)), (7, (5, 100, 3)), (7, (5, 100, 3)), (7, (2, 40, 3)), (7, (1, 90, 3))]);
        let b = scan(3600, &[(7, (5, 100, 3)), (7, (2, 44, 3))]);
        assert_eq!(gone_between(&a, &b).unwrap()[&7], (13, 330.0));
        let window = [&a, &b];
        let listed = listed_in(&window, 7).unwrap();
        // Ten in fives at the floor were bought, the two came back dearer, the one was above it.
        assert_eq!(bought(&window, &Track::new(&listed).of(None)), [(3600, Some(10))]);
    }

    #[test]
    fn the_board_counts_every_match_before_it_shows_the_top() {
        let tmp = std::env::temp_dir().join(format!("wc-board-{}", std::process::id()));
        std::fs::create_dir_all(tmp.join("api")).unwrap();
        std::fs::write(tmp.join("api/houses.json"), r#"{"Horde":114}"#).unwrap();
        let row = |id: u64| market::SnapRow { id, item: 2001 - id as u32, bonuses: String::new(), units: 1, each: id, band: "LONG".into() };
        for first in [1000, 4600] {
            market::keep_snap(&tmp, 114, first, first - 60, &Default::default(), &(1..=2000).map(row).collect::<Vec<_>>()).unwrap();
        }
        let ids = |text: &str| -> Vec<String> { text.lines().skip_while(|l| !l.starts_with("item\t")).skip(1).map(|l| l.split('\t').next().unwrap().into()).collect() };
        let page = board_text(&tmp, Some("Horde"), Some(3), &BTreeSet::new()).unwrap();
        assert!(page.starts_with("Showing 3 of 2000 matching rows\nHorde: newest scan"), "{page}");
        // in the scan's order, not the IDs'
        assert_eq!(ids(&page), ["2000", "1999", "1998"]);
        let all = board_text(&tmp, Some("Horde"), None, &BTreeSet::new()).unwrap();
        assert!(all.starts_with("Horde: newest scan") && ids(&all).len() == 2000);
        let page = board_text(&tmp, Some("Horde"), Some(1), &BTreeSet::from([1999, 2000, 5000])).unwrap();
        assert!(page.starts_with("Showing 1 of 2") && ids(&page) == ["2000"]);
        assert_eq!(page.lines().last(), all.lines().find(|l| l.starts_with("2000\t")));
        std::fs::remove_dir_all(tmp).unwrap();
    }
}
