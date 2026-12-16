//! Map tile collision geometry from client CASC files (WDT, ADT, WMO, M2), ported from `tools/nav/geometry.py`.
//! World frame throughout: UnitPosition's `(x north, y west, z up)`, yards.
use anyhow::{Context, Result, bail, ensure};
use std::collections::HashMap;
use std::sync::{Arc, RwLock};

use crate::casc::{Storage, chunks};
use crate::gamedata;

pub const WATER: u8 = 1;
pub const DEEP: u8 = 2;
pub const MAGMA: u8 = 3;
pub const SLIME: u8 = 4;

pub const TILE: f64 = 1600.0 / 3.0;
pub const CHUNK: f64 = TILE / 16.0;
pub const UNIT: f64 = CHUNK / 8.0;
pub const HALF: f64 = 32.0 * TILE;

pub type Tri32 = [[f32; 3]; 3];
pub type Tri64 = [[f64; 3]; 3];

/// Insertion-ordered map matching Python `dict` insertion/update order semantics.
#[derive(Clone, Debug, Default)]
pub struct OrderedMap<K, V> {
    keys: Vec<K>,
    vals: Vec<V>,
    index: HashMap<K, usize>,
}

impl<K: Eq + std::hash::Hash + Clone, V> OrderedMap<K, V> {
    pub fn new() -> Self {
        Self {
            keys: Vec::new(),
            vals: Vec::new(),
            index: HashMap::new(),
        }
    }

    pub fn insert(&mut self, k: K, v: V) {
        if let Some(&idx) = self.index.get(&k) {
            self.vals[idx] = v;
        } else {
            let idx = self.keys.len();
            self.keys.push(k.clone());
            self.vals.push(v);
            self.index.insert(k, idx);
        }
    }

    pub fn get(&self, k: &K) -> Option<&V> {
        self.index.get(k).map(|&i| &self.vals[i])
    }

