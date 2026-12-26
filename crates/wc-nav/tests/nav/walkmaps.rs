//! Walking mesh rules on synthetic scenes, byte round-trips, `Walk.lua` reader, `GroundRead`,
//! Shard limits and shipped maps.

use crate::checkout;
use mlua::{Function, Lua, Table, Value};
use std::collections::{BTreeMap, BTreeSet};

use wc_nav::bake::{A_GROUND, A_WATER, CH, CS, NVP};
use wc_nav::geometry::{MAGMA, TILE, Tri64, WATER};
use wc_nav::mesh::{self, DROP, Mesh, WALK};
use wc_nav::pack::{self, Blob, PackHead};
use wc_nav::{harness, places};

fn at(m: &Mesh, x: f64, y: f64, z: Option<f64>) -> Vec<usize> {
    mesh::locate(m, x, y, z)
}

fn comp(m: &Mesh, x: f64, y: f64, z: Option<f64>) -> BTreeSet<u32> {
    at(m, x, y, z).into_iter().map(|g| m.comp[g]).collect()
}

fn height(m: &Mesh, x: f64, y: f64) -> Vec<f64> {
    let tx = (32 - (y / TILE).floor() as i32) - 1;
    let ty = (32 - (x / TILE).floor() as i32) - 1;
    let a = &m.adts[m.index[&(tx, ty)]];
    let mut out: Vec<f64> = a
        .holding_one((y - a.y0) / CS, (x - a.x0) / CS)
        .into_iter()
        .map(|(_, h)| (a.base as f64 + h) * CH)
        .collect();
    out.sort_by(|u, v| u.total_cmp(v));
    out
}

fn drops_from(m: &Mesh, x0: f64, x1: f64, y0: f64, y1: f64) -> Vec<(usize, usize)> {
    let mut out = Vec::new();
    for d in &m.drops {
        let a = &m.adts[d.take_adt];
        let n = a.count[d.take_poly];
        let mut sx = 0.0;
        let mut sz = 0.0;
        for j in 0..n {
            let v = a.verts[a.poly[d.take_poly][j] as usize];
            sx += v[0] as f64;
            sz += v[2] as f64;
        }
        let x = a.x0 + (sz / n as f64) * CS;
        let y = a.y0 + (sx / n as f64) * CS;
        if (x0..=x1).contains(&x) && (y0..=y1).contains(&y) {
            out.push((m.offset[d.take_adt] + d.take_poly, m.offset[d.land_adt] + d.land_poly));
        }
    }
    out
}

fn lua_adt(lua: &Lua, inst: u32, key: usize) -> Table {
    let f: Function = lua
        .load(
            r#"
            return function(inst, key)
                local T = WC.Travel
                while T.WalkMaps(inst) == true do end
                local hold = {}
                local A
                repeat A = T.Mesh.adt(inst, T.Maps[inst], key, hold) until A ~= nil
                return A
            end
            "#,
        )
        .eval()
        .unwrap();
    f.call((inst, key)).unwrap()
}

fn ground_read(
    lua: &Lua,
    inst: u32,
    key: usize,
    budget: Option<i32>,
    reach: Option<Value>,
) -> (Vec<u8>, Vec<u8>, BTreeMap<usize, Vec<f64>>, usize) {
    let f: Function = lua
        .load(
            r#"
            return function(inst, key, budget, reach)
                local T = WC.Travel
                local job
                repeat job = T.GroundRead(inst, key, reach) until job ~= true
                assert(type(job) == "table", "GroundRead returned " .. tostring(job))
                local n = 0
                repeat
                    local left = budget
                    local ok = job.Step(budget and function() left = left - 1 return left > 0 end or nil)
                    n = n + 1
                until ok ~= false
                local floors = {}
                for cell, list in pairs(job.floors) do floors[cell] = list end
                return job.kinds, job.spread, floors, n
            end
            "#,
        )
        .eval()
        .unwrap();
    let (k, s, fl, n): (mlua::String, mlua::String, Table, usize) = f
        .call((
            inst,
            key,
            budget.map(|b| Value::Integer(b as i64)).unwrap_or(Value::Nil),
            reach.unwrap_or(Value::Nil),
        ))
        .unwrap();
    let mut floors = BTreeMap::new();
    for pair in fl.pairs::<usize, Table>() {
        let (cell, list) = pair.unwrap();
        let mut vals = Vec::new();
        for i in 1..=list.raw_len() {
            vals.push(list.get::<f64>(i).unwrap());
        }
        floors.insert(cell - 1, vals);
    }
    (k.as_bytes().to_vec(), s.as_bytes().to_vec(), floors, n)
}

fn assert_same_cells(
    a: &(Vec<u8>, Vec<u8>, BTreeMap<usize, Vec<f64>>),
    b: &(Vec<u8>, Vec<u8>, BTreeMap<usize, Vec<f64>>, usize),
    what: &str,
) {
    assert_eq!(a.0, b.0, "{what}: kinds differ");
    assert_eq!(a.1, b.1, "{what}: spread differs");
    assert_eq!(a.2.len(), b.2.len(), "{what}: floors count differs");
    for (c, fa) in &a.2 {
        let fb = b.2.get(c).unwrap_or_else(|| panic!("{what}: missing floor cell {c}"));
        assert_eq!(fa.len(), fb.len(), "{what}: floor len at {c}");
        for (u, v) in fa.iter().zip(fb.iter()) {
            assert!((u - v).abs() <= 1e-5 + 1e-8 * v.abs(), "{what}: floor {u} vs {v} at {c}");
        }
    }
}

#[test]
fn walkmaps_shard_limits() {
    assert_eq!(pack::FILE, 393_216);
    let make_head = |places_raw: Option<String>| PackHead {
        reach: Blob::Single(pack::compress_text(b"")),
        drops: Blob::Single(pack::compress_text(b"")),
        components: 0,
        polygons: 0,
        marks: 0,
        detail: BTreeMap::new(),
        places: None,
        places_raw,
    };
    let mut tiles = BTreeMap::new();
    tiles.insert((0, 0), Blob::Single("A".repeat(pack::FILE)));
    let err = pack::sources(1, &tiles, &make_head(None)).unwrap_err();
    assert!(err.to_string().contains("T[0]"), "{err}");

    let err = pack::sources(1, &BTreeMap::new(), &make_head(Some(" ".repeat(pack::FILE)))).unwrap_err();
    assert!(err.to_string().contains("header"), "{err}");
}

/// A cliff `d` yards deep and wide, 60 degrees, rising from both level edges it shares with the corner (x, y).
fn cliff(x: f64, y: f64, dx: f64, dy: f64) -> Vec<Tri64> {
    let (v, a, b) = ([x, y, 0.0], [x + dx, y, 0.0], [x, y + dy, 0.0]);
    let top = [x + dx, y + dy, dx.abs() * 60.0f64.to_radians().tan()];
    if dx * dy > 0.0 { vec![[v, a, top], [v, top, b]] } else { vec![[v, top, a], [v, b, top]] }
}

