//! Compact binary cache for `PersistedCensus` (`%LOCALAPPDATA%\wow-companion\items\<build>.bin`).
//! Stores all 300k+ census rows, CASC tables, raw item effects and spell names (~20 MB on a full
//! Forever build) with a CRC32 payload integrity check, strict bounds checks and exact EOF check.

use std::{
    collections::{BTreeMap, HashMap},
    io,
};

use super::{
    CacheKey, FileStamp, Item, PersistedCensus, RawItemEffect, SourceInfo,
    casc::{CascRangeStamp, CascTables, ItemSetDef},
};

const MAGIC: &[u8; 4] = b"WCIC";
const FORMAT_VER: u32 = 3;
const HEADER_LEN: usize = 12; // 4 magic + 4 version + 4 payload crc32

struct Writer(Vec<u8>);

impl Writer {
    fn new() -> Self {
        let mut v = Vec::with_capacity(20 * 1024 * 1024);
        v.extend_from_slice(MAGIC);
        v.extend_from_slice(&FORMAT_VER.to_le_bytes());
        v.extend_from_slice(&0u32.to_le_bytes()); // CRC32 placeholder filled in finish()
        Self(v)
    }

    fn finish(mut self) -> Vec<u8> {
        let crc = crc32fast::hash(&self.0[HEADER_LEN..]);
        self.0[8..12].copy_from_slice(&crc.to_le_bytes());
        self.0
    }

    fn u8(&mut self, v: u8) {
        self.0.push(v);
    }

    fn u32(&mut self, v: u32) {
        self.0.extend_from_slice(&v.to_le_bytes());
    }

    fn u64(&mut self, v: u64) {
        self.0.extend_from_slice(&v.to_le_bytes());
    }

    fn i64(&mut self, v: i64) {
        self.0.extend_from_slice(&v.to_le_bytes());
    }

    fn i128(&mut self, v: i128) {
        self.0.extend_from_slice(&v.to_le_bytes());
    }

    fn f64(&mut self, v: f64) {
        self.0.extend_from_slice(&v.to_le_bytes());
    }

    fn str(&mut self, s: &str) {
        self.u32(s.len() as u32);
        self.0.extend_from_slice(s.as_bytes());
    }

    fn opt_str(&mut self, s: &Option<String>) {
        match s {
            Some(s) => {
                self.u8(1);
                self.str(s);
            }
            None => self.u8(0),
        }
    }

    fn opt_u32(&mut self, v: Option<u32>) {
        match v {
            Some(v) => {
                self.u8(1);
                self.u32(v);
            }
            None => self.u8(0),
        }
    }

    fn opt_u64(&mut self, v: Option<u64>) {
        match v {
            Some(v) => {
                self.u8(1);
                self.u64(v);
            }
            None => self.u8(0),
        }
    }

    fn opt_i128(&mut self, v: Option<i128>) {
        match v {
            Some(v) => {
                self.u8(1);
                self.i128(v);
            }
            None => self.u8(0),
        }
    }

    fn stamp(&mut self, st: &FileStamp) {
        self.str(&st.path);
        self.opt_u64(st.size);
        self.opt_i128(st.mtime_ns);
        self.opt_u32(st.crc32);
    }

    fn key(&mut self, k: &CacheKey) {
        self.u32(k.schema);
        self.str(&k.build);
        self.stamp(&k.cache);
        self.u32(k.probes.len() as u32);
        for p in &k.probes {
            self.stamp(p);
        }
        self.stamp(&k.dbd_item_sparse);
        self.stamp(&k.dbd_item);
        self.stamp(&k.build_info);
        self.stamp(&k.casc_config);
        self.u32(k.casc_indices.len() as u32);
        for p in &k.casc_indices {
            self.stamp(p);
        }
        self.u32(k.casc_ranges.len() as u32);
        for r in &k.casc_ranges {
            self.u32(r.archive);
            self.u64(r.offset);
            self.u32(r.size);
            self.u32(r.crc32);
        }
        self.stamp(&k.sparse_csv);
        self.stamp(&k.item_csv);
        self.stamp(&k.effect_csv);
        self.stamp(&k.x_effect_csv);
        self.stamp(&k.spell_name_csv);
    }