    pub fn iter(&self) -> impl Iterator<Item = (&K, &V)> {
        self.keys.iter().zip(self.vals.iter())
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum PlacementKind {
    M2,
    Wmo,
}

#[derive(Clone, Copy, Debug)]
pub struct Placement {
    pub fdid: u32,
    pub pos: [f64; 3],
    pub rot: [f64; 3],
    pub scale: f64,
    pub doodads: u16,
}

/// LiquidType / LiquidMaterial / LiquidObject tables.
pub struct Liquids {
    types: HashMap<u32, (i32, u32)>, // id -> (SoundBank, MaterialID)
    materials: HashMap<u32, u32>,    // id -> LVF
    objects: HashMap<u32, u32>,      // id -> LiquidTypeID
}

impl Liquids {
    pub fn load(build: &str) -> Result<Self> {
        let t_types = gamedata::load_table(build, "LiquidType")?;
        let id_c = t_types.col("ID")?;
        let sb_c = t_types.col("SoundBank")?;
        let mat_c = t_types.col("MaterialID")?;
        let mut types = HashMap::with_capacity(t_types.rows.len());
        for r in &t_types.rows {
            let id: u32 = t_types.get(r, id_c).parse()?;
            let sb: i32 = t_types.get(r, sb_c).parse()?;
            let mat: u32 = t_types.get(r, mat_c).parse()?;
            types.insert(id, (sb, mat));
        }

        let t_mats = gamedata::load_table(build, "LiquidMaterial")?;
        let id_c = t_mats.col("ID")?;
        let lvf_c = t_mats.col("LVF")?;
        let mut materials = HashMap::with_capacity(t_mats.rows.len());
        for r in &t_mats.rows {
            let id: u32 = t_mats.get(r, id_c).parse()?;
            let lvf: u32 = t_mats.get(r, lvf_c).parse()?;
            materials.insert(id, lvf);
        }

        let t_objs = gamedata::load_table(build, "LiquidObject")?;
        let id_c = t_objs.col("ID")?;
        let lt_c = t_objs.col("LiquidTypeID")?;
        let mut objects = HashMap::with_capacity(t_objs.rows.len());
        for r in &t_objs.rows {
            let id: u32 = t_objs.get(r, id_c).parse()?;
            let lt: u32 = t_objs.get(r, lt_c).parse()?;
            objects.insert(id, lt);
        }

        Ok(Self {
            types,
            materials,
            objects,
        })
    }

    pub fn kind(&self, type_id: u32) -> u8 {
        let sound = self.types.get(&type_id).map(|&(s, _)| s).unwrap_or(0);
        match sound {
            0 | 1 => WATER,
            2 => MAGMA,
            3 => SLIME,
            _ => WATER,
        }
    }

    pub fn format(&self, type_id: u32, obj: u32) -> u32 {
        if obj < 42 {
            return obj;
        }
        let resolved = self.objects.get(&obj).copied().unwrap_or(type_id);
        match self.types.get(&resolved) {
            Some(&(_, mat_id)) => self.materials.get(&mat_id).copied().unwrap_or(0),
            None => 0,
        }
    }
}

/// Read WDT's MAID chunk: `{(tx, ty): (root_fdid, obj0_fdid)}`.
pub fn tiles(storage: &Storage, wdt_fdid: u32) -> Result<HashMap<(i32, i32), (u32, u32)>> {
    let raw = storage.require(wdt_fdid)?;
    let maid = chunks(&raw)
        .find_map(|(tag, data)| if &tag == b"MAID" { Some(data) } else { None })
        .with_context(|| format!("missing MAID chunk in WDT {wdt_fdid}"))?;
    ensure!(maid.len() >= 64 * 64 * 8 * 4, "truncated MAID chunk");
    let mut out = HashMap::new();
    for ty in 0..64i32 {
        for tx in 0..64i32 {
            let base = ((ty as usize * 64 + tx as usize) * 8) * 4;
            let root = u32::from_le_bytes(maid[base..base + 4].try_into().unwrap());
            let obj0 = u32::from_le_bytes(maid[base + 4..base + 8].try_into().unwrap());
            if root != 0 {
                out.insert((tx, ty), (root, obj0));
            }
        }
    }
    Ok(out)
}

/// A tile's greatest x and y (its north-west corner): rows run south from it, columns east.
pub fn corner(tx: i32, ty: i32) -> (f64, f64) {
    ((32 - ty) as f64 * TILE, (32 - tx) as f64 * TILE)
}

fn read_u16_le(b: &[u8], off: usize) -> u16 {
    u16::from_le_bytes(b[off..off + 2].try_into().unwrap())
}

fn read_u32_le(b: &[u8], off: usize) -> u32 {
    u32::from_le_bytes(b[off..off + 4].try_into().unwrap())
}

fn read_u64_le(b: &[u8], off: usize) -> u64 {
    u64::from_le_bytes(b[off..off + 8].try_into().unwrap())
}

fn read_f32_le(b: &[u8], off: usize) -> f32 {
    f32::from_le_bytes(b[off..off + 4].try_into().unwrap())
}

fn parse_m2(b: &[u8]) -> Result<Vec<Tri32>> {
    let md = chunks(b)
        .find_map(|(tag, data)| if &tag == b"12DM" { Some(data) } else { None })
        .unwrap_or(b);
    ensure!(md.len() >= 0xE8 && &md[..4] == b"MD20", "invalid M2 header");
    let nt = read_u32_le(md, 0xD8) as usize;
    let ot = read_u32_le(md, 0xDC) as usize;
    let nv = read_u32_le(md, 0xE0) as usize;
    let ov = read_u32_le(md, 0xE4) as usize;
    if nt < 3 || nv < 3 {
        return Ok(Vec::new());
    }
    let n_tris = nt / 3;
    ensure!(ot + n_tris * 6 <= md.len(), "truncated M2 indices");
    ensure!(ov + nv * 12 <= md.len(), "truncated M2 vertices");
    let mut verts = Vec::with_capacity(nv);
    for i in 0..nv {
        let p = ov + i * 12;
        verts.push([
            read_f32_le(md, p),
            read_f32_le(md, p + 4),
            read_f32_le(md, p + 8),
        ]);
    }
    let mut tris = Vec::with_capacity(n_tris);
    for t in 0..n_tris {
        let p = ot + t * 6;
        let i0 = read_u16_le(md, p) as usize;
        let i1 = read_u16_le(md, p + 2) as usize;
        let i2 = read_u16_le(md, p + 4) as usize;
        tris.push([verts[i0], verts[i1], verts[i2]]);
    }
    Ok(tris)
}

fn quat_mat(x: f64, y: f64, z: f64, w: f64) -> [[f64; 3]; 3] {
    [
        [
            1.0 - 2.0 * (y * y + z * z),
            2.0 * (x * y - z * w),
            2.0 * (x * z + y * w),
        ],
        [
            2.0 * (x * y + z * w),
            1.0 - 2.0 * (x * x + z * z),
            2.0 * (y * z - x * w),
        ],
        [
            2.0 * (x * z - y * w),
            2.0 * (y * z + x * w),
            1.0 - 2.0 * (x * x + y * y),
        ],
    ]
}

#[derive(Clone, Debug)]
struct DoodadDef {
    name_idx: usize,
    pos: [f64; 3],
    rot: [[f64; 3]; 3],
    scale: f64,
}

pub struct WmoLiquid {
    pub tris: Vec<Tri32>,
    pub kinds: Vec<u8>,
    pub boxes: Vec<[[f32; 3]; 2]>,
}

struct WmoBase {
    groups: Arc<Vec<Tri32>>,
    sets: Vec<(usize, usize)>,
    defs: Vec<DoodadDef>,
    ids: Vec<u32>,
    liquid: Arc<WmoLiquid>,
}

/// Thread-safe cache of M2 and WMO collision triangles and WMO liquids.
pub struct Models {
    storage: Arc<Storage>,
    kinds: Arc<Liquids>,
    m2s: RwLock<HashMap<u32, Arc<Vec<Tri32>>>>,
    wmo_bases: RwLock<HashMap<u32, Arc<WmoBase>>>,
    wmo_doodads: RwLock<HashMap<(u32, u16), Arc<Vec<Tri32>>>>,
}

impl Models {
    pub fn new(storage: Arc<Storage>, kinds: Arc<Liquids>) -> Self {
        Self {
            storage,
            kinds,
            m2s: RwLock::new(HashMap::new()),
            wmo_bases: RwLock::new(HashMap::new()),
            wmo_doodads: RwLock::new(HashMap::new()),
        }
    }

    pub fn m2(&self, fdid: u32) -> Result<Arc<Vec<Tri32>>> {
        if let Some(t) = self.m2s.read().unwrap().get(&fdid) {
            return Ok(Arc::clone(t));
        }
        let raw = self.storage.require(fdid)?;
        let tris = Arc::new(parse_m2(&raw).with_context(|| format!("parse M2 {fdid}"))?);
        let mut map = self.m2s.write().unwrap();
        Ok(Arc::clone(map.entry(fdid).or_insert(tris)))
    }

    fn wmo_base(&self, fdid: u32) -> Result<Arc<WmoBase>> {
        if let Some(w) = self.wmo_bases.read().unwrap().get(&fdid) {
            return Ok(Arc::clone(w));
        }
        let w = Arc::new(self.parse_wmo(fdid)?);
        let mut map = self.wmo_bases.write().unwrap();
        Ok(Arc::clone(map.entry(fdid).or_insert(w)))
    }

    pub fn wmo_parts(&self, fdid: u32, doodad_set: u16) -> Result<(Arc<Vec<Tri32>>, Arc<Vec<Tri32>>)> {
        let base = self.wmo_base(fdid)?;
        if let Some(d) = self.wmo_doodads.read().unwrap().get(&(fdid, doodad_set)) {
            return Ok((Arc::clone(&base.groups), Arc::clone(d)));
        }
        let mut out = Vec::new();
        let wanted: &[usize] = if doodad_set == 0 {
            &[0]
        } else {
            &[0, doodad_set as usize]
        };
        for &s in wanted {
            if s < base.sets.len() {
                let (start, count) = base.sets[s];
                let end = (start + count).min(base.defs.len());
                for d in &base.defs[start..end] {
                    if d.name_idx >= base.ids.len() {
                        continue;
                    }
                    let tris = self.m2(base.ids[d.name_idx])?;
                    if !tris.is_empty() {
                        out.reserve(tris.len());
                        for tri in tris.iter() {
                            let mut dst = [[0.0f32; 3]; 3];
                            for k in 0..3 {
                                let vx = tri[k][0] as f64 * d.scale;
                                let vy = tri[k][1] as f64 * d.scale;
                                let vz = tri[k][2] as f64 * d.scale;
                                dst[k][0] = (d.rot[0][0] * vx
                                    + d.rot[0][1] * vy
                                    + d.rot[0][2] * vz
                                    + d.pos[0]) as f32;
                                dst[k][1] = (d.rot[1][0] * vx
                                    + d.rot[1][1] * vy
                                    + d.rot[1][2] * vz
                                    + d.pos[1]) as f32;
                                dst[k][2] = (d.rot[2][0] * vx
                                    + d.rot[2][1] * vy
                                    + d.rot[2][2] * vz
                                    + d.pos[2]) as f32;
                            }
                            out.push(dst);
                        }
                    }
                }
            }
        }
        let arc = Arc::new(out);
        let mut map = self.wmo_doodads.write().unwrap();
        let d = Arc::clone(map.entry((fdid, doodad_set)).or_insert(arc));
        Ok((Arc::clone(&base.groups), d))
    }

    pub fn liquid(&self, fdid: u32) -> Result<Arc<WmoLiquid>> {
        Ok(Arc::clone(&self.wmo_base(fdid)?.liquid))
    }

    fn parse_wmo(&self, fdid: u32) -> Result<WmoBase> {
        let b = self.storage.require(fdid)?;
        let mut c: HashMap<[u8; 4], &[u8]> = HashMap::new();
        for (tag, data) in chunks(&b) {
            c.entry(tag).or_insert(data);
        }
        let mohd = c
            .get(b"MOHD")
            .copied()
            .with_context(|| format!("invalid WMO {fdid}: missing MOHD"))?;
        ensure!(mohd.len() >= 62, "truncated MOHD in WMO {fdid}");
        let n_groups = read_u32_le(mohd, 4) as usize;
        let named = (read_u16_le(mohd, 60) & 0x4) != 0;
        let gfid_bytes = c.get(b"GFID").copied().unwrap_or(&[]);
        let n_gfid = (gfid_bytes.len() / 4).min(n_groups);

        let mut groups = Vec::new();
        let mut wet_tris = Vec::new();
        let mut wet_kinds = Vec::new();
        let mut wet_boxes = Vec::new();

        for i in 0..n_gfid {
            let g = read_u32_le(gfid_bytes, i * 4);
            if g == 0 {
                continue;
            }
            let gb = self.storage.require(g)?;
            let (t, pool, liquid, bbox) = parse_wmo_group(&gb, named)?;
            if !t.is_empty() {
                groups.extend_from_slice(&t);
            }
            if !pool.is_empty() {
                let k = self.kinds.kind(liquid);
                let n = pool.len();
                wet_tris.extend_from_slice(&pool);
                wet_kinds.resize(wet_kinds.len() + n, k);
                wet_boxes.resize(wet_boxes.len() + n, bbox);
            }
        }

        let mods = c.get(b"MODS").copied().unwrap_or(&[]);
        let mut sets = Vec::with_capacity(mods.len() / 32);
        for i in 0..(mods.len() / 32) {
            let start = read_u32_le(mods, i * 32 + 20) as usize;
            let count = read_u32_le(mods, i * 32 + 24) as usize;
            sets.push((start, count));
        }

        let modi = c.get(b"MODI").copied().unwrap_or(&[]);
        let mut ids = Vec::with_capacity(modi.len() / 4);
        for i in 0..(modi.len() / 4) {
            ids.push(read_u32_le(modi, i * 4));
        }

        let modd = c.get(b"MODD").copied().unwrap_or(&[]);
        let mut defs = Vec::with_capacity(modd.len() / 40);
        for i in 0..(modd.len() / 40) {
            let off = i * 40;
            let name_idx = (read_u32_le(modd, off) & 0x00FF_FFFF) as usize;
            let px = read_f32_le(modd, off + 4) as f64;
            let py = read_f32_le(modd, off + 8) as f64;
            let pz = read_f32_le(modd, off + 12) as f64;
            let qx = read_f32_le(modd, off + 16) as f64;
            let qy = read_f32_le(modd, off + 20) as f64;
            let qz = read_f32_le(modd, off + 24) as f64;
            let qw = read_f32_le(modd, off + 28) as f64;
            let scale = read_f32_le(modd, off + 32) as f64;
            defs.push(DoodadDef {
                name_idx,
                pos: [px, py, pz],
                rot: quat_mat(qx, qy, qz, qw),
                scale,
            });
        }

        Ok(WmoBase {
            groups: Arc::new(groups),
            sets,
            defs,
            ids,
            liquid: Arc::new(WmoLiquid {
                tris: wet_tris,
                kinds: wet_kinds,
                boxes: wet_boxes,
            }),
        })
    }
}

fn parse_pool(d: &[u8], flags: u32, mut liquid: u32, named: bool) -> Result<(Vec<Tri32>, u32)> {
    ensure!(d.len() >= 30, "truncated MLIQ header");
    let xv = read_u32_le(d, 0) as usize;
    let yv = read_u32_le(d, 4) as usize;
    let xt = read_u32_le(d, 8) as usize;
    let yt = read_u32_le(d, 12) as usize;
    let cx = read_f32_le(d, 16) as f64;
    let cy = read_f32_le(d, 20) as f64;
    if xv != xt + 1 || yv != yt + 1 || d.len() < 30 + xv * yv * 8 + xt * yt {
        bail!(
            "a building's liquid is not laid out as read: {xv} x {yv} vertices, {xt} x {yt} quads, {} bytes",
            d.len()
        );
    }
    let mut z = vec![0.0f32; yv * xv];
    for i in 0..(yv * xv) {
        z[i] = read_f32_le(d, 30 + i * 8 + 4);
    }
    let tile_off = 30 + xv * yv * 8;
    let mut quads: Vec<(usize, usize, f32)> = Vec::new();
    for r in 0..yt {
        for c in 0..xt {
            if (d[tile_off + r * xt + c] & 0x0F) != 0x0F {
                // Match numpy: (z[:-1, :-1] + z[1:, :-1] + z[:-1, 1:] + z[1:, 1:]) / 4 in float32
                let z00 = z[r * xv + c];
                let z10 = z[(r + 1) * xv + c];
                let z01 = z[r * xv + (c + 1)];
                let z11 = z[(r + 1) * xv + (c + 1)];
                let mean = (((z00 + z10) + z01) + z11) / 4.0f32;
                quads.push((r, c, mean));
            }
        }
    }
    let mut tris = Vec::with_capacity(quads.len() * 2);
    for &(r, c, zs) in &quads {
        let x0 = cx + c as f64 * UNIT;
        let y0 = cy + r as f64 * UNIT;
        let x1 = x0 + UNIT;
        let y1 = y0 + UNIT;
        let c00 = [x0 as f32, y0 as f32, zs];
        let c10 = [x1 as f32, y0 as f32, zs];
        let c11 = [x1 as f32, y1 as f32, zs];
        tris.push([c00, c10, c11]);
    }
    for &(r, c, zs) in &quads {
        let x0 = cx + c as f64 * UNIT;
        let y0 = cy + r as f64 * UNIT;
        let x1 = x0 + UNIT;
        let y1 = y0 + UNIT;
        let c00 = [x0 as f32, y0 as f32, zs];
        let c11 = [x1 as f32, y1 as f32, zs];
        let c01 = [x0 as f32, y1 as f32, zs];
        tris.push([c00, c11, c01]);
    }
    let old = [
        if (flags & 0x80000) != 0 { 14 } else { 13 },
        14,
        19,
        20,
    ];
    if named {
        if liquid < 21 {
            liquid = old[(liquid.wrapping_sub(1) & 3) as usize];
        }
    } else if liquid != 15 {
        if liquid < 20 {
            liquid = old[(liquid & 3) as usize];
        } else {
            liquid += 1;
        }
    }
    Ok((tris, liquid))
}

fn parse_wmo_group(b: &[u8], named: bool) -> Result<(Vec<Tri32>, Vec<Tri32>, u32, [[f32; 3]; 2])> {
    for (tag, data) in chunks(b) {
        if &tag == b"MOGP" {
            ensure!(data.len() >= 68, "truncated MOGP header");
            let flags = read_u32_le(data, 8);
            let liquid = read_u32_le(data, 52);
            let bbox = [
                [
                    read_f32_le(data, 12),
                    read_f32_le(data, 16),
                    read_f32_le(data, 20),
                ],
                [
                    read_f32_le(data, 24),
                    read_f32_le(data, 28),
                    read_f32_le(data, 32),
                ],
            ];
            let mut c: HashMap<[u8; 4], &[u8]> = HashMap::new();
            for (t, d) in chunks(&data[68..]) {
                c.entry(t).or_insert(d);
            }
            let faces: Vec<u16> = if let Some(&mpy2) = c.get(b"MPY2") {
                (0..(mpy2.len() / 4))
                    .map(|i| read_u16_le(mpy2, i * 4))
                    .collect()
            } else if let Some(&mopy) = c.get(b"MOPY") {
                (0..(mopy.len() / 2))
                    .map(|i| mopy[i * 2] as u16)
                    .collect()
            } else {
                break;
            };
            let (Some(&movi), Some(&movt)) = (c.get(b"MOVI"), c.get(b"MOVT")) else {
                break;
            };
            let n_verts = movt.len() / 12;
            let mut verts = Vec::with_capacity(n_verts);
            for i in 0..n_verts {
                let p = i * 12;
                verts.push([
                    read_f32_le(movt, p),
                    read_f32_le(movt, p + 4),
                    read_f32_le(movt, p + 8),
                ]);
            }
            let n_tris = movi.len() / 6;
            let n_keep = n_tris.min(faces.len());
            let mut tris = Vec::new();
            for i in 0..n_keep {
                let f = faces[i];
                let keep = (f & 0x08) != 0 || ((f & 0x20) != 0 && (f & 0x04) == 0);
                if keep {
                    let p = i * 6;
                    let i0 = read_u16_le(movi, p) as usize;
                    let i1 = read_u16_le(movi, p + 2) as usize;
                    let i2 = read_u16_le(movi, p + 4) as usize;
                    tris.push([verts[i0], verts[i1], verts[i2]]);
                }
            }
            let (pool, liq_id) = if let Some(&mliq) = c.get(b"MLIQ") {
                parse_pool(mliq, flags, liquid, named)?
            } else {
                (Vec::new(), 0)
            };
            return Ok((tris, pool, liq_id, bbox));
        }
    }
    Ok((Vec::new(), Vec::new(), 0, [[0.0; 3]; 2]))
}

fn mat_mul(a: [[f64; 3]; 3], b: [[f64; 3]; 3]) -> [[f64; 3]; 3] {
    let mut out = [[0.0f64; 3]; 3];
    for i in 0..3 {
        for j in 0..3 {
            out[i][j] = a[i][0] * b[0][j] + a[i][1] * b[1][j] + a[i][2] * b[2][j];
        }
    }
    out
}

fn rot_mat(axis: u8, deg: f64) -> [[f64; 3]; 3] {
    let a = deg.to_radians();
    let (s, c) = a.sin_cos();
    match axis {
        b'x' => [[1.0, 0.0, 0.0], [0.0, c, -s], [0.0, s, c]],
        b'y' => [[c, 0.0, s], [0.0, 1.0, 0.0], [-s, 0.0, c]],
        _ => [[c, -s, 0.0], [s, c, 0.0], [0.0, 0.0, 1.0]],
    }
}

const WORLD_MAT: [[f64; 3]; 3] = [[0.0, 0.0, 1.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]];

pub fn placement_xform(pos: [f64; 3], rot: [f64; 3], scale: f64) -> ([[f64; 3]; 3], [f64; 3]) {
    let mut m = mat_mul(
        mat_mul(
            mat_mul(WORLD_MAT, rot_mat(b'y', rot[1] - 270.0)),
            rot_mat(b'z', -rot[0]),
        ),
        rot_mat(b'x', rot[2] - 90.0),
    );
    for row in &mut m {
        for v in row {
            *v *= scale;
        }
    }
    (m, [HALF - pos[2], HALF - pos[0], pos[1]])
}

pub struct Tile {
    pub heights: Box<[[[f32; 145]; 16]; 16]>,
    pub base: [[[f32; 3]; 16]; 16],
    pub holes: [[bool; 128]; 128],
    pub has: [[bool; 16]; 16],
    pub liquids: Vec<[f32; 4]>,
    pub placements: OrderedMap<(PlacementKind, u32), Placement>,
}

impl Tile {
    pub fn load(storage: &Storage, ids: (u32, u32), kinds: &Liquids) -> Result<Self> {
        let (root, obj) = ids;
        let mut heights = Box::new([[[0.0f32; 145]; 16]; 16]);
        let mut base = [[[0.0f32; 3]; 16]; 16];
        let mut holes = [[false; 128]; 128];
        let mut has = [[false; 16]; 16];
        let mut liquids = Vec::new();
        let mut mh2o: Option<Vec<u8>> = None;

        let root_bytes = storage.require(root)?;
        for (tag, data) in chunks(&root_bytes) {
            if &tag == b"MH2O" {
                mh2o = Some(data.to_vec());
            } else if &tag == b"MCNK" {
                ensure!(data.len() >= 128, "truncated MCNK header");
                let flags = read_u32_le(data, 0);
                let ix = read_u32_le(data, 4) as usize;
                let iy = read_u32_le(data, 8) as usize;
                base[iy][ix] = [
                    read_f32_le(data, 0x68),
                    read_f32_le(data, 0x6C),
                    read_f32_le(data, 0x70),
                ];
                if (flags & 0x10000) != 0 {
                    for r in 0..8 {
                        let byte = data[0x14 + r];
                        for c in 0..8 {
                            holes[iy * 8 + r][ix * 8 + c] = ((byte >> c) & 1) != 0;
                        }
                    }
                } else {
                    let low = read_u16_le(data, 0x3C);
                    for r in 0..8 {
                        for c in 0..8 {
                            holes[iy * 8 + r][ix * 8 + c] =
                                ((low >> ((r / 2) * 4 + (c / 2))) & 1) != 0;
                        }
                    }
                }
                for (t, d) in chunks(&data[128..]) {
                    if &t == b"MCVT" {
                        ensure!(d.len() >= 145 * 4, "truncated MCVT");
                        for k in 0..145 {
                            heights[iy][ix][k] = read_f32_le(d, k * 4);
                        }
                        has[iy][ix] = true;
                        break;
                    }
                }
            }
        }

        if let Some(d) = mh2o {
            parse_mh2o(&d, kinds, &mut liquids)?;
        }

        let mut placements = OrderedMap::new();
        if obj != 0 {
            let obj_bytes = storage.require(obj)?;
            for (tag, data) in chunks(&obj_bytes) {
                if &tag == b"MDDF" {
                    for i in 0..(data.len() / 36) {
                        let o = i * 36;
                        let name = read_u32_le(data, o);
                        let uid = read_u32_le(data, o + 4);
                        let px = read_f32_le(data, o + 8) as f64;
                        let py = read_f32_le(data, o + 12) as f64;
                        let pz = read_f32_le(data, o + 16) as f64;
                        let rx = read_f32_le(data, o + 20) as f64;
                        let ry = read_f32_le(data, o + 24) as f64;
                        let rz = read_f32_le(data, o + 28) as f64;
                        let scale = read_u16_le(data, o + 32) as f64;
                        let flags = read_u16_le(data, o + 34);
                        if (flags & 0x40) != 0 {
                            placements.insert(
                                (PlacementKind::M2, uid),
                                Placement {
                                    fdid: name,
                                    pos: [px, py, pz],
                                    rot: [rx, ry, rz],
                                    scale: scale / 1024.0,
                                    doodads: 0,
                                },
                            );
                        }
                    }
                } else if &tag == b"MODF" {
                    for i in 0..(data.len() / 64) {
                        let o = i * 64;
                        let name = read_u32_le(data, o);
                        let uid = read_u32_le(data, o + 4);
                        let px = read_f32_le(data, o + 8) as f64;
                        let py = read_f32_le(data, o + 12) as f64;
                        let pz = read_f32_le(data, o + 16) as f64;
                        let rx = read_f32_le(data, o + 20) as f64;
                        let ry = read_f32_le(data, o + 24) as f64;
                        let rz = read_f32_le(data, o + 28) as f64;
                        let flags = read_u16_le(data, o + 56);
                        let doodads = read_u16_le(data, o + 58);
                        let scale = read_u16_le(data, o + 62) as f64;
                        if (flags & 0x8) != 0 {
                            placements.insert(
                                (PlacementKind::Wmo, uid),
                                Placement {
                                    fdid: name,
                                    pos: [px, py, pz],
                                    rot: [rx, ry, rz],
                                    scale: if (flags & 0x4) != 0 {
                                        scale / 1024.0
                                    } else {
                                        1.0
                                    },
                                    doodads,
                                },
                            );
                        }
                    }
                }
            }
        }

        Ok(Self {
            heights,
            base,
            holes,
            has,
            liquids,
            placements,
        })
    }
}

fn parse_mh2o(d: &[u8], kinds: &Liquids, out: &mut Vec<[f32; 4]>) -> Result<()> {
    ensure!(d.len() >= 256 * 12, "truncated MH2O header");
    for i in 0..256usize {
        let oi = read_u32_le(d, i * 12) as usize;
        let layers = read_u32_le(d, i * 12 + 4) as usize;
        let oa = read_u32_le(d, i * 12 + 8) as usize;
        if layers == 0 {
            continue;
        }
        let cy = i / 16;
        let cx = i % 16;
        let deep = if oa != 0 {
            read_u64_le(d, oa + 8)
        } else {
            u64::MAX
        };
        for layer in 0..layers {
            let off = oi + layer * 24;
            let kind = read_u16_le(d, off) as u32;
            let lvf = read_u16_le(d, off + 2) as u32;
            let lo = read_f32_le(d, off + 4);
            let xo = d[off + 12] as usize;
            let yo = d[off + 13] as usize;
            let w = d[off + 14] as usize;
            let h = d[off + 15] as usize;
            let oe = read_u32_le(d, off + 16) as usize;
            let ov = read_u32_le(d, off + 20) as usize;

            let fmt = kinds.format(kind, lvf);
            let has_heights = ov != 0 && matches!(fmt, 0 | 1 | 3);
            let k = kinds.kind(kind);
            let stride = w + 1;
            for r in 0..h {
                for c in 0..w {
                    let bit_idx = r * w + c;
                    let present = if oe != 0 {
                        ((d[oe + bit_idx / 8] >> (bit_idx % 8)) & 1) != 0
                    } else {
                        true
                    };
                    if !present {
                        continue;
                    }
                    let mean_z = if has_heights {
                        let z00 = read_f32_le(d, ov + (r * stride + c) * 4);
                        let z01 = read_f32_le(d, ov + (r * stride + c + 1) * 4);
                        let z10 = read_f32_le(d, ov + ((r + 1) * stride + c) * 4);
                        let z11 = read_f32_le(d, ov + ((r + 1) * stride + c + 1) * 4);
                        ((z00 + z01) + (z10 + z11)) / 4.0f32
                    } else {
                        lo
                    };
                    let deep_bit = (deep >> ((yo + r) * 8 + xo + c)) & 1;
                    let final_k = if k == WATER && deep_bit != 0 { DEEP } else { k };
                    out.push([
                        (cy * 8 + yo + r) as f32,
                        (cx * 8 + xo + c) as f32,
                        mean_z,
                        final_k as f32,
                    ]);
                }
            }
        }
    }
    Ok(())
}

/// Collision triangles `(world yards, f32)` of placements reaching into `lo..hi`.
pub fn triangles(
    models: &Models,
    placements: &OrderedMap<(PlacementKind, u32), Placement>,
    lo: [f64; 2],
    hi: [f64; 2],
) -> Result<Vec<Tri32>> {
    let mut out = Vec::new();
    for (&(kind, _), p) in placements.iter() {
        let (m, o) = placement_xform(p.pos, p.rot, p.scale);
        let mut push_tris = |tris: &[Tri32]| {
            for tri in tris {
                let mut w = [[0.0f64; 3]; 3];
                for k in 0..3 {
                    let x = tri[k][0] as f64;
                    let y = tri[k][1] as f64;
                    let z = tri[k][2] as f64;
                    w[k][0] = m[0][0] * x + m[0][1] * y + m[0][2] * z + o[0];
                    w[k][1] = m[1][0] * x + m[1][1] * y + m[1][2] * z + o[1];
                    w[k][2] = m[2][0] * x + m[2][1] * y + m[2][2] * z + o[2];
                }
                let min_x = w[0][0].min(w[1][0]).min(w[2][0]);
                let max_x = w[0][0].max(w[1][0]).max(w[2][0]);
                let min_y = w[0][1].min(w[1][1]).min(w[2][1]);
                let max_y = w[0][1].max(w[1][1]).max(w[2][1]);
                if max_x >= lo[0] && max_y >= lo[1] && min_x <= hi[0] && min_y <= hi[1] {
                    out.push([
                        [w[0][0] as f32, w[0][1] as f32, w[0][2] as f32],
                        [w[1][0] as f32, w[1][1] as f32, w[1][2] as f32],
                        [w[2][0] as f32, w[2][1] as f32, w[2][2] as f32],
                    ]);
                }
            }
        };
        match kind {
            PlacementKind::M2 => {
                let tris = models.m2(p.fdid)?;
                push_tris(&tris);
            }
            PlacementKind::Wmo => {
                let (groups, doodads) = models.wmo_parts(p.fdid, p.doodads)?;
                push_tris(&groups);
                push_tris(&doodads);
            }
        }
    }
    Ok(out)
}

/// WMO building liquids reaching into `lo..hi`: `(triangles, kinds, floors)`.
pub fn pools(
    models: &Models,
    placements: &OrderedMap<(PlacementKind, u32), Placement>,
    lo: [f64; 2],
    hi: [f64; 2],
) -> Result<(Vec<Tri32>, Vec<u8>, Vec<f32>)> {
    let mut out_tris = Vec::new();
    let mut out_kinds = Vec::new();
    let mut out_floors = Vec::new();
    for (&(kind, _), p) in placements.iter() {
        if kind != PlacementKind::Wmo {
            continue;
        }
        let liq = models.liquid(p.fdid)?;
        if liq.tris.is_empty() {
            continue;
        }
        let (m, o) = placement_xform(p.pos, p.rot, p.scale);
        for idx in 0..liq.tris.len() {
            let tri = liq.tris[idx];
            let mut w = [[0.0f64; 3]; 3];
            for k in 0..3 {
                let x = tri[k][0] as f64;
                let y = tri[k][1] as f64;
                let z = tri[k][2] as f64;
                w[k][0] = m[0][0] * x + m[0][1] * y + m[0][2] * z + o[0];
                w[k][1] = m[1][0] * x + m[1][1] * y + m[1][2] * z + o[1];
                w[k][2] = m[2][0] * x + m[2][1] * y + m[2][2] * z + o[2];
            }
            let min_x = w[0][0].min(w[1][0]).min(w[2][0]);
            let max_x = w[0][0].max(w[1][0]).max(w[2][0]);
            let min_y = w[0][1].min(w[1][1]).min(w[2][1]);
            let max_y = w[0][1].max(w[1][1]).max(w[2][1]);
            if max_x >= lo[0] && max_y >= lo[1] && min_x <= hi[0] && min_y <= hi[1] {
                out_tris.push([
                    [w[0][0] as f32, w[0][1] as f32, w[0][2] as f32],
                    [w[1][0] as f32, w[1][1] as f32, w[1][2] as f32],
                    [w[2][0] as f32, w[2][1] as f32, w[2][2] as f32],
                ]);
                out_kinds.push(liq.kinds[idx]);
                let bbox = liq.boxes[idx];
                let mut min_z = f64::INFINITY;
                for a in 0..2 {
                    for b in 0..2 {
                        for c in 0..2 {
                            let bx = bbox[a][0] as f64;
                            let by = bbox[b][1] as f64;
                            let bz = bbox[c][2] as f64;
                            let wz = m[2][0] * bx + m[2][1] * by + m[2][2] * bz + o[2];
                            if wz < min_z {
                                min_z = wz;
                            }
                        }
                    }
                }
                out_floors.push(min_z as f32);
            }
        }
    }
    Ok((out_tris, out_kinds, out_floors))
}
