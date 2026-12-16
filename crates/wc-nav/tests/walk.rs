//! Walk correctness, Dijkstra search equivalence, slicing, work units, Arrow follow,
//! Detour raycast sight, fixed contacts, and the 41 Kalimdor walks, ported from `tools/test_walk.py`.
use mlua::{Function, Lua, Table, Value};
use std::cmp::Ordering;
use std::collections::{BTreeMap, BTreeSet, BinaryHeap, HashMap, HashSet};
use std::path::{Path, PathBuf};

use wc_nav::bake::{A_GROUND, A_WATER, CH, CS, MAX_ERR};
use wc_nav::geometry::{TILE, WATER};
use wc_nav::mesh::{CELLS, CLIMB, Mesh, WALK};
use wc_nav::{harness, pack, places};

const RUN: f64 = 7.0;
const SWIM: f64 = 4.72;
const CROSS: f64 = 8.0;
const OFF: f64 = 3.0;
const WORK: i64 = 100_000;
const FRAME_MS: f64 = 16.0;
const WALKS_PATH: &str = r"S:\wc-think\navmesh-proto\today.json";
const KNOWN: &[usize] = &[9, 18];
const SLOWER: &[usize] = &[17];

fn checkout() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .parent()
        .unwrap()
        .to_path_buf()
}

fn lua_for(root: &Path, m: &Mesh) -> Lua {
    let (tiles, head) = pack::pack(root, m, pack::MARKS, false, None).unwrap();
    harness::lua_maps(root, &[(1, &tiles, &head)]).unwrap()
}

struct WalkOut {
    seconds: Option<f64>,
    searched: Option<f64>,
    expanded: i64,
    _reason: Option<String>,
    pts: Vec<(f64, f64, i64, f64)>,
    steps: i64,
}

fn run_walk(
    lua: &Lua,
    a: (f64, f64, Option<f64>),
    b: (f64, f64, Option<f64>),
    run: f64,
    swim: f64,
    budget: Option<i64>,
) -> WalkOut {
    let f: Function = lua
        .load(
            r#"
            return function(ax, ay, az, bx, by, bz, run, swim, budget)
                local job = WC.Travel.Walk({ c = 1, x = ax, y = ay, z = az }, { c = 1, x = bx, y = by, z = bz }, { run = run, swim = swim })
                local steps = 0
                while true do
                    local left = budget
                    local done = job.Step(budget and function() left = left - 1 return left > 0 end or nil)
                    steps = steps + 1
                    if done then break end
                end
                local pts = {}
                for i, p in ipairs(job.path or {}) do pts[i] = { p.x, p.y, p.drop and 1 or 0, p.swim or 0 } end
                return job.seconds, job.searched, job.expanded, job.reason, pts, steps
            end
            "#,
        )
        .eval()
        .unwrap();
    let (sec, searched, expanded, reason, pts_tbl, steps): (
        Option<f64>,
        Option<f64>,
        Option<i64>,
        Option<String>,
        Table,
        i64,
    ) = f
        .call((a.0, a.1, a.2, b.0, b.1, b.2, run, swim, budget))
        .unwrap();
    let mut pts = Vec::new();
    for i in 1..=pts_tbl.raw_len() {
        let p: Table = pts_tbl.get(i).unwrap();
        pts.push((
            p.get(1).unwrap(),
            p.get(2).unwrap(),
            p.get(3).unwrap(),
            p.get(4).unwrap(),
        ));
    }
    WalkOut {
        seconds: sec,
        searched,
        expanded: expanded.unwrap_or(0),
        _reason: reason,
        pts,
        steps,
    }
}

fn straight(p: (f64, f64), q: (f64, f64)) -> f64 {
    (q.0 - p.0).hypot(q.1 - p.1)
}

fn crosses(p: (f64, f64), q: (f64, f64), a: (f64, f64), b: (f64, f64)) -> bool {
    let o = |u: (f64, f64), v: (f64, f64), w: (f64, f64)| {
        (v.0 - u.0) * (w.1 - u.1) - (v.1 - u.1) * (w.0 - u.0)
    };
    o(p, q, a) * o(p, q, b) < 0.0 && o(a, b, p) * o(a, b, q) < 0.0
}

// --- Independent Dijkstra reference over Walk.lua's exact crossing-point graph ---

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
enum NodeKey {
    Start((i32, i32), usize),
    Goal,
    Edge((i32, i32), usize, usize, [i32; 3], [i32; 3], usize),
    Seam((i32, i32), usize, usize, usize, usize, usize, i32, i32, usize),
    Takeoff((i32, i32), usize, usize),
    Landing((i32, i32), usize, usize),
}

#[derive(Clone, Copy)]
struct HeapItem(f64, usize);
impl PartialEq for HeapItem {
    fn eq(&self, other: &Self) -> bool {
        self.0.to_bits() == other.0.to_bits() && self.1 == other.1
    }
}
impl Eq for HeapItem {}
impl PartialOrd for HeapItem {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}
impl Ord for HeapItem {
    fn cmp(&self, other: &Self) -> Ordering {
        other.0.total_cmp(&self.0).then_with(|| self.1.cmp(&other.1))
    }
}

fn stand(m: &Mesh, x: f64, y: f64, z: Option<f64>) -> Vec<((i32, i32), usize, f64, f64)> {
    let tx = (32 - (y / TILE).floor() as i32) - 1;
    let ty = (32 - (x / TILE).floor() as i32) - 1;
    let Some(&ki) = m.index.get(&(tx, ty)) else {
        return vec![];
    };
    let a = &m.adts[ki];
    if a.m == 0 {
        return vec![];
    }
    let px = (y - a.y0) / CS;
    let pz = (x - a.x0) / CS;
    let held = a.holding_one(px, pz);
    let contacts: Vec<(usize, f64)> = held
        .into_iter()
        .filter(|&(_, h)| z.is_none_or(|zv| ((a.base as f64 + h) * CH - zv).abs() <= CLIMB as f64 * CH))
        .collect();
    if !contacts.is_empty() {
        let hs: HashSet<u64> = contacts.iter().map(|&(_, h)| h.to_bits()).collect();
        if hs.len() != 1 {
            return vec![];
        }
        return contacts.into_iter().map(|(q, _)| ((tx, ty), q, x, y)).collect();
    }
    let near = a.nearest(px, pz, OFF / CS);
    if near.is_empty() {
        return vec![];
    }
    let (q, sx, sz, _) = near[0];
    vec![((tx, ty), q, a.x0 + sz * CS, a.y0 + sx * CS)]
}

