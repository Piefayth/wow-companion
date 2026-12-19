//! Fixed-record WDC5 tables, including palette, common and relationship data.
use super::{Content, Source, Storage};
use anyhow::{Context, Result, ensure};
use std::collections::HashMap;

#[derive(Clone, Debug)]
pub enum WdcVal {
    Bytes(Vec<u8>),
    U32(u32),
    I64(i64),
    U32Array(Vec<u32>),
}

impl WdcVal {
    pub fn as_u32(&self) -> Option<u32> {
        match *self {
            Self::U32(v) => Some(v),
            Self::I64(v) => Some(v as u32),
            _ => None,
        }
    }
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
    let mask = if bsiz == 128 {
        u128::MAX
    } else {
        (1u128 << bsiz) - 1
    };
    Some((chunk >> (boff % 8)) & mask)
}

#[derive(Clone)]
pub struct Row<'a> {
    pub id: Option<u32>,
    pub bytes: &'a [u8],
    pub values: Vec<WdcVal>,
    distance: usize,
    strings: &'a [u8],
}

impl<'a> Row<'a> {
    pub fn string(&self, field: usize) -> Result<&'a str> {
        let offset = u32::from_le_bytes(
            self.bytes
                .get(field..field + 4)
                .context("missing WDC5 string field")?
                .try_into()?,
        ) as usize;
        if offset == 0 {
            return Ok("");
        }
        let start = (field + offset)
            .checked_sub(self.distance)
            .context("invalid WDC5 string offset")?;
        let tail = self
            .strings
            .get(start..)
            .context("WDC5 string out of bounds")?;
        Ok(std::ffi::CStr::from_bytes_until_nul(tail)?.to_str()?)
    }
    pub fn short(&self, field: usize) -> u16 {
        u16::from_le_bytes(self.bytes[field..field + 2].try_into().unwrap())
    }
}

pub struct Wdc5<'a> {
    pub rows: Vec<(u32, Row<'a>)>,
    pub parents: HashMap<u32, u32>,
    layout: u32,
    stride: usize,
    locked: bool,
}

pub fn read_wdc5(b: &[u8], hash: u32) -> Option<Wdc5<'_>> {
    decode(b, hash).filter(|table| !table.locked)
}

impl<S: Source> Storage<S> {
    pub fn table(
        &self,
        fdid: u32,
        hash: u32,
        layout: u32,
        stride: usize,
        mut visit: impl FnMut(Row) -> Result<()>,
    ) -> Result<()> {
        let content = Self::read_with(&self.roots, fdid.into(), |k| self.by_ckey(k))?
            .with_context(|| format!("missing table {fdid}"))?;
        let bytes = match &content {
            Content::Complete(b) | Content::Sectioned(b) => b,
        };
        let table = decode(bytes, hash).with_context(|| format!("invalid WDC5 table {fdid}"))?;
        ensure!(
            table.layout == layout && table.stride == stride && !table.rows.is_empty(),
            "unexpected WDC5 layout for {fdid}"
        );
        ensure!(
            table.locked == matches!(content, Content::Sectioned(_)),
            "inconsistent WDC5 encryption for {fdid}"
        );
        for (_, row) in table.rows {
            visit(row)?;
        }
        Ok(())
    }
}

fn decode(b: &[u8], expected_hash: u32) -> Option<Wdc5<'_>> {
    if b.len() < 204 || &b[0..4] != b"WDC5" {
        return None;
    }
    let slice = |off: usize, len: usize| -> Option<&[u8]> {
        let end = off.checked_add(len)?;
        b.get(off..end)
    };
    let u16_at =
        |o: usize| -> Option<u16> { Some(u16::from_le_bytes(slice(o, 2)?.try_into().ok()?)) };
    let u32_at =
        |o: usize| -> Option<u32> { Some(u32::from_le_bytes(slice(o, 4)?.try_into().ok()?)) };
    let u64_at =
        |o: usize| -> Option<u64> { Some(u64::from_le_bytes(slice(o, 8)?.try_into().ok()?)) };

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
        secs.push((
            tact_key, file_off, s_recs, s_str_sz, s_id_sz, s_rel_sz, s_copy_cnt,
        ));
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

    let mut rows = Vec::new();
    let mut locked = false;
    let mut previous_strings = 0usize;
    let mut parents: HashMap<u32, u32> = HashMap::new();
    let mut decoded_recs = 0usize;

    for (tact_key, file_off, s_recs, s_str_sz, s_id_sz, s_rel_sz, s_copy_cnt) in secs {
        // Reject zero-width sections without an ID list: otherwise `s_recs` is completely unbounded by file bytes.
        if s_recs > 0 && rec_sz == 0 && (flags & 0x4) == 0 {
            return None;
        }
        // Offsets address all records followed by all string tables, including locked sections.
        let distance = rec_cnt
            .checked_sub(decoded_recs)?
            .checked_mul(rec_sz)?
            .checked_add(previous_strings)?;
        previous_strings = previous_strings.checked_add(s_str_sz)?;
        let first = decoded_recs;
        decoded_recs = decoded_recs.checked_add(s_recs)?;
        if decoded_recs > rec_cnt {
            return None;
        }
        let data_off = file_off;
        let recs_bytes = s_recs.checked_mul(rec_sz)?;
        slice(data_off, recs_bytes)?;
        let str_off = data_off.checked_add(recs_bytes)?;
        let table = slice(str_off, s_str_sz)?;
        let id_off = str_off.checked_add(s_str_sz)?;
        slice(id_off, s_id_sz)?;
        if tact_key != 0 {
            locked = true;
            continue;
        }
        let ids: Vec<u32> = if (flags & 0x4) != 0 {
            if s_recs.checked_mul(4)? != s_id_sz {
                return None;
            }
            let mut out = Vec::with_capacity(s_recs);
            for i in 0..s_recs {
                out.push(u32_at(id_off + i * 4)?);
            }
            out
        } else {
            (u32::try_from(first).ok()?..u32::try_from(decoded_recs).ok()?).collect()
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
                    2 => WdcVal::U32(
                        common_maps[fi]
                            .as_ref()
                            .and_then(|m| m.get(&rid).copied())
                            .unwrap_or(v1),
                    ),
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
            rows.push((
                rid,
                Row {
                    id: (flags & 4 != 0).then_some(rid),
                    bytes: rec,
                    values: vals,
                    distance: distance - r * rec_sz,
                    strings: table,
                },
            ));
        }
        if s_copy_cnt > 0 {
            let mut indices: HashMap<_, _> = rows
                .iter()
                .enumerate()
                .map(|(i, (id, _))| (*id, i))
                .collect();
            for j in 0..s_copy_cnt {
                let nid = u32_at(copy_off + j * 8)?;
                let oid = u32_at(copy_off + j * 8 + 4)?;
                let mut copy = rows[*indices.get(&oid)?].1.clone();
                copy.id = Some(nid);
                indices.insert(nid, rows.len());
                rows.push((nid, copy));
            }
        }
    }

    if decoded_recs != rec_cnt {
        return None;
    }

    Some(Wdc5 {
        rows,
        parents,
        locked,
        layout: u32_at(156)?,
        stride: rec_sz,
    })
}
