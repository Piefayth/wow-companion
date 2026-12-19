//! Copy closed chunks to %LOCALAPPDATA%\wow-companion\harvest\<install>\<n>.txt.
//! Harvest releases their text after checkpoint verification and copy acknowledgement.
//! Offline readers rebuild the full digest chain from the save and those copies.

mod analysis;
mod inbox;
mod records;
use crate::market::money;
pub(crate) use analysis::analyze;
pub(crate) use inbox::{feedback, pull, upload};
pub(crate) use records::{Record, records, stamp};

use crate::savedvars::Lua;
use sha2::{Digest, Sha256};
use std::{
    collections::{BTreeMap, HashMap},
    fs,
    io::{self, BufRead, Write},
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
    let base = wow_companion_settings::resolve_dir().map_err(|e| e.to_string())?;
    copy(&save, &base.join("harvest"))
}

impl Copied {
    pub(crate) fn message(self) -> std::io::Result<crate::message::Msg> {
        crate::wire::harvest(self.install, self.generation, self.through, self.root)
    }
}

fn copy(save: &Path, store: &Path) -> Result<Option<Copied>, String> {
    let text = crate::savedvars::read(save).map_err(|e| e.to_string())?;
    let Some(db) = crate::savedvars::global(&text, "HarvestDB") else { return Ok(None) };
    let save = Save::parse(&db).map_err(|e| e.to_string())?;
    if save.seq == 0 { return Ok(None) }
    let dir = store.join(save.install);
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let mut copied = 0;
    for (n, chunk) in save.chunks {
        let path = dir.join(format!("{n}.txt"));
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
    Ok(Some(Copied {
        install: save.install.into(),
        generation: save.generation.into(),
        through: save.seq as u64,
        root: save.root,
        new: copied,
    }))
}

fn invalid() -> io::Error {
    io::Error::other("invalid Harvest journal generation")
}

fn installation(db: &Lua) -> io::Result<&str> {
    match db.get("install") {
        Some(Lua::Text(id)) if !id.is_empty() && id.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-')) => Ok(id),
        _ => Err(invalid()),
    }
}

fn index(value: &Lua) -> io::Result<usize> {
    match value {
        Lua::Number(n) if *n >= 0.0 && n.fract() == 0.0 && *n <= crate::wire::UINT as f64 => Ok(*n as usize),
        _ => Err(invalid()),
    }
}

// Bare list entries have their own sequence, independent of explicit keys.
fn numbered(table: Option<&Lua>) -> io::Result<BTreeMap<usize, &Lua>> {
    let mut bare = 0;
    let mut out = BTreeMap::new();
    let Some(table) = table else { return Ok(out) };
    let Lua::Table(entries) = table else { return Err(invalid()) };
    for (key, value) in entries {
        let n = match key {
            None => { bare += 1; bare }
            Some(key) => index(key)?,
        };
        if n == 0 || out.insert(n, value).is_some() {
            return Err(invalid());
        }
    }
    Ok(out)
}

/// Refuse simultaneous saves from different accounts.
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

#[derive(Default, Debug)]
struct Journal {
    install: String,
    generation: String,
    roots: Vec<u64>,
    chunks: BTreeMap<usize, String>,
}

fn load() -> io::Result<Journal> {
    let Some(path) = newest_save("Harvest")? else {
        return Ok(Journal::default());
    };
    let archive = crate::items::gamedata::home_dir()?.join("harvest");
    read_chunks(&crate::savedvars::read(&path)?, &archive)
}

pub(crate) fn journal() -> io::Result<Vec<String>> {
    Ok(load()?.chunks.into_values().collect())
}

fn digest(data: &[u8], root: u64) -> u64 {
    data.iter()
        .fold(root, |n, &b| (n * 65599 + u64::from(b)) % 4_294_967_291)
}

fn chunk_number(path: &Path) -> io::Result<Option<usize>> {
    let Some(stem) = path.file_name().and_then(|s| s.to_str()).and_then(|s| s.strip_suffix(".txt")) else {
        return Ok(None);
    };
    if stem.is_empty() || !stem.bytes().all(|b| b.is_ascii_digit()) {
        return Ok(None);
    }
    let n: usize = stem.parse().map_err(|_| invalid())?;
    if stem != n.to_string() {
        return Err(io::Error::other(format!("ambiguous archive sequence {stem}")));
    }
    Ok(Some(n))
}

fn archive(dir: &Path) -> io::Result<BTreeMap<usize, PathBuf>> {
    let mut files = BTreeMap::new();
    for entry in fs::read_dir(dir)? {
        let path = entry?.path();
        if let Some(n) = chunk_number(&path)? {
            files.insert(n, path);
        }
    }
    Ok(files)
}

/// A numbered archive can start with one carried history. Every later chunk
/// belongs to the same installation and contains exactly one closed session.
#[derive(Default)]
struct Prefix {
    last: Option<usize>,
    install: Option<String>,
}

impl Prefix {
    fn check(&mut self, n: usize, text: &str) -> io::Result<()> {
        if self.last.map_or(n > 1, |last| last.checked_add(1) != Some(n)) || text.is_empty() {
            return Err(io::Error::other(format!("invalid journal prefix at chunk {n}")));
        }
        self.last = Some(n);
        if n == 0 {
            for (i, line) in text.lines().enumerate() {
                let session = line.split(' ').nth(1) == Some("session");
                if i > 0 && !session {
                    continue;
                }
                if !session || !line.split(' ').any(|w| w == "start=carried") {
                    return Err(invalid());
                }
                for id in line.split(' ').filter_map(|w| w.strip_prefix("install=")) {
                    self.identify(id)?;
                }
            }
            return Ok(());
        }
        let mut lines = text.split('\n');
        let head = lines.next().ok_or_else(invalid)?;
        let field = |prefix: &str| head.split(' ').find_map(|v| v.strip_prefix(prefix));
        if !head.starts_with("0 session ")
            || field("time=").and_then(|s| s.parse::<i64>().ok()).is_none()
            || !matches!(field("schema=").unwrap_or("1").parse::<u32>(), Ok(1..=records::VERSION))
            || lines.next_back().and_then(|l| l.split(' ').nth(1)) != Some("count")
            || lines.any(|l| matches!(l.split(' ').nth(1), Some("session" | "count")))
        {
            return Err(invalid());
        }
        self.identify(field("install=").ok_or_else(invalid)?)
    }

    fn identify(&mut self, id: &str) -> io::Result<()> {
        if id.is_empty() || id == "-" || self.install.get_or_insert_with(|| id.to_owned()) != id {
            return Err(invalid());
        }
        Ok(())
    }
}

struct Save<'a> {
    install: &'a str,
    generation: &'a str,
    seq: usize,
    root: u64,
    bytes: usize,
    roots: BTreeMap<usize, &'a Lua>,
    chunks: BTreeMap<usize, String>,
}

