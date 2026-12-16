//! Walking mesh baker over vendored Recast (`rcbake_lib.cpp` linked in-process), ported from `tools/nav/bake.py`.
use anyhow::{Context, Result, bail, ensure};
use rayon::prelude::*;
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::fs::File;
use std::io::{BufWriter, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, RwLock};
use std::time::Instant;

use crate::casc::Storage;
use crate::gamedata;
use crate::geometry::{self, Liquids, Models, OrderedMap, Placement, PlacementKind, TILE, Tri64, UNIT};
use crate::npz;

// Body parameters (starting values, to be measured in play; see docs/proposals/navmesh.md)
pub const SLOPE: f64 = 50.0; // degrees: steepest ground walked (cos 50 and tan 50 in Wow.exe)
pub const HEIGHT: f64 = 1.9; // yards of room a body needs over its feet
pub const STEP: f64 = 1.6; // yards up a jump gets
pub const SWIM: f64 = 1.3; // yards of water that swim
pub const DROP: f64 = 14.57; // yards a fall may be before it hurts
pub const RADIUS: f64 = 0.3056; // yards: CreatureModelData CollisionWidth / 2

// Recast settings (approved in docs/proposals/navmesh.md)
pub const CS: f64 = UNIT / 8.0; // cell size, 0.520833... yd
pub const CH: f64 = 0.25; // cell height
pub const MAX_ERR: f64 = 1.3; // contour simplification, voxels
pub const MAX_EDGE: f64 = 28.0; // yards, wall and area edges
pub const NVP: usize = 6; // vertices a polygon
pub const MERGE: i32 = 400; // cells: smaller regions merge into neighbor (minRegionArea 0)
pub const TILE_CELLS: i32 = 1024; // one complete ADT
pub const SPACING: f64 = 5.0; // drop takeoff spacing
pub const WALK_OUT: i32 = 8; // cells walked out over walkable spans before falling

// Border round a Recast tile: ceil(DROP / tan(radians(SLOPE)) / CS) + WALK_OUT + ceil(MAX_ERR) = 34
pub fn border_cells() -> i32 {
    let slope_rad = SLOPE.to_radians();
    (DROP / slope_rad.tan() / CS).ceil() as i32 + WALK_OUT + MAX_ERR.ceil() as i32
}

pub fn pad_quads() -> i32 {
    ((border_cells() as f64) / 8.0).ceil() as i32 + 1
}

pub fn spacing_cells() -> i32 {
    (SPACING / CS).round_ties_even() as i32
}

pub const A_WATER: u8 = 1;
pub const A_GROUND: u8 = 2;

unsafe extern "C" {
    fn rcbake_run(
        in_data: *const u8,
        in_len: usize,
        out_data: *mut *mut u8,
        out_len: *mut usize,
        err_buf: *mut u8,
        err_cap: usize,
    ) -> i32;
    fn rcbake_free(ptr: *mut u8);
}

#[derive(Clone, Debug)]
pub struct BakedAdt {
    pub ix: i32,
    pub iz: i32,
    pub bmin: [f32; 3],
    pub verts: Vec<[u16; 3]>,
    pub polys: Vec<[u16; NVP * 2]>,
    pub areas: Vec<u8>,
    pub links: Vec<[i32; 8]>,
    pub dcount: Vec<[i64; 2]>,
    pub dverts: Vec<[f64; 3]>,
    pub dtris: Vec<[i64; 3]>,
}

pub struct Quads {
    pub outer: Box<[[f32; 129]; 129]>,
    pub inner: Box<[[f32; 128]; 128]>,
    pub there: Box<[[bool; 128]; 128]>,
    pub wet: Vec<[f32; 4]>,
}

pub struct CachedTile {
    pub quads: Quads,
    pub placements: OrderedMap<(PlacementKind, u32), Placement>,
}

pub struct BakeContext {
    pub storage: Arc<Storage>,
    pub kinds: Arc<Liquids>,
    pub models: Arc<Models>,
    wdt_tiles: RwLock<HashMap<u32, Arc<HashMap<(i32, i32), (u32, u32)>>>>,
    tile_cache: RwLock<HashMap<(u32, i32, i32), Option<Arc<CachedTile>>>>,
    settings_hash: String,
    target_dir: PathBuf,
}

pub fn settings_hash(input_key: &[u8; 32]) -> String {
    compute_settings_hash(input_key)
}

impl BakeContext {
    pub fn open(checkout: &Path) -> Result<Self> {
        let storage = Arc::new(Storage::open(None)?);
        let kinds = Arc::new(Liquids::load(&storage.version)?);
        let models = Arc::new(Models::new(Arc::clone(&storage), Arc::clone(&kinds)));
        let settings_hash = compute_settings_hash(&storage.input_key);
        let target_dir = checkout.join("target").join("nav");
        Ok(Self {
            storage,
            kinds,
            models,
            wdt_tiles: RwLock::new(HashMap::new()),
            tile_cache: RwLock::new(HashMap::new()),
            settings_hash,
            target_dir,
        })
    }

    pub fn settings_hash(&self) -> &str {
        &self.settings_hash
    }

    pub fn folder(&self, map_id: u32) -> PathBuf {
        self.target_dir
            .join(&self.storage.version)
            .join(format!("{map_id}-{}", self.settings_hash))
    }

    pub fn adt_path(&self, map_id: u32, tx: i32, ty: i32) -> PathBuf {
        self.folder(map_id).join(format!("{tx}_{ty}.adt"))
    }

    pub fn map_tiles(&self, map_id: u32) -> Result<Arc<HashMap<(i32, i32), (u32, u32)>>> {
        if let Some(t) = self.wdt_tiles.read().unwrap().get(&map_id) {
            return Ok(Arc::clone(t));
        }
        let table = gamedata::load_table(&self.storage.version, "Map")?;
        let id_c = table.col("ID")?;
        let wdt_c = table.col("WdtFileDataID")?;
        let wdt_fdid = table
            .rows
            .iter()
            .find_map(|r| {
                let id: u32 = table.get(r, id_c).parse().ok()?;
                if id == map_id {
                    table.get(r, wdt_c).parse::<u32>().ok()
                } else {
                    None
                }
            })
            .with_context(|| format!("map {map_id} not found in Map.csv"))?;
        let t = Arc::new(geometry::tiles(&self.storage, wdt_fdid)?);
        let mut map = self.wdt_tiles.write().unwrap();
        Ok(Arc::clone(map.entry(map_id).or_insert(t)))
    }

