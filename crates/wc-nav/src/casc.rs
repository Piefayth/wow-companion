//! Local WoW CASC storage reader (read-only), ported from `tools/nav/casc.py`.
//!
//! Reads `.build.info` beside the game's folders (product `wowf`, Forever), the build config,
//! the sixteen local index files (`Data/data/*.idx`), the encoding file, and the root file.
//! Caches the parsed encoding + root tables in `%LOCALAPPDATA%\wow-companion\nav\casc-all-roots-<build_key>.bin`.
use anyhow::{Context, Result, bail, ensure};
use flate2::read::ZlibDecoder;
use md5::{Digest as Md5Digest, Md5};
use sha2::Sha256;
use std::cell::RefCell;
use std::collections::{BTreeMap, HashMap};
use std::fs::File;
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};

use crate::env;

pub const PRODUCT: &str = "wowf";
pub const ENUS: u32 = 0x2;

#[derive(Clone, Copy, Debug)]
struct IndexPlace {
    archive: u32,
    offset: u64,
    size: u32,
}

#[derive(Clone, Copy, Debug)]
struct IndexEntry {
    key: [u8; 9],
    place: IndexPlace,
}

#[derive(Clone, Copy, Debug)]
struct EncodingEntry {
    ckey: [u8; 16],
    ekey: [u8; 16],
}

#[derive(Clone, Copy, Debug)]
struct RootEntry {
    fdid: i64,
    ckey: [u8; 16],
}

thread_local! {
    /// Per-thread open archive file handles, keyed by `(data_dir_string, archive_index)`.
    static ARCHIVE_FILES: RefCell<HashMap<(PathBuf, u32), File>> = RefCell::new(HashMap::new());
}

/// Decompress a BLTE container's content.
pub fn blte(data: &[u8]) -> Result<Vec<u8>> {
    ensure!(data.len() >= 8 && &data[..4] == b"BLTE", "not BLTE");
    let header = u32::from_be_bytes(data[4..8].try_into().unwrap()) as usize;
    if header == 0 {
        return blte_block(&data[8..], None);
    }
    ensure!(data.len() >= 12, "truncated BLTE header");
    let count = u32::from_be_bytes([0, data[9], data[10], data[11]]) as usize;
    let mut out = Vec::new();
    let mut at = header;
    let mut table = 12usize;
    for _ in 0..count {
        ensure!(table + 8 <= data.len(), "truncated BLTE chunk table");
        let comp = u32::from_be_bytes(data[table..table + 4].try_into().unwrap()) as usize;
        let size = u32::from_be_bytes(data[table + 4..table + 8].try_into().unwrap()) as usize;
        table += 24;
        ensure!(at + comp <= data.len(), "truncated BLTE chunk data");
        let chunk = blte_block(&data[at..at + comp], Some(size))?;
        out.extend_from_slice(&chunk);
        at += comp;
    }
    Ok(out)
}

fn blte_block(b: &[u8], size: Option<usize>) -> Result<Vec<u8>> {
    ensure!(!b.is_empty(), "empty BLTE block");
    match b[0] {
        b'N' => Ok(b[1..].to_vec()),
        b'Z' => {
            let mut dec = ZlibDecoder::new(&b[1..]);
            let mut out = Vec::with_capacity(size.unwrap_or(0));
            dec.read_to_end(&mut out).context("BLTE zlib decompress")?;
            Ok(out)
        }
        b'F' => blte(&b[1..]),
        b'E' => Ok(vec![0u8; size.unwrap_or(0)]),
        mode => bail!("BLTE block mode 0x{mode:02x}"),
    }
}

pub struct Storage {
    pub data_dir: PathBuf,
    pub version: String,
    pub build_key: String,
    pub input_key: [u8; 32],
    index: Vec<IndexEntry>,
    encoding: Vec<EncodingEntry>,
    roots: Vec<RootEntry>,
}

