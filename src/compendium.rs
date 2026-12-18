//! Read the shipped records, never evaluate Lua. Keep observations and gap fills in
//! distinct result blocks. Positions are thousandths of a UiMap, instance IDs are areas.
use serde::Deserialize;
use serde_json::{Map, Value, json};
use std::{
    collections::{BTreeSet, HashMap},
    fs, io,
    sync::OnceLock,
};

pub(crate) const KINDS: [&str; 4] = ["quest", "npc", "object", "item"];
pub(crate) const BATCH: usize = 20;
const CROWD: &str = "forever_crowd";
const BASE: &str = "baseline_unverified";
const CLIENT: &str = "forever_client";
type Fields = Map<String, Value>;
type Id = u32;

#[derive(Default)]
struct Record {
    crowd: String,
    reference: String,
    client: String,
    objectives: String,
    text: String,
    mob: String,
    drops: BTreeSet<Id>,
    dropped_by: BTreeSet<Id>,
    skins: BTreeSet<Id>,
    skinned_from: BTreeSet<Id>,
    objects: BTreeSet<Id>,
    counts: Vec<Count>,
}

/// One loot sample's count of an item: `drops` of `of` `unit`s under a pack's loot key.
struct Count {
    list: &'static str,
    id: Id,
    key: u32,
    unit: &'static str,
    drops: u32,
    of: u32,
}

/// A craft in the Professions pack, the client's facts of it: its name, its line and the
/// patterns teaching it. The pack's trainers and ranks mix other players' records with our
/// journal, so they are read from EG Link's trainers instead (`Book::lessons`).
#[derive(Default)]
struct Recipe {
    name: String,
    line: Option<Id>,
    patterns: Vec<Id>,
    teachers: Vec<Id>,
}

/// The Professions pack's recipes and what makes each item.
#[derive(Default)]
struct Crafts {
    recipes: HashMap<Id, Recipe>,
    making: HashMap<Id, Vec<Id>>,
}

/// The Professions pack as read, or why it could not be: only crafts depend on it.
struct Pack(Result<Crafts, String>);

impl Default for Pack {
    fn default() -> Self {
        Pack(Ok(Crafts::default()))
    }
}

fn field(row: &str, index: usize) -> &str {
    row.split('\t').nth(index).unwrap_or_default()
}

impl Record {
    fn name(&self) -> (&str, &str) {
        if !self.client.is_empty() {
            return (field(&self.client, 0), CLIENT);
        }
        let name = field(&self.crowd, 0);
        if !name.is_empty() { (name, CROWD) } else { (field(&self.reference, 0), BASE) }
    }

    fn tier(&self) -> &'static str {
        if !self.crowd.is_empty()
            || !self.mob.is_empty()
            || !self.dropped_by.is_empty()
            || !self.skinned_from.is_empty()
        {
            CROWD
        } else if !self.reference.is_empty() {
            BASE
        } else {
            CLIENT
        }
    }
}

#[derive(Default)]
struct Book {
    rows: HashMap<&'static str, HashMap<Id, Record>>,
    instances: HashMap<Id, String>,
    quests_asking: HashMap<Id, Vec<(Id, u32)>>,
    turn_ins: HashMap<Id, String>,
    vendors: HashMap<Id, String>,
    builds: Builds,
    keys: Vec<String>,
    crafts: Pack,
    /// EG Link's trainers by the spell they teach: (trainer, skill rank needed, 0 none).
    lessons: HashMap<Id, Vec<(Id, u32)>>,
    source: String,
    index: [Names; 3],
}

#[derive(Default)]
struct Names {
    text: String,
    rows: Vec<(usize, &'static str, Id)>,
}

impl Names {
    fn name(&self, i: usize) -> &str {
        let end = self.rows.get(i + 1).map_or(self.text.len(), |e| e.0);
        &self.text[self.rows[i].0..end - 1]
    }

    fn prefixes<'a>(&'a self, q: &'a str, exact: bool) -> impl Iterator<Item = (&'static str, Id)> + 'a {
        let first = self.rows.partition_point(|&(start, _, _)| &self.text[start..] < q);
        (first..self.rows.len())
            .take_while(move |&i| self.name(i).starts_with(q))
            .filter(move |&i| (self.name(i) == q) == exact)
            .map(|i| (self.rows[i].1, self.rows[i].2))
    }

    fn substrings<'a>(&'a self, q: &'a str) -> impl Iterator<Item = (&'static str, Id)> + 'a {
        let tokens: Vec<_> = q.split_whitespace().collect();
        let mut last = None;
        self.text.match_indices(tokens[0]).filter_map(move |(at, _)| {
            let i = self.rows.partition_point(|&(start, _, _)| start <= at) - 1;
            if last.replace(i) == Some(i) {
                return None;
            }
            let name = self.name(i);
            (!name.starts_with(q) && tokens[1..].iter().all(|t| name.contains(t)))
                .then_some((self.rows[i].1, self.rows[i].2))
        })
    }
}

fn book() -> io::Result<&'static Book> {
    static BOOK: OnceLock<io::Result<Book>> = OnceLock::new();
    BOOK.get_or_init(Book::load).as_ref().map_err(io::Error::other)
}

#[derive(Default)]
pub(crate) struct Builds(Vec<String>);

