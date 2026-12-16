//! Walk lower bound: per-ADT SCC regions, relaxed portal/drop graph, and Goldberg & Harrelson ALT `avoid` landmarks.
//! Ported from `tools/nav/bound.py` with exact SciPy Tarjan SCC numbering and NumPy PCG64 RNG for byte-identical output.
use anyhow::{Result, ensure};
use std::cmp::Reverse;
use std::collections::{BinaryHeap, HashMap};

use crate::bake::{CS, NVP};
use crate::mesh::{CELLS, LAND_REACH, Mesh};

pub const CROSS: f64 = 8.0; // yards: Walk.lua's crossing points on a portal
pub const UNREACHED: u16 = 65535; // a label that reaches no landmark

pub fn gcell(k: (i32, i32)) -> (f64, f64) {
    ((63 - k.1) as f64 * CELLS as f64, (63 - k.0) as f64 * CELLS as f64)
}

pub fn crossings(lo: i32, hi: i32) -> usize {
    (((hi - lo) as f64 * CS / CROSS).ceil() as isize).max(1) as usize
}

/// Strongly connected components matching SciPy `connected_components(directed=True, connection="strong")`:
/// CSR adjacency with sorted deduplicated column indices per row, then iterative Tarjan SCC starting at `v = 0..n`.
pub fn strong_components(n: usize, edges: &[(usize, usize)]) -> (usize, Vec<usize>) {
    if n == 0 {
        return (0, Vec::new());
    }
    let mut adj: Vec<Vec<usize>> = vec![Vec::new(); n];
    for &(u, v) in edges {
        adj[u].push(v);
    }
    for list in &mut adj {
        list.sort_unstable();
        list.dedup();
        // SciPy's iterative Tarjan pops CSR neighbors from the end (descending column order).
        list.reverse();
    }

    let mut index = vec![usize::MAX; n];
    let mut lowlink = vec![0usize; n];
    let mut on_stack = vec![false; n];
    let mut tarjan_stack: Vec<usize> = Vec::new();
    let mut call_stack: Vec<(usize, usize)> = Vec::new();
    let mut labels = vec![0usize; n];
    let mut cur_index = 0usize;
    let mut n_comp = 0usize;

    for start in 0..n {
        if index[start] != usize::MAX {
            continue;
        }
        index[start] = cur_index;
        lowlink[start] = cur_index;
        cur_index += 1;
        tarjan_stack.push(start);
        on_stack[start] = true;
        call_stack.push((start, 0));

        while let Some((v, next_i)) = call_stack.pop() {
            if next_i < adj[v].len() {
                let w = adj[v][next_i];
                call_stack.push((v, next_i + 1));
                if index[w] == usize::MAX {
                    index[w] = cur_index;
                    lowlink[w] = cur_index;
                    cur_index += 1;
                    tarjan_stack.push(w);
                    on_stack[w] = true;
                    call_stack.push((w, 0));
                } else if on_stack[w] && index[w] < lowlink[v] {
                    lowlink[v] = index[w];
                }
            } else {
                if lowlink[v] == index[v] {
                    let cid = n_comp;
                    n_comp += 1;
                    while let Some(w) = tarjan_stack.pop() {
                        on_stack[w] = false;
                        labels[w] = cid;
                        if w == v {
                            break;
                        }
                    }
                }
                if let Some(&(parent, _)) = call_stack.last() {
                    if lowlink[v] < lowlink[parent] {
                        lowlink[parent] = lowlink[v];
                    }
                }
            }
        }
    }
    (n_comp, labels)
}

/// Exact NumPy `np.random.default_rng(1)` (PCG64 XSL-RR-128/64 with SeedSequence(1) initial state
/// and 32-bit buffered Lemire bounded integer for `rng.choice(arr)` when `arr.len() <= u32::MAX`).
struct NpPcg64 {
    state: u128,
    inc: u128,
    has_uint32: bool,
    uinteger: u32,
}

