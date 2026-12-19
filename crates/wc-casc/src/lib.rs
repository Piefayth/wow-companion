//! Local WoW CASC storage reader (read-only).
//!
//! Reads `.build.info` beside the game's folders (product `wowf`, Forever), the build config,
//! the sixteen local index files (`Data/data/*.idx`), the encoding file, and the root file.
use anyhow::{Context, Result, bail, ensure};
use flate2::read::ZlibDecoder;
use md5::{Digest as Md5Digest, Md5};
use sha2::Sha256;
use std::collections::{BTreeMap, HashMap};
use std::fs::File;
use std::io::{self, Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::sync::Mutex;

pub mod wdc5;

pub const PRODUCT: &str = "wowf";
const ENUS: u32 = 0x2;

pub fn content_key(bytes: &[u8]) -> [u8; 16] {
    Md5::digest(bytes).into()
}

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
struct RootEntry {
    fdid: i64,
    ckey: [u8; 16],
}

/// Open files belong to one snapshot of the installation.
pub struct ArchiveFiles {
    folder: PathBuf,
    files: HashMap<u32, File>,
}

impl ArchiveFiles {
    pub fn new(root: &Path) -> Self {
        Self {
            folder: root.join("Data/data"),
            files: HashMap::new(),
        }
    }
    pub fn read(
        &mut self,
        archive: u32,
        offset: u64,
        size: u32,
        bytes: &mut Vec<u8>,
    ) -> io::Result<()> {
        let file = match self.files.entry(archive) {
            std::collections::hash_map::Entry::Occupied(e) => e.into_mut(),
            std::collections::hash_map::Entry::Vacant(e) => {
                e.insert(File::open(self.folder.join(format!("data.{archive:03}")))?)
            }
        };
        let len = file.metadata()?.len();
        if offset
            .checked_add(u64::from(size))
            .is_none_or(|end| end > len)
        {
            return Err(io::Error::new(
                io::ErrorKind::UnexpectedEof,
                "CASC archive range exceeds file length",
            ));
        }
        file.seek(SeekFrom::Start(offset))?;
        bytes.resize(size as usize, 0);
        file.read_exact(bytes)
    }
}

pub fn decoder_id() -> [u8; 32] {
    let mut hash = Sha256::new();
    hash.update(include_bytes!("lib.rs"));
    hash.update(include_bytes!("wdc5.rs"));
    hash.finalize().into()
}

enum Content {
    Complete(Vec<u8>),
    Sectioned(Vec<u8>),
}

impl Content {
    fn complete(self) -> Result<Vec<u8>> {
        match self {
            Self::Complete(bytes) => Ok(bytes),
            Self::Sectioned(_) => bail!("encrypted BLTE chunks"),
        }
    }
}

fn blte(data: &[u8]) -> Result<Content> {
    ensure!(data.len() >= 8 && &data[..4] == b"BLTE", "not BLTE");
    let header = u32::from_be_bytes(data[4..8].try_into().unwrap()) as usize;
    if header == 0 {
        return blte_block(&data[8..], 0).map(Content::Complete);
    }
    ensure!(data.len() >= 12, "truncated BLTE header");
    let count = u32::from_be_bytes([0, data[9], data[10], data[11]]) as usize;
    let mut out = Vec::new();
    let mut at = header;
    ensure!(
        header == 12 + 24 * count && header <= data.len(),
        "invalid BLTE header"
    );
    let mut encrypted = false;
    for entry in data[12..header].chunks_exact(24) {
        let comp = u32::from_be_bytes(entry[..4].try_into().unwrap()) as usize;
        let size = u32::from_be_bytes(entry[4..8].try_into().unwrap()) as usize;
        ensure!(at + comp <= data.len(), "truncated BLTE chunk data");
        let chunk = &data[at..at + comp];
        if chunk.first() == Some(&b'E') {
            encrypted = true;
            out.resize(out.len() + size, 0);
        } else {
            let decoded = blte_block(chunk, size)?;
            ensure!(decoded.len() == size, "wrong decoded BLTE chunk size");
            out.extend_from_slice(&decoded);
        }
        at += comp;
    }
    if !encrypted {
        return Ok(Content::Complete(out));
    }
    // The CKey covers plaintext, including locked sections. Verify the encoded
    // chunks here and the header against the EKey in by_ekey.
    at = header;
    for entry in data[12..header].chunks_exact(24) {
        let size = u32::from_be_bytes(entry[..4].try_into().unwrap()) as usize;
        ensure!(
            Md5::digest(&data[at..at + size])[..] == entry[8..],
            "invalid BLTE chunk hash"
        );
        at += size;
    }
    Ok(Content::Sectioned(out))
}

fn blte_block(b: &[u8], size: usize) -> Result<Vec<u8>> {
    ensure!(!b.is_empty(), "empty BLTE block");
    match b[0] {
        b'N' => Ok(b[1..].to_vec()),
        b'Z' => {
            let mut dec = ZlibDecoder::new(&b[1..]);
            let mut out = Vec::with_capacity(size);
            dec.read_to_end(&mut out).context("BLTE zlib decompress")?;
            Ok(out)
        }
        b'F' => blte(&b[1..])?.complete(),
        mode => bail!("BLTE block mode 0x{mode:02x}"),
    }
}

/// A client selected from the launcher's manifest. Version-only callers need
/// no storage key. Opening the archives always requires a full build key.
pub struct Build {
    root: PathBuf,
    pub version: String,
    pub key: String,
}

impl Build {
    /// Setup and launch accept only a uniquely identified client.
    pub fn version(root: &Path) -> io::Result<Option<String>> {
        let text = std::fs::read_to_string(root.join(".build.info"))?;
        Ok(Self::active(root, &text)
            .ok()
            .flatten()
            .map(|build| build.version))
    }

    pub fn read(root: &Path) -> Result<Self> {
        let path = root.join(".build.info");
        let text =
            std::fs::read_to_string(&path).with_context(|| format!("read {}", path.display()))?;
        let build = Self::active(root, &text)?.context("no active Forever build in .build.info")?;
        build.config_path()?;
        Ok(build)
    }

    pub fn active(root: &Path, text: &str) -> io::Result<Option<Self>> {
        let mut lines = text.trim_start_matches('\u{feff}').lines();
        let fields: Vec<_> = lines
            .next()
            .unwrap_or_default()
            .split('|')
            .map(|s| s.split('!').next().unwrap())
            .collect();
        let mut active = lines.filter_map(|line| {
            let row = fields.iter().copied().zip(line.split('|'));
            let get = |key| {
                row.clone()
                    .find(|(name, _)| *name == key)
                    .map(|(_, value)| value)
            };
            (get("Product") == Some(PRODUCT) && get("Active") == Some("1"))
                .then(|| (get("Version").unwrap_or(""), get("Build Key").unwrap_or("")))
        });
        let Some((version, key)) = active.next() else {
            return Ok(None);
        };
        if active.next().is_some() {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "multiple active Forever builds",
            ));
        }
        if version.is_empty() {
            return Ok(None);
        }
        if !version
            .split('.')
            .all(|s| s.bytes().all(|b| b.is_ascii_digit()) && s.parse::<u32>().is_ok())
        {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "invalid client version",
            ));
        }
        if !key.is_empty() && parse_hex16(key).is_err() {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "invalid CASC build key",
            ));
        }
        Ok(Some(Self {
            root: root.to_owned(),
            version: version.into(),
            key: key.into(),
        }))
    }

    pub fn config_path(&self) -> io::Result<PathBuf> {
        if self.key.len() != 32 || !self.key.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "invalid CASC build key",
            ));
        }
        Ok(self
            .root
            .join("Data/config")
            .join(&self.key[..2])
            .join(&self.key[2..4])
            .join(&self.key))
    }

    pub fn indices(&self) -> io::Result<Vec<PathBuf>> {
        let mut newest = BTreeMap::new();
        for entry in std::fs::read_dir(self.root.join("Data/data"))? {
            let entry = entry?;
            let name = entry.file_name();
            let Some(stem) = name.to_str().and_then(|s| s.strip_suffix(".idx")) else {
                continue;
            };
            if stem.len() != 10 || !stem.bytes().all(|c| c.is_ascii_hexdigit()) {
                continue;
            }
            let bucket = u8::from_str_radix(&stem[..2], 16).unwrap();
            let version = u32::from_str_radix(&stem[2..], 16).unwrap();
            if newest.get(&bucket).is_none_or(|(prev, _)| *prev < version) {
                newest.insert(bucket, (version, entry.path()));
            }
        }
        Ok(newest.into_values().map(|(_, p)| p).collect())
    }

    pub fn open(&self) -> Result<Storage> {
        Storage::open(self, ())
    }
}