impl Builds {
    pub(crate) fn parse(init: &str) -> io::Result<Self> {
        let (list, _) = init
            .split_once("builds={")
            .and_then(|(_, s)| s.split_once('}'))
            .ok_or_else(|| io::Error::other("missing EG Link builds"))?;
        Ok(Self(serde_json::from_str(&format!("[{list}]"))?))
    }

    pub(crate) fn get(&self, index: &str) -> io::Result<&str> {
        index
            .parse::<usize>()
            .ok()
            .and_then(|n| n.checked_sub(1))
            .and_then(|i| self.0.get(i))
            .map(String::as_str)
            .ok_or_else(|| io::Error::other("invalid EG Link build index"))
    }

    pub(crate) fn iter(&self) -> impl Iterator<Item = &str> {
        self.0.iter().map(String::as_str)
    }
}

pub(crate) fn pack_row(line: &str) -> io::Result<(&str, String)> {
    let (index, raw) = line
        .strip_suffix('"')
        .and_then(|l| l.split_once("]=\""))
        .ok_or_else(|| io::Error::other("invalid pack row"))?;
    Ok((index, unquote(raw)?))
}

fn unquote(s: &str) -> io::Result<String> {
    let mut out = Vec::with_capacity(s.len());
    let mut bytes = s.bytes();
    while let Some(b) = bytes.next() {
        if b != b'\\' {
            out.push(b);
            continue;
        }
        out.push(match bytes.next() {
            Some(b't') => b'\t',
            Some(ch @ (b'\\' | b'"')) => ch,
            Some(n @ b'0'..=b'9') => {
                let mut val = u16::from(n - b'0');
                for _ in 0..2 {
                    let Some(d @ b'0'..=b'9') = bytes.next() else {
                        return Err(io::Error::other("invalid decimal escape"));
                    };
                    val = val * 10 + u16::from(d - b'0');
                }
                u8::try_from(val).map_err(io::Error::other)?
            }
            _ => return Err(io::Error::other("invalid pack escape")),
        });
    }
    String::from_utf8(out).map_err(io::Error::other)
}

fn compact(s: &str) -> Vec<Id> {
    let (mut value, mut shift) = (0u32, 0);
    let mut out = Vec::new();
    for byte in s.bytes() {
        let v = u32::from(byte.saturating_sub(63));
        value = value.wrapping_add((v & 31).wrapping_shl(shift));
        if v < 32 {
            out.push(value);
            shift = 0
        } else {
            shift += 5
        }
    }
    out
}

fn ids(s: &str) -> impl Iterator<Item = Id> + '_ {
    s.split(';').filter_map(|s| s.parse().ok())
}

fn number(out: &mut Fields, key: &str, s: &str) {
    if let Ok(n) = s.parse::<i64>() {
        out.insert(key.into(), n.into());
    }
}