impl NpPcg64 {
    fn default_rng_1() -> Self {
        Self {
            state: 207833532711051698738587646355624148094,
            inc: 194290289479364712180083596243593368443,
            has_uint32: false,
            uinteger: 0,
        }
    }

    #[inline]
    fn next_u64(&mut self) -> u64 {
        const MULT: u128 = (2549297995355413924_u128 << 64) | 4865540595714422341_u128;
        self.state = self.state.wrapping_mul(MULT).wrapping_add(self.inc);
        let x = ((self.state >> 64) as u64) ^ (self.state as u64);
        let rot = (self.state >> 122) as u32;
        x.rotate_right(rot)
    }

    #[inline]
    fn next_u32(&mut self) -> u32 {
        if self.has_uint32 {
            self.has_uint32 = false;
            return self.uinteger;
        }
        let v = self.next_u64();
        self.has_uint32 = true;
        self.uinteger = (v >> 32) as u32;
        v as u32
    }

    /// Exact match for `rng.choice(arr)` returning an index in `0..len` (for `1 <= len <= u32::MAX`).
    fn choice_index(&mut self, len: usize) -> usize {
        debug_assert!(len >= 1 && len <= u32::MAX as usize);
        let rng = (len - 1) as u32;
        let bound = (rng as u64) + 1;
        let mut m = (self.next_u32() as u64) * bound;
        let mut lo = m as u32;
        if lo <= rng {
            let t = ((1u64 << 32) - bound) % bound;
            while (lo as u64) < t {
                m = (self.next_u32() as u64) * bound;
                lo = m as u32;
            }
        }
        (m >> 32) as usize
    }
}

#[derive(Clone, Debug)]
struct Csr {
    at: Vec<usize>,
    cols: Vec<usize>,
}

fn build_csr(rows: &[usize], cols: &[usize], n: usize) -> Csr {
    let mut counts = vec![0usize; n];
    for &r in rows {
        counts[r] += 1;
    }
    let mut at = vec![0usize; n + 1];
    for i in 0..n {
        at[i + 1] = at[i] + counts[i];
    }
    let mut out_cols = vec![0usize; rows.len()];
    let mut pos = at[..n].to_vec();
    for (&r, &c) in rows.iter().zip(cols) {
        out_cols[pos[r]] = c;
        pos[r] += 1;
    }
    Csr { at, cols: out_cols }
}

#[inline]
fn boxdist(a: [f64; 4], b: [f64; 4]) -> f64 {
    let dx = (b[0] - a[2]).max(a[0] - b[2]).max(0.0);
    let dy = (b[1] - a[3]).max(a[1] - b[3]).max(0.0);
    (dx * dx + dy * dy).sqrt()
}

#[derive(Clone, Copy, Debug)]
pub struct DropGroup {
    pub take_adt: usize,
    pub take_poly: usize,
    pub edge: usize,
    pub land_adt: usize,
    pub land_poly: usize,
}

pub struct Bound {
    pub reg: Vec<Vec<usize>>, // per ADT (aligned with M.keys)
    pub seams: HashMap<((i32, i32), usize), Vec<usize>>, // first seam point index of each seam row
    pub ns: usize,
    pub nl: usize,
    pub nd: usize,
    pub groups: Vec<DropGroup>,
    pub lpoly: Vec<usize>,  // global polygon of each landing node
    pub lnode: Vec<usize>,  // landing node index of each drop group
    pub w_d: Vec<i64>,      // yards (rounded down) per drop group
    pub labels: Vec<u16>,   // (ns + nd) * K row-major: backward d(u, L)
    pub flabels: Vec<u16>,  // (ns + nl) * K row-major: forward d(L, u)
    pub marks: Vec<usize>,
    pub k: usize,
}

struct RelaxedGraph {
    ns: usize,
    nl: usize,
    nd: usize,
    boxes: Vec<[f64; 4]>,
    w_d: Vec<i64>,
    dl: Vec<usize>,
    entries: Csr,
    exits: Csr,
    exitreg: Csr,
    entryreg: Csr,
    into: Csr,
    poly: Vec<usize>, // global poly for each seam point 0..ns
}

