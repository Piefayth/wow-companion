//! Local client CASC (BLTE, idx, encoding, TSFM root) and WDC5 DB2 reader for
//! armor, stat budget (`RandPropPoints`), weapon damage (`ItemDamage*`), and item sets
//! (`ItemSet`, `ItemSetSpell`).

use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    fs::{self, File},
    io::{self, Read, Seek, SeekFrom},
    path::{Path, PathBuf},
};

use flate2::read::ZlibDecoder;
use serde::{Deserialize, Serialize};

use super::gamedata;

pub(crate) const ITEMSET_HASH: u32 = 0x8E74_1A98;
pub(crate) const ITEMSETSPELL_HASH: u32 = 0x8645_BB79;

const CASC_TABLES: &[(&str, u32, u32)] = &[
    ("ArmorLocation", 1284818, 0xB191_1544),
    ("ItemArmorQuality", 1283021, 0xB94A_5807),
    ("ItemArmorTotal", 1283022, 0x029D_50FE),
    ("ItemArmorShield", 1277741, 0xFFBB_8DC2),
    ("ItemDamageOneHand", 1277743, 0xE0A6_BB08),
    ("ItemDamageOneHandCaster", 1277739, 0xF297_2767),
    ("ItemDamageTwoHand", 1277738, 0xD8C5_FD43),
    ("ItemDamageTwoHandCaster", 1277742, 0x80A1_A0FA),
    ("ItemDamageRanged", 6156256, 0x30E3_2F7A),
    ("ItemDamageWand", 6156258, 0xC2C8_66AF),
    ("ItemDamageThrown", 6156257, 0x72FD_7ADB),
    ("RandPropPoints", 1310245, 0x5D8C_EFA6),
    ("ItemSet", 1343609, ITEMSET_HASH),
    ("ItemSetSpell", 1314689, ITEMSETSPELL_HASH),
];

/// Exact byte range consumed from a CASC `data.NNN` archive, fingerprinted by CRC32.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq, PartialOrd, Ord)]
pub(crate) struct CascRangeStamp {
    pub(crate) archive: u32,
    pub(crate) offset: u64,
    pub(crate) size: u32,
    pub(crate) crc32: u32,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub(crate) struct ItemSetDef {
    pub(crate) name: String,
    pub(crate) members: Vec<u32>,
    pub(crate) bonuses: Vec<(u32, u32)>, // sorted (threshold, spell_id)
}

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
pub(crate) struct CascTables {
    pub(crate) armor_location: HashMap<i64, [f64; 4]>,
    pub(crate) armor_quality: HashMap<i64, [f64; 7]>,
    pub(crate) armor_total: HashMap<i64, [f64; 4]>,
    pub(crate) armor_shield: HashMap<i64, [f64; 7]>,
    pub(crate) damage: HashMap<String, HashMap<i64, [f64; 7]>>,
    pub(crate) rand_prop_points: HashMap<i64, [[f64; 5]; 3]>,
    pub(crate) item_sets: HashMap<i64, ItemSetDef>,
}

impl CascTables {
    /// Count of populated table groups (matches Python's `len(tables)` where keys are
    /// `armor_location`, `armor_quality`, `armor_total`, `armor_shield`, `damage`, `rand_prop_points`, `item_sets`).
    pub(crate) fn group_count(&self) -> usize {
        usize::from(!self.armor_location.is_empty())
            + usize::from(!self.armor_quality.is_empty())
            + usize::from(!self.armor_total.is_empty())
            + usize::from(!self.armor_shield.is_empty())
            + usize::from(!self.damage.is_empty())
            + usize::from(!self.rand_prop_points.is_empty())
            + usize::from(!self.item_sets.is_empty())
    }
}

fn decode_hex(s: &str) -> io::Result<Vec<u8>> {
    if s.len() % 2 != 0 {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "odd hex length"));
    }
    let mut out = Vec::with_capacity(s.len() / 2);
    for pair in s.as_bytes().chunks_exact(2) {
        let hex_val = |b: u8| match b {
            b'0'..=b'9' => Some(b - b'0'),
            b'a'..=b'f' => Some(b - b'a' + 10),
            b'A'..=b'F' => Some(b - b'A' + 10),
            _ => None,
        };
        let hi = hex_val(pair[0]).ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "bad hex"))?;
        let lo = hex_val(pair[1]).ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "bad hex"))?;
        out.push((hi << 4) | lo);
    }
    Ok(out)
}

fn decode_blte_block(chunk: &[u8]) -> io::Result<Vec<u8>> {
    let Some((&mode, body)) = chunk.split_first() else {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "empty BLTE chunk"));
    };
    match mode {
        b'N' => Ok(body.to_vec()),
        b'Z' => {
            let mut dec = ZlibDecoder::new(body);
            let mut out = Vec::new();
            dec.read_to_end(&mut out)?;
            Ok(out)
        }
        b'F' => decode_blte(body),
        other => Err(io::Error::new(
            io::ErrorKind::InvalidData,
            format!("BLTE mode 0x{other:02x}"),
        )),
    }
}

fn decode_blte(data: &[u8]) -> io::Result<Vec<u8>> {
    if data.len() < 8 || &data[0..4] != b"BLTE" {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "not BLTE"));
    }
    let header = u32::from_be_bytes(data[4..8].try_into().unwrap()) as usize;
    if header == 0 {
        return decode_blte_block(&data[8..]);
    }
    if data.len() < 12 || header < 12 || header > data.len() {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "truncated BLTE header"));
    }
    let count = u32::from_be_bytes([0, data[9], data[10], data[11]]) as usize;
    let table_end = count
        .checked_mul(24)
        .and_then(|v| v.checked_add(12))
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "BLTE table overflow"))?;
    if table_end > header {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "truncated BLTE table"));
    }
    let mut out = Vec::new();
    let mut at = header;
    let mut table = 12usize;
    for _ in 0..count {
        let comp = u32::from_be_bytes(data[table..table + 4].try_into().unwrap()) as usize;
        table += 24;
        let end = at
            .checked_add(comp)
            .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "BLTE chunk overflow"))?;
        if end > data.len() {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "truncated BLTE chunk"));
        }
        out.extend_from_slice(&decode_blte_block(&data[at..end])?);
        at = end;
    }
    Ok(out)
}

