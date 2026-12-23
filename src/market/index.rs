//! What a lookup needs of every kept scan, `api/market.db`: derived once from each source (a batch
//! of Market's scans, a Blizzard snapshot), read by item without reading the others.
//!
//! A row of `source` names a file and the size and time it was derived from. Every opening compares
//! them with the files and derives what is new or changed, so whoever keeps a scan and whoever asks
//! next run the same code. A file that is gone takes its listings along. What left a house between
//! two snapshots outlives them (`expire`), as the snapshots are kept for two days and it for thirty:
//! once they are gone it is only here.
//!
//! `Index` reads one state of the database for as long as it or a scan of it is held, whatever
//! `Writer`, the only one to change it, does meanwhile. A scan's key means nothing in another state.
//!
//! Listings and changes are pages: a run of items, each `item, length, record`, under the key
//! `scan << 32 | first item`, so one item's record is one page and a scan's pages are neighbours.

use std::{
    borrow::Cow,
    collections::{BTreeMap, BTreeSet, HashMap},
    fs, io,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard, OnceLock},
    time::{Duration, UNIX_EPOCH},
};

use rusqlite::{Connection, OptionalExtension, Transaction, TransactionBehavior, params};
use sha2::{Digest, Sha256};

use super::{
    RawRow, SnapRow, Snapshot, api_dir, band_num, batches, invalid, load_snap, read_batch, snap_id, snapshot_bands, snapshots,
    departures::{self, Change}, pack::{Bytes, put},
};

/// Raised when what is derived, or how it is written, changes. Everything is then derived again from
/// the files there are, which loses for good what outlived its snapshots: up to thirty days of
/// departures, counts of priced items and sightings.
const VERSION: i32 = 1;
const FILE: &str = "market.db";
const PAGE: usize = 3800;

const SCHEMA: &str = "
    DROP TABLE IF EXISTS source; DROP TABLE IF EXISTS scan;
    DROP TABLE IF EXISTS listing; DROP TABLE IF EXISTS change;
    CREATE TABLE source(name TEXT PRIMARY KEY, size INTEGER NOT NULL, modified INTEGER NOT NULL) WITHOUT ROWID;
    -- house: a game scan's faction, a snapshot's house ID. source: none once a snapshot's file is gone.
    -- items: every item listed, `item delta << 1 | in stacks`. previous, span, departed: a snapshot's
    -- predecessor, the longest time between them and the auctions that left.
    CREATE TABLE scan(
        key INTEGER PRIMARY KEY, source TEXT, id TEXT NOT NULL, house TEXT NOT NULL, taken INTEGER NOT NULL,
        bands TEXT NOT NULL, digest BLOB, versions INTEGER NOT NULL, priced INTEGER NOT NULL, items BLOB NOT NULL,
        error TEXT, previous INTEGER, span INTEGER, departed INTEGER NOT NULL);
    CREATE INDEX scan_source ON scan(source);
    CREATE INDEX scan_taken ON scan(house, taken);
    CREATE TABLE listing(key INTEGER PRIMARY KEY, body BLOB NOT NULL);
    CREATE TABLE change(key INTEGER PRIMARY KEY, body BLOB NOT NULL);";

fn sql(e: rusqlite::Error) -> io::Error {
    io::Error::other(format!("{FILE}: {e}"))
}

// --- Records and pages --------------------------------------------------------------------------

fn pages(records: impl IntoIterator<Item = (u32, Vec<u8>)>) -> Vec<(u32, Vec<u8>)> {
    let mut out: Vec<(u32, Vec<u8>)> = Vec::new();
    let mut last = 0;
    for (item, record) in records {
        if out.last().is_none_or(|(_, body)| body.len() + record.len() > PAGE) {
            out.push((item, Vec::new()));
            last = item;
        }
        let body = &mut out.last_mut().unwrap().1;
        put(body, u64::from(item - last));
        put(body, record.len() as u64);
        body.extend(record);
        last = item;
    }
    out
}

fn records<'a>(first: u32, body: &'a [u8], mut visit: impl FnMut(u32, &'a [u8]) -> io::Result<()>) -> io::Result<()> {
    let (mut item, mut rest) = (first, Bytes(body));
    while !rest.0.is_empty() {
        item += rest.number()? as u32;
        let n = rest.number()?;
        visit(item, rest.take(n)?)?;
    }
    Ok(())
}

// --- Listings -----------------------------------------------------------------------------------

/// Equal listings of an item: `count` of them, `units` each for `buyout` copper in all.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct Row {
    pub(crate) units: u64,
    pub(crate) buyout: u64,
    pub(crate) band: u8,
    pub(crate) count: u64,
    version: u32,
}

impl Row {
    pub(crate) fn priced(&self) -> bool {
        self.units > 0 && self.buyout > 0
    }
}

