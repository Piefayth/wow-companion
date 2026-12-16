//! Joined walking mesh across ADTs: welds, T-junctions, seams, which polygons overlap (and so keep their detail
//! mesh), drop landings, components, reach, and the Compendium's cell surfaces.
use anyhow::{Context, Result, ensure};
use rayon::prelude::*;
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet, VecDeque};

use crate::bake::{self, A_WATER, BakedAdt, CH, CS, MAX_ERR, NVP};
use crate::geometry::{self, TILE};

pub const CELLS: i32 = 1024;
pub const CLIMB: i64 = 6; // floor(STEP / CH) = floor(1.6 / 0.25) = 6 voxels
pub const WALK: u8 = 2;
pub const DROP: u8 = 1;
pub const GRID: i32 = 32; // cells per locate bucket: 32 x 32 buckets per ADT
pub const LAND_REACH: f64 = MAX_ERR;
pub const OFF: f64 = 3.0;
pub const FLOOR: f64 = 2.0;

pub fn spacing_cells() -> i32 {
    bake::spacing_cells()
}

/// The Morton code of a vertex's (vx, vz): the pack's vertex order.
pub fn morton(x: i32, z: i32) -> i64 {
    let mut out = 0i64;
    for bit in 0..11 {
        out |= (((x as i64 >> bit) & 1) << (2 * bit)) | (((z as i64 >> bit) & 1) << (2 * bit + 1));
    }
    out
}

/// Whether some edge of convex polygon p (cells) has every vertex of q on or beyond its line, away from p: on the
/// side its winding puts outside (Recast winds a polygon so an inner point's cross product with each edge is at most
/// 0; a few slivers come wound the other way, and a polygon with no area has both sides outside).
fn edge_parts(p: &[[i64; 2]], q: &[[i64; 2]]) -> bool {
    let n = p.len();
    let area: i64 = (0..n).map(|j| p[j][0] * p[(j + 1) % n][1] - p[j][1] * p[(j + 1) % n][0]).sum();
    (0..n).any(|j| {
        let a = p[j];
        let b = p[(j + 1) % n];
        let (ex, ez) = (b[0] - a[0], b[1] - a[1]);
        if ex == 0 && ez == 0 {
            return false;
        }
        let side = |v: &[i64; 2]| ex * (v[1] - a[1]) - ez * (v[0] - a[0]);
        match area.signum() {
            -1 => q.iter().all(|v| side(v) >= 0),
            1 => q.iter().all(|v| side(v) <= 0),
            _ => q.iter().all(|v| side(v) >= 0) || q.iter().all(|v| side(v) <= 0),
        }
    })
}

/// Which polygons' footprints overlap another polygon's (`joined`'s global numbering): two convex footprints'
/// insides meet unless an edge of one has the other wholly on or outside its line (the separating axis theorem;
/// polygons meeting only along an edge or at a corner do not overlap). Exact in whole cells, across ADT borders
/// too. Only there can a height tell which of two floors a point is on, so only these keep their detail mesh.
pub fn overlapping(adts: &[Adt], offset: &[usize]) -> Vec<bool> {
    let mut over = vec![false; *offset.last().unwrap_or(&0)];
    for (p, q) in overlaps(adts) {
        over[p as usize] = true;
        over[q as usize] = true;
    }
    over
}

/// Every pair of polygons (`joined`'s global numbering, the lesser first) whose footprints overlap (`overlapping`).
pub fn overlaps(adts: &[Adt]) -> Vec<(u32, u32)> {
    let side = GRID as i64;
    // each polygon's footprint in whole cells of the map (ADT (tx, ty)'s least corner is (31 - tx, 31 - ty) ADTs)
    let feet: Vec<Vec<[i64; 2]>> = adts
        .par_iter()
        .flat_map_iter(|a| {
            let (ox, oz) = ((31 - a.tx) as i64 * CELLS as i64, (31 - a.ty) as i64 * CELLS as i64);
            (0..a.m).map(move |i| {
                (0..a.count[i])
                    .map(|j| {
                        let v = a.verts[a.poly[i][j] as usize];
                        [v[0] as i64 + ox, v[2] as i64 + oz]
                    })
                    .collect()
            })
        })
        .collect();
    let boxes: Vec<[i64; 4]> = feet
        .par_iter()
        .map(|f| {
            let mut b = [i64::MAX, i64::MAX, i64::MIN, i64::MIN];
            for v in f {
                b = [b[0].min(v[0]), b[1].min(v[1]), b[2].max(v[0]), b[3].max(v[1])];
            }
            b
        })
        .collect();
    // every bucket a polygon's box touches; a pair is tried once, in the bucket holding its boxes' common least corner
    let mut rows: Vec<(i64, i64, u32)> = boxes
        .par_iter()
        .enumerate()
        .flat_map_iter(|(g, b)| {
            let (x0, x1) = (b[0].div_euclid(side), b[2].div_euclid(side));
            let (z0, z1) = (b[1].div_euclid(side), b[3].div_euclid(side));
            (x0..=x1).flat_map(move |bx| (z0..=z1).map(move |bz| (bx, bz, g as u32)))
        })
        .collect();
    rows.par_sort_unstable();
    let mut runs: Vec<(usize, usize)> = Vec::new();
    let mut at = 0;
    while at < rows.len() {
        let mut end = at + 1;
        while end < rows.len() && (rows[end].0, rows[end].1) == (rows[at].0, rows[at].1) {
            end += 1;
        }
        runs.push((at, end));
        at = end;
    }
    runs
        .par_iter()
        .flat_map_iter(|&(s, e)| {
            let run = &rows[s..e];
            let mut out = Vec::new();
            for (k, &(bx, bz, p)) in run.iter().enumerate() {
                let a = boxes[p as usize];
                for &(_, _, q) in &run[k + 1..] {
                    let b = boxes[q as usize];
                    if !(a[0] < b[2] && b[0] < a[2] && a[1] < b[3] && b[1] < a[3]) {
                        continue;
                    }
                    if (a[0].max(b[0]).div_euclid(side), a[1].max(b[1]).div_euclid(side)) != (bx, bz) {
                        continue;
                    }
                    let (fp, fq) = (&feet[p as usize], &feet[q as usize]);
                    if !edge_parts(fp, fq) && !edge_parts(fq, fp) {
                        out.push((p, q));
                    }
                }
            }
            out
        })
        .collect()
}

pub struct Adt {
    pub tx: i32,
    pub ty: i32,
    pub x0: f64,
    pub y0: f64,
    pub base: i64,
    pub hf: f64,
    pub verts: Vec<[i32; 3]>,
    pub poly: Vec<[i32; NVP]>,
    pub count: Vec<usize>,
    pub nei: Vec<[i32; NVP]>,
    pub area: Vec<u8>,
    pub links: Vec<[i32; 8]>,
    pub m: usize,
    // Compact detail mesh (one array per ADT, float32 vertices + u8 triangles), kept only for the sources of
    // polygons that keep one (`keeps`, set by `joined`); `dsrc` is usize::MAX for a polygon without
    pub keeps: Vec<bool>,
    pub dvo: Vec<usize>,
    pub dv: Vec<[f32; 3]>,
    pub dto: Vec<usize>,
    pub dt: Vec<[u8; 3]>,
    pub dsrc: Vec<usize>,
    pub lo: Vec<[i32; 3]>,
    pub hi: Vec<[i32; 3]>,
    bucket_poly: Vec<usize>,
    bucket_at: Vec<usize>,
}