fn is_valid_casc_key(key: &str) -> bool {
    key.len() >= 4 && key.bytes().all(|b| b.is_ascii_hexdigit())
}

fn parse_idx_filename(name: &str) -> Option<(&str, u32)> {
    let stem = name.strip_suffix(".idx")?;
    if stem.len() < 10 || !stem.as_bytes()[..10].iter().all(u8::is_ascii_hexdigit) {
        return None;
    }
    let bkt = &stem[0..2];
    let seq = u32::from_str_radix(&stem[2..10], 16).ok()?;
    Some((bkt, seq))
}

/// Return the CASC metadata files consumed by `load_casc_tables`: `(build_config, newest_idx_files)`.
/// Consumed `data.NNN` byte ranges are fingerprinted directly via `CascRangeStamp`.
pub(crate) fn input_paths_for(build_info: Option<&Path>, installed: Option<&gamedata::InstalledBuild>) -> (Option<PathBuf>, Vec<PathBuf>) {
    let (Some(build_info), Some(row)) = (build_info, installed) else {
        return (None, Vec::new());
    };
    let Some(root) = build_info.parent() else {
        return (None, Vec::new());
    };
    let data_dir = root.join("Data");
    let dfolder = data_dir.join("data");
    let cfg_path = if is_valid_casc_key(&row.build_key) {
        Some(data_dir.join("config").join(&row.build_key[0..2]).join(&row.build_key[2..4]).join(&row.build_key))
    } else {
        None
    };
    let mut newest: HashMap<String, (u32, PathBuf)> = HashMap::new();
    if let Ok(entries) = fs::read_dir(&dfolder) {
        for entry in entries.flatten() {
            let path = entry.path();
            let name = entry.file_name().to_string_lossy().into_owned();
            if let Some((bkt, seq)) = parse_idx_filename(&name)
                && newest.get(bkt).is_none_or(|(prev, _)| seq >= *prev)
            {
                newest.insert(bkt.to_owned(), (seq, path));
            }
        }
    }
    let mut idx_files: Vec<PathBuf> = newest.into_values().map(|(_, p)| p).collect();
    idx_files.sort();
    (cfg_path, idx_files)
}

/// Re-read and CRC32-verify every consumed `data.NNN` byte range in `dfolder`.
pub(crate) fn verify_archive_ranges(dfolder: &Path, ranges: &[CascRangeStamp]) -> bool {
    if ranges.is_empty() {
        return false;
    }
    let mut handles: HashMap<u32, (File, u64)> = HashMap::new();
    let mut buf: Vec<u8> = Vec::new();
    for r in ranges {
        let (fh, file_len) = match handles.entry(r.archive) {
            std::collections::hash_map::Entry::Occupied(e) => e.into_mut(),
            std::collections::hash_map::Entry::Vacant(e) => {
                let Ok(f) = File::open(dfolder.join(format!("data.{:03}", r.archive))) else {
                    return false;
                };
                let Ok(meta) = f.metadata() else {
                    return false;
                };
                e.insert((f, meta.len()))
            }
        };
        let Some(end) = r.offset.checked_add(u64::from(r.size)) else {
            return false;
        };
        if end > *file_len {
            return false;
        }
        if fh.seek(SeekFrom::Start(r.offset)).is_err() {
            return false;
        }
        buf.resize(r.size as usize, 0);
        if fh.read_exact(&mut buf).is_err() {
            return false;
        }
        if crc32fast::hash(&buf) != r.crc32 {
            return false;
        }
    }
    true
}

/// Bounds-checked parser for a CASC `EN` encoding table.
pub(crate) struct EncodingTable<'a> {
    enc: &'a [u8],
    ck: usize,
    ek: usize,
    page_base: usize,
    page_sz: usize,
    first_keys: Vec<&'a [u8]>,
}

impl<'a> EncodingTable<'a> {
    pub(crate) fn parse(enc: &'a [u8]) -> Option<Self> {
        if enc.len() < 22 || &enc[0..2] != b"EN" {
            return None;
        }
        let ck = enc[3] as usize;
        let ek = enc[4] as usize;
        let cpage = u16::from_be_bytes(enc[5..7].try_into().unwrap()) as usize;
        let cpages = u32::from_be_bytes(enc[9..13].try_into().unwrap()) as usize;
        let espec = u32::from_be_bytes(enc[18..22].try_into().unwrap()) as usize;
        if ck == 0 || ck > 32 || ek == 0 || cpage == 0 {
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
            first_keys.push(&enc[off..off + ck]);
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

    pub(crate) fn lookup_ekey(&self, ckey: &[u8]) -> io::Result<Option<&'a [u8]>> {
        if ckey.len() != self.ck {
            return Ok(None);
        }
        let p = self.first_keys.partition_point(|&k| k <= ckey);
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
                return Ok(Some(&page[header_end..header_end + self.ek]));
            }
            i = entry_end;
        }
        Ok(None)
    }
}