impl<'a> Save<'a> {
    fn parse(db: &'a Lua) -> io::Result<Self> {
        let install = installation(db)?;
        let seq = index(db.get("seq").ok_or_else(invalid)?)?;
        let manifest = db.get("manifest").ok_or_else(invalid)?;
        let Some(Lua::Text(generation)) = manifest.get("generation") else { return Err(invalid()) };
        if manifest.get("install") != db.get("install") || generation.is_empty()
            || manifest.get("cut").and_then(Lua::number) != Some(seq as f64)
        {
            return Err(invalid());
        }
        let bytes = index(manifest.get("bytes").ok_or_else(invalid)?)?;
        let roots = numbered(manifest.get("roots"))?;
        // After a drop, the roots start at the covered cut and run through the last chunk.
        let first = roots.keys().next().copied().unwrap_or(1);
        if roots.keys().copied().ne(first..=seq) || roots.values().any(|v| index(v).is_err()) {
            return Err(invalid());
        }
        let root = if seq == 0 { 1 } else {
            let root = index(manifest.get("root").ok_or_else(invalid)?)? as u64;
            if roots[&seq].number() != Some(root as f64) { return Err(invalid()) }
            root
        };
        let mut chunks = BTreeMap::new();
        let entries = db.get("chunks").ok_or_else(invalid)?;
        for (n, val) in numbered(Some(entries))? {
            if n > seq || !matches!(val, Lua::Text(_) | Lua::Bytes(_)) {
                return Err(invalid());
            }
            chunks.insert(n, val.text());
        }
        Ok(Self { install, generation, seq, root, bytes, roots, chunks })
    }
}

