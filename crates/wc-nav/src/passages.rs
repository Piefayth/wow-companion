//! Swept-body verification for shipped passages and surveys, ported from `tools/test_passages.py`.
use anyhow::{Result, bail, ensure};
use mlua::Table;
use sha2::{Digest, Sha256};
use std::path::Path;

use crate::bake::{self, A_GROUND, BakeContext, CH, HEIGHT, RADIUS, SLOPE, STEP};
use crate::geometry::{TILE, Tri64};
use crate::harness::{plan_replay_runtime, ramp, wall};

#[derive(Clone, Debug)]
pub struct Stop {
    pub c: i32,
    pub x: f64,
    pub y: f64,
    pub z: f64,
}

#[derive(Clone, Debug)]
pub struct Link {
    pub stops: Vec<Stop>,
    pub half_width: f64,
    pub rise_from: Option<f64>,
    pub motion: Option<String>,
}

fn clip(points: &[[f64; 3]], distance: impl Fn([f64; 3]) -> f64) -> Vec<[f64; 3]> {
    let mut out = Vec::new();
    let n = points.len();
    if n == 0 {
        return out;
    }
    for i in 0..n {
        let a = points[i];
        let b = points[(i + 1) % n];
        let u = distance(a);
        let v = distance(b);
        if u >= 0.0 {
            out.push(a);
        }
        if (u < 0.0) != (v < 0.0) {
            let t = u / (u - v);
            out.push([
                a[0] + (b[0] - a[0]) * t,
                a[1] + (b[1] - a[1]) * t,
                a[2] + (b[2] - a[2]) * t,
            ]);
        }
    }
    out
}

fn clip2(points: &[[f64; 2]], distance: impl Fn([f64; 2]) -> f64) -> Vec<[f64; 2]> {
    let mut out = Vec::new();
    let n = points.len();
    if n == 0 {
        return out;
    }
    for i in 0..n {
        let a = points[i];
        let b = points[(i + 1) % n];
        let u = distance(a);
        let v = distance(b);
        if u >= 0.0 {
            out.push(a);
        }
        if (u < 0.0) != (v < 0.0) {
            let t = u / (u - v);
            out.push([a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]);
        }
    }
    out
}

fn area2(points: &[[f64; 2]]) -> f64 {
    if points.len() < 3 {
        return 0.0;
    }
    let mut sum = 0.0;
    let p0 = points[0];
    for i in 1..(points.len() - 1) {
        let a = [points[i][0] - p0[0], points[i][1] - p0[1]];
        let b = [points[i + 1][0] - p0[0], points[i + 1][1] - p0[1]];
        sum += a[0] * b[1] - a[1] * b[0];
    }
    sum.abs() / 2.0
}

fn jump_sweep(
    tris: &[Tri64],
    areas: &[u8],
    a: &Stop,
    b: &Stop,
    length: f64,
    r: f64,
    basis: [[f64; 2]; 2],
    origin: [f64; 2],
) -> Result<()> {
    let peak = a.z.min(b.z) + STEP;
    let u = (peak - a.z).sqrt();
    let v = (peak - b.z).sqrt();
    let foot = |x: f64| {
        let s = (x / length).clamp(0.0, 1.0);
        peak - (u - (u + v) * s).powi(2)
    };
    let radius = RADIUS;
    let mut supports = std::collections::BTreeSet::new();
    for (&t, &kind) in tris.iter().zip(areas.iter()) {
        let max_z = t[0][2].max(t[1][2]).max(t[2][2]);
        if max_z < a.z.min(b.z) {
            continue;
        }
        let mut face = [[0.0f64; 3]; 3];
        for i in 0..3 {
            let dx = t[i][0] - origin[0];
            let dy = t[i][1] - origin[1];
            face[i] = [
                dx * basis[0][0] + dy * basis[0][1],
                dx * basis[1][0] + dy * basis[1][1],
                t[i][2],
            ];
        }
        let mut part = face.to_vec();
        for (i, (lo, hi)) in [(-radius, length + radius), (-r, r)].into_iter().enumerate() {
            part = clip(&clip(&part, |p| p[i] - lo), |p| hi - p[i]);
        }
        if part.is_empty() {
            continue;
        }
        let mut support = false;
        let e1x = face[1][0] - face[0][0];
        let e1y = face[1][1] - face[0][1];
        let e2x = face[2][0] - face[0][0];
        let e2y = face[2][1] - face[0][1];
        let det = e1x * e2y - e1y * e2x;
        if kind == A_GROUND && det != 0.0 {
            for (idx, (x, z)) in [(0.0, a.z), (length, b.z)].into_iter().enumerate() {
                let rx = x - face[0][0];
                let ry = 0.0 - face[0][1];
                let uu = (rx * e2y - ry * e2x) / det;
                let vv = (e1x * ry - e1y * rx) / det;
                if uu >= 0.0 && vv >= 0.0 && uu + vv <= 1.0 {
                    let fz = face[0][2] + uu * (face[1][2] - face[0][2]) + vv * (face[2][2] - face[0][2]);
                    if (fz - z).abs() < 1e-5 {
                        support = true;
                        supports.insert(idx);
                    }
                }
            }
        }
        let allowance = if support {
            r * SLOPE.to_radians().tan()
        } else {
            0.0
        };
        for edge in [radius, length - radius] {
            for side in [-1.0, 1.0] {
                for p in clip(&part, |p| side * (p[0] - edge)) {
                    ensure!(
                        p[2] <= foot(p[0] - radius).min(foot(p[0] + radius)) + allowance,
                        "jump obstructed"
                    );
                }
            }
        }
    }
    ensure!(supports.len() == 2, "missing takeoff or landing");
    Ok(())
}

