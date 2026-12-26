//! Walking-map addon serializer & unpacker (`addon/WowCompanion_Walk<map>*`).
use anyhow::{Context, Result, ensure};
use base64::{Engine as _, engine::general_purpose::STANDARD as B64};
use flate2::{Compression, read::ZlibDecoder, write::ZlibEncoder};
use mlua::{Lua, Table};
use rayon::prelude::*;
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, HashSet};
use std::io::{Read, Write};
use std::path::Path;

use crate::bake::{A_WATER, NVP};
use crate::bound::{self, Bound, UNREACHED};
use crate::mesh::{self, Adt, CELLS, Mesh};
use crate::places::{self, PlaceContacts};

// Maximum emitted ASCII Lua source per synchronous addon load, including LF.
pub const FILE: usize = 384 << 10;
// Bytes of raw data per zlib+base64 piece when a blob exceeds this.
pub const CHUNK: usize = 64 << 10;
// Two-direction landmarks of the bound (K backward + K forward = 16 uint16/node).
pub const MARKS: usize = 8;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Blob {
    Single(String),
    Multi(Vec<String>),
}

impl Blob {
    pub fn pieces(&self) -> Vec<&str> {
        match self {
            Blob::Single(s) => vec![s.as_str()],
            Blob::Multi(v) => v.iter().map(String::as_str).collect(),
        }
    }

    pub fn to_lua_literal(&self) -> String {
        match self {
            Blob::Single(s) => format!("\"{s}\""),
            Blob::Multi(v) => {
                let mut out = String::with_capacity(v.iter().map(|s| s.len() + 3).sum::<usize>() + 2);
                out.push('{');
                for (i, s) in v.iter().enumerate() {
                    if i > 0 {
                        out.push(',');
                    }
                    out.push('"');
                    out.push_str(s);
                    out.push('"');
                }
                out.push('}');
                out
            }
        }
    }

    pub fn decode(&self) -> Result<Vec<u8>> {
        let mut out = Vec::new();
        for p in self.pieces() {
            let comp = B64.decode(p.as_bytes()).context("base64 decode blob")?;
            let mut dec = ZlibDecoder::new(comp.as_slice());
            dec.read_to_end(&mut out).context("zlib decompress blob")?;
        }
        Ok(out)
    }
}

pub fn compress_text(b: &[u8]) -> String {
    let mut enc = ZlibEncoder::new(Vec::new(), Compression::best());
    enc.write_all(b).unwrap();
    let comp = enc.finish().unwrap();
    B64.encode(comp)
}

pub fn chunked(b: &[u8], chunk: usize) -> Blob {
    if chunk == 0 || b.len() <= chunk {
        Blob::Single(compress_text(b))
    } else {
        Blob::Multi(b.chunks(chunk).map(compress_text).collect())
    }
}

pub fn planes_u16(vals: &[u16]) -> Vec<u8> {
    let n = vals.len();
    let mut out = vec![0u8; n * 2];
    for (i, &v) in vals.iter().enumerate() {
        let b = v.to_le_bytes();
        out[i] = b[0];
        out[n + i] = b[1];
    }
    out
}

pub fn planes_u32(vals: &[u32]) -> Vec<u8> {
    let n = vals.len();
    let mut out = vec![0u8; n * 4];
    for (i, &v) in vals.iter().enumerate() {
        let b = v.to_le_bytes();
        out[i] = b[0];
        out[n + i] = b[1];
        out[2 * n + i] = b[2];
        out[3 * n + i] = b[3];
    }
    out
}

#[inline]
pub fn zigzag16(val: i64) -> u16 {
    let s = ((val + 32768) & 0xFFFF) - 32768;
    (((s << 1) ^ (s >> 63)) & 0xFFFF) as u16
}

#[inline]
pub fn unzigzag16(u: u16) -> i64 {
    let u = u as i64;
    (u >> 1) ^ -(u & 1)
}

fn per_poly_delta(poly: &[i64], vals: &[i64]) -> Vec<i64> {
    let n = vals.len();
    let mut out = vec![0i64; n];
    if n > 0 {
        out[0] = vals[0];
        for i in 1..n {
            out[i] = if poly[i] == poly[i - 1] {
                vals[i] - vals[i - 1]
            } else {
                vals[i]
            };
        }
    }
    out
}

fn per_poly_undelta(poly: &[i64], deltas: &[i64], mask_u16: bool) -> Vec<i64> {
    let n = deltas.len();
    let mut out = vec![0i64; n];
    let mut acc = 0i64;
    for i in 0..n {
        if i == 0 || poly[i] != poly[i - 1] {
            acc = deltas[i];
        } else {
            acc += deltas[i];
        }
        out[i] = if mask_u16 { acc & 0xFFFF } else { acc };
    }
    out
}

/// The Morton code of a vertex's (vx, vz): the pack's vertex order.
pub fn morton(x: i32, z: i32) -> i64 {
    let mut out = 0i64;
    for bit in 0..11 {
        out |= (((x as i64 >> bit) & 1) << (2 * bit)) | (((z as i64 >> bit) & 1) << (2 * bit + 1));
    }
    out
}

pub struct OrderedAdt {
    pub verts: Vec<[i32; 3]>,
    pub polys: Vec<[i32; NVP]>,
    pub po: Vec<usize>,
    pub turn: Vec<usize>,
}

/// Renumber ADT vertices in Morton order and polygons rolled to least vertex and lexicographically sorted.
pub fn order(a: &Adt) -> OrderedAdt {
    let nv = a.verts.len();
    let mut vo: Vec<usize> = (0..nv).collect();
    // Stable sort by (morton(vx, vz), vy), matching np.lexsort((v[:, 1], morton(v[:, 0], v[:, 2])))
    vo.sort_by_key(|&i| (morton(a.verts[i][0], a.verts[i][2]), a.verts[i][1]));

    let mut new_v = vec![0i32; nv];
    for (new_idx, &old_idx) in vo.iter().enumerate() {
        new_v[old_idx] = new_idx as i32;
    }

    let mut p_rolled: Vec<[i32; NVP]> = Vec::with_capacity(a.m);
    let mut turn = vec![0usize; a.m];
    for i in 0..a.m {
        let n = a.count[i];
        let mut row = [-1i32; NVP];
        for j in 0..n {
            row[j] = new_v[a.poly[i][j] as usize];
        }
        let min_pos = (0..n).min_by_key(|&j| row[j]).unwrap_or(0);
        turn[i] = min_pos;
        let mut rolled = [-1i32; NVP];
        for j in 0..n {
            rolled[j] = row[(j + min_pos) % n];
        }
        p_rolled.push(rolled);
    }

    let mut po: Vec<usize> = (0..a.m).collect();
    po.sort_by(|&i, &j| p_rolled[i].cmp(&p_rolled[j]));

    let verts = vo.iter().map(|&i| a.verts[i]).collect();
    let polys = po.iter().map(|&i| p_rolled[i]).collect();
    OrderedAdt {
        verts,
        polys,
        po,
        turn,
    }
}

/// Shared-vertex rule on ordered polygons `P`: edge `a -> c` pairs with the first edge `c -> a` by `(poly, edge)`.
pub fn paired(polys: &[[i32; NVP]]) -> Vec<[[i32; 2]; NVP]> {
    let m = polys.len();
    let mut edges: Vec<(i64, usize, usize)> = Vec::new();
    let mut raw_edges: Vec<(usize, usize, i32, i32)> = Vec::new();
    for (i, p) in polys.iter().enumerate() {
        let n = p.iter().filter(|&&v| v >= 0).count();
        for j in 0..n {
            let a = p[j];
            let c = p[(j + 1) % n];
            let key = (a as i64) * 65536 + (c as i64);
            edges.push((key, i, j));
            raw_edges.push((i, j, a, c));
        }
    }
    edges.sort_unstable();
    let mut out = vec![[[-1i32; 2]; NVP]; m];
    for (i, j, a, c) in raw_edges {
        let target = (c as i64) * 65536 + (a as i64);
        let pos = edges.partition_point(|&(k, _, _)| k < target);
        if pos < edges.len() && edges[pos].0 == target {
            out[i][j] = [edges[pos].1 as i32, edges[pos].2 as i32];
        }
    }
    out
}