    fn item(&mut self, it: &Item) {
        self.u32(it.id);
        let state_code = match it.state.as_str() {
            "live" => 1,
            "refused" => 2,
            "silent" => 3,
            "shipped-unasked" => 4,
            "unknown" => 5,
            _ => 0,
        };
        self.u8(state_code);
        if state_code == 0 {
            self.str(&it.state);
        }
        self.str(&it.why);
        let nf_code = match it.name_from.as_deref() {
            None => 0,
            Some("server") => 1,
            Some("client") => 2,
            Some(_) => 3,
        };
        self.u8(nf_code);
        if nf_code == 3 {
            self.str(it.name_from.as_deref().unwrap());
        }

        // Bitmask of optional fields so empty probe-only rows take ~12 bytes total.
        let mut mask = 0u32;
        if it.name.is_some() { mask |= 1 << 0; }
        if it.quality.is_some() { mask |= 1 << 1; }
        if it.level.is_some() { mask |= 1 << 2; }
        if it.required_level.is_some() { mask |= 1 << 3; }
        if it.inventory.is_some() { mask |= 1 << 4; }
        if it.sell.is_some() { mask |= 1 << 5; }
        if it.buy.is_some() { mask |= 1 << 6; }
        if it.stack.is_some() { mask |= 1 << 7; }
        if it.bonding.is_some() { mask |= 1 << 8; }
        if it.skill.is_some() { mask |= 1 << 9; }
        if it.skill_rank.is_some() { mask |= 1 << 10; }
        if it.cls.is_some() { mask |= 1 << 11; }
        if it.sub.is_some() { mask |= 1 << 12; }
        if it.icon.is_some() { mask |= 1 << 13; }
        if it.delay.is_some() { mask |= 1 << 14; }
        if it.dmg_variance.is_some() { mask |= 1 << 15; }
        if it.dmg_type.is_some() { mask |= 1 << 16; }
        if it.item_set.is_some() { mask |= 1 << 17; }
        if it.container_slots.is_some() { mask |= 1 << 18; }
        if it.allowable_class.is_some() { mask |= 1 << 19; }
        if it.min_faction.is_some() { mask |= 1 << 20; }
        if it.min_reputation.is_some() { mask |= 1 << 21; }
        if it.start_quest.is_some() { mask |= 1 << 22; }
        if it.lock_id.is_some() { mask |= 1 << 23; }
        if it.max_count.is_some() { mask |= 1 << 24; }
        if it.limit_category.is_some() { mask |= 1 << 25; }
        if it.description.is_some() { mask |= 1 << 26; }
        if it.stat_allocs.is_some() { mask |= 1 << 27; }
        if it.sockets.is_some() { mask |= 1 << 28; }
        if it.flags.is_some() { mask |= 1 << 29; }
        self.u32(mask);

        if let Some(s) = &it.name { self.str(s); }
        for opt in [
            it.quality, it.level, it.required_level, it.inventory, it.sell, it.buy, it.stack,
            it.bonding, it.skill, it.skill_rank, it.cls, it.sub, it.icon, it.delay,
        ] {
            if let Some(v) = opt { self.i64(v); }
        }
        if let Some(v) = it.dmg_variance { self.f64(v); }
        for opt in [
            it.dmg_type, it.item_set, it.container_slots, it.allowable_class, it.min_faction,
            it.min_reputation, it.start_quest, it.lock_id, it.max_count, it.limit_category,
        ] {
            if let Some(v) = opt { self.i64(v); }
        }
        if let Some(s) = &it.description { self.str(s); }
        if let Some(allocs) = &it.stat_allocs {
            self.u32(allocs.len() as u32);
            for &(bt, pe, sp) in allocs {
                self.i64(bt);
                self.i64(pe);
                self.f64(sp);
            }
        }
        if let Some(socks) = &it.sockets {
            self.u32(socks.len() as u32);
            for &v in socks {
                self.i64(v);
            }
        }
        if let Some(fl) = &it.flags {
            for &v in fl {
                self.i64(v);
            }
        }
    }