fn parse_root_fdids(rb: &[u8], want: &HashSet<u32>) -> io::Result<HashMap<u32, [u8; 16]>> {
    if rb.len() < 12 || &rb[0..4] != b"TSFM" {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "root table unreadable"));
    }
    let first = u32::from_le_bytes(rb[4..8].try_into().unwrap());
    let second = u32::from_le_bytes(rb[8..12].try_into().unwrap());
    let (mut at, rver) = if first < 100 { (first as usize, second) } else { (12usize, 0u32) };
    if at > rb.len() {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "root header out of bounds"));
    }
    let mut found: HashMap<u32, [u8; 16]> = HashMap::new();
    while at < rb.len() && found.len() < want.len() {
        let (n, content, loc) = if rver >= 2 {
            let Some(hdr_end) = at.checked_add(17) else { break };
            if hdr_end > rb.len() {
                break;
            }
            let n = u32::from_le_bytes(rb[at..at + 4].try_into().unwrap()) as usize;
            let loc = u32::from_le_bytes(rb[at + 4..at + 8].try_into().unwrap());
            let f1 = u32::from_le_bytes(rb[at + 8..at + 12].try_into().unwrap());
            let f2 = u32::from_le_bytes(rb[at + 12..at + 16].try_into().unwrap());
            let f3 = rb[at + 16] as u32;
            at = hdr_end;
            (n, f1 | f2 | (f3 << 17), loc)
        } else {
            let Some(hdr_end) = at.checked_add(12) else { break };
            if hdr_end > rb.len() {
                break;
            }
            let n = u32::from_le_bytes(rb[at..at + 4].try_into().unwrap()) as usize;
            let content = u32::from_le_bytes(rb[at + 4..at + 8].try_into().unwrap());
            let loc = u32::from_le_bytes(rb[at + 8..at + 12].try_into().unwrap());
            at = hdr_end;
            (n, content, loc)
        };
        let d_off = at;
        let Some(d_bytes) = n.checked_mul(4) else { break };
        let Some(k_off) = d_off.checked_add(d_bytes) else { break };
        let Some(k_bytes) = n.checked_mul(16) else { break };
        let Some(k_end) = k_off.checked_add(k_bytes) else { break };
        let hash_bytes = if (content & 0x1000_0000) != 0 {
            0
        } else {
            let Some(hb) = n.checked_mul(8) else { break };
            hb
        };
        let Some(next_at) = k_end.checked_add(hash_bytes) else { break };
        at = next_at;
        if (loc & 0x2) == 0 || k_end > rb.len() {
            continue;
        }
        let mut cur = -1i64;
        for i in 0..n {
            let d = i32::from_le_bytes(rb[d_off + i * 4..d_off + i * 4 + 4].try_into().unwrap());
            cur += i64::from(d) + 1;
            if let Ok(fdid) = u32::try_from(cur)
                && want.contains(&fdid)
                && !found.contains_key(&fdid)
            {
                let ckey: [u8; 16] = rb[k_off + i * 16..k_off + i * 16 + 16].try_into().unwrap();
                found.insert(fdid, ckey);
            }
        }
    }
    Ok(found)
}

#[derive(Debug)]
pub(crate) struct CascBlobs {
    pub(crate) blobs: HashMap<u32, Vec<u8>>,
    pub(crate) version: Option<String>,
    pub(crate) unread: Option<String>,
    pub(crate) cfg_stamp: super::FileStamp,
    pub(crate) idx_stamps: Vec<super::FileStamp>,
    pub(crate) ranges: Vec<CascRangeStamp>,
}