/// `A.nei` in `order()`'s numbers: `(m, NVP, 2)` `(neighbor_poly, neighbor_edge)` or `[-1, -1]`.
pub fn across(a: &Adt, po: &[usize], turn: &[usize]) -> Result<Vec<[[i32; 2]; NVP]>> {
    let mut new_p = vec![0usize; a.m];
    for (ni, &oi) in po.iter().enumerate() {
        new_p[oi] = ni;
    }
    let mut out = vec![[[-1i32; 2]; NVP]; a.m];
    // Map (p, q) -> list of edge indices j on p leading to q (in ascending j order)
    let mut back_edges: std::collections::HashMap<(usize, usize), Vec<usize>> =
        std::collections::HashMap::new();
    for i in 0..a.m {
        for j in 0..a.count[i] {
            let q = a.nei[i][j];
            if q >= 0 {
                back_edges.entry((i, q as usize)).or_default().push(j);
            }
        }
    }
    for i in 0..a.m {
        let ni = new_p[i];
        let cnt_i = a.count[i];
        let turn_i = turn[i];
        for j in 0..cnt_i {
            let q_raw = a.nei[i][j];
            if q_raw < 0 {
                continue;
            }
            let q = q_raw as usize;
            let list = back_edges
                .get(&(q, i))
                .context("an edge joined one way only")?;
            let mut r = list[0];
            if list.len() > 1 {
                let (va, vc) = a.edge(i, j);
                for &cand_r in list {
                    let (vu, vw) = a.edge(q, cand_r);
                    if vu[0] == vc[0] && vu[2] == vc[2] && vw[0] == va[0] && vw[2] == va[2] {
                        r = cand_r;
                    }
                }
            }
            let new_j = (j + cnt_i - turn_i) % cnt_i;
            let cnt_q = a.count[q];
            let new_r = (r + cnt_q - turn[q]) % cnt_q;
            out[ni][new_j] = [new_p[q] as i32, new_r as i32];
        }
    }
    Ok(out)
}

pub fn takeoff(verts: &[[i32; 3]], polys: &[[i32; NVP]], i: usize, edge: usize, slot: usize) -> (f64, f64) {
    let n = polys[i].iter().filter(|&&v| v >= 0).count();
    let a = verts[polys[i][edge] as usize];
    let b = verts[polys[i][(edge + 1) % n] as usize];
    let ex = (b[0] - a[0]) as f64;
    let ez = (b[2] - a[2]) as f64;
    let slots = ((ex * ex + ez * ez).sqrt() * 2.0 / mesh::spacing_cells() as f64)
        .ceil()
        .max(1.0);
    let t = (slot as f64 + 0.5) / slots;
    (a[0] as f64 + t * ex, a[2] as f64 + t * ez)
}

#[derive(Clone, Debug)]
pub struct TileInput {
    pub verts: Vec<[i32; 3]>,
    pub polys: Vec<[i32; NVP]>,
    pub water: Vec<bool>,
    pub base: i64,
    pub drops: Vec<[i64; 7]>, // [poly, edge, slot, dx, dz, lp, list_kind]
    pub comps: Vec<u32>,
    pub storeys: Vec<u32>,
    pub nei: Vec<[[i32; 2]; NVP]>,
    pub regs: Vec<u16>,
    pub srows: Vec<[i64; 6]>, // [border, poly, edge, lo, hi, across_poly]
    pub slab: Vec<Vec<u16>>,  // pts x (2*K)
    pub grows: Vec<[i64; 5]>, // [poly, edge, code, lq, arc]
    pub glab: Vec<Vec<u16>>,  // ng x (2*K)
    pub ipolys: Vec<i64>,
    pub ilab: Vec<Vec<u16>>,  // ni x K
    pub k: usize,
}

pub fn tile_bytes(t: &TileInput) -> Result<Vec<u8>> {
    let nv = t.verts.len();
    let np = t.polys.len();
    ensure!(nv <= 65535 && np <= 65535, "more than 65535 vertices or polygons in an ADT");

    // the ADT's (component, storey) pairs, and each polygon's
    let pairs: Vec<(u32, u32)> = t.comps.iter().copied().zip(t.storeys.iter().copied()).collect();
    let mut table = pairs.clone();
    table.sort_unstable();
    table.dedup();
    let local: Vec<u16> = pairs
        .iter()
        .map(|c| table.binary_search(c).unwrap() as u16)
        .collect();
    let cu: Vec<u32> = table.iter().map(|c| c.0).collect();
    let su: Vec<u32> = table.iter().map(|c| c.1).collect();

    let count: Vec<usize> = t
        .polys
        .iter()
        .map(|p| p.iter().filter(|&&v| v >= 0).count())
        .collect();
    let kinds: Vec<u8> = (0..np)
        .map(|i| ((count[i] - 3) as u8) | if t.water[i] { 4 } else { 0 })
        .collect();
    let first: Vec<i64> = t.polys.iter().map(|p| p[0] as i64).collect();
    let mut others: Vec<u16> = Vec::new();
    for i in 0..np {
        let f = t.polys[i][0];
        for j in 1..count[i] {
            others.push(((t.polys[i][j] - f) & 0xFFFF) as u16);
        }
    }

    let mut lists: [Vec<[i64; 7]>; 3] = [Vec::new(), Vec::new(), Vec::new()];
    for &d in &t.drops {
        lists[d[6] as usize].push(d);
    }

    let pair = paired(&t.polys);
    let mut jp: Vec<u16> = Vec::new();
    let mut jj: Vec<u8> = Vec::new();
    let mut jq: Vec<u16> = Vec::new();
    let mut jr: Vec<u8> = Vec::new();
    for i in 0..np {
        for j in 0..NVP {
            if t.nei[i][j] != pair[i][j] {
                jp.push(i as u16);
                jj.push(j as u8);
                jq.push((t.nei[i][j][0] + 1) as u16);
                jr.push((t.nei[i][j][1] & 0xFF) as u8);
            }
        }
    }

    for n in [t.srows.len(), t.grows.len(), jp.len(), t.ipolys.len()] {
        ensure!(
            n <= 65535,
            "more than 65535 seams, drop groups, joins or incoming landings in an ADT"
        );
    }

    let mut out = Vec::new();
    for v in [
        nv as u16,
        np as u16,
        cu.len() as u16,
        jp.len() as u16,
        t.srows.len() as u16,
        t.grows.len() as u16,
        t.ipolys.len() as u16,
    ] {
        out.extend_from_slice(&v.to_le_bytes());
    }
    out.extend_from_slice(&(t.base as i32).to_le_bytes());
    for list in &lists {
        out.extend_from_slice(&(list.len() as u32).to_le_bytes());
    }

    // verts: vx (0), vz (2), vy (1)
    for c in [0usize, 2, 1] {
        let mut zz = Vec::with_capacity(nv);
        let mut prev = 0i64;
        for v in &t.verts {
            let cur = v[c] as i64;
            zz.push(zigzag16(cur - prev));
            prev = cur;
        }
        out.extend_from_slice(&planes_u16(&zz));
    }

    out.extend_from_slice(&kinds);
    let mut first_d = Vec::with_capacity(np);
    let mut prev_f = 0i64;
    for &f in &first {
        first_d.push(((f - prev_f) & 0xFFFF) as u16);
        prev_f = f;
    }
    out.extend_from_slice(&planes_u16(&first_d));
    out.extend_from_slice(&planes_u16(&others));
    out.extend_from_slice(&planes_u16(&local));
    out.extend_from_slice(&planes_u32(&cu));
    out.extend_from_slice(&planes_u32(&su));
    out.extend_from_slice(&planes_u16(&t.regs));

    for list in &lists {
        if list.is_empty() {
            continue;
        }
        let n = list.len();
        let poly_col: Vec<i64> = list.iter().map(|d| d[0]).collect();
        let mut poly_d = Vec::with_capacity(n);
        let mut prev_p = 0i64;
        for &p in &poly_col {
            poly_d.push(((p - prev_p) & 0xFFFF) as u16);
            prev_p = p;
        }
        out.extend_from_slice(&planes_u16(&poly_d));
        for d in list {
            out.push(d[1] as u8);
        }
        for d in list {
            out.push(d[2] as u8);
        }
        for col_idx in [3usize, 4, 5] {
            let vals: Vec<i64> = list.iter().map(|d| d[col_idx]).collect();
            let deltas = per_poly_delta(&poly_col, &vals);
            let zz: Vec<u16> = deltas.into_iter().map(zigzag16).collect();
            out.extend_from_slice(&planes_u16(&zz));
        }
    }

    out.extend_from_slice(&planes_u16(&jp));
    out.extend_from_slice(&jj);
    out.extend_from_slice(&planes_u16(&jq));
    out.extend_from_slice(&jr);

    if !t.srows.is_empty() {
        for r in &t.srows {
            out.push(r[0] as u8);
        }
        let sp: Vec<u16> = t.srows.iter().map(|r| r[1] as u16).collect();
        out.extend_from_slice(&planes_u16(&sp));
        for r in &t.srows {
            out.push(r[2] as u8);
        }
        let slo: Vec<u16> = t.srows.iter().map(|r| r[3] as u16).collect();
        out.extend_from_slice(&planes_u16(&slo));
        for r in &t.srows {
            out.push((r[4] - r[3]) as u8);
        }
        let sq: Vec<u16> = t.srows.iter().map(|r| r[5] as u16).collect();
        out.extend_from_slice(&planes_u16(&sq));
        for col in 0..(2 * t.k) {
            let mut zz = Vec::with_capacity(t.slab.len());
            let mut prev = 0i64;
            for row in &t.slab {
                let cur = row[col] as i64;
                zz.push(zigzag16(cur - prev));
                prev = cur;
            }
            out.extend_from_slice(&planes_u16(&zz));
        }
    }

    if !t.grows.is_empty() {
        for r in &t.grows {
            ensure!(r[4] <= 255, "a drop group's arc of more than 255 yards");
        }
        let mut gp = Vec::with_capacity(t.grows.len());
        let mut prev = 0i64;
        for r in &t.grows {
            gp.push(((r[0] - prev) & 0xFFFF) as u16);
            prev = r[0];
        }
        out.extend_from_slice(&planes_u16(&gp));
        for r in &t.grows {
            out.push(r[1] as u8);
        }
        for r in &t.grows {
            out.push(r[2] as u8);
        }
        let glq: Vec<u16> = t.grows.iter().map(|r| r[3] as u16).collect();
        out.extend_from_slice(&planes_u16(&glq));
        for r in &t.grows {
            out.push(r[4] as u8);
        }
        for col in 0..(2 * t.k) {
            let mut zz = Vec::with_capacity(t.glab.len());
            let mut prev = 0i64;
            for row in &t.glab {
                let cur = row[col] as i64;
                zz.push(zigzag16(cur - prev));
                prev = cur;
            }
            out.extend_from_slice(&planes_u16(&zz));
        }
    }

    if !t.ipolys.is_empty() {
        let mut ip = Vec::with_capacity(t.ipolys.len());
        let mut prev = 0i64;
        for &p in &t.ipolys {
            ip.push(((p - prev) & 0xFFFF) as u16);
            prev = p;
        }
        out.extend_from_slice(&planes_u16(&ip));
        for col in 0..t.k {
            let mut zz = Vec::with_capacity(t.ilab.len());
            let mut prev = 0i64;
            for row in &t.ilab {
                let cur = row[col] as i64;
                zz.push(zigzag16(cur - prev));
                prev = cur;
            }
            out.extend_from_slice(&planes_u16(&zz));
        }
    }

    Ok(out)
}