    fn casc(&mut self, t: &CascTables) {
        self.u32(t.armor_location.len() as u32);
        for (&k, arr) in &t.armor_location {
            self.i64(k);
            for &v in arr { self.f64(v); }
        }
        self.u32(t.armor_quality.len() as u32);
        for (&k, arr) in &t.armor_quality {
            self.i64(k);
            for &v in arr { self.f64(v); }
        }
        self.u32(t.armor_total.len() as u32);
        for (&k, arr) in &t.armor_total {
            self.i64(k);
            for &v in arr { self.f64(v); }
        }
        self.u32(t.armor_shield.len() as u32);
        for (&k, arr) in &t.armor_shield {
            self.i64(k);
            for &v in arr { self.f64(v); }
        }
        self.u32(t.damage.len() as u32);
        for (name, map) in &t.damage {
            self.str(name);
            self.u32(map.len() as u32);
            for (&k, arr) in map {
                self.i64(k);
                for &v in arr { self.f64(v); }
            }
        }
        self.u32(t.rand_prop_points.len() as u32);
        for (&k, tiers) in &t.rand_prop_points {
            self.i64(k);
            for tier in tiers {
                for &v in tier { self.f64(v); }
            }
        }
        self.u32(t.item_sets.len() as u32);
        for (&k, def) in &t.item_sets {
            self.i64(k);
            self.str(&def.name);
            self.u32(def.members.len() as u32);
            for &m in &def.members { self.u32(m); }
            self.u32(def.bonuses.len() as u32);
            for &(th, sp) in &def.bonuses {
                self.u32(th);
                self.u32(sp);
            }
        }
    }
}

struct Reader<'a> {
    buf: &'a [u8],
    pos: usize,
}