    pub fn tile(&self, map_id: u32, tx: i32, ty: i32) -> Result<Option<Arc<CachedTile>>> {
        if let Some(entry) = self.tile_cache.read().unwrap().get(&(map_id, tx, ty)) {
            return Ok(entry.clone());
        }
        let tiles = self.map_tiles(map_id)?;
        let loaded = match tiles.get(&(tx, ty)).copied() {
            Some(ids) => {
                let t = geometry::Tile::load(&self.storage, ids, &self.kinds)?;
                let q = build_quads(&t);
                Some(Arc::new(CachedTile {
                    quads: q,
                    placements: t.placements,
                }))
            }
            None => None,
        };
        let mut cache = self.tile_cache.write().unwrap();
        if cache.len() > 256 {
            cache.clear();
        }
        cache.insert((map_id, tx, ty), loaded.clone());
        Ok(loaded)
    }

    pub fn inputs(&self, map_id: u32, tx: i32, ty: i32) -> Result<BakeInputs> {
        let mut around: [[Option<Arc<CachedTile>>; 3]; 3] = Default::default();
        let mut placements: OrderedMap<(PlacementKind, u32), Placement> = OrderedMap::new();
        for (ui, du) in [-1, 0, 1].into_iter().enumerate() {
            for (vi, dv) in [-1, 0, 1].into_iter().enumerate() {
                if let Some(t) = self.tile(map_id, tx - dv, ty - du)? {
                    for (k, &v) in t.placements.iter() {
                        placements.insert(*k, v);
                    }
                    around[ui][vi] = Some(t);
                }
            }
        }

        let (cx, cy) = geometry::corner(tx, ty);
        let x0 = cx - TILE;
        let y0 = cy - TILE;
        let pad = pad_quads() as f64 * UNIT + 2.0;
        let lo = [x0 - pad, y0 - pad];
        let hi = [cx + pad, cy + pad];

        let model_tris = geometry::triangles(&self.models, &placements, lo, hi)?;
        let (pt, pk, pf) = geometry::pools(&self.models, &placements, lo, hi)?;
        let wide = widen(&around);
        let terr = terrain_tris(&wide, x0, y0);

        let mut all_tris: Vec<Tri64> = Vec::with_capacity(terr.len() + model_tris.len());
        all_tris.extend_from_slice(&terr);
        for t in &model_tris {
            all_tris.push([
                [t[0][0] as f64, t[0][1] as f64, t[0][2] as f64],
                [t[1][0] as f64, t[1][1] as f64, t[1][2] as f64],
                [t[2][0] as f64, t[2][1] as f64, t[2][2] as f64],
            ]);
        }

        let cos_slope = SLOPE.to_radians().cos();
        let mut tris = Vec::with_capacity(all_tris.len());
        let mut area = Vec::with_capacity(all_tris.len());
        for t in all_tris {
            let ux = t[1][0] - t[0][0];
            let uy = t[1][1] - t[0][1];
            let uz = t[1][2] - t[0][2];
            let vx = t[2][0] - t[0][0];
            let vy = t[2][1] - t[0][1];
            let vz = t[2][2] - t[0][2];
            let nx = uy * vz - uz * vy;
            let ny = uz * vx - ux * vz;
            let nz = ux * vy - uy * vx;
            let len = (nx * nx + ny * ny + nz * nz).sqrt();
            if len > 0.0 {
                tris.push(t);
                area.push(if nz >= cos_slope * len { A_GROUND } else { 0 });
            }
        }

        let (lq, lk) = liquid_quads(&wide, x0, y0);
        let n_lq = lq.len();
        let mut liq = Vec::with_capacity(n_lq + pt.len());
        liq.extend_from_slice(&lq);
        for t in &pt {
            liq.push([
                [t[0][0] as f64, t[0][1] as f64, t[0][2] as f64],
                [t[1][0] as f64, t[1][1] as f64, t[1][2] as f64],
                [t[2][0] as f64, t[2][1] as f64, t[2][2] as f64],
            ]);
        }
        let mut kind = Vec::with_capacity(n_lq + pk.len());
        kind.extend_from_slice(&lk);
        kind.extend_from_slice(&pk);

        let mut floor = Vec::with_capacity(n_lq + pf.len());
        floor.resize(n_lq, -1e9f64);
        for &f in &pf {
            floor.push(f as f64);
        }

        // Swim surfaces: water quads/pools shifted SWIM yards down, area = A_WATER.
        for (idx, &k) in kind.iter().enumerate() {
            if k == geometry::WATER {
                let mut s = liq[idx];
                s[0][2] -= SWIM;
                s[1][2] -= SWIM;
                s[2][2] -= SWIM;
                tris.push(s);
                area.push(A_WATER);
            }
        }

        Ok(BakeInputs {
            tris,
            area,
            liq,
            kind,
            floor,
            x0,
            y0,
        })
    }

    pub fn bake_tile(&self, map_id: u32, tx: i32, ty: i32, force: bool) -> Result<Option<BakedAdt>> {
        let out = self.adt_path(map_id, tx, ty);
        if !force && out.is_file() {
            return Ok(Some(load_adt(&out)?));
        }
        let tiles = self.map_tiles(map_id)?;
        if !tiles.contains_key(&(tx, ty)) {
            return Ok(None);
        }
        let inp = self.inputs(map_id, tx, ty)?;
        let adt = run_inputs(&inp)?;
        save_adt(&out, &adt)?;
        Ok(Some(adt))
    }