fn read_chunks(text: &str, archive_root: &Path) -> io::Result<Journal> {
    let db = crate::savedvars::global(text, "HarvestDB").ok_or_else(invalid)?;
    if matches!(&db, Lua::Table(t) if t.is_empty()) {
        return Ok(Journal::default());
    }
    let Save { install, generation, seq, bytes, roots, mut chunks, .. } = Save::parse(&db)?;
    let dir = archive_root.join(install);
    if dir.try_exists()? {
        for (n, path) in archive(&dir)? {
            let data = fs::read_to_string(path)?;
            if n > seq || chunks.get(&n).is_some_and(|v| v != &data) {
                return Err(io::Error::other(format!("archive conflict at chunk {n}")));
            }
            chunks.insert(n, data);
        }
    }
    let mut prefix = Prefix::default();
    prefix.identify(install)?;
    let (mut size, mut root) = (0, 1);
    let mut chain = vec![root];
    for (&n, text) in &chunks {
        prefix.check(n, text)?;
        if n == 0 {
            continue;
        }
        size += text.len();
        root = digest(
            format!("{n}:{}:{};", text.len(), digest(text.as_bytes(), 1)).as_bytes(),
            root,
        );
        chain.push(root);
        if roots.get(&n).is_some_and(|v| v.number() != Some(root as f64)) {
            return Err(io::Error::other(format!("Harvest digest mismatch at chunk {n}")));
        }
    }
    if chain.len() - 1 != seq || size != bytes {
        return Err(invalid());
    }
    Ok(Journal { install: install.into(), generation: generation.into(), roots: chain, chunks })
}

impl Journal {
    // A pack may select a shorter prefix only after the entire save has verified.
    fn select(&mut self, path: &Path) -> io::Result<()> {
        let (dir, last) = if path.is_dir() {
            (path.to_owned(), None)
        } else {
            let file = path.canonicalize()?;
            (file.parent().ok_or_else(invalid)?.to_owned(), Some(chunk_number(&file)?.ok_or_else(invalid)?))
        };
        let mut count = 0;
        for (n, file) in archive(&dir)? {
            if last.is_some_and(|end| n > end) {
                break;
            }
            if n > 0 {
                count += 1;
            }
            if n != count || self.chunks.get(&n) != Some(&fs::read_to_string(file)?) {
                return Err(io::Error::other(format!("archive conflict or gap at chunk {n}")));
            }
        }
        if count == 0 || last.is_some_and(|n| n != count) {
            return Err(io::Error::other("incomplete journal prefix"));
        }
        self.chunks.retain(|&n, _| n > 0 && n <= count);
        self.roots.truncate(count + 1);
        Ok(())
    }

    fn export(&self, mut out: impl Write) -> io::Result<()> {
        let mut hash = Sha256::new();
        for (n, text) in self.chunks.range(1..) {
            hash.update(format!("{n}:{}:", text.len()));
            hash.update(text);
        }
        let prefix = self.roots.last().map(|root| serde_json::json!({
            "install": self.install, "generation": self.generation, "seq": self.roots.len() - 1,
            "root": root, "sha256": format!("{:x}", hash.finalize()),
        }));
        serde_json::to_writer(&mut out, &prefix)?;
        writeln!(out)?;
        for (&seq, text) in &self.chunks {
            export_chunk(&mut out, Some(seq), text)?;
        }
        Ok(())
    }
}

// JSON Lines keeps the working set bounded by one decoded chunk.
fn export_chunk(out: &mut impl Write, seq: Option<usize>, text: &str) -> io::Result<()> {
    let rows = records(&[text]).map(Record::decoded).collect::<io::Result<Vec<_>>>()?;
    serde_json::to_writer(&mut *out, &(seq, rows))?;
    writeln!(out)
}