pub(crate) fn vendor_costs(s: &str) -> impl Iterator<Item = (&'static str, Id, u32)> + '_ {
    s.split('+').filter_map(|cost| {
        let (id, n) = cost.split_once('x')?;
        let (kind, id) = id.split_at_checked(1)?;
        let kind = match kind { "i" => "item", "c" => "currency", _ => return None };
        Some((kind, id.parse().ok()?, n.parse().ok()?))
    })
}

fn columns<const N: usize>(entry: &str) -> io::Result<[&str; N]> {
    entry.split(',').collect::<Vec<_>>().try_into().map_err(|_| io::Error::other("invalid EG Link columns"))
}

fn wares(row: &str) -> io::Result<Value> {
    field(row, 0).split(';').filter(|s| !s.is_empty()).map(|entry| {
        let [thing, stack, _, _, prices, extra, key, _, _] = columns(entry)?;
        let (kind, id) = match thing.split_at_checked(1) {
            Some(("i", id)) => ("item", id),
            Some(("c", id)) => ("currency", id),
            Some(("s", id)) => ("spell", id),
            _ => return Err(io::Error::other("invalid EG Link ware")),
        };
        let mut ware = Fields::new();
        number(&mut ware, kind, id);
        number(&mut ware, "stack", stack);
        ware.insert("key".into(), key.into());
        let mut cost = Fields::new();
        for (i, copper) in prices.split('/').enumerate() {
            number(&mut cost, &(i + 4).to_string(), copper);
        }
        if !cost.is_empty() {
            ware.insert("copperByStanding".into(), cost.into());
        }
        let costs: Vec<_> = vendor_costs(extra).map(|(kind, id, n)| json!({kind:id,"n":n})).collect();
        if !costs.is_empty() {
            ware.insert("costs".into(), costs.into());
        }
        Ok(Value::Object(ware))
    }).collect()
}

fn payouts(row: &str) -> io::Result<Value> {
    let mut rep = HashMap::<_, Vec<Value>>::new();
    for change in field(row, 1).split(';').filter(|s| !s.is_empty()) {
        let [idx, faction, change, to, bonus] = columns(change)?;
        let mut r = Fields::new();
        for (key, value) in [("faction", faction), ("change", change), ("to", to), ("bonus", bonus)] {
            number(&mut r, key, value);
        }
        rep.entry(idx).or_default().push(r.into());
    }
    field(row, 0).split(';').map(|obs| {
        let p = columns::<12>(obs)?;
        let mut o = Fields::new();
        for (key, i) in [("level", 4), ("xp", 5), ("money", 6), ("diplomat", 9), ("sources", 11)] {
            number(&mut o, key, p[i]);
        }
        for (key, i) in [("legacy", 1), ("maxLevel", 7), ("xpDisabled", 8)] {
            o.insert(key.into(), (p[i] == "1").into());
        }
        for (key, i) in [("side", 2), ("race", 3)] {
            if !p[i].is_empty() {
                o.insert(key.into(), p[i].into());
            }
        }
        if let Some(source) = match p[10] { "e" => Some("event"), "c" => Some("comparison"), _ => None } {
            o.insert("repFrom".into(), source.into());
        }
        if let Some(changes) = rep.remove(p[0]) {
            o.insert("rep".into(), changes.into());
        }
        Ok(Value::Object(o))
    }).collect()
}

fn list(out: &mut Fields, key: &str, rows: impl IntoIterator<Item = Value>) {
    let mut rows = rows.into_iter();
    let values: Vec<_> = rows.by_ref().take(20).collect();
    let rest = rows.count();
    if rest > 0 {
        let counts = out.entry("truncated").or_insert_with(|| json!({}));
        counts[key] = (values.len() + rest).into();
    }
    if !values.is_empty() {
        out.insert(key.into(), Value::Array(values));
    }
}

impl Crafts {
    /// `CompendiumProfessions.<table> = {` sections of tab-indented `[key] = value,` rows,
    /// each recipe `{"name",{item,count},...}`.
    fn parse(data: &str) -> io::Result<Self> {
        let bad = |row: &str| io::Error::other(format!("bad Compendium_Professions row {row}"));
        let numbers = |list: &str| list.trim_matches(['{', '}']).split(',').filter_map(|n| n.trim().parse().ok()).collect::<Vec<Id>>();
        let mut out = Self::default();
        let mut table = "";
        for line in data.lines() {
            if let Some(name) = line.strip_prefix("CompendiumProfessions.").and_then(|l| l.strip_suffix(" = {")) {
                table = name;
                continue;
            }
            let Some((key, value)) = line.strip_prefix("\t[").and_then(|l| l.strip_suffix(',')).and_then(|l| l.split_once("] = ")) else {
                continue;
            };
            let Ok(id) = key.parse::<Id>() else { continue };
            match table {
                "Recipes" => {
                    let raw = value.strip_prefix("{\"").ok_or_else(|| bad(line))?;
                    let mut end = 0;
                    let bytes = raw.as_bytes();
                    while bytes.get(end).is_some_and(|&b| b != b'"') {
                        end += if bytes[end] == b'\\' { 2 } else { 1 };
                    }
                    out.recipes.entry(id).or_default().name = unquote(raw.get(..end).ok_or_else(|| bad(line))?)?;
                }
                "RecipesMaking" => {
                    out.making.insert(id, numbers(value));
                }
                "ProfessionSpells" => out.recipes.entry(id).or_default().line = value.parse().ok(),
                "RecipeTrainers" => out.recipes.entry(id).or_default().teachers = numbers(value),
                "RecipePatterns" => out.recipes.entry(id).or_default().patterns = numbers(value),
                _ => {}
            }
        }
        if out.making.is_empty() {
            return Err(io::Error::other("no RecipesMaking table"));
        }
        Ok(out)
    }
}

pub(crate) fn recipe_sources(spell: Id) -> io::Result<(&'static [Id], &'static [Id])> {
    let pack = book()?.crafts.0.as_ref().map_err(|e| io::Error::other(e.clone()))?;
    Ok(pack.recipes.get(&spell).map_or((&[], &[]), |r| (&r.patterns, &r.teachers)))
}

impl Book {
    fn record(&mut self, kind: &'static str, id: Id) -> &mut Record {
        self.rows.entry(kind).or_default().entry(id).or_default()
    }

    fn load() -> io::Result<Self> {
        let root = wow_companion_settings::home().join("addon");
        let mut book = Self::default();
        for line in fs::read_to_string(root.join("WowCompanion_Items/Data.lua"))?.lines() {
            if let Some((id, row)) = line.split_once('\t')
                && let Ok(id) = id.parse()
            {
                book.record("item", id).client = row.into();
            }
        }
        for pack in ["Compendium_EGLink", "Compendium_DropTables", "Compendium_Baseline"] {
            let dir = root.join(pack);
            let toc = fs::read_to_string(dir.join(format!("{pack}.toc")))?;
            for file in toc.lines().map(str::trim).filter(|s| s.ends_with(".lua")) {
                let key = file.trim_start_matches("Data_").split(['_', '.']).next().unwrap_or("");
                let baseline = pack == "Compendium_Baseline";
                let kind = match key {
                    "Init" if baseline => "instance",
                    "Init" if pack == "Compendium_EGLink" => {
                        book.builds = Builds::parse(&fs::read_to_string(dir.join(file))?)?;
                        continue;
                    }
                    "questObj" | "questText" | "turnIn" => "quest",
                    "mob1" | "vendor" => "npc",
                    "loot" => "loot",
                    "trainer" if !baseline => "trainer",
                    name => match KINDS.into_iter().find(|&k| k == name) {
                        Some(k) => k,
                        None => continue,
                    },
                };
                let data = fs::read_to_string(dir.join(file))?;
                if kind == "instance" {
                    book.source = data
                        .split_once("source = \"")
                        .and_then(|(_, s)| s.split_once('"'))
                        .ok_or_else(|| io::Error::other("missing baseline source"))?
                        .0
                        .into();
                }
                for line in data.lines().filter_map(|line| line.strip_prefix("d[")) {
                    let (index, row) = pack_row(line)?;
                    if key == "trainer" {
                        // `spell,level,skill,rank,...;...` per trainer (Claims.lua's Trainer)
                        let npc: Id = index.parse().map_err(io::Error::other)?;
                        for lesson in field(&row, 0).split(';') {
                            let mut cols = lesson.split(',');
                            if let Some(Ok(spell)) = cols.next().map(str::parse::<Id>) {
                                let rank = cols.nth(2).and_then(|r| r.parse().ok()).unwrap_or(0);
                                book.lessons.entry(spell).or_default().push((npc, rank));
                            }
                        }
                        continue;
                    }
                    if key == "loot" {
                        let address = index.trim_matches('"');
                        let mut parts = address.split('|');
                        let Some((side, id)) = parts.next().and_then(|k| k.split_once(':')) else { continue };
                        let kind = match side {
                            "npc" => "npc",
                            "object" => "object",
                            _ => continue,
                        };
                        let spell = parts.find_map(|s| s.strip_prefix("spell:"));
                        if spell == Some("921") {
                            continue;
                        }
                        let skin = matches!(spell, Some("8613" | "8617" | "8618" | "10768"));
                        let windows = field(&row, 0).split(',').nth(3);
                        if windows != Some("0") {
                            let sample = windows.and_then(|w| w.parse().ok()).map(|n| (address, "windows", n));
                            book.loot(kind, id.parse().map_err(io::Error::other)?, field(&row, 1), skin, sample);
                        }
                        continue;
                    }
                    let id = index.parse().map_err(io::Error::other)?;
                    match key {
                        "Init" => {
                            book.instances.insert(id, row);
                        }
                        "mob1" => {
                            let opened = field(&row, 2).split(',').nth(2);
                            if opened != Some("0") {
                                let sample = opened.and_then(|n| n.parse().ok()).map(|n| ("droptables", "opened", n));
                                book.loot(kind, id, field(&row, 3), false, sample);
                            }
                            if !matches!(field(&row, 4), "" | "0") {
                                let sample = field(&row, 4).parse().ok().map(|n| ("droptables", "skinned", n));
                                book.loot(kind, id, field(&row, 5), true, sample);
                            }
                            book.record(kind, id).mob = row;
                        }
                        "questText" => book.record(kind, id).text = row,
                        "questObj" => book.record(kind, id).objectives = row,
                        "turnIn" => {
                            if !field(&row, 0).is_empty() {
                                book.record(kind, id);
                                book.turn_ins.insert(id, row);
                            }
                        }
                        "vendor" => {
                            book.record(kind, id);
                            book.vendors.insert(id, row);
                        }
                        _ if baseline => book.record(kind, id).reference = row,
                        _ => {
                            if kind == "quest" {
                                for obj in field(&row, 6).split(';') {
                                    if let Some(rest) = obj.strip_prefix("item,") {
                                        let mut parts = rest.split(',');
                                        if let Some(item_id) = parts.next().and_then(|s| s.parse::<Id>().ok()) {
                                            let amt = parts.next().and_then(|s| s.parse::<u32>().ok()).unwrap_or(1);
                                            book.quests_asking.entry(item_id).or_default().push((id, amt));
                                        }
                                    }
                                }
                            }
                            book.record(kind, id).crowd = row;
                        }
                    }
                }
            }
        }
        let professions = root.join("Compendium_Professions/Data.lua");
        book.crafts = Pack(fs::read_to_string(&professions)
            .and_then(|data| Crafts::parse(&data))
            .map_err(|e| format!("{}: {e}", professions.display())));
        // Each tier is in final tie-break order. Prefixes are contiguous and
        // substring searches can stop as soon as the requested page is full.
        let mut sorted = Vec::new();
        for (&kind, rows) in &book.rows {
            for (&id, r) in rows {
                if kind == "item" && r.client.is_empty() {
                    continue;
                }
                let name = r.name().0;
                if name.is_empty() {
                    continue;
                }
                let tier = match r.tier() {
                    CROWD => 0,
                    BASE => 1,
                    _ => 2,
                };
                sorted.push((tier, name.to_lowercase(), kind, id));
            }
        }
        sorted.sort_unstable();
        for (tier, name, kind, id) in sorted {
            let index = &mut book.index[tier];
            index.rows.push((index.text.len(), kind, id));
            index.text.push_str(&name);
            index.text.push('\n');
        }
        for asks in book.quests_asking.values_mut() {
            asks.sort_by_key(|&(q, _)| q);
        }
        Ok(book)
    }

    /// The recipes making `item` as the client gives them (name, line, patterns teaching it),
    /// and EG Link's trainers of each with the skill rank they ask.
    fn crafts(&self, item: Id) -> Result<(Vec<Value>, Vec<Value>), &str> {
        let crafts = self.crafts.0.as_ref().map_err(String::as_str)?;
        let (mut client, mut crowd) = (Vec::new(), Vec::new());
        for spell in crafts.making.get(&item).into_iter().flatten() {
            let Some(r) = crafts.recipes.get(spell) else { continue };
            let mut out = Fields::new();
            out.insert("spell".into(), (*spell).into());
            out.insert("name".into(), r.name.as_str().into());
            if let Some(line) = r.line {
                out.insert("line".into(), line.into());
            }
            self.links(&mut out, "patterns", "item", r.patterns.iter().copied());
            client.push(out.into());
            if let Some(lessons) = self.lessons.get(spell) {
                let mut taught = Fields::new();
                taught.insert("spell".into(), (*spell).into());
                list(&mut taught, "trainers", lessons.iter().map(|&(npc, rank)| {
                    let mut v = self.named("npc", npc);
                    v["rank"] = rank.into();
                    v
                }));
                crowd.push(taught.into());
            }
        }
        Ok((client, crowd))
    }

    /// `sample` names the pack's loot key, the unit its counts are of and how many of them.
    fn loot(&mut self, kind: &'static str, id: Id, rows: &str, skin: bool, sample: Option<(&str, &'static str, u32)>) {
        let sample = sample.map(|(key, unit, of)| {
            self.keys.push(key.to_owned());
            (self.keys.len() as u32 - 1, unit, of)
        });
        let list = match (skin, kind) {
            (true, _) => "skinnedFrom",
            (false, "npc") => "npcDrops",
            _ => "objectDrops",
        };
        for row in rows.split(';') {
            let mut cols = row.split(',');
            let Some(item) = cols.next().and_then(|s| s.parse().ok()) else { continue };
            let drops = cols.next();
            if drops == Some("0") {
                continue;
            }
            if let (Some((key, unit, of)), Some(drops)) = (sample, drops.and_then(|d| d.parse().ok())) {
                self.record("item", item).counts.push(Count { list, id, key, unit, drops, of });
            }
            let source = self.record(kind, id);
            if skin {
                source.skins.insert(item);
            } else {
                source.drops.insert(item);
            }
            let r = self.record("item", item);
            if skin {
                r.skinned_from.insert(id);
            } else if kind == "npc" {
                r.dropped_by.insert(id);
            } else {
                r.objects.insert(id);
            }
        }
    }

    fn named(&self, kind: &str, id: Id) -> Value {
        let mut v = json!({"kind":kind,"id":id});
        if let Some(r) = self.rows.get(kind).and_then(|rows| rows.get(&id)) {
            let (name, tier) = r.name();
            if !name.is_empty() && (kind != "item" || !r.client.is_empty()) {
                v["name"] = name.into();
                v["name_tier"] = tier.into();
            }
        }
        v
    }

    fn links(&self, out: &mut Fields, key: &str, kind: &str, ids: impl IntoIterator<Item = Id>) {
        list(out, key, ids.into_iter().map(|id| self.named(kind, id)));
    }

    fn instance(&self, area: Id) -> Value {
        json!({"area":area, "name":self.instances.get(&area)})
    }

    fn locations(&self, raw: &str, key: &str, observed: &BTreeSet<Id>, out: &mut Fields) {
        let mut points = Vec::new();
        let mut instances = Vec::new();
        for part in raw.split(';') {
            let Some((map, data)) = part.split_once(':') else { continue };
            if map == "inst" {
                if let Ok(id) = data.parse() {
                    instances.push(self.instance(id));
                }
            } else if let Ok(map) = map.parse::<Id>()
                && !observed.contains(&map)
            {
                for v in compact(data) {
                    points.push(json!([map, v / 1001, v % 1001]));
                }
            }
        }
        list(out, key, points);
        list(out, "instances", instances);
    }

    fn targets(&self, raw: &str) -> Vec<Value> {
        raw.split([';', ','])
            .filter_map(|t| {
                let (code, tail) = t.split_at_checked(1)?;
                let kind = match code {
                    "n" | "k" => "npc",
                    "o" => "object",
                    "i" => "item",
                    _ => return None,
                };
                let mut v = self.named(kind, tail.parse().ok()?);
                if code == "k" {
                    v["kill_credit"] = true.into();
                }
                Some(v)
            })
            .collect()
    }

    fn quest(&self, r: &Record, c: &mut Fields, b: &mut Fields) {
        let eg = |i| field(&r.crowd, i);
        let base = |i| field(&r.reference, i);
        for (key, i) in [("level", 1), ("minLevel", 2)] {
            number(c, key, eg(i));
            if !c.contains_key(key) {
                number(b, key, base(i));
            }
        }
        for (i, key) in ["instructions", "description"].into_iter().enumerate() {
            let text = field(&r.text, i);
            if !text.is_empty() && (i == 0 || text != field(&r.text, 0)) {
                c.insert(key.into(), text.into());
            }
        }
        number(c, "area", eg(3));
        if !c.contains_key("area") {
            self.zone(base(3), b);
        }
        let start = field(&r.objectives, 0).parse::<Id>().ok();
        if let Some(id) = start {
            c.insert("startItem".into(), self.named("item", id));
        }
        for (key, i, j) in [("givers", 13, 4), ("enders", 14, 5)] {
            list(c, key, self.targets(eg(i)));
            if !c.contains_key(key) {
                list(b, key, self.targets(base(j)).into_iter().filter(|t| start.is_none() || t["kind"] != "item"));
            }
        }
        self.links(c, "pre", "quest", ids(eg(15)));
        if !c.contains_key("pre") {
            for (key, i) in [("pre", 6), ("preGroup", 7)] {
                list(
                    b,
                    key,
                    base(i).split(',').filter_map(|s| {
                        let id = s.parse::<i32>().ok()?;
                        let mut v = self.named("quest", id.unsigned_abs());
                        if id < 0 {
                            v["signed_id"] = id.into();
                        }
                        Some(v)
                    }),
                );
            }
        }
        if let Ok(next) = eg(4).parse() {
            c.insert("next".into(), self.named("quest", next));
        } else if let Ok(next) = base(8).parse() {
            b.insert("next".into(), self.named("quest", next));
        }
        let mut kinds = BTreeSet::new();
        list(
            c,
            "objectives",
            eg(6).split(';').filter_map(|row| {
                let mut parts = row.split(',');
                let action = parts.next()?;
                let kind = match action {
                    "monster" | "talkTo" => "npc",
                    "gameObject" | "gameobject" => "object",
                    k => k,
                };
                let id = parts.next()?.parse().ok()?;
                if id == 0 {
                    return None;
                }
                kinds.insert(kind);
                let mut v = self.named(kind, id);
                v["action"] = action.into();
                if let Some(n) = parts.next().and_then(|s| s.parse::<Id>().ok()) {
                    v["amount"] = n.into();
                }
                Some(v)
            }),
        );
        list(
            b,
            "objectives",
            self.targets(base(9)).into_iter().filter(|t| !kinds.contains(t["kind"].as_str().unwrap())),
        );
        for (key, i) in [("rewards", 9), ("choices", 10)] {
            self.links(c, key, "item", eg(i).split(';').filter_map(|row| row.split_once(',')?.0.parse().ok()));
        }
        let mut maps = BTreeSet::new();
        for (key, i) in [("ticks", 3), ("completed", 5)] {
            list(
                c,
                key,
                field(&r.objectives, i).split(';').filter_map(|s| {
                    let tuple: Vec<_> = s.split(',').filter_map(|n| n.parse::<Id>().ok()).collect();
                    let map = *tuple.get(tuple.len().checked_sub(3)?)?;
                    maps.insert(map);
                    Some(json!(tuple))
                }),
            );
        }
        self.locations(base(10), "triggerEnd", &maps, b);
    }

    fn zone(&self, raw: &str, b: &mut Fields) {
        if let Some(id) = raw.strip_prefix("inst:").and_then(|s| s.parse().ok()) {
            b.insert("zone".into(), self.instance(id));
        } else if let Some(area) = raw.strip_prefix("area:") {
            number(b, "area", area);
        } else {
            number(b, "zone", raw);
        }
    }

    fn entity(&self, r: &Record, npc: bool, c: &mut Fields, b: &mut Fields) {
        let eg = |i| field(&r.crowd, i);
        let base = |i| field(&r.reference, i);
        let mob = |i| field(&r.mob, i);
        let (at, pos) = if npc { (8, 5) } else { (3, 1) };
        let mut maps = BTreeSet::new();
        for (key, i) in [("spawns", at), (if npc { "deaths" } else { "near" }, if npc { 15 } else { 8 })] {
            list(
                c,
                key,
                eg(i).split(';').filter_map(|s| {
                    let mut nums = s.split(',').map(str::parse::<Id>);
                    let map = nums.next()?.ok()?;
                    let (x, y) = (nums.next()?.ok()?, nums.next()?.ok()?);
                    if key == "spawns" {
                        maps.insert(map);
                    }
                    Some(json!([map, x, y]))
                }),
            );
        }
        if npc {
            for (key, i) in [("lo", 0), ("hi", 1)] {
                number(c, key, eg(i + 3));
                if !c.contains_key(key) {
                    number(c, key, mob(i));
                }
                if !c.contains_key(key) {
                    number(b, key, base(i + 1));
                }
            }
            if !eg(5).is_empty() {
                c.insert("rank".into(), eg(5).into());
            } else {
                number(b, "rank", base(3));
            }
            if !eg(6).is_empty() {
                c.insert("type".into(), eg(6).into());
            }
            if !eg(1).is_empty() {
                c.insert("title".into(), eg(1).into());
            }
            number(c, "kills", mob(2).split(',').next().unwrap_or_default());
            list(
                c,
                "kill_cells",
                mob(6).split(';').filter_map(|s| {
                    let mut nums = s.split(',').map(str::parse::<Id>);
                    let map = nums.next()?.ok()?;
                    let cell = nums.next()?.ok()?;
                    Some(json!([map, cell / 50 * 20, cell % 50 * 20, nums.next()?.ok()?]))
                }),
            );
        }
        self.locations(base(pos), "spawns", &maps, b);
        if maps.is_empty() && !b.contains_key("instances") && !b.contains_key("spawns") && npc {
            self.zone(base(4), b);
        }
        for (key, offset) in [("starts", 1), ("ends", 2)] {
            self.links(c, key, "quest", ids(eg(at + offset)));
            if !c.contains_key(key) {
                self.links(
                    b,
                    key,
                    "quest",
                    compact(base(pos + offset)).into_iter().filter(|id| {
                        self.rows["quest"].get(id).is_none_or(|q| field(&q.crowd, 12 + offset).is_empty())
                    }),
                );
            }
        }
        self.links(c, "drops", "item", r.drops.iter().copied());
        self.links(c, "skins", "item", r.skins.iter().copied());
        if r.drops.is_empty() {
            self.links(b, "drops", "item", compact(base(pos + 3)));
        }
    }

    /// Each source of an item with the counts its samples hold of it.
    fn counted(&self, r: &Record, out: &mut Fields, key: &'static str, kind: &str, ids: &BTreeSet<Id>) {
        list(out, key, ids.iter().map(|&id| {
            let mut v = self.named(kind, id);
            let counts: Vec<_> = r.counts.iter().filter(|n| n.list == key && n.id == id).map(|n| {
                json!({"key":self.keys[n.key as usize], "drops":n.drops, n.unit:n.of})
            }).collect();
            if !counts.is_empty() {
                v["counts"] = counts.into();
            }
            v
        }));
    }

    fn item(&self, r: &Record, c: &mut Fields, b: &mut Fields) {
        self.counted(r, c, "npcDrops", "npc", &r.dropped_by);
        self.counted(r, c, "objectDrops", "object", &r.objects);
        self.counted(r, c, "skinnedFrom", "npc", &r.skinned_from);
        self.links(c, "vendors", "npc", ids(field(&r.crowd, 0)));
        self.links(c, "questRewards", "quest", ids(field(&r.crowd, 2)));
        for (i, (key, kind)) in
            [("npcDrops", "npc"), ("objectDrops", "object"), ("vendors", "npc"), ("questRewards", "quest")]
                .into_iter()
                .enumerate()
        {
            if !c.contains_key(key) {
                self.links(b, key, kind, compact(field(&r.reference, i)));
            }
        }
        if let Ok(q) = field(&r.reference, 4).parse() {
            let quest = self.rows["quest"].get(&q);
            if quest.is_none_or(|r| field(&r.objectives, 0).is_empty() && field(&r.crowd, 13).is_empty()) {
                b.insert("startQuest".into(), self.named("quest", q));
            }
        }
    }

    fn lookup(&self, kind: &str, id: Id) -> io::Result<Value> {
        let r = self.rows[kind].get(&id).ok_or_else(|| io::Error::other(format!("No bundled record for {kind}:{id}")))?;
        let mut result = self.named(kind, id);
        let (mut c, mut b) = (Fields::new(), Fields::new());
        match kind {
            "quest" => {
                self.quest(r, &mut c, &mut b);
                if let Some(row) = self.turn_ins.get(&id) {
                    let build = self.builds.get(field(row, 3))?;
                    c.insert("payouts".into(), json!({"obs": payouts(row)?, "build": build}));
                }
            }
            "item" => {
                self.item(r, &mut c, &mut b);
                let mut client = Fields::new();
                if !r.client.is_empty() {
                    number(&mut client, "quality", field(&r.client, 1));
                    number(&mut client, "requiredLevel", field(&r.client, 2));
                    if field(&r.client, 3) != "0" {
                        number(&mut client, "icon", field(&r.client, 3));
                    }
                }
                match self.crafts(id) {
                    Ok((made, taught)) => {
                        list(&mut client, "crafts", made);
                        list(&mut c, "crafts", taught);
                    }
                    Err(why) => {
                        client.insert("crafts_unread".into(), why.into());
                    }
                }
                if !client.is_empty() {
                    result[CLIENT] = client.into();
                }
            }
            _ => {
                self.entity(r, kind == "npc", &mut c, &mut b);
                if kind == "npc" && let Some(row) = self.vendors.get(&id) {
                    c.insert("wares".into(), wares(row)?);
                    c.insert("vendorBuild".into(), self.builds.get(field(row, 1))?.into());
                }
                result["location_kinds"] = json!({
                    CROWD: {"spawns":"spot", "near":"area", "deaths":"area", "kill_cells":"area"},
                    BASE: {"spawns":"reference", "instances":"instance"}
                });
            }
        }
        result["coverage"] = "Bundled records only. No personal journal, local Places, live motion or contact floors.".into();
        if !c.is_empty() || result["name_tier"] == CROWD {
            c.insert("source".into(), "EG Link / Forever Drop Tables".into());
            result[CROWD] = c.into();
        }
        if !b.is_empty() || result["name_tier"] == BASE {
            b.insert("source".into(), self.source.as_str().into());
            b.insert("status".into(), "Fills gaps only. Unverified on Forever.".into());
            result[BASE] = b.into();
        }
        if ["spawns", "deaths", "near", "ticks", "completed", "kill_cells", "triggerEnd"]
            .iter()
            .any(|key| !result[CROWD][key].is_null() || !result[BASE][key].is_null())
        {
            result["coordinates"] = "UiMap,x,y in thousandths. Kill cells give top left and kills (20x20). Ticks start with objective index.".into();
        }
        Ok(result)
    }

    fn search(&self, query: &str, filter: Option<&str>, limit: usize) -> Value {
        let lower = query.trim().to_lowercase();
        let q = lower.as_str();
        let prefixes = [true, false]
            .into_iter()
            .flat_map(|exact| self.index.iter().flat_map(move |index| index.prefixes(q, exact)));
        let substrings = self.index.iter().flat_map(|index| index.substrings(q));
        Value::Array(
            prefixes
                .chain(substrings)
                .filter(|&(kind, _)| filter.is_none_or(|k| k == kind))
                .take(limit)
                .map(|(kind, id)| {
                    let mut hit = self.named(kind, id);
                    let tier = self.rows[kind][&id].tier();
                    hit["tier"] = tier.into();
                    hit["summary"] = match (hit["name_tier"].as_str(), tier) {
                        (Some(BASE), CROWD) => "Unverified baseline name; separate Forever player records",
                        (_, CROWD) => "Forever player records",
                        (_, BASE) => "Reference baseline (unverified)",
                        _ => "Forever client definition only",
                    }.into();
                    hit
                })
                .collect(),
        )
    }
}