    /// Bake all requested tiles (or every tile of `map_id`) in parallel across `jobs` threads.
    pub fn bake_map(
        &self,
        map_id: u32,
        wanted: Option<Vec<(i32, i32)>>,
        force: bool,
        jobs: usize,
    ) -> Result<()> {
        let tiles = self.map_tiles(map_id)?;
        let mut coords: Vec<(i32, i32)> = match wanted {
            Some(w) => w,
            None => {
                let mut keys: Vec<(i32, i32)> = tiles.keys().copied().collect();
                keys.sort();
                keys
            }
        };
        // Keep neighboring tiles close in execution order so the shared tile cache gets hits.
        coords.sort();
        let total = coords.len();
        let start = Instant::now();
        let done_count = Mutex::new(0usize);

        let pool = rayon::ThreadPoolBuilder::new()
            .num_threads(jobs.max(1))
            .build()?;
        pool.install(|| -> Result<()> {
            coords.par_iter().try_for_each(|&(tx, ty)| -> Result<()> {
                let t0 = Instant::now();
                let adt = self.bake_tile(map_id, tx, ty, force)?;
                let sec = t0.elapsed().as_secs_f64();
                let (polys, links) = match adt {
                    Some(ref a) => (a.polys.len(), a.links.len()),
                    None => (0, 0),
                };
                let mut n = done_count.lock().unwrap();
                *n += 1;
                if *n % 50 == 0 || total < 50 || *n == total {
                    println!(
                        "{}/{total}  {tx}_{ty}  {sec:.2}s  polys {polys} links {links}  ({:.1}s)",
                        *n,
                        start.elapsed().as_secs_f64()
                    );
                }
                Ok(())
            })
        })?;
        println!(
            "{total} tiles, {:.2}s, {}",
            start.elapsed().as_secs_f64(),
            self.folder(map_id).display()
        );
        Ok(())
    }
}

pub struct BakeInputs {
    pub tris: Vec<Tri64>,
    pub area: Vec<u8>,
    pub liq: Vec<Tri64>,
    pub kind: Vec<u8>,
    pub floor: Vec<f64>,
    pub x0: f64,
    pub y0: f64,
}

pub fn compute_settings_hash(input_key: &[u8; 32]) -> String {
    let mut h = Sha256::new();
    let params = format!(
        "wc-nav-v1:{SLOPE}:{HEIGHT}:{STEP}:{SWIM}:{DROP}:{RADIUS}:{CS}:{CH}:{MAX_ERR}:{MAX_EDGE}:{NVP}:{MERGE}:{TILE_CELLS}:{SPACING}:{}:{}",
        border_cells(),
        pad_quads()
    );
    h.update(params.as_bytes());
    h.update(input_key);
    h.update(include_bytes!("../cpp/rcbake_lib.cpp"));
    let digest = h.finalize();
    let mut hex = String::with_capacity(64);
    for b in digest {
        use std::fmt::Write;
        let _ = write!(hex, "{b:02x}");
    }
    hex
}

pub fn build_quads(tile: &geometry::Tile) -> Quads {
    let mut h_arr = Box::new([[[f32::NAN; 145]; 16]; 16]);
    for iy in 0..16 {
        for ix in 0..16 {
            if tile.has[iy][ix] {
                let bz = tile.base[iy][ix][2];
                for k in 0..145 {
                    h_arr[iy][ix][k] = tile.heights[iy][ix][k] + bz;
                }
            }
        }
    }

    let mut outer_raw = Box::new([[f32::NAN; 129]; 129]);
    for r in 0..9 {
        for c in 0..9 {
            let k = r * 17 + c;
            for iy in 0..16 {
                for ix in 0..16 {
                    let v = h_arr[iy][ix][k];
                    if !v.is_nan() {
                        outer_raw[iy * 8 + r][ix * 8 + c] = v;
                    }
                }
            }
        }
    }

    let mut inner_raw = Box::new([[0.0f32; 128]; 128]);
    for r in 0..8 {
        for c in 0..8 {
            let k = r * 17 + 9 + c;
            for iy in 0..16 {
                for ix in 0..16 {
                    inner_raw[iy * 8 + r][ix * 8 + c] = h_arr[iy][ix][k];
                }
            }
        }
    }

    let mut outer = Box::new([[f32::NAN; 129]; 129]);
    for i in 0..129 {
        for j in 0..129 {
            outer[i][j] = outer_raw[128 - i][128 - j];
        }
    }
    let mut inner = Box::new([[0.0f32; 128]; 128]);
    let mut there = Box::new([[false; 128]; 128]);
    for i in 0..128 {
        for j in 0..128 {
            let sr = 127 - i;
            let sc = 127 - j;
            inner[i][j] = inner_raw[sr][sc];
            there[i][j] = tile.has[sr / 8][sc / 8] && !tile.holes[sr][sc];
        }
    }

    let wet: Vec<[f32; 4]> = tile
        .liquids
        .iter()
        .map(|row| [127.0f32 - row[0], 127.0f32 - row[1], row[2], row[3]])
        .collect();

    Quads {
        outer,
        inner,
        there,
        wet,
    }
}

struct WideQuads {
    n: usize,
    outer: Vec<f32>, // (n + 1) * (n + 1)
    inner: Vec<f32>, // n * n
    there: Vec<bool>, // n * n
    wet: Vec<[f32; 4]>,
}

fn widen(around: &[[Option<Arc<CachedTile>>; 3]; 3]) -> WideQuads {
    let pad = pad_quads() as usize;
    let n = 128 + 2 * pad;
    let mut outer = vec![f32::NAN; (n + 1) * (n + 1)];
    let mut inner = vec![0.0f32; n * n];
    let mut there = vec![false; n * n];
    let mut wet = Vec::new();

    let part = |d: i32| -> (usize, usize, usize) {
        match d {
            -1 => (128 - pad, 128, 0),
            0 => (0, 128, pad),
            1 => (0, pad, pad + 128),
            _ => unreachable!(),
        }
    };

    for (ui, du) in [-1, 0, 1].into_iter().enumerate() {
        for (vi, dv) in [-1, 0, 1].into_iter().enumerate() {
            let Some(ref tile) = around[ui][vi] else {
                continue;
            };
            let q = &tile.quads;
            let (a0, a1, ad) = part(du);
            let (b0, b1, bd) = part(dv);
            let rows = a1 - a0;
            let cols = b1 - b0;
            for r in 0..rows {
                for c in 0..cols {
                    inner[(ad + r) * n + (bd + c)] = q.inner[a0 + r][b0 + c];
                    there[(ad + r) * n + (bd + c)] = q.there[a0 + r][b0 + c];
                }
            }
            for r in 0..=rows {
                for c in 0..=cols {
                    let v = q.outer[a0 + r][b0 + c];
                    if !v.is_nan() {
                        outer[(ad + r) * (n + 1) + (bd + c)] = v;
                    }
                }
            }
            let a0f = a0 as f32;
            let a1f = a1 as f32;
            let b0f = b0 as f32;
            let b1f = b1 as f32;
            let da = (ad as i32 - a0 as i32) as f32;
            let db = (bd as i32 - b0 as i32) as f32;
            for row in &q.wet {
                if row[0] >= a0f && row[0] < a1f && row[1] >= b0f && row[1] < b1f {
                    wet.push([row[0] + da, row[1] + db, row[2], row[3]]);
                }
            }
        }
    }

    WideQuads {
        n,
        outer,
        inner,
        there,
        wet,
    }
}