/// The ADT's detail meshes in packed polygon order: per polygon its vertex and triangle counts (a byte each:
/// rcBuildPolyMeshDetail holds a polygon's at MAX_VERTS 127 and MAX_TRIS 255, and its triangles' corners are bytes;
/// its own vertices come first, so at least 3), then the vertices' x and z (float32 planes) and heights (uint16 voxels
/// over the base), then the triangles' corners.
pub fn detail_bytes(a: &Adt, po: &[usize]) -> Result<Vec<u8>> {
    let np = po.len();
    let mut nv = Vec::with_capacity(np);
    let mut nt = Vec::with_capacity(np);
    let mut vx_bits: Vec<u32> = Vec::new();
    let mut vz_bits: Vec<u32> = Vec::new();
    let mut vy_u16: Vec<u16> = Vec::new();
    let mut ta: Vec<u8> = Vec::new();
    let mut tb: Vec<u8> = Vec::new();
    let mut tc: Vec<u8> = Vec::new();

    for &i in po {
        let (v, t) = a.detail_slice(i);
        ensure!(v.len() <= 255 && t.len() <= 255, "a polygon's detail past Recast's own limits");
        nv.push(v.len() as u8);
        nt.push(t.len() as u8);
        for vert in v {
            vx_bits.push(vert[0].to_bits());
            vz_bits.push(vert[2].to_bits());
            vy_u16.push(((vert[1] as i64) & 0xFFFF) as u16);
        }
        for tri in t {
            ta.push(tri[0]);
            tb.push(tri[1]);
            tc.push(tri[2]);
        }
    }

    let mut out = Vec::with_capacity(np * 2 + vx_bits.len() * 10 + ta.len() * 3);
    out.extend_from_slice(&nv);
    out.extend_from_slice(&nt);
    out.extend_from_slice(&planes_u32(&vx_bits));
    out.extend_from_slice(&planes_u32(&vz_bits));
    out.extend_from_slice(&planes_u16(&vy_u16));
    out.extend_from_slice(&ta);
    out.extend_from_slice(&tb);
    out.extend_from_slice(&tc);
    Ok(out)
}

#[derive(Debug)]
pub struct UnpackedTile {
    pub verts: Vec<[i32; 3]>,
    pub polys: Vec<[i32; NVP]>,
    pub water: Vec<bool>,
    pub comps: Vec<u32>,
    pub storeys: Vec<u32>,
    pub base: i64,
    pub drops: Vec<[i64; 7]>,
    pub nei: Vec<[[i32; 2]; NVP]>,
    pub regs: Vec<u16>,
    pub srows: Vec<[i64; 6]>,
    pub slab: Vec<Vec<u16>>,
    pub grows: Vec<[i64; 5]>,
    pub glab: Vec<Vec<u16>>,
    pub ipolys: Vec<i64>,
    pub ilab: Vec<Vec<u16>>,
}