pub(crate) fn read_casc_blobs_in(
    data_dir: &Path,
    ver: String,
    bkey: &str,
    wanted_fdids: &[u32],
) -> io::Result<CascBlobs> {
    let empty_stamp = super::file_stamp_meta(None);
    let dfolder = data_dir.join("data");
    if !dfolder.is_dir() {
        return Ok(CascBlobs {
            blobs: HashMap::new(),
            version: Some(ver),
            unread: Some("client Data/data folder missing".into()),
            cfg_stamp: empty_stamp,
            idx_stamps: Vec::new(),
            ranges: Vec::new(),
        });
    }
    if !is_valid_casc_key(bkey) {
        return Ok(CascBlobs {
            blobs: HashMap::new(),
            version: Some(ver),
            unread: Some("build config key invalid".into()),
            cfg_stamp: empty_stamp,
            idx_stamps: Vec::new(),
            ranges: Vec::new(),
        });
    }
    let cfg_path = data_dir.join("config").join(&bkey[0..2]).join(&bkey[2..4]).join(bkey);
    if !cfg_path.exists() {
        return Ok(CascBlobs {
            blobs: HashMap::new(),
            version: Some(ver),
            unread: Some("build config missing".into()),
            cfg_stamp: super::file_stamp_meta(Some(&cfg_path)),
            idx_stamps: Vec::new(),
            ranges: Vec::new(),
        });
    }
    let (cfg_bytes, cfg_stamp) = super::read_and_stamp(&cfg_path)?;
    let cfg_text = String::from_utf8(cfg_bytes)
        .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, format!("build config UTF-8: {e}")))?;
    let mut cfg: HashMap<String, Vec<String>> = HashMap::new();
    for line in cfg_text.lines() {
        if let Some((k, v)) = line.split_once(" = ") {
            cfg.insert(k.to_owned(), v.split(' ').map(str::to_owned).collect());
        }
    }

    let mut newest: HashMap<String, (u32, PathBuf)> = HashMap::new();
    for entry in fs::read_dir(&dfolder)? {
        let entry = entry?;
        let name = entry.file_name().to_string_lossy().into_owned();
        if let Some((bkt, seq)) = parse_idx_filename(&name)
            && newest.get(bkt).is_none_or(|(prev, _)| seq >= *prev)
        {
            newest.insert(bkt.to_owned(), (seq, entry.path()));
        }
    }
    let mut idx_paths: Vec<PathBuf> = newest.into_values().map(|(_, p)| p).collect();
    idx_paths.sort();

    let mut idx_stamps = Vec::with_capacity(idx_paths.len());
    let mut idx_map: HashMap<[u8; 9], (u32, u64, u32)> = HashMap::new();
    for path in &idx_paths {
        let (b, stamp) = super::read_and_stamp(path)?;
        idx_stamps.push(stamp);
        if b.len() < 16 {
            continue;
        }
        let head = u32::from_le_bytes(b[0..4].try_into().unwrap()) as usize;
        let off_bits = b[15];
        if off_bits == 0 || off_bits >= 64 {
            continue;
        }
        let mask = (1u64 << off_bits) - 1;
        let Some(start) = head.checked_add(8).and_then(|v| v.checked_add(15)).map(|v| (v / 16) * 16) else {
            continue;
        };
        let Some(entries_start) = start.checked_add(8) else {
            continue;
        };
        if entries_start > b.len() {
            continue;
        }
        let n = u32::from_le_bytes(b[start..start + 4].try_into().unwrap()) as usize / 18;
        let mut p = entries_start;
        for _ in 0..n {
            let Some(next_p) = p.checked_add(18) else { break };
            if next_p > b.len() {
                break;
            }
            let key: [u8; 9] = b[p..p + 9].try_into().unwrap();
            let where_ = ((b[p + 9] as u64) << 32)
                | u64::from(u32::from_be_bytes(b[p + 10..p + 14].try_into().unwrap()));
            let sz = u32::from_le_bytes(b[p + 14..p + 18].try_into().unwrap());
            idx_map.insert(key, ((where_ >> off_bits) as u32, where_ & mask, sz));
            p = next_p;
        }
    }

    let mut handles: HashMap<u32, (File, u64)> = HashMap::new();
    let mut consumed_ranges: BTreeSet<CascRangeStamp> = BTreeSet::new();
    let mut by_ekey = |ekey: &[u8]| -> io::Result<Option<Vec<u8>>> {
        if ekey.len() < 9 {
            return Ok(None);
        }
        let key: [u8; 9] = ekey[0..9].try_into().unwrap();
        let Some(&(arc, off, sz)) = idx_map.get(&key) else {
            return Ok(None);
        };
        if sz < 30 {
            return Ok(None);
        }
        let (fh, file_len) = match handles.entry(arc) {
            std::collections::hash_map::Entry::Occupied(e) => e.into_mut(),
            std::collections::hash_map::Entry::Vacant(e) => {
                let f = File::open(dfolder.join(format!("data.{arc:03}")))?;
                let len = f.metadata()?.len();
                e.insert((f, len))
            }
        };
        let Some(end) = off.checked_add(u64::from(sz)) else {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "CASC archive range overflow"));
        };
        if end > *file_len {
            return Err(io::Error::new(
                io::ErrorKind::UnexpectedEof,
                "CASC archive range exceeds file length",
            ));
        }
        fh.seek(SeekFrom::Start(off))?;
        let mut raw = vec![0u8; sz as usize];
        fh.read_exact(&mut raw)?;
        let crc32 = crc32fast::hash(&raw);
        consumed_ranges.insert(CascRangeStamp {
            archive: arc,
            offset: off,
            size: sz,
            crc32,
        });
        Ok(Some(decode_blte(&raw[30..])?))
    };

    let fail = |ver: String, msg: String, cfg_stamp: super::FileStamp, idx_stamps: Vec<super::FileStamp>| {
        Ok(CascBlobs {
            blobs: HashMap::new(),
            version: Some(ver),
            unread: Some(msg),
            cfg_stamp,
            idx_stamps,
            ranges: Vec::new(),
        })
    };

    let enc_key_hex = cfg
        .get("encoding")
        .and_then(|v| v.get(1))
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "encoding key missing"))?;
    let Some(enc) = by_ekey(&decode_hex(enc_key_hex)?)? else {
        return fail(ver, "encoding table unreadable".into(), cfg_stamp, idx_stamps);
    };
    let Some(enc_tbl) = EncodingTable::parse(&enc) else {
        return fail(ver, "encoding table unreadable".into(), cfg_stamp, idx_stamps);
    };

    let root_key_hex = cfg
        .get("root")
        .and_then(|v| v.first())
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "root key missing"))?;
    let Some(root_ekey) = enc_tbl.lookup_ekey(&decode_hex(root_key_hex)?)? else {
        return fail(ver, "root table unreadable".into(), cfg_stamp, idx_stamps);
    };
    let Some(rb) = by_ekey(root_ekey)? else {
        return fail(ver, "root table unreadable".into(), cfg_stamp, idx_stamps);
    };
    let want: HashSet<u32> = wanted_fdids.iter().copied().collect();
    let found = match parse_root_fdids(&rb, &want) {
        Ok(f) => f,
        Err(_) => return fail(ver, "root table unreadable".into(), cfg_stamp, idx_stamps),
    };

    let mut out = HashMap::with_capacity(wanted_fdids.len());
    let mut missing = Vec::new();
    for &fdid in wanted_fdids {
        let Some(ckey) = found.get(&fdid) else {
            missing.push(fdid);
            continue;
        };
        let Some(ekey) = enc_tbl.lookup_ekey(ckey)? else {
            missing.push(fdid);
            continue;
        };
        let Some(blob) = by_ekey(ekey)? else {
            missing.push(fdid);
            continue;
        };
        out.insert(fdid, blob);
    }
    if !missing.is_empty() {
        return fail(
            ver,
            format!("missing or unreadable CASC table(s): {missing:?}"),
            cfg_stamp,
            idx_stamps,
        );
    }
    Ok(CascBlobs {
        blobs: out,
        version: Some(ver),
        unread: None,
        cfg_stamp,
        idx_stamps,
        ranges: consumed_ranges.into_iter().collect(),
    })
}

#[derive(Clone, Debug)]
enum WdcVal {
    Bytes(Vec<u8>),
    U32(u32),
    I64(i64),
    U32Array(Vec<u32>),
}

impl WdcVal {
    fn as_u32(&self) -> Option<u32> {
        match *self {
            Self::U32(v) => Some(v),
            Self::I64(v) => Some(v as u32),
            _ => None,
        }
    }
}