impl Storage {
    pub fn open(root: Option<&Path>) -> Result<Self> {
        let root_buf = match root {
            Some(p) => p.to_path_buf(),
            None => env::game_root_dir()?,
        };
        let data_dir = root_buf.join("Data");
        let build_info_path = root_buf.join(".build.info");
        let build_info = std::fs::read_to_string(&build_info_path)
            .with_context(|| format!("read {}", build_info_path.display()))?;
        let mut lines = build_info.lines();
        let header_line = lines.next().context("empty .build.info")?;
        let cols: Vec<&str> = header_line
            .split('|')
            .map(|c| c.split('!').next().unwrap_or(""))
            .collect();
        let prod_col = cols.iter().position(|&c| c == "Product").context("Product column")?;
        let ver_col = cols.iter().position(|&c| c == "Version").context("Version column")?;
        let key_col = cols.iter().position(|&c| c == "Build Key").context("Build Key column")?;

        let (version, build_key) = lines
            .find_map(|line| {
                let vals: Vec<&str> = line.split('|').collect();
                if vals.get(prod_col).copied() == Some(PRODUCT) {
                    Some((
                        vals.get(ver_col)?.to_string(),
                        vals.get(key_col)?.to_string(),
                    ))
                } else {
                    None
                }
            })
            .with_context(|| format!("product {PRODUCT} not found in .build.info"))?;

        ensure!(build_key.len() >= 4, "invalid build key: {build_key}");
        let cfg_path = data_dir
            .join("config")
            .join(&build_key[0..2])
            .join(&build_key[2..4])
            .join(&build_key);
        let cfg_text = std::fs::read_to_string(&cfg_path)
            .with_context(|| format!("read build config {}", cfg_path.display()))?;
        let mut config: HashMap<String, Vec<String>> = HashMap::new();
        for line in cfg_text.lines() {
            if let Some((name, value)) = line.split_once(" = ") {
                config.insert(
                    name.to_string(),
                    value.split(' ').map(str::to_string).collect(),
                );
            }
        }

        let index = load_index(&data_dir)?;
        let mut identity = Sha256::new();
        identity.update(build_key.as_bytes());
        for entry in &index {
            identity.update(entry.key);
        }
        let input_key: [u8; 32] = identity.finalize().into();

        let mut storage = Self {
            data_dir,
            version,
            build_key: build_key.clone(),
            input_key,
            index,
            encoding: Vec::new(),
            roots: Vec::new(),
        };

        let cache_dir = env::nav_home_dir();
        let cache_path = cache_dir.join(format!("casc-all-roots-{build_key}.bin"));
        if let Ok((enc, roots)) = load_cache(&cache_path) {
            storage.encoding = enc;
            storage.roots = roots;
        } else {
            let enc_hex = config
                .get("encoding")
                .and_then(|v| v.get(1))
                .context("missing encoding ekey in build config")?;
            let root_hex = config
                .get("root")
                .and_then(|v| v.first())
                .context("missing root ckey in build config")?;
            let enc_ekey = parse_hex16(enc_hex)?;
            let root_ckey = parse_hex16(root_hex)?;
            storage.encoding = storage.parse_encoding(&enc_ekey)?;
            storage.roots = storage.parse_root(&root_ckey)?;
            let _ = save_cache(&cache_path, &storage.encoding, &storage.roots);
        }

        Ok(storage)
    }

    /// Construct an in-memory Storage for unit testing variant disambiguation.
    #[cfg(test)]
    pub(crate) fn from_test_roots(roots: Vec<(i64, [u8; 16])>) -> Self {
        let mut entries: Vec<RootEntry> = roots
            .into_iter()
            .map(|(fdid, ckey)| RootEntry { fdid, ckey })
            .collect();
        entries.sort_by_key(|e| e.fdid);
        Self {
            data_dir: PathBuf::new(),
            version: String::new(),
            build_key: String::new(),
            input_key: [0u8; 32],
            index: Vec::new(),
            encoding: Vec::new(),
            roots: entries,
        }
    }

    pub fn by_ekey(&self, ekey: &[u8; 16]) -> Result<Option<Vec<u8>>> {
        let prefix: [u8; 9] = ekey[..9].try_into().unwrap();
        let idx = self.index.partition_point(|e| e.key < prefix);
        if idx >= self.index.len() || self.index[idx].key != prefix {
            return Ok(None);
        }
        let place = self.index[idx].place;
        ensure!(place.size >= 30, "index entry smaller than 30-byte header");
        let len = (place.size - 30) as usize;
        let mut raw = vec![0u8; len];
        let data_dir = &self.data_dir;
        ARCHIVE_FILES.with(|cell| -> Result<()> {
            let mut map = cell.borrow_mut();
            let key = (data_dir.clone(), place.archive);
            let file = match map.get_mut(&key) {
                Some(f) => f,
                None => {
                    let p = data_dir
                        .join("data")
                        .join(format!("data.{:03}", place.archive));
                    let f = File::open(&p)
                        .with_context(|| format!("open CASC archive {}", p.display()))?;
                    map.entry(key).or_insert(f)
                }
            };
            file.seek(SeekFrom::Start(place.offset + 30))?;
            file.read_exact(&mut raw)?;
            Ok(())
        })?;
        Ok(Some(blte(&raw)?))
    }