#[test]
fn walkmaps_ground_narrower_than_the_body_is_no_way() {
    // two levels sharing `gap` yards of an edge between the feet of two cliffs, inside one cell and across two
    for (gap, through) in [(0.4, false), (3.0, true)] {
        for x in [200.05, 200.3, 200.5] {
            let y = x;
            let mut tris = harness::quad([x - 20.0, y - 20.0, 0.0], [x, y - 20.0, 0.0], [x, y + gap, 0.0], [x - 20.0, y + gap, 0.0]);
            tris.extend(harness::quad([x, y, 0.0], [x + 20.0, y, 0.0], [x + 20.0, y + 20.0, 0.0], [x, y + 20.0, 0.0]));
            tris.extend(cliff(x, y + gap, -20.0, 20.0));
            tris.extend(cliff(x, y, 20.0, -20.0));
            let m = harness::one_scene(&checkout(), tris, vec![], &[]).unwrap();
            let (a, b) = (comp(&m, x - 10.0, y - 10.0, None), comp(&m, x + 10.0, y + 10.0, None));
            assert!(!a.is_empty() && !b.is_empty());
            assert_eq!(a == b, through, "{gap} yards at {x}");
        }
    }
}

#[test]
fn walkmaps_ground_face_is_a_step_along_its_fall_line_alone() {
    // a chute two cells wide and 60 degrees steep between two ledges, level with them halfway up
    let (y0, y1, rise) = (200.0, 200.0 + 2.0 * CS, 10.0 * 60.0f64.to_radians().tan());
    let mut tris = harness::ramp(200.0, 220.0, y0, y1, -rise, rise);
    tris.extend(harness::quad([200.0, 180.0, 0.0], [220.0, 180.0, 0.0], [220.0, y0, 0.0], [200.0, y0, 0.0]));
    tris.extend(harness::quad([200.0, y1, 0.0], [220.0, y1, 0.0], [220.0, 220.0, 0.0], [200.0, 220.0, 0.0]));
    let m = harness::one_scene(&checkout(), tris, vec![], &[]).unwrap();
    let (a, b) = (comp(&m, 210.0, 190.0, None), comp(&m, 210.0, 210.0, None));
    assert!(!a.is_empty() && !b.is_empty() && a.is_disjoint(&b));

    // a riser a step high, at every turn to the grid, is walked over; so are stairs as thin as a board
    for turn in [0.0f64, 30.0, 45.0, 75.0] {
        let (c, s) = (turn.to_radians().cos(), turn.to_radians().sin());
        let mut tris = harness::quad([-20.0, -20.0, 0.0], [0.0, -20.0, 0.0], [0.0, 20.0, 0.0], [-20.0, 20.0, 0.0]);
        tris.extend(harness::ramp(0.0, 0.3, -20.0, 20.0, 0.0, 1.2));
        tris.extend(harness::quad([0.3, -20.0, 1.2], [10.0, -20.0, 1.2], [10.0, 20.0, 1.2], [0.3, 20.0, 1.2]));
        tris.extend(harness::ramp(10.0, 20.0, -20.0, 20.0, 1.2, 8.2));
        tris.extend(harness::quad([10.0, -20.0, 1.0], [10.0, 20.0, 1.0], [20.0, 20.0, 8.0], [20.0, -20.0, 8.0]));
        for v in tris.iter_mut().flatten() {
            (v[0], v[1]) = (200.0 + v[0] * c - v[1] * s, 200.0 + v[0] * s + v[1] * c);
        }
        let m = harness::one_scene(&checkout(), tris, vec![], &[]).unwrap();
        let (a, b) = (comp(&m, 200.0 - 10.0 * c, 200.0 - 10.0 * s, None), comp(&m, 200.0 + 18.0 * c, 200.0 + 18.0 * s, None));
        assert!(!a.is_empty() && a == b, "riser turned {turn}");
    }
}

#[test]
fn walkmaps_ground_over_or_beside_a_falling_face_is_ground() {
    // a ramp two yards wide laid over a flight of steps, its sides falling steeply, between two levels
    let mut tris = harness::quad([180.0, 180.0, 0.0], [200.0, 180.0, 0.0], [200.0, 220.0, 0.0], [180.0, 220.0, 0.0]);
    tris.extend(harness::quad([212.0, 180.0, 6.0], [230.0, 180.0, 6.0], [230.0, 220.0, 6.0], [212.0, 220.0, 6.0]));
    tris.extend(harness::ramp(200.0, 212.0, 200.0, 202.0, 0.0, 6.0));
    for i in 0..40 {
        let (x, z) = (200.0 + 0.3 * i as f64, 0.15 * i as f64 - 0.05);
        tris.extend(harness::ramp(x + 0.28, x + 0.3, 200.0, 202.0, z, z + 0.15));
        tris.extend(harness::ramp(x, x + 0.28, 200.0, 202.0, z, z));
    }
    for (y, out) in [(200.0, 199.8), (202.0, 202.2)] {
        let side = [[200.0, y, 0.0], [212.0, y, 6.0], [212.0, out, 4.0], [200.0, out, -2.0]];
        let [a, b, c, d] = if out < y { side } else { [side[1], side[0], side[3], side[2]] };
        tris.extend(harness::quad(a, b, c, d));
    }
    let m = harness::one_scene(&checkout(), tris, vec![], &[]).unwrap();
    let (a, b) = (comp(&m, 190.0, 200.0, None), comp(&m, 220.0, 200.0, None));
    assert!(!a.is_empty() && a == b);
}

#[test]
fn walkmaps_ground_is_whole_between_regions() {
    let (x0, y0, side) = (100.0, 100.0, 120.0);
    let mut tris = harness::ground(0.0, x0, x0 + side, y0, y0 + side, 8.0, 0.0, 0.0, None);
    let mut seed = 1u64;
    let mut random = || {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (seed >> 33) as f64 / (1u64 << 31) as f64
    };
    let posts: Vec<(f64, f64)> = (0..400).map(|_| (x0 + side * random(), y0 + side * random())).collect();
    for &(x, y) in &posts {
        tris.extend(harness::slab(x, x + 0.4, y, y + 0.4, 4.0, 0.0, false));
    }
    let m = harness::one_scene(&checkout(), tris, vec![], &[]).unwrap();
    for i in 2..(side as usize - 2) {
        for j in 2..(side as usize - 2) {
            let (x, y) = (x0 + i as f64, y0 + j as f64);
            let clear = posts.iter().all(|p| (p.0 - x).hypot(p.1 - y) > 2.0);
            assert!(!clear || height(&m, x, y).iter().any(|h| h.abs() < 1.0), "no floor at {x} {y}");
        }
    }
}