pub fn unpack_tile(b: &[u8], k: usize) -> Result<UnpackedTile> {
    ensure!(b.len() >= 30, "truncated tile header");
    let u16_at = |o: usize| u16::from_le_bytes(b[o..o + 2].try_into().unwrap()) as usize;
    let nv = u16_at(0);
    let npl = u16_at(2);
    let nc = u16_at(4);
    let nj = u16_at(6);
    let ns = u16_at(8);
    let ng = u16_at(10);
    let ni = u16_at(12);
    let base = i32::from_le_bytes(b[14..18].try_into().unwrap()) as i64;
    let counts = [
        u32::from_le_bytes(b[18..22].try_into().unwrap()) as usize,
        u32::from_le_bytes(b[22..26].try_into().unwrap()) as usize,
        u32::from_le_bytes(b[26..30].try_into().unwrap()) as usize,
    ];
    let mut at = 30usize;

    let take = |at: &mut usize, count: usize, width: usize| -> Result<Vec<i64>> {
        ensure!(*at + width * count <= b.len(), "truncated tile planes");
        let mut out = vec![0i64; count];
        for w in 0..width {
            let off = *at + w * count;
            for i in 0..count {
                out[i] |= (b[off + i] as i64) << (8 * w);
            }
        }
        *at += width * count;
        Ok(out)
    };
    let delta = |at: &mut usize, count: usize| -> Result<Vec<i64>> {
        let raw = take(at, count, 2)?;
        let mut acc = 0i64;
        Ok(raw
            .into_iter()
            .map(|v| {
                acc = (acc + v) & 0xFFFF;
                acc
            })
            .collect())
    };
    let zdelta = |at: &mut usize, count: usize| -> Result<Vec<i64>> {
        let raw = take(at, count, 2)?;
        let mut acc = 0i64;
        Ok(raw
            .into_iter()
            .map(|v| {
                acc = (acc + unzigzag16(v as u16)) & 0xFFFF;
                acc
            })
            .collect())
    };

    let vx = zdelta(&mut at, nv)?;
    let vz = zdelta(&mut at, nv)?;
    let vy = zdelta(&mut at, nv)?;
    let verts: Vec<[i32; 3]> = (0..nv)
        .map(|i| [vx[i] as i32, vy[i] as i32, vz[i] as i32])
        .collect();

    let kinds = take(&mut at, npl, 1)?;
    let count: Vec<usize> = kinds.iter().map(|&v| ((v & 3) + 3) as usize).collect();
    let water: Vec<bool> = kinds.iter().map(|&v| (v & 4) != 0).collect();
    let first = delta(&mut at, npl)?;
    let total_others: usize = count.iter().map(|&c| c - 1).sum();
    let others = take(&mut at, total_others, 2)?;
    let mut polys = vec![[-1i32; NVP]; npl];
    let mut oi = 0usize;
    for i in 0..npl {
        polys[i][0] = first[i] as i32;
        for j in 1..count[i] {
            polys[i][j] = ((first[i] + others[oi]) & 0xFFFF) as i32;
            oi += 1;
        }
    }
    let local = take(&mut at, npl, 2)?;
    let cu = take(&mut at, nc, 4)?;
    let su = take(&mut at, nc, 4)?;
    let comps: Vec<u32> = local.iter().map(|&l| cu[l as usize] as u32).collect();
    let storeys: Vec<u32> = local.iter().map(|&l| su[l as usize] as u32).collect();
    let regs: Vec<u16> = take(&mut at, npl, 2)?.into_iter().map(|v| v as u16).collect();

    let mut drops = Vec::new();
    for (cross, &n) in counts.iter().enumerate() {
        if n > 0 {
            let poly = delta(&mut at, n)?;
            let edge = take(&mut at, n, 1)?;
            let slot = take(&mut at, n, 1)?;
            let dx_d: Vec<i64> = take(&mut at, n, 2)?.into_iter().map(|u| unzigzag16(u as u16)).collect();
            let dz_d: Vec<i64> = take(&mut at, n, 2)?.into_iter().map(|u| unzigzag16(u as u16)).collect();
            let lq_d: Vec<i64> = take(&mut at, n, 2)?.into_iter().map(|u| unzigzag16(u as u16)).collect();
            let dx = per_poly_undelta(&poly, &dx_d, false);
            let dz = per_poly_undelta(&poly, &dz_d, false);
            let lq = per_poly_undelta(&poly, &lq_d, true);
            for i in 0..n {
                drops.push([poly[i], edge[i], slot[i], dx[i], dz[i], lq[i], cross as i64]);
            }
        }
    }

    let mut nei = paired(&polys);
    let jp = take(&mut at, nj, 2)?;
    let jj = take(&mut at, nj, 1)?;
    let jq = take(&mut at, nj, 2)?;
    let jr = take(&mut at, nj, 1)?;
    for i in 0..nj {
        let q = jq[i] - 1;
        nei[jp[i] as usize][jj[i] as usize] = [q as i32, if q < 0 { -1 } else { jr[i] as i32 }];
    }

    let mut srows = Vec::with_capacity(ns);
    let mut slab = Vec::new();
    if ns > 0 {
        let dr = take(&mut at, ns, 1)?;
        let sp = take(&mut at, ns, 2)?;
        let se = take(&mut at, ns, 1)?;
        let lo = take(&mut at, ns, 2)?;
        let ln = take(&mut at, ns, 1)?;
        let sq = take(&mut at, ns, 2)?;
        let mut pts = 0usize;
        for i in 0..ns {
            srows.push([dr[i], sp[i], se[i], lo[i], lo[i] + ln[i], sq[i]]);
            pts += bound::crossings(0, ln[i] as i32);
        }
        slab = vec![vec![0u16; 2 * k]; pts];
        for col in 0..(2 * k) {
            let vals = zdelta(&mut at, pts)?;
            for (i, v) in vals.into_iter().enumerate() {
                slab[i][col] = v as u16;
            }
        }
    }

    let mut grows = Vec::with_capacity(ng);
    let mut glab = Vec::new();
    if ng > 0 {
        let gp = delta(&mut at, ng)?;
        let ge = take(&mut at, ng, 1)?;
        let gc = take(&mut at, ng, 1)?;
        let gq = take(&mut at, ng, 2)?;
        let ga = take(&mut at, ng, 1)?;
        for i in 0..ng {
            grows.push([gp[i], ge[i], gc[i], gq[i], ga[i]]);
        }
        glab = vec![vec![0u16; 2 * k]; ng];
        for col in 0..(2 * k) {
            let vals = zdelta(&mut at, ng)?;
            for (i, v) in vals.into_iter().enumerate() {
                glab[i][col] = v as u16;
            }
        }
    }

    let mut ipolys = Vec::new();
    let mut ilab = Vec::new();
    if ni > 0 {
        ipolys = delta(&mut at, ni)?;
        ilab = vec![vec![0u16; k]; ni];
        for col in 0..k {
            let vals = zdelta(&mut at, ni)?;
            for (i, v) in vals.into_iter().enumerate() {
                ilab[i][col] = v as u16;
            }
        }
    }

    ensure!(at == b.len(), "an ADT's bytes are not the shape its counts say ({at} vs {})", b.len());
    Ok(UnpackedTile {
        verts,
        polys,
        water,
        comps,
        storeys,
        base,
        drops,
        nei,
        regs,
        srows,
        slab,
        grows,
        glab,
        ipolys,
        ilab,
    })
}

pub fn unpack_detail(b: &[u8], count: usize) -> Result<Vec<(Vec<[f64; 3]>, Vec<[usize; 3]>)>> {
    ensure!(b.len() >= 2 * count, "truncated detail header");
    let nv: Vec<usize> = b[0..count].iter().map(|&v| v as usize).collect();
    let nt: Vec<usize> = b[count..2 * count].iter().map(|&v| v as usize).collect();
    let e: usize = nv.iter().sum();
    let t: usize = nt.iter().sum();
    let mut at = 2 * count;
    ensure!(at + 10 * e + 3 * t == b.len(), "a detail mesh's bytes are not the shape its counts say");

    let mut take_u32 = |n: usize| -> Vec<u32> {
        let mut out = vec![0u32; n];
        for k in 0..4 {
            let off = at + k * n;
            for i in 0..n {
                out[i] |= (b[off + i] as u32) << (8 * k);
            }
        }
        at += 4 * n;
        out
    };
    let vx_raw = take_u32(e);
    let vz_raw = take_u32(e);
    let mut vy_raw = vec![0u16; e];
    for k in 0..2 {
        let off = at + k * e;
        for i in 0..e {
            vy_raw[i] |= (b[off + i] as u16) << (8 * k);
        }
    }
    at += 2 * e;
    let ta = &b[at..at + t];
    let tb = &b[at + t..at + 2 * t];
    let tc = &b[at + 2 * t..at + 3 * t];

    let mut out = Vec::with_capacity(count);
    let mut vo = 0usize;
    let mut to = 0usize;
    for i in 0..count {
        let mut verts = Vec::with_capacity(nv[i]);
        for j in 0..nv[i] {
            let idx = vo + j;
            verts.push([
                f32::from_bits(vx_raw[idx]) as f64,
                vy_raw[idx] as f64,
                f32::from_bits(vz_raw[idx]) as f64,
            ]);
        }
        vo += nv[i];
        let mut tris = Vec::with_capacity(nt[i]);
        for j in 0..nt[i] {
            let idx = to + j;
            tris.push([ta[idx] as usize, tb[idx] as usize, tc[idx] as usize]);
        }
        to += nt[i];
        out.push((verts, tris));
    }
    Ok(out)
}