fn f32_from_bits(u: u32) -> f64 {
    f32::from_bits(u) as f64
}

fn read_bitpacked(b: &[u8], ro: usize, boff: usize, bsiz: usize) -> Option<u128> {
    if bsiz > 128 {
        return None;
    }
    let start = ro.checked_add(boff / 8)?;
    let bits_end = boff.checked_add(bsiz)?.checked_add(7)?;
    let end = ro.checked_add(bits_end / 8)?;
    let bytes = b.get(start..end)?;
    if bytes.len() > 16 {
        return None;
    }
    let mut chunk = 0u128;
    for (idx, &byte) in bytes.iter().enumerate() {
        chunk |= u128::from(byte) << (idx * 8);
    }
    let mask = if bsiz == 128 { u128::MAX } else { (1u128 << bsiz) - 1 };
    Some((chunk >> (boff % 8)) & mask)
}

#[derive(Clone)]
struct RowStrings<'a> {
    // ItemSet.Name is the first field. Its offset is relative to the record start.
    distance: usize,
    table: &'a [u8],
}

impl RowStrings<'_> {
    fn name(&self, offset: usize) -> Option<String> {
        let tail = self.table.get(offset.checked_sub(self.distance)?..)?;
        let name = std::ffi::CStr::from_bytes_until_nul(tail).ok()?;
        Some(name.to_string_lossy().into_owned())
    }
}

pub(crate) struct Wdc5<'a> {
    rows: HashMap<u32, (Vec<WdcVal>, RowStrings<'a>)>,
    parents: HashMap<u32, u32>,
}