#[test]
fn walkmaps_ground_fills_every_outline() {
    // islands, necks and holes a few cells wide, a cell of floor where noise over 5 x 5 cells sums above `level`: in the
    // first an outline crosses itself, in the second a hole is so small that its simplified line turns over
    const N: usize = 260;
    for (mut seed, level) in [(3u64, 10.5), (1, 13.5)] {
        let noise: Vec<f64> = (0..N * N)
            .map(|_| {
                seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
                (seed >> 33) as f64 / (1u64 << 31) as f64
            })
            .collect();
        let cells: Vec<(usize, usize)> = (0..N * N).map(|k| (k / N, k % N)).collect();
        let inner = |&(i, j): &(usize, usize)| (2..N - 2).contains(&i) && (2..N - 2).contains(&j);
        let around = |(i, j): (usize, usize)| (i - 2..=i + 2).flat_map(move |a| (j - 2..=j + 2).map(move |b| a * N + b));
        let floor: Vec<bool> = cells.iter().map(|c| inner(c) && around(*c).map(|k| noise[k]).sum::<f64>() > level).collect();
        let mut tris = Vec::new();
        for &(i, j) in cells.iter().filter(|&&(i, j)| floor[i * N + j]) {
            let side = |k: usize, part: f64| (300.0 + k as f64 + part) * CS;
            let (x0, x1, y0, y1) = (side(i, 0.1), side(i, 0.9), side(j, 0.1), side(j, 0.9));
            tris.extend(harness::quad([x0, y0, 0.0], [x1, y0, 0.0], [x1, y1, 0.0], [x0, y1, 0.0]));
        }
        let m = harness::one_scene(&checkout(), tris, vec![], &[]).unwrap();
        // the outlines run at most MAX_ERR, under two cells, off the cells: further in, all is as it was laid
        for (i, j) in cells.into_iter().filter(inner) {
            let laid = floor[i * N + j];
            if around((i, j)).all(|k| floor[k] == laid) {
                let held = !at(&m, (300.5 + i as f64) * CS, (300.5 + j as f64) * CS, None).is_empty();
                assert_eq!(held, laid, "floor at cell {i} {j}");
            }
        }
    }
}

#[test]
fn walkmaps_ground_keeps_the_ledge_beside_a_ramp() {
    // a ramp up to a deck runs along the deck's side: one region holds both, and its outline runs in between them and back
    for turn in [0.0f64, 90.0, 180.0, 270.0] {
        let (c, s) = (turn.to_radians().cos(), turn.to_radians().sin());
        let place = |x: f64, y: f64| (200.0 + x * c - y * s, 200.0 + x * s + y * c);
        let mut tris = harness::ramp(0.0, 8.0, 0.0, 3.0, 0.0, 6.0);
        tris.extend(harness::quad([-6.0, 3.0, 6.0], [12.0, 3.0, 6.0], [12.0, 12.0, 6.0], [-6.0, 12.0, 6.0]));
        tris.extend(harness::quad([8.0, 0.0, 6.0], [12.0, 0.0, 6.0], [12.0, 3.0, 6.0], [8.0, 3.0, 6.0]));
        for v in tris.iter_mut().flatten() {
            (v[0], v[1]) = place(v[0], v[1]);
        }
        let m = harness::one_scene(&checkout(), tris, vec![], &[]).unwrap();
        for i in 2..11 {
            let along = 0.5 * i as f64;
            for (off, floor) in [(1.8, 0.75 * along), (4.2, 6.0)] {
                let (x, y) = place(along, off);
                let held = height(&m, x, y);
                assert!(held.len() == 1 && (held[0] - floor).abs() < 1.0, "turned {turn}: {held:?} at {along} {off}, not {floor}");
            }
        }
        let on = |(x, y): (f64, f64)| comp(&m, x, y, None);
        assert_eq!(on(place(1.0, 1.5)), on(place(1.0, 8.0)), "turned {turn}");
    }
}

#[test]
fn walkmaps_ground_corners_keep_their_side_of_a_ledge() {
    // a notch in the floor's edge, and from its end a ledge two cells on round a pit's corner: the outline runs along the
    // ledge and back, past its bend once on each side, and its straightened line keeps the bend as its one corner there
    for way in 0..8 {
        let place = |x: f64, y: f64| {
            let (x, y) = if way & 1 == 0 { (x, y) } else { (y, x) };
            (if way & 2 == 0 { x } else { -x }, if way & 4 == 0 { y } else { -y })
        };
        let mut tris = Vec::new();
        for i in -12..14i32 {
            for j in 0..12i32 {
                let z = match (i, j) {
                    (-1 | 0, 0) => continue,
                    (-1, 1) => 0.0,
                    (-2, 0 | 1) => 1.25,
                    _ => 2.5,
                };
                let ((xa, ya), (xb, yb)) = (place(i as f64 + 0.1, j as f64 + 0.1), place(i as f64 + 0.9, j as f64 + 0.9));
                let at = |k: f64| (300.0 + k) * CS;
                let (x0, x1, y0, y1) = (at(xa.min(xb)), at(xa.max(xb)), at(ya.min(yb)), at(ya.max(yb)));
                tris.extend(harness::quad([x0, y0, z], [x1, y0, z], [x1, y1, z], [x0, y1, z]));
            }
        }
        let m = harness::one_scene(&checkout(), tris, vec![], &[]).unwrap();
        let a = &m.adts[0];
        let corner = |x: f64, y: f64| -> Vec<f64> {
            let (x, y) = place(x, y);
            let cell = |k: f64, from: f64| (300.0 + k - from / CS).round() as i32;
            let on = |v: &&[i32; 3]| (v[2], v[0]) == (cell(x, a.x0), cell(y, a.y0));
            a.verts.iter().filter(on).map(|v| (a.base + v[1] as i64) as f64 * CH).collect()
        };
        assert_eq!((corner(-1.0, 0.0), corner(1.0, 0.0)), (vec![1.5], vec![2.75]), "way {way}: the notch's sides");
        // Recast looks for the point furthest off a line from the line's lower end: it comes to the bend on that side
        let bend = if place(-1.0, 0.0) < place(1.0, 0.0) { 0.25 } else { 2.75 };
        assert_eq!(corner(0.0, 2.0), [bend], "way {way}: the ledge's bend");
    }
}