fn terrain_tris(q: &WideQuads, x0: f64, y0: f64) -> Vec<Tri64> {
    let pad = pad_quads() as f64;
    let n = q.n;
    let mut coords: Vec<(usize, usize)> = Vec::new();
    for i in 0..n {
        for j in 0..n {
            if q.there[i * n + j] {
                coords.push((i, j));
            }
        }
    }
    let mut tris = Vec::with_capacity(coords.len() * 4);
    let x_at = |i: f64| x0 + (i - pad) * UNIT;
    let y_at = |j: f64| y0 + (j - pad) * UNIT;
    let o_at = |i: usize, j: usize| q.outer[i * (n + 1) + j] as f64;

    let push_if_valid = |tris: &mut Vec<Tri64>, a: [f64; 3], b: [f64; 3], c: [f64; 3]| {
        if !(a[2].is_nan() || b[2].is_nan() || c[2].is_nan()) {
            tris.push([a, b, c]);
        }
    };

    // Exact same 4-batch order as bake.py: (c00,c10,cc), (c10,c11,cc), (c11,c01,cc), (c01,c00,cc)
    for &(i, j) in &coords {
        let c00 = [x_at(i as f64), y_at(j as f64), o_at(i, j)];
        let c10 = [x_at((i + 1) as f64), y_at(j as f64), o_at(i + 1, j)];
        let cc = [x_at(i as f64 + 0.5), y_at(j as f64 + 0.5), q.inner[i * n + j] as f64];
        push_if_valid(&mut tris, c00, c10, cc);
    }
    for &(i, j) in &coords {
        let c10 = [x_at((i + 1) as f64), y_at(j as f64), o_at(i + 1, j)];
        let c11 = [x_at((i + 1) as f64), y_at((j + 1) as f64), o_at(i + 1, j + 1)];
        let cc = [x_at(i as f64 + 0.5), y_at(j as f64 + 0.5), q.inner[i * n + j] as f64];
        push_if_valid(&mut tris, c10, c11, cc);
    }
    for &(i, j) in &coords {
        let c11 = [x_at((i + 1) as f64), y_at((j + 1) as f64), o_at(i + 1, j + 1)];
        let c01 = [x_at(i as f64), y_at((j + 1) as f64), o_at(i, j + 1)];
        let cc = [x_at(i as f64 + 0.5), y_at(j as f64 + 0.5), q.inner[i * n + j] as f64];
        push_if_valid(&mut tris, c11, c01, cc);
    }
    for &(i, j) in &coords {
        let c01 = [x_at(i as f64), y_at((j + 1) as f64), o_at(i, j + 1)];
        let c00 = [x_at(i as f64), y_at(j as f64), o_at(i, j)];
        let cc = [x_at(i as f64 + 0.5), y_at(j as f64 + 0.5), q.inner[i * n + j] as f64];
        push_if_valid(&mut tris, c01, c00, cc);
    }
    tris
}

fn liquid_quads(q: &WideQuads, x0: f64, y0: f64) -> (Vec<Tri64>, Vec<u8>) {
    if q.wet.is_empty() {
        return (Vec::new(), Vec::new());
    }
    // In bake.py, `wet` is float32, so NumPy keeps `xa, ya, xb, yb` in float32 before promoting to float64.
    let pad = pad_quads() as f32;
    let x0f = x0 as f32;
    let y0f = y0 as f32;
    let unitf = UNIT as f32;
    let n = q.wet.len();
    let mut tris = Vec::with_capacity(n * 2);
    let mut kinds = Vec::with_capacity(n * 2);
    for row in &q.wet {
        let xa = (x0f + (row[0] - pad) * unitf) as f64;
        let ya = (y0f + (row[1] - pad) * unitf) as f64;
        let xb = ((x0f + (row[0] - pad) * unitf) + unitf) as f64;
        let yb = ((y0f + (row[1] - pad) * unitf) + unitf) as f64;
        let z = row[2] as f64;
        tris.push([[xa, ya, z], [xb, ya, z], [xb, yb, z]]);
        kinds.push(row[3] as u8);
    }
    for row in &q.wet {
        let xa = (x0f + (row[0] - pad) * unitf) as f64;
        let ya = (y0f + (row[1] - pad) * unitf) as f64;
        let xb = ((x0f + (row[0] - pad) * unitf) + unitf) as f64;
        let yb = ((y0f + (row[1] - pad) * unitf) + unitf) as f64;
        let z = row[2] as f64;
        tris.push([[xa, ya, z], [xb, yb, z], [xa, yb, z]]);
        kinds.push(row[3] as u8);
    }
    (tris, kinds)
}

