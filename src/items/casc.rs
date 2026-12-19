//! Census-specific projections of the installed item tables and their input stamps.
use serde::{Deserialize, Serialize};
use std::{
    cell::RefCell,
    collections::{BTreeMap, BTreeSet, HashMap},
    io,
    path::Path,
};
use wc_casc::{
    Build, Source, Storage,
    wdc5::{Wdc5, WdcVal, read_wdc5},
};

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

pub(super) fn verify_archive_ranges(root: &Path, ranges: &[CascRangeStamp]) -> bool {
    let mut files = wc_casc::ArchiveFiles::new(root);
    let mut buf = Vec::new();
    !ranges.is_empty()
        && ranges.iter().all(|r| {
            files.read(r.archive, r.offset, r.size, &mut buf).is_ok()
                && crc32fast::hash(&buf) == r.crc32
        })
}

#[derive(Default)]
struct Stamps {
    files: Vec<super::FileStamp>,
    ranges: RefCell<BTreeSet<CascRangeStamp>>,
}

impl Source for &mut Stamps {
    fn metadata(&mut self, path: &Path) -> io::Result<Vec<u8>> {
        let (data, stamp) = super::read_and_stamp(path)?;
        self.files.push(stamp);
        Ok(data)
    }

    fn archive(&self, archive: u32, offset: u64, bytes: &[u8]) {
        self.ranges.borrow_mut().insert(CascRangeStamp {
            archive,
            offset,
            size: bytes.len() as u32,
            crc32: crc32fast::hash(bytes),
        });
    }
}

#[derive(Debug)]
pub(super) struct Blobs {
    pub blobs: HashMap<u32, Vec<u8>>,
    pub cfg_stamp: super::FileStamp,
    pub idx_stamps: Vec<super::FileStamp>,
    pub ranges: Vec<CascRangeStamp>,
}

pub(super) fn read_tables(build: &Build, ids: impl IntoIterator<Item = u32>) -> io::Result<Blobs> {
    let mut stamps = Stamps::default();
    let storage = Storage::open(build, &mut stamps)
        .map_err(|e| e.downcast::<io::Error>().unwrap_or_else(io::Error::other))?;
    let mut blobs = HashMap::new();
    for id in ids {
        blobs.insert(id, storage.require(id).map_err(io::Error::other)?);
    }
    let mut files = stamps.files.into_iter();
    Ok(Blobs {
        blobs,
        cfg_stamp: files
            .next()
            .ok_or_else(|| io::Error::other("missing CASC config"))?,
        idx_stamps: files.collect(),
        ranges: stamps.ranges.into_inner().into_iter().collect(),
    })
}

fn floats<const N: usize>(values: &[WdcVal], field: usize) -> Option<[f64; N]> {
    let WdcVal::U32Array(data) = values.get(field)? else {
        return None;
    };
    Some(
        data.first_chunk::<N>()?
            .map(|bits| f32::from_bits(bits).into()),
    )
}