pub(crate) fn snapshot(args: &[String]) -> io::Result<()> {
    let mut out = io::BufWriter::new(io::stdout().lock());
    if args == ["-"] {
        // Offline input has no manifest. Only numbered chunks form a closed prefix.
        writeln!(out, "null")?;
        out.flush()?;
        let mut prefix = Prefix::default();
        for line in io::stdin().lock().lines() {
            let (seq, text): (Option<usize>, String) = serde_json::from_str(&line?)?;
            if let Some(n) = seq {
                prefix.check(n, &text)?;
            }
            export_chunk(&mut out, seq, &text)?;
            out.flush()?;
        }
        return Ok(());
    }
    let mut journal = load()?;
    match args {
        [] => (),
        [path] => journal.select(Path::new(path))?,
        _ => return Err(io::Error::other("expected a chunk directory, last chunk file or -")),
    }
    journal.export(&mut out)?;
    out.flush()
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
            let items = rec.quantities("items");
            if items.len() == 1 {
                let (&id, &count) = items.first_key_value().unwrap();
                lists
                    .handins
                    .insert(id, (count, rec.quantities("currencies")));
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
                let items = row.quantities("items");
                rows.insert(
                    id,
                    VendorOffer {
                        price: by.values().copied().max(),
                        prices: by.clone(),
                        at: rec.at,
                        stack: row.number("stack"),
                        stock: row.number("stock"),
                        items,
                        currencies: row.quantities("currencies"),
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
    use super::*;
    use serde_json::json;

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
    fn digest_matches_the_writer_across_pause_boundaries() -> mlua::Result<()> {
        let lua = mlua::Lua::new();
        lua.load(include_str!("../addon/Harvest/Model.lua")).exec()?;
        let run: mlua::Function = lua.load(r#"
            return function(text, root)
                local at = {}
                local d = Harvest.Model.Digest(text, root, function(n) at[#at+1] = n end)
                return d, at
            end
        "#).eval()?;
        for size in (0..40).chain(4088..4104).chain([8192, 8199, 12289]) {
            let bytes: Vec<_> = (0..size).map(|n| (n * 197) as u8).collect();
            for seed in [None, Some(1), Some(4294967290u64)] {
                let (got, at): (u64, Vec<usize>) = run.call((lua.create_string(&bytes)?, seed))?;
                assert_eq!(got, digest(&bytes, seed.unwrap_or(1)));
                let pauses: Vec<_> = (0..size).step_by(4096).map(|i| size.min(i+4096)).collect();
                assert_eq!(at, pauses);
            }
        }
        Ok(())
    }

    #[test]
    fn verified_chunks_reject_corrupt_evidence() -> Result<(), Box<dyn std::error::Error>> {
        let tmp = tempfile::tempdir()?;
        let dir = tmp.path().join("A");
        fs::create_dir(&dir)?;
        let first = "0 session time=10 install=A schema=31 start=login\n1 level 41\n2 count";
        let second = "0 session time=20 install=A schema=31 start=chunk\n3 level 42\n4 count";
        let lua = mlua::Lua::new();
        lua.load(include_str!("../addon/Harvest/Model.lua")).exec()?;
        let (one, two): (u64, u64) = lua.load(r#"
            local m, model = {bytes=0,roots={}}, Harvest.Model
            for n,text in ipairs({...}) do model.Commit(m, n, #text, model.Digest(text)) end
            return m.roots[1],m.root
        "#).call((first, second))?;
        let save = format!(r#"HarvestDB = {{
            ["install"]="A", ["seq"]=2, ["chunks"]={{ [2]={second:?} }},
            ["manifest"]={{ ["install"]="A", ["generation"]="G", ["cut"]=2, ["bytes"]={},
                           ["roots"]={{ {one},{two} }}, ["root"]={two} }},
        }}"#, first.len() + second.len());
        let read = |text: &str| read_chunks(text, tmp.path());
        let complete = save.replace("[2]=", &format!("{first:?},"));
        let original = read(&complete)?;
        assert_eq!(original.chunks[&1], first);
        let error = read(&complete.replace("level 41", "level 40")).unwrap_err();
        assert!(error.to_string().contains("digest mismatch"), "{error}");
        fs::write(dir.join("2.txt"), second)?;
        assert!(read(&save).is_err());
        fs::write(dir.join("1.txt"), first)?;
        assert_eq!(read(&save)?.chunks, original.chunks);
        for bad in [save.replace("[2]=", "[2.1]="), save.replace("[2]=", "[2]=1,[2]="),
                    save.replace(r#"["generation"]="G","#, ""), save.replace(&one.to_string(), "0")] {
            assert!(read(&bad).is_err(), "{bad}");
        }
        for (name, data) in [("0.txt", "0 session start=carried install=B"), ("3.txt", second), ("01.txt", first)] {
            fs::write(dir.join(name), data)?;
            assert!(read(&save).is_err());
            fs::remove_file(dir.join(name))?;
        }
        fs::write(dir.join("0.txt"), "0 session start=carried time=1")?;
        let mut journal = read(&save)?;
        assert_eq!(journal.chunks.len(), 3);
        let snap = tmp.path().join("snapshot");
        fs::create_dir(&snap)?;
        fs::write(snap.join("2.txt"), second)?;
        assert!(journal.select(&snap).is_err());
        fs::write(snap.join("1.txt"), first)?;
        fs::write(snap.join("2.txt"), first)?;
        assert!(journal.select(&snap).is_err());
        journal.select(&snap.join("1.txt"))?;
        let mut out = Vec::new();
        journal.export(&mut out)?;
        let hash = Sha256::digest(format!("1:{}:{first}", first.len()));
        let exported = serde_json::Deserializer::from_slice(&out).into_iter::<serde_json::Value>()
            .collect::<Result<Vec<_>, _>>()?;
        assert_eq!(json!(exported), json!([
            {"install":"A","generation":"G","seq":1,"root":one,"sha256":format!("{hash:x}")},
            [1, [
                {"dt":0,"kind":"session","time":10,"install":"A","schema":31,"start":"login","at":10},
                {"dt":1,"kind":"level","level":41,"at":11},
                {"dt":2,"kind":"count","at":12}
            ]]
        ]));
        fs::write(dir.join("1.txt"), second)?;
        assert!(read(&save).is_err());
        assert!(read(&complete).is_err());
        assert!(read("HarvestDB={}").unwrap().chunks.is_empty());
        Ok(())
    }

    #[test]
    fn retained_roots_authenticate_dropped_chunks() {
        let archive = tempfile::tempdir().unwrap();
        let dir = archive.path().join("test");
        fs::create_dir(&dir).unwrap();
        let chunk = "0 session install=test schema=33 time=100\n1 count";
        let size = chunk.len();
        let hash = digest(chunk.as_bytes(), 1);
        let mut root = 1;
        for n in 1..=3 {
            root = digest(format!("{n}:{size}:{hash};").as_bytes(), root);
            fs::write(dir.join(format!("{n}.txt")), chunk).unwrap();
        }
        let save = format!(r#"HarvestDB = {{
            ["install"]="test", ["seq"]=3, ["chunks"]={{}},
            ["manifest"]={{ ["install"]="test", ["generation"]="a", ["cut"]=3, ["bytes"]={},
                           ["roots"]={{ [3]={root} }}, ["root"]={root} }},
        }}"#, 3 * size);
        let read = |s: &str| read_chunks(s, archive.path());
        assert_eq!(read(&save).unwrap().chunks.into_values().collect::<Vec<_>>(), [chunk; 3]);
        assert!(read(&save.replace("[3]", "[1]=1,[3]")).is_err());
        fs::write(dir.join("1.txt"), chunk.replace("100", "101")).unwrap();
        let error = read(&save).unwrap_err();
        assert!(error.to_string().contains("digest mismatch at chunk 3"), "{error}");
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
    ["manifest"] = { ["install"] = "abc123", ["generation"] = "g1", ["cut"] = 7, ["bytes"] = 1234, ["root"] = 123, ["roots"] = { [7] = 123 } },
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

        for invalid in [lua.replace("chunks", "missing"), lua.replace("[7] =", "[8] ="),
            lua.replace("[7] = 123", "[7] = 124"), lua.replace("[7] = \"cut", "[8] = \"cut"),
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
        let through = index(db.get("seq").unwrap()).unwrap();
        let chunks = numbered(db.get("chunks")).unwrap();
        assert_eq!(first.map(|c| c.map(|c| c.new)), Ok((through > 0).then_some(chunks.len())));
        assert_eq!(second.map(|c| c.map(|c| c.new)), Ok((through > 0).then_some(0)));
        let dir = tmp.join(db.text_of("install"));
        for (n, chunk) in chunks {
            assert_eq!(std::fs::read_to_string(dir.join(format!("{n}.txt"))).unwrap(), chunk.text());
        }
        let _ = std::fs::remove_dir_all(&tmp);
    }
}