/// An item's listings in one scan, by units and buyout; those equal in both stay in the scan's order.
#[derive(Clone, Debug, Default)]
pub(crate) struct Listed {
    /// The item's place in the scan.
    pub(crate) rank: u32,
    /// Its bonus lists ("" for none) with their places, when the scan lists it under any.
    pub(crate) versions: Vec<(String, u32)>,
    pub(crate) rows: Vec<Row>,
}

impl Listed {
    /// Each version's place, bonus list and listings, or the item's under None when it has none.
    pub(crate) fn by_version(&self) -> Vec<(u32, Option<&str>, Cow<'_, [Row]>)> {
        if self.versions.is_empty() {
            return vec![(self.rank, None, Cow::Borrowed(&self.rows))];
        }
        let mut apart = vec![Vec::new(); self.versions.len()];
        for r in &self.rows {
            apart[r.version as usize].push(*r);
        }
        self.versions.iter().zip(apart).map(|((bonus, rank), rows)| (*rank, Some(bonus.as_str()), rows.into())).collect()
    }

    fn encode(&self, ranked: bool) -> Vec<u8> {
        let place = |rank: u32| if ranked { u64::from(rank) } else { 0 };
        let mut out = Vec::new();
        put(&mut out, place(self.rank));
        put(&mut out, self.versions.len() as u64);
        for (bonus, rank) in &self.versions {
            put(&mut out, bonus.len() as u64);
            out.extend(bonus.as_bytes());
            put(&mut out, place(*rank));
        }
        let mut units = 0;
        for r in &self.rows {
            put(&mut out, r.units - units);
            units = r.units;
            put(&mut out, r.buyout);
            put(&mut out, r.count);
            out.push(r.band);
            if !self.versions.is_empty() {
                put(&mut out, u64::from(r.version));
            }
        }
        out
    }

    fn decode(record: &[u8]) -> io::Result<Self> {
        let mut b = Bytes(record);
        let rank = b.number()? as u32;
        let versions = (0..b.number()?)
            .map(|_| {
                let n = b.number()?;
                let bonus = std::str::from_utf8(b.take(n)?).map_err(|e| invalid(format!("{FILE}: {e}")))?.to_owned();
                Ok((bonus, b.number()? as u32))
            })
            .collect::<io::Result<Vec<_>>>()?;
        let mut rows = Vec::with_capacity(b.0.len() / 6);
        let mut units = 0;
        while !b.0.is_empty() {
            units += b.number()?;
            let (buyout, count, band) = (b.number()?, b.number()?, b.take(1)?[0]);
            let version = if versions.is_empty() { 0 } else { b.number()? as u32 };
            rows.push(Row { units, buyout, band, count, version });
        }
        Ok(Listed { rank, versions, rows })
    }
}

/// A scan as its source tells it, item by item in the scan's order.
#[derive(Default)]
pub(super) struct Scanned {
    items: BTreeMap<u32, Listed>,
    versions: u32,
}

impl Scanned {
    pub(super) fn holds(&self, item: u32) -> bool {
        self.items.contains_key(&item)
    }

    /// One listing, under its bonus lists when its item is told apart by them.
    pub(super) fn add(&mut self, item: u32, (units, buyout, band): RawRow, bonus: Option<&str>) {
        let rank = self.items.len() as u32;
        let listed = self.items.entry(item).or_insert_with(|| Listed { rank, ..Default::default() });
        let version = bonus.map_or(0, |bonus| {
            listed.versions.iter().position(|(b, _)| b == bonus).unwrap_or_else(|| {
                listed.versions.push((bonus.to_owned(), self.versions));
                self.versions += 1;
                listed.versions.len() - 1
            })
        });
        listed.rows.push(Row { units, buyout, band, count: 1, version: version as u32 });
    }

    pub(super) fn of_snapshot(rows: &[SnapRow]) -> Self {
        let gear: std::collections::HashSet<u32> = rows.iter().filter(|r| !r.bonuses.is_empty()).map(|r| r.item).collect();
        let mut out = Scanned::default();
        for r in rows {
            let bonus = gear.contains(&r.item).then_some(r.bonuses.as_str());
            out.add(r.item, (r.units, r.units * r.each, band_num(&r.band)), bonus);
        }
        out
    }

    fn settle(&mut self) {
        for listed in self.items.values_mut() {
            listed.rows.sort_by_key(|r| (r.units, r.buyout));
            listed.rows.dedup_by(|r, kept| {
                let equal = Row { count: kept.count, ..*r } == *kept;
                if equal {
                    kept.count += r.count;
                }
                equal
            });
        }
    }
}

/// A scan's listings whole: its pages, and where each item's record is.
#[derive(Default)]
pub(crate) struct ScanData {
    bytes: Vec<u8>,
    items: Vec<(u32, std::ops::Range<usize>)>,
}