pub(super) fn decode_casc_tables(blobs: &HashMap<u32, Vec<u8>>) -> Result<CascTables, String> {
    let parse = |name: &str| -> Result<Wdc5<'_>, String> {
        let &(_, fdid, thash) = CASC_TABLES
            .iter()
            .find(|&&(n, _, _)| n == name)
            .ok_or_else(|| format!("unknown CASC table {name}"))?;
        let blob = blobs
            .get(&fdid)
            .ok_or_else(|| format!("CASC table {name} (fdid {fdid}) missing"))?;
        let table = read_wdc5(blob, thash)
            .ok_or_else(|| format!("CASC table {name} (fdid {fdid}) failed WDC5 decode"))?;
        if table.rows.is_empty() {
            return Err(format!("CASC table {name} has no records"));
        }
        Ok(table)
    };
    let mut tables = CascTables::default();
    for (name, start, dest) in [
        ("ArmorLocation", 0, &mut tables.armor_location),
        ("ItemArmorTotal", 1, &mut tables.armor_total),
    ] {
        for (id, row) in parse(name)?.rows {
            let mut data = [0.; 4];
            for (i, value) in data.iter_mut().enumerate() {
                let bits = row
                    .values
                    .get(start + i)
                    .and_then(WdcVal::as_u32)
                    .ok_or_else(|| format!("invalid {name} field {}", start + i))?;
                *value = f32::from_bits(bits).into();
            }
            dest.insert(i64::from(id), data);
        }
    }
    for (id, row) in parse("ItemArmorQuality")?.rows {
        tables.armor_quality.insert(
            i64::from(id),
            floats(&row.values, 0).ok_or("invalid ItemArmorQuality")?,
        );
    }
    for (id, row) in parse("ItemArmorShield")?.rows {
        let Some(WdcVal::Bytes(raw)) = row.values.first() else {
            return Err("invalid ItemArmorShield".into());
        };
        let mut data = [0.; 7];
        for (value, bytes) in data.iter_mut().zip(
            raw.get(..28)
                .ok_or("short ItemArmorShield")?
                .chunks_exact(4),
        ) {
            *value = f32::from_le_bytes(bytes.try_into().unwrap()).into();
        }
        tables.armor_shield.insert(i64::from(id), data);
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
        let mut map = HashMap::new();
        for (id, row) in parse(tname)?.rows {
            map.insert(
                i64::from(id),
                floats(&row.values, 1).ok_or_else(|| format!("invalid {tname}"))?,
            );
        }
        tables.damage.insert(key.to_owned(), map);
    }
    for (id, row) in parse("RandPropPoints")?.rows {
        let read = |i| floats(&row.values, i).ok_or("invalid RandPropPoints");
        tables
            .rand_prop_points
            .insert(i64::from(id), [read(4)?, read(5)?, read(6)?]);
    }
    let iset = parse("ItemSet")?;
    let issp = parse("ItemSetSpell")?;
    if issp.parents.is_empty() {
        return Err("CASC table ItemSetSpell has no parent links".into());
    }
    let mut by_set: BTreeMap<u32, Vec<(u32, u32)>> = BTreeMap::new();
    for (rec_id, row) in issp.rows {
        let vals = row.values;
        let (Some(sp), Some(th)) = (
            vals.get(1).and_then(WdcVal::as_u32),
            vals.get(3).and_then(WdcVal::as_u32),
        ) else {
            return Err("CASC table ItemSetSpell has unexpected field layout".into());
        };
        if let Some(&sid) = issp.parents.get(&rec_id) {
            by_set.entry(sid).or_default().push((th & 0xFF, sp));
        }
    }
    for (sid, row) in iset.rows {
        let vals = &row.values;
        let Ok(nm) = row.string(0) else {
            return Err(
                "CASC table ItemSet name outside section string table or unterminated".into(),
            );
        };
        let Some(WdcVal::U32Array(arr)) = vals.get(4) else {
            return Err("CASC table ItemSet has unexpected members field layout".into());
        };
        let members = arr.iter().copied().filter(|&x| x != 0).collect();
        let mut bonuses = by_set.remove(&sid).unwrap_or_default();
        bonuses.sort_unstable();
        tables.item_sets.insert(
            i64::from(sid),
            ItemSetDef {
                name: nm.to_owned(),
                members,
                bonuses,
            },
        );
    }

    Ok(tables)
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

pub(super) fn load(build: Option<&Build>) -> io::Result<LoadedCasc> {
    let Some(build) = build else {
        return Ok(LoadedCasc {
            tables: None,
            version: None,
            unread: Some("no active Forever install".into()),
            absent: true,
            cfg_stamp: super::file_stamp_meta(None),
            idx_stamps: vec![],
            ranges: vec![],
        });
    };
    let res = read_tables(build, CASC_TABLES.iter().map(|t| t.1))?;
    let tables = decode_casc_tables(&res.blobs).map_err(io::Error::other)?;
    Ok(LoadedCasc {
        tables: Some(tables),
        version: Some(build.version.clone()),
        unread: None,
        absent: false,
        cfg_stamp: res.cfg_stamp,
        idx_stamps: res.idx_stamps,
        ranges: res.ranges,
    })
}