#[test]
fn walkmaps_scenes_reach_and_bytes() {
    let root = checkout();

    // 1 flat ground + mound under deck
    let m = harness::one_scene(&root, harness::ground_default(0.0), vec![], &[]).unwrap();
    let a = &m.adts[m.index[&(31, 31)]];
    assert!(a.m > 0);
    assert_eq!(m.comp.iter().copied().collect::<BTreeSet<_>>().len(), 1);
    assert!(a.area.iter().all(|&ar| ar == A_GROUND));
    for (x, y) in [(5.0, 5.0), (266.0, 266.0), (528.0, 528.0), (5.0, 528.0)] {
        assert!(!at(&m, x, y, None).is_empty());
    }
    assert!(height(&m, 100.0, 100.0).iter().all(|&h| h.abs() <= CH));

    let top = [148.0, 148.0, 4.0];
    let corners = [
        [140.0, 140.0, 0.0],
        [156.0, 140.0, 0.0],
        [156.0, 156.0, 0.0],
        [140.0, 156.0, 0.0],
    ];
    let mound: Vec<_> = (0..4).map(|i| [corners[i], corners[(i + 1) % 4], top]).collect();
    let mut under = |x: f64, y: f64| (140.0..156.0).contains(&x) && (140.0..156.0).contains(&y);
    let mut tris = harness::ground(0.0, -20.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, Some(&mut under));
    tris.extend_from_slice(&mound);
    let m = harness::one_scene(&root, tris.clone(), vec![], &[]).unwrap();
    let got = height(&m, 148.0, 148.0);
    assert_eq!(got.len(), 1);

    tris.extend(harness::slab(140.0, 156.0, 140.0, 156.0, 6.5, 6.3, true));
    let m = harness::one_scene(&root, tris, vec![], &[]).unwrap();
    let (tiles, head) = pack::pack(&root, &m, pack::MARKS, false, None).unwrap();
    let lua = harness::lua_maps(&root, &[(1, &tiles, &head)]).unwrap();
    let where_fn: Function = lua
        .load(
            r#"
            return function(x, y, z)
                local T, keep = WC.Travel, {}
                while not T.Load(1, x, y, keep) do end
                local at = T.Locate(1, x, y, z)
                return at and keep[4096 + at.a].pc[at.p]
            end
            "#,
        )
        .eval()
        .unwrap();
    let mound_at: Option<i64> = where_fn.call((148.0, 148.0, 4.05)).unwrap();
    let ground_at: Option<i64> = where_fn.call((100.0, 100.0, 0.0)).unwrap();
    let deck_at: Option<i64> = where_fn.call((148.0, 148.0, 6.5)).unwrap();
    assert!(mound_at.is_some() && mound_at == ground_at && mound_at != deck_at);

    // 2 slopes: 45 walked, 55 not, overlapping ramp + roof
    let mut s45 = harness::ground(0.0, -20.0, 108.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, None);
    s45.extend(harness::ramp(108.0, 316.0, -20.0, TILE + 20.0, 0.0, 208.0));
    s45.extend(harness::ground(208.0, 316.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, None));
    let m = harness::one_scene(&root, s45.clone(), vec![], &[]).unwrap();
    assert!(!at(&m, 200.0, 200.0, None).is_empty());
    let mut c_union = comp(&m, 50.0, 200.0, None);
    c_union.extend(comp(&m, 200.0, 200.0, None));
    assert_eq!(c_union.len(), 1);

    let mut stacked_tris = s45;
    stacked_tris.extend(harness::slab(180.0, 220.0, 180.0, 220.0, 125.0, 124.0, true));
    let stacked = harness::one_scene(&root, stacked_tris, vec![], &[]).unwrap();
    let (tiles, head) = pack::pack(&root, &stacked, pack::MARKS, false, None).unwrap();
    let lua = harness::lua_maps(&root, &[(1, &tiles, &head)]).unwrap();
    lua.load(
        r#"
        local T = WC.Travel
        local hold = {}
        local at, why = T.Locate(1,200,200)
        assert(not at and why == "unread")
        while not T.Load(1,200,200,hold) do end
        at, why = T.Locate(1,200,200)
        assert(not at and why == "floors")
        local ramp = assert(T.Locate(1,200,200,92))
        local roof = assert(T.Locate(1,200,200,125,ramp))
        assert(ramp.p ~= roof.p and T.Locate(1,200,200,40,roof).p == ramp.p and T.Locate(1,200,200,115).p == roof.p)
        local w = T.Walk(ramp,{c=1,x=800,y=200},{run=7,swim=4.72})
        while not w.Step() do end
        assert(w.reason == "no destination walking tile", tostring(w.reason))
        "#,
    )
    .exec()
    .unwrap();

    let rise = 55.0f64.to_radians().tan();
    let mut bank = harness::ground(10.0 * rise, -20.0, 108.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, None);
    bank.extend(harness::ramp(108.0, 118.0, -20.0, TILE + 20.0, 10.0 * rise, 0.0));
    bank.extend(harness::ground(0.0, 118.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, None));
    let m = harness::one_scene(&root, bank, vec![], &[]).unwrap();
    let top_c = comp(&m, 50.0, 200.0, None);
    let foot_c = comp(&m, 200.0, 200.0, None);
    assert!(at(&m, 113.0, 200.0, None).is_empty());
    assert!(!top_c.is_empty() && !foot_c.is_empty() && top_c.is_disjoint(&foot_c));
    let t0 = *top_c.iter().next().unwrap();
    let f0 = *foot_c.iter().next().unwrap();
    assert!(drops_from(&m, 0.0, 118.0, 0.0, TILE).iter().any(|&(a, b)| (m.comp[a], m.comp[b]) == (t0, f0)));
    assert!(!drops_from(&m, 0.0, TILE, 0.0, TILE).iter().any(|&(a, b)| foot_c.contains(&m.comp[a]) && top_c.contains(&m.comp[b])));

    // 3 hole
    let mut hole_fn = |x: f64, y: f64| (200.0..232.0).contains(&x) && (200.0..232.0).contains(&y);
    let m = harness::one_scene(
        &root,
        harness::ground(0.0, -20.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, Some(&mut hole_fn)),
        vec![],
        &[],
    )
    .unwrap();
    assert!(at(&m, 216.0, 216.0, None).is_empty() && !at(&m, 180.0, 216.0, None).is_empty());

    // 4 walls and doors
    for (door, through) in [(0.8, false), (1.3, true), (3.0, true)] {
        let y0 = 260.0;
        let mut tris = harness::ground_default(0.0);
        tris.extend(harness::wall(250.0, -20.0, y0, 0.0, 6.0));
        tris.extend(harness::wall(250.0, y0 + door, TILE + 20.0, 0.0, 6.0));
        let m = harness::one_scene(&root, tris, vec![], &[]).unwrap();
        let mut u = comp(&m, 200.0, 260.0, None);
        u.extend(comp(&m, 300.0, 260.0, None));
        assert_eq!(u.len() == 1, through, "door {door}");
    }

    // 5 floor over ground, low ceiling, underside
    let mut tris = harness::ground_default(0.0);
    tris.extend(harness::slab(200.0, 260.0, 200.0, 260.0, 6.0, 5.0, true));
    let m = harness::one_scene(&root, tris, vec![], &[]).unwrap();
    let hs = height(&m, 230.0, 230.0);
    assert!(hs.len() == 2 && (hs[1] - 6.0).abs() <= 0.5);
    let up = comp(&m, 230.0, 230.0, Some(6.0));
    let down = comp(&m, 150.0, 150.0, None);
    assert!(!up.is_empty() && !down.is_empty() && up.is_disjoint(&down));
    assert!(drops_from(&m, 195.0, 265.0, 195.0, 265.0).iter().any(|&(a, b)| up.contains(&m.comp[a]) && down.contains(&m.comp[b])));

    let mut low = harness::ground_default(0.0);
    low.extend(harness::slab(200.0, 260.0, 200.0, 260.0, 1.8, 1.7, true));
    let m = harness::one_scene(&root, low, vec![], &[]).unwrap();
    let hs = height(&m, 230.0, 230.0);
    assert!(hs.len() == 1 && hs[0] > 1.5);

    let mut under = harness::ground_default(0.0);
    under.extend(harness::quad([200.0, 200.0, 5.0], [200.0, 260.0, 5.0], [260.0, 260.0, 5.0], [260.0, 200.0, 5.0]));
    let m = harness::one_scene(&root, under, vec![], &[]).unwrap();
    assert_eq!(height(&m, 230.0, 230.0).len(), 1);

    // 6 water & magma
    let inside = |x: f64, y: f64| (204.0..300.0).contains(&x) && (204.0..300.0).contains(&y);
    let mut not_in = |x: f64, y: f64| !inside(x, y);
    let mut is_in = |x: f64, y: f64| inside(x, y);
    let mut pond = harness::ground(-5.0, -20.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, Some(&mut not_in));
    pond.extend(harness::ground(0.0, -20.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, Some(&mut is_in)));
    let m = harness::one_scene(&root, pond.clone(), vec![(204.0, 300.0, 204.0, 300.0, 0.0, WATER)], &[]).unwrap();
    let g = at(&m, 250.0, 250.0, None);
    assert!(g.len() == 1 && m.adts[m.index[&(31, 31)]].area[g[0]] == A_WATER);

    let mut not_in2 = |x: f64, y: f64| !inside(x, y);
    let mut is_in2 = |x: f64, y: f64| inside(x, y);
    let mut shallow = harness::ground(-1.0, -20.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, Some(&mut not_in2));
    shallow.extend(harness::ground(0.0, -20.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, Some(&mut is_in2)));
    let m = harness::one_scene(&root, shallow, vec![(204.0, 300.0, 204.0, 300.0, 0.0, WATER)], &[]).unwrap();
    let g = at(&m, 250.0, 250.0, None);
    assert!(!g.is_empty() && g.iter().all(|&q| m.adts[m.index[&(31, 31)]].area[q] == A_GROUND));

    let m = harness::one_scene(&root, pond, vec![(204.0, 300.0, 204.0, 300.0, 0.0, MAGMA)], &[]).unwrap();
    assert!(at(&m, 250.0, 250.0, None).is_empty());

    // 7 two ADTs side by side
    let mut flat2_scenes = BTreeMap::new();
    flat2_scenes.insert(
        (31, 31),
        (harness::ground(0.0, -20.0, TILE + 20.0, -20.0, TILE, 16.0, 0.0, 0.0, None), vec![]),
    );
    flat2_scenes.insert(
        (30, 31),
        (harness::ground(0.0, -20.0, TILE + 20.0, 0.0, TILE + 20.0, 16.0, 0.0, TILE, None), vec![]),
    );
    let m_flat2 = harness::joined_scenes(&root, flat2_scenes, &[]).unwrap();
    assert_eq!(m_flat2.comp.iter().copied().collect::<BTreeSet<_>>().len(), 1);
    assert!(m_flat2.seams.values().map(|v| v.len()).sum::<usize>() > 0);
    assert!(!at(&m_flat2, 100.0, TILE + 100.0, None).is_empty());

    // 8 reach: fixed place, pit dropped into, behind wall
    let mut pit_skip = |x: f64, y: f64| (300.0..340.0).contains(&x) && (300.0..340.0).contains(&y);
    let mut reach_tris = harness::ground(0.0, -20.0, TILE + 20.0, -20.0, TILE + 20.0, 16.0, 0.0, 0.0, Some(&mut pit_skip));
    reach_tris.extend(harness::ground(-8.0, 300.0, 340.0, 300.0, 340.0, 4.0, 0.0, 0.0, None));
    reach_tris.extend(harness::wall(300.0, 300.0, 340.0, -8.0, 0.0));
    reach_tris.extend(harness::wall(340.0, 300.0, 340.0, -8.0, 0.0));
    reach_tris.extend(harness::wall_x(300.0, 300.0, 340.0, -8.0, 0.0));
    reach_tris.extend(harness::wall_x(340.0, 300.0, 340.0, -8.0, 0.0));
    reach_tris.extend(harness::wall(100.0, -20.0, TILE + 20.0, 0.0, 20.0));
    let m_reach = harness::one_scene(&root, reach_tris, vec![], &[(200.0, 200.0, 0.0)]).unwrap();
    let r_at = |x: f64, y: f64| -> BTreeSet<u8> {
        comp(&m_reach, x, y, None).into_iter().map(|c| m_reach.reach[c as usize]).collect()
    };
    assert_eq!(r_at(200.0, 200.0), BTreeSet::from([WALK]));
    assert_eq!(r_at(320.0, 320.0), BTreeSet::from([DROP]));
    assert_eq!(r_at(50.0, 200.0), BTreeSet::from([0]));

    // 9 bytes round-trip + Walk.lua reader + GroundRead + Sources.lua + seams
    for m in [&m_flat2, &m_reach] {
        let (tiles, head) = pack::pack(&root, m, pack::MARKS, false, None).unwrap();
        for (ki, &k) in m.keys.iter().enumerate() {
            let a = &m.adts[ki];
            let ord = pack::order(a);
            let u = pack::unpack_tile(&tiles[&k].decode().unwrap(), head.marks).unwrap();
            assert_eq!(u.verts, ord.verts);
            assert_eq!(u.polys, ord.polys);
            let want_water: Vec<bool> = ord.po.iter().map(|&i| a.area[i] == A_WATER).collect();
            assert_eq!(u.water, want_water);
            assert_eq!(u.base, a.base);
            assert_eq!(u.nei, pack::across(a, &ord.po, &ord.turn).unwrap());
            let det = pack::unpack_detail(&head.detail[&k].decode().unwrap(), a.m).unwrap();
            for ((dv, dt), &i) in det.iter().zip(ord.po.iter()) {
                let (ev, et) = a.detail_slice(i);
                assert_eq!(dv.len(), ev.len());
                for (a_v, e_v) in dv.iter().zip(ev.iter()) {
                    for c in 0..3 {
                        assert_eq!(a_v[c] as f32, e_v[c]);
                    }
                }
                let et_usize: Vec<[usize; 3]> = et.iter().map(|t| [t[0] as usize, t[1] as usize, t[2] as usize]).collect();
                assert_eq!(dt, &et_usize);
            }
        }
    }

    let (tiles, head) = pack::pack(&root, &m_reach, pack::MARKS, false, None).unwrap();
    let lua = harness::lua_maps(&root, &[(1, &tiles, &head)]).unwrap();
    let d1 = pack::dataset_fingerprint(&tiles, &head.detail).unwrap();
    let d_empty = pack::dataset_fingerprint(&BTreeMap::new(), &head.detail).unwrap();
    assert_ne!(d1, d_empty);

    let key = 31 * 64 + 31;
    let a = &m_reach.adts[m_reach.index[&(31, 31)]];
    let ord = pack::order(a);
    let l_adt = lua_adt(&lua, 1, key);
    let nv: usize = l_adt.get("nv").unwrap();
    let npl: usize = l_adt.get("np").unwrap();
    let base: i64 = l_adt.get("base").unwrap();
    assert_eq!(nv, ord.verts.len());
    let vx: Table = l_adt.get("vx").unwrap();
    let vh: Table = l_adt.get("vh").unwrap();
    let vz: Table = l_adt.get("vz").unwrap();
    for i in 0..nv {
        let got = [
            vx.get::<i32>(i + 1).unwrap(),
            (vh.get::<i64>(i + 1).unwrap() - base) as i32,
            vz.get::<i32>(i + 1).unwrap(),
        ];
        assert_eq!(got, ord.verts[i]);
    }
    assert_eq!(npl, ord.polys.len());
    let pn: Table = l_adt.get("pn").unwrap();
    let pv: Table = l_adt.get("pv").unwrap();
    for i in 0..npl {
        let mut row = [-1i32; NVP];
        let cnt: usize = pn.get(i + 1).unwrap();
        for j in 0..cnt {
            row[j] = pv.get::<i32>(i * NVP + j + 1).unwrap() - 1;
        }
        assert_eq!(row, ord.polys[i]);
    }

    let mut used = vec![false; m_reach.reach.len()];
    for &c in &m_reach.comp {
        used[c as usize] = true;
    }
    let mut number = vec![0u32; used.len()];
    let mut next_c = 0u32;
    for i in 0..used.len() {
        if used[i] {
            number[i] = next_c;
            next_c += 1;
        }
    }
    let pc: Table = l_adt.get("pc").unwrap();
    for i in 0..npl {
        assert_eq!(pc.get::<u32>(i + 1).unwrap(), number[m_reach.comp[m_reach.offset[0] + ord.po[i]] as usize]);
    }

    let nei = pack::across(a, &ord.po, &ord.turn).unwrap();
    let nb_fn: Function = lua.load("return WC.Travel.Mesh.neighbours").eval().unwrap();
    let nb_tbl: Table = l_adt.get("nb").unwrap();
    let ne_tbl: Table = l_adt.get("ne").unwrap();
    for i in 0..npl {
        nb_fn.call::<()>((&l_adt, i + 1)).unwrap();
        for j in 0..a.count[ord.po[i]] {
            let [q, r] = nei[i][j];
            let got: Option<i32> = nb_tbl.get(i * NVP + j + 1).unwrap();
            let back: Option<i32> = ne_tbl.get(i * NVP + j + 1).unwrap();
            if q < 0 {
                assert!(got.is_none());
            } else {
                assert_eq!(got, Some(q + 1));
                assert_eq!(back, Some(r + 1));
            }
        }
    }

    let u = pack::unpack_tile(&tiles[&(31, 31)].decode().unwrap(), head.marks).unwrap();
    let nd: usize = l_adt.get("nd").unwrap();
    assert!(nd == u.drops.len() && nd > 0);
    let drops_of_fn: Function = lua.load("return WC.Travel.Mesh.dropsOf").eval().unwrap();
    for i in 0..npl {
        let ok: Value = drops_of_fn.call((&l_adt, i + 1)).unwrap();
        assert!(!matches!(ok, Value::Nil | Value::Boolean(false)));
    }
    let ltx: Table = l_adt.get("tx").unwrap();
    let ltz: Table = l_adt.get("tz").unwrap();
    let llx: Table = l_adt.get("lx").unwrap();
    let llz: Table = l_adt.get("lz").unwrap();
    let llq: Table = l_adt.get("lq").unwrap();
    for (idx, d) in u.drops.iter().enumerate() {
        let k = idx + 1;
        let (tx, tz) = pack::takeoff(&ord.verts, &ord.polys, d[0] as usize, d[1] as usize, d[2] as usize);
        assert!((ltx.get::<f64>(k).unwrap() - tx).abs() <= 1e-9);
        assert!((ltz.get::<f64>(k).unwrap() - tz).abs() <= 1e-9);
        assert_eq!(llx.get::<f64>(k).unwrap(), tx.floor() + d[3] as f64 + 0.5);
        assert_eq!(llz.get::<f64>(k).unwrap(), tz.floor() + d[4] as f64 + 0.5);
        assert_eq!(llq.get::<i64>(k).unwrap(), d[5] + 1);
    }

    let height_at: Function = lua
        .load("return function(A, p, px, pz) return WC.Travel.Mesh.heightAt(A, p, px, pz) end")
        .eval()
        .unwrap();
    let mut worst = 0.0f64;
    for i in 0..npl {
        let q = ord.po[i];
        let cnt = a.count[q];
        let mut pts = Vec::with_capacity(cnt + 1);
        let mut sx = 0.0;
        let mut sz = 0.0;
        for j in 0..cnt {
            let v = a.verts[a.poly[q][j] as usize];
            sx += v[0] as f64;
            sz += v[2] as f64;
        }
        pts.push((sx / cnt as f64, sz / cnt as f64));
        for j in 0..cnt {
            let va = a.verts[a.poly[q][j] as usize];
            let vb = a.verts[a.poly[q][(j + 1) % cnt] as usize];
            pts.push(((va[0] + vb[0]) as f64 / 2.0, (va[2] + vb[2]) as f64 / 2.0));
        }
        for (px, pz) in pts {
            let got_h: f64 = height_at.call((&l_adt, i + 1, px, pz)).unwrap();
            let want_h = a.base as f64 + a.height(q, px, pz);
            worst = worst.max((got_h - want_h).abs());
        }
    }
    assert!(worst <= 1e-9, "heightAt worst={worst}");

    let want = mesh::cells(a, None);
    let resume: Function = lua
        .load(
            r#"
            return function(A, key)
                local water, visits = A.pw, 0
                A.pw = setmetatable({}, { __index = function(_, p) visits = visits + 1 return water[p] end })
                local job = WC.Travel.GroundRead(1, key, { got = {} })
                assert(job.Step(function() return false end) == false)
                return function() while job.Step() == false do end return visits end
            end
            "#,
        )
        .eval::<Function>()
        .unwrap()
        .call((&l_adt, key))
        .unwrap();
    let got = ground_read(&lua, 1, key, Some(3), None);
    assert_same_cells(&want, &got, "9 ground_read in slices");
    assert!(got.3 > 10);
    assert_eq!(resume.call::<usize>(()).unwrap(), npl);
    let warm = ground_read(&lua, 1, key, Some(1), None);
    assert_same_cells(&want, &warm, "9 warm ground_read");
    assert_eq!(warm.3, 1);

    let handle: Value = lua
        .load("local r = WC.Travel.Reach(1, {}) while not r.Step() do end return r")
        .eval()
        .unwrap();
    let walled: Vec<usize> = (0..a.m)
        .filter(|&p| m_reach.reach[m_reach.comp[m_reach.offset[0] + p] as usize] == 0)
        .collect();
    let reached: Vec<usize> = (0..a.m)
        .filter(|&p| m_reach.reach[m_reach.comp[m_reach.offset[0] + p] as usize] > 0)
        .collect();
    let (mut kinds, spread, floors) = mesh::cells(a, Some(&reached));
    let (kw, _, _) = mesh::cells(a, Some(&walled));
    for i in 0..kinds.len() {
        if kinds[i] == 0 && kw[i] > 0 {
            kinds[i] = 3;
        }
    }
    assert_same_cells(&(kinds.clone(), spread, floors), &ground_read(&lua, 1, key, None, Some(handle)), "9 reach");
    let handle2: Value = lua
        .load("local r = WC.Travel.Reach(1, { { x = 50, y = 200, z = 0 } }) while not r.Step() do end return r")
        .eval()
        .unwrap();
    let kinds2 = ground_read(&lua, 1, key, None, Some(handle2)).0;
    let cell = ((50 * 1024 / 533 / 8) * 128 + 200 * 1024 / 533 / 8) as usize;
    assert_eq!(kinds2[cell], 1);
    assert_eq!(kinds[cell], 3);

    let (sk, sx0, sy0, _, sc): (mlua::String, f64, f64, f64, i64) = lua
        .load(
            r#"
            local S = HarvestChecklist.Sources
            local k, x0, y0, cs, C
            repeat k, x0, y0, cs, C = S.Ground(1, 100, 100, nil, debugprofilestop() + 5) until k ~= true
            return k, x0, y0, cs, C
            "#,
        )
        .eval()
        .unwrap();
    assert_eq!(sk.as_bytes(), want.0.as_slice());
    assert_eq!((sx0, sy0, sc), (0.0, 0.0, 128));
    assert_eq!(resume.call::<usize>(()).unwrap(), npl);

    // Seams in Lua == Rust
    let (tiles2, head2) = pack::pack(&root, &m_flat2, pack::MARKS, false, None).unwrap();
    let lua2 = harness::lua_maps(&root, &[(1, &tiles2, &head2)]).unwrap();
    let seams_n: usize = lua2
        .load(
            r#"
            local T = WC.Travel
            while T.WalkMaps(1) == true do end
            local hold, A = {}, nil
            repeat A = T.Mesh.adt(1, T.Maps[1], 31 * 64 + 31, hold) until A ~= nil
            local n = 0
            for _, list in pairs(A.seam) do n = n + #list end
            return n
            "#,
        )
        .eval()
        .unwrap();
    assert_eq!(seams_n, m_flat2.seams[&((31, 31), 0)].len());
}