impl ScanData {
    fn new(pages: impl IntoIterator<Item = io::Result<(u32, Vec<u8>)>>) -> io::Result<Self> {
        let mut data = ScanData::default();
        for page in pages {
            let (first, body) = page?;
            let base = data.bytes.len();
            records(first, &body, |item, record| {
                let at = base + (record.as_ptr() as usize - body.as_ptr() as usize);
                data.items.push((item, at..at + record.len()));
                Ok(())
            })?;
            data.bytes.extend(&body);
        }
        Ok(data)
    }

    fn item(&self, item: u32) -> io::Result<Listed> {
        match self.items.binary_search_by_key(&item, |(id, _)| *id) {
            Ok(i) => Listed::decode(&self.bytes[self.items[i].1.clone()]),
            Err(_) => Ok(Listed::default()),
        }
    }

    /// Each item listed, by ID.
    pub(crate) fn iter(&self) -> impl Iterator<Item = io::Result<(u32, Listed)>> + '_ {
        self.items.iter().map(|(id, at)| Ok((*id, Listed::decode(&self.bytes[at.clone()])?)))
    }
}

/// One observation of a house: a Market scan or a Blizzard snapshot. `bands` maps a band
/// (number - 1) to the least time its auctions still had when seen.
pub(crate) struct ScanView {
    pub(crate) id: String,
    pub(crate) house: String,
    pub(crate) taken: i64,
    pub(crate) bands: BTreeMap<i64, i64>,
    /// Whether it tells any item's versions apart.
    pub(crate) versions: bool,
    pub(super) source: PathBuf,
    digest: Option<Vec<u8>>,
    error: Option<String>,
    key: i64,
    index: Option<Arc<Index>>,
    whole: OnceLock<ScanData>,
}

impl ScanView {
    fn readable(&self) -> io::Result<()> {
        self.error.as_ref().map_or(Ok(()), |e| Err(invalid(e.clone())))
    }

    /// Whether it is one of Blizzard's snapshots.
    pub(crate) fn snapshot(&self) -> bool {
        self.source.starts_with("api")
    }

    fn index(&self) -> &Index {
        self.index.as_ref().expect("a scan is read from its index")
    }

    /// Every listing. Asked first, it also answers `item`.
    pub(crate) fn whole(&self) -> io::Result<&ScanData> {
        self.readable()?;
        if self.whole.get().is_none() {
            let _ = self.whole.set(ScanData::new(self.index().pages("listing", self.key)?.into_iter().map(Ok))?);
        }
        Ok(self.whole.get().unwrap())
    }

    /// One item's listings; none when the scan has none.
    pub(crate) fn item(&self, item: u32) -> io::Result<Listed> {
        self.readable()?;
        match self.whole.get() {
            Some(data) => data.item(item),
            None => self.index().record("listing", self.key, item)?.map_or_else(|| Ok(Listed::default()), |r| Listed::decode(&r)),
        }
    }

    /// The items listed in stacks.
    pub(crate) fn stacked(&self) -> io::Result<Vec<u32>> {
        self.readable()?;
        let items = self.index().items(self.key)?;
        Ok(items.into_iter().filter_map(|(item, stacks)| stacks.then_some(item)).collect())
    }

    /// Two copies of one scan, which agree unless their headers or listings differ.
    pub(super) fn agrees(&self, other: &ScanView) -> io::Result<bool> {
        if self.taken != other.taken || !self.house.eq_ignore_ascii_case(&other.house) {
            return Ok(false);
        }
        self.readable()?;
        other.readable()?;
        Ok(self.bands == other.bands && self.digest == other.digest)
    }

    #[cfg(test)]
    pub(crate) fn made(house: &str, taken: i64, bands: BTreeMap<i64, i64>, listings: &[(u32, RawRow)]) -> ScanView {
        let mut scanned = Scanned::default();
        for &(item, row) in listings {
            scanned.add(item, row, None);
        }
        scanned.settle();
        let body = pages(scanned.items.iter().map(|(&id, l)| (id, l.encode(true))));
        ScanView {
            id: format!("{house}@{taken}"),
            house: house.into(),
            taken,
            bands,
            versions: false,
            source: PathBuf::new(),
            digest: None,
            error: None,
            key: 0,
            index: None,
            whole: OnceLock::from(ScanData::new(body.into_iter().map(Ok)).unwrap()),
        }
    }
}

// --- What left between two snapshots ------------------------------------------------------------

/// A snapshot and its predecessor: when each was taken and the longest time between them.
pub(crate) struct Pair {
    pub(crate) taken: i64,
    pub(crate) previous: i64,
    pub(crate) span: Option<i64>,
    /// The auctions that left or were partly bought.
    pub(crate) departed: u64,
    /// The items the later one lists with a price.
    pub(crate) priced: u64,
    key: i64,
}

// --- The database -------------------------------------------------------------------------------