pub(crate) fn read_wdc5(b: &[u8], expected_hash: u32) -> Option<Wdc5<'_>> {
    if b.len() < 204 || &b[0..4] != b"WDC5" {
        return None;
    }
    let slice = |off: usize, len: usize| -> Option<&[u8]> {
        let end = off.checked_add(len)?;
        b.get(off..end)
    };
    let u16_at = |o: usize| -> Option<u16> {
        Some(u16::from_le_bytes(slice(o, 2)?.try_into().ok()?))
    };
    let u32_at = |o: usize| -> Option<u32> {
        Some(u32::from_le_bytes(slice(o, 4)?.try_into().ok()?))
    };
    let u64_at = |o: usize| -> Option<u64> {
        Some(u64::from_le_bytes(slice(o, 8)?.try_into().ok()?))
    };

    let rec_cnt = u32_at(136)? as usize;
    let fld_cnt = u32_at(140)? as usize;
    let rec_sz = u32_at(144)? as usize;
    let thash = u32_at(152)?;
    if thash != expected_hash {
        return None;
    }
    let flags = u16_at(172)?;
    if (flags & 0x1) != 0 {
        return None;
    }
    let fsi_sz = u32_at(188)? as usize;
    if fsi_sz % 24 != 0 {
        return None;
    }
    let common_sz = u32_at(192)? as usize;
    let pallet_sz = u32_at(196)? as usize;
    let sec_cnt = u32_at(200)? as usize;
    if rec_cnt > 0 && sec_cnt == 0 {
        return None;
    }

    let mut off = 204usize;
    let sec_bytes = sec_cnt.checked_mul(40)?;
    slice(off, sec_bytes)?;
    let mut secs = Vec::with_capacity(sec_cnt);
    for i in 0..sec_cnt {
        let so = off + i * 40;
        let tact_key = u64_at(so)?;
        let file_off = u32_at(so + 8)? as usize;
        let s_recs = u32_at(so + 12)? as usize;
        let s_str_sz = u32_at(so + 16)? as usize;
        let s_id_sz = u32_at(so + 24)? as usize;
        let s_rel_sz = u32_at(so + 28)? as usize;
        let s_copy_cnt = u32_at(so + 36)? as usize;
        secs.push((tact_key, file_off, s_recs, s_str_sz, s_id_sz, s_rel_sz, s_copy_cnt));
    }
    let fld_bytes = fld_cnt.checked_mul(4)?;
    off = off.checked_add(sec_bytes)?.checked_add(fld_bytes)?;
    slice(off, fsi_sz)?;

    let fsi_cnt = fsi_sz / 24;
    let mut fsi = Vec::with_capacity(fsi_cnt);
    for i in 0..fsi_cnt {
        let fo = off + i * 24;
        let boff = u16_at(fo)? as usize;
        let bsiz = u16_at(fo + 2)? as usize;
        let add_sz = u32_at(fo + 4)? as usize;
        let stype = u32_at(fo + 8)?;
        let v1 = u32_at(fo + 12)?;
        let v3 = u32_at(fo + 20)? as usize;
        fsi.push((boff, bsiz, add_sz, stype, v1, v3));
    }
    off = off.checked_add(fsi_sz)?;
    let pallet = slice(off, pallet_sz)?;
    off = off.checked_add(pallet_sz)?;
    let common = slice(off, common_sz)?;

    let mut pallet_slices: Vec<&[u8]> = Vec::with_capacity(fsi.len());
    let mut common_maps: Vec<Option<HashMap<u32, u32>>> = Vec::with_capacity(fsi.len());
    let mut po = 0usize;
    let mut co = 0usize;
    for &(_, _, add_sz, stype, _, _) in &fsi {
        if stype == 3 || stype == 4 {
            let next_po = po.checked_add(add_sz)?;
            if next_po > pallet.len() {
                return None;
            }
            pallet_slices.push(&pallet[po..next_po]);
            po = next_po;
            common_maps.push(None);
        } else if stype == 2 {
            pallet_slices.push(&[]);
            let next_co = co.checked_add(add_sz)?;
            if next_co > common.len() {
                return None;
            }
            let mut d = HashMap::with_capacity(add_sz / 8);
            let mut j = 0usize;
            while j + 8 <= add_sz {
                let rid = u32::from_le_bytes(common[co + j..co + j + 4].try_into().unwrap());
                let val = u32::from_le_bytes(common[co + j + 4..co + j + 8].try_into().unwrap());
                d.insert(rid, val);
                j += 8;
            }
            co = next_co;
            common_maps.push(Some(d));
        } else {
            pallet_slices.push(&[]);
            common_maps.push(None);
        }
    }

    let mut rows = HashMap::new();
    let mut parents: HashMap<u32, u32> = HashMap::new();
    let mut decoded_recs = 0usize;

    for (tact_key, file_off, s_recs, s_str_sz, s_id_sz, s_rel_sz, s_copy_cnt) in secs {
        if tact_key != 0 {
            return None;
        }
        // Reject zero-width sections without an ID list: otherwise `s_recs` is completely unbounded by file bytes.
        if s_recs > 0 && rec_sz == 0 && (flags & 0x4) == 0 {
            return None;
        }
        decoded_recs = decoded_recs.checked_add(s_recs)?;
        let data_off = file_off;
        let recs_bytes = s_recs.checked_mul(rec_sz)?;
        slice(data_off, recs_bytes)?;
        let str_off = data_off.checked_add(recs_bytes)?;
        let table = slice(str_off, s_str_sz)?;
        let id_off = str_off.checked_add(s_str_sz)?;
        slice(id_off, s_id_sz)?;
        let ids: Vec<u32> = if (flags & 0x4) != 0 {
            if s_recs.checked_mul(4)? > s_id_sz {
                return None;
            }
            let mut out = Vec::with_capacity(s_recs);
            for i in 0..s_recs {
                out.push(u32_at(id_off + i * 4)?);
            }
            out
        } else {
            (0..u32::try_from(s_recs).ok()?).collect()
        };
        let copy_off = id_off.checked_add(s_id_sz)?;
        let copy_bytes = s_copy_cnt.checked_mul(8)?;
        slice(copy_off, copy_bytes)?;
        let rel_off = copy_off.checked_add(copy_bytes)?;
        if s_rel_sz > 0 {
            if s_rel_sz < 12 {
                return None;
            }
            slice(rel_off, s_rel_sz)?;
            let r_entries = u32_at(rel_off)? as usize;
            let rel_needed = 12usize.checked_add(r_entries.checked_mul(8)?)?;
            if rel_needed > s_rel_sz {
                return None;
            }
            for j in 0..r_entries {
                let fk = u32_at(rel_off + 12 + j * 8)?;
                let ridx = u32_at(rel_off + 12 + j * 8 + 4)? as usize;
                if ridx >= s_recs {
                    return None;
                }
                parents.insert(ids[ridx], fk);
            }
        }
        for r in 0..s_recs {
            let ro = data_off + r * rec_sz;
            let rec = slice(ro, rec_sz)?;
            let rid = ids[r];
            let mut vals = Vec::with_capacity(fsi.len());
            for (fi, &(boff, bsiz, _, stype, v1, v3)) in fsi.iter().enumerate() {
                let val = match stype {
                    0 => {
                        let byte_off = boff / 8;
                        let byte_len = bsiz / 8;
                        let raw = rec.get(byte_off..byte_off.checked_add(byte_len)?)?;
                        WdcVal::Bytes(raw.to_vec())
                    }
                    1 | 5 => {
                        let raw = read_bitpacked(rec, 0, boff, bsiz)?;
                        if stype == 5 && bsiz > 0 && bsiz <= 64 && raw >= (1u128 << (bsiz - 1)) {
                            let signed = (raw as i128) - (1i128 << bsiz);
                            WdcVal::I64(signed as i64)
                        } else {
                            WdcVal::I64(raw as i64)
                        }
                    }
                    2 => WdcVal::U32(common_maps[fi].as_ref().and_then(|m| m.get(&rid).copied()).unwrap_or(v1)),
                    3 => {
                        let idx = usize::try_from(read_bitpacked(rec, 0, boff, bsiz)?).ok()?;
                        let o = idx.checked_mul(4)?;
                        let bytes = pallet_slices[fi].get(o..o.checked_add(4)?)?;
                        WdcVal::U32(u32::from_le_bytes(bytes.try_into().unwrap()))
                    }
                    4 => {
                        let idx = usize::try_from(read_bitpacked(rec, 0, boff, bsiz)?).ok()?;
                        let span = v3.checked_mul(4)?;
                        let base = idx.checked_mul(span)?;
                        let bytes = pallet_slices[fi].get(base..base.checked_add(span)?)?;
                        let mut arr = Vec::with_capacity(v3);
                        for chunk in bytes.chunks_exact(4) {
                            arr.push(u32::from_le_bytes(chunk.try_into().unwrap()));
                        }
                        WdcVal::U32Array(arr)
                    }
                    _ => return None,
                };
                vals.push(val);
            }
            rows.insert(rid, (vals, RowStrings { distance: str_off - ro, table }));
        }
        for j in 0..s_copy_cnt {
            let nid = u32_at(copy_off + j * 8)?;
            let oid = u32_at(copy_off + j * 8 + 4)?;
            let orig = rows.get(&oid)?.clone();
            rows.insert(nid, orig);
        }
    }

    if decoded_recs != rec_cnt {
        return None;
    }

    Some(Wdc5 { rows, parents })
}

fn array7_from_u32s(v: &[u32]) -> Option<[f64; 7]> {
    if v.len() < 7 {
        return None;
    }
    Some([
        f32_from_bits(v[0]),
        f32_from_bits(v[1]),
        f32_from_bits(v[2]),
        f32_from_bits(v[3]),
        f32_from_bits(v[4]),
        f32_from_bits(v[5]),
        f32_from_bits(v[6]),
    ])
}