fn compute_regions(m: &Mesh) -> (Vec<Vec<usize>>, Vec<usize>, Vec<usize>) {
    let n_adts = m.keys.len();
    let mut own_drops: Vec<Vec<(usize, usize)>> = vec![Vec::new(); n_adts];
    for d in &m.drops {
        if d.take_adt == d.land_adt {
            own_drops[d.take_adt].push((d.take_poly, d.land_poly));
        }
    }

    let mut reg = Vec::with_capacity(n_adts);
    let mut base = Vec::with_capacity(n_adts + 1);
    base.push(0usize);
    let total_polys = *m.offset.last().unwrap_or(&0);
    let mut greg = Vec::with_capacity(total_polys);

    for x in 0..n_adts {
        let a = &m.adts[x];
        if a.m == 0 {
            reg.push(Vec::new());
            base.push(*base.last().unwrap());
            continue;
        }
        let mut edges = Vec::with_capacity(a.m * NVP + own_drops[x].len());
        for i in 0..a.m {
            for j in 0..a.count[i] {
                let nb = a.nei[i][j];
                if nb >= 0 {
                    edges.push((i, nb as usize));
                }
            }
        }
        edges.extend_from_slice(&own_drops[x]);
        let (n_scc, lab) = strong_components(a.m, &edges);
        let b = *base.last().unwrap();
        for &l in &lab {
            greg.push(b + l);
        }
        reg.push(lab);
        base.push(b + n_scc);
    }
    (reg, base, greg)
}