struct Source {
    name: String,
    path: PathBuf,
    size: i64,
    modified: i64,
    snapshot: Option<(u32, i64)>,
}

/// Every file scans are kept in: the batches, then each house's snapshots, oldest first.
fn sources(base: &Path) -> io::Result<Vec<Source>> {
    let mut out = Vec::new();
    let mut add = |folder: &str, files: Vec<(i64, fs::DirEntry)>, house: Option<u32>| -> io::Result<()> {
        for (n, entry) in files {
            let meta = entry.metadata()?;
            let modified = meta.modified()?.duration_since(UNIX_EPOCH).map_err(io::Error::other)?.as_nanos() as i64;
            out.push(Source {
                name: format!("{folder}/{}", entry.file_name().to_string_lossy()),
                path: entry.path(),
                size: meta.len() as i64,
                modified,
                snapshot: house.map(|h| (h, n)),
            });
        }
        Ok(())
    };
    add("market", batches(base)?, None)?;
    let mut houses = BTreeSet::new();
    match fs::read_dir(api_dir(base).join("snap")) {
        Ok(entries) => {
            for entry in entries {
                houses.extend(entry?.file_name().to_str().and_then(|n| n.parse::<u32>().ok()));
            }
        }
        Err(e) if e.kind() == io::ErrorKind::NotFound => {}
        Err(e) => return Err(e),
    }
    for house in houses {
        add(&format!("api/snap/{house}"), snapshots(base, house)?, Some(house))?;
    }
    Ok(out)
}

/// Pruned by another process since the files were listed: the next opening sees it gone.
fn unless_gone<T>(read: io::Result<T>) -> io::Result<Option<T>> {
    match read {
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(None),
        read => read.map(Some),
    }
}

/// The snapshot of the same house before a snapshot.
fn predecessor(files: &[Source], i: usize) -> Option<&Source> {
    let before = files.get(i.checked_sub(1)?)?;
    (before.snapshot?.0 == files[i].snapshot?.0).then_some(before)
}

/// The scans of a file; `last` is the snapshot read before it, which the next one follows.
fn read_source(files: &[Source], i: usize, last: &mut Option<(usize, Snapshot)>) -> io::Result<Vec<Kept>> {
    let file = &files[i];
    let Some((house, first)) = file.snapshot else { return read_batch(&file.path) };
    let b = load_snap(&file.path)?;
    let a = match (predecessor(files, i), last.take()) {
        (Some(_), Some((n, a))) if n + 1 == i => Some(a),
        (Some(before), _) => unless_gone(load_snap(&before.path))?,
        (None, _) => None,
    };
    let change = a.and_then(|a| {
        let (_, previous) = files[i - 1].snapshot?;
        let span = (a.before > 0).then(|| first - a.before);
        Some(departures::between(previous, a.rows.as_ref().ok()?, b.rows.as_ref().ok()?, span, a.commodities.as_ref()))
    });
    let kept = Kept {
        id: snap_id(house, first),
        house: house.to_string(),
        taken: first,
        bands: snapshot_bands(first, b.before).into(),
        scanned: b.rows.as_ref().map(|rows| Scanned::of_snapshot(rows)).map_err(Clone::clone),
        change,
    };
    *last = Some((i, b));
    Ok(vec![kept])
}

/// A scan as it goes into the database; `scanned` says why when its listings cannot be read.
pub(super) struct Kept {
    pub(super) id: String,
    pub(super) house: String,
    pub(super) taken: i64,
    pub(super) bands: BTreeMap<i64, i64>,
    pub(super) scanned: Result<Scanned, String>,
    pub(super) change: Option<departures::Changes>,
}

fn connect(base: &Path) -> io::Result<Connection> {
    let db = Connection::open(api_dir(base).join(FILE)).map_err(sql)?;
    db.busy_timeout(Duration::from_secs(20)).map_err(sql)?;
    Ok(db)
}

fn version(db: &Connection) -> io::Result<i32> {
    db.query_row("PRAGMA user_version", [], |r| r.get(0)).map_err(sql)
}

/// The names of the files that changed since they were derived, are new or are gone.
fn stale(db: &Connection, files: &[Source]) -> io::Result<BTreeSet<String>> {
    let mut read = db.prepare("SELECT name, size, modified FROM source").map_err(sql)?;
    let mut kept: HashMap<String, (i64, i64)> = read
        .query_map([], |r| Ok((r.get(0)?, (r.get(1)?, r.get(2)?))))
        .and_then(Iterator::collect)
        .map_err(sql)?;
    let mut out: BTreeSet<String> = files
        .iter()
        .filter(|f| kept.remove(&f.name) != Some((f.size, f.modified)))
        .map(|f| f.name.clone())
        .collect();
    out.extend(kept.into_keys());
    Ok(out)
}

/// The one process changing the database; those waiting for the lock find it done.
struct Writer {
    db: Connection,
    _lock: fs::File,
}