pub type TriProvider<'a> = &'a dyn Fn(u32, i32, i32) -> Result<(Vec<Tri64>, Vec<u8>, Vec<Tri64>)>;

pub fn check_link(link: &Link, triangles: Option<TriProvider<'_>>) -> Result<()> {
    ensure!(link.stops.len() == 2, "expected 2 stops");
    let a = &link.stops[0];
    let b = &link.stops[1];
    ensure!(a.c == b.c, "stops must share continent");
    let s = [a.x, a.y];
    let e = [b.x, b.y];
    let length = ((e[0] - s[0]).powi(2) + (e[1] - s[1]).powi(2)).sqrt();
    ensure!(length > 0.0 && link.half_width >= 0.0, "invalid length or halfWidth");
    let u = [(e[0] - s[0]) / length, (e[1] - s[1]) / length];
    let basis = [u, [-u[1], u[0]]];
    let r = RADIUS + link.half_width;
    let bounds = [(-r, length + r), (-r, r)];
    let box2 = [[-r, -r], [length + r, -r], [length + r, r], [-r, r]];
    let mut world = [[0.0f64; 2]; 4];
    for i in 0..4 {
        world[i] = [
            s[0] + box2[i][0] * basis[0][0] + box2[i][1] * basis[1][0],
            s[1] + box2[i][0] * basis[0][1] + box2[i][1] * basis[1][1],
        ];
    }
    let ty = 31 - (world[0][0] / TILE).floor() as i32;
    let tx = 31 - (world[0][1] / TILE).floor() as i32;
    for w in &world {
        ensure!(
            31 - (w[0] / TILE).floor() as i32 == ty && 31 - (w[1] / TILE).floor() as i32 == tx,
            "swept box crosses ADT border"
        );
    }
    if let Some(rf) = link.rise_from {
        ensure!(0.0 < rf && rf < length, "riseFrom out of range");
    }
    let rise_from = link.rise_from.unwrap_or(0.0);
    let slope = (b.z - a.z) / (length - rise_from);
    ensure!(slope.abs() <= SLOPE.to_radians().tan(), "slope");
    let is_leap = link.motion.as_deref() == Some("leap");
    if is_leap {
        ensure!((a.z - b.z).abs() < STEP, "leap vertical delta >= STEP");
    }
    let Some(provider) = triangles else {
        return Ok(());
    };
    let (mut t_all, mut a_all, liquid) = provider(a.c as u32, tx, ty)?;
    if is_leap {
        let nl = liquid.len();
        t_all.extend(liquid);
        a_all.extend(std::iter::repeat_n(0u8, nl));
    }
    let wmin_x = world.iter().map(|w| w[0]).fold(f64::INFINITY, f64::min);
    let wmax_x = world.iter().map(|w| w[0]).fold(f64::NEG_INFINITY, f64::max);
    let wmin_y = world.iter().map(|w| w[1]).fold(f64::INFINITY, f64::min);
    let wmax_y = world.iter().map(|w| w[1]).fold(f64::NEG_INFINITY, f64::max);
    let z_lo = a.z.min(b.z) - STEP;
    let z_hi = a.z.max(b.z) + HEIGHT + STEP;

    let mut t_mask = Vec::new();
    let mut a_mask = Vec::new();
    for (t, kind) in t_all.into_iter().zip(a_all.into_iter()) {
        let min_x = t[0][0].min(t[1][0]).min(t[2][0]);
        let min_y = t[0][1].min(t[1][1]).min(t[2][1]);
        let min_z = t[0][2].min(t[1][2]).min(t[2][2]);
        let max_x = t[0][0].max(t[1][0]).max(t[2][0]);
        let max_y = t[0][1].max(t[1][1]).max(t[2][1]);
        let max_z = t[0][2].max(t[1][2]).max(t[2][2]);
        if min_x <= wmax_x
            && min_y <= wmax_y
            && min_z <= z_hi
            && max_x >= wmin_x
            && max_y >= wmin_y
            && max_z >= z_lo
        {
            t_mask.push(t);
            a_mask.push(kind);
        }
    }

    if is_leap {
        return jump_sweep(&t_mask, &a_mask, a, b, length, r, basis, s);
    }

    let tolerance = if link.rise_from.is_some() {
        STEP / 2.0
    } else {
        CH
    };
    let mut uncovered: Vec<Vec<[f64; 2]>> = vec![box2.to_vec()];
    let mut min_h = f64::INFINITY;
    let mut max_h = f64::NEG_INFINITY;
    for (t, kind) in t_mask.into_iter().zip(a_mask.into_iter()) {
        let mut lt = [[0.0f64; 3]; 3];
        for i in 0..3 {
            let dx = t[i][0] - s[0];
            let dy = t[i][1] - s[1];
            lt[i] = [
                dx * basis[0][0] + dy * basis[0][1],
                dx * basis[1][0] + dy * basis[1][1],
                t[i][2],
            ];
        }
        let mut part = lt.to_vec();
        for (i, (lo, hi)) in bounds.into_iter().enumerate() {
            part = clip(&clip(&part, |p| p[i] - lo), |p| hi - p[i]);
        }
        if part.is_empty() {
            continue;
        }
        let zs: Vec<f64> = part.iter().map(|p| p[2]).collect();
        if let Some(rf) = link.rise_from {
            let mut p1 = clip(&part, |p| p[0] - rf);
            let p2 = clip(&part, |p| rf - p[0]);
            p1.extend(p2);
            part = p1;
        }
        let offsets: Vec<f64> = part
            .iter()
            .map(|p| p[2] - a.z - slope * (p[0] - rise_from).max(0.0))
            .collect();
        let min_off = offsets.iter().copied().fold(f64::INFINITY, f64::min);
        let max_off = offsets.iter().copied().fold(f64::NEG_INFINITY, f64::max);
        if min_off > HEIGHT + tolerance || max_off < -tolerance {
            continue;
        }
        let max_abs = offsets.iter().map(|v| v.abs()).fold(0.0f64, f64::max);
        ensure!(kind == A_GROUND && max_abs <= tolerance, "blocked");
        for z in zs {
            min_h = min_h.min(z);
            max_h = max_h.max(z);
        }
        let mut rest = Vec::new();
        for mut poly in uncovered {
            for k in 0..3 {
                let v = lt[k];
                let w = lt[(k + 1) % 3];
                let side = |p: [f64; 2]| (w[0] - v[0]) * (p[1] - v[1]) - (w[1] - v[1]) * (p[0] - v[0]);
                let outside = clip2(&poly, |p| -side(p));
                if area2(&outside) > 0.0 {
                    rest.push(outside);
                }
                poly = clip2(&poly, side);
            }
        }
        uncovered = rest;
    }
    let missing: f64 = uncovered.iter().map(|p| area2(p)).sum();
    ensure!(missing.abs() <= 1e-12, "missing floor ({missing})");
    if min_h.is_finite() {
        println!(
            "Clear {:.3} yd x {:.3} yd swept rectangle; floor {:.4}..{:.4} yd",
            length + 2.0 * r,
            2.0 * r,
            min_h,
            max_h
        );
    }
    Ok(())
}