pub struct PackHead {
    pub reach: Blob,
    pub drops: Blob,
    pub components: usize,
    pub polygons: usize,
    pub marks: usize,
    pub detail: BTreeMap<(i32, i32), Blob>,
    pub places: Option<PlaceContacts>,
    pub places_raw: Option<String>,
}

/// Piece i (from 1) of ADT key's detail bytes in the map's `detail` table (Walk.lua's detailStep): one id an ADT a
/// piece, whatever the pieces.
pub fn piece_id(key: i32, i: usize) -> i64 {
    i as i64 * 4096 + key as i64
}

/// Which part holds each ADT's tile: a uint16 a key (0: none), the map's `parts`.
pub fn parts_dir_blob(which: &[u16]) -> String {
    compress_text(&which.iter().flat_map(|p| p.to_le_bytes()).collect::<Vec<u8>>())
}

/// Each ADT's detail pieces' parts, the map's `details`: uint16 key, uint16 pieces, a uint16 part a piece.
pub fn details_dir_blob(parts: &BTreeMap<(i32, i32), Vec<u16>>) -> Result<String> {
    let mut ordered: Vec<(&(i32, i32), &Vec<u16>)> = parts.iter().collect();
    ordered.sort_by_key(|&(&(tx, ty), _)| ty * 64 + tx);
    let mut out = Vec::new();
    for (&(tx, ty), list) in ordered {
        let n = u16::try_from(list.len()).context("an ADT's detail in more pieces than two bytes count")?;
        out.extend_from_slice(&((ty * 64 + tx) as u16).to_le_bytes());
        out.extend_from_slice(&n.to_le_bytes());
        for p in list {
            out.extend_from_slice(&p.to_le_bytes());
        }
    }
    Ok(compress_text(&out))
}

pub fn fill_memory_map(
    lua: &Lua,
    map_id: u32,
    tiles: &BTreeMap<(i32, i32), Blob>,
    head: &PackHead,
) -> Result<()> {
    let mut directory = vec![0u16; 4096];
    let rows = lua.create_table()?;
    let detail_tbl = lua.create_table()?;
    let mut holds: BTreeMap<(i32, i32), Vec<u16>> = BTreeMap::new();

    let blob_to_lua = |b: &Blob| -> mlua::Result<mlua::Value> {
        match b {
            Blob::Single(s) => Ok(mlua::Value::String(lua.create_string(s)?)),
            Blob::Multi(v) => {
                let t = lua.create_table()?;
                for (i, s) in v.iter().enumerate() {
                    t.set(i + 1, s.as_str())?;
                }
                Ok(mlua::Value::Table(t))
            }
        }
    };

    for (&(tx, ty), blob) in tiles {
        let key = (ty * 64 + tx) as usize;
        directory[key] = 1;
        rows.set(key, blob_to_lua(blob)?)?;
    }
    for (&(tx, ty), blob) in &head.detail {
        let pieces = blob.pieces();
        for (i, piece) in pieces.iter().enumerate() {
            detail_tbl.set(piece_id(ty * 64 + tx, i + 1), *piece)?;
        }
        holds.insert((tx, ty), vec![1u16; pieces.len()]);
    }

    let map_tbl = lua.create_table()?;
    map_tbl.set("reach", blob_to_lua(&head.reach)?)?;
    map_tbl.set("drops", head.drops.pieces())?;
    map_tbl.set("dropsIn", vec![1u16; head.drops.pieces().len()])?;
    map_tbl.set("marks", head.marks)?;
    map_tbl.set("parts", parts_dir_blob(&directory))?;
    map_tbl.set("tiles", rows)?;
    map_tbl.set("detail", detail_tbl)?;
    map_tbl.set("details", details_dir_blob(&holds)?)?;

    let maps: Table = lua.load("return WC.Travel.Maps").eval()?;
    maps.set(map_id, map_tbl)?;
    Ok(())
}

pub fn fixed_contacts(
    checkout: &Path,
    map_id: u32,
    tiles: &BTreeMap<(i32, i32), Blob>,
    head: &mut PackHead,
) -> Result<()> {
    let lua = places::walker(checkout, None)?;
    fill_memory_map(&lua, map_id, tiles, head)?;
    let contacts = places::contacts(&lua, map_id)?;
    let mut seeds = HashSet::new();
    for (pid, &(_, _, z, ref comps)) in &contacts {
        ensure!(z.is_some() && !comps.is_empty(), "unresolved stop {pid} on map {map_id}");
        for &c in comps {
            seeds.insert(c);
        }
    }
    let drops_raw = head.drops.decode()?;
    let n_edges = drops_raw.len() / 8;
    let mut edges = Vec::with_capacity(n_edges);
    for i in 0..n_edges {
        let mut a = 0u32;
        let mut b = 0u32;
        for k in 0..4 {
            a |= (drops_raw[k * n_edges + i] as u32) << (8 * k);
            b |= (drops_raw[(4 + k) * n_edges + i] as u32) << (8 * k);
        }
        edges.push((a, b));
    }
    let reach_len = head.reach.decode()?.len();
    let reach = mesh::directed_reach(reach_len, &edges, &seeds);
    head.reach = chunked(&reach, CHUNK);
    head.places = Some(contacts);
    Ok(())
}