impl Writer {
    /// The database brought up to the files there are.
    fn open(base: &Path) -> io::Result<Writer> {
        let _lock = wow_companion_settings::lock_file(&api_dir(base).join("market.lock"))?;
        let mut writer = Writer { db: connect(base)?, _lock };
        writer.db.execute_batch("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;").map_err(sql)?;
        if version(&writer.db)? != VERSION {
            let tx = writer.write()?;
            tx.execute_batch(SCHEMA).map_err(sql)?;
            tx.pragma_update(None, "user_version", VERSION).map_err(sql)?;
            tx.commit().map_err(sql)?;
        }
        writer.derive(&sources(base)?)?;
        Ok(writer)
    }

    fn write(&mut self) -> io::Result<Transaction<'_>> {
        self.db.transaction_with_behavior(TransactionBehavior::Immediate).map_err(sql)
    }

    fn derive(&mut self, files: &[Source]) -> io::Result<()> {
        let stale = stale(&self.db, files)?;
        let present: BTreeSet<&str> = files.iter().map(|f| f.name.as_str()).collect();
        for name in stale.iter().filter(|n| !present.contains(n.as_str())) {
            let tx = self.write()?;
            drop_source(&tx, name, true)?;
            tx.commit().map_err(sql)?;
        }
        // What left before a snapshot was derived from its predecessor too.
        let work: Vec<usize> = (0..files.len())
            .filter(|&i| stale.contains(&files[i].name) || predecessor(files, i).is_some_and(|a| stale.contains(&a.name)))
            .collect();
        let readers = std::thread::available_parallelism()?.get().div_ceil(4);
        std::thread::scope(|scope| {
            let (send, read) = std::sync::mpsc::sync_channel(readers);
            for run in work.chunks(work.len().div_ceil(readers).max(1)) {
                let send = send.clone();
                scope.spawn(move || {
                    let mut last = None;
                    for &i in run {
                        if send.send((i, read_source(files, i, &mut last))).is_err() {
                            break;
                        }
                    }
                });
            }
            drop(send);
            for (i, scans) in read {
                if let Some(scans) = unless_gone(scans)? {
                    self.keep(&files[i], scans)?;
                }
            }
            Ok(())
        })
    }

    fn keep(&mut self, file: &Source, scans: Vec<Kept>) -> io::Result<()> {
        let tx = self.write()?;
        drop_source(&tx, &file.name, false)?;
        for scan in scans {
            keep_scan(&tx, file, scan)?;
        }
        tx.execute("INSERT INTO source VALUES(?, ?, ?)", params![file.name, file.size, file.modified]).map_err(sql)?;
        tx.commit().map_err(sql)
    }
}

/// Bring the index up to the files there are, and forget what left before `cutoff`.
pub(crate) fn expire(base: &Path, cutoff: i64) -> io::Result<()> {
    let mut writer = Writer::open(base)?;
    let tx = writer.write()?;
    for key in keys(&tx, "source IS NULL AND taken < ?", cutoff)? {
        drop_scan(&tx, key)?;
    }
    tx.commit().map_err(sql)
}

/// One state of the database: a read transaction, open as long as this is.
pub(crate) struct Index {
    db: Mutex<Connection>,
}

impl Index {
    /// The index of what is kept now.
    pub(crate) fn open(base: &Path) -> io::Result<Arc<Index>> {
        fs::create_dir_all(api_dir(base))?;
        let mut db = Self::begin(base)?;
        if version(&db)? != VERSION || !stale(&db, &sources(base)?)?.is_empty() {
            drop(db);
            let _writer = Writer::open(base)?;
            db = Self::begin(base)?;
        }
        Ok(Arc::new(Index { db: Mutex::new(db) }))
    }

    /// `BEGIN` alone chooses no state, the first read does.
    fn begin(base: &Path) -> io::Result<Connection> {
        let db = connect(base)?;
        db.execute_batch("BEGIN; SELECT count(*) FROM sqlite_schema;").map_err(sql)?;
        Ok(db)
    }

