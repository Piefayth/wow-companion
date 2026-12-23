//! Item sources count loot windows. Solo estimates also count empty corpses.
use crate::{
    auctions, crafts,
    eglink::Generation,
    harvest,
    items::{self, Census, gamedata},
    market::{self, Listed, Row, money},
    market_report,
    savedvars::{self, Lua},
};
use std::{
    collections::{BTreeMap as Map, BTreeSet as Set},
    fs,
    io::{self, Error},
    path::Path,
    time::UNIX_EPOCH,
};

const NOTE: &str = "EG Link, Efficient Games, CC BY 4.0. Includes one gather per learned profession with a sample, assuming sufficient skill. Mining and Herbalism use target-matched personal records only.";

#[derive(Default, Debug, Clone)]
struct Sample {
    n: u64,
    coin: u64,
    items: Map<u32, u64>,
}
type Samples = Map<String, Sample>;

fn pool(total: &mut Samples, method: &str, source: &Sample) {
    let dst = total.entry(method.into()).or_default();
    dst.n += source.n;
    dst.coin += source.coin;
    for (&id, &q) in &source.items {
        *dst.items.entry(id).or_default() += q
    }
}

fn numbered(t: Option<&Lua>) -> impl Iterator<Item = (u32, &Lua)> {
    let mut next = 0;
    t.into_iter().flat_map(Lua::entries).filter_map(move |(key, row)| {
        let id = match key {
            Some(k) => k.number()? as u32,
            None => {
                next += 1;
                next
            }
        };
        Some((id, row))
    })
}

fn personal(m: &Lua) -> Samples {
    let mut out = Samples::new();
    let number = |t: &Lua, key: &str| t.get(key).and_then(Lua::number).unwrap_or_default() as u64;
    for method in ["drop", "skin", "mine", "herb"] {
        let Some(t) = (if method == "drop" {
            Some(m)
        } else {
            m.get("g").and_then(|g| g.get(method))
        }) else {
            continue;
        };
        out.insert(
            method.into(),
            Sample {
                n: number(t, "n") + if method == "drop" { number(t, "e") } else { 0 },
                coin: number(t, "c"),
                items: numbered(t.get("i")).map(|(id, r)| (id, number(r, "q"))).collect(),
            },
        );
    }
    out
}

#[derive(Debug, PartialEq)]
struct LootKey {
    method: &'static str,
    id: u32,
    group: bool,
}

impl LootKey {
    fn solo_sample<'a>(&self, mobs: &'a mut Map<u32, Samples>) -> Option<&'a mut Sample> {
        (!self.group && matches!(self.method, "drop" | "skin"))
            .then(|| mobs.entry(self.id).or_default().entry(self.method.into()).or_default())
    }
}

fn loot_key(key: &str, spells: &MapSpells) -> Option<LootKey> {
    let mut parts = key.split('|');
    let (kind, id) = parts.next()?.split_once(':')?;
    let mut spell = None;
    let mut group = false;
    for part in parts {
        if part == "quest" {
            return None;
        }
        group |= part == "group";
        if let Some(s) = part.strip_prefix("spell:") {
            spell = Some(s.parse().ok()?);
        }
    }
    let method = match kind {
        "npc" => match spell {
            None => "drop",
            Some(s) if spells.get(&s).is_some_and(|n| n == "Skinning") => "skin",
            _ => return None,
        },
        "object" => "node",
        "fishing" => "fish",
        "item" => "container",
        _ => return None,
    };
    Some(LootKey { method, id: id.parse().ok()?, group })
}

type MapSpells = std::collections::HashMap<u32, String>;

fn field(s: &str, i: usize) -> &str {
    s.split('\t').nth(i).unwrap_or_default()
}
fn count(s: &str) -> u64 {
    s.parse().unwrap_or_default()
}

struct Loot {
    key: LootKey,
    windows: u64,
    empty: u64,
    items: Map<u32, (u64, u64)>,
}

fn loot(row: &str, key: LootKey) -> Loot {
    let mut counts = field(row, 0).split(',');
    let empty = count(counts.nth(1).unwrap_or_default());
    let windows = count(counts.nth(1).unwrap_or_default());
    let items = field(row, 1)
        .split(';')
        .filter_map(|word| {
            let mut f = word.split(',');
            let id = f.next()?.parse().ok()?;
            let drops = f.next()?.parse().ok()?;
            let qty = f.next()?.parse().ok()?;
            (f.nth(1) != Some("1")).then_some((id, (drops, qty)))
        })
        .collect();
    Loot { key, windows, empty, items }
}