impl<'a> Reader<'a> {
    fn new(buf: &'a [u8]) -> io::Result<Self> {
        if buf.len() < HEADER_LEN || &buf[0..4] != MAGIC {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "bad cache magic"));
        }
        let ver = u32::from_le_bytes(buf[4..8].try_into().unwrap());
        if ver != FORMAT_VER {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "cache format mismatch"));
        }
        let stored_crc = u32::from_le_bytes(buf[8..12].try_into().unwrap());
        let actual_crc = crc32fast::hash(&buf[HEADER_LEN..]);
        if stored_crc != actual_crc {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "cache payload CRC32 mismatch"));
        }
        Ok(Self { buf, pos: HEADER_LEN })
    }

    fn remaining(&self) -> usize {
        self.buf.len().saturating_sub(self.pos)
    }

    /// Read a u32 element count and validate that `count * min_elem_bytes` fits in remaining input
    /// BEFORE allocating capacity or looping.
    fn checked_count(&mut self, min_elem_bytes: usize) -> io::Result<usize> {
        let n = self.u32()? as usize;
        let need = n.checked_mul(min_elem_bytes).ok_or_else(|| {
            io::Error::new(io::ErrorKind::InvalidData, "cache count overflow")
        })?;
        if need > self.remaining() {
            return Err(io::Error::new(io::ErrorKind::UnexpectedEof, "cache count exceeds remaining bytes"));
        }
        Ok(n)
    }

    fn take(&mut self, n: usize) -> io::Result<&'a [u8]> {
        let end = self.pos.checked_add(n).ok_or_else(|| io::Error::new(io::ErrorKind::UnexpectedEof, "eof"))?;
        if end > self.buf.len() {
            return Err(io::Error::new(io::ErrorKind::UnexpectedEof, "eof"));
        }
        let s = &self.buf[self.pos..end];
        self.pos = end;
        Ok(s)
    }

    fn u8(&mut self) -> io::Result<u8> { Ok(self.take(1)?[0]) }
    fn u32(&mut self) -> io::Result<u32> { Ok(u32::from_le_bytes(self.take(4)?.try_into().unwrap())) }
    fn u64(&mut self) -> io::Result<u64> { Ok(u64::from_le_bytes(self.take(8)?.try_into().unwrap())) }
    fn i64(&mut self) -> io::Result<i64> { Ok(i64::from_le_bytes(self.take(8)?.try_into().unwrap())) }
    fn i128(&mut self) -> io::Result<i128> { Ok(i128::from_le_bytes(self.take(16)?.try_into().unwrap())) }
    fn f64(&mut self) -> io::Result<f64> { Ok(f64::from_le_bytes(self.take(8)?.try_into().unwrap())) }

    fn str(&mut self) -> io::Result<String> {
        let len = self.u32()? as usize;
        let bytes = self.take(len)?;
        std::str::from_utf8(bytes)
            .map(str::to_owned)
            .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e))
    }

    fn opt_str(&mut self) -> io::Result<Option<String>> {
        Ok(if self.u8()? != 0 { Some(self.str()?) } else { None })
    }

    fn opt_u32(&mut self) -> io::Result<Option<u32>> {
        Ok(if self.u8()? != 0 { Some(self.u32()?) } else { None })
    }

    fn opt_u64(&mut self) -> io::Result<Option<u64>> {
        Ok(if self.u8()? != 0 { Some(self.u64()?) } else { None })
    }

    fn opt_i128(&mut self) -> io::Result<Option<i128>> {
        Ok(if self.u8()? != 0 { Some(self.i128()?) } else { None })
    }

    fn stamp(&mut self) -> io::Result<FileStamp> {
        Ok(FileStamp {
            path: self.str()?,
            size: self.opt_u64()?,
            mtime_ns: self.opt_i128()?,
            crc32: self.opt_u32()?,
        })
    }

    fn stamp_vec(&mut self) -> io::Result<Vec<FileStamp>> {
        // Minimum encoded size of a FileStamp is 4 (len=0) + 1 + 1 + 1 = 7 bytes.
        let n = self.checked_count(7)?;
        let mut out = Vec::with_capacity(n);
        for _ in 0..n {
            out.push(self.stamp()?);
        }
        Ok(out)
    }

    fn casc_range_vec(&mut self) -> io::Result<Vec<CascRangeStamp>> {
        // Each CascRangeStamp is 4 (archive) + 8 (offset) + 4 (size) + 4 (crc32) = 20 bytes.
        let n = self.checked_count(20)?;
        let mut out = Vec::with_capacity(n);
        for _ in 0..n {
            out.push(CascRangeStamp {
                archive: self.u32()?,
                offset: self.u64()?,
                size: self.u32()?,
                crc32: self.u32()?,
            });
        }
        Ok(out)
    }

    fn key(&mut self) -> io::Result<CacheKey> {
        let schema = self.u32()?;
        let build = self.str()?;
        let cache = self.stamp()?;
        let probes = self.stamp_vec()?;
        Ok(CacheKey {
            schema,
            build,
            cache,
            probes,
            dbd_item_sparse: self.stamp()?,
            dbd_item: self.stamp()?,
            build_info: self.stamp()?,
            casc_config: self.stamp()?,
            casc_indices: self.stamp_vec()?,
            casc_ranges: self.casc_range_vec()?,
            sparse_csv: self.stamp()?,
            item_csv: self.stamp()?,
            effect_csv: self.stamp()?,
            x_effect_csv: self.stamp()?,
            spell_name_csv: self.stamp()?,
        })
    }

    fn item(&mut self) -> io::Result<Item> {
        let id = self.u32()?;
        let state = match self.u8()? {
            1 => "live".to_owned(),
            2 => "refused".to_owned(),
            3 => "silent".to_owned(),
            4 => "shipped-unasked".to_owned(),
            5 => "unknown".to_owned(),
            _ => self.str()?,
        };
        let why = self.str()?;
        let name_from = match self.u8()? {
            0 => None,
            1 => Some("server".to_owned()),
            2 => Some("client".to_owned()),
            _ => Some(self.str()?),
        };
        let mask = self.u32()?;
        let bit = |b: u32| (mask & (1 << b)) != 0;
        let name = if bit(0) { Some(self.str()?) } else { None };
        let quality = if bit(1) { Some(self.i64()?) } else { None };
        let level = if bit(2) { Some(self.i64()?) } else { None };
        let required_level = if bit(3) { Some(self.i64()?) } else { None };
        let inventory = if bit(4) { Some(self.i64()?) } else { None };
        let sell = if bit(5) { Some(self.i64()?) } else { None };
        let buy = if bit(6) { Some(self.i64()?) } else { None };
        let stack = if bit(7) { Some(self.i64()?) } else { None };
        let bonding = if bit(8) { Some(self.i64()?) } else { None };
        let skill = if bit(9) { Some(self.i64()?) } else { None };
        let skill_rank = if bit(10) { Some(self.i64()?) } else { None };
        let cls = if bit(11) { Some(self.i64()?) } else { None };
        let sub = if bit(12) { Some(self.i64()?) } else { None };
        let icon = if bit(13) { Some(self.i64()?) } else { None };
        let delay = if bit(14) { Some(self.i64()?) } else { None };
        let dmg_variance = if bit(15) { Some(self.f64()?) } else { None };
        let dmg_type = if bit(16) { Some(self.i64()?) } else { None };
        let item_set = if bit(17) { Some(self.i64()?) } else { None };
        let container_slots = if bit(18) { Some(self.i64()?) } else { None };
        let allowable_class = if bit(19) { Some(self.i64()?) } else { None };
        let min_faction = if bit(20) { Some(self.i64()?) } else { None };
        let min_reputation = if bit(21) { Some(self.i64()?) } else { None };
        let start_quest = if bit(22) { Some(self.i64()?) } else { None };
        let lock_id = if bit(23) { Some(self.i64()?) } else { None };
        let max_count = if bit(24) { Some(self.i64()?) } else { None };
        let limit_category = if bit(25) { Some(self.i64()?) } else { None };
        let description = if bit(26) { Some(self.str()?) } else { None };
        let stat_allocs = if bit(27) {
            let n = self.checked_count(24)?;
            let mut v = Vec::with_capacity(n);
            for _ in 0..n {
                v.push((self.i64()?, self.i64()?, self.f64()?));
            }
            Some(v)
        } else {
            None
        };
        let sockets = if bit(28) {
            let n = self.checked_count(8)?;
            let mut v = Vec::with_capacity(n);
            for _ in 0..n {
                v.push(self.i64()?);
            }
            Some(v)
        } else {
            None
        };
        let flags = if bit(29) {
            Some([self.i64()?, self.i64()?, self.i64()?, self.i64()?, self.i64()?])
        } else {
            None
        };
        Ok(Item {
            id,
            state,
            name,
            quality,
            level,
            required_level,
            inventory,
            sell,
            buy,
            stack,
            bonding,
            skill,
            skill_rank,
            cls,
            sub,
            icon,
            why,
            name_from,
            delay,
            dmg_variance,
            dmg_type,
            item_set,
            container_slots,
            allowable_class,
            min_faction,
            min_reputation,
            start_quest,
            lock_id,
            max_count,
            limit_category,
            description,
            stat_allocs,
            sockets,
            flags,
        })
    }

    fn casc(&mut self) -> io::Result<CascTables> {
        let mut t = CascTables::default();
        let n = self.checked_count(40)?;
        for _ in 0..n {
            let k = self.i64()?;
            t.armor_location.insert(k, [self.f64()?, self.f64()?, self.f64()?, self.f64()?]);
        }
        let n = self.checked_count(64)?;
        for _ in 0..n {
            let k = self.i64()?;
            t.armor_quality.insert(k, [self.f64()?, self.f64()?, self.f64()?, self.f64()?, self.f64()?, self.f64()?, self.f64()?]);
        }
        let n = self.checked_count(40)?;
        for _ in 0..n {
            let k = self.i64()?;
            t.armor_total.insert(k, [self.f64()?, self.f64()?, self.f64()?, self.f64()?]);
        }
        let n = self.checked_count(64)?;
        for _ in 0..n {
            let k = self.i64()?;
            t.armor_shield.insert(k, [self.f64()?, self.f64()?, self.f64()?, self.f64()?, self.f64()?, self.f64()?, self.f64()?]);
        }
        let nd = self.checked_count(8)?;
        for _ in 0..nd {
            let name = self.str()?;
            let nm = self.checked_count(64)?;
            let mut m = HashMap::with_capacity(nm);
            for _ in 0..nm {
                let k = self.i64()?;
                m.insert(k, [self.f64()?, self.f64()?, self.f64()?, self.f64()?, self.f64()?, self.f64()?, self.f64()?]);
            }
            t.damage.insert(name, m);
        }
        let n = self.checked_count(128)?;
        for _ in 0..n {
            let k = self.i64()?;
            let mut tiers = [[0.0; 5]; 3];
            for tier in &mut tiers {
                for slot in tier.iter_mut() {
                    *slot = self.f64()?;
                }
            }
            t.rand_prop_points.insert(k, tiers);
        }
        let n = self.checked_count(20)?;
        for _ in 0..n {
            let k = self.i64()?;
            let name = self.str()?;
            let nm = self.checked_count(4)?;
            let mut members = Vec::with_capacity(nm);
            for _ in 0..nm { members.push(self.u32()?); }
            let nb = self.checked_count(8)?;
            let mut bonuses = Vec::with_capacity(nb);
            for _ in 0..nb { bonuses.push((self.u32()?, self.u32()?)); }
            t.item_sets.insert(k, ItemSetDef { name, members, bonuses });
        }
        Ok(t)
    }
}