    fn db(&self) -> MutexGuard<'_, Connection> {
        self.db.lock().unwrap()
    }

    /// Every scan whose file is kept, a snapshot under its house's ID.
    pub(crate) fn scans(self: &Arc<Self>) -> io::Result<Vec<ScanView>> {
        let db = self.db();
        let mut read = db
            .prepare("SELECT key, source, id, house, taken, bands, digest, versions, error FROM scan WHERE source IS NOT NULL")
            .map_err(sql)?;
        let rows = read
            .query_map([], |r| {
                Ok(ScanView {
                    key: r.get(0)?,
                    source: r.get::<_, String>(1)?.into(),
                    id: r.get(2)?,
                    house: r.get(3)?,
                    taken: r.get(4)?,
                    bands: serde_json::from_str(r.get_ref(5)?.as_str()?).unwrap_or_default(),
                    digest: r.get(6)?,
                    versions: r.get(7)?,
                    error: r.get(8)?,
                    index: Some(self.clone()),
                    whole: OnceLock::new(),
                })
            })
            .and_then(Iterator::collect)
            .map_err(sql)?;
        Ok(rows)
    }

    fn pages(&self, table: &str, scan: i64) -> io::Result<Vec<(u32, Vec<u8>)>> {
        self.db()
            .prepare_cached(&format!("SELECT key, body FROM {table} WHERE key BETWEEN ? AND ? ORDER BY key"))
            .and_then(|mut read| {
                read.query_map([scan << 32, scan << 32 | 0xffff_ffff], |r| Ok((r.get::<_, i64>(0)? as u32, r.get(1)?)))?.collect()
            })
            .map_err(sql)
    }

    fn record(&self, table: &str, scan: i64, item: u32) -> io::Result<Option<Vec<u8>>> {
        let page: Option<(i64, Vec<u8>)> = self
            .db()
            .prepare_cached(&format!("SELECT key, body FROM {table} WHERE key BETWEEN ? AND ? ORDER BY key DESC LIMIT 1"))
            .and_then(|mut read| read.query_row([scan << 32, scan << 32 | i64::from(item)], |r| Ok((r.get(0)?, r.get(1)?))).optional())
            .map_err(sql)?;
        let mut found = None;
        if let Some((key, body)) = page {
            records(key as u32, &body, |id, record| {
                if id == item {
                    found = Some(record.to_vec());
                }
                Ok(())
            })?;
        }
        Ok(found)
    }

    fn items(&self, scan: i64) -> io::Result<Vec<(u32, bool)>> {
        let blob: Vec<u8> = self
            .db()
            .prepare_cached("SELECT items FROM scan WHERE key = ?")
            .and_then(|mut read| read.query_row([scan], |r| r.get(0)))
            .map_err(sql)?;
        unpack_items(&blob)
    }

    /// When each item was last listed in a house, by a game scan of the faction's or a snapshot.
    pub(crate) fn sightings(&self, faction: &str, house: u32) -> io::Result<BTreeMap<u32, i64>> {
        let db = self.db();
        let mut read = db.prepare("SELECT taken, items FROM scan WHERE house IN (?, ?)").map_err(sql)?;
        let mut rows = read.query(params![faction, house.to_string()]).map_err(sql)?;
        let mut seen: HashMap<u32, i64> = HashMap::new();
        while let Some(row) = rows.next().map_err(sql)? {
            let taken: i64 = row.get(0).map_err(sql)?;
            for (item, _) in unpack_items(row.get_ref(1).map_err(sql)?.as_blob().map_err(io::Error::other)?)? {
                let last = seen.entry(item).or_default();
                *last = taken.max(*last);
            }
        }
        Ok(seen.into_iter().collect())
    }

    /// A house's snapshot pairs whose later one was taken from `since` to `until`, oldest first.
    pub(crate) fn pairs(&self, house: u32, since: i64, until: i64) -> io::Result<Vec<Pair>> {
        self.db()
            .prepare_cached(
                "SELECT key, taken, previous, span, departed, priced FROM scan
                 WHERE house = ? AND taken BETWEEN ? AND ? AND previous IS NOT NULL ORDER BY taken",
            )
            .and_then(|mut read| {
                read.query_map(params![house.to_string(), since, until], |r| {
                    Ok(Pair {
                        key: r.get(0)?,
                        taken: r.get(1)?,
                        previous: r.get(2)?,
                        span: r.get(3)?,
                        departed: r.get(4)?,
                        priced: r.get(5)?,
                    })
                })?
                .collect()
            })
            .map_err(sql)
    }

    /// What a pair tells of the items asked for, or of every item.
    pub(crate) fn changes(&self, pair: &Pair, items: Option<&BTreeSet<u32>>, mut visit: impl FnMut(u32, Change) -> io::Result<()>) -> io::Result<()> {
        let Some(items) = items else {
            for (first, body) in self.pages("change", pair.key)? {
                records(first, &body, |item, record| visit(item, Change::decode(record)?))?;
            }
            return Ok(());
        };
        for &item in items {
            if let Some(record) = self.record("change", pair.key, item)? {
                visit(item, Change::decode(&record)?)?;
            }
        }
        Ok(())
    }
}

fn unpack_items(blob: &[u8]) -> io::Result<Vec<(u32, bool)>> {
    let (mut bytes, mut item, mut out) = (Bytes(blob), 0, Vec::with_capacity(blob.len()));
    while !bytes.0.is_empty() {
        let n = bytes.number()?;
        item += (n >> 1) as u32;
        out.push((item, n & 1 == 1));
    }
    Ok(out)
}