/// Serialize a joined mesh into compressed tile + detail blobs and map header.
pub fn pack(
    checkout: &Path,
    m: &Mesh,
    k: usize,
    verbose: bool,
    existing_bound: Option<&Bound>,
) -> Result<(BTreeMap<(i32, i32), Blob>, PackHead)> {
    let owned_bound;
    let b = match existing_bound {
        Some(eb) => eb,
        None => {
            owned_bound = bound::labels(m, k, verbose)?;
            &owned_bound
        }
    };

    let mut used = vec![false; m.n_comp];
    for &c in &m.comp {
        used[c as usize] = true;
    }
    let mut number = vec![0u32; m.n_comp];
    let mut next_num = 0u32;
    for i in 0..m.n_comp {
        if used[i] {
            number[i] = next_num;
            next_num += 1;
        }
    }

    // Order each non-empty ADT in parallel
    let ordered_vec: Vec<Option<(OrderedAdt, Vec<usize>)>> = m
        .adts
        .par_iter()
        .map(|a| {
            if a.m == 0 {
                return None;
            }
            let ord = order(a);
            let mut renum = vec![0usize; a.m];
            for (ni, &oi) in ord.po.iter().enumerate() {
                renum[oi] = ni;
            }
            Some((ord, renum))
        })
        .collect();

    // Group drops by takeoff ADT index (preserving order)
    let mut drops_by_adt: Vec<Vec<usize>> = vec![Vec::new(); m.keys.len()];
    for (idx, d) in m.drops.iter().enumerate() {
        drops_by_adt[d.take_adt].push(idx);
    }

    // Seams per ADT from both sides: (border, poly, edge, lo, hi, across_poly, across_adt_idx, first_label_row, n_pts)
    type SideRow = (u8, usize, usize, i32, i32, usize, usize, usize, usize);
    let mut sides: Vec<Vec<SideRow>> = vec![Vec::new(); m.keys.len()];
    for (&(k_coord, ax), rows) in &m.seams {
        let ki = m.index[&k_coord];
        let nk = if ax == 0 {
            (k_coord.0 - 1, k_coord.1)
        } else {
            (k_coord.0, k_coord.1 - 1)
        };
        let nki = m.index[&nk];
        let Some(firsts) = b.seams.get(&(k_coord, ax)) else {
            continue;
        };
        for (row, &f) in rows.iter().zip(firsts) {
            let pts = bound::crossings(row.lo, row.hi);
            sides[ki].push((
                if ax == 0 { 2 } else { 4 },
                row.a_poly,
                row.a_edge,
                row.lo,
                row.hi,
                row.b_poly,
                nki,
                f,
                pts,
            ));
            sides[nki].push((
                if ax == 0 { 1 } else { 3 },
                row.b_poly,
                row.b_edge,
                row.lo,
                row.hi,
                row.a_poly,
                ki,
                f,
                pts,
            ));
        }
    }

    // Cross-ADT drop groups indexed by takeoff ADT and by landing ADT
    let mut cross_by_take: Vec<Vec<usize>> = vec![Vec::new(); m.keys.len()];
    let mut cross_by_land: Vec<Vec<usize>> = vec![Vec::new(); m.keys.len()];
    for (gi, g) in b.groups.iter().enumerate() {
        if g.take_adt != g.land_adt {
            cross_by_take[g.take_adt].push(gi);
            cross_by_land[g.land_adt].push(gi);
        }
    }

    // Encode + zlib-compress every ADT tile and detail mesh in parallel!
    let encoded: Vec<Result<Option<((i32, i32), Blob, Blob)>>> = (0..m.keys.len())
        .into_par_iter()
        .map(|ki| {
            let Some((ref ord, ref renum_k)) = ordered_vec[ki] else {
                return Ok(None);
            };
            let key = m.keys[ki];
            let a = &m.adts[ki];
            let v = &ord.verts;
            let p_arr = &ord.polys;
            let po = &ord.po;
            let turn = &ord.turn;

            // Drops for this ADT
            let mut drop_rows: Vec<[i64; 7]> = Vec::with_capacity(drops_by_adt[ki].len());
            for &di in &drops_by_adt[ki] {
                let d = m.drops[di];
                let p = renum_k[d.take_poly];
                let e = (d.edge + a.count[d.take_poly] - turn[d.take_poly]) % a.count[d.take_poly];
                let (tx, tz) = takeoff(v, p_arr, p, e, d.slot);
                let lk = m.keys[d.land_adt];
                let cx = (d.lx as f64).floor() as i64 + (key.0 - lk.0) as i64 * CELLS as i64;
                let cz = (d.lz as f64).floor() as i64 + (key.1 - lk.1) as i64 * CELLS as i64;
                let lp = ordered_vec[d.land_adt].as_ref().unwrap().1[d.land_poly] as i64;
                let lr = b.reg[d.land_adt][d.land_poly];
                let where_list = if d.land_adt != ki {
                    2i64
                } else if b.reg[ki][d.take_poly] != lr {
                    1i64
                } else {
                    0i64
                };
                // Put `where_list` first for dedup/sort matching pack.py lines 518-521
                drop_rows.push([
                    where_list,
                    p as i64,
                    e as i64,
                    d.slot as i64,
                    cx - tx.floor() as i64,
                    cz - tz.floor() as i64,
                    lp,
                ]);
            }
            drop_rows.sort_unstable();
            drop_rows.dedup();
            // Rotate `where_list` to column 6
            for r in &mut drop_rows {
                let w = r[0];
                r[0] = r[1];
                r[1] = r[2];
                r[2] = r[3];
                r[3] = r[4];
                r[4] = r[5];
                r[5] = r[6];
                r[6] = w;
            }

            // Seams sorted by (border, lo, new_poly)
            let mut my_sides = sides[ki].clone();
            my_sides.sort_by_key(|r| (r.0, r.3, renum_k[r.1]));
            let mut srows = Vec::with_capacity(my_sides.len());
            let mut slab = Vec::new();
            for (dr, i, j, lo, hi, q, nki, f, pts) in my_sides {
                let new_i = renum_k[i] as i64;
                let new_j = ((j + a.count[i] - turn[i]) % a.count[i]) as i64;
                let new_q = ordered_vec[nki].as_ref().unwrap().1[q] as i64;
                srows.push([dr as i64, new_i, new_j, lo as i64, hi as i64, new_q]);
                for pt in f..(f + pts) {
                    let mut row = Vec::with_capacity(2 * k);
                    row.extend_from_slice(&b.labels[pt * k..(pt + 1) * k]);
                    row.extend_from_slice(&b.flabels[pt * k..(pt + 1) * k]);
                    slab.push(row);
                }
            }

            // Cross-ADT drop groups
            let g_indices = &cross_by_take[ki];
            let mut grows_with_lab: Vec<([i64; 5], Vec<u16>)> = Vec::with_capacity(g_indices.len());
            for &gi in g_indices {
                let g = b.groups[gi];
                let lk = m.keys[g.land_adt];
                let code = ((lk.0 - key.0 + 1) * 3 + (lk.1 - key.1 + 1)) as i64;
                let new_gp = renum_k[g.take_poly] as i64;
                let new_ge = ((g.edge + a.count[g.take_poly] - turn[g.take_poly]) % a.count[g.take_poly]) as i64;
                let new_lq = ordered_vec[g.land_adt].as_ref().unwrap().1[g.land_poly] as i64;
                let w = b.w_d[gi];
                let mut lab = Vec::with_capacity(2 * k);
                let lb_off = (b.ns + gi) * k;
                for c in 0..k {
                    let val = b.labels[lb_off + c];
                    lab.push(if val == UNREACHED {
                        UNREACHED
                    } else {
                        (val as i64 - w) as u16
                    });
                }
                let lf_off = (b.ns + b.lnode[gi]) * k;
                lab.extend_from_slice(&b.flabels[lf_off..lf_off + k]);
                grows_with_lab.push(([new_gp, new_ge, code, new_lq, w], lab));
            }
            // Stable sort by (poly, edge, code, lq), matching np.lexsort([grows[:, c] for c in (3, 2, 1, 0)])
            grows_with_lab.sort_by_key(|(r, _)| (r[0], r[1], r[2], r[3]));
            let (grows, glab): (Vec<[i64; 5]>, Vec<Vec<u16>>) = grows_with_lab.into_iter().unzip();

            // Incoming cross-ADT landing polygons
            let ig = &cross_by_land[ki];
            let mut ipolys = Vec::new();
            let mut ilab = Vec::new();
            if !ig.is_empty() {
                let mut lnodes: Vec<usize> = ig.iter().map(|&gi| b.lnode[gi]).collect();
                lnodes.sort_unstable();
                lnodes.dedup();
                let mut pairs: Vec<(i64, usize)> = lnodes
                    .into_iter()
                    .map(|ln| {
                        let old_q = b.lpoly[ln] - m.offset[ki];
                        (renum_k[old_q] as i64, ln)
                    })
                    .collect();
                pairs.sort_by_key(|&(nq, _)| nq);
                for (nq, ln) in pairs {
                    ipolys.push(nq);
                    let off = (b.ns + ln) * k;
                    ilab.push(b.flabels[off..off + k].to_vec());
                }
            }

            let water: Vec<bool> = po.iter().map(|&i| a.area[i] == A_WATER).collect();
            let comps: Vec<u32> = po
                .iter()
                .map(|&i| number[m.comp[m.offset[ki] + i] as usize])
                .collect();
            let storeys: Vec<u32> = po.iter().map(|&i| m.storey[m.offset[ki] + i]).collect();
            let regs: Vec<u16> = po.iter().map(|&i| b.reg[ki][i] as u16).collect();
            let nei = across(a, po, turn)?;

            let body = tile_bytes(&TileInput {
                verts: v.clone(),
                polys: p_arr.clone(),
                water,
                base: a.base,
                drops: drop_rows,
                comps,
                storeys,
                nei,
                regs,
                srows,
                slab,
                grows,
                glab,
                ipolys,
                ilab,
                k,
            })?;
            let det = detail_bytes(a, po)?;
            Ok(Some((key, chunked(&body, CHUNK), chunked(&det, CHUNK))))
        })
        .collect();

    let mut out_tiles = BTreeMap::new();
    let mut out_detail = BTreeMap::new();
    for item in encoded {
        if let Some((key, tb, db)) = item? {
            out_tiles.insert(key, tb);
            out_detail.insert(key, db);
        }
    }

    let reach_used: Vec<u8> = m
        .reach
        .iter()
        .enumerate()
        .filter_map(|(i, &r)| if used[i] { Some(r) } else { None })
        .collect();
    let drop_a: Vec<u32> = m.comp_drops.iter().map(|&(a, _)| number[a as usize]).collect();
    let drop_b: Vec<u32> = m.comp_drops.iter().map(|&(_, b)| number[b as usize]).collect();
    let mut drops_bytes = planes_u32(&drop_a);
    drops_bytes.extend_from_slice(&planes_u32(&drop_b));

    let mut head = PackHead {
        reach: chunked(&reach_used, CHUNK),
        drops: chunked(&drops_bytes, CHUNK),
        components: next_num as usize,
        polygons: *m.offset.last().unwrap_or(&0),
        marks: k,
        detail: out_detail,
        places: None,
        places_raw: None,
    };
    if let Some(map_id) = m.map_id {
        fixed_contacts(checkout, map_id, &out_tiles, &mut head)?;
    }
    Ok((out_tiles, head))
}