fn valid(kind: &str) -> io::Result<()> {
    if KINDS.contains(&kind) { Ok(()) } else { Err(io::Error::other("Expected kind: quest, npc, object or item")) }
}

pub(crate) fn lookup(mut args: Fields, limit: usize) -> io::Result<impl FnOnce() -> io::Result<String>> {
    #[derive(Deserialize)]
    #[serde(deny_unknown_fields)]
    struct Lookup {
        kind: String,
        id: Id,
    }
    let batch = args.contains_key("items");
    let requests: Vec<Lookup> = if let Some(items) = args.remove("items") {
        if !args.is_empty() { return Err(io::Error::other("Supply items alone or a single kind and id")) }
        serde_json::from_value(items)?
    } else {
        vec![serde_json::from_value(args.into())?]
    };
    if !(1..=BATCH).contains(&requests.len()) {
        return Err(io::Error::other(format!("Supply 1 to {BATCH} items")));
    }
    for r in &requests {
        valid(&r.kind)?;
        if r.id == 0 { return Err(io::Error::other("Expected a positive id")) }
    }
    Ok(move || {
        let book = book()?;
        let mut records = Vec::new();
        for r in requests {
            match book.lookup(&r.kind, r.id) {
                Ok(record) => records.push(record),
                Err(e) if batch => records.push(json!({"kind":r.kind,"id":r.id,"error":e.to_string()})),
                Err(e) => return Err(e),
            }
        }
        let text = if batch { Value::Array(records) } else { records.pop().unwrap() }.to_string();
        if text.len() > limit {
            return Err(io::Error::other("Compendium response exceeds 64 KiB. Request fewer records."));
        }
        Ok(text)
    })
}