impl Adt {
    pub fn from_baked(tx: i32, ty: i32, sub: BakedAdt) -> Self {
        let (cx, cy) = geometry::corner(tx, ty);
        let x0 = cx - TILE;
        let y0 = cy - TILE;
        let hf = sub.bmin[1] as f64 / CH;
        let base = hf.round_ties_even() as i64;
        let verts: Vec<[i32; 3]> = sub
            .verts
            .iter()
            .map(|v| [v[0] as i32, v[1] as i32, v[2] as i32])
            .collect();
        let m = sub.polys.len();
        let mut poly = Vec::with_capacity(m);
        let mut count = Vec::with_capacity(m);
        let mut nei = Vec::with_capacity(m);
        for p in &sub.polys {
            let mut pr = [-1i32; NVP];
            let mut cnt = 0usize;
            for j in 0..NVP {
                if p[j] != 0xFFFF {
                    pr[j] = p[j] as i32;
                    cnt += 1;
                }
            }
            let mut nr = [-1i32; NVP];
            for j in 0..NVP {
                let raw = p[NVP + j];
                if raw != 0xFFFF && (raw & 0x8000) == 0 {
                    nr[j] = raw as i32;
                }
            }
            poly.push(pr);
            count.push(cnt);
            nei.push(nr);
        }

        // Build compact detail mesh matching mesh.py lines 82-90:
        // Own vertices first (as f32), then extra detail vertices reordered [0, 2, 1] -> [vx, vy, vz] (as f32).
        let mut dvo = Vec::with_capacity(m + 1);
        dvo.push(0);
        let mut total_dv = 0usize;
        for i in 0..m {
            total_dv += count[i] + sub.dcount[i][0] as usize;
            dvo.push(total_dv);
        }
        let mut dv = Vec::with_capacity(total_dv);
        let mut extra_at = 0usize;
        for i in 0..m {
            for j in 0..count[i] {
                let v = verts[poly[i][j] as usize];
                dv.push([v[0] as f32, v[1] as f32, v[2] as f32]);
            }
            let e = sub.dcount[i][0] as usize;
            for k in 0..e {
                let d = sub.dverts[extra_at + k];
                // bake.py stored dverts as [vx, vz, vy]; swap [1],[2] back to [vx, vy, vz]
                dv.push([d[0] as f32, d[2] as f32, d[1] as f32]);
            }
            extra_at += e;
        }

        let mut dto = Vec::with_capacity(m + 1);
        dto.push(0);
        let mut total_dt = 0usize;
        for i in 0..m {
            total_dt += sub.dcount[i][1] as usize;
            dto.push(total_dt);
        }
        let dt: Vec<[u8; 3]> = sub
            .dtris
            .iter()
            .map(|t| [t[0] as u8, t[1] as u8, t[2] as u8])
            .collect();
        let dsrc: Vec<usize> = (0..m).collect();

        let mut adt = Self {
            tx,
            ty,
            x0,
            y0,
            base,
            hf,
            verts,
            poly,
            count,
            nei,
            area: sub.areas,
            links: sub.links,
            m,
            keeps: Vec::new(),
            dvo,
            dv,
            dto,
            dt,
            dsrc,
            lo: Vec::new(),
            hi: Vec::new(),
            bucket_poly: Vec::new(),
            bucket_at: Vec::new(),
        };
        adt.weld();
        adt.weld_tjunctions();
        if adt.m > 0 {
            adt.compute_bounds_and_buckets();
        }
        adt
    }

    /// Keep the detail mesh of the polygons that overlap another (`overlapping`) and let the rest go.
    fn keep_detail(&mut self, over: &[bool]) {
        let mut renum = vec![usize::MAX; self.dvo.len().saturating_sub(1)];
        let (mut dvo, mut dv, mut dto, mut dt) = (vec![0], Vec::new(), vec![0], Vec::new());
        for i in 0..self.m {
            if !over[i] {
                continue;
            }
            let s = self.dsrc[i];
            if renum[s] == usize::MAX {
                renum[s] = dvo.len() - 1;
                dv.extend_from_slice(&self.dv[self.dvo[s]..self.dvo[s + 1]]);
                dt.extend_from_slice(&self.dt[self.dto[s]..self.dto[s + 1]]);
                dvo.push(dv.len());
                dto.push(dt.len());
            }
        }
        self.dsrc = (0..self.m)
            .map(|i| if over[i] { renum[self.dsrc[i]] } else { usize::MAX })
            .collect();
        (self.dvo, self.dv, self.dto, self.dt) = (dvo, dv, dto, dt);
        self.keeps = over.to_vec();
    }

    fn weld(&mut self) {
        let mut groups: HashMap<((i32, i32), (i32, i32)), Vec<(usize, usize, (i32, i32), (i32, i32), i32, i32)>> =
            HashMap::new();
        for i in 0..self.m {
            let n = self.count[i];
            for j in 0..n {
                if self.nei[i][j] >= 0 {
                    continue;
                }
                let a = self.verts[self.poly[i][j] as usize];
                let c = self.verts[self.poly[i][(j + 1) % n] as usize];
                let ka = (a[0], a[2]);
                let kc = (c[0], c[2]);
                let key = if ka <= kc { (ka, kc) } else { (kc, ka) };
                groups.entry(key).or_default().push((i, j, ka, kc, a[1], c[1]));
            }
        }
        for edges in groups.values() {
            if edges.len() < 2 {
                continue;
            }
            // None = no match yet, Some(Some(y)) = unique match y, Some(None) = ambiguous
            let mut only: Vec<Option<Option<usize>>> = vec![None; edges.len()];
            for (x, e) in edges.iter().enumerate() {
                for (y, f) in edges.iter().enumerate() {
                    if f.2 == e.3 && f.3 == e.2 {
                        let d0 = (e.4 - f.5).abs() as i64;
                        let d1 = (e.5 - f.4).abs() as i64;
                        if d0.min(d1) <= CLIMB && d0 + d1 <= 2 * CLIMB {
                            only[x] = match only[x] {
                                None => Some(Some(y)),
                                Some(_) => Some(None),
                            };
                        }
                    }
                }
            }
            for (x, entry) in only.iter().enumerate() {
                if let Some(Some(y)) = *entry {
                    if x < y && only[y] == Some(Some(x)) {
                        let (i, j) = (edges[x].0, edges[x].1);
                        let (q, r) = (edges[y].0, edges[y].1);
                        self.nei[i][j] = q as i32;
                        self.nei[q][r] = i as i32;
                    }
                }
            }
        }
    }