/// Exact binary `RCB2` input buffer read by `rcbake_lib.cpp`.
pub fn pack_in(inp: &BakeInputs) -> Vec<u8> {
    let nt = inp.tris.len();
    let nl = inp.liq.len();
    let total_size = 4 + 48 + 24 + 4 + nt * 36 + nt + 4 + nl * 36 + nl + nl * 4;
    let mut buf = Vec::with_capacity(total_size);
    buf.extend_from_slice(b"RCB2");
    let floats: [f32; 12] = [
        CS as f32,
        CH as f32,
        HEIGHT as f32,
        STEP as f32,
        RADIUS as f32,
        MAX_ERR as f32,
        MAX_EDGE as f32,
        SWIM as f32,
        DROP as f32,
        SLOPE as f32,
        inp.y0 as f32,
        inp.x0 as f32,
    ];
    for f in floats {
        buf.extend_from_slice(&f.to_le_bytes());
    }
    let ints: [i32; 6] = [
        TILE_CELLS,
        border_cells(),
        NVP as i32,
        MERGE,
        1,
        spacing_cells(),
    ];
    for i in ints {
        buf.extend_from_slice(&i.to_le_bytes());
    }
    buf.extend_from_slice(&(nt as i32).to_le_bytes());
    // World (x, y, z) -> Recast (X=y, Y=z, Z=x)
    for t in &inp.tris {
        for v in t {
            buf.extend_from_slice(&(v[1] as f32).to_le_bytes());
            buf.extend_from_slice(&(v[2] as f32).to_le_bytes());
            buf.extend_from_slice(&(v[0] as f32).to_le_bytes());
        }
    }
    buf.extend_from_slice(&inp.area);
    buf.extend_from_slice(&(nl as i32).to_le_bytes());
    for t in &inp.liq {
        for v in t {
            buf.extend_from_slice(&(v[1] as f32).to_le_bytes());
            buf.extend_from_slice(&(v[2] as f32).to_le_bytes());
            buf.extend_from_slice(&(v[0] as f32).to_le_bytes());
        }
    }
    buf.extend_from_slice(&inp.kind);
    for &f in &inp.floor {
        buf.extend_from_slice(&(f as f32).to_le_bytes());
    }
    buf
}

pub fn exec_rcbake(payload: &[u8]) -> Result<Vec<u8>> {
    let mut out_ptr: *mut u8 = std::ptr::null_mut();
    let mut out_len: usize = 0;
    let mut err_buf = [0u8; 512];
    let rc = unsafe {
        rcbake_run(
            payload.as_ptr(),
            payload.len(),
            &mut out_ptr,
            &mut out_len,
            err_buf.as_mut_ptr(),
            err_buf.len(),
        )
    };
    if rc != 0 {
        if !out_ptr.is_null() {
            unsafe { rcbake_free(out_ptr) };
        }
        let nul = err_buf.iter().position(|&b| b == 0).unwrap_or(err_buf.len());
        let msg = String::from_utf8_lossy(&err_buf[..nul]);
        if msg.is_empty() {
            bail!("rcbake failed with code {rc}");
        } else {
            bail!("rcbake failed ({rc}): {msg}");
        }
    }
    let bytes = unsafe {
        let slice = std::slice::from_raw_parts(out_ptr, out_len);
        let vec = slice.to_vec();
        rcbake_free(out_ptr);
        vec
    };
    Ok(bytes)
}

pub fn read_out_bytes(b: &[u8]) -> Result<Vec<BakedAdt>> {
    let mut o = 0usize;
    let mut out = Vec::new();
    while o < b.len() {
        ensure!(o + 32 <= b.len(), "truncated rcbake tile header");
        let ix = i32::from_le_bytes(b[o..o + 4].try_into().unwrap());
        let iz = i32::from_le_bytes(b[o + 4..o + 8].try_into().unwrap());
        let bmin = [
            f32::from_le_bytes(b[o + 8..o + 12].try_into().unwrap()),
            f32::from_le_bytes(b[o + 12..o + 16].try_into().unwrap()),
            f32::from_le_bytes(b[o + 16..o + 20].try_into().unwrap()),
        ];
        let nv = i32::from_le_bytes(b[o + 20..o + 24].try_into().unwrap()) as usize;
        let npl = i32::from_le_bytes(b[o + 24..o + 28].try_into().unwrap()) as usize;
        let nvp = i32::from_le_bytes(b[o + 28..o + 32].try_into().unwrap()) as usize;
        ensure!(nvp == NVP, "unexpected nvp {nvp}");
        o += 32;

        let mut verts = Vec::with_capacity(nv);
        for i in 0..nv {
            let p = o + i * 6;
            verts.push([
                u16::from_le_bytes(b[p..p + 2].try_into().unwrap()),
                u16::from_le_bytes(b[p + 2..p + 4].try_into().unwrap()),
                u16::from_le_bytes(b[p + 4..p + 6].try_into().unwrap()),
            ]);
        }
        o += nv * 6;

        let mut polys = Vec::with_capacity(npl);
        for i in 0..npl {
            let mut row = [0u16; NVP * 2];
            for j in 0..(NVP * 2) {
                let p = o + (i * NVP * 2 + j) * 2;
                row[j] = u16::from_le_bytes(b[p..p + 2].try_into().unwrap());
            }
            polys.push(row);
        }
        o += npl * 4 * nvp;

        let areas = b[o..o + npl].to_vec();
        o += npl;

        let nl = i32::from_le_bytes(b[o..o + 4].try_into().unwrap()) as usize;
        o += 4;
        let mut links = Vec::with_capacity(nl);
        for i in 0..nl {
            let mut row = [0i32; 8];
            for j in 0..8 {
                let p = o + (i * 8 + j) * 4;
                row[j] = i32::from_le_bytes(b[p..p + 4].try_into().unwrap());
            }
            links.push(row);
        }
        o += nl * 32;

        let ndv = i32::from_le_bytes(b[o..o + 4].try_into().unwrap()) as usize;
        let ndt = i32::from_le_bytes(b[o + 4..o + 8].try_into().unwrap()) as usize;
        o += 8;

        let mut meshes = Vec::with_capacity(npl);
        for i in 0..npl {
            let p = o + i * 16;
            meshes.push([
                u32::from_le_bytes(b[p..p + 4].try_into().unwrap()) as usize,
                u32::from_le_bytes(b[p + 4..p + 8].try_into().unwrap()) as usize,
                u32::from_le_bytes(b[p + 8..p + 12].try_into().unwrap()) as usize,
                u32::from_le_bytes(b[p + 12..p + 16].try_into().unwrap()) as usize,
            ]);
        }
        o += npl * 16;

        let mut dv = Vec::with_capacity(ndv);
        for i in 0..ndv {
            let p = o + i * 12;
            dv.push([
                f32::from_le_bytes(b[p..p + 4].try_into().unwrap()) as f64,
                f32::from_le_bytes(b[p + 4..p + 8].try_into().unwrap()) as f64,
                f32::from_le_bytes(b[p + 8..p + 12].try_into().unwrap()) as f64,
            ]);
        }
        o += ndv * 12;

        let mut dt = Vec::with_capacity(ndt);
        for i in 0..ndt {
            let p = o + i * 4;
            dt.push([b[p] as i64, b[p + 1] as i64, b[p + 2] as i64]);
        }
        o += ndt * 4;

        let (dcount, dverts, dtris) = extract_detail(bmin, &verts, &polys, &meshes, &dv, &dt)?;
        out.push(BakedAdt {
            ix,
            iz,
            bmin,
            verts,
            polys,
            areas,
            links,
            dcount,
            dverts,
            dtris,
        });
    }
    Ok(out)
}