pub(crate) fn encode(p: &PersistedCensus) -> Vec<u8> {
    let mut w = Writer::new();
    w.key(&p.key);
    w.str(&p.source.client);
    w.opt_u32(p.source.cache_build);
    w.opt_str(&p.source.cache_time);
    w.opt_str(&p.source.cache_unread);
    w.opt_str(&p.source.probe_done);
    w.opt_str(&p.source.casc_version);
    w.opt_str(&p.source.casc_unread);
    w.u32(p.source.casc_tables as u32);
    w.u32(p.source.item_set_hotfixes as u32);
    w.u32(p.source.item_set_spell_hotfixes as u32);

    w.u32(p.rows.len() as u32);
    for it in p.rows.values() {
        w.item(it);
    }

    match &p.tables {
        Some(t) => {
            w.u8(1);
            w.casc(t);
        }
        None => w.u8(0),
    }

    w.u32(p.raw_effects.len() as u32);
    for eff in &p.raw_effects {
        w.opt_u32(eff.item_id);
        w.u32(eff.row.len() as u32);
        for (k, v) in &eff.row {
            w.str(k);
            w.str(v);
        }
    }

    w.u32(p.spell_names.len() as u32);
    for (&id, nm) in &p.spell_names {
        w.u32(id);
        w.str(nm);
    }

    w.finish()
}