    fn weld_tjunctions(&mut self) {
        if self.m == 0 {
            return;
        }
        type OpenEdge = (usize, usize, (i32, i32), (i32, i32), i32, i32, i32, i32);
        let mut out_by_start: HashMap<(i32, i32), Vec<OpenEdge>> = HashMap::new();
        for i in 0..self.m {
            let n = self.count[i];
            for j in 0..n {
                if self.nei[i][j] >= 0 {
                    continue;
                }
                let va = self.poly[i][j];
                let vc = self.poly[i][(j + 1) % n];
                let a = self.verts[va as usize];
                let c = self.verts[vc as usize];
                let ka = (a[0], a[2]);
                let kc = (c[0], c[2]);
                out_by_start
                    .entry(ka)
                    .or_default()
                    .push((i, j, ka, kc, a[1], c[1], va, vc));
            }
        }

        let is_convex = |verts: &[[i32; 3]], vs: &[i32]| -> bool {
            let l = vs.len();
            if l < 3 || l > NVP {
                return false;
            }
            let mut area2 = 0i64;
            for k in 0..l {
                let a = verts[vs[k] as usize];
                let b = verts[vs[(k + 1) % l] as usize];
                let c = verts[vs[(k + 2) % l] as usize];
                if a[0] == b[0] && a[2] == b[2] {
                    return false;
                }
                let cr = (b[0] - a[0]) as i64 * (c[2] - a[2]) as i64
                    - (b[2] - a[2]) as i64 * (c[0] - a[0]) as i64;
                if cr > 0 {
                    return false;
                }
                area2 += a[0] as i64 * b[2] as i64 - a[2] as i64 * b[0] as i64;
            }
            area2 != 0
        };

        let mut cands: Vec<(usize, usize, OpenEdge, OpenEdge)> = Vec::new();
        let mut used_edges: HashSet<(usize, usize)> = HashSet::new();

        for i in 0..self.m {
            let n = self.count[i];
            for j in 0..n {
                if self.nei[i][j] >= 0 {
                    continue;
                }
                let va = self.poly[i][j];
                let vc = self.poly[i][(j + 1) % n];
                let a = self.verts[va as usize];
                let c = self.verts[vc as usize];
                let ka = (a[0], a[2]);
                let kc = (c[0], c[2]);
                let ya = a[1] as i64;
                let yc = c[1] as i64;
                let dx = (kc.0 - ka.0) as i64;
                let dz = (kc.1 - ka.1) as i64;
                let l2 = dx * dx + dz * dz;
                if l2 == 0 {
                    continue;
                }
                let l = (l2 as f64).sqrt();
                let mut chains: Vec<(OpenEdge, OpenEdge)> = Vec::new();
                if let Some(list1) = out_by_start.get(&kc) {
                    for &e1 in list1 {
                        if e1.0 == i || (yc - e1.4 as i64).abs() > CLIMB {
                            continue;
                        }
                        let kb = e1.3;
                        if kb == ka || kb == kc {
                            continue;
                        }
                        if let Some(list2) = out_by_start.get(&kb) {
                            for &e2 in list2 {
                                if e2.0 == i || e2.3 != ka || (ya - e2.5 as i64).abs() > CLIMB {
                                    continue;
                                }
                                if (e1.5 as i64 - e2.4 as i64).abs() > CLIMB {
                                    continue;
                                }
                                let bx = (kb.0 - ka.0) as i64;
                                let bz = (kb.1 - ka.1) as i64;
                                let t = (bx * dx + bz * dz) as f64 / (l2 as f64);
                                if !(t > 0.0 && t < 1.0) {
                                    continue;
                                }
                                if ((dx * bz - dz * bx).abs() as f64) / l > LAND_REACH {
                                    continue;
                                }
                                let yh = ya as f64 + t * ((yc - ya) as f64);
                                if (e1.5 as f64 - yh).abs() > CLIMB as f64
                                    || (e2.4 as f64 - yh).abs() > CLIMB as f64
                                {
                                    continue;
                                }
                                chains.push((e1, e2));
                            }
                        }
                    }
                }
                if chains.len() == 1 {
                    let (e1, e2) = chains[0];
                    let k0 = (i, j);
                    let k1 = (e1.0, e1.1);
                    let k2 = (e2.0, e2.1);
                    if !used_edges.contains(&k0)
                        && !used_edges.contains(&k1)
                        && !used_edges.contains(&k2)
                        && self.area[i] == self.area[e1.0]
                        && self.area[i] == self.area[e2.0]
                    {
                        used_edges.insert(k0);
                        used_edges.insert(k1);
                        used_edges.insert(k2);
                        cands.push((i, j, e1, e2));
                    }
                }
            }
        }

        if cands.is_empty() {
            return;
        }

        let mut touched_poly: HashSet<usize> = HashSet::new();
        let mut drop_link = vec![false; self.links.len()];

        let fix_neighbor = |verts: &[[i32; 3]],
                            poly: &[[i32; NVP]],
                            count: &[usize],
                            nei: &mut [[i32; NVP]],
                            nb: usize,
                            old_p: i32,
                            new_p: i32,
                            col_a: (i32, i32),
                            col_c: (i32, i32)| {
            let nn = count[nb];
            for r in 0..nn {
                if nei[nb][r] == old_p {
                    let u = verts[poly[nb][r] as usize];
                    let w = verts[poly[nb][(r + 1) % nn] as usize];
                    if (u[0], u[2]) == col_c && (w[0], w[2]) == col_a {
                        nei[nb][r] = new_p;
                        return;
                    }
                }
            }
            for r in 0..nn {
                if nei[nb][r] == old_p {
                    nei[nb][r] = new_p;
                    return;
                }
            }
        };

        for (p, j, e1, e2) in cands {
            let (q1, r1, vb) = (e1.0, e1.1, e1.7);
            let (q2, r2) = (e2.0, e2.1);
            if touched_poly.contains(&p) || touched_poly.contains(&q1) || touched_poly.contains(&q2)
            {
                continue;
            }
            if self.nei[p][j] >= 0 || self.nei[q1][r1] >= 0 || self.nei[q2][r2] >= 0 {
                continue;
            }
            let n = self.count[p];
            let mut ring_v = Vec::with_capacity(n + 1);
            for k in 0..=j {
                ring_v.push(self.poly[p][k]);
            }
            ring_v.push(vb);
            for k in (j + 1)..n {
                ring_v.push(self.poly[p][k]);
            }

            let mut ring_n = Vec::with_capacity(n + 1);
            for k in 0..j {
                ring_n.push(self.nei[p][k]);
            }
            ring_n.push(q2 as i32);
            ring_n.push(q1 as i32);
            for k in (j + 1)..n {
                ring_n.push(self.nei[p][k]);
            }

            let mut ring_orig = Vec::with_capacity(n + 1);
            for k in 0..j {
                ring_orig.push(k as i32);
            }
            ring_orig.push(-1);
            ring_orig.push(-1);
            for k in (j + 1)..n {
                ring_orig.push(k as i32);
            }

            let m_new = n + 1;
            if m_new <= NVP && is_convex(&self.verts, &ring_v) {
                let mut pr = [-1i32; NVP];
                let mut nr = [-1i32; NVP];
                for k in 0..m_new {
                    pr[k] = ring_v[k];
                    nr[k] = ring_n[k];
                }
                self.poly[p] = pr;
                self.count[p] = m_new;
                self.nei[p] = nr;
                self.nei[q2][r2] = p as i32;
                self.nei[q1][r1] = p as i32;
                for (idx, l) in self.links.iter_mut().enumerate() {
                    if l[0] == p as i32 {
                        let oe = l[1] as usize;
                        if oe == j {
                            drop_link[idx] = true;
                        } else if oe > j {
                            l[1] = (oe + 1) as i32;
                        }
                    }
                }
                touched_poly.insert(p);
                touched_poly.insert(q1);
                touched_poly.insert(q2);
                continue;
            }

            let bi = j + 1;
            let mut split = None;
            for step in 2..(m_new - 1) {
                let ki = (bi + step) % m_new;
                let h1_idx: Vec<usize> = (0..=step).map(|t| (bi + t) % m_new).collect();
                let h2_idx: Vec<usize> = (0..=(m_new - step)).map(|t| (ki + t) % m_new).collect();
                let h1_v: Vec<i32> = h1_idx.iter().map(|&t| ring_v[t]).collect();
                let h2_v: Vec<i32> = h2_idx.iter().map(|&t| ring_v[t]).collect();
                if is_convex(&self.verts, &h1_v) && is_convex(&self.verts, &h2_v) {
                    split = Some((h1_idx, h2_idx, h1_v, h2_v));
                    break;
                }
            }
            let Some((h1_idx, h2_idx, h1_v, h2_v)) = split else {
                continue;
            };
            let p2 = self.poly.len();
            let mut h1_pr = [-1i32; NVP];
            let mut h1_nr = [-1i32; NVP];
            for (k, &v) in h1_v.iter().enumerate() {
                h1_pr[k] = v;
            }
            for k in 0..(h1_idx.len() - 1) {
                h1_nr[k] = ring_n[h1_idx[k]];
            }
            h1_nr[h1_idx.len() - 1] = p2 as i32;

            let mut h2_pr = [-1i32; NVP];
            let mut h2_nr = [-1i32; NVP];
            for (k, &v) in h2_v.iter().enumerate() {
                h2_pr[k] = v;
            }
            for k in 0..(h2_idx.len() - 1) {
                h2_nr[k] = ring_n[h2_idx[k]];
            }
            h2_nr[h2_idx.len() - 1] = p as i32;

            self.poly[p] = h1_pr;
            self.count[p] = h1_v.len();
            self.nei[p] = h1_nr;
            self.poly.push(h2_pr);
            self.count.push(h2_v.len());
            self.dsrc.push(self.dsrc[p]);
            self.nei.push(h2_nr);
            self.area.push(self.area[p]);
            self.nei[q1][r1] = p as i32;
            self.nei[q2][r2] = p2 as i32;

            let mut orig_map: HashMap<i32, (usize, usize)> = HashMap::new();
            for (new_e, &ridx) in h1_idx[..h1_idx.len() - 1].iter().enumerate() {
                let oe = ring_orig[ridx];
                if oe >= 0 {
                    orig_map.insert(oe, (p, new_e));
                }
            }
            for (new_e, &ridx) in h2_idx[..h2_idx.len() - 1].iter().enumerate() {
                let oe = ring_orig[ridx];
                if oe >= 0 {
                    orig_map.insert(oe, (p2, new_e));
                    let nb = ring_n[ridx];
                    if nb >= 0 {
                        let u = self.verts[ring_v[ridx] as usize];
                        let w = self.verts[ring_v[(ridx + 1) % m_new] as usize];
                        fix_neighbor(
                            &self.verts,
                            &self.poly,
                            &self.count,
                            &mut self.nei,
                            nb as usize,
                            p as i32,
                            p2 as i32,
                            (u[0], u[2]),
                            (w[0], w[2]),
                        );
                    }
                }
            }
            for (idx, l) in self.links.iter_mut().enumerate() {
                if l[0] == p as i32 {
                    let oe = l[1];
                    if oe == j as i32 {
                        drop_link[idx] = true;
                    } else if let Some(&(np, ne)) = orig_map.get(&oe) {
                        l[0] = np as i32;
                        l[1] = ne as i32;
                    } else {
                        drop_link[idx] = true;
                    }
                }
            }
            touched_poly.insert(p);
            touched_poly.insert(p2);
            touched_poly.insert(q1);
            touched_poly.insert(q2);
        }

        self.m = self.poly.len();
        if !self.links.is_empty() {
            let mut kept = Vec::with_capacity(self.links.len());
            for (idx, &l) in self.links.iter().enumerate() {
                if !drop_link[idx] {
                    kept.push(l);
                }
            }
            self.links = kept;
        }
    }