fn build_graph(m: &Mesh, verbose: bool) -> (Bound, RelaxedGraph) {
    let (reg, base, greg) = compute_regions(m);
    let nreg = *base.last().unwrap();

    let mut px = Vec::new();
    let mut py = Vec::new();
    let mut r1 = Vec::new();
    let mut r2 = Vec::new();
    let mut sp = Vec::new();
    let mut seams_map: HashMap<((i32, i32), usize), Vec<usize>> = HashMap::new();

    for (x, &k) in m.keys.iter().enumerate() {
        let (gx, gy) = gcell(k);
        for (ax, nk) in [(0usize, (k.0 - 1, k.1)), (1usize, (k.0, k.1 - 1))] {
            let Some(rows) = m.seams.get(&(k, ax)) else {
                continue;
            };
            if rows.is_empty() {
                continue;
            }
            let nki = m.index[&nk];
            let mut firsts = Vec::with_capacity(rows.len());
            for row in rows {
                firsts.push(px.len());
                let cnt = crossings(row.lo, row.hi);
                for c in 0..cnt {
                    let col = row.lo as f64
                        + (row.hi - row.lo) as f64 * (c as f64 + 0.5) / (cnt as f64);
                    if ax == 0 {
                        px.push(gx + col);
                        py.push(gy + CELLS as f64);
                    } else {
                        px.push(gx + CELLS as f64);
                        py.push(gy + col);
                    }
                    r1.push(base[x] + reg[x][row.a_poly]);
                    sp.push(m.offset[x] + row.a_poly);
                    r2.push(base[nki] + reg[nki][row.b_poly]);
                }
            }
            seams_map.insert((k, ax), firsts);
        }
    }
    let ns = px.len();

    // Drop groups between regions, deduplicated and sorted by (gt * NVP + edge) * (total + 1) + gl
    let total_p = *m.offset.last().unwrap() as u64;
    let stride = total_p + 1;
    let mut group_keys: Vec<u128> = Vec::new();
    for d in &m.drops {
        let gt = m.offset[d.take_adt] + d.take_poly;
        let gl = m.offset[d.land_adt] + d.land_poly;
        if greg[gt] != greg[gl] {
            let key = ((gt as u128 * NVP as u128) + d.edge as u128) * (stride as u128) + gl as u128;
            group_keys.push(key);
        }
    }
    group_keys.sort_unstable();
    group_keys.dedup();
    let nd = group_keys.len();

    let mut groups = Vec::with_capacity(nd);
    let mut ggl_list = Vec::with_capacity(nd);
    for key in group_keys {
        let gte = (key / stride as u128) as usize;
        let ggl = (key % stride as u128) as usize;
        let gtp = gte / NVP;
        let ged = gte % NVP;
        let tk = m.offset.partition_point(|&o| o <= gtp) - 1;
        let lk = m.offset.partition_point(|&o| o <= ggl) - 1;
        groups.push(DropGroup {
            take_adt: tk,
            take_poly: gtp - m.offset[tk],
            edge: ged,
            land_adt: lk,
            land_poly: ggl - m.offset[lk],
        });
        ggl_list.push(ggl);
    }

    // Unique sorted landing polygons `lpoly` and inverse `lnode`
    let mut lpoly = ggl_list.clone();
    lpoly.sort_unstable();
    lpoly.dedup();
    let nl = lpoly.len();
    let lnode: Vec<usize> = ggl_list
        .iter()
        .map(|g| lpoly.binary_search(g).unwrap())
        .collect();

    let mut seg = vec![[0.0f64; 4]; nd];
    let mut land = vec![[0.0f64; 4]; nl];
    for (s, g) in groups.iter().enumerate() {
        let a_t = &m.adts[g.take_adt];
        let (gx, gy) = gcell(m.keys[g.take_adt]);
        let (va, vc) = a_t.edge(g.take_poly, g.edge);
        seg[s] = [
            gx + va[2].min(vc[2]) as f64,
            gy + va[0].min(vc[0]) as f64,
            gx + va[2].max(vc[2]) as f64,
            gy + va[0].max(vc[0]) as f64,
        ];

        let a_l = &m.adts[g.land_adt];
        let (lgx, lgy) = gcell(m.keys[g.land_adt]);
        let lo = a_l.lo[g.land_poly];
        let hi = a_l.hi[g.land_poly];
        land[lnode[s]] = [
            lgx + lo[2] as f64 - LAND_REACH,
            lgy + lo[0] as f64 - LAND_REACH,
            lgx + hi[2] as f64 + LAND_REACH,
            lgy + hi[0] as f64 + LAND_REACH,
        ];
    }

    let w_d: Vec<i64> = (0..nd)
        .map(|s| (boxdist(seg[s], land[lnode[s]]) * CS).floor() as i64)
        .collect();

    if verbose {
        println!("{nreg} regions, {ns} seam points, {nd} drop groups, {nl} landing polygons");
    }

    let n_all = ns + nl + nd;
    let mut boxes = Vec::with_capacity(n_all);
    for i in 0..ns {
        boxes.push([px[i], py[i], px[i], py[i]]);
    }
    boxes.extend_from_slice(&land);
    boxes.extend_from_slice(&seg);

    let mut ent_r = Vec::with_capacity(2 * ns + nl);
    let mut ent_n = Vec::with_capacity(2 * ns + nl);
    ent_r.extend_from_slice(&r1);
    ent_r.extend_from_slice(&r2);
    for &lp in &lpoly {
        ent_r.push(greg[lp]);
    }
    for i in 0..ns {
        ent_n.push(i);
    }
    for i in 0..ns {
        ent_n.push(i);
    }
    for i in 0..nl {
        ent_n.push(ns + i);
    }

    let mut ext_r = Vec::with_capacity(2 * ns + nd);
    let mut ext_n = Vec::with_capacity(2 * ns + nd);
    ext_r.extend_from_slice(&r1);
    ext_r.extend_from_slice(&r2);
    for g in &groups {
        ext_r.push(greg[m.offset[g.take_adt] + g.take_poly]);
    }
    for i in 0..ns {
        ext_n.push(i);
    }
    for i in 0..ns {
        ext_n.push(i);
    }
    for i in 0..nd {
        ext_n.push(ns + nl + i);
    }

    let entries = build_csr(&ent_r, &ent_n, nreg);
    let exits = build_csr(&ext_r, &ext_n, nreg);
    let exitreg = build_csr(&ext_n, &ext_r, n_all);
    let entryreg = build_csr(&ent_n, &ent_r, n_all);
    let dg_ids: Vec<usize> = (0..nd).map(|i| ns + nl + i).collect();
    let into = build_csr(&lnode, &dg_ids, nl);
    let dl: Vec<usize> = lnode.iter().map(|&l| ns + l).collect();

    if verbose {
        let mut pairs: u64 = 0;
        for r in 0..nreg {
            let e = (entries.at[r + 1] - entries.at[r]) as u64;
            let x = (exits.at[r + 1] - exits.at[r]) as u64;
            pairs += e * x;
        }
        println!("entry x exit pairs {pairs}");
    }

    let bound = Bound {
        reg,
        seams: seams_map,
        ns,
        nl,
        nd,
        groups,
        lpoly,
        lnode,
        w_d: w_d.clone(),
        labels: Vec::new(),
        flabels: Vec::new(),
        marks: Vec::new(),
        k: 0,
    };
    let graph = RelaxedGraph {
        ns,
        nl,
        nd,
        boxes,
        w_d,
        dl,
        entries,
        exits,
        exitreg,
        entryreg,
        into,
        poly: sp,
    };
    (bound, graph)
}