fn reference(m: &Mesh, a: (f64, f64, Option<f64>), b: (f64, f64, Option<f64>), run: f64, swim: f64) -> Option<f64> {
    let starts = stand(m, a.0, a.1, a.2);
    let goals: HashMap<((i32, i32), usize), (f64, f64)> = stand(m, b.0, b.1, b.2)
        .into_iter()
        .map(|(k, p, x, y)| ((k, p), (x, y)))
        .collect();
    if starts.is_empty() || goals.is_empty() {
        return None;
    }

    let world = |k: (i32, i32), vx: f64, vz: f64| -> (f64, f64) {
        let adt = &m.adts[m.index[&k]];
        (adt.x0 + vz * CS, adt.y0 + vx * CS)
    };
    let speed = |k: (i32, i32), p: usize| -> f64 {
        if m.adts[m.index[&k]].area[p] == A_WATER {
            swim
        } else {
            run
        }
    };

    // Pre-index drops by (take_adt, take_poly)
    let mut drops_by_poly: HashMap<(usize, usize), Vec<usize>> = HashMap::new();
    for (idx, d) in m.drops.iter().enumerate() {
        drops_by_poly.entry((d.take_adt, d.take_poly)).or_default().push(idx);
    }

    type PolyPoints = (
        Vec<(NodeKey, f64, f64, Vec<((i32, i32), usize)>)>,
        Vec<(NodeKey, f64, f64, ((i32, i32), usize, f64, f64))>,
    );
    let mut poly_cache: HashMap<((i32, i32), usize), PolyPoints> = HashMap::new();

    let mut id_of: HashMap<NodeKey, usize> = HashMap::new();
    let mut keys_vec: Vec<NodeKey> = Vec::new();
    fn intern(id_of: &mut HashMap<NodeKey, usize>, keys_vec: &mut Vec<NodeKey>, k: NodeKey) -> usize {
        if let Some(&id) = id_of.get(&k) {
            id
        } else {
            let id = keys_vec.len();
            keys_vec.push(k.clone());
            id_of.insert(k, id);
            id
        }
    }

    let goal_id = intern(&mut id_of, &mut keys_vec, NodeKey::Goal);
    let mut dist: HashMap<usize, f64> = HashMap::new();
    let mut where_map: HashMap<usize, (f64, f64, Vec<((i32, i32), usize)>)> = HashMap::new();
    let mut drop_land: HashMap<usize, ((i32, i32), usize, f64, f64)> = HashMap::new();
    let mut heap: BinaryHeap<HeapItem> = BinaryHeap::new();
    let mut seen: HashSet<usize> = HashSet::new();

    for (k, p, x, y) in starts {
        let id = intern(&mut id_of, &mut keys_vec, NodeKey::Start(k, p));
        let d0 = straight((a.0, a.1), (x, y)) / run;
        dist.insert(id, d0);
        where_map.insert(id, (x, y, vec![(k, p)]));
        heap.push(HeapItem(d0, id));
    }

    while let Some(HeapItem(d, uid)) = heap.pop() {
        if !seen.insert(uid) {
            continue;
        }
        if uid == goal_id {
            return Some(d);
        }
        let (x, y, polys) = where_map[&uid].clone();
        let mut succ: Vec<(usize, f64, f64, Vec<((i32, i32), usize)>, f64)> = Vec::new();
        if let NodeKey::Takeoff(tk, tp, didx) = keys_vec[uid] {
            let (lk, lq, lx, ly) = drop_land[&uid];
            let lid = intern(&mut id_of, &mut keys_vec, NodeKey::Landing(tk, tp, didx));
            succ.push((lid, lx, ly, vec![(lk, lq)], straight((x, y), (lx, ly)) / run));
        } else {
            for (k, p) in polys {
                let v = speed(k, p);
                if !poly_cache.contains_key(&(k, p)) {
                    let ki = m.index[&k];
                    let adt = &m.adts[ki];
                    let mut out = Vec::new();
                    let n = adt.count[p];
                    for j in 0..n {
                        let (va, vb) = adt.edge(p, j);
                        let q = adt.nei[p][j];
                        if q >= 0 {
                            let qu = q as usize;
                            let (lo, hi) = if p < qu { (va, vb) } else { (vb, va) };
                            let (ax, ay) = world(k, lo[0] as f64, lo[2] as f64);
                            let (bx, by) = world(k, hi[0] as f64, hi[2] as f64);
                            let m_cnt = ((bx - ax).hypot(by - ay) / CROSS).ceil().max(1.0) as usize;
                            let owners = vec![(k, p.min(qu)), (k, p.max(qu))];
                            for c in 0..m_cnt {
                                let f = (c as f64 + 0.5) / m_cnt as f64;
                                out.push((
                                    NodeKey::Edge(k, p.min(qu), p.max(qu), lo, hi, c),
                                    ax + (bx - ax) * f,
                                    ay + (by - ay) * f,
                                    owners.clone(),
                                ));
                            }
                        }
                    }
                    for (&(sk, ax_), rows) in &m.seams {
                        let nk = if ax_ == 0 { (sk.0 - 1, sk.1) } else { (sk.0, sk.1 - 1) };
                        let a0 = &m.adts[m.index[&sk]];
                        for r in rows {
                            if (sk == k && r.a_poly == p) || (nk == k && r.b_poly == p) {
                                let (ax, ay, bx, by) = if ax_ == 0 {
                                    let ay = a0.y0 + CELLS as f64 * CS;
                                    (a0.x0 + r.lo as f64 * CS, ay, a0.x0 + r.hi as f64 * CS, ay)
                                } else {
                                    let ax = a0.x0 + CELLS as f64 * CS;
                                    (ax, a0.y0 + r.lo as f64 * CS, ax, a0.y0 + r.hi as f64 * CS)
                                };
                                let m_cnt = ((bx - ax).hypot(by - ay) / CROSS).ceil().max(1.0) as usize;
                                let owners = vec![(sk, r.a_poly), (nk, r.b_poly)];
                                for c in 0..m_cnt {
                                    let f = (c as f64 + 0.5) / m_cnt as f64;
                                    out.push((
                                        NodeKey::Seam(sk, ax_, r.a_poly, r.a_edge, r.b_poly, r.b_edge, r.lo, r.hi, c),
                                        ax + (bx - ax) * f,
                                        ay + (by - ay) * f,
                                        owners.clone(),
                                    ));
                                }
                            }
                        }
                    }
                    let mut drops = Vec::new();
                    if adt.area[p] == A_GROUND {
                        if let Some(didxs) = drops_by_poly.get(&(ki, p)) {
                            for &didx in didxs {
                                let row = m.drops[didx];
                                let (tx, tz) = pack::takeoff(&adt.verts, &adt.poly, p, row.edge, row.slot);
                                let lk = m.keys[row.land_adt];
                                let cx = (row.lx as f64).floor() + ((k.0 - lk.0) * CELLS) as f64;
                                let cz = (row.lz as f64).floor() + ((k.1 - lk.1) * CELLS) as f64;
                                let cx = tx.floor() + (cx - tx.floor()) + 0.5;
                                let cz = tz.floor() + (cz - tz.floor()) + 0.5;
                                let (wx, wy) = world(k, tx, tz);
                                let (lx, ly) = world(k, cx, cz);
                                drops.push((NodeKey::Takeoff(k, p, didx), wx, wy, (lk, row.land_poly, lx, ly)));
                            }
                        }
                    }
                    poly_cache.insert((k, p), (out, drops));
                }
                let (pts, drops) = &poly_cache[&(k, p)];
                for (nkey, px, py, owners) in pts {
                    let nid = intern(&mut id_of, &mut keys_vec, nkey.clone());
                    succ.push((nid, *px, *py, owners.clone(), straight((x, y), (*px, *py)) / v));
                }
                for (tkey, tx_, ty_, land) in drops {
                    let tid = intern(&mut id_of, &mut keys_vec, tkey.clone());
                    drop_land.insert(tid, *land);
                    succ.push((tid, *tx_, *ty_, vec![(k, p)], straight((x, y), (*tx_, *ty_)) / v));
                }
                if let Some(&(gx, gy)) = goals.get(&(k, p)) {
                    let c = straight((x, y), (gx, gy)) / v + straight((gx, gy), (b.0, b.1)) / run;
                    succ.push((goal_id, b.0, b.1, vec![], c));
                }
            }
        }
        for (nid, px, py, owners, c) in succ {
            if nid == uid || seen.contains(&nid) {
                continue;
            }
            let nd = d + c;
            if nd < *dist.get(&nid).unwrap_or(&f64::INFINITY) {
                dist.insert(nid, nd);
                where_map.insert(nid, (px, py, owners));
                heap.push(HeapItem(nd, nid));
            }
        }
    }
    None
}