fn keys(tx: &Transaction, filter: &str, value: impl rusqlite::ToSql) -> io::Result<Vec<i64>> {
    tx.prepare(&format!("SELECT key FROM scan WHERE {filter}"))
        .and_then(|mut read| read.query_map([value], |r| r.get(0))?.collect())
        .map_err(sql)
}

fn drop_pages(tx: &Transaction, table: &str, scan: i64) -> io::Result<()> {
    tx.execute(&format!("DELETE FROM {table} WHERE key BETWEEN ? AND ?"), [scan << 32, scan << 32 | 0xffff_ffff]).map_err(sql)?;
    Ok(())
}

fn drop_scan(tx: &Transaction, key: i64) -> io::Result<()> {
    drop_pages(tx, "listing", key)?;
    drop_pages(tx, "change", key)?;
    tx.execute("DELETE FROM scan WHERE key = ?", [key]).map_err(sql)?;
    Ok(())
}

/// A file's scans leave with it. What left the house before a snapshot stays when its file is `gone`.
fn drop_source(tx: &Transaction, name: &str, gone: bool) -> io::Result<()> {
    for key in keys(tx, "source = ?", name)? {
        let outlives = gone
            && tx.execute("UPDATE scan SET source = NULL WHERE key = ? AND previous IS NOT NULL", [key]).map_err(sql)? > 0;
        if outlives {
            drop_pages(tx, "listing", key)?;
        } else {
            drop_scan(tx, key)?;
        }
    }
    tx.execute("DELETE FROM source WHERE name = ?", [name]).map_err(sql)?;
    Ok(())
}