/// Census publication fingerprints the same buffers the decoder consumes.
/// Ordinary reads compile down to plain filesystem access.
pub trait Source {
    fn metadata(&mut self, path: &Path) -> io::Result<Vec<u8>> {
        std::fs::read(path)
    }
    fn archive(&self, _archive: u32, _offset: u64, _bytes: &[u8]) {}
}
impl Source for () {}

struct Archives<S> {
    files: Mutex<ArchiveFiles>,
    index: Vec<IndexEntry>,
    source: S,
}

pub struct Storage<S = ()> {
    archives: Archives<S>,
    pub version: String,
    pub input_key: [u8; 32],
    encoding: EncodingTable,
    roots: Vec<RootEntry>,
}

impl<S: Source> Storage<S> {
    pub fn open(build: &Build, mut source: S) -> Result<Self> {
        let path = build.config_path()?;
        let bytes = source
            .metadata(&path)
            .with_context(|| format!("read {}", path.display()))?;
        let config = std::str::from_utf8(&bytes)?;
        let key = |name, i| -> Result<_> {
            let line = config
                .lines()
                .filter_map(|l| l.split_once(" = "))
                .find(|(k, _)| *k == name)
                .with_context(|| format!("missing {name} key"))?
                .1;
            parse_hex16(line.split_whitespace().nth(i).context("missing CASC key")?)
        };
        let enc_key = key("encoding", 1)?;
        let root_key = key("root", 0)?;
        let index = load_index(build.indices()?, &mut source)?;
        let mut identity = Sha256::new();
        identity.update(build.key.as_bytes());
        for entry in &index {
            identity.update(entry.key);
        }
        let archives = Archives {
            source,
            index,
            files: Mutex::new(ArchiveFiles::new(&build.root)),
        };
        let enc = archives
            .by_ekey(&enc_key)?
            .context("encoding file missing from local CASC")?
            .complete()?;
        let encoding = EncodingTable::parse(enc).context("invalid CASC encoding table")?;
        let mut storage = Self {
            archives,
            encoding,
            roots: Vec::new(),
            version: build.version.clone(),
            input_key: identity.finalize().into(),
        };
        storage.roots = storage.parse_root(&root_key)?;
        Ok(storage)
    }