pub fn synthetic() -> Result<()> {
    let sweep = |faces: Vec<Tri64>, rise: f64, failure: Option<&str>, motion: Option<&str>| -> Result<()> {
        let link = Link {
            stops: vec![
                Stop { c: 1, x: 10.0, y: 10.0, z: 0.0 },
                Stop { c: 1, x: 14.0, y: 10.0, z: rise },
            ],
            half_width: 0.5,
            rise_from: None,
            motion: motion.map(str::to_string),
        };
        let provider = |_: u32, _: i32, _: i32| {
            Ok((faces.clone(), vec![A_GROUND; faces.len()], Vec::new()))
        };
        let res = check_link(&link, Some(&provider));
        match (res, failure) {
            (Ok(()), None) => Ok(()),
            (Ok(()), Some(f)) => bail!("expected failure '{f}' but succeeded"),
            (Err(e), None) => Err(e),
            (Err(e), Some(f)) => {
                ensure!(e.to_string().contains(f), "expected '{f}' in error: {e}");
                Ok(())
            }
        }
    };

    let left = ramp(9.0, 12.0, 9.0, 11.0, 0.0, 0.0);
    let right = ramp(12.0, 15.0, 9.0, 11.0, 0.0, 0.0);
    let mut gap = ramp(9.0, 11.0, 9.0, 11.0, 0.0, 0.0);
    gap.extend(ramp(13.0, 15.0, 9.0, 11.0, 0.0, 0.0));
    sweep(gap.clone(), 0.0, None, Some("leap"))?;
    let mut gap_wall = gap;
    gap_wall.extend(wall(12.0, 9.0, 11.0, 0.0, 2.0));
    sweep(gap_wall, 0.0, Some("jump obstructed"), Some("leap"))?;
    sweep(left.clone(), 0.0, Some("missing takeoff"), Some("leap"))?;
    let mut lr = left.clone();
    lr.extend(right);
    sweep(lr.clone(), 0.0, None, None)?;
    let mut lr_wall = lr.clone();
    lr_wall.extend(wall(12.0, 10.6, 11.0, 0.0, 2.0));
    sweep(lr_wall, 0.0, Some("blocked"), None)?;
    sweep(left.clone(), 0.0, Some("missing floor"), None)?;
    let mut left_gap = left;
    left_gap.extend(ramp(12.01, 15.0, 9.0, 11.0, 0.0, 0.0));
    sweep(left_gap, 0.0, Some("missing floor"), None)?;
    sweep(lr, 5.0, Some("slope"), None)?;
    sweep(ramp(9.0, 15.0, 9.0, 11.0, 0.0, 1.25), 1.0, None, None)?;
    Ok(())
}