fn f32_spacing(x: f32) -> f64 {
    let ax = x.abs();
    let next = f32::from_bits(ax.to_bits() + 1);
    (next - ax) as f64
}

fn extract_detail(
    bmin: [f32; 3],
    verts: &[[u16; 3]],
    polys: &[[u16; NVP * 2]],
    meshes: &[[usize; 4]],
    dv: &[[f64; 3]],
    dt: &[[i64; 3]],
) -> Result<(Vec<[i64; 2]>, Vec<[f64; 3]>, Vec<[i64; 3]>)> {
    let mut cell = Vec::with_capacity(dv.len());
    let mut max_abs_y = 0.0f64;
    let mut max_off = 0.0f64;
    for v in dv {
        let cx = (v[0] - bmin[0] as f64) / CS;
        let cy = (v[1] - bmin[1] as f64) / CH - 1.0;
        let cz = (v[2] - bmin[2] as f64) / CS;
        let ay = v[1].abs();
        if ay > max_abs_y {
            max_abs_y = ay;
        }
        let off = (cy - cy.round_ties_even()).abs();
        if off > max_off {
            max_off = off;
        }
        cell.push([cx, cy.round_ties_even(), cz]);
    }
    if !cell.is_empty() {
        let limit = 4.0 * f32_spacing(max_abs_y as f32) / CH;
        ensure!(max_off <= limit, "a detail vertex off the heightfield's voxels");
    }

    let mut keep = vec![true; cell.len()];
    let mut dcount = Vec::with_capacity(polys.len());
    for (i, &[vb, vn, _, tn]) in meshes.iter().enumerate() {
        let own = polys[i][..NVP].iter().filter(|&&idx| idx != 0xFFFF).count();
        ensure!(vn >= own, "a polygon's detail does not begin with its own vertices");
        for k in 0..own {
            let v = verts[polys[i][k] as usize];
            let c = cell[vb + k];
            ensure!(
                c[0].round_ties_even() == v[0] as f64
                    && c[1].round_ties_even() == v[1] as f64
                    && c[2].round_ties_even() == v[2] as f64,
                "a polygon's detail does not begin with its own vertices"
            );
            keep[vb + k] = false;
        }
        dcount.push([(vn - own) as i64, tn as i64]);
    }

    let mut dverts = Vec::new();
    for (idx, &is_kept) in keep.iter().enumerate() {
        if is_kept {
            // Reordered [0, 2, 1] -> (vx, vz, vy) matching bake.py!
            dverts.push([cell[idx][0], cell[idx][2], cell[idx][1]]);
        }
    }
    Ok((dcount, dverts, dt.to_vec()))
}

pub fn merge_bands(subs: Vec<BakedAdt>) -> Result<BakedAdt> {
    ensure!(!subs.is_empty(), "expected at least one height band");
    if subs.len() == 1 {
        return Ok(subs.into_iter().next().unwrap());
    }
    let low = subs
        .iter()
        .map(|s| s.bmin[1] as f64)
        .fold(f64::INFINITY, f64::min);
    let mut verts = Vec::new();
    let mut polys = Vec::new();
    let mut areas = Vec::new();
    let mut links = Vec::new();
    let mut dcount = Vec::new();
    let mut dverts = Vec::new();
    let mut dtris = Vec::new();
    let mut nv: usize = 0;
    let mut npl: usize = 0;
    let ix = subs[0].ix;
    let iz = subs[0].iz;
    let mut bmin = subs[0].bmin;
    bmin[1] = low as f32;

    for s in subs {
        let up = ((s.bmin[1] as f64 - low) / CH).round_ties_even() as i64;
        for v in &s.verts {
            verts.push([v[0], (v[1] as i64 + up) as u16, v[2]]);
        }
        for p in &s.polys {
            let mut row = *p;
            for j in 0..NVP {
                if row[j] != 0xFFFF {
                    row[j] = (row[j] as usize + nv) as u16;
                }
            }
            for j in NVP..(2 * NVP) {
                if row[j] != 0xFFFF && (row[j] & 0x8000) == 0 {
                    row[j] = (row[j] as usize + npl) as u16;
                }
            }
            polys.push(row);
        }
        areas.extend_from_slice(&s.areas);
        for l in &s.links {
            let mut row = *l;
            row[0] += npl as i32;
            row[4] += up as i32;
            row[7] += up as i32;
            links.push(row);
        }
        dcount.extend_from_slice(&s.dcount);
        for dv in &s.dverts {
            dverts.push([dv[0], dv[1], dv[2] + up as f64]);
        }
        dtris.extend_from_slice(&s.dtris);
        nv += s.verts.len();
        npl += s.polys.len();
    }
    ensure!(nv <= 65535, "more than 65535 vertices in a tile's bands");
    Ok(BakedAdt {
        ix,
        iz,
        bmin,
        verts,
        polys,
        areas,
        links,
        dcount,
        dverts,
        dtris,
    })
}

pub fn run_inputs(inp: &BakeInputs) -> Result<BakedAdt> {
    let payload = pack_in(inp);
    let raw = exec_rcbake(&payload)?;
    let bands = read_out_bytes(&raw)?;
    ensure!(
        !bands.is_empty() && bands.iter().all(|b| b.ix == 0 && b.iz == 0),
        "expected one complete ADT at (0, 0)"
    );
    merge_bands(bands)
}

const ADT_MAGIC: &[u8; 8] = b"WCADT001";