impl Loot {
    fn trials(&self) -> u64 {
        self.windows + if self.key.method == "drop" && !self.key.group { self.empty } else { 0 }
    }

    fn add_solo(&self, mobs: &mut Map<u32, Samples>) {
        let Some(sample) = self.key.solo_sample(mobs) else { return };
        sample.n += self.trials();
        for (&item, &(_, units)) in &self.items {
            *sample.items.entry(item).or_default() += units;
        }
    }

    fn source(&self, item: u32) -> Option<(f64, String)> {
        let &(drops, units) = self.items.get(&item)?;
        if self.windows == 0 || drops == 0 {
            return None;
        }
        let rate = units as f64 / self.trials() as f64;
        let basis = if self.key.group {
            "group window"
        } else {
            match self.key.method {
                "drop" => "solo kill",
                "skin" => "skin",
                "fish" => "catch",
                _ => "opening",
            }
        };
        Some((rate, format!("{drops}/{} windows, {rate:.2} counted units per {basis}", self.windows)))
    }
}

fn vendor_items(row: &str) -> impl Iterator<Item = (u32, u64)> + '_ {
    field(row, 0).split(';').filter_map(|word| {
        let f: Vec<_> = word.strip_prefix('i')?.split(',').collect();
        if !f.get(4)?.split('/').any(|p| !p.is_empty()) || f.get(5).is_some_and(|s| !s.is_empty()) {
            return None;
        }
        Some((f[0].parse().ok()?, if f[2].is_empty() { 0 } else { count(f[3]) }))
    })
}

// The addon omits coin. Read just this field at the same pinned revision as its loot counts.
fn coins(base: &Path, generation: &Generation, spells: &MapSpells, totals: &mut Map<u32, Samples>) -> io::Result<()> {
    #[derive(serde::Deserialize)]
    struct CoinRecords {
        sources: Map<String, Coin>,
    }
    #[derive(serde::Deserialize)]
    struct Coin {
        #[serde(default)]
        copper: u64,
    }
    generation.datasets(base, &["loot"], |_, _, bytes| {
        let data: CoinRecords = serde_json::from_slice(bytes)?;
        for (key, r) in data.sources {
            if r.copper > 0
                && let Some(key) = loot_key(&key, spells)
                && let Some(sample) = key.solo_sample(totals)
            {
                sample.coin += r.copper;
            }
        }
        Ok(())
    })
}

#[derive(Default)]
struct Pack {
    npcs: Map<u32, String>,
    objects: Map<u32, String>,
    vendors: Map<u32, Vec<(u32, u64)>>,
    loot: Vec<Loot>,
}

impl Pack {
    fn load(generation: &Generation, spells: &MapSpells) -> io::Result<Self> {
        let mut pack = Self::default();
        generation.tables(&["npc", "object", "vendor", "loot"], |kind, key, row| {
            if kind == "loot" {
                if let Some(key) = loot_key(key, spells) {
                    pack.loot.push(loot(row, key));
                }
            } else {
                let id = key.parse().map_err(Error::other)?;
                match kind {
                    "npc" => {
                        pack.npcs.insert(id, row.into());
                    }
                    "object" => {
                        pack.objects.insert(id, field(row, 0).into());
                    }
                    "vendor" => {
                        for (item, stock) in vendor_items(row) {
                            pack.vendors.entry(item).or_default().push((id, stock))
                        }
                    }
                    _ => unreachable!(),
                }
            }
            Ok(())
        })?;
        Ok(pack)
    }
}