fn read_link(t: &Table) -> Result<Link> {
    let stops_tbl: Table = t.get("stops")?;
    let mut stops = Vec::new();
    for i in 1..=stops_tbl.raw_len() {
        let s: Table = stops_tbl.get(i)?;
        stops.push(Stop {
            c: s.get("c")?,
            x: s.get("x")?,
            y: s.get("y")?,
            z: s.get("z")?,
        });
    }
    let half_width: Option<f64> = t.get("halfWidth")?;
    let rise_from: Option<f64> = t.get("riseFrom")?;
    let motion: Option<String> = t.get("motion")?;
    Ok(Link {
        stops,
        half_width: half_width.unwrap_or(0.0),
        rise_from,
        motion,
    })
}

pub fn check_all(checkout: &Path, local_geometry: bool) -> Result<usize> {
    synthetic()?;
    let lua = plan_replay_runtime(checkout, 60.0)?;
    let data: Table = lua.load("return WC.Travel.Data").eval()?;
    let passages: Table = data.get("passages")?;
    let surveys: Table = data.get("surveys")?;
    let mut links = Vec::new();
    for pair in passages.pairs::<mlua::Value, Table>() {
        let (_, t) = pair?;
        links.push(read_link(&t)?);
    }
    let n_passages = links.len();
    for pair in surveys.pairs::<mlua::Value, Table>() {
        let (_, t) = pair?;
        links.push(read_link(&t)?);
    }
    let n_surveys = links.len() - n_passages;
    ensure!(n_passages > 0 && n_surveys > 0, "expected passages and surveys");

    if local_geometry {
        let ctx = BakeContext::open(checkout)?;
        let provider = |c: u32, tx: i32, ty: i32| {
            let inp = ctx.inputs(c, tx, ty)?;
            Ok((inp.tris, inp.area, inp.liq))
        };
        for link in &links {
            check_link(link, Some(&provider))?;
        }
        let src = checkout.join("addon").join("WowCompanion_Travel");
        let mut h = Sha256::new();
        for f in ["Travel.lua", "TravelData.lua"] {
            h.update(std::fs::read(src.join(f))?);
        }
        let mut hex = String::with_capacity(64);
        for b in h.finalize() {
            use std::fmt::Write;
            let _ = write!(hex, "{b:02x}");
        }
        println!(
            "Local geometry certified {} {} {hex}",
            ctx.storage.version,
            bake::settings_hash(&ctx.storage.input_key)
        );
    } else {
        for link in &links {
            check_link(link, None)?;
        }
    }

    lua.load(
        r#"
        local T, hold = WC.Travel, {}
        for _, link in pairs(WC.Travel.Data.surveys) do
            local a, b = unpack(link.stops)
            while not T.Load(a.c, a.x, a.y, hold) do end
            local at = assert(T.Locate(a.c, a.x, a.y, a.z))
            for _, p in ipairs(link.stops) do
                local node = assert(T.Locate(p.c, p.x, p.y, p.z))
                assert(not at.off and not node.off and at.a == node.a and at.p == node.p)
            end
            local other = T.Locate(b.c, b.x, b.y, b.z + 10)
            assert(not other or other.off or other.p ~= at.p)
        end
        "#,
    )
    .exec()?;
    Ok(links.len())
}