    fn by_ckey(&self, ckey: &[u8; 16]) -> Result<Option<Content>> {
        match self.encoding.lookup_ekey(ckey)? {
            Some(key) => self.archives.by_ekey(key),
            None => Ok(None),
        }
    }
    fn parse_root(&self, ckey: &[u8; 16]) -> Result<Vec<RootEntry>> {
        let b = self
            .by_ckey(ckey)?
            .context("root file missing from local CASC")?
            .complete()?;
        ensure!(b.len() >= 12 && &b[..4] == b"TSFM", "invalid root file");
        let first = u32::from_le_bytes(b[4..8].try_into().unwrap()) as usize;
        ensure!(content_key(&b) == *ckey, "invalid CASC root content key");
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

    fn read_with<F>(roots: &[RootEntry], fdid: i64, mut lookup: F) -> Result<Option<Content>>
    where
        F: FnMut(&[u8; 16]) -> Result<Option<Content>>,
    {
        let i = roots.partition_point(|e| e.fdid < fdid);
        if i >= roots.len() || roots[i].fdid != fdid {
            return Ok(None);
        }
        let mut keys: Vec<[u8; 16]> = Vec::new();
        let mut j = i;
        while j < roots.len() && roots[j].fdid == fdid {
            let k = roots[j].ckey;
            if !keys.contains(&k) {
                keys.push(k);
            }
            j += 1;
        }
        let mut value = None;
        for k in keys {
            if let Some(data) = lookup(&k)? {
                if value.is_some() || matches!(&data, Content::Complete(b) if content_key(b) != k) {
                    bail!("ambiguous or corrupt local content for {fdid}");
                }
                value = Some(data);
            }
        }
        Ok(value)
    }

    pub fn read(&self, fdid: u32) -> Result<Option<Vec<u8>>> {
        Self::read_with(&self.roots, fdid.into(), |k| self.by_ckey(k))?
            .map(Content::complete)
            .transpose()
    }

    pub fn require(&self, fdid: u32) -> Result<Vec<u8>> {
        match self.read(fdid)? {
            Some(b) if !b.is_empty() => Ok(b),
            _ => bail!("missing local client data: FileDataID {fdid}"),
        }
    }
}

impl<S: Source> Archives<S> {
    fn by_ekey(&self, ekey: &[u8; 16]) -> Result<Option<Content>> {
        let prefix: [u8; 9] = ekey[..9].try_into().unwrap();
        let idx = self.index.partition_point(|e| e.key < prefix);
        if idx >= self.index.len() || self.index[idx].key != prefix {
            return Ok(None);
        }
        let place = self.index[idx].place;
        ensure!(place.size >= 30, "index entry smaller than 30-byte header");

        let mut bytes = Vec::new();
        self.files
            .lock()
            .unwrap()
            .read(place.archive, place.offset, place.size, &mut bytes)?;
        self.source.archive(place.archive, place.offset, &bytes);
        let raw = &bytes[30..];
        let content = blte(raw)?;
        if matches!(content, Content::Sectioned(_)) {
            let header = u32::from_be_bytes(raw[4..8].try_into().unwrap()) as usize;
            ensure!(
                &Md5::digest(&raw[..header])[..] == ekey,
                "invalid BLTE header hash"
            );
        }
        Ok(Some(content))
    }
}

fn load_index(paths: Vec<PathBuf>, source: &mut impl Source) -> Result<Vec<IndexEntry>> {
    let mut entries = Vec::new();
    for path in paths {
        let name = path.display();
        let b = source
            .metadata(&path)
            .with_context(|| format!("read index {name}"))?;
        ensure!(b.len() >= 16, "truncated idx {name}");
        let head = u32::from_le_bytes(b[0..4].try_into().unwrap()) as usize;
        let (size_len, offset_len, key_len, offset_bits) = (b[12], b[13], b[14], b[15]);
        ensure!(
            (size_len, offset_len, key_len) == (4, 5, 9) && (1..=40).contains(&offset_bits),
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

/// Bounds-checked parser for a CASC `EN` encoding table.
struct EncodingTable {
    enc: Vec<u8>,
    ck: usize,
    ek: usize,
    page_base: usize,
    page_sz: usize,
    first_keys: Vec<[u8; 16]>,
}

impl EncodingTable {
    fn parse(enc: Vec<u8>) -> Option<Self> {
        if enc.len() < 22 || &enc[0..2] != b"EN" {
            return None;
        }
        let ck = enc[3] as usize;
        let ek = enc[4] as usize;
        let cpage = u16::from_be_bytes(enc[5..7].try_into().unwrap()) as usize;
        let cpages = u32::from_be_bytes(enc[9..13].try_into().unwrap()) as usize;
        let espec = u32::from_be_bytes(enc[18..22].try_into().unwrap()) as usize;
        if ck != 16 || ek != 16 || cpage == 0 {
            return None;
        }
        let page_hdr = 22usize.checked_add(espec)?;
        let idx_bytes = cpages.checked_mul(32)?;
        let page_base = page_hdr.checked_add(idx_bytes)?;
        let page_sz = cpage.checked_mul(1024)?;
        let pages_bytes = cpages.checked_mul(page_sz)?;
        let pages_end = page_base.checked_add(pages_bytes)?;
        if pages_end > enc.len() {
            return None;
        }
        let mut first_keys = Vec::with_capacity(cpages);
        for p in 0..cpages {
            let off = page_hdr + p * 32;
            first_keys.push(enc[off..off + ck].try_into().ok()?);
        }
        Some(Self {
            enc,
            ck,
            ek,
            page_base,
            page_sz,
            first_keys,
        })
    }

    fn lookup_ekey(&self, ckey: &[u8; 16]) -> io::Result<Option<&[u8; 16]>> {
        let p = self.first_keys.partition_point(|k| k <= ckey);
        if p == 0 {
            return Ok(None);
        }
        let p = p - 1;
        let start = self.page_base + p * self.page_sz;
        let page = &self.enc[start..start + self.page_sz];
        let mut i = 0usize;
        while let Some(header_end) = i.checked_add(6).and_then(|v| v.checked_add(self.ck)) {
            if header_end > page.len() {
                break;
            }
            let cnt = page[i] as usize;
            if cnt == 0 {
                break;
            }
            let ekeys_len = self.ek.checked_mul(cnt).ok_or_else(|| {
                io::Error::new(io::ErrorKind::InvalidData, "encoding page entry overflow")
            })?;
            let entry_end = header_end.checked_add(ekeys_len).ok_or_else(|| {
                io::Error::new(io::ErrorKind::InvalidData, "encoding page entry overflow")
            })?;
            if entry_end > page.len() {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    "truncated encoding page entry",
                ));
            }
            if &page[i + 6..header_end] == ckey {
                return Ok(Some(
                    page[header_end..header_end + self.ek].try_into().unwrap(),
                ));
            }
            i = entry_end;
        }
        Ok(None)
    }
}

fn parse_hex16(s: &str) -> Result<[u8; 16]> {
    ensure!(
        s.len() == 32 && s.is_ascii(),
        "expected 32 hex chars, got {}",
        s.len()
    );
    let mut out = [0u8; 16];
    for i in 0..16 {
        out[i] = u8::from_str_radix(&s[i * 2..i * 2 + 2], 16)?;
    }
    Ok(out)
}

/// WoW chunks in file order, with tags in readable order (MVER, MCNK, ...).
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
    fn only_one_active_forever_build_can_select_assets() {
        let read = |rows: &str| {
            Build::active(
                Path::new("."),
                &format!("Product!STRING|Active!DEC|Version|Build Key\n{rows}"),
            )
        };
        let inactive = "wowf|0|1.60.1.2|aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n";
        let active = "wowf|1|1.60.1.1|bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\n";
        let other = "wow|1|12.0.0.3|cccccccccccccccccccccccccccccccc\n";
        assert!(read(&format!("{inactive}{other}")).unwrap().is_none());
        assert!(read(&format!("{active}{active}")).is_err());
        assert!(read("wowf|1|1.60.1.1|../old").is_err());
        let build = read(&format!("{inactive}{other}{active}"))
            .unwrap()
            .unwrap();
        assert_eq!(build.key, "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb");
        assert_eq!(build.version, "1.60.1.1");
    }

    #[test]
    fn wdc5_and_encoding_bounds_checks_reject_malformed_inputs() {
        // 1. Exact reproducer from review finding 8: 204-byte WDC5 header with expected hash and sec_cnt = 1.
        let mut buf = vec![0u8; 204];
        buf[0..4].copy_from_slice(b"WDC5");
        let hash = 0x1234_5678u32;
        buf[152..156].copy_from_slice(&hash.to_le_bytes());
        buf[200..204].copy_from_slice(&1u32.to_le_bytes()); // sec_cnt = 1 (needs 40 more bytes)
        assert!(wdc5::read_wdc5(&buf, hash).is_none());

        // Giant sec_cnt = u32::MAX must return None without panicking or allocating.
        buf[200..204].copy_from_slice(&u32::MAX.to_le_bytes());
        assert!(wdc5::read_wdc5(&buf, hash).is_none());

        // Giant fsi_sz / pallet_sz / common_sz with sec_cnt = 0 must return None.
        buf[200..204].copy_from_slice(&0u32.to_le_bytes());
        buf[188..192].copy_from_slice(&u32::MAX.to_le_bytes());
        assert!(wdc5::read_wdc5(&buf, hash).is_none());

        // 2. Zero-width WDC5 section (rec_sz = 0, flags = 0, no ID list) with 1,000 and u32::MAX records
        // in a 244-byte fixture MUST be rejected without allocating.
        let mut zw = vec![0u8; 244];
        zw[0..4].copy_from_slice(b"WDC5");
        zw[144..148].copy_from_slice(&0u32.to_le_bytes()); // rec_sz = 0
        zw[152..156].copy_from_slice(&hash.to_le_bytes());
        zw[172..174].copy_from_slice(&0u16.to_le_bytes()); // flags = 0 (no ID list)
        zw[200..204].copy_from_slice(&1u32.to_le_bytes()); // sec_cnt = 1
        zw[204 + 8..204 + 12].copy_from_slice(&244u32.to_le_bytes()); // file_off = 244
        zw[204 + 12..204 + 16].copy_from_slice(&1000u32.to_le_bytes()); // s_recs = 1000
        assert!(
            wdc5::read_wdc5(&zw, hash).is_none(),
            "zero-width section with 1000 recs must fail"
        );
        zw[204 + 12..204 + 16].copy_from_slice(&u32::MAX.to_le_bytes()); // s_recs = u32::MAX
        assert!(
            wdc5::read_wdc5(&zw, hash).is_none(),
            "zero-width section with u32::MAX recs must fail"
        );

        // 3. Out-of-record field read (rec_sz = 4, field reads 8 bytes even though 16 trailing bytes exist)
        // MUST fail per-record bounds check.
        let mut oor = vec![0u8; 204 + 40 + 24 + 20];
        oor[0..4].copy_from_slice(b"WDC5");
        oor[144..148].copy_from_slice(&4u32.to_le_bytes()); // rec_sz = 4
        oor[152..156].copy_from_slice(&hash.to_le_bytes());
        oor[188..192].copy_from_slice(&24u32.to_le_bytes()); // fsi_sz = 24 (1 field)
        oor[200..204].copy_from_slice(&1u32.to_le_bytes()); // sec_cnt = 1
        let data_off = (204 + 40 + 24) as u32;
        oor[204 + 8..204 + 12].copy_from_slice(&data_off.to_le_bytes());
        oor[204 + 12..204 + 16].copy_from_slice(&1u32.to_le_bytes()); // s_recs = 1
        let fsi_off = 204 + 40;
        oor[fsi_off..fsi_off + 2].copy_from_slice(&0u16.to_le_bytes()); // boff = 0
        oor[fsi_off + 2..fsi_off + 4].copy_from_slice(&64u16.to_le_bytes()); // bsiz = 64 bits (8 bytes > rec_sz 4!)
        oor[fsi_off + 8..fsi_off + 12].copy_from_slice(&0u32.to_le_bytes()); // stype = 0
        assert!(
            wdc5::read_wdc5(&oor, hash).is_none(),
            "stype 0 out-of-record field must fail"
        );
        oor[fsi_off + 8..fsi_off + 12].copy_from_slice(&1u32.to_le_bytes()); // stype = 1 (bitpacked)
        assert!(
            wdc5::read_wdc5(&oor, hash).is_none(),
            "stype 1 out-of-record bitfield must fail"
        );

        // 4. Cross-field pallet index (field 0 pallet is 4 bytes, field 1 pallet is 4 bytes;
        // field 0 uses idx = 1 which would read into field 1's pallet slice) MUST fail.
        let mut xpal = vec![0u8; 204 + 40 + 48 + 8 + 4];
        xpal[0..4].copy_from_slice(b"WDC5");
        xpal[144..148].copy_from_slice(&4u32.to_le_bytes()); // rec_sz = 4
        xpal[152..156].copy_from_slice(&hash.to_le_bytes());
        xpal[188..192].copy_from_slice(&48u32.to_le_bytes()); // fsi_sz = 48 (2 fields)
        xpal[196..200].copy_from_slice(&8u32.to_le_bytes()); // pallet_sz = 8 (4 + 4)
        xpal[200..204].copy_from_slice(&1u32.to_le_bytes()); // sec_cnt = 1
        let rec_off = (204 + 40 + 48 + 8) as u32;
        xpal[204 + 8..204 + 12].copy_from_slice(&rec_off.to_le_bytes());
        xpal[204 + 12..204 + 16].copy_from_slice(&1u32.to_le_bytes()); // s_recs = 1
        let f0 = 204 + 40;
        xpal[f0 + 2..f0 + 4].copy_from_slice(&8u16.to_le_bytes());
        xpal[f0 + 4..f0 + 8].copy_from_slice(&4u32.to_le_bytes());
        xpal[f0 + 8..f0 + 12].copy_from_slice(&3u32.to_le_bytes());
        let f1 = f0 + 24;
        xpal[f1..f1 + 2].copy_from_slice(&8u16.to_le_bytes());
        xpal[f1 + 2..f1 + 4].copy_from_slice(&8u16.to_le_bytes());
        xpal[f1 + 4..f1 + 8].copy_from_slice(&4u32.to_le_bytes());
        xpal[f1 + 8..f1 + 12].copy_from_slice(&3u32.to_le_bytes());
        xpal[rec_off as usize] = 1;
        xpal[rec_off as usize + 1] = 0;
        assert!(
            wdc5::read_wdc5(&xpal, hash).is_none(),
            "cross-field pallet read must fail"
        );

        // 4b. Declared relationship block < 12 bytes (11 bytes declared with 0 present) MUST fail.
        let mut bad_rel = vec![0u8; 204 + 40 + 4];
        bad_rel[0..4].copy_from_slice(b"WDC5");
        bad_rel[136..140].copy_from_slice(&1u32.to_le_bytes()); // rec_cnt = 1
        bad_rel[144..148].copy_from_slice(&4u32.to_le_bytes()); // rec_sz = 4
        bad_rel[152..156].copy_from_slice(&hash.to_le_bytes());
        bad_rel[200..204].copy_from_slice(&1u32.to_le_bytes()); // sec_cnt = 1
        bad_rel[204 + 8..204 + 12].copy_from_slice(&((204 + 40) as u32).to_le_bytes()); // file_off
        bad_rel[204 + 12..204 + 16].copy_from_slice(&1u32.to_le_bytes()); // s_recs = 1
        bad_rel[204 + 28..204 + 32].copy_from_slice(&11u32.to_le_bytes()); // s_rel_sz = 11 (< 12 and 0 bytes present!)
        assert!(
            wdc5::read_wdc5(&bad_rel, hash).is_none(),
            "11-byte relationship block with 0 bytes must fail"
        );

        // 4c. Encrypted section (tact_key != 0) MUST fail rather than silently skipping records.
        let mut enc_sec = bad_rel.clone();
        enc_sec[204 + 28..204 + 32].copy_from_slice(&0u32.to_le_bytes());
        enc_sec[204..212].copy_from_slice(&1u64.to_le_bytes()); // tact_key != 0
        assert!(
            wdc5::read_wdc5(&enc_sec, hash).is_none(),
            "encrypted section must fail"
        );

        // 4d. Mismatched record_count (header declares 2, section has 1) MUST fail.
        let mut bad_cnt = bad_rel.clone();
        bad_cnt[204 + 28..204 + 32].copy_from_slice(&0u32.to_le_bytes());
        bad_cnt[136..140].copy_from_slice(&2u32.to_le_bytes());
        assert!(
            wdc5::read_wdc5(&bad_cnt, hash).is_none(),
            "record_count mismatch must fail"
        );

        // 5. Malformed CASC EncodingTable (unchecked page offsets / truncated page entry) MUST fail cleanly.
        let mut bad_enc = vec![0u8; 32];
        bad_enc[0..2].copy_from_slice(b"EN");
        bad_enc[3] = 16;
        bad_enc[4] = 16;
        bad_enc[5..7].copy_from_slice(&1u16.to_be_bytes());
        bad_enc[9..13].copy_from_slice(&100u32.to_be_bytes());
        assert!(EncodingTable::parse(bad_enc).is_none());

        let mut trunc_page_enc = vec![0u8; 22 + 32 + 1024];
        trunc_page_enc[0..2].copy_from_slice(b"EN");
        trunc_page_enc[3] = 16;
        trunc_page_enc[4] = 16;
        trunc_page_enc[5..7].copy_from_slice(&1u16.to_be_bytes());
        trunc_page_enc[9..13].copy_from_slice(&1u32.to_be_bytes());
        trunc_page_enc[22 + 32] = 200;
        let tbl = EncodingTable::parse(trunc_page_enc).unwrap();
        assert!(tbl.lookup_ekey(&[0u8; 16]).is_err());
    }

    #[test]
    fn variant_disambiguation() {
        let x: [u8; 16] = Md5::digest(b"a").into();
        let y: [u8; 16] = Md5::digest(b"b").into();
        for keys in [vec![x, y, y], vec![y, y, x]] {
            let roots: Vec<_> = keys
                .into_iter()
                .map(|ckey| RootEntry { fdid: 7, ckey })
                .collect();
            let cases: Vec<HashMap<[u8; 16], Vec<u8>>> = vec![
                HashMap::new(),
                HashMap::from([(x, b"a".to_vec())]),
                HashMap::from([(y, b"b".to_vec())]),
                HashMap::from([(x, b"a".to_vec()), (y, b"b".to_vec())]),
                HashMap::from([(x, b"corrupt".to_vec())]),
            ];
            for data in cases {
                let read = |id| {
                    Storage::<()>::read_with(&roots, id, |k| {
                        Ok(data.get(k).cloned().map(Content::Complete))
                    })
                };
                assert!(read(6).unwrap().is_none());
                assert!(read(8).unwrap().is_none());
                let res = read(7);
                if data.is_empty() {
                    assert!(res.unwrap().is_none());
                } else if data.len() > 1 || data.get(&x).is_some_and(|v| v == b"corrupt") {
                    assert!(res.is_err());
                } else {
                    let v = res.unwrap().unwrap().complete().unwrap();
                    assert!(v == b"a" || v == b"b");
                }
            }
        }
    }
}