    fn compute_bounds_and_buckets(&mut self) {
        self.lo = Vec::with_capacity(self.m);
        self.hi = Vec::with_capacity(self.m);
        let n_side = (CELLS / GRID) as usize;
        let n_buckets = n_side * n_side;
        let mut rows: Vec<(usize, usize)> = Vec::new();
        for i in 0..self.m {
            let mut lo = [i32::MAX; 3];
            let mut hi = [i32::MIN; 3];
            for j in 0..self.count[i] {
                let v = self.verts[self.poly[i][j] as usize];
                for c in 0..3 {
                    if v[c] < lo[c] {
                        lo[c] = v[c];
                    }
                    if v[c] > hi[c] {
                        hi[c] = v[c];
                    }
                }
            }
            self.lo.push(lo);
            self.hi.push(hi);
            let bx0 = (lo[0].div_euclid(GRID)).clamp(0, n_side as i32 - 1) as usize;
            let bx1 = (hi[0].div_euclid(GRID)).clamp(0, n_side as i32 - 1) as usize;
            let bz0 = (lo[2].div_euclid(GRID)).clamp(0, n_side as i32 - 1) as usize;
            let bz1 = (hi[2].div_euclid(GRID)).clamp(0, n_side as i32 - 1) as usize;
            for bx in bx0..=bx1 {
                for bz in bz0..=bz1 {
                    rows.push((bx * n_side + bz, i));
                }
            }
        }
        rows.sort_unstable();
        self.bucket_poly = rows.iter().map(|&(_, p)| p).collect();
        self.bucket_at = vec![0usize; n_buckets + 1];
        let mut pos = 0usize;
        for b in 0..=n_buckets {
            while pos < rows.len() && rows[pos].0 < b {
                pos += 1;
            }
            self.bucket_at[b] = pos;
        }
    }

    #[inline]
    pub fn edge(&self, i: usize, j: usize) -> ([i32; 3], [i32; 3]) {
        let n = self.count[i];
        (
            self.verts[self.poly[i][j] as usize],
            self.verts[self.poly[i][(j + 1) % n] as usize],
        )
    }

    /// Polygon i's kept detail mesh (`keeps[i]`): its vertices (its own first) and triangles.
    #[inline]
    pub fn detail_slice(&self, i: usize) -> (&[[f32; 3]], &[[u8; 3]]) {
        let s = self.dsrc[i];
        (
            &self.dv[self.dvo[s]..self.dvo[s + 1]],
            &self.dt[self.dto[s]..self.dto[s + 1]],
        )
    }

    /// The vertex (index into the polygon's list) its packed list begins with: pack's order, the least by Morton
    /// code of (vx, vz), then vy, then vertex index.
    pub fn lead(&self, i: usize) -> usize {
        (0..self.count[i])
            .min_by_key(|&j| {
                let v = self.poly[i][j];
                let p = self.verts[v as usize];
                (morton(p[0], p[2]), p[1], v)
            })
            .unwrap_or(0)
    }