pub(crate) fn search(args: Fields) -> io::Result<impl FnOnce() -> io::Result<String>> {
    #[derive(Deserialize)]
    #[serde(deny_unknown_fields)]
    struct Search {
        query: String,
        kind: Option<String>,
        limit: Option<usize>,
    }
    let Search { query, kind, limit } = serde_json::from_value(args.into())?;
    if let Some(k) = &kind {
        valid(k)?;
    }
    let limit = limit.unwrap_or(15);
    if query.trim().is_empty() || !(1..=40).contains(&limit) {
        return Err(io::Error::other("Expected a query and a limit from 1 to 40"));
    }
    Ok(move || Ok(book()?.search(&query, kind.as_deref(), limit).to_string()))
}

/// An item's sources by tier, as `compendium_lookup` lists them: other Forever players'
/// records, the unverified reference filling their gaps, and the client's crafts.
pub(crate) fn item_sources(id: Id) -> io::Result<Value> {
    let book = book()?;
    let mut out = Fields::new();
    let (mut c, mut b, mut client) = (Fields::new(), Fields::new(), Fields::new());
    if let Some(r) = book.rows["item"].get(&id) {
        book.item(r, &mut c, &mut b);
    }
    match book.crafts(id) {
        Ok((made, taught)) => {
            list(&mut client, "crafts", made);
            list(&mut c, "crafts", taught);
        }
        Err(why) => {
            client.insert("crafts_unread".into(), why.into());
        }
    }
    for (tier, fields) in [(CROWD, c), (BASE, b), (CLIENT, client)] {
        if !fields.is_empty() {
            out.insert(tier.into(), fields.into());
        }
    }
    Ok(out.into())
}