pub fn map_name(map_id: u32) -> String {
    match map_id {
        0 => "the Eastern Kingdoms".to_string(),
        1 => "Kalimdor".to_string(),
        2991 => "Zephras Isle".to_string(),
        other => format!("map {other}"),
    }
}

pub fn addon_name(map_id: u32, part: Option<usize>) -> String {
    match part {
        None => format!("WowCompanion_Walk{map_id}"),
        Some(p) => format!("WowCompanion_Walk{map_id}_{p}"),
    }
}

fn toc_source(title: &str, notes: &str, needs: &str, files: &[&str]) -> String {
    let mut lines = vec![
        "## Interface: 16001".to_string(),
        format!("## Title: {title}"),
        format!("## Notes: {notes}"),
        "## Group: WowCompanion".to_string(),
        "## LoadOnDemand: 1".to_string(),
        format!("## Dependencies: {needs}"),
        "## Author: WoW Companion".to_string(),
        String::new(),
    ];
    for f in files {
        lines.push((*f).to_string());
    }
    lines.join("\n") + "\n"
}

pub fn places_lua(map_id: u32, place_comps: Option<&PlaceContacts>) -> String {
    let Some(map) = place_comps else {
        return String::new();
    };
    if map.is_empty() {
        return String::new();
    }
    let mut entries = Vec::with_capacity(map.len());
    for (pid, &(x, y, z, ref comps)) in map {
        let mut vals = vec![format!("{x}"), format!("{y}")];
        match z {
            None => vals.push("false".to_string()),
            Some(zv) => vals.push(format!("{zv}")),
        }
        for &c in comps {
            vals.push(c.to_string());
        }
        entries.push(format!("[\"{pid}\"]={{{}}}", vals.join(",")));
    }
    format!("WC.Travel.Maps[{map_id}].places={{{}}}\n", entries.join(","))
}

pub fn dataset_fingerprint(
    tiles: &BTreeMap<(i32, i32), Blob>,
    detail: &BTreeMap<(i32, i32), Blob>,
) -> Result<String> {
    let mut digest = Sha256::new();
    for (&(tx, ty), t_blob) in tiles {
        let mut raw = t_blob.decode()?;
        if let Some(d_blob) = detail.get(&(tx, ty)) {
            raw.extend_from_slice(&d_blob.decode()?);
        }
        digest.update([tx as u8, ty as u8]);
        let h = Sha256::digest(&raw);
        digest.update(h);
    }
    let out = digest.finalize();
    let mut hex = String::with_capacity(64);
    for b in out {
        use std::fmt::Write;
        let _ = write!(hex, "{b:02x}");
    }
    Ok(hex)
}

/// What a line of a part holds: an ADT's tile, a piece of its detail, or a piece of the map's component drops.
enum Row {
    Tile(i32, i32),
    Detail(i32, i32),
    Drops,
}

/// The map's lines dealt into parts of at most FILE bytes: each ADT's tile, then its detail pieces; the component
/// drops' pieces last.
pub struct Layout {
    pub preamble: String,
    pub parts: Vec<Vec<String>>,
    /// the part holding each ADT's tile (by key), and each ADT's detail pieces' parts
    pub which: Vec<u16>,
    pub holds: BTreeMap<(i32, i32), Vec<u16>>,
    /// the part holding each piece of the component drops
    pub drops: Vec<u16>,
    pub tile_bytes: usize,
    pub detail_bytes: usize,
}