#[test]
fn walkmaps_shipped_repack_and_read() {
    let root = checkout();
    let addon = root.join("addon");
    for m in [0u32, 1u32] {
        let main = addon.join(format!("WowCompanion_Walk{m}"));
        if !main.is_dir() {
            continue;
        }
        let lua = places::lua_runtime().unwrap();
        lua.load("WC = { Travel = {} } function WC.Slice() end function WC.Saved(_, g) _G[g] = _G[g] or {} end InCombatLockdown = function() return false end")
            .exec()
            .unwrap();
        let walk_src = std::fs::read(addon.join("WowCompanion_Travel/Walk.lua")).unwrap();
        lua.load(&walk_src).set_name("Walk.lua").exec().unwrap();
        let header = std::fs::read_to_string(main.join("Map.lua"))
            .unwrap()
            .replace("\r\n", "\n");
        lua.load(&header).set_name("Map.lua").exec().unwrap();

        let mut keys: Vec<usize> = Vec::new();
        let prefix = format!("WowCompanion_Walk{m}_");
        let mut parts: Vec<_> = std::fs::read_dir(&addon)
            .unwrap()
            .filter_map(|e| e.ok())
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .filter(|n| n.starts_with(&prefix))
            .collect();
        parts.sort();
        for p in &parts {
            let body = std::fs::read(addon.join(p).join("Tiles.lua")).unwrap();
            lua.load(&body).set_name(format!("{p}/Tiles.lua")).exec().unwrap();
            let text = std::str::from_utf8(&body).unwrap();
            for line in text.lines().skip(1) {
                if let Some(rest) = line.strip_prefix("T[") {
                    if let Some((k_s, _)) = rest.split_once("]=") {
                        keys.push(k_s.parse().unwrap());
                    }
                }
            }
        }

        // Repack round-trip verifying dataset digest, part limits, and exact blobs
        let orig: Table = lua.load(format!("return WC.Travel.Maps[{m}]")).eval().unwrap();
        let orig_dataset: String = orig.get("dataset").unwrap();
        let marks: usize = orig.get("marks").unwrap();
        let read_blob_val = |v: Value| -> Blob {
            match v {
                Value::String(s) => Blob::Single(s.to_str().unwrap().to_string()),
                Value::Table(t) => {
                    let mut pieces = Vec::new();
                    for i in 1..=t.raw_len() {
                        pieces.push(t.get::<String>(i).unwrap());
                    }
                    Blob::Multi(pieces)
                }
                _ => panic!("unexpected blob value"),
            }
        };
        let orig_tiles_tbl: Table = orig.get("tiles").unwrap();
        let mut tiles = BTreeMap::new();
        for pair in orig_tiles_tbl.pairs::<usize, Value>() {
            let (k, v) = pair.unwrap();
            tiles.insert(((k % 64) as i32, (k / 64) as i32), read_blob_val(v));
        }
        let orig_det_tbl: Table = orig.get("detail").unwrap();
        let mut details_by_key: BTreeMap<usize, String> = BTreeMap::new();
        for pair in orig_det_tbl.pairs::<usize, String>() {
            let (k, v) = pair.unwrap();
            details_by_key.insert(k, v);
        }
        let mut detail_pieces: BTreeMap<(i32, i32), Vec<String>> = BTreeMap::new();
        for (&k, v) in &details_by_key {
            let tk = k % 4096;
            detail_pieces
                .entry(((tk % 64) as i32, (tk / 64) as i32))
                .or_default()
                .push(v.clone());
        }
        let detail_blobs: BTreeMap<(i32, i32), Blob> = detail_pieces
            .into_iter()
            .map(|(k, ps)| {
                let b = if ps.len() == 1 {
                    Blob::Single(ps.into_iter().next().unwrap())
                } else {
                    Blob::Multi(ps)
                };
                (k, b)
            })
            .collect();
        let places_raw = header.split_once('\n').map(|(_, r)| r.to_string());
        let head = PackHead {
            reach: read_blob_val(orig.get("reach").unwrap()),
            drops: read_blob_val(orig.get("drops").unwrap()),
            components: 0,
            polygons: 0,
            marks,
            detail: detail_blobs,
            places: None,
            places_raw,
        };
        let mut files = pack::sources(m, &tiles, &head).unwrap();
        let main_name = pack::addon_name(m, None);
        let main_files = files.remove(&main_name).unwrap();
        let map_lua = main_files
            .iter()
            .find(|(n, _)| n == "Map.lua")
            .unwrap()
            .1
            .clone();
        assert!(map_lua.len() <= pack::FILE);
        lua.load("WC.Travel.Maps={}").exec().unwrap();
        lua.load(&map_lua).set_name("Map.lua").exec().unwrap();
        let new_m: Table = lua.load(format!("return WC.Travel.Maps[{m}]")).eval().unwrap();
        assert_eq!(new_m.get::<String>("dataset").unwrap(), orig_dataset);
        for i in 1..=files.len() {
            let pname = pack::addon_name(m, Some(i));
            let pfiles = &files[&pname];
            let toc = &pfiles.iter().find(|(n, _)| n.ends_with(".toc")).unwrap().1;
            let text = &pfiles.iter().find(|(n, _)| n == "Tiles.lua").unwrap().1;
            assert!(toc.contains("## Group: WowCompanion\n"));
            assert!(toc.contains(&format!("## Dependencies: {main_name}\n")));
            assert!(text.len() <= pack::FILE);
            lua.load(text.as_str()).set_name("Tiles.lua").exec().unwrap();
        }

        // Read 4 sampled ADTs in Lua and compare with pack::unpack_tile + GroundRead in slices
        lua.load("WC.Travel.Game.Inflate = function(s) return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), 1) end")
            .exec()
            .unwrap();
        let d_tbl: Table = lua
            .load(format!("local T = WC.Travel local d repeat d = T.WalkMaps({m}) until d ~= true return d"))
            .eval()
            .unwrap();
        assert_eq!(d_tbl.get::<mlua::String>("partOf").unwrap().as_bytes().len(), 8192);
        assert_eq!(d_tbl.get::<mlua::String>("dropBytes").unwrap().as_bytes(), head.drops.decode().unwrap());

        keys.sort_unstable();
        let step = (keys.len() / 4).max(1);
        for &key in keys.iter().step_by(step).take(4) {
            let blob = &tiles[&((key % 64) as i32, (key / 64) as i32)];
            let u = pack::unpack_tile(&blob.decode().unwrap(), marks).unwrap();
            let l_adt = lua_adt(&lua, m, key);
            assert_eq!(l_adt.get::<usize>("nv").unwrap(), u.verts.len());
            assert_eq!(l_adt.get::<usize>("np").unwrap(), u.polys.len());
            assert_eq!(l_adt.get::<usize>("nd").unwrap(), u.drops.len());
            let base: i64 = l_adt.get("base").unwrap();
            let vx: Table = l_adt.get("vx").unwrap();
            let vh: Table = l_adt.get("vh").unwrap();
            let vz: Table = l_adt.get("vz").unwrap();
            for i in 0..u.verts.len() {
                let got = [
                    vx.get::<i32>(i + 1).unwrap(),
                    (vh.get::<i64>(i + 1).unwrap() - base) as i32,
                    vz.get::<i32>(i + 1).unwrap(),
                ];
                assert_eq!(got, u.verts[i]);
            }
            let (gk, _, _, slices) = ground_read(&lua, m, key, Some(1), None);
            assert_eq!(gk.len(), 128 * 128);
            assert!(slices > 4);
        }
    }
}