pub fn save_adt(path: &Path, adt: &BakedAdt) -> Result<()> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)?;
    }
    let tmp = path.with_extension(format!("adt.part.{}", std::process::id()));
    {
        let mut w = BufWriter::new(File::create(&tmp)?);
        w.write_all(ADT_MAGIC)?;
        w.write_all(&adt.ix.to_le_bytes())?;
        w.write_all(&adt.iz.to_le_bytes())?;
        for f in adt.bmin {
            w.write_all(&f.to_le_bytes())?;
        }
        w.write_all(&(adt.verts.len() as u32).to_le_bytes())?;
        w.write_all(&(adt.polys.len() as u32).to_le_bytes())?;
        w.write_all(&(adt.links.len() as u32).to_le_bytes())?;
        w.write_all(&(adt.dverts.len() as u32).to_le_bytes())?;
        w.write_all(&(adt.dtris.len() as u32).to_le_bytes())?;
        for v in &adt.verts {
            for &c in v {
                w.write_all(&c.to_le_bytes())?;
            }
        }
        for p in &adt.polys {
            for &c in p {
                w.write_all(&c.to_le_bytes())?;
            }
        }
        w.write_all(&adt.areas)?;
        for l in &adt.links {
            for &c in l {
                w.write_all(&c.to_le_bytes())?;
            }
        }
        for dc in &adt.dcount {
            w.write_all(&(dc[0] as u32).to_le_bytes())?;
            w.write_all(&(dc[1] as u32).to_le_bytes())?;
        }
        for dv in &adt.dverts {
            for &c in dv {
                w.write_all(&c.to_le_bytes())?;
            }
        }
        for dt in &adt.dtris {
            w.write_all(&[dt[0] as u8, dt[1] as u8, dt[2] as u8])?;
        }
        w.flush()?;
    }
    std::fs::rename(&tmp, path)?;
    Ok(())
}

pub fn load_adt(path: &Path) -> Result<BakedAdt> {
    let b = std::fs::read(path).with_context(|| format!("read {}", path.display()))?;
    ensure!(b.len() >= 48 && &b[..8] == ADT_MAGIC, "bad ADT cache magic");
    let ix = i32::from_le_bytes(b[8..12].try_into().unwrap());
    let iz = i32::from_le_bytes(b[12..16].try_into().unwrap());
    let bmin = [
        f32::from_le_bytes(b[16..20].try_into().unwrap()),
        f32::from_le_bytes(b[20..24].try_into().unwrap()),
        f32::from_le_bytes(b[24..28].try_into().unwrap()),
    ];
    let nv = u32::from_le_bytes(b[28..32].try_into().unwrap()) as usize;
    let np = u32::from_le_bytes(b[32..36].try_into().unwrap()) as usize;
    let nl = u32::from_le_bytes(b[36..40].try_into().unwrap()) as usize;
    let ndv = u32::from_le_bytes(b[40..44].try_into().unwrap()) as usize;
    let ndt = u32::from_le_bytes(b[44..48].try_into().unwrap()) as usize;
    let mut o = 48usize;

    let mut verts = Vec::with_capacity(nv);
    for i in 0..nv {
        let p = o + i * 6;
        verts.push([
            u16::from_le_bytes(b[p..p + 2].try_into().unwrap()),
            u16::from_le_bytes(b[p + 2..p + 4].try_into().unwrap()),
            u16::from_le_bytes(b[p + 4..p + 6].try_into().unwrap()),
        ]);
    }
    o += nv * 6;

    let mut polys = Vec::with_capacity(np);
    for i in 0..np {
        let mut row = [0u16; NVP * 2];
        for j in 0..(NVP * 2) {
            let p = o + (i * NVP * 2 + j) * 2;
            row[j] = u16::from_le_bytes(b[p..p + 2].try_into().unwrap());
        }
        polys.push(row);
    }
    o += np * NVP * 4;

    let areas = b[o..o + np].to_vec();
    o += np;

    let mut links = Vec::with_capacity(nl);
    for i in 0..nl {
        let mut row = [0i32; 8];
        for j in 0..8 {
            let p = o + (i * 8 + j) * 4;
            row[j] = i32::from_le_bytes(b[p..p + 4].try_into().unwrap());
        }
        links.push(row);
    }
    o += nl * 32;

    let mut dcount = Vec::with_capacity(np);
    for i in 0..np {
        let p = o + i * 8;
        dcount.push([
            u32::from_le_bytes(b[p..p + 4].try_into().unwrap()) as i64,
            u32::from_le_bytes(b[p + 4..p + 8].try_into().unwrap()) as i64,
        ]);
    }
    o += np * 8;

    let mut dverts = Vec::with_capacity(ndv);
    for i in 0..ndv {
        let p = o + i * 24;
        dverts.push([
            f64::from_le_bytes(b[p..p + 8].try_into().unwrap()),
            f64::from_le_bytes(b[p + 8..p + 16].try_into().unwrap()),
            f64::from_le_bytes(b[p + 16..p + 24].try_into().unwrap()),
        ]);
    }
    o += ndv * 24;

    let mut dtris = Vec::with_capacity(ndt);
    for i in 0..ndt {
        let p = o + i * 3;
        dtris.push([b[p] as i64, b[p + 1] as i64, b[p + 2] as i64]);
    }
    o += ndt * 3;
    ensure!(o == b.len(), "trailing bytes in ADT cache");

    Ok(BakedAdt {
        ix,
        iz,
        bmin,
        verts,
        polys,
        areas,
        links,
        dcount,
        dverts,
        dtris,
    })
}