fn distances(g: &RelaxedGraph, target: usize, back: bool) -> Result<Vec<u16>> {
    let n = g.ns + g.nl + g.nd;
    let mut d = vec![i64::MAX; n];
    let mut done = vec![false; n];
    let (fat, tat) = if back {
        (&g.exitreg, &g.entries)
    } else {
        (&g.entryreg, &g.exits)
    };

    d[target] = 0;
    let mut buckets: HashMap<i64, Vec<usize>> = HashMap::new();
    buckets.insert(0, vec![target]);
    let mut keys: BinaryHeap<Reverse<i64>> = BinaryHeap::new();
    keys.push(Reverse(0));

    let mut settled = Vec::new();
    while let Some(Reverse(v)) = keys.pop() {
        while let Some(raw) = buckets.remove(&v) {
            settled.clear();
            for u in raw {
                if d[u] == v && !done[u] {
                    done[u] = true;
                    settled.push(u);
                }
            }
            if settled.is_empty() {
                continue;
            }
            for &u in &settled {
                let is_region_side = if back {
                    u < g.ns || u >= g.ns + g.nl
                } else {
                    u < g.ns + g.nl
                };
                if is_region_side {
                    let bu = g.boxes[u];
                    for &r in &fat.cols[fat.at[u]..fat.at[u + 1]] {
                        for &ee in &tat.cols[tat.at[r]..tat.at[r + 1]] {
                            if !done[ee] {
                                let nd = v + (boxdist(g.boxes[ee], bu) * CS).floor() as i64;
                                if nd < d[ee] {
                                    d[ee] = nd;
                                    let list = buckets.entry(nd).or_insert_with(|| {
                                        keys.push(Reverse(nd));
                                        Vec::new()
                                    });
                                    list.push(ee);
                                }
                            }
                        }
                    }
                }
                if back {
                    if u >= g.ns && u < g.ns + g.nl {
                        let li = u - g.ns;
                        for &gg in &g.into.cols[g.into.at[li]..g.into.at[li + 1]] {
                            if !done[gg] {
                                let nd = v + g.w_d[gg - g.ns - g.nl];
                                if nd < d[gg] {
                                    d[gg] = nd;
                                    let list = buckets.entry(nd).or_insert_with(|| {
                                        keys.push(Reverse(nd));
                                        Vec::new()
                                    });
                                    list.push(gg);
                                }
                            }
                        }
                    }
                } else if u >= g.ns + g.nl {
                    let l = g.dl[u - g.ns - g.nl];
                    if !done[l] {
                        let nd = v + g.w_d[u - g.ns - g.nl];
                        if nd < d[l] {
                            d[l] = nd;
                            let list = buckets.entry(nd).or_insert_with(|| {
                                keys.push(Reverse(nd));
                                Vec::new()
                            });
                            list.push(l);
                        }
                    }
                }
            }
        }
    }

    let mut out = Vec::with_capacity(n);
    for val in d {
        if val == i64::MAX {
            out.push(UNREACHED);
        } else {
            ensure!(val < UNREACHED as i64, "a distance of {UNREACHED} yards or more");
            out.push(val as u16);
        }
    }
    Ok(out)
}