struct SplitMix64(u64);
impl SplitMix64 {
    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }
    fn next_f64(&mut self) -> f64 {
        (self.next_u64() >> 11) as f64 * (1.0 / ((1u64 << 53) as f64))
    }
    fn uniform(&mut self, lo: f64, hi: f64) -> f64 {
        lo + (hi - lo) * self.next_f64()
    }
}

#[test]
fn walk_synthetic_cases() {
    let root = checkout();

    // 1 open ground
    let m = harness::one_scene(&root, harness::ground_default(0.0), vec![], &[]).unwrap();
    let lua = lua_for(&root, &m);
    let (a, b) = ((100.0, 120.0), (400.0, 380.0));
    let w = run_walk(&lua, (a.0, a.1, None), (b.0, b.1, None), RUN, SWIM, None);
    assert!(w.pts.len() == 2 && (w.seconds.unwrap() - straight(a, b) / RUN).abs() < 1e-9);

    // 2 wall with door + 6 Dijkstra
    let mut tris = harness::ground_default(0.0);
    tris.extend(harness::slab(248.0, 252.0, -20.0, 300.0, 6.0, 0.0, false));
    tris.extend(harness::slab(248.0, 252.0, 303.0, TILE + 20.0, 6.0, 0.0, false));
    let m = harness::one_scene(&root, tris, vec![], &[]).unwrap();
    let lua = lua_for(&root, &m);
    let (a, b) = ((200.0, 100.0), (300.0, 100.0));
    let w = run_walk(&lua, (a.0, a.1, None), (b.0, b.1, None), RUN, SWIM, None);
    let e = (MAX_ERR + 1.0) * CS;
    let inner = [
        ((248.0 + e, -20.0), (248.0 + e, 300.0 - e)),
        ((252.0 - e, -20.0), (252.0 - e, 300.0 - e)),
        ((248.0 + e, 300.0 - e), (252.0 - e, 300.0 - e)),
        ((248.0 + e, 303.0 + e), (248.0 + e, TILE)),
        ((252.0 - e, 303.0 + e), (252.0 - e, TILE)),
        ((248.0 + e, 303.0 + e), (252.0 - e, 303.0 + e)),
    ];
    let through = !w
        .pts
        .windows(2)
        .any(|seg| inner.iter().any(|&(u, v)| crosses((seg[0].0, seg[0].1), (seg[1].0, seg[1].1), u, v)));
    assert!(w.seconds.is_some() && through && w.pts.iter().any(|p| (298.0..=305.0).contains(&p.1) && (246.0..=254.0).contains(&p.0)));
    let ref_s = reference(&m, (a.0, a.1, None), (b.0, b.1, None), RUN, SWIM).unwrap();
    assert!((w.searched.unwrap() - ref_s).abs() < 1e-6 && w.seconds.unwrap() <= w.searched.unwrap() + 1e-9);

    // 3 ledge: prefer ramp both ways; without ramp, drop down only
    let h = 8.0;
    let mut tris = harness::ground(h, -20.0, 108.0, -20.0, 400.0, 16.0, 0.0, 0.0, None);
    tris.extend(harness::ground(0.0, 108.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, None));
    tris.extend(harness::wall(108.0, -20.0, 400.0, 0.0, h));
    tris.extend(harness::ramp(108.0, 140.0, 400.0, 440.0, h, 0.0));
    tris.extend(harness::ground(h, -20.0, 108.0, 400.0, TILE + 20.0, 16.0, 0.0, 0.0, None));
    let m = harness::one_scene(&root, tris, vec![], &[]).unwrap();
    let lua = lua_for(&root, &m);
    let down = run_walk(&lua, (60.0, 100.0, Some(h)), (200.0, 100.0, Some(0.0)), RUN, SWIM, None);
    let up = run_walk(&lua, (200.0, 100.0, Some(0.0)), (60.0, 100.0, Some(h)), RUN, SWIM, None);
    assert!(down.seconds.is_some() && !down.pts.iter().any(|p| p.2 != 0) && down.pts.iter().any(|p| p.1 >= 400.0));
    assert!(up.seconds.is_some() && !up.pts.iter().any(|p| p.2 != 0) && up.pts.iter().any(|p| p.1 >= 400.0));

    let mut tris = harness::ground(h, -20.0, 108.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, None);
    tris.extend(harness::ground(0.0, 108.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, None));
    tris.extend(harness::wall(108.0, -20.0, TILE + 20.0, 0.0, h));
    let m = harness::one_scene(&root, tris, vec![], &[]).unwrap();
    let lua = lua_for(&root, &m);
    let down = run_walk(&lua, (60.0, 100.0, Some(h)), (200.0, 100.0, Some(0.0)), RUN, SWIM, None);
    assert!(down.seconds.is_some() && down.pts.iter().filter(|p| p.2 != 0).count() == 1);
    let w = run_walk(&lua, (200.0, 100.0, Some(0.0)), (60.0, 100.0, Some(h)), RUN, SWIM, None);
    assert!(w.seconds.is_none() && w.expanded == 0);

    // 4 deep water, 5 two ADTs
    let m = harness::one_scene(&root, harness::ground_default(-6.0), vec![(-20.0, 556.0, -20.0, 556.0, 0.0, WATER)], &[]).unwrap();
    let lua = lua_for(&root, &m);
    let (a, b) = ((100.0, 100.0), (300.0, 250.0));
    let w = run_walk(&lua, (a.0, a.1, None), (b.0, b.1, None), RUN, SWIM, None);
    assert!(w.pts.len() == 2 && (w.seconds.unwrap() - straight(a, b) / SWIM).abs() < 1e-9);

    let mut two = BTreeMap::new();
    two.insert((31, 31), (harness::ground(0.0, -20.0, TILE + 20.0, -20.0, TILE, 16.0, 0.0, 0.0, None), vec![]));
    two.insert((30, 31), (harness::ground(0.0, -20.0, TILE + 20.0, 0.0, TILE + 20.0, 16.0, 0.0, TILE, None), vec![]));
    let m = harness::joined_scenes(&root, two, &[]).unwrap();
    let lua = lua_for(&root, &m);
    let (a, b) = ((100.0, 400.0), (300.0, TILE + 150.0));
    let w = run_walk(&lua, (a.0, a.1, None), (b.0, b.1, None), RUN, SWIM, None);
    assert!(w.seconds.unwrap() >= straight(a, b) / RUN - 1e-9 && w.seconds.unwrap() <= w.searched.unwrap() + 1e-9);
    let ref_s = reference(&m, (a.0, a.1, None), (b.0, b.1, None), RUN, SWIM).unwrap();
    assert!((w.searched.unwrap() - ref_s).abs() < 1e-6);

    // 7 slices
    let mut tris = harness::ground_default(0.0);
    tris.extend(harness::wall(250.0, -20.0, 300.0, 0.0, 6.0));
    tris.extend(harness::wall(250.0, 303.0, TILE + 20.0, 0.0, 6.0));
    tris.extend(harness::wall_x(150.0, 300.0, 400.0, 0.0, 6.0));
    let m = harness::one_scene(&root, tris, vec![], &[]).unwrap();
    let lua = lua_for(&root, &m);
    let whole = run_walk(&lua, (200.0, 100.0, None), (330.0, 200.0, None), RUN, SWIM, None);
    let sliced = run_walk(&lua, (200.0, 100.0, None), (330.0, 200.0, None), RUN, SWIM, Some(1));
    assert_eq!(whole.pts, sliced.pts);
    assert_eq!(whole.seconds, sliced.seconds);
    assert!(sliced.steps > whole.expanded);

    // 8 heights: bridge over river
    let mut tris = harness::ground(-8.0, 236.0, 300.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, None);
    tris.extend(harness::ground(0.0, -20.0, 236.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, None));
    tris.extend(harness::ground(0.0, 300.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, None));
    tris.extend(harness::slab(232.0, 304.0, 300.0, 310.0, 1.0, 0.6, true));
    let m = harness::one_scene(&root, tris, vec![(236.0, 300.0, -20.0, 556.0, -1.0, WATER)], &[]).unwrap();
    let lua = lua_for(&root, &m);
    let deck = run_walk(&lua, (220.0, 305.0, Some(0.0)), (270.0, 305.0, Some(1.0)), RUN, SWIM, None);
    let water = run_walk(&lua, (270.0, 200.0, None), (270.0, 305.0, Some(-2.3)), RUN, SWIM, None);
    assert!((deck.seconds.unwrap() - straight((220.0, 305.0), (270.0, 305.0)) / RUN).abs() < 0.5);
    assert!((water.seconds.unwrap() - straight((270.0, 200.0), (270.0, 305.0)) / SWIM).abs() < 0.5);

    // 9 off the mesh
    let mut hole = |x: f64, y: f64| (204.0..252.0).contains(&x) && (204.0..252.0).contains(&y);
    let m = harness::one_scene(
        &root,
        harness::ground(0.0, -20.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, Some(&mut hole)),
        vec![],
        &[],
    )
    .unwrap();
    let lua = lua_for(&root, &m);
    assert!(run_walk(&lua, (230.0, 230.0, None), (100.0, 100.0, None), RUN, SWIM, None).seconds.is_none());
    let near = run_walk(&lua, (206.0, 230.0, None), (100.0, 100.0, None), RUN, SWIM, None);
    assert!(near.seconds.is_none() && near.expanded == 0);

    // 10 lake
    let is_lake = |x: f64, y: f64| (172.0..348.0).contains(&x) && (172.0..348.0).contains(&y);
    let mut not_lake = |x: f64, y: f64| !is_lake(x, y);
    let mut in_lake = |x: f64, y: f64| is_lake(x, y);
    let mut tris = harness::ground(-6.0, -20.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, Some(&mut not_lake));
    tris.extend(harness::ground(0.0, -20.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, Some(&mut in_lake)));
    let m = harness::one_scene(&root, tris, vec![(172.0, 348.0, 172.0, 348.0, 0.0, WATER)], &[]).unwrap();
    let lua = lua_for(&root, &m);
    let (a, b) = ((150.0, 260.0), (370.0, 260.0));
    let fast = run_walk(&lua, (a.0, a.1, None), (b.0, b.1, None), 14.0, SWIM, None);
    let even = run_walk(&lua, (a.0, a.1, None), (b.0, b.1, None), SWIM, SWIM, None);
    assert!(fast.seconds.is_some() && !fast.pts.iter().any(|p| p.3 != 0.0));
    assert!((even.seconds.unwrap() - straight(a, b) / SWIM).abs() < 1e-6);
    let shore = run_walk(&lua, (150.0, 200.0, None), (260.0, 300.0, None), RUN, SWIM, None);
    let ref_s = reference(&m, (150.0, 200.0, None), (260.0, 300.0, None), RUN, SWIM).unwrap();
    assert!(shore.seconds.unwrap() <= shore.searched.unwrap() + 1e-9 && (shore.searched.unwrap() - ref_s).abs() < 1e-6);

    // 11 unreachable goal
    let mut tris = harness::ground_default(0.0);
    tris.extend(harness::wall(250.0, -20.0, TILE + 20.0, 0.0, 30.0));
    let m = harness::one_scene(&root, tris, vec![], &[]).unwrap();
    let lua = lua_for(&root, &m);
    let w = run_walk(&lua, (100.0, 100.0, None), (400.0, 100.0, None), RUN, SWIM, None);
    assert!(w.seconds.is_none() && w.expanded == 0);

    // 6 random walls + slabs
    let mut rng = SplitMix64(7);
    for _ in 0..6 {
        let mut tris = harness::ground_default(0.0);
        for _ in 0..8 {
            let x = rng.uniform(60.0, 470.0);
            let y0 = rng.uniform(-20.0, 400.0);
            let len = rng.uniform(20.0, 150.0);
            if rng.next_f64() < 0.5 {
                tris.extend(harness::wall(x, y0, y0 + len, 0.0, 6.0));
            } else {
                tris.extend(harness::wall_x(x, y0, y0 + len, 0.0, 6.0));
            }
        }
        for _ in 0..2 {
            let x = rng.uniform(60.0, 400.0);
            let y = rng.uniform(60.0, 400.0);
            tris.extend(harness::slab(x, x + 30.0, y, y + 30.0, 4.0, 3.0, true));
        }
        let m = harness::one_scene(&root, tris, vec![], &[]).unwrap();
        let lua = lua_for(&root, &m);
        for _ in 0..3 {
            let a = (rng.uniform(20.0, 510.0), rng.uniform(20.0, 510.0));
            let b = (rng.uniform(20.0, 510.0), rng.uniform(20.0, 510.0));
            let run = if rng.next_f64() < 0.5 { 7.0 } else { 4.0 };
            let w = run_walk(&lua, (a.0, a.1, None), (b.0, b.1, None), run, SWIM, None);
            let ref_s = reference(&m, (a.0, a.1, None), (b.0, b.1, None), run, SWIM);
            assert_eq!(w.seconds.is_some(), ref_s.is_some());
            if let Some(r) = ref_s {
                assert!((w.searched.unwrap() - r).abs() < 1e-6);
                let lb = straight(a, b) / run.max(SWIM) - 1e-9;
                assert!(w.seconds.unwrap() >= lb && w.seconds.unwrap() <= w.searched.unwrap() + 1e-9);
            }
        }
    }

    // 6b WalkFrom multi-target
    let mut tris = harness::ground_default(0.0);
    tris.extend(harness::wall(220.0, -20.0, 420.0, 0.0, 6.0));
    tris.extend(harness::slab(100.0, 140.0, 100.0, 140.0, 4.0, 3.0, true));
    tris.extend(harness::slab(300.0, 340.0, 300.0, 340.0, 12.0, 11.0, true));
    let m = harness::one_scene(&root, tris, vec![], &[]).unwrap();
    let lua = lua_for(&root, &m);
    let targets: Vec<(f64, f64, Option<f64>)> = vec![
        (450.0, 100.0, None),
        (440.0, 120.0, None),
        (150.0, 150.0, None),
        (320.0, 320.0, Some(12.0)),
        (120.0, 120.0, Some(0.0)),
        (480.0, 480.0, None),
    ];
    let multi_fn: Function = lua
        .load(
            r#"
            return function(ax, ay, ts)
                local T = WC.Travel
                local src = T.WalkFrom({ c = 1, x = ax, y = ay }, { run = 7, swim = 4.72 })
                local out = {}
                for i = 1, #ts do
                    local t = ts[i]
                    local j = src.To({ c = 1, x = t[1], y = t[2], z = t[3] })
                    while not j.Step(function() return true end) do end
                    out[i] = { j.searched or -1, j.seconds or -1, j.expanded or 0, j.reason or "" }
                end
                src.Close()
                return out
            end
            "#,
        )
        .eval()
        .unwrap();
    let ts_tbl = lua.create_table().unwrap();
    for (idx, &(tx, ty, tz)) in targets.iter().enumerate() {
        let row = lua.create_table().unwrap();
        row.set(1, tx).unwrap();
        row.set(2, ty).unwrap();
        if let Some(z) = tz {
            row.set(3, z).unwrap();
        }
        ts_tbl.set(idx + 1, row).unwrap();
    }
    let got: Table = multi_fn.call((80.0, 80.0, ts_tbl)).unwrap();
    let mut exp_ind = 0i64;
    let mut exp_m = 0i64;
    for (idx, &t) in targets.iter().enumerate() {
        let ind = run_walk(&lua, (80.0, 80.0, None), t, RUN, SWIM, None);
        let g: Table = got.get(idx + 1).unwrap();
        let ms_raw: f64 = g.get(1).unwrap();
        let ms = if ms_raw < 0.0 { None } else { Some(ms_raw) };
        exp_ind += ind.expanded;
        exp_m += g.get::<i64>(3).unwrap();
        assert_eq!(ms.is_some(), ind.searched.is_some());
        if let (Some(a), Some(b)) = (ms, ind.searched) {
            assert!((a - b).abs() <= 1e-6);
        }
    }
    assert!(exp_m < exp_ind);
}