    pub fn by_ckey(&self, ckey: &[u8; 16]) -> Result<Option<Vec<u8>>> {
        let idx = self.encoding.partition_point(|e| e.ckey < *ckey);
        if idx >= self.encoding.len() || self.encoding[idx].ckey != *ckey {
            return Ok(None);
        }
        self.by_ekey(&self.encoding[idx].ekey)
    }

    fn parse_encoding(&self, ekey: &[u8; 16]) -> Result<Vec<EncodingEntry>> {
        let b = self
            .by_ekey(ekey)?
            .context("encoding file missing from local CASC")?;
        ensure!(b.len() >= 22 && &b[..2] == b"EN", "invalid encoding file");
        let ck = b[3] as usize;
        let ek = b[4] as usize;
        ensure!(ck == 16 && ek == 16, "unexpected encoding key lengths {ck}, {ek}");
        let cpage = u16::from_be_bytes(b[5..7].try_into().unwrap()) as usize;
        let cpages = u32::from_be_bytes(b[9..13].try_into().unwrap()) as usize;
        let espec = u32::from_be_bytes(b[18..22].try_into().unwrap()) as usize;
        let at = 22 + espec + cpages * 32;
        let page_size = cpage * 1024;
        let mut entries = Vec::with_capacity(cpages * 64);
        for p in 0..cpages {
            let start = at + p * page_size;
            let end = start + page_size;
            ensure!(end <= b.len(), "truncated encoding page {p}");
            let page = &b[start..end];
            let mut i = 0usize;
            while i + 6 + ck <= page_size {
                let n = page[i] as usize;
                if n == 0 {
                    break;
                }
                let ckey: [u8; 16] = page[i + 6..i + 6 + 16].try_into().unwrap();
                let ekey: [u8; 16] = page[i + 6 + 16..i + 6 + 32].try_into().unwrap();
                entries.push(EncodingEntry { ckey, ekey });
                i += 6 + ck + ek * n;
            }
        }
        entries.sort_by(|a, b| a.ckey.cmp(&b.ckey));
        Ok(entries)
    }

    fn parse_root(&self, ckey: &[u8; 16]) -> Result<Vec<RootEntry>> {
        let b = self
            .by_ckey(ckey)?
            .context("root file missing from local CASC")?;
        ensure!(b.len() >= 12 && &b[..4] == b"TSFM", "invalid root file");
        let first = u32::from_le_bytes(b[4..8].try_into().unwrap()) as usize;
        let second = u32::from_le_bytes(b[8..12].try_into().unwrap());
        let (mut at, version) = if first < 100 {
            (first, second)
        } else {
            (12, 0)
        };
        let mut entries = Vec::new();
        while at < b.len() {
            let (n, content, locale) = if version >= 2 {
                ensure!(at + 17 <= b.len(), "truncated v2 root block");
                let n = u32::from_le_bytes(b[at..at + 4].try_into().unwrap()) as usize;
                let locale = u32::from_le_bytes(b[at + 4..at + 8].try_into().unwrap());
                let f1 = u32::from_le_bytes(b[at + 8..at + 12].try_into().unwrap());
                let f2 = u32::from_le_bytes(b[at + 12..at + 16].try_into().unwrap());
                let f3 = b[at + 16] as u32;
                at += 17;
                (n, f1 | f2 | (f3 << 17), locale)
            } else {
                ensure!(at + 12 <= b.len(), "truncated v1 root block");
                let n = u32::from_le_bytes(b[at..at + 4].try_into().unwrap()) as usize;
                let content = u32::from_le_bytes(b[at + 4..at + 8].try_into().unwrap());
                let locale = u32::from_le_bytes(b[at + 8..at + 12].try_into().unwrap());
                at += 12;
                (n, content, locale)
            };
            let delta_off = at;
            at += 4 * n;
            let key_off = at;
            at += 16 * n;
            if (content & 0x1000_0000) == 0 {
                at += 8 * n;
            }
            ensure!(at <= b.len(), "truncated root block records");
            if (locale & ENUS) != 0 {
                entries.reserve(n);
                let mut fdid = -1i64;
                for k in 0..n {
                    let d = i32::from_le_bytes(
                        b[delta_off + k * 4..delta_off + k * 4 + 4]
                            .try_into()
                            .unwrap(),
                    ) as i64;
                    fdid += d + 1;
                    let ckey: [u8; 16] = b[key_off + k * 16..key_off + k * 16 + 16]
                        .try_into()
                        .unwrap();
                    entries.push(RootEntry { fdid, ckey });
                }
            }
        }
        entries.sort_by_key(|e| e.fdid);
        Ok(entries)
    }