struct Character {
    name: String,
    level: i64,
    class: String,
    side: String,
    skills: Map<String, u64>,
    at: i64,
    file: String,
}
impl Character {
    fn parse(text: &str, file: String, modified: i64) -> Option<Self> {
        let get = |field: &str| {
            text.lines()
                .find_map(|l| l.strip_prefix(field))
                .unwrap_or_default()
                .trim()
                .to_owned()
        };
        let name = get("name: ");
        if name.is_empty() {
            return None;
        }
        let at = text
            .lines()
            .find_map(|l| {
                l.split_once("WowCompanion context, ")?
                    .1
                    .get(..19)
                    .and_then(auctions::local_timestamp)
            })
            .unwrap_or(modified);
        let mut skills = Map::new();
        for line in text
            .lines()
            .skip_while(|l| l.trim() != "== skills ==")
            .skip(1)
            .take_while(|l| !l.trim().starts_with("== "))
        {
            if line.trim().starts_with("--") {
                continue;
            }
            let Some((id, n)) = line.rsplit_once('(').and_then(|(_, t)| t.split_once(')')) else {
                continue;
            };
            let method = match id {
                "393" => "skin",
                "182" => "herb",
                "186" => "mine",
                _ => continue,
            };
            if let Some(rank) = n.trim().split_once('/').and_then(|(s, _)| s.parse().ok()) {
                skills.insert(method.into(), rank);
            }
        }
        Some(Self {
            name,
            level: get("level: ").split_whitespace().next()?.parse().ok()?,
            class: get("class: "),
            side: get("faction: "),
            skills,
            at,
            file,
        })
    }
    fn describe(&self) -> String {
        let mut skills = self
            .skills
            .iter()
            .map(|(s, n)| format!("{} {n}", label(s)))
            .collect::<Vec<_>>()
            .join(", ");
        if skills.is_empty() {
            skills = "no gathering profession recorded".into()
        }
        format!(
            "{} (level {} {}, {}, {}, {} {} {})",
            self.name,
            self.level,
            self.class,
            self.side,
            skills,
            self.file,
            auctions::local_ymd(self.at),
            auctions::local_hm(self.at)
        )
    }
}

fn character(base: &Path, who: Option<&str>) -> io::Result<Character> {
    let mut found = Map::new();
    let key = |s: &str| s.split_whitespace().next().unwrap_or_default().to_lowercase();
    for entry in fs::read_dir(base)? {
        let e = entry?;
        let file = e.file_name().to_string_lossy().into_owned();
        if !file.starts_with("character") || !file.ends_with(".txt") {
            continue;
        }
        let modified = e
            .metadata()?
            .modified()?
            .duration_since(UNIX_EPOCH)
            .map_err(Error::other)?
            .as_secs() as i64;
        if let Some(c) = Character::parse(&fs::read_to_string(e.path())?, file, modified)
            && found.get(&key(&c.name)).is_none_or(|old: &Character| c.at > old.at)
        {
            found.insert(key(&c.name), c);
        }
    }
    let chosen = who
        .map(key)
        .or_else(|| found.iter().max_by_key(|(_, c)| c.at).map(|(k, _)| k.clone()))
        .ok_or_else(|| Error::other("no character exported yet"))?;
    let c = found
        .remove(&chosen)
        .ok_or_else(|| Error::other(format!("no export of {chosen}, exported: {:?}", found.keys())))?;
    if c.side.is_empty() {
        return Err(Error::other(format!("{}'s export names no faction", c.name)));
    }
    println!("{}", c.describe());
    for other in found.values() {
        println!("Also exported: {}", other.describe())
    }
    Ok(c)
}

fn label(method: &str) -> &'static str {
    match method {
        "skin" => "Skinning",
        "mine" => "Mining",
        "herb" => "Herbalism",
        _ => "Loot",
    }
}

fn price(rows: &[Row], stack: i64, vendor: i64, filled: Option<f64>, cut: f64) -> Option<(f64, &'static str)> {
    let gross = filled.filter(|&p| p > 0.).map(|p| (p, "filled")).or_else(|| {
        if stack <= 0 {
            return None;
        }
        let mut listings: Vec<_> = rows
            .iter()
            .filter(|r| r.priced())
            .map(|r| (r.buyout as f64 / r.units as f64, r.units * r.count))
            .collect();
        listings.sort_by(|a, b| a.0.total_cmp(&b.0));
        let mut need = stack as u64;
        for (p, n) in listings {
            if n >= need {
                return Some((p, "stack"));
            }
            need -= n;
        }
        None
    });
    if let Some((p, basis)) = gross
        && p * (1. - cut) > vendor as f64
    {
        return Some((p * (1. - cut), basis));
    }
    (vendor > 0).then_some((vendor as f64, "vendor"))
}