pub fn layout(map_id: u32, tiles: &BTreeMap<(i32, i32), Blob>, head: &PackHead) -> Result<Layout> {
    let preamble = format!("local M=WC.Travel.Maps[{map_id}] local T,D=M.tiles,M.detail
");
    let mut ordered: Vec<((i32, i32), &Blob)> = tiles.iter().map(|(&k, v)| (k, v)).collect();
    ordered.sort_by_key(|&((tx, ty), _)| ty * 64 + tx);

    let mut lines: Vec<(Row, String)> = Vec::new();
    for ((tx, ty), blob) in ordered {
        let key = ty * 64 + tx;
        lines.push((Row::Tile(tx, ty), format!("T[{key}]={}
", blob.to_lua_literal())));
        if let Some(d_blob) = head.detail.get(&(tx, ty)) {
            for (i, piece) in d_blob.pieces().into_iter().enumerate() {
                lines.push((Row::Detail(tx, ty), format!("D[{}]=\"{piece}\"
", piece_id(key, i + 1))));
            }
        }
    }
    for (i, piece) in head.drops.pieces().into_iter().enumerate() {
        lines.push((Row::Drops, format!("M.drops[{}]=\"{piece}\"\n", i + 1)));
    }

    let mut which = vec![0u16; 4096];
    let mut drops = Vec::new();
    let mut holds: BTreeMap<(i32, i32), Vec<u16>> = BTreeMap::new();
    let mut parts: Vec<Vec<String>> = Vec::new();
    let mut part: Vec<String> = Vec::new();
    let mut size = preamble.len();
    let mut tile_bytes = 0usize;
    let mut detail_bytes = 0usize;

    for (row, line) in lines {
        let len = line.len();
        ensure!(preamble.len() + len <= FILE, "a line exceeds 384 KiB: {}", &line[..line.len().min(24)]);
        if size + len > FILE {
            parts.push(part);
            part = Vec::new();
            size = preamble.len();
        }
        let part_num = u16::try_from(parts.len() + 1).context("more parts than the part index's two bytes count")?;
        part.push(line);
        match row {
            Row::Tile(tx, ty) => {
                tile_bytes += len;
                which[(ty * 64 + tx) as usize] = part_num;
            }
            Row::Detail(tx, ty) => {
                detail_bytes += len;
                holds.entry((tx, ty)).or_default().push(part_num);
            }
            Row::Drops => drops.push(part_num),
        }
        size += len;
    }
    if !part.is_empty() {
        parts.push(part);
    }
    Ok(Layout { preamble, parts, which, holds, drops, tile_bytes, detail_bytes })
}

pub fn sources(
    map_id: u32,
    tiles: &BTreeMap<(i32, i32), Blob>,
    head: &PackHead,
) -> Result<BTreeMap<String, Vec<(String, String)>>> {
    let Layout { preamble, parts, which, holds, drops, .. } = layout(map_id, tiles, head)?;

    let fingerprint = dataset_fingerprint(tiles, &head.detail)?;
    let places_str = if head.places.is_some() {
        places_lua(map_id, head.places.as_ref())
    } else {
        head.places_raw.clone().unwrap_or_default()
    };

    let name = map_name(map_id);
    let main = addon_name(map_id, None);
    let registry = format!("WC.Travel.Maps[{map_id}]");
    let map_lua = format!(
        "{registry}={registry} or {{reach={},drops={{}},dropsIn={{{}}},parts=\"{}\",details=\"{}\",marks={},dataset=\"{fingerprint}\",tiles={{}},detail={{}}}}\n{places_str}",
        head.reach.to_lua_literal(),
        drops.iter().map(u16::to_string).collect::<Vec<_>>().join(","),
        parts_dir_blob(&which),
        details_dir_blob(&holds)?,
        head.marks
    );
    ensure!(map_lua.len() <= FILE, "map header exceeds 384 KiB");

    let mut out = BTreeMap::new();
    out.insert(
        main.clone(),
        vec![
            (
                format!("{main}.toc"),
                toc_source(
                    &format!("WoW Companion: walking maps, {name}"),
                    "Where one can walk, from the game client's own terrain, buildings and models (crates/wc-nav), for finding the way and the Compendium. Loaded when this map is first asked about.",
                    "WowCompanion, WowCompanion_Travel",
                    &["Map.lua"],
                ),
            ),
            ("Map.lua".to_string(), map_lua),
        ],
    );
    for (i, lines) in parts.into_iter().enumerate() {
        let p_name = addon_name(map_id, Some(i + 1));
        let mut body = preamble.clone();
        for l in lines {
            body.push_str(&l);
        }
        out.insert(
            p_name.clone(),
            vec![
                (
                    format!("{p_name}.toc"),
                    toc_source(
                        &format!("WoW Companion: walking maps, {name}, part {}", i + 1),
                        &format!("A stretch of the walking maps of {name}, loaded when a tile in it is first asked about."),
                        &main,
                        &["Tiles.lua"],
                    ),
                ),
                ("Tiles.lua".to_string(), body),
            ],
        );
    }
    Ok(out)
}

pub fn write_addons(
    map_id: u32,
    addon_root: &Path,
    out: &BTreeMap<String, Vec<(String, String)>>,
) -> Result<(Vec<String>, usize)> {
    let main = addon_name(map_id, None);
    let prefix = format!("{main}_");
    if addon_root.is_dir() {
        for entry in std::fs::read_dir(addon_root)? {
            let entry = entry?;
            let name = entry.file_name().to_string_lossy().into_owned();
            if name == main || name.starts_with(&prefix) {
                std::fs::remove_dir_all(entry.path())?;
            }
        }
    }
    let mut total = 0usize;
    let mut names = Vec::with_capacity(out.len());
    for (name, files) in out {
        let dir = addon_root.join(name);
        std::fs::create_dir_all(&dir)?;
        for (fname, body) in files {
            std::fs::write(dir.join(fname), body.as_bytes())?;
            total += body.len();
        }
        names.push(name.clone());
    }
    names.sort();
    Ok((names, total))
}

/// What a map's walking-map addons in `addon_root` hold, read from their files (the tile header is the same in every
/// pack this crate or the Python era wrote): addon folders, bytes, ADTs, polygons, packed drops by list (landing in
/// the takeoff's region, another region of its ADT, another ADT), and the bytes of detail lines.
#[derive(Debug, Default)]
pub struct Held {
    pub addons: usize,
    pub bytes: usize,
    pub adts: usize,
    pub polygons: usize,
    pub drops: [usize; 3],
    pub detail_bytes: usize,
}

pub fn held(map_id: u32, addon_root: &Path) -> Result<Held> {
    let main = addon_name(map_id, None);
    let prefix = format!("{main}_");
    let mut h = Held::default();
    for entry in std::fs::read_dir(addon_root)? {
        let entry = entry?;
        let name = entry.file_name().to_string_lossy().into_owned();
        if name != main && !name.strip_prefix(&prefix).is_some_and(|p| p.parse::<u32>().is_ok()) {
            continue;
        }
        h.addons += 1;
        for f in std::fs::read_dir(entry.path())? {
            let f = f?;
            let text = std::fs::read_to_string(f.path())?;
            h.bytes += text.len();
            for line in text.lines() {
                if line.starts_with("D[") {
                    h.detail_bytes += line.len() + 1;
                    continue;
                }
                let Some(rest) = line.strip_prefix("T[") else { continue };
                let (_, lit) = rest.split_once("]=").context("a tile line without its value")?;
                let pieces: Vec<String> = lit
                    .trim_matches(|c| c == '{' || c == '}')
                    .split(',')
                    .map(|p| p.trim_matches('"').to_string())
                    .collect();
                let blob = if pieces.len() == 1 { Blob::Single(pieces[0].clone()) } else { Blob::Multi(pieces) };
                let b = blob.decode()?;
                ensure!(b.len() >= 30, "truncated tile header");
                h.adts += 1;
                h.polygons += u16::from_le_bytes([b[2], b[3]]) as usize;
                for (k, d) in h.drops.iter_mut().enumerate() {
                    *d += u32::from_le_bytes(b[18 + 4 * k..22 + 4 * k].try_into().unwrap()) as usize;
                }
            }
        }
    }
    Ok(h)
}

/// The polygons of a map's packed walking-map addons in `addon_root` holding world point (x, y) (x north, y west),
/// each with its height there in yards (its detail mesh's triangle holding the point; NaN where none does), read from
/// the addons' files as Walk.lua reads them.
pub fn floors_at(map_id: u32, addon_root: &Path, x: f64, y: f64) -> Result<Vec<(usize, f64)>> {
    use crate::bake::{CH, CS};
    use crate::geometry::TILE;
    let (tx, ty) = (31 - (y / TILE).floor() as i64, 31 - (x / TILE).floor() as i64);
    ensure!((0..64).contains(&tx) && (0..64).contains(&ty), "off the map");
    let key = ty * 64 + tx;
    let main = addon_name(map_id, None);
    let head = std::fs::read_to_string(addon_root.join(&main).join("Map.lua"))?;
    let marks: usize = head
        .split_once("marks=")
        .and_then(|(_, r)| r.split(|c: char| !c.is_ascii_digit()).next())
        .and_then(|m| m.parse().ok())
        .context("Map.lua without marks")?;
    let unquote = |lit: &str| -> Blob {
        let pieces: Vec<String> =
            lit.trim_matches(|c| c == '{' || c == '}').split(',').map(|p| p.trim_matches('"').to_string()).collect();
        if pieces.len() == 1 { Blob::Single(pieces[0].clone()) } else { Blob::Multi(pieces) }
    };
    let mut tile = None;
    let mut pieces: BTreeMap<i64, Vec<u8>> = BTreeMap::new();
    let prefix = format!("{main}_");
    for entry in std::fs::read_dir(addon_root)? {
        let entry = entry?;
        if !entry.file_name().to_string_lossy().starts_with(&prefix) {
            continue;
        }
        let text = std::fs::read_to_string(entry.path().join("Tiles.lua"))?;
        for line in text.lines() {
            let Some((id, lit)) = line.get(2..).and_then(|r| r.split_once("]=")) else { continue };
            let Ok(id) = id.parse::<i64>() else { continue };
            if line.starts_with("T[") && id == key {
                tile = Some(unquote(lit).decode()?);
            } else if line.starts_with("D[") && id % 4096 == key {
                pieces.insert(id / 4096, unquote(lit).decode()?);
            }
        }
    }
    let Some(tile) = tile else { return Ok(Vec::new()) };
    let u = unpack_tile(&tile, marks)?;
    let det = unpack_detail(&pieces.into_values().flatten().collect::<Vec<u8>>(), u.polys.len())?;
    let (x0, y0) = ((31 - ty) as f64 * TILE, (31 - tx) as f64 * TILE);
    let (px, pz) = ((y - y0) / CS, (x - x0) / CS);
    let mut out = Vec::new();
    for (p, poly) in u.polys.iter().enumerate() {
        let vs: Vec<[i32; 3]> = poly.iter().filter(|&&v| v >= 0).map(|&v| u.verts[v as usize]).collect();
        let n = vs.len();
        let sides: Vec<f64> = (0..n)
            .map(|j| {
                let (a, b) = (vs[j], vs[(j + 1) % n]);
                (b[0] - a[0]) as f64 * (pz - a[2] as f64) - (b[2] - a[2]) as f64 * (px - a[0] as f64)
            })
            .collect();
        if !(sides.iter().all(|&s| s <= 0.0) || sides.iter().all(|&s| s >= 0.0)) {
            continue;
        }
        let (dv, dt) = &det[p];
        let mut h = f64::NAN;
        for t in dt {
            let [a, b, c] = [dv[t[0]], dv[t[1]], dv[t[2]]];
            let den = (b[2] - c[2]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[2] - c[2]);
            if den == 0.0 {
                continue;
            }
            let l1 = ((b[2] - c[2]) * (px - c[0]) + (c[0] - b[0]) * (pz - c[2])) / den;
            let l2 = ((c[2] - a[2]) * (px - c[0]) + (a[0] - c[0]) * (pz - c[2])) / den;
            if l1 >= 0.0 && l2 >= 0.0 && 1.0 - l1 - l2 >= 0.0 {
                h = (u.base as f64 + l1 * a[1] + l2 * b[1] + (1.0 - l1 - l2) * c[1]) * CH;
                break;
            }
        }
        out.push((p + 1, h));
    }
    Ok(out)
}