pub(crate) fn decode_if_matching(
    buf: &[u8],
    expected_base: &CacheKey,
    verify_ranges: impl FnOnce(&[CascRangeStamp]) -> bool,
) -> io::Result<Option<PersistedCensus>> {
    let mut r = Reader::new(buf)?;
    let key = r.key()?;
    if !key.matches_base(expected_base) || !verify_ranges(&key.casc_ranges) {
        return Ok(None);
    }
    let source = SourceInfo {
        client: r.str()?,
        cache_build: r.opt_u32()?,
        cache_time: r.opt_str()?,
        cache_unread: r.opt_str()?,
        probe_done: r.opt_str()?,
        casc_version: r.opt_str()?,
        casc_unread: r.opt_str()?,
        casc_tables: r.u32()? as usize,
        item_set_hotfixes: r.u32()? as usize,
        item_set_spell_hotfixes: r.u32()? as usize,
    };

    // Minimum encoded size of an Item is 4 (id) + 1 (state) + 4 (why len) + 1 (name_from) + 4 (mask) = 14 bytes.
    let n_rows = r.checked_count(14)?;
    let mut rows = BTreeMap::new();
    for _ in 0..n_rows {
        let it = r.item()?;
        rows.insert(it.id, it);
    }

    let tables = if r.u8()? != 0 { Some(r.casc()?) } else { None };

    // Minimum encoded size of RawItemEffect is 1 (opt_u32 tag) + 4 (n_cols) = 5 bytes.
    let n_eff = r.checked_count(5)?;
    let mut raw_effects = Vec::with_capacity(n_eff);
    for _ in 0..n_eff {
        let item_id = r.opt_u32()?;
        let n_cols = r.checked_count(8)?;
        let mut row = BTreeMap::new();
        for _ in 0..n_cols {
            let k = r.str()?;
            let v = r.str()?;
            row.insert(k, v);
        }
        raw_effects.push(RawItemEffect { item_id, row });
    }

    // Minimum encoded size of a spell_names entry is 4 (id) + 4 (str len) = 8 bytes.
    let n_sp = r.checked_count(8)?;
    let mut spell_names = HashMap::with_capacity(n_sp);
    for _ in 0..n_sp {
        let id = r.u32()?;
        let nm = r.str()?;
        spell_names.insert(id, nm);
    }

    if r.pos != r.buf.len() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            format!("cache has {} trailing bytes", r.buf.len() - r.pos),
        ));
    }

    Ok(Some(PersistedCensus {
        key,
        rows,
        tables,
        source,
        raw_effects,
        spell_names,
    }))
}