    /// How many triangles polygon i's height mesh has (`tri`).
    #[inline]
    pub fn tris(&self, i: usize) -> usize {
        if self.keeps[i] {
            let s = self.dsrc[i];
            self.dto[s + 1] - self.dto[s]
        } else {
            self.count[i].saturating_sub(2)
        }
    }

    /// Triangle t of polygon i's height mesh, the one source of its heights, corners (x, height voxels, z) in
    /// cells: its detail mesh where it keeps one (a polygon whose footprint overlaps another's: `overlapping`), else
    /// Detour's triangulation of a polygon without a detail mesh (dtCreateNavMeshData's: a fan from its first
    /// vertex as packed, `lead`, triangle t its vertices 0, t + 1, t + 2).
    #[inline]
    pub fn tri(&self, i: usize, t: usize) -> [[f64; 3]; 3] {
        let f = |v: [f32; 3]| [v[0] as f64, v[1] as f64, v[2] as f64];
        if self.keeps[i] {
            let (v, tr) = self.detail_slice(i);
            let k = tr[t];
            [f(v[k[0] as usize]), f(v[k[1] as usize]), f(v[k[2] as usize])]
        } else {
            let n = self.count[i];
            let l = self.lead(i);
            let g = |j: usize| {
                let v = self.verts[self.poly[i][(l + j) % n] as usize];
                [v[0] as f64, v[1] as f64, v[2] as f64]
            };
            [g(0), g(t + 1), g(t + 2)]
        }
    }

    /// Polygon `i`'s height (voxels) at `(px, pz)` in cells (Detour's `getPolyHeight`, Walk.lua's heightAt): the
    /// triangle of its height mesh (`tri`) holding the point, else the nearest point of its triangles' edges; `NaN`
    /// when it has no triangle (a polygon Recast could not triangulate).
    pub fn height(&self, i: usize, px: f64, pz: f64) -> f64 {
        let nt = self.tris(i);
        for t in 0..nt {
            let [a, b, c] = self.tri(i, t);
            let den = (b[2] - c[2]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[2] - c[2]);
            if den == 0.0 {
                continue;
            }
            let l1 = ((b[2] - c[2]) * (px - c[0]) + (c[0] - b[0]) * (pz - c[2])) / den;
            let l2 = ((c[2] - a[2]) * (px - c[0]) + (a[0] - c[0]) * (pz - c[2])) / den;
            let l3 = 1.0 - l1 - l2;
            if l1 >= 0.0 && l2 >= 0.0 && l3 >= 0.0 {
                return l1 * a[1] + l2 * b[1] + l3 * c[1];
            }
        }
        let mut best_d = f64::INFINITY;
        let mut best_h = f64::NAN;
        for t in 0..nt {
            let tr = self.tri(i, t);
            for k in 0..3 {
                let a = tr[k];
                let b = tr[(k + 1) % 3];
                let ex = b[0] - a[0];
                let ez = b[2] - a[2];
                let l = ex * ex + ez * ez;
                let f = if l > 0.0 {
                    (((px - a[0]) * ex + (pz - a[2]) * ez) / l).clamp(0.0, 1.0)
                } else {
                    0.0
                };
                let dx = a[0] + f * ex - px;
                let dz = a[2] + f * ez - pz;
                let d = dx * dx + dz * dz;
                if d < best_d {
                    best_d = d;
                    best_h = a[1] + f * (b[1] - a[1]);
                }
            }
        }
        best_h
    }

    /// Check if polygon `p` holds point `(px, pz)` in cells (edges count as inside).
    #[inline]
    pub fn contains_poly(&self, p: usize, px: f64, pz: f64) -> bool {
        let n = self.count[p];
        for j in 0..n {
            let va = self.verts[self.poly[p][j] as usize];
            let vb = self.verts[self.poly[p][(j + 1) % n] as usize];
            let ex = (vb[0] - va[0]) as f64;
            let ez = (vb[2] - va[2]) as f64;
            let dx = px - va[0] as f64;
            let dz = pz - va[2] as f64;
            if ex * dz - ez * dx > 0.0 {
                return false;
            }
        }
        true
    }

    /// Polygons holding `(px, pz)` (in cells): `[(poly_idx, height_voxels)]`.
    pub fn holding_one(&self, px: f64, pz: f64) -> Vec<(usize, f64)> {
        let mut out = Vec::new();
        if self.m == 0 {
            return out;
        }
        let n_side = (CELLS / GRID) as i32;
        let bx = (px / GRID as f64).floor() as i32;
        let bz = (pz / GRID as f64).floor() as i32;
        let bx = bx.clamp(0, n_side - 1) as usize;
        let bz = bz.clamp(0, n_side - 1) as usize;
        let k = bx * n_side as usize + bz;
        for &p in &self.bucket_poly[self.bucket_at[k]..self.bucket_at[k + 1]] {
            if self.contains_poly(p, px, pz) {
                out.push((p, self.height(p, px, pz)));
            }
        }
        out
    }