#[derive(Default)]
struct Estimate {
    value: Option<f64>,
    parts: Vec<String>,
    missing: Map<u32, u64>,
    drops: Vec<(f64, u32, f64, &'static str)>,
}

fn worth(samples: &Samples, skills: &Map<String, u64>, mut quote: impl FnMut(u32) -> Option<(f64, &'static str)>) -> Estimate {
    let mut out = Estimate::default();
    if samples.get("drop").is_none_or(|s| s.n == 0) {
        return out;
    }
    for (method, s) in samples {
        if s.n == 0 || method != "drop" && !skills.contains_key(method) {
            continue;
        }
        let mut known = s.coin > 0;
        let mut value = s.coin as f64 / s.n as f64;
        let mut partial = false;
        for (&item, &q) in &s.items {
            let Some((each, basis)) = quote(item) else {
                *out.missing.entry(item).or_default() += q;
                partial = true;
                continue;
            };
            if basis == "quest" {
                continue;
            }
            known = true;
            let units = q as f64 / s.n as f64;
            value += each * units;
            out.drops.push((each * units, item, units, basis));
        }
        let amount = if known || !partial {
            *out.value.get_or_insert(0.) += value;
            money(value)
        } else {
            "unpriced".into()
        };
        out.parts.push(format!("{} {amount} ({})", label(method), s.n));
    }
    out.drops.sort_by(|a, b| b.0.total_cmp(&a.0));
    out
}

fn name(c: &Census, id: u32) -> String {
    c.name(id).map(str::to_owned).unwrap_or_else(|| format!("item {id}"))
}

impl Estimate {
    fn print(&self, c: &Census, n: usize) {
        let mut parts = Vec::new();
        if let Some(p) = self.value {
            parts.push(money(p))
        }
        if !self.missing.is_empty() {
            let items = self.missing.keys().map(|&id| name(c, id)).collect::<Vec<_>>().join(", ");
            parts.push(format!("{} unpriced in sample ({items})", self.missing.values().sum::<u64>()));
        }
        println!("   per_kill {}. {}", parts.join(" + "), self.parts.join(", "));
        for &(value, id, units, basis) in self.drops.iter().take(n) {
            println!(
                "   {} {} a kill {} ({basis})",
                name(c, id),
                crafts::py_fmt_g_prec(units, 2),
                money(value)
            )
        }
    }
}

type Maps = Map<u32, (String, bool)>;
fn zones(build: &str) -> io::Result<Maps> {
    let (headers, rows) = gamedata::parse_csv(&fs::read(gamedata::table_path("UiMap", None, build)?)?);
    let col = |n: &str| {
        headers
            .iter()
            .position(|s| s == n)
            .ok_or_else(|| Error::other(format!("missing UiMap.{n}")))
    };
    let (id, name, kind) = (col("ID")?, col("Name_lang")?, col("Type")?);
    Ok(rows
        .into_iter()
        .filter_map(|r| Some((r.get(id)?.parse().ok()?, (r.get(name)?.clone(), r.get(kind)? == "3"))))
        .collect())
}

fn location<'a>(points: &str, maps: &'a Maps) -> Option<(&'a str, f64, f64)> {
    let mut zones = Map::<u32, Vec<(u32, u32)>>::new();
    for p in points.split(';').filter(|p| !p.is_empty()) {
        let mut f = p.split(',').map(|s| s.parse::<u32>().ok());
        zones.entry(f.next()??).or_default().push((f.next()??, f.next()??));
    }
    let (map, points) = zones.into_iter().rev().max_by_key(|(_, v)| v.len())?;
    let (name, true) = maps.get(&map)? else { return None };
    let mut cells = Map::new();
    for (x, y) in points {
        let c = cells.entry((x / 100, y / 100)).or_insert((0, 0, 0));
        c.0 += 1;
        c.1 += x;
        c.2 += y;
    }
    let (n, x, y) = cells.into_values().rev().max_by_key(|c| c.0)?;
    Some((name, x as f64 / (10. * n as f64), y as f64 / (10. * n as f64)))
}

fn creature(row: &str, id: u32) -> String {
    let name = field(row, 0);
    if name.is_empty() {
        return format!("creature {id}");
    }
    let ty = field(row, 6);
    let levels = if field(row, 3).is_empty() {
        String::new()
    } else {
        format!("{}-{} ", field(row, 3), field(row, 4))
    };
    let bleed = if ty == "Elemental" {
        "elemental excluded"
    } else {
        "bleed immunity unknown"
    };
    format!("{name} ({levels}{} {ty}, {bleed})", field(row, 5))
}

fn candidate(row: &str, side: &str, level: i64, band: i64) -> bool {
    let (Ok(lo), Ok(hi)) = (field(row, 3).parse::<i64>(), field(row, 4).parse::<i64>()) else {
        return false;
    };
    lo <= level.saturating_add(band)
        && hi >= level.saturating_sub(band)
        && matches!(field(row, 5), "" | "0" | "normal")
        && !matches!(field(row, 6), "Elemental" | "Critter")
        && !field(row, 16).split(',').any(|s| {
            side.chars()
                .next()
                .and_then(|f| s.strip_prefix(f))
                .is_some_and(|v| v.parse::<i32>().is_ok_and(|n| n > 4))
        })
}

struct Options<'a> {
    mode: &'a str,
    what: String,
    who: Option<&'a str>,
    zone: String,
    band: i64,
    days: i64,
    top: usize,
    sort: &'a str,
}