fn array5_from_u32s(v: &[u32]) -> Option<[f64; 5]> {
    if v.len() < 5 {
        return None;
    }
    Some([
        f32_from_bits(v[0]),
        f32_from_bits(v[1]),
        f32_from_bits(v[2]),
        f32_from_bits(v[3]),
        f32_from_bits(v[4]),
    ])
}

/// Decode all 14 required WDC5 item tables from raw blobs; any missing or undecodable table fails the read.
pub(crate) fn decode_casc_tables(
    blobs: &HashMap<u32, Vec<u8>>,
    ver: Option<String>,
) -> (Option<CascTables>, Option<String>, Option<String>) {
    let parse = |name: &str| -> Result<Wdc5<'_>, String> {
        let &(_, fdid, thash) = CASC_TABLES
            .iter()
            .find(|&&(n, _, _)| n == name)
            .ok_or_else(|| format!("unknown CASC table {name}"))?;
        let blob = blobs
            .get(&fdid)
            .ok_or_else(|| format!("CASC table {name} (fdid {fdid}) missing"))?;
        read_wdc5(blob, thash)
            .ok_or_else(|| format!("CASC table {name} (fdid {fdid}) failed WDC5 decode"))
    };

    let mut tables = CascTables::default();

    let aloc = match parse("ArmorLocation") {
        Ok(v) => v,
        Err(e) => return (None, ver, Some(e)),
    };
    if aloc.rows.is_empty() {
        return (None, ver, Some("CASC table ArmorLocation has no records".into()));
    }
    for (inv, (vals, _)) in aloc.rows {
        let Some((a, b, c, d)) = (vals.len() >= 4).then(|| {
            Some((
                vals[0].as_u32()?,
                vals[1].as_u32()?,
                vals[2].as_u32()?,
                vals[3].as_u32()?,
            ))
        }).flatten() else {
            return (None, ver, Some("CASC table ArmorLocation has unexpected field layout".into()));
        };
        tables.armor_location.insert(
            i64::from(inv),
            [f32_from_bits(a), f32_from_bits(b), f32_from_bits(c), f32_from_bits(d)],
        );
    }

    let aq = match parse("ItemArmorQuality") {
        Ok(v) => v,
        Err(e) => return (None, ver, Some(e)),
    };
    if aq.rows.is_empty() {
        return (None, ver, Some("CASC table ItemArmorQuality has no records".into()));
    }
    for (ilvl, (vals, _)) in aq.rows {
        let Some(a7) = vals.first().and_then(|v| match v {
            WdcVal::U32Array(arr) => array7_from_u32s(arr),
            _ => None,
        }) else {
            return (None, ver, Some("CASC table ItemArmorQuality has unexpected field layout".into()));
        };
        tables.armor_quality.insert(i64::from(ilvl), a7);
    }

    let at = match parse("ItemArmorTotal") {
        Ok(v) => v,
        Err(e) => return (None, ver, Some(e)),
    };
    if at.rows.is_empty() {
        return (None, ver, Some("CASC table ItemArmorTotal has no records".into()));
    }
    for (ilvl, (vals, _)) in at.rows {
        let Some((a, b, c, d)) = (vals.len() >= 5).then(|| {
            Some((
                vals[1].as_u32()?,
                vals[2].as_u32()?,
                vals[3].as_u32()?,
                vals[4].as_u32()?,
            ))
        }).flatten() else {
            return (None, ver, Some("CASC table ItemArmorTotal has unexpected field layout".into()));
        };
        tables.armor_total.insert(
            i64::from(ilvl),
            [f32_from_bits(a), f32_from_bits(b), f32_from_bits(c), f32_from_bits(d)],
        );
    }

    let ash = match parse("ItemArmorShield") {
        Ok(v) => v,
        Err(e) => return (None, ver, Some(e)),
    };
    if ash.rows.is_empty() {
        return (None, ver, Some("CASC table ItemArmorShield has no records".into()));
    }
    for (ilvl, (vals, _)) in ash.rows {
        let Some(WdcVal::Bytes(raw)) = vals.first().filter(|v| matches!(v, WdcVal::Bytes(r) if r.len() >= 28)) else {
            return (None, ver, Some("CASC table ItemArmorShield has unexpected field layout".into()));
        };
        let mut a7 = [0.0f64; 7];
        for k in 0..7 {
            a7[k] = f32::from_le_bytes(raw[k * 4..k * 4 + 4].try_into().unwrap()) as f64;
        }
        tables.armor_shield.insert(i64::from(ilvl), a7);
    }

    for (key, tname) in [
        ("1h", "ItemDamageOneHand"),
        ("1hc", "ItemDamageOneHandCaster"),
        ("2h", "ItemDamageTwoHand"),
        ("2hc", "ItemDamageTwoHandCaster"),
        ("ranged", "ItemDamageRanged"),
        ("wand", "ItemDamageWand"),
        ("thrown", "ItemDamageThrown"),
    ] {
        let w = match parse(tname) {
            Ok(v) => v,
            Err(e) => return (None, ver, Some(e)),
        };
        if w.rows.is_empty() {
            return (None, ver, Some(format!("CASC table {tname} has no records")));
        }
        let mut map = HashMap::with_capacity(w.rows.len());
        for (ilvl, (vals, _)) in w.rows {
            let Some(a7) = vals.get(1).and_then(|v| match v {
                WdcVal::U32Array(arr) => array7_from_u32s(arr),
                _ => None,
            }) else {
                return (None, ver, Some(format!("CASC table {tname} has unexpected field layout")));
            };
            map.insert(i64::from(ilvl), a7);
        }
        tables.damage.insert(key.to_owned(), map);
    }

    let rpp = match parse("RandPropPoints") {
        Ok(v) => v,
        Err(e) => return (None, ver, Some(e)),
    };
    if rpp.rows.is_empty() {
        return (None, ver, Some("CASC table RandPropPoints has no records".into()));
    }
    for (ilvl, (vals, _)) in rpp.rows {
        let Some((e5, r5, u5)) = (match (vals.get(4), vals.get(5), vals.get(6)) {
            (Some(WdcVal::U32Array(e)), Some(WdcVal::U32Array(r)), Some(WdcVal::U32Array(u))) => {
                match (array5_from_u32s(e), array5_from_u32s(r), array5_from_u32s(u)) {
                    (Some(e5), Some(r5), Some(u5)) => Some((e5, r5, u5)),
                    _ => None,
                }
            }
            _ => None,
        }) else {
            return (None, ver, Some("CASC table RandPropPoints has unexpected field layout".into()));
        };
        tables.rand_prop_points.insert(i64::from(ilvl), [e5, r5, u5]);
    }

    let iset = match parse("ItemSet") {
        Ok(v) => v,
        Err(e) => return (None, ver, Some(e)),
    };
    if iset.rows.is_empty() {
        return (None, ver, Some("CASC table ItemSet has no records".into()));
    }
    let issp = match parse("ItemSetSpell") {
        Ok(v) => v,
        Err(e) => return (None, ver, Some(e)),
    };
    if issp.rows.is_empty() || issp.parents.is_empty() {
        return (None, ver, Some("CASC table ItemSetSpell has no records or parent links".into()));
    }
    let mut by_set: BTreeMap<u32, Vec<(u32, u32)>> = BTreeMap::new();
    for (rec_id, (vals, _)) in issp.rows {
        let (Some(sp), Some(th)) = (
            vals.get(1).and_then(WdcVal::as_u32),
            vals.get(3).and_then(WdcVal::as_u32),
        ) else {
            return (None, ver, Some("CASC table ItemSetSpell has unexpected field layout".into()));
        };
        if let Some(&sid) = issp.parents.get(&rec_id) {
            by_set.entry(sid).or_default().push((th & 0xFF, sp));
        }
    }
    for (sid, (vals, strings)) in iset.rows {
        let Some(WdcVal::Bytes(raw)) = vals.first().filter(|v| matches!(v, WdcVal::Bytes(r) if r.len() >= 4)) else {
            return (None, ver, Some("CASC table ItemSet has unexpected name field layout".into()));
        };
        let nm_off = u32::from_le_bytes(raw[0..4].try_into().unwrap()) as usize;
        let Some(nm) = strings.name(nm_off) else {
            return (None, ver, Some("CASC table ItemSet name outside section string table or unterminated".into()));
        };
        let Some(WdcVal::U32Array(arr)) = vals.get(4) else {
            return (None, ver, Some("CASC table ItemSet has unexpected members field layout".into()));
        };
        let members = arr.iter().copied().filter(|&x| x != 0).collect();
        let mut bonuses = by_set.remove(&sid).unwrap_or_default();
        bonuses.sort_unstable();
        tables.item_sets.insert(
            i64::from(sid),
            ItemSetDef {
                name: nm,
                members,
                bonuses,
            },
        );
    }

    (Some(tables), ver, None)
}