#[test]
fn walk_units_arrow_and_sight() {
    let root = checkout();

    // 12 work units
    let mut tris = harness::ground_default(0.0);
    for i in 0..12 {
        tris.extend(harness::wall(
            40.0 + 40.0 * i as f64,
            if i % 2 != 0 { -20.0 } else { 40.0 },
            if i % 2 != 0 { 490.0 } else { TILE + 20.0 },
            0.0,
            6.0,
        ));
    }
    let m = harness::one_scene(&root, tris, vec![], &[]).unwrap();
    let lua = lua_for(&root, &m);
    let (worst, _askings, seconds): (i64, i64, Option<f64>) = lua
        .load(
            r#"
            local count, worst, askings = 0, 0, 0
            local hook = function() count = count + 1 end
            local create = coroutine.create
            coroutine.create = function(f) local co = create(f) debug.sethook(co, hook, "", 100) return co end
            local job = WC.Travel.Walk({ c = 1, x = 10, y = 10 }, { c = 1, x = 520, y = 500 }, { run = 7, swim = 4.72 })
            coroutine.create = create
            debug.sethook(hook, "", 100)
            local more = function()
                askings = askings + 1
                if count > worst then worst = count end
                count = 0
                return true
            end
            while not job.Step(more) do end
            debug.sethook()
            if count > worst then worst = count end
            return worst * 100, askings, job.seconds
            "#,
        )
        .eval()
        .unwrap();
    assert!(seconds.is_some() && worst <= WORK, "worst={worst}");

    // 13 arrow followed through thick wall's door
    let mut door_tris = harness::ground_default(0.0);
    door_tris.extend(harness::slab(248.0, 252.0, -20.0, 300.0, 6.0, 0.0, false));
    door_tris.extend(harness::slab(248.0, 252.0, 303.0, TILE + 20.0, 6.0, 0.0, false));
    let m_door = harness::one_scene(&root, door_tris, vec![], &[]).unwrap();
    let l_arrow = harness::game(&root, &m_door, true).unwrap();
    l_arrow
        .load(
            r#"
            local T = WC.Travel
            PLANS = 0
            local plan = T.Plan
            T.Plan = function(...) PLANS = PLANS + 1 return plan(...) end
            local words
            for _, m in pairs(Made) do if m.kind == "FontString" then words = words or m end end
            function tick(x, y)
                Player.north, Player.west, Player.speed, Player.run = x, y, 11.2, 11.2
                ARROW_FRAME:OnUpdate(1 / 60)
                RunJobs(20)
                local _, tx, ty = WC.Arrow.At()
                return words:GetText(), tx, ty, PLANS
            end
            Maps[3000] = { name = "door", cont = 1, north0 = 300, west0 = 100 }
            Player.north, Player.west = 200, 100
            PROVIDED.aim(3000, 0, 0, "door")
            "#,
        )
        .exec()
        .unwrap();
    let tick_fn: Function = l_arrow.globals().get("tick").unwrap();
    let mut x = 200.0f64;
    let mut y = 100.0f64;
    let mut shown = 0usize;
    let mut back = 0usize;
    let mut into = 0usize;
    let mut blank = 0usize;
    let mut grew = 0usize;
    let mut last: Option<i64> = None;
    let mut plans = 0i64;
    let e = (MAX_ERR + 1.0) * CS;
    let inner = [
        ((248.0 + e, -20.0), (248.0 + e, 300.0 - e)),
        ((252.0 - e, -20.0), (252.0 - e, 300.0 - e)),
        ((248.0 + e, 300.0 - e), (252.0 - e, 300.0 - e)),
        ((248.0 + e, 303.0 + e), (248.0 + e, TILE)),
        ((252.0 - e, 303.0 + e), (252.0 - e, TILE)),
        ((248.0 + e, 303.0 + e), (252.0 - e, 303.0 + e)),
    ];
    for _ in 0..4000 {
        if (300.0 - x).hypot(100.0 - y) < 1e-9 {
            break;
        }
        let (words, tx, ty, pl): (Option<String>, Option<f64>, Option<f64>, i64) =
            tick_fn.call((x, y)).unwrap();
        plans = pl;
        let (Some(tx), Some(ty)) = (tx, ty) else {
            if shown > 0 {
                blank += 1;
            }
            continue;
        };
        shown += 1;
        let yards = words.as_deref().and_then(|w| {
            w.strip_suffix(" yd")
                .and_then(|s| s.split_whitespace().next())
                .and_then(|n| n.parse::<i64>().ok())
        });
        if let (Some(l), Some(cur)) = (last, yards) {
            if cur > l {
                grew += 1;
            }
        }
        if yards.is_some() {
            last = yards;
        }
        let (nx, ny) = if x < 248.0 { (250.0, 301.5) } else { (300.0, 100.0) };
        if (tx - x) * (nx - x) + (ty - y) * (ny - y) < 0.0 {
            back += 1;
        }
        if inner.iter().any(|&(u, v)| crosses((x, y), (tx, ty), u, v)) {
            into += 1;
        }
        let d = (tx - x).hypot(ty - y);
        if d == 0.0 {
            back += 1;
            break;
        }
        let step = d.min(11.2 / 60.0);
        x += (tx - x) * step / d;
        y += (ty - y) * step / d;
    }
    assert!((300.0 - x).hypot(100.0 - y) < 1.0 && plans == 1 && blank == 0 && back == 0 && into == 0 && grew == 0);

    // 15 sight & steer
    let h = 8.0;
    let mut ledge_tris = harness::ground(h, -20.0, 108.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, None);
    ledge_tris.extend(harness::ground(0.0, 108.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, None));
    ledge_tris.extend(harness::wall(108.0, -20.0, TILE + 20.0, 0.0, h));
    let m_ledge = harness::one_scene(&root, ledge_tris, vec![], &[]).unwrap();

    let sight_setup = r#"
        local T = WC.Travel
        HOLD = {}
        local sight = T.Sight
        function T.Sight(c, at, x, y, tx, ty, visited)
            if visited then RAY_YARDS = math.sqrt((tx - x)^2 + (ty - y)^2) end
            return sight(c, at, x, y, tx, ty, visited)
        end
        function PLACE(x, y, z) while not T.Load(1, x, y, HOLD) do end return (T.Locate(1, x, y, z)) end
        function SIGHT(ax, ay, az, bx, by) return (T.Sight(1, PLACE(ax, ay, az), ax, ay, bx, by)) end
        function WALK(ax, ay, bx, by)
            local job = T.Walk({ c = 1, x = ax, y = ay }, { c = 1, x = bx, y = by }, { run = 7, swim = 4.72 })
            while not job.Step() do end
            JOB = job
            local pts = {}
            for i, p in ipairs(job.path) do pts[i] = { p.x, p.y, p.drop and 1 or 0 } end
            return pts
        end
        function STEER(x, y)
            JOB.corridor.index = nil
            local p = JOB.path[1]
            local n = math.max(1, math.ceil(math.sqrt((x - p.x) ^ 2 + (y - p.y) ^ 2) / 0.5))
            local at, cx, cy, yards
            for i = 1, n do
                local sx, sy = p.x + (x - p.x) * i / n, p.y + (y - p.y) * i / n
                while not T.Load(1, sx, sy, HOLD) do end
                at = T.Locate(1, sx, sy, nil, at)
                cx, cy, yards = T.Steer(JOB, at, sx, sy)
            end
            return cx, cy, yards
        end
    "#;
    let l_door = harness::game(&root, &m_door, false).unwrap();
    l_door.load(sight_setup).exec().unwrap();
    l_door
        .load(
            r#"
            for _, distance in ipairs({100, 2}) do
                WALK(100, 100, 100 + distance, 100)
                RAY_YARDS = nil
                STEER(100, 100)
                assert(RAY_YARDS and math.abs(RAY_YARDS - 30 * 0.3056) < 1e-6)
            end
            assert(not SIGHT(200, 100, nil, 300, 100))
            assert(SIGHT(200, 301.5, nil, 300, 301.5))
            assert(SIGHT(200, 100, nil, 230, 200))
            local pts = WALK(200, 100, 300, 100)
            for i = 1, #pts - 1 do
                local p, q = pts[i], pts[i + 1]
                if q[3] == 0 then
                    assert(SIGHT(p[1] + (q[1] - p[1]) * 1e-3, p[2] + (q[2] - p[2]) * 1e-3, 0, q[1], q[2]))
                end
            end
            local far
            for _, p in ipairs(pts) do if p[1] > 252 then far = p break end end
            for _, x0 in ipairs({150, 200, 240}) do
                for _, y0 in ipairs({20, 100, 200, 280, 320}) do
                    local cx, cy, yards = STEER(x0, y0)
                    local d = math.sqrt((far[1] - x0)^2 + (far[2] - y0)^2)
                    assert(cx and SIGHT(x0, y0, 0, cx, cy) and yards >= d - 1e-6)
                end
            end
            "#,
        )
        .exec()
        .unwrap();

    let l_ledge = harness::game(&root, &m_ledge, false).unwrap();
    l_ledge.load(sight_setup).exec().unwrap();
    let seen_down: bool = l_ledge.load("return SIGHT(60, 100, 8, 200, 100) == true").eval().unwrap();
    assert!(!seen_down);
}