    pub fn read_with<F>(&self, fdid: i64, mut lookup: F) -> Result<Option<Vec<u8>>>
    where
        F: FnMut(&[u8; 16]) -> Result<Option<Vec<u8>>>,
    {
        let i = self.roots.partition_point(|e| e.fdid < fdid);
        if i >= self.roots.len() || self.roots[i].fdid != fdid {
            return Ok(None);
        }
        let mut keys: Vec<[u8; 16]> = Vec::new();
        let mut j = i;
        while j < self.roots.len() && self.roots[j].fdid == fdid {
            let k = self.roots[j].ckey;
            if !keys.contains(&k) {
                keys.push(k);
            }
            j += 1;
        }
        let mut value: Option<Vec<u8>> = None;
        for k in keys {
            if let Some(data) = lookup(&k)? {
                let md5: [u8; 16] = Md5::digest(&data).into();
                if value.is_some() || md5 != k {
                    bail!("ambiguous or corrupt local content for {fdid}");
                }
                value = Some(data);
            }
        }
        Ok(value)
    }

    /// Only one installed content identity can prove the geometry of this FileDataID.
    pub fn read(&self, fdid: u32) -> Result<Option<Vec<u8>>> {
        self.read_with(fdid as i64, |k| self.by_ckey(k))
    }

    /// A missing geometry file is not an empty obstacle.
    pub fn require(&self, fdid: u32) -> Result<Vec<u8>> {
        match self.read(fdid)? {
            Some(b) if !b.is_empty() => Ok(b),
            _ => bail!("missing local client geometry: FileDataID {fdid}"),
        }
    }
}

fn load_index(data_dir: &Path) -> Result<Vec<IndexEntry>> {
    let folder = data_dir.join("data");
    let mut newest: BTreeMap<String, (u32, String)> = BTreeMap::new();
    for entry in std::fs::read_dir(&folder)
        .with_context(|| format!("read CASC data dir {}", folder.display()))?
    {
        let entry = entry?;
        let name = entry.file_name().to_string_lossy().into_owned();
        if name.ends_with(".idx") && name.len() >= 10 {
            let bucket = name[0..2].to_string();
            let version = u32::from_str_radix(&name[2..10], 16)
                .with_context(|| format!("parse idx version in {name}"))?;
            match newest.get(&bucket) {
                Some(&(v, _)) if v > version => {}
                _ => {
                    newest.insert(bucket, (version, name));
                }
            }
        }
    }
    let mut entries = Vec::new();
    for (_, name) in newest.values() {
        let b = std::fs::read(folder.join(name))
            .with_context(|| format!("read index {name}"))?;
        ensure!(b.len() >= 16, "truncated idx {name}");
        let head = u32::from_le_bytes(b[0..4].try_into().unwrap()) as usize;
        let (size_len, offset_len, key_len, offset_bits) = (b[12], b[13], b[14], b[15]);
        ensure!(
            (size_len, offset_len, key_len) == (4, 5, 9),
            "index layout ({size_len}, {offset_len}, {key_len})"
        );
        let start = (8 + head + 15) / 16 * 16;
        ensure!(start + 8 <= b.len(), "truncated idx entries header {name}");
        let n = u32::from_le_bytes(b[start..start + 4].try_into().unwrap()) as usize / 18;
        let off = start + 8;
        ensure!(off + n * 18 <= b.len(), "truncated idx entries {name}");
        entries.reserve(n);
        let mask = (1u64 << offset_bits) - 1;
        for i in 0..n {
            let e = &b[off + i * 18..off + (i + 1) * 18];
            let key: [u8; 9] = e[0..9].try_into().unwrap();
            let high = e[9] as u64;
            let low = ((e[10] as u64) << 24)
                | ((e[11] as u64) << 16)
                | ((e[12] as u64) << 8)
                | (e[13] as u64);
            let where_ = (high << 32) | low;
            let size = u32::from_le_bytes(e[14..18].try_into().unwrap());
            entries.push(IndexEntry {
                key,
                place: IndexPlace {
                    archive: (where_ >> offset_bits) as u32,
                    offset: where_ & mask,
                    size,
                },
            });
        }
    }
    entries.sort_by(|a, b| a.key.cmp(&b.key));
    Ok(entries)
}

const CACHE_MAGIC: &[u8; 8] = b"WCCASC01";