/// Quests EG Link recorded asking for `item_id` (`(quest_id, title, amount)`) and rewarding it (`(quest_id, title)`).
pub(crate) fn eglink_item_quests(item_id: u32) -> io::Result<(Vec<(u32, String, u32)>, Vec<(u32, String)>)> {
    let book = book()?;
    let quest_title = |q: u32| -> String {
        book.rows
            .get("quest")
            .and_then(|m| m.get(&q))
            .map(|r| field(&r.crowd, 0))
            .filter(|t| !t.is_empty())
            .unwrap_or("(title unknown)")
            .to_owned()
    };
    let asking = book
        .quests_asking
        .get(&item_id)
        .map(|list| list.iter().map(|&(q, amt)| (q, quest_title(q), amt)).collect())
        .unwrap_or_default();
    let giving = book
        .rows
        .get("item")
        .and_then(|m| m.get(&item_id))
        .map(|r| ids(field(&r.crowd, 2)).map(|q| (q, quest_title(q))).collect())
        .unwrap_or_default();
    Ok((asking, giving))
}

#[test]
fn all_recorded_turn_ins_reach_lookup() {
    let book = book().unwrap();
    let mut observations = 0;
    for (&id, row) in &book.turn_ins {
        let quest = book.lookup("quest", id).unwrap();
        let obs = quest[CROWD]["payouts"]["obs"].as_array().unwrap();
        assert_eq!(obs.len(), field(row, 0).split(';').count(), "quest {id}");
        observations += obs.len();
    }
    assert_eq!((book.turn_ins.len(), observations), (2392, 5605));
}