#[test]
fn walk_fixed_contacts_all_continents() {
    let root = checkout();
    let addon = root.join("addon");
    let mut total = 0usize;
    for c in [0u32, 1u32, 2991u32] {
        let lua = places::walker(&root, Some(&addon)).unwrap();
        let map_lua = std::fs::read_to_string(addon.join(pack::addon_name(c, None)).join("Map.lua")).unwrap();
        let first_line = map_lua.lines().next().unwrap();
        lua.load(first_line).exec().unwrap();
        let index = places::contacts(&lua, c).unwrap();
        assert!(index.iter().all(|(pid, (_, _, _, comps))| {
            pid.starts_with(['n', 't', 'l', 'p']) && !comps.is_empty()
        }));
        let reach_str: String = lua.load(format!("return WC.Travel.Maps[{c}].reach")).eval().unwrap();
        let reach = places::inflate_b64_zlib(&reach_str).unwrap();
        let walk_set: BTreeSet<u32> = reach
            .iter()
            .enumerate()
            .filter(|&(_, &lv)| lv == WALK)
            .map(|(i, _)| i as u32)
            .collect();
        let idx_set: BTreeSet<u32> = index.values().map(|v| v.3[0]).collect();
        assert_eq!(walk_set, idx_set, "map {c} walk reach mismatch");
        if c == 0 {
            assert_eq!(index["n84"].3, vec![348]);
        }
        lua.load(&pack::places_lua(c, Some(&index))).exec().unwrap();
        lua.load(format!(
            r#"
            local T, c = WC.Travel, {c}
            for id, row in pairs(T.Maps[c].places) do
                local p = {{c = c, x = row[1], y = row[2], z = row[3] or nil, id = id, key = id, node = true}}
                local approach = T.Approach({{p, p}}, {{}}, {{}})
                local done, found
                repeat done, found = approach() until done
                local w = T.Walk(p, p, {{run = 7, swim = 4.72}})
                while not w.Step() do end
                assert(w.Step() and (found ~= nil) == (w.seconds ~= nil), id)
                assert((row[4] ~= nil) == (w.seconds ~= nil), id)
            end
            "#
        ))
        .exec()
        .unwrap();
        total += index.len();
    }
    assert!(total >= 111);
}