/// Forward shortest-path tree matching `bound._tree(G, root)` tie-breaking exactly:
/// within each Dial bucket `v`, `S` is sorted ascending, region arcs are emitted before drop-group arcs,
/// and for equal minimum distance to a node `cn`, the earliest parent in that emission order wins.
fn shortest_path_tree(g: &RelaxedGraph, root: usize) -> (Vec<u16>, Vec<isize>) {
    let n = g.ns + g.nl + g.nd;
    let mut d = vec![i64::MAX; n];
    let mut par = vec![-1isize; n];
    let mut done = vec![false; n];
    d[root] = 0;

    let mut buckets: HashMap<i64, Vec<usize>> = HashMap::new();
    buckets.insert(0, vec![root]);
    let mut keys: BinaryHeap<Reverse<i64>> = BinaryHeap::new();
    keys.push(Reverse(0));

    let mut s_nodes = Vec::new();
    let mut cands: Vec<(usize, i64, usize)> = Vec::new(); // (cn, cd, cp)

    while let Some(Reverse(v)) = keys.pop() {
        while let Some(mut raw) = buckets.remove(&v) {
            raw.sort_unstable();
            raw.dedup();
            s_nodes.clear();
            for u in raw {
                if d[u] == v && !done[u] {
                    done[u] = true;
                    s_nodes.push(u);
                }
            }
            if s_nodes.is_empty() {
                continue;
            }
            cands.clear();
            // First: X = S[S < ns + nl] in sorted order
            for &u in &s_nodes {
                if u < g.ns + g.nl {
                    let bu = g.boxes[u];
                    for &r in &g.entryreg.cols[g.entryreg.at[u]..g.entryreg.at[u + 1]] {
                        for &ee in &g.exits.cols[g.exits.at[r]..g.exits.at[r + 1]] {
                            if !done[ee] {
                                let cd = v + (boxdist(g.boxes[ee], bu) * CS).floor() as i64;
                                if cd < d[ee] {
                                    cands.push((ee, cd, u));
                                }
                            }
                        }
                    }
                }
            }
            // Second: Dg = S[S >= ns + nl] in sorted order
            for &u in &s_nodes {
                if u >= g.ns + g.nl {
                    let l = g.dl[u - g.ns - g.nl];
                    let cd = v + g.w_d[u - g.ns - g.nl];
                    if cd < d[l] {
                        cands.push((l, cd, u));
                    }
                }
            }
            if cands.is_empty() {
                continue;
            }
            // Stable sort by (cn, cd): preserves earliest emitter `cp` on equal (cn, cd)!
            cands.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
            let mut prev_cn = usize::MAX;
            for &(cn, cd, cp) in &cands {
                if cn == prev_cn {
                    continue;
                }
                prev_cn = cn;
                d[cn] = cd;
                par[cn] = cp as isize;
                let list = buckets.entry(cd).or_insert_with(|| {
                    keys.push(Reverse(cd));
                    Vec::new()
                });
                list.push(cn);
            }
        }
    }

    let dist_u16 = d
        .into_iter()
        .map(|val| if val == i64::MAX { UNREACHED } else { val as u16 })
        .collect();
    (dist_u16, par)
}