impl<'a> Options<'a> {
    fn parse(args: &'a [String]) -> io::Result<Self> {
        let mut opts = Self {
            mode: "rank",
            what: String::new(),
            who: None,
            zone: String::new(),
            band: 3,
            days: 3,
            top: 25,
            sort: "per_kill",
        };
        let mut words = vec![];
        let mut it = args.iter().map(String::as_str).peekable();
        if matches!(it.peek(), Some(&"mob" | &"sources")) {
            opts.mode = it.next().unwrap()
        }
        while let Some(a) = it.next() {
            if !a.starts_with("--") {
                words.push(a);
                continue;
            }
            let v = it.next().ok_or_else(|| Error::other(format!("missing value for {a}")))?;
            match a {
                "--zone" => opts.zone = v.to_lowercase(),
                "--character" => opts.who = Some(v),
                "--band" => opts.band = v.parse().map_err(Error::other)?,
                "--days" => opts.days = v.parse().map_err(Error::other)?,
                "--top" => opts.top = v.parse().map_err(Error::other)?,
                "--sort" if matches!(v, "corpses" | "per_kill") => opts.sort = v,
                _ => return Err(Error::other(format!("invalid farm option {a} {v}"))),
            }
        }
        opts.what = words.join(" ");
        if opts.days <= 0 || opts.band < 0 || opts.top == 0 || opts.mode == "mob" && words.is_empty() {
            return Err(Error::other("invalid farm request"));
        }
        Ok(opts)
    }
}

fn sources(opts: &Options, c: &Census, pack: &Pack, scans: &[market::ScanView]) -> io::Result<()> {
    let last = scans.last().unwrap();
    let maps = zones(&c.source.client)?;
    let mut left = Map::new();
    for pair in scans.windows(2) {
        for (item, (units, copper)) in market_report::gone_between(&pair[0], &pair[1])? {
            let total = left.entry(item).or_insert((0u64, 0f64, 0usize));
            total.0 += units;
            total.1 += copper;
            total.2 += 1;
        }
    }
    let mut chosen = Vec::new();
    let shown = if opts.what.is_empty() {
        chosen.extend(
            left.keys()
                .copied()
                .filter(|&id| c.get(id).is_none_or(|it| it.cls != Some(12) && it.quality != Some(0))),
        );
        chosen.sort_by(|a, b| left[b].1.total_cmp(&left[a].1));
        chosen.truncate(opts.top);
        3
    } else {
        chosen = match opts.what.parse() {
            Ok(id) => vec![id],
            Err(_) => c.named(&opts.what),
        };
        if chosen.is_empty() {
            return Err(Error::other(format!("no item named {:?}", opts.what)));
        }
        10
    };
    let crafts = crafts::load_crafts(c)?;
    let npc = |id: u32| {
        let row = pack.npcs.get(&id).map_or("", String::as_str);
        let pts = if field(row, 15).is_empty() {
            field(row, 8)
        } else {
            field(row, 15)
        };
        let zone = location(pts, &maps).map_or("no zone known", |z| z.0);
        format!("{}, {zone}", creature(row, id))
    };
    println!(
        "What left the {} house over {} days, excluding possible expiries. Cause unknown. Sources from EG Link (Efficient Games, CC BY 4.0) and client recipes.",
        last.house, opts.days
    );
    for id in chosen {
        let (units, copper, pairs) = left.get(&id).copied().unwrap_or_default();
        let low = last
            .item(id)?
            .rows
            .iter()
            .filter(|r| r.priced())
            .map(|r| r.buyout as f64 / r.units as f64)
            .min_by(f64::total_cmp);
        if scans.len() < 2 {
            println!("{} ({id}): departures unknown, no scan pairs", name(c, id))
        } else {
            let each = if units > 0 {
                format!(" at {} each", money(copper / units as f64))
            } else {
                String::new()
            };
            println!(
                "{} ({id}): {units} left in {pairs} of {} pairs, {}{each}, last scan low {}",
                name(c, id),
                scans.len() - 1,
                money(copper),
                low.map(money).unwrap_or_else(|| "none listed".into())
            );
        }
        let mut ways = Map::new();
        for s in &pack.loot {
            let Some((rate, counts)) = s.source(id) else { continue };
            let src = s.key.id;
            let label = match s.key.method {
                "drop" | "skin" => npc(src),
                "fish" => maps.get(&src).map_or_else(|| format!("map {src}"), |m| m.0.clone()),
                "node" => pack.objects.get(&src).cloned().unwrap_or_else(|| format!("object {src}")),
                _ => name(c, src),
            };
            ways.entry(s.key.method).or_insert_with(Vec::new).push((rate, format!("{label} ({counts})")));
        }
        for &(src, n) in pack.vendors.get(&id).into_iter().flatten() {
            let stock = if n > 0 { format!(", {n} in stock") } else { String::new() };
            ways.entry("vendor").or_default().push((0., format!("{}{stock}", npc(src))));
        }
        for r in &crafts {
            if let (Some(y), Some(g)) = (r.yellow, r.grey)
                && r.makes.iter().any(|(i, _)| i.parse() == Ok(id))
            {
                ways.entry("craft").or_default().push((
                    0.,
                    format!(
                        "{} ({}, yellow at {y}, grey at {g})",
                        r.name,
                        r.skill.as_deref().unwrap_or("?")
                    ),
                ));
            }
        }
        if ways.is_empty() {
            println!("   no source recorded")
        }
        for (how, label) in [
            ("drop", "dropped by"),
            ("skin", "skinned from"),
            ("node", "gathered from"),
            ("fish", "fished in"),
            ("container", "inside"),
            ("vendor", "sold by"),
            ("craft", "made by"),
        ] {
            let Some(mut rows) = ways.remove(how) else { continue };
            rows.sort_by(|a, b| b.0.total_cmp(&a.0));
            let mut seen = Set::new();
            let mut parts = Vec::new();
            for (_, text) in rows {
                if seen.insert(text.clone()) && parts.len() < shown {
                    parts.push(text)
                }
            }
            if seen.len() > shown {
                parts.push(format!("and {} more", seen.len() - shown))
            }
            println!("   {label}: {}", parts.join("; "));
        }
    }
    Ok(())
}