#[test]
fn walk_41_kalimdor_benchmark() {
    let walks_path = Path::new(WALKS_PATH);
    let root = checkout();
    let addon = root.join("addon");
    if !walks_path.is_file() || !addon.join("WowCompanion_Walk1").is_dir() {
        return;
    }
    let raw: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(walks_path).unwrap()).unwrap();
    let mut recs = vec![raw["silithus"].clone()];
    for w in raw["walks"].as_array().unwrap() {
        recs.push(w.clone());
    }

    let lua = places::lua_runtime().unwrap();
    lua.globals().set("CPU_MS", lua.create_function(|_, ()| Ok(harness::cpu_ms())).unwrap()).unwrap();
    lua.load("WC = { Travel = {} } InCombatLockdown = function() return false end").exec().unwrap();
    let walk_src = std::fs::read(addon.join("WowCompanion_Travel/Walk.lua")).unwrap();
    lua.load(&walk_src).set_name("Walk.lua").exec().unwrap();
    let root_has = addon.clone();
    let root_load = addon.clone();
    let game_tbl: Table = lua.load("return WC.Travel.Game").eval().unwrap();
    game_tbl
        .set("CanLoad", lua.create_function(move |_, n: String| Ok(root_has.join(&n).is_dir())).unwrap())
        .unwrap();
    game_tbl
        .set(
            "LoadAddOn",
            lua.create_function(move |lua, n: String| {
                let d = root_load.join(&n);
                let mut fs: Vec<_> = std::fs::read_dir(&d)
                    .map_err(mlua::Error::external)?
                    .filter_map(|e| e.ok())
                    .map(|e| e.path())
                    .filter(|p| p.extension().is_some_and(|e| e == "lua"))
                    .collect();
                fs.sort();
                for p in fs {
                    let bytes = std::fs::read(&p).map_err(mlua::Error::external)?;
                    lua.load(&bytes).exec()?;
                }
                Ok(true)
            })
            .unwrap(),
        )
        .unwrap();
    lua.load("WC.Travel.Game.Inflate = function(s) return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), 1) end")
        .exec()
        .unwrap();

    let run_fn: Function = lua
        .load(
            r#"
            return function(ax, ay, bx, by, bz, policy)
                local src = WC.Travel.WalkFrom({c=1,x=ax,y=ay}, {run=7,swim=4.72}, nil, policy)
                local job = src.To({c=1,x=bx,y=by,z=bz})
                local worst, total = 0, 0
                while true do
                    local t0 = CPU_MS()
                    local stop = t0 + 8
                    local done = job.Step(function() return CPU_MS() < stop end)
                    local dt = CPU_MS() - t0
                    total = total + dt
                    if dt > worst then worst = dt end
                    if done then break end
                end
                return job.seconds, job.expanded, worst, total, job.drops, job.reason
            end
            "#,
        )
        .eval()
        .unwrap();

    let mut lost = Vec::new();
    let mut slow = Vec::new();
    let mut worst_frame = 0.0f64;
    for (i, r) in recs.iter().enumerate() {
        let pair = r["pair"].as_array().unwrap();
        let ax = pair[0].as_f64().unwrap();
        let ay = pair[1].as_f64().unwrap();
        let bx = pair[2].as_f64().unwrap();
        let by = pair[3].as_f64().unwrap();
        let mut bz = pair[4].as_f64();
        let today = r["seconds"].as_f64().unwrap();

        if i == 20 {
            let (_, _, _, _, _, reason): (Option<f64>, Option<i64>, f64, f64, Option<i64>, Option<String>) =
                run_fn.call((ax, ay, bx, by, bz, Value::Nil)).unwrap();
            assert_eq!(reason.as_deref(), Some("floors"));
            bz = Some(-44.408738106269);
        }
        let (sec, _exp, worst, _total, drops, _reason): (
            Option<f64>,
            Option<i64>,
            f64,
            f64,
            Option<i64>,
            Option<String>,
        ) = run_fn.call((ax, ay, bx, by, bz, Value::Nil)).unwrap();
        worst_frame = worst_frame.max(worst);
        if let Some(s) = sec {
            if s > today * 1.005 {
                let (fsec, _, _, _, fdrops, _): (
                    Option<f64>,
                    Option<i64>,
                    f64,
                    f64,
                    Option<i64>,
                    Option<String>,
                ) = run_fn.call((ax, ay, bx, by, bz, "fastest")).unwrap();
                if fsec.is_none_or(|fs| fs > today * 1.005) {
                    slow.push(i);
                } else {
                    assert!(drops.unwrap_or(0) == 0 && fdrops.unwrap_or(0) > 0, "walk {i}");
                }
            }
        } else {
            lost.push(i);
        }
    }
    assert!(lost.iter().all(|i| KNOWN.contains(i)), "unexpected lost walks: {lost:?}");
    assert!(slow.iter().all(|i| SLOWER.contains(i)), "unexpected slow walks: {slow:?}");
    assert!(worst_frame <= FRAME_MS, "Walk frame CPU {worst_frame:.3} ms > {FRAME_MS} ms");
}