pub fn labels(m: &Mesh, k: usize, verbose: bool) -> Result<Bound> {
    let (mut b, g) = build_graph(m, verbose);
    let (ns, nl, nd) = (b.ns, b.nl, b.nd);
    let n_all = ns + nl + nd;
    b.k = k;
    b.labels = vec![UNREACHED; (ns + nd) * k];
    b.flabels = vec![UNREACHED; (ns + nl) * k];
    if ns == 0 || k == 0 {
        return Ok(b);
    }

    // Largest component (lowest ID on tie, matching np.argmax(np.bincount(M.comp)))
    let mut comp_counts = vec![0usize; m.n_comp];
    for &c in &m.comp {
        comp_counts[c as usize] += 1;
    }
    let big = comp_counts
        .iter()
        .enumerate()
        .max_by(|(i1, c1), (i2, c2)| c1.cmp(c2).then_with(|| i2.cmp(i1)))
        .map(|(i, _)| i as u32)
        .unwrap_or(0);
    let seed = g
        .poly
        .iter()
        .position(|&p| m.comp[p] == big)
        .unwrap_or(0);

    let (d_back, d_fwd) = rayon::join(|| distances(&g, seed, true), || distances(&g, seed, false));
    let d_back = d_back?;
    let d_fwd = d_fwd?;
    let mut scc_mask = vec![false; ns];
    let mut scc_nodes = Vec::new();
    for i in 0..ns {
        if d_back[i] < UNREACHED && d_fwd[i] < UNREACHED {
            scc_mask[i] = true;
            scc_nodes.push(i);
        }
    }
    if scc_nodes.is_empty() {
        return Ok(b);
    }

    let mut rng = NpPcg64::default_rng_1();
    let mut backs: Vec<Vec<u16>> = Vec::with_capacity(k);
    let mut fwds: Vec<Vec<u16>> = Vec::with_capacity(k);
    let mut is_mark = vec![false; n_all];

    for mi in 0..k {
        let r = scc_nodes[rng.choice_index(scc_nodes.len())];
        let (dt, par) = shortest_path_tree(&g, r);

        let mut w = vec![0.0f64; n_all];
        if mi == 0 {
            for u in 0..n_all {
                if dt[u] < UNREACHED {
                    w[u] = dt[u] as f64;
                }
            }
        } else {
            let mut h = vec![0.0f64; n_all];
            for (bi, fi) in backs.iter().zip(&fwds) {
                if bi[r] < UNREACHED {
                    let br = bi[r] as f64;
                    for u in 0..n_all {
                        if bi[u] < UNREACHED {
                            let val = br - bi[u] as f64;
                            if val > h[u] {
                                h[u] = val;
                            }
                        }
                    }
                }
                if fi[r] < UNREACHED {
                    let fr = fi[r] as f64;
                    for u in 0..n_all {
                        if fi[u] < UNREACHED {
                            let val = fi[u] as f64 - fr;
                            if val > h[u] {
                                h[u] = val;
                            }
                        }
                    }
                }
            }
            for u in 0..n_all {
                if dt[u] < UNREACHED {
                    w[u] = (dt[u] as f64 - h[u]).max(0.0);
                }
            }
        }

        // Children CSR by parent `par` (in ascending child order, matching np.argsort(kp, kind="stable"))
        let mut child_rows = Vec::new();
        let mut child_cols = Vec::new();
        let mut reach_count = 0usize;
        for u in 0..n_all {
            if dt[u] < UNREACHED {
                reach_count += 1;
                if par[u] >= 0 {
                    child_rows.push(par[u] as usize);
                    child_cols.push(u);
                }
            }
        }
        let children = build_csr(&child_rows, &child_cols, n_all);

        let mut q = Vec::with_capacity(reach_count);
        q.push(r);
        let mut head = 0usize;
        while head < q.len() {
            let u = q[head];
            head += 1;
            q.extend_from_slice(&children.cols[children.at[u]..children.at[u + 1]]);
        }

        let mut size = w;
        let mut has_m = is_mark.clone();
        let mut has_scc = vec![false; n_all];
        for i in 0..ns {
            has_scc[i] = scc_mask[i] && !is_mark[i];
        }
        for &u in q.iter().rev() {
            if has_m[u] {
                size[u] = 0.0;
                has_scc[u] = false;
            }
            let p = par[u];
            if p >= 0 {
                let pu = p as usize;
                if has_m[u] {
                    has_m[pu] = true;
                } else {
                    size[pu] += size[u];
                }
                if has_scc[u] {
                    has_scc[pu] = true;
                }
            }
        }

        // First node with maximum `size` among `has_scc & (size > 0)` (fallback `has_scc`)
        let mut best_start: Option<(usize, f64)> = None;
        for u in 0..n_all {
            if has_scc[u] && size[u] > 0.0 {
                if best_start.is_none_or(|(_, bs)| size[u] > bs) {
                    best_start = Some((u, size[u]));
                }
            }
        }
        if best_start.is_none() {
            for u in 0..n_all {
                if has_scc[u] {
                    if best_start.is_none_or(|(_, bs)| size[u] > bs) {
                        best_start = Some((u, size[u]));
                    }
                }
            }
        }
        let Some((mut u, _)) = best_start else {
            break;
        };
        let mut best: Option<usize> = if u < ns && scc_mask[u] && !is_mark[u] {
            Some(u)
        } else {
            None
        };
        loop {
            let c0 = children.at[u];
            let c1 = children.at[u + 1];
            if c0 == c1 {
                break;
            }
            let mut next_u: Option<(usize, f64)> = None;
            for &ch in &children.cols[c0..c1] {
                if has_scc[ch] && next_u.is_none_or(|(_, bs)| size[ch] > bs) {
                    next_u = Some((ch, size[ch]));
                }
            }
            let Some((nu, _)) = next_u else {
                break;
            };
            u = nu;
            if u < ns && scc_mask[u] && !is_mark[u] {
                best = Some(u);
            }
        }
        let Some(best_node) = best else {
            break;
        };

        b.marks.push(best_node);
        is_mark[best_node] = true;
        let (b_arr, f_arr) =
            rayon::join(|| distances(&g, best_node, true), || distances(&g, best_node, false));
        let b_arr = b_arr?;
        let f_arr = f_arr?;

        for i in 0..ns {
            b.labels[i * k + mi] = b_arr[i];
        }
        for i in 0..nd {
            b.labels[(ns + i) * k + mi] = b_arr[ns + nl + i];
        }
        for i in 0..(ns + nl) {
            b.flabels[i * k + mi] = f_arr[i];
        }

        if verbose {
            let rb = b_arr[..ns].iter().filter(|&&v| v < UNREACHED).count();
            let rf = f_arr[..ns].iter().filter(|&&v| v < UNREACHED).count();
            println!("landmark {mi}: seam point {best_node}, {rb} reach it, {rf} reached");
        }
        backs.push(b_arr);
        fwds.push(f_arr);
    }

    Ok(b)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scipy_tarjan_scc_order() {
        let (n1, l1) = strong_components(5, &[(0, 1), (1, 2), (2, 0), (0, 3), (3, 4), (4, 3)]);
        assert_eq!(n1, 2);
        assert_eq!(l1, vec![1, 1, 1, 0, 0]);

        let (n2, l2) = strong_components(4, &[(0, 1), (2, 0), (1, 2), (2, 3)]);
        assert_eq!(n2, 2);
        assert_eq!(l2, vec![1, 1, 1, 0]);

        let (n3, l3) = strong_components(5, &[(0, 1), (0, 2), (1, 3), (2, 4)]);
        assert_eq!(n3, 5);
        assert_eq!(l3, vec![4, 3, 1, 2, 0]);
    }

    #[test]
    fn numpy_pcg64_default_rng_1() {
        let mut rng = NpPcg64::default_rng_1();
        let a: Vec<usize> = (0..8).map(|_| rng.choice_index(1000)).collect();
        assert_eq!(a, vec![473, 511, 755, 950, 34, 144, 822, 948]);

        let mut rng2 = NpPcg64::default_rng_1();
        let b: Vec<usize> = (0..8).map(|_| rng2.choice_index(123456)).collect();
        assert_eq!(b, vec![58417, 63187, 93229, 117340, 4302, 17797, 101597, 117116]);
    }
}