// Point location's edge rule is exact (orient2d): a point any distance outside an edge is outside it, one on it is held,
// whatever the edge's length, with no allowance.
#[test]
fn the_edge_rule_has_no_allowance() {
    let root = checkout();
    let lua = places::lua_runtime().unwrap();
    lua.load("WC = { Travel = {} } function WC.Slice() end function WC.Saved(_, g) _G[g] = _G[g] or {} end InCombatLockdown = function() return false end").exec().unwrap();
    let walk_src = std::fs::read(root.join("addon/WowCompanion_Travel/Walk.lua")).unwrap();
    lua.load(&walk_src).set_name("Walk.lua").exec().unwrap();
    lua.load(
        r#"
        local holds = WC.Travel.Mesh.holds
        -- a long thin triangle and a square (cells), wound as Recast winds them
        local A = { pn = { 3, 4 }, pv = { 1, 3, 2, 0, 0, 0, 4, 5, 6, 7, 0, 0 },
            vx = { 0, 1023, 1021, 0, 0, 10, 10 }, vz = { 0, 1022, 1021, 0, 10, 10, 0 } }
        local function on(t) return 10 * t end
        for _, d in ipairs({ 1e-3, 1e-6, 1e-9, 1e-12, 2 ^ -40 }) do
            assert(not holds(A, 2, on(.5), -d), "a point " .. d .. " cells outside an edge held")
            assert(holds(A, 2, on(.5), d), "a point " .. d .. " cells inside an edge not held")
        end
        assert(holds(A, 2, 5, 0) and holds(A, 2, 0, 0) and holds(A, 2, 10, 10), "a point on an edge or a corner not held")
        -- on the triangle's long edge from (0, 0) to (1023, 1022): (1023 k, 1022 k) exactly, and the doubles either side
        for _, k in ipairs({ 1 / 4, 1 / 2, 3 / 4 }) do
            local x, z = 1023 * k, 1022 * k
            assert(holds(A, 1, x, z), "a point on the long edge not held")
            local side = {}
            for _, dz in ipairs({ z + z * 2 ^ -52, z - z * 2 ^ -52 }) do side[#side + 1] = holds(A, 1, x, dz) end
            assert(side[1] ~= side[2], "the doubles either side of the long edge on one side")
        end
        "#,
    )
    .exec()
    .unwrap();
}