/// Load a Python `bake.py` `.npz` file into `BakedAdt` for byte-exact oracle comparison.
pub fn load_npz(path: &Path) -> Result<BakedAdt> {
    let map = npz::read_npz(path)?;
    let get = |k: &str| map.get(k).with_context(|| format!("missing '{k}' in {}", path.display()));
    let ix_a = get("ix")?;
    let iz_a = get("iz")?;
    let ix = read_int_scalar(&ix_a.descr, &ix_a.data)? as i32;
    let iz = read_int_scalar(&iz_a.descr, &iz_a.data)? as i32;

    let bmin_a = get("bmin")?;
    let bmin = [
        f32::from_le_bytes(bmin_a.data[0..4].try_into().unwrap()),
        f32::from_le_bytes(bmin_a.data[4..8].try_into().unwrap()),
        f32::from_le_bytes(bmin_a.data[8..12].try_into().unwrap()),
    ];

    let va = get("verts")?;
    let nv = va.shape.first().copied().unwrap_or(0);
    let mut verts = Vec::with_capacity(nv);
    for i in 0..nv {
        let p = i * 6;
        verts.push([
            u16::from_le_bytes(va.data[p..p + 2].try_into().unwrap()),
            u16::from_le_bytes(va.data[p + 2..p + 4].try_into().unwrap()),
            u16::from_le_bytes(va.data[p + 4..p + 6].try_into().unwrap()),
        ]);
    }

    let pa = get("polys")?;
    let np = pa.shape.first().copied().unwrap_or(0);
    let mut polys = Vec::with_capacity(np);
    for i in 0..np {
        let mut row = [0u16; NVP * 2];
        for j in 0..(NVP * 2) {
            let p = (i * NVP * 2 + j) * 2;
            row[j] = u16::from_le_bytes(pa.data[p..p + 2].try_into().unwrap());
        }
        polys.push(row);
    }

    let areas = get("areas")?.data.clone();

    let la = get("links")?;
    let nl = la.shape.first().copied().unwrap_or(0);
    let mut links = Vec::with_capacity(nl);
    for i in 0..nl {
        let mut row = [0i32; 8];
        for j in 0..8 {
            let p = (i * 8 + j) * 4;
            row[j] = i32::from_le_bytes(la.data[p..p + 4].try_into().unwrap());
        }
        links.push(row);
    }

    let dca = get("dcount")?;
    let mut dcount = Vec::with_capacity(np);
    for i in 0..np {
        let p = i * 16;
        dcount.push([
            i64::from_le_bytes(dca.data[p..p + 8].try_into().unwrap()),
            i64::from_le_bytes(dca.data[p + 8..p + 16].try_into().unwrap()),
        ]);
    }

    let dva = get("dverts")?;
    let ndv = dva.shape.first().copied().unwrap_or(0);
    let mut dverts = Vec::with_capacity(ndv);
    if dva.fortran_order {
        for i in 0..ndv {
            let p0 = i * 8;
            let p1 = (ndv + i) * 8;
            let p2 = (2 * ndv + i) * 8;
            dverts.push([
                f64::from_le_bytes(dva.data[p0..p0 + 8].try_into().unwrap()),
                f64::from_le_bytes(dva.data[p1..p1 + 8].try_into().unwrap()),
                f64::from_le_bytes(dva.data[p2..p2 + 8].try_into().unwrap()),
            ]);
        }
    } else {
        for i in 0..ndv {
            let p = i * 24;
            dverts.push([
                f64::from_le_bytes(dva.data[p..p + 8].try_into().unwrap()),
                f64::from_le_bytes(dva.data[p + 8..p + 16].try_into().unwrap()),
                f64::from_le_bytes(dva.data[p + 16..p + 24].try_into().unwrap()),
            ]);
        }
    }

    let dta = get("dtris")?;
    let ndt = dta.shape.first().copied().unwrap_or(0);
    let mut dtris = Vec::with_capacity(ndt);
    for i in 0..ndt {
        let p = i * 24;
        dtris.push([
            i64::from_le_bytes(dta.data[p..p + 8].try_into().unwrap()),
            i64::from_le_bytes(dta.data[p + 8..p + 16].try_into().unwrap()),
            i64::from_le_bytes(dta.data[p + 16..p + 24].try_into().unwrap()),
        ]);
    }

    Ok(BakedAdt {
        ix,
        iz,
        bmin,
        verts,
        polys,
        areas,
        links,
        dcount,
        dverts,
        dtris,
    })
}

fn read_int_scalar(descr: &str, data: &[u8]) -> Result<i64> {
    match descr {
        "<i4" => Ok(i32::from_le_bytes(data[0..4].try_into().unwrap()) as i64),
        "<i8" => Ok(i64::from_le_bytes(data[0..8].try_into().unwrap())),
        _ => bail!("unsupported scalar descr {descr}"),
    }
}

/// Compare two `BakedAdt`s bit-for-bit and report the exact first difference if any.
pub fn compare_baked(a: &BakedAdt, b: &BakedAdt) -> Result<()> {
    ensure!(a.ix == b.ix && a.iz == b.iz, "ix/iz mismatch");
    ensure!(
        a.bmin.iter().zip(&b.bmin).all(|(x, y)| x.to_bits() == y.to_bits()),
        "bmin mismatch: {:?} vs {:?}",
        a.bmin,
        b.bmin
    );
    if a.verts != b.verts {
        let first = a.verts.iter().zip(&b.verts).enumerate().find(|(_, (x, y))| x != y);
        bail!(
            "verts mismatch: len {} vs {}, first diff {:?}",
            a.verts.len(),
            b.verts.len(),
            first
        );
    }
    ensure!(a.polys == b.polys, "polys mismatch: {} vs {}", a.polys.len(), b.polys.len());
    ensure!(a.areas == b.areas, "areas mismatch: {} vs {}", a.areas.len(), b.areas.len());
    ensure!(a.links == b.links, "links mismatch: {} vs {}", a.links.len(), b.links.len());
    ensure!(a.dcount == b.dcount, "dcount mismatch: {} vs {}", a.dcount.len(), b.dcount.len());
    ensure!(
        a.dverts.len() == b.dverts.len(),
        "dverts len mismatch: {} vs {}",
        a.dverts.len(),
        b.dverts.len()
    );
    for (i, (x, y)) in a.dverts.iter().zip(&b.dverts).enumerate() {
        ensure!(
            x[0].to_bits() == y[0].to_bits()
                && x[1].to_bits() == y[1].to_bits()
                && x[2].to_bits() == y[2].to_bits(),
            "dverts[{i}] mismatch: {x:?} vs {y:?}"
        );
    }
    ensure!(a.dtris == b.dtris, "dtris mismatch: {} vs {}", a.dtris.len(), b.dtris.len());
    Ok(())
}