pub(crate) struct LoadedCasc {
    pub(crate) tables: Option<CascTables>,
    pub(crate) version: Option<String>,
    pub(crate) unread: Option<String>,
    pub(crate) absent: bool,
    pub(crate) cfg_stamp: super::FileStamp,
    pub(crate) idx_stamps: Vec<super::FileStamp>,
    pub(crate) ranges: Vec<CascRangeStamp>,
}

/// Load and decode all 14 client CASC WDC5 item tables from an already-read `.build.info` row,
/// returning stamps derived from the exact config/index/archive buffers decoded.
pub(crate) fn load_casc_tables_for(
    build_info: Option<&Path>,
    installed: Option<&gamedata::InstalledBuild>,
) -> LoadedCasc {
    let empty_stamp = super::file_stamp_meta(None);
    let (Some(build_info), Some(row)) = (build_info, installed) else {
        return LoadedCasc {
            tables: None,
            version: None,
            unread: Some("no active Forever install".into()),
            absent: true,
            cfg_stamp: empty_stamp,
            idx_stamps: Vec::new(),
            ranges: Vec::new(),
        };
    };
    let Some(root) = build_info.parent() else {
        return LoadedCasc {
            tables: None,
            version: None,
            unread: Some("no active Forever install".into()),
            absent: true,
            cfg_stamp: empty_stamp,
            idx_stamps: Vec::new(),
            ranges: Vec::new(),
        };
    };
    let data_dir = root.join("Data");
    let fdids: Vec<u32> = CASC_TABLES.iter().map(|&(_, fdid, _)| fdid).collect();
    let res = match read_casc_blobs_in(&data_dir, row.version.clone(), &row.build_key, &fdids) {
        Ok(res) => res,
        Err(exc) => {
            return LoadedCasc {
                tables: None,
                version: Some(row.version.clone()),
                unread: Some(format!("CASC read failed: {exc}")),
                absent: false,
                cfg_stamp: empty_stamp,
                idx_stamps: Vec::new(),
                ranges: Vec::new(),
            };
        }
    };
    if let Some(reason) = res.unread {
        return LoadedCasc {
            tables: None,
            version: res.version,
            unread: Some(reason),
            absent: false,
            cfg_stamp: res.cfg_stamp,
            idx_stamps: res.idx_stamps,
            ranges: Vec::new(),
        };
    }
    let (tables, ver, decode_unread) = decode_casc_tables(&res.blobs, res.version);
    if decode_unread.is_some() {
        return LoadedCasc {
            tables: None,
            version: ver,
            unread: decode_unread,
            absent: false,
            cfg_stamp: res.cfg_stamp,
            idx_stamps: res.idx_stamps,
            ranges: Vec::new(),
        };
    }
    LoadedCasc {
        tables,
        version: ver,
        unread: None,
        absent: false,
        cfg_stamp: res.cfg_stamp,
        idx_stamps: res.idx_stamps,
        ranges: res.ranges,
    }
}