fn keep_scan(tx: &Transaction, file: &Source, scan: Kept) -> io::Result<()> {
    let key: i64 = tx.query_row("SELECT coalesce(max(key), 0) + 1 FROM scan", [], |r| r.get(0)).map_err(sql)?;
    let (mut scanned, error) = match scan.scanned {
        Ok(scanned) => (scanned, None),
        Err(e) => (Scanned::default(), Some(e)),
    };
    scanned.settle();
    let mut digest = Sha256::new();
    let (mut items, mut last, mut priced) = (Vec::new(), 0, 0);
    for (&item, listed) in &scanned.items {
        digest.update(item.to_le_bytes());
        digest.update(listed.encode(false));
        priced += i64::from(listed.rows.iter().any(Row::priced));
        // Rows are by units: the last has the most.
        if let Some(most) = listed.rows.last().map(|r| r.units).filter(|&n| n > 0) {
            put(&mut items, u64::from(item - last) << 1 | u64::from(most > 1));
            last = item;
        }
    }
    let bands = serde_json::to_string(&scan.bands)?;
    let (previous, span, departed) = scan.change.as_ref().map_or((None, None, 0), |c| (Some(c.previous), c.span, c.departed));
    tx.execute(
        "INSERT INTO scan VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        params![key, file.name, scan.id, scan.house, scan.taken, bands, digest.finalize().to_vec(), scanned.versions > 0,
            priced, items, error, previous, span, departed],
    )
    .map_err(sql)?;
    let insert = |table: &str, pages: Vec<(u32, Vec<u8>)>| -> io::Result<()> {
        let mut into = tx.prepare_cached(&format!("INSERT INTO {table} VALUES(?, ?)")).map_err(sql)?;
        for (first, body) in pages {
            into.execute(params![key << 32 | i64::from(first), body]).map_err(sql)?;
        }
        Ok(())
    };
    insert("listing", pages(scanned.items.iter().map(|(&item, l)| (item, l.encode(true)))))?;
    if let Some(change) = scan.change {
        insert("change", pages(change.items.iter().map(|(&item, c)| (item, c.encode()))))?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::market::keep_snap;

    fn row(id: u64, item: u32, units: u64, each: u64) -> SnapRow {
        SnapRow { id, item, bonuses: String::new(), units, each, band: "LONG".into() }
    }

    #[test]
    fn an_item_reads_the_same_alone_and_among_every_item() {
        let tmp = std::env::temp_dir().join(format!("wc-index-pages-{}", std::process::id()));
        let rows: Vec<SnapRow> = (0..20_000).map(|id| row(id, 1 + (id * 7919 % 5000) as u32 * 3, 1 + id % 20, id * id % 90_000)).collect();
        keep_snap(&tmp, 114, 1000, 0, &BTreeSet::new(), &rows).unwrap();
        let scans = Index::open(&tmp).unwrap().scans().unwrap();
        let again = Index::open(&tmp).unwrap().scans().unwrap();
        let mut told: BTreeMap<u32, Vec<(u64, u64)>> = BTreeMap::new();
        for r in &rows {
            told.entry(r.item).or_default().push((r.units, r.units * r.each));
        }
        for entry in again[0].whole().unwrap().iter() {
            let (item, listed) = entry.unwrap();
            let mut told = told.remove(&item).unwrap();
            told.sort_unstable();
            let read: Vec<_> = listed.rows.iter().flat_map(|r| std::iter::repeat_n((r.units, r.buyout), r.count as usize)).collect();
            assert_eq!(read, told);
            assert_eq!(scans[0].item(item).unwrap().rows, listed.rows);
            assert!(scans[0].item(item + 1).unwrap().rows.is_empty());
        }
        assert!(told.is_empty());
        drop((scans, again));
        fs::remove_dir_all(tmp).unwrap();
    }

    #[test]
    fn what_is_held_reads_the_same_while_the_index_changes() {
        let tmp = std::env::temp_dir().join(format!("wc-index-held-{}", std::process::id()));
        let keep = |first: i64, units: u64| keep_snap(&tmp, 114, first, first - 60, &BTreeSet::new(), &[row(1, 7, units, 5)]).unwrap();
        keep(1000, 90);
        keep(2000, 50);
        // The first opening derives, the second finds it done.
        for _ in 0..2 {
            let index = Index::open(&tmp).unwrap();
            let mut scans = index.scans().unwrap();
            scans.sort_by_key(|s| s.taken);
            // Both files go, and a new scan takes the key of a dropped one.
            for first in [1000, 2000] {
                fs::remove_file(tmp.join(format!("api/snap/114/{first}.tsv.gz"))).unwrap();
            }
            expire(&tmp, i64::MAX).unwrap();
            keep(3000, 10);
            let later = Index::open(&tmp).unwrap().scans().unwrap();
            assert_eq!(later.iter().map(|s| (s.taken, s.item(7).unwrap().rows[0].units)).collect::<Vec<_>>(), [(3000, 10)]);
            assert!(scans.iter().any(|s| s.key == later[0].key));

            assert_eq!(scans.iter().map(|s| s.taken).collect::<Vec<_>>(), [1000, 2000]);
            for (scan, units) in scans.iter().zip([90, 50]) {
                assert_eq!(scan.item(7).unwrap().rows[0].units, units);
                assert_eq!(scan.stacked().unwrap(), [7]);
                assert_eq!(scan.whole().unwrap().item(7).unwrap().rows[0].units, units);
            }
            let pairs = index.pairs(114, 0, i64::MAX).unwrap();
            let mut left = 0;
            index.changes(&pairs[0], None, |_, change| {
                left += change.left[0].units;
                Ok(())
            }).unwrap();
            assert_eq!((pairs.len(), left), (1, 40));

            fs::remove_file(tmp.join("api/snap/114/3000.tsv.gz")).unwrap();
            keep(1000, 90);
            keep(2000, 50);
            Index::open(&tmp).unwrap();
        }
        fs::remove_dir_all(tmp).unwrap();
    }

    #[test]
    fn a_changed_file_is_derived_again_and_a_gone_one_leaves() {
        let tmp = std::env::temp_dir().join(format!("wc-index-sources-{}", std::process::id()));
        let keep = |first: i64, units: u64| keep_snap(&tmp, 114, first, first - 60, &BTreeSet::new(), &[row(1, 7, units, 5)]).unwrap();
        let read = || {
            let index = Index::open(&tmp).unwrap();
            let mut scans: Vec<_> = index.scans().unwrap().iter().map(|s| (s.taken, s.item(7).unwrap().rows[0].units)).collect();
            scans.sort_unstable();
            let mut filled = Vec::new();
            for pair in index.pairs(114, 0, i64::MAX).unwrap() {
                index.changes(&pair, None, |_, change| {
                    filled.push((pair.taken, change.left.iter().map(|l| l.units).sum::<u64>()));
                    Ok(())
                }).unwrap();
            }
            (scans, filled, index.sightings("Horde", 114).unwrap()[&7])
        };
        keep(1000, 90);
        keep(2000, 50);
        keep(3000, 40);
        assert_eq!(read(), (vec![(1000, 90), (2000, 50), (3000, 40)], vec![(2000, 40), (3000, 10)], 3000));
        // The next snapshot's changes are told from this one too.
        keep(2000, 60000);
        assert_eq!(read(), (vec![(1000, 90), (2000, 60000), (3000, 40)], vec![(2000, 0), (3000, 59960)], 3000));
        fs::remove_file(tmp.join("api/snap/114/1000.tsv.gz")).unwrap();
        fs::remove_file(tmp.join("api/snap/114/3000.tsv.gz")).unwrap();
        assert_eq!(read(), (vec![(2000, 60000)], vec![(2000, 0), (3000, 59960)], 3000));
        // Another version's index is made again from the files there are.
        Connection::open(tmp.join("api").join(FILE)).unwrap().pragma_update(None, "user_version", VERSION + 1).unwrap();
        assert_eq!(read(), (vec![(2000, 60000)], vec![], 2000));
        fs::remove_dir_all(tmp).unwrap();
    }
}