fn load_cache(path: &Path) -> Result<(Vec<EncodingEntry>, Vec<RootEntry>)> {
    let b = std::fs::read(path)?;
    ensure!(b.len() >= 16 && &b[..8] == CACHE_MAGIC, "bad cache magic");
    let n_enc = u32::from_le_bytes(b[8..12].try_into().unwrap()) as usize;
    let n_root = u32::from_le_bytes(b[12..16].try_into().unwrap()) as usize;
    let expected = 16 + n_enc * 32 + n_root * 24;
    ensure!(b.len() == expected, "truncated cache");
    let mut off = 16;
    let mut enc = Vec::with_capacity(n_enc);
    for _ in 0..n_enc {
        enc.push(EncodingEntry {
            ckey: b[off..off + 16].try_into().unwrap(),
            ekey: b[off + 16..off + 32].try_into().unwrap(),
        });
        off += 32;
    }
    let mut roots = Vec::with_capacity(n_root);
    for _ in 0..n_root {
        let fdid = i64::from_le_bytes(b[off..off + 8].try_into().unwrap());
        let ckey: [u8; 16] = b[off + 8..off + 24].try_into().unwrap();
        roots.push(RootEntry { fdid, ckey });
        off += 24;
    }
    Ok((enc, roots))
}

fn save_cache(path: &Path, enc: &[EncodingEntry], roots: &[RootEntry]) -> Result<()> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)?;
    }
    let tmp = path.with_extension(format!("bin.part.{}", std::process::id()));
    {
        let mut f = File::create(&tmp)?;
        f.write_all(CACHE_MAGIC)?;
        f.write_all(&(enc.len() as u32).to_le_bytes())?;
        f.write_all(&(roots.len() as u32).to_le_bytes())?;
        for e in enc {
            f.write_all(&e.ckey)?;
            f.write_all(&e.ekey)?;
        }
        for r in roots {
            f.write_all(&r.fdid.to_le_bytes())?;
            f.write_all(&r.ckey)?;
        }
    }
    std::fs::rename(&tmp, path)?;
    Ok(())
}

fn parse_hex16(s: &str) -> Result<[u8; 16]> {
    ensure!(s.len() == 32, "expected 32 hex chars, got {}", s.len());
    let mut out = [0u8; 16];
    for i in 0..16 {
        out[i] = u8::from_str_radix(&s[i * 2..i * 2 + 2], 16)?;
    }
    Ok(out)
}

/// Iterator over a WoW chunked file's `(reversed_4byte_tag, data_slice)` in order,
/// matching `casc.chunks(b)` where tags are reversed (`MVER`, `MCNK`, etc.).
pub struct Chunks<'a> {
    data: &'a [u8],
    at: usize,
}

pub fn chunks(data: &[u8]) -> Chunks<'_> {
    Chunks { data, at: 0 }
}

impl<'a> Iterator for Chunks<'a> {
    type Item = ([u8; 4], &'a [u8]);

    fn next(&mut self) -> Option<Self::Item> {
        if self.at + 8 > self.data.len() {
            return None;
        }
        let b = self.data;
        let tag = [b[self.at + 3], b[self.at + 2], b[self.at + 1], b[self.at]];
        let size = u32::from_le_bytes(b[self.at + 4..self.at + 8].try_into().unwrap()) as usize;
        let start = self.at + 8;
        let end = (start + size).min(b.len());
        self.at = start + size;
        Some((tag, &b[start..end]))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn variant_disambiguation() {
        let x: [u8; 16] = Md5::digest(b"a").into();
        let y: [u8; 16] = Md5::digest(b"b").into();
        for keys in [vec![x, y, y], vec![y, y, x]] {
            let s = Storage::from_test_roots(keys.into_iter().map(|k| (7, k)).collect());
            let cases: Vec<HashMap<[u8; 16], Vec<u8>>> = vec![
                HashMap::new(),
                HashMap::from([(x, b"a".to_vec())]),
                HashMap::from([(y, b"b".to_vec())]),
                HashMap::from([(x, b"a".to_vec()), (y, b"b".to_vec())]),
                HashMap::from([(x, b"corrupt".to_vec())]),
            ];
            for data in cases {
                assert!(s.read_with(6, |k| Ok(data.get(k).cloned())).unwrap().is_none());
                assert!(s.read_with(8, |k| Ok(data.get(k).cloned())).unwrap().is_none());
                let res = s.read_with(7, |k| Ok(data.get(k).cloned()));
                if data.is_empty() {
                    assert!(res.unwrap().is_none());
                } else if data.len() > 1 || data.get(&x).is_some_and(|v| v == b"corrupt") {
                    assert!(res.is_err());
                } else {
                    let v = res.unwrap().unwrap();
                    assert!(v == b"a" || v == b"b");
                }
            }
        }
    }
}