pub(crate) fn command(args: &[String]) -> io::Result<()> {
    let opts = Options::parse(args)?;
    let base = wow_companion_settings::resolve_dir()?;
    let player = if opts.mode == "sources" {
        None
    } else {
        Some(character(&base, opts.who)?)
    };
    let house = match &player {
        Some(p) => p.side.clone(),
        None => market::default_house(&base)?,
    };
    let now = market::now_as_of();
    let since = now.saturating_sub(opts.days.saturating_mul(86400));
    let mut scans = market::research_scans(&base, since, market::as_of_env())?;
    scans.retain(|s| s.taken >= since && s.house == house);
    let last = scans
        .last()
        .ok_or_else(|| Error::other(format!("no {house} auction house scan in the last {} days", opts.days)))?;
    let c = items::load()?;
    let generation = Generation::load()?;
    let pack = Pack::load(&generation, &c.spell_names)?;
    let Some(player) = player else {
        return sources(&opts, &c, &pack, &scans);
    };
    let path = harvest::newest_save("WowCompanion_Loot")?.ok_or_else(|| Error::other("no loot record"))?;
    let saved = path
        .metadata()?
        .modified()?
        .duration_since(UNIX_EPOCH)
        .map_err(Error::other)?
        .as_secs() as i64;
    let db =
        savedvars::global(&savedvars::read(&path)?, "WowCompanionLootDB").ok_or_else(|| Error::other("invalid loot record"))?;
    let mine: Map<_, _> = numbered(db.get("mobs")).collect();
    let mut others = Map::new();
    for s in &pack.loot {
        s.add_solo(&mut others);
    }
    coins(&base, &generation, &c.spell_names, &mut others)?;
    let (demand, _) = auctions::house_demand(&base, &house, 24., now, None)?;
    let book: Map<u32, Listed> = last.whole()?.iter().collect::<io::Result<_>>()?;
    let quote = |id| {
        let it = c.get(id);
        if it.is_some_and(|it| it.cls == Some(12)) {
            return Some((0., "quest"));
        }
        price(
            book.get(&id).map_or(&[], |l| &l.rows),
            it.and_then(|it| it.stack).unwrap_or(0),
            it.and_then(|it| it.sell).unwrap_or(0),
            demand.get(&id).and_then(|d| d.clearing_copper),
            market::house_cut(&house),
        )
    };
    let records = |id: &u32| {
        let own = mine.get(id).map(|m| personal(m)).unwrap_or_default();
        let theirs = others.get(id).cloned().unwrap_or_default();
        let mut both = own.clone();
        for (method, s) in &theirs {
            pool(&mut both, method, s)
        }
        (own, theirs, both)
    };
    let kills = |s: &Samples| s.get("drop").map_or(0, |s| s.n);
    println!(
        "{house} scan {:.1} h old. Loot saved {} {}. Auction estimates assume sale after cut.\n{NOTE}",
        (now - last.taken) as f64 / 3600.,
        auctions::local_ymd(saved),
        auctions::local_hm(saved)
    );
    if opts.mode == "mob" {
        let what = opts.what.to_lowercase();
        let id = what
            .parse()
            .ok()
            .or_else(|| {
                pack.npcs
                    .iter()
                    .find(|(_, r)| field(r, 0).to_lowercase() == what)
                    .map(|(&i, _)| i)
            })
            .or_else(|| {
                mine.iter()
                    .find(|(_, m)| m.text_of("name").to_lowercase() == what)
                    .map(|(&i, _)| i)
            })
            .ok_or_else(|| Error::other(format!("no creature named {what}")))?;
        println!(
            "{} ({id})",
            pack.npcs
                .get(&id)
                .map(|r| creature(r, id))
                .or_else(|| mine.get(&id).map(|m| m.text_of("name")))
                .unwrap_or_else(|| format!("creature {id}"))
        );
        let (own, theirs, both) = records(&id);
        for (label, s) in [("yours", own), ("other players' (EG Link)", theirs), ("together", both)] {
            if kills(&s) == 0 {
                println!("{label}: no corpse recorded");
                continue;
            }
            println!("{label}: {} corpses", kills(&s));
            worth(&s, &player.skills, quote).print(&c, 10);
        }
        return Ok(());
    }
    let level = if opts.what.is_empty() {
        player.level
    } else {
        opts.what.parse().map_err(Error::other)?
    };
    let maps = zones(&c.source.client)?;
    let mut rows = vec![];
    let mut unknown = vec![];
    for (id, row) in &pack.npcs {
        if !candidate(row, &house, level, opts.band) {
            continue;
        }
        let Some((zone, x, y)) = location(field(row, 15), &maps) else {
            continue;
        };
        if !zone.to_lowercase().contains(&opts.zone) {
            continue;
        }
        let desc = format!("{}, {zone} around {x:.0},{y:.0}", creature(row, *id));
        let (own, _, both) = records(id);
        if kills(&both) == 0 {
            unknown.push(desc);
            continue;
        }
        rows.push((desc, kills(&both), kills(&own), worth(&both, &player.skills, quote)));
    }
    rows.sort_by(|a, b| {
        if opts.sort == "corpses" {
            b.1.cmp(&a.1)
        } else {
            b.3.missing
                .is_empty()
                .cmp(&a.3.missing.is_empty())
                .then_with(|| b.3.value.partial_cmp(&a.3.value).unwrap())
        }
        .then_with(|| a.0.cmp(&b.0))
    });
    println!("Farms for level {level} within {} levels, sorted by {}", opts.band, opts.sort);
    for (desc, n, yours, e) in rows.into_iter().take(opts.top) {
        println!("{desc} ({n} corpses, {yours} yours)");
        e.print(&c, 4);
    }
    if !unknown.is_empty() {
        println!("Killed but no corpse recorded opened or found empty");
        unknown.sort();
        for desc in unknown.iter().take(20) {
            println!("  {desc}")
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn loot_sources_and_gather_denominators() {
        let spells = MapSpells::from([(8613, "Skinning".into()), (2366, "Herbalism".into())]);
        for key in ["npc:10|quest", "npc:10|quest|group", "npc:10|spell:2366", "npc:10|spell:921"] {
            assert!(loot_key(key, &spells).is_none())
        }
        let skin = loot_key("npc:10|spell:8613|bountifulHarvest:2", &spells).unwrap();
        assert_eq!(skin, LootKey { method: "skin", id: 10, group: false });
        let drop = loot_key("npc:10", &spells).unwrap();
        let mut mobs = Map::new();
        drop.solo_sample(&mut mobs).unwrap().coin = 500;
        loot("0,2,0,8\t100,4,6;101,1,1;102,2,9,0,1", drop).add_solo(&mut mobs);
        loot("0,1,0,4\t200,4,5", skin).add_solo(&mut mobs);
        assert_eq!(mobs[&10]["drop"].items, Map::from([(100, 6), (101, 1)]));
        let (mine, _) = Lua::parse(
            r#"{["n"]=7,["e"]=1,["c"]=400,["i"]={[100]={["q"]=4}},
            ["g"]={["skin"]={["n"]=6,["i"]={[200]={["q"]=6}}},["mine"]={["n"]=2,["i"]={[100]={["q"]=3}}},
            ["herb"]={["n"]=4,["i"]={[200]={["q"]=1}}},["pick"]={["n"]=1,["c"]=9000}}}"#,
        )
        .unwrap();
        let mut total = personal(&mine);
        for (method, s) in &mobs[&10] {
            pool(&mut total, method, s);
        }
        assert_eq!(
            (total["drop"].n, total["drop"].coin, total["drop"].items[&100]),
            (18, 900, 10)
        );
        assert_eq!((total["skin"].n, total["skin"].items[&200]), (10, 11));
        let quote = |id| {
            Some((
                match id {
                    100 => 100.,
                    101 => 2000.,
                    _ => 50.,
                },
                "vendor",
            ))
        };
        let base = worth(&total, &Map::new(), quote).value.unwrap();
        assert!((base - 3900. / 18.).abs() < 1e-9);
        let skills=Character::parse("name: Gatherer\nlevel: 50\n== equipped ==\nPick (186) 1/1\n== skills ==\nMining (186) 42/75\nKraeuterkunde (182) 150/150\nSkinning (393) 225/225\n== quest log ==","character.txt".into(),0).unwrap().skills;
        assert_eq!(skills["mine"], 42);
        assert!((worth(&total, &skills, quote).value.unwrap() - base - 217.5).abs() < 1e-9);
        assert_eq!(
            worth(&total, &skills, |i| if i == 101 { None } else { quote(i) }).missing,
            Map::from([(101, 1)])
        );
        total.remove("drop");
        assert!(worth(&total, &skills, quote).value.is_none());
        assert_eq!(
            vendor_items("i100,1,,,250/240/230/220/200,;i101,5,1,3,1000/950///,;i102,1,,,500/////,i9x2;c5,1,,,10/////,")
                .collect::<Vec<_>>(),
            [(100, 0), (101, 3)]
        );
    }

    #[test]
    fn depth_fills_cut_and_open_world() {
        let book = |listings: &[market::RawRow]| {
            let listings: Vec<_> = listings.iter().map(|&row| (1, row)).collect();
            market::ScanView::made("Horde", 0, Default::default(), &listings).item(1).unwrap().rows
        };
        let deep = book(&[(1, 713, 2), (111, 111 * 1406, 2), (1, 713, 2), (7, 7 * 1405, 2)]);
        assert_eq!(price(&deep, 20, 0, None, 0.05), Some((1406. * 0.95, "stack")));
        assert_eq!(price(&deep, 20, 0, Some(1450.), 0.05), Some((1450. * 0.95, "filled")));
        assert_eq!(price(&[], 1, 5, Some(5.), 0.05), Some((5., "vendor")));
        assert_eq!(price(&book(&[(1, 713, 2)]), 20, 0, None, 0.05), None);
        let maps = Map::from([(1411, ("Durotar".into(), true)), (2437, ("Ragefire Chasm".into(), false))]);
        assert_eq!(
            location("1411,500,500;1411,510,505;2437,1,1", &maps),
            Some(("Durotar", 50.5, 50.25))
        );
        assert!(location("2437,1,1", &maps).is_none());
        let row = "Wolf\t\t\t10\t11\tnormal\tBeast\t\t\t\t\t\t\t\t\t\tH4,A5";
        assert!(candidate(row, "Horde", 10, 1));
        assert!(!candidate(row, "Alliance", 10, 1));
        assert!(!candidate(&row.replace("Beast", "Elemental"), "Horde", 10, 1));
        assert!(!candidate(&row.replace("normal", "elite"), "Horde", 10, 1));
    }

    #[test]
    fn grouped_hand_of_justice_is_a_source_only() {
        let key = loot_key("npc:9033|group", &MapSpells::new()).unwrap();
        let group = loot("0,1,0,4\t11815,2,3", key);
        assert_eq!(group.key.id, 9033);
        assert_eq!(group.source(11815), Some((0.75, "2/4 windows, 0.75 counted units per group window".into())));
        let mut mobs = Map::new();
        group.add_solo(&mut mobs);
        assert!(mobs.is_empty());
    }

    #[test]
    fn shipped_farm_sources() {
        let pack = Pack::load(&Generation::load().unwrap(), &MapSpells::from([(8613, "Skinning".into())])).unwrap();
        assert!(!pack.vendors.is_empty());
        let boss = pack.loot.iter().find(|s| s.key.id == 9033 && s.key.method == "drop" && s.key.group).unwrap();
        assert!(pack.npcs.contains_key(&boss.key.id));
        assert_eq!(boss.source(11816), Some((0.6, "3/5 windows, 0.60 counted units per group window".into())));
    }
}