    /// Nearest point of any polygon within `reach` cells of `(px, pz)`: `[(poly, x, z, height)]` sorted by distance then poly.
    pub fn nearest(&self, px: f64, pz: f64, reach: f64) -> Vec<(usize, f64, f64, f64)> {
        if self.m == 0 {
            return Vec::new();
        }
        let n_side = (CELLS / GRID) as i32;
        let bx0 = ((px - reach) / GRID as f64).floor() as i32;
        let bz0 = ((pz - reach) / GRID as f64).floor() as i32;
        let bx1 = ((px + reach) / GRID as f64).floor() as i32;
        let bz1 = ((pz + reach) / GRID as f64).floor() as i32;
        let bx0 = bx0.clamp(0, n_side - 1) as usize;
        let bz0 = bz0.clamp(0, n_side - 1) as usize;
        let bx1 = bx1.clamp(0, n_side - 1) as usize;
        let bz1 = bz1.clamp(0, n_side - 1) as usize;

        let mut cand = BTreeSet::new();
        for bx in bx0..=bx1 {
            for bz in bz0..=bz1 {
                let k = bx * n_side as usize + bz;
                for &p in &self.bucket_poly[self.bucket_at[k]..self.bucket_at[k + 1]] {
                    cand.insert(p);
                }
            }
        }

        let mut out: Vec<(f64, usize, f64, f64, f64)> = Vec::new();
        for i in cand {
            let mut best: Option<(f64, f64, f64)> = None;
            let n = self.count[i];
            for j in 0..n {
                let (a, b) = self.edge(i, j);
                let ax = a[0] as f64;
                let az = a[2] as f64;
                let ex = b[0] as f64 - ax;
                let ez = b[2] as f64 - az;
                let l = ex * ex + ez * ez;
                let t = if l == 0.0 {
                    0.0
                } else {
                    (((px - ax) * ex + (pz - az) * ez) / l).clamp(0.0, 1.0)
                };
                let cx = ax + t * ex;
                let cz = az + t * ez;
                let d = (cx - px).hypot(cz - pz);
                if best.is_none_or(|b0| d < b0.0) {
                    best = Some((d, cx, cz));
                }
            }
            if let Some((d, cx, cz)) = best {
                if d <= reach {
                    let h = self.height(i, cx, cz);
                    out.push((d, i, cx, cz, h));
                }
            }
        }
        out.sort_by(|a, b| {
            a.0.total_cmp(&b.0)
                .then_with(|| a.1.cmp(&b.1))
                .then_with(|| a.2.total_cmp(&b.2))
                .then_with(|| a.3.total_cmp(&b.3))
                .then_with(|| a.4.total_cmp(&b.4))
        });
        out.into_iter().map(|(_, i, x, z, h)| (i, x, z, h)).collect()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SeamRow {
    pub a_poly: usize,
    pub a_edge: usize,
    pub b_poly: usize,
    pub b_edge: usize,
    pub lo: i32,
    pub hi: i32,
}

pub fn seam(a: &Adt, b: &Adt, ax: usize) -> Vec<SeamRow> {
    let (k, col) = if ax == 0 { (0usize, 2usize) } else { (2, 0) };
    let edges = |d: &Adt, line: i32| -> Vec<(usize, usize, i32, i32, i32, i32)> {
        let mut out = Vec::new();
        if d.m == 0 {
            return out;
        }
        for i in 0..d.m {
            if d.lo[i][k] <= line && d.hi[i][k] >= line {
                for j in 0..d.count[i] {
                    if d.nei[i][j] >= 0 {
                        continue;
                    }
                    let (va, vb) = d.edge(i, j);
                    if va[k] == line && vb[k] == line && va[col] != vb[col] {
                        let (lo_v, hi_v) = if va[col] < vb[col] { (va, vb) } else { (vb, va) };
                        out.push((i, j, lo_v[col], lo_v[1], hi_v[col], hi_v[1]));
                    }
                }
            }
        }
        out
    };

    let ea = edges(a, CELLS);
    let eb = edges(b, 0);
    let mut out = Vec::new();
    for &(i, j, a0, ah0, a1, ah1) in &ea {
        for &(q, r, b0, bh0, b1, bh1) in &eb {
            let lo = a0.max(b0);
            let hi = a1.min(b1);
            if hi <= lo {
                continue;
            }
            let za = |c: i32| {
                (a.base + ah0 as i64) as f64
                    + (ah1 - ah0) as f64 * (c - a0) as f64 / (a1 - a0) as f64
            };
            let zb = |c: i32| {
                (b.base + bh0 as i64) as f64
                    + (bh1 - bh0) as f64 * (c - b0) as f64 / (b1 - b0) as f64
            };
            if (za(lo) - zb(lo)).abs() <= CLIMB as f64 && (za(hi) - zb(hi)).abs() <= CLIMB as f64 {
                out.push(SeamRow {
                    a_poly: i,
                    a_edge: j,
                    b_poly: q,
                    b_edge: r,
                    lo,
                    hi,
                });
            }
        }
    }
    out
}

#[derive(Clone, Copy, Debug)]
pub struct DropRow {
    pub take_adt: usize,
    pub take_poly: usize,
    pub edge: usize,
    pub slot: usize,
    pub slots: usize,
    pub land_adt: usize,
    pub land_poly: usize,
    pub lx: f32,
    pub lz: f32,
}

pub struct Mesh {
    pub map_id: Option<u32>,
    pub keys: Vec<(i32, i32)>,
    pub index: HashMap<(i32, i32), usize>,
    pub adts: Vec<Adt>, // aligned with `keys`
    pub offset: Vec<usize>,
    pub seams: BTreeMap<((i32, i32), usize), Vec<SeamRow>>,
    pub drops: Vec<DropRow>,
    pub comp: Vec<u32>,
    pub n_comp: usize,
    pub comp_drops: Vec<(u32, u32)>,
    pub reach: Vec<u8>,
}

/// Undirected connected components matching SciPy `connected_components(directed=False)`:
/// components are numbered 0, 1, 2, ... in order of each component's lowest vertex index.
pub fn undirected_components(n: usize, edges: &[(usize, usize)]) -> (usize, Vec<u32>) {
    let mut adj: Vec<Vec<usize>> = vec![Vec::new(); n];
    for &(u, v) in edges {
        if u != v {
            adj[u].push(v);
            adj[v].push(u);
        }
    }
    let mut comp = vec![u32::MAX; n];
    let mut next_id = 0u32;
    let mut queue = VecDeque::new();
    for start in 0..n {
        if comp[start] != u32::MAX {
            continue;
        }
        let cid = next_id;
        next_id += 1;
        comp[start] = cid;
        queue.push_back(start);
        while let Some(u) = queue.pop_front() {
            for &v in &adj[u] {
                if comp[v] == u32::MAX {
                    comp[v] = cid;
                    queue.push_back(v);
                }
            }
        }
    }
    (next_id as usize, comp)
}

pub fn directed_reach(n: usize, drops: &[(u32, u32)], seeds: &HashSet<u32>) -> Vec<u8> {
    let mut out = vec![0u8; n];
    let mut adj: HashMap<u32, Vec<u32>> = HashMap::new();
    for &(a, b) in drops {
        adj.entry(a).or_default().push(b);
    }
    let mut stack: Vec<u32> = Vec::with_capacity(seeds.len());
    for &s in seeds {
        if (s as usize) < n {
            out[s as usize] = WALK;
            stack.push(s);
        }
    }
    while let Some(c) = stack.pop() {
        if let Some(nexts) = adj.get(&c) {
            for &b in nexts {
                if out[b as usize] == 0 {
                    out[b as usize] = DROP;
                    stack.push(b);
                }
            }
        }
    }
    out
}

pub fn joined(
    subs: BTreeMap<(i32, i32), BakedAdt>,
    seeds: &[(f64, f64, f64)],
    map_id: Option<u32>,
    verbose: bool,
) -> Result<Mesh> {
    let keys: Vec<(i32, i32)> = subs.keys().copied().collect();
    let index: HashMap<(i32, i32), usize> = keys.iter().enumerate().map(|(i, &k)| (k, i)).collect();
    let raw_list: Vec<((i32, i32), BakedAdt)> = subs.into_iter().collect();

    // Construct ADTs in parallel (weld + T-junctions + locate buckets) while preserving exact sorted key order.
    let mut adts: Vec<Adt> = raw_list
        .into_par_iter()
        .map(|((tx, ty), sub)| Adt::from_baked(tx, ty, sub))
        .collect();

    let mut offset = Vec::with_capacity(keys.len() + 1);
    offset.push(0);
    for a in &adts {
        offset.push(offset.last().unwrap() + a.m);
    }
    let total = *offset.last().unwrap();
    let over = overlapping(&adts, &offset);
    adts.par_iter_mut().enumerate().for_each(|(ki, a)| {
        a.keep_detail(&over[offset[ki]..offset[ki + 1]])
    });
    if verbose {
        let kept = over.iter().filter(|&&o| o).count();
        println!("{} ADTs, {total} polygons, {kept} overlapping another (their detail kept)", keys.len());
    }

    let mut edges: Vec<(usize, usize)> = Vec::new();
    for (ki, a) in adts.iter().enumerate() {
        if a.m == 0 {
            continue;
        }
        let base = offset[ki];
        for i in 0..a.m {
            for j in 0..a.count[i] {
                let nb = a.nei[i][j];
                if nb >= 0 {
                    edges.push((base + i, base + nb as usize));
                }
            }
        }
    }

    let mut seams = BTreeMap::new();
    let mut total_seams = 0usize;
    for (ki, &k) in keys.iter().enumerate() {
        let a = &adts[ki];
        if a.m == 0 {
            continue;
        }
        for (ax, nk) in [(0usize, (k.0 - 1, k.1)), (1usize, (k.0, k.1 - 1))] {
            let Some(&nki) = index.get(&nk) else {
                continue;
            };
            let b = &adts[nki];
            if b.m == 0 {
                continue;
            }
            let s = seam(a, b, ax);
            total_seams += s.len();
            for row in &s {
                edges.push((offset[ki] + row.a_poly, offset[nki] + row.b_poly));
            }
            seams.insert((k, ax), s);
        }
    }
    if verbose {
        println!("{total_seams} seams");
    }

    let (n_comp, comp) = undirected_components(total, &edges);
    drop(edges);
    if verbose {
        println!("{n_comp} components");
    }

    // Resolve drops in parallel across all ADTs (read-only borrow of `adts`), preserving exact `keys` order!
    let border = bake::border_cells() as f64;
    let per_adt_drops: Vec<(Vec<DropRow>, usize)> = (0..keys.len())
        .into_par_iter()
        .map(|ki| {
            let k = keys[ki];
            let a = &adts[ki];
            if a.m == 0 || a.links.is_empty() {
                return (Vec::new(), 0);
            }
            resolve_adt_drops(ki, k, a, &adts, &index, border)
        })
        .collect();

    // Free raw links now that drops are resolved.
    for a in &mut adts {
        a.links = Vec::new();
        a.links.shrink_to_fit();
    }

    let mut drops = Vec::new();
    let mut lost = 0usize;
    for (rows, l) in per_adt_drops {
        drops.extend(rows);
        lost += l;
    }
    if verbose {
        println!("{} drops, {lost} without a landing", drops.len());
    }

    let mut comp_drops: Vec<(u32, u32)> = drops
        .iter()
        .filter_map(|d| {
            let fc = comp[offset[d.take_adt] + d.take_poly];
            let tc = comp[offset[d.land_adt] + d.land_poly];
            if fc != tc { Some((fc, tc)) } else { None }
        })
        .collect();
    comp_drops.sort_unstable();
    comp_drops.dedup();

    let mut mesh = Mesh {
        map_id,
        keys,
        index,
        adts,
        offset,
        seams,
        drops,
        comp,
        n_comp,
        comp_drops,
        reach: Vec::new(),
    };

    let mut seed_comps = HashSet::new();
    for &(x, y, z) in seeds {
        for g in locate(&mesh, x, y, Some(z)) {
            seed_comps.insert(mesh.comp[g]);
        }
    }
    mesh.reach = directed_reach(mesh.n_comp, &mesh.comp_drops, &seed_comps);
    if verbose {
        let w = mesh.reach.iter().filter(|&&r| r == WALK).count();
        let d = mesh.reach.iter().filter(|&&r| r == DROP).count();
        println!("reach: {w} components walked to, {d} dropped to");
    }
    Ok(mesh)
}

fn resolve_adt_drops(
    ki: usize,
    k: (i32, i32),
    a: &Adt,
    adts: &[Adt],
    index: &HashMap<(i32, i32), usize>,
    border: f64,
) -> (Vec<DropRow>, usize) {
    let links = &a.links;
    let mut by_grid: BTreeMap<(i32, i32), Vec<usize>> = BTreeMap::new();
    for (i, l) in links.iter().enumerate() {
        let lx = l[5] as f64 - border + 0.5;
        let lz = l[6] as f64 - border + 0.5;
        let gx = (lx / CELLS as f64).floor() as i32;
        let gz = (lz / CELLS as f64).floor() as i32;
        by_grid.entry((gx, gz)).or_default().push(i);
    }

    let mut rows = Vec::with_capacity(links.len());
    let mut lost = 0usize;

    for ((gx, gz), pick) in by_grid {
        let nk = (k.0 - gx, k.1 - gz);
        let Some(&nki) = index.get(&nk) else {
            lost += pick.len();
            continue;
        };
        let b = &adts[nki];
        if b.m == 0 {
            lost += pick.len();
            continue;
        }
        for i in pick {
            let l = links[i];
            let lx = l[5] as f64 - border + 0.5;
            let lz = l[6] as f64 - border + 0.5;
            let px = lx - (gx * CELLS) as f64;
            let pz = lz - (gz * CELLS) as f64;
            let ly = a.hf + l[7] as f64;
            let take = a.hf + l[4] as f64;
            let lvy = ly - b.base as f64;

            let held = b.holding_one(px, pz);
            let best_held = held
                .into_iter()
                .filter(|&(_, h)| (h - lvy).abs() <= CLIMB as f64)
                .min_by(|&(q1, h1), &(q2, h2)| {
                    (h1 - lvy)
                        .abs()
                        .total_cmp(&(h2 - lvy).abs())
                        .then_with(|| q1.cmp(&q2))
                });

            let (q, h) = if let Some((q, h)) = best_held {
                (q, h)
            } else {
                let near = b
                    .nearest(px, pz, LAND_REACH)
                    .into_iter()
                    .find(|&(_, _, _, h)| (h - lvy).abs() <= CLIMB as f64);
                match near {
                    Some((q, _, _, h)) => (q, h),
                    None => {
                        lost += 1;
                        continue;
                    }
                }
            };

            if (nk == k && q == l[0] as usize) || h + b.base as f64 >= take {
                lost += 1;
                continue;
            }
            rows.push(DropRow {
                take_adt: ki,
                take_poly: l[0] as usize,
                edge: l[1] as usize,
                slot: l[2] as usize,
                slots: l[3] as usize,
                land_adt: nki,
                land_poly: q,
                lx: px as f32,
                lz: pz as f32,
            });
        }
    }
    (rows, lost)
}

pub fn locate(m: &Mesh, x: f64, y: f64, z: Option<f64>) -> Vec<usize> {
    let tx = 32 - (y / TILE).floor() as i32 - 1;
    let ty = 32 - (x / TILE).floor() as i32 - 1;
    let Some(&ki) = m.index.get(&(tx, ty)) else {
        return Vec::new();
    };
    let a = &m.adts[ki];
    if a.m == 0 {
        return Vec::new();
    }
    let px = (y - a.y0) / CS;
    let pz = (x - a.x0) / CS;
    let held = a.holding_one(px, pz);
    if let Some(zv) = z {
        let vz = zv / CH - a.base as f64;
        let best = held
            .into_iter()
            .filter(|&(_, h)| (h - vz).abs() <= CLIMB as f64)
            .min_by(|&(q1, h1), &(q2, h2)| {
                (h1 - vz)
                    .abs()
                    .total_cmp(&(h2 - vz).abs())
                    .then_with(|| q1.cmp(&q2))
            });
        best.map(|(q, _)| vec![m.offset[ki] + q])
            .unwrap_or_default()
    } else {
        held.into_iter().map(|(q, _)| m.offset[ki] + q).collect()
    }
}

/// The Compendium's cells (128x128 per ADT): Walk.lua's sampleGround, over each polygon's height mesh (`Adt::tri`).
pub fn surfaces(a: &Adt, polys: Option<&[usize]>) -> (Vec<usize>, Vec<f64>, Vec<bool>) {
    let mut out: Vec<(usize, f64, bool)> = Vec::new();
    let iter_polys: Vec<usize> = match polys {
        Some(ps) => ps.to_vec(),
        None => (0..a.m).collect(),
    };
    for p in iter_polys {
        let mut sums: HashMap<usize, (f64, usize)> = HashMap::new();
        for t in 0..a.tris(p) {
            let [va, vb, vc] = a.tri(p, t);
            let den = (vb[2] - vc[2]) * (va[0] - vc[0]) + (vc[0] - vb[0]) * (va[2] - vc[2]);
            if den == 0.0 {
                continue;
            }
            let min_x = va[0].min(vb[0]).min(vc[0]);
            let max_x = va[0].max(vb[0]).max(vc[0]);
            let min_z = va[2].min(vb[2]).min(vc[2]);
            let max_z = va[2].max(vb[2]).max(vc[2]);
            let x0 = (((min_x - 1.0) / 2.0).ceil() as i32).max(0);
            let x1 = (((max_x - 1.0) / 2.0).floor() as i32).min(511);
            let z0 = (((min_z - 1.0) / 2.0).ceil() as i32).max(0);
            let z1 = (((max_z - 1.0) / 2.0).floor() as i32).min(511);
            if x0 > x1 || z0 > z1 {
                continue;
            }
            for sx in x0..=x1 {
                let x = 2.0 * sx as f64 + 1.0;
                for sz in z0..=z1 {
                    let z = 2.0 * sz as f64 + 1.0;
                    let l1 = ((vb[2] - vc[2]) * (x - vc[0]) + (vc[0] - vb[0]) * (z - vc[2])) / den;
                    let l2 = ((vc[2] - va[2]) * (x - vc[0]) + (va[0] - vc[0]) * (z - vc[2])) / den;
                    let l3 = 1.0 - l1 - l2;
                    if l1 >= 0.0 && l2 >= 0.0 && l3 >= 0.0 {
                        let h = (l1 * (a.base as f64 + va[1])
                            + l2 * (a.base as f64 + vb[1])
                            + l3 * (a.base as f64 + vc[1]))
                            * CH;
                        let cell = ((sz / 4) as usize) * 128 + ((sx / 4) as usize);
                        let e = sums.entry(cell).or_insert((0.0, 0));
                        e.0 += h;
                        e.1 += 1;
                    }
                }
            }
        }
        let water = a.area[p] == A_WATER;
        for (cell, (s, k)) in sums {
            out.push((cell, s / k as f64, water));
        }
    }
    out.sort_by(|a, b| {
        a.0.cmp(&b.0)
            .then_with(|| a.1.total_cmp(&b.1))
            .then_with(|| a.2.cmp(&b.2))
    });
    let mut cells = Vec::with_capacity(out.len());
    let mut zs = Vec::with_capacity(out.len());
    let mut waters = Vec::with_capacity(out.len());
    for (c, z, w) in out {
        cells.push(c);
        zs.push(z);
        waters.push(w);
    }
    (cells, zs, waters)
}

pub fn cells(a: &Adt, polys: Option<&[usize]>) -> (Vec<u8>, Vec<u8>, BTreeMap<usize, Vec<f64>>) {
    let (cell, z, water) = surfaces(a, polys);
    let mut kinds = vec![0u8; 128 * 128];
    for (&c, &w) in cell.iter().zip(&water) {
        if w {
            kinds[c] = 2;
        }
    }
    for (&c, &w) in cell.iter().zip(&water) {
        if !w {
            kinds[c] = 1;
        }
    }
    let mut spread = vec![0u8; 128 * 128];
    let mut floors = BTreeMap::new();
    let mut i = 0;
    while i < cell.len() {
        let c = cell[i];
        let mut j = i + 1;
        while j < cell.len() && cell[j] == c {
            j += 1;
        }
        let zz = &z[i..j];
        spread[c] = ((zz[zz.len() - 1] - zz[0]).floor() as i64).clamp(0, 255) as u8;
        let mut fl = vec![zz[0]];
        for k in 1..zz.len() {
            if zz[k] - zz[k - 1] > FLOOR {
                fl.push(zz[k]);
            }
        }
        if fl.len() > 1 {
            floors.insert(c, fl);
        }
        i = j;
    }
    (kinds, spread, floors)
}

/// Join all baked ADTs of `map_id` from its bake folder's `.adt` files.
pub fn join_dir(
    ctx: &bake::BakeContext,
    map_id: u32,
    dir: &std::path::Path,
    seeds: &[(f64, f64, f64)],
    verbose: bool,
) -> Result<Mesh> {
    let tiles = ctx.map_tiles(map_id)?;
    let mut keys: Vec<(i32, i32)> = tiles.keys().copied().collect();
    keys.sort();
    let loaded: Vec<Result<((i32, i32), BakedAdt)>> = keys
        .par_iter()
        .map(|&(tx, ty)| {
            let p = dir.join(format!("{tx}_{ty}.adt"));
            ensure!(p.is_file(), "{tx}_{ty} is not baked at {}", p.display());
            let sub = bake::load_adt(&p)?;
            Ok(((tx, ty), sub))
        })
        .collect();
    let mut subs = BTreeMap::new();
    for item in loaded {
        let (k, sub) = item.with_context(|| format!("load baked ADT for map {map_id}"))?;
        subs.insert(k, sub);
    }
    joined(subs, seeds, Some(map_id), verbose)
}

#[cfg(test)]
mod tests {
    use super::edge_parts;

    fn apart(p: &[[i64; 2]], q: &[[i64; 2]]) -> bool {
        edge_parts(p, q) || edge_parts(q, p)
    }

    #[test]
    fn footprints_overlap_whatever_the_winding() {
        // Recast's winding: an inner point's cross product with each edge at most 0
        let square = [[0, 0], [0, 10], [10, 10], [10, 0]];
        let beside = [[10, 0], [10, 10], [20, 10], [20, 0]];
        let corner = [[10, 10], [10, 20], [20, 20], [20, 10]];
        assert!(apart(&square, &beside), "an edge shared is no overlap");
        assert!(apart(&square, &corner), "a corner shared is no overlap");
        let inside = [[2, 2], [2, 4], [4, 4]];
        let reversed = [[2, 2], [4, 4], [2, 4]];
        assert!(!apart(&square, &inside));
        assert!(!apart(&square, &reversed), "a sliver wound the other way still overlaps");
        let wound_back = [[0, 0], [10, 0], [10, 10], [0, 10]];
        assert!(!apart(&wound_back, &inside), "a polygon wound the other way still holds what it holds");
        let flat = [[2, 2], [4, 4], [6, 6]];
        assert!(!apart(&square, &flat), "a polygon with no area inside another");
        assert!(apart(&square, &[[12, 2], [14, 4], [16, 6]]));
    }
}
