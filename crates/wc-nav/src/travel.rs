//! Travel facts from the game client's DB2 tables and EG Link's timed flights,
//! writing `addon/WowCompanion_Travel/TravelData.lua` and `LICENSE-DATA.txt`.
//! Ported from `tools/nav/travel.py`.
use anyhow::{Context, Result, ensure};
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::path::Path;

use crate::{env, gamedata};

pub const TELEPORT: u32 = 1; // TaxiPathNode.Flags: transport moved to next point
pub const STOP: u32 = 2; // TaxiPathNode.Flags: transport waits here, Delay seconds
pub const DIRECT: f64 = 1.5; // seconds off client track -> separate server track
pub const TRACK: f64 = 5.0; // yards: Douglas-Peucker simplification tolerance
pub const EGLINK_COMMIT: &str = "d74e924305bd6b602a99ee6973e0d3b0c6b6ea89";

#[derive(Clone, Debug)]
pub struct TaxiNode {
    pub c: i32,
    pub x: f64,
    pub y: f64,
    pub z: f64,
    pub side: Option<&'static str>,
    pub name: String,
}

#[derive(Clone, Debug)]
pub struct Flight {
    pub yards: f64,
    pub cost: i64,
    pub track: Vec<[f64; 3]>,
    pub second: [f64; 3],
    pub penult: [f64; 3],
    pub seconds: Option<i64>,
    pub players: Option<i64>,
}

#[derive(Clone, Debug)]
pub struct TransportLeg {
    pub c: i32,
    pub yards: f64,
    pub points: Vec<[f64; 3]>,
}

#[derive(Clone, Debug)]
pub struct TransportStop {
    pub c: i32,
    pub at: [f64; 3],
    pub wait: i64,
    pub next_yards: f64,
}

#[derive(Clone, Debug)]
pub struct Transport {
    pub legs: Vec<TransportLeg>,
    pub stops: Vec<TransportStop>,
}

#[derive(Clone, Debug)]
pub struct Lift {
    pub period: i64,
    pub frames: Vec<(i64, f64, f64, f64)>,
}

#[derive(Clone, Debug)]
pub struct Entrance {
    pub c: i32,
    pub x: f64,
    pub y: f64,
    pub name: String,
}

#[derive(Clone, Debug)]
pub struct Poi {
    pub c: i32,
    pub x: f64,
    pub y: f64,
    pub z: f64,
    pub name: String,
}

#[derive(Clone, Debug)]
pub struct TravelData {
    pub build: String,
    pub speed: f64,
    pub nodes: BTreeMap<i32, TaxiNode>,
    pub flights: BTreeMap<i32, BTreeMap<i32, Flight>>,
    pub transports: BTreeMap<i32, Transport>,
    pub lifts: BTreeMap<i32, Lift>,
    pub entrances: BTreeMap<i32, Entrance>,
    pub pois: BTreeMap<i32, Poi>,
}

#[inline]
fn dist3(a: [f64; 3], b: [f64; 3]) -> f64 {
    let dx = b[0] - a[0];
    let dy = b[1] - a[1];
    let dz = b[2] - a[2];
    (dx * dx + dy * dy + dz * dz).sqrt()
}

fn path_length(pts: &[[f64; 3]]) -> f64 {
    pts.windows(2).map(|w| dist3(w[0], w[1])).sum()
}

/// Douglas-Peucker simplification over (x, y, z) matching `travel.simplify`.
pub fn simplify(pts: &[[f64; 3]], tol: f64) -> Vec<[f64; 3]> {
    if pts.len() < 3 {
        return pts.to_vec();
    }
    let mut keep = vec![false; pts.len()];
    keep[0] = true;
    keep[pts.len() - 1] = true;
    let mut stack = vec![(0usize, pts.len() - 1)];
    while let Some((a, b)) = stack.pop() {
        let pa = pts[a];
        let pb = pts[b];
        let ab = [pb[0] - pa[0], pb[1] - pa[1], pb[2] - pa[2]];
        let n_raw = (ab[0] * ab[0] + ab[1] * ab[1] + ab[2] * ab[2]).sqrt();
        let n = if n_raw == 0.0 { 1e-9 } else { n_raw };
        let n2 = n * n;
        let mut far = -1.0f64;
        let mut at = None;
        for k in (a + 1)..b {
            let ap = [pts[k][0] - pa[0], pts[k][1] - pa[1], pts[k][2] - pa[2]];
            let t = ((ap[0] * ab[0] + ap[1] * ab[1] + ap[2] * ab[2]) / n2).clamp(0.0, 1.0);
            let proj = [pa[0] + t * ab[0], pa[1] + t * ab[1], pa[2] + t * ab[2]];
            let d = dist3(pts[k], proj);
            if d > far {
                far = d;
                at = Some(k);
            }
        }
        if far > tol {
            let mid = at.unwrap();
            keep[mid] = true;
            stack.push((a, mid));
            stack.push((mid, b));
        }
    }
    pts.iter()
        .zip(keep)
        .filter_map(|(&p, k)| if k { Some(p) } else { None })
        .collect()
}

fn bkey(b: &str) -> Vec<i64> {
    b.split('.').map(|p| p.parse::<i64>().unwrap_or(0)).collect()
}

/// Read EG Link's combined flight routes directly from the local cached dataset (`%LOCALAPPDATA%\wow-companion\data\eglink\<commit>\`).
pub fn eglink_routes() -> Result<Vec<(Vec<i32>, Option<i64>, i64)>> {
    let base = env::home_dir()
        .join("data")
        .join("eglink")
        .join(EGLINK_COMMIT);
    let idx_path = base.join("data").join("index.json");
    let idx_val: serde_json::Value = serde_json::from_slice(
        &std::fs::read(&idx_path).with_context(|| format!("read {}", idx_path.display()))?,
    )?;
    let builds_obj = idx_val["products"]["wowf"]
        .as_object()
        .context("missing products.wowf in eglink index.json")?;
    let mut builds: Vec<String> = builds_obj.keys().cloned().collect();
    builds.sort_by_key(|b| bkey(b));

    #[derive(Default)]
    struct Acc {
        seconds: BTreeMap<i64, i64>,
        hops: Vec<i32>,
        sources: i64,
    }
    let mut route_map: BTreeMap<i32, BTreeMap<i32, Acc>> = BTreeMap::new();

    for b in builds {
        if builds_obj[&b].get("flights").is_none() {
            continue;
        }
        let fp = base.join("data").join("wowf").join(&b).join("flights.json");
        let val: serde_json::Value = serde_json::from_slice(
            &std::fs::read(&fp).with_context(|| format!("read {}", fp.display()))?,
        )?;
        let Some(routes) = val.get("routes").and_then(|v| v.as_object()) else {
            continue;
        };
        for (key, v) in routes {
            let Some((a_s, b_s)) = key.split_once('>') else {
                continue;
            };
            let (Ok(a), Ok(b2)) = (a_s.parse::<i32>(), b_s.parse::<i32>()) else {
                continue;
            };
            let r = route_map.entry(a).or_default().entry(b2).or_default();
            if let Some(secs) = v.get("seconds").and_then(|s| s.as_object()) {
                for (sec_s, n_v) in secs {
                    if let (Ok(sec), Some(n)) = (sec_s.parse::<i64>(), n_v.as_i64()) {
                        *r.seconds.entry(sec).or_insert(0) += n;
                    }
                }
            }
            if let Some(hops) = v.get("hops").and_then(|h| h.as_array()) {
                if !hops.is_empty() {
                    r.hops = hops
                        .iter()
                        .filter_map(|x| x.as_i64().map(|v| v as i32))
                        .collect();
                }
            }
            if let Some(src) = v.get("sources").and_then(|s| s.as_i64()) {
                if src > r.sources {
                    r.sources = src;
                }
            }
        }
    }

    let mut out = Vec::new();
    for (_a, tos) in route_map {
        for (_b2, r) in tos {
            if !r.hops.is_empty() {
                let sec = r
                    .seconds
                    .iter()
                    .max_by(|(s1, c1), (s2, c2)| c1.cmp(c2).then_with(|| s2.cmp(s1)))
                    .map(|(&s, _)| s);
                out.push((r.hops, sec, r.sources));
            }
        }
    }
    Ok(out)
}

fn median(mut vals: Vec<f64>) -> f64 {
    vals.sort_by(|a, b| a.total_cmp(b));
    let n = vals.len();
    if n % 2 == 1 {
        vals[n / 2]
    } else {
        (vals[n / 2 - 1] + vals[n / 2]) / 2.0
    }
}

pub fn build(build_str: &str) -> Result<TravelData> {
    // TaxiNodes
    let tn = gamedata::load_table(build_str, "TaxiNodes")?;
    let (id_c, cid_c, x_c, y_c, z_c, m0_c, m1_c, name_c) = (
        tn.col("ID")?,
        tn.col("ContinentID")?,
        tn.col("Pos_0")?,
        tn.col("Pos_1")?,
        tn.col("Pos_2")?,
        tn.col("MountCreatureID_0")?,
        tn.col("MountCreatureID_1")?,
        tn.col("Name_lang")?,
    );
    let mut nodes: BTreeMap<i32, TaxiNode> = BTreeMap::new();
    for r in &tn.rows {
        let id: i32 = tn.get(r, id_c).parse()?;
        let h = tn.get(r, m0_c) != "0";
        let a = tn.get(r, m1_c) != "0";
        let side = match (a, h) {
            (true, false) => Some("A"),
            (false, true) => Some("H"),
            (true, true) => Some("B"),
            (false, false) => None,
        };
        nodes.insert(
            id,
            TaxiNode {
                c: tn.get(r, cid_c).parse()?,
                x: tn.get(r, x_c).parse()?,
                y: tn.get(r, y_c).parse()?,
                z: tn.get(r, z_c).parse()?,
                side,
                name: tn.get(r, name_c).to_string(),
            },
        );
    }

    // TaxiPathNode
    #[derive(Clone, Copy)]
    struct PathNodeRow {
        node_idx: i32,
        c: i32,
        pt: [f64; 3],
        flags: u32,
        delay: i64,
    }
    let tpn = gamedata::load_table(build_str, "TaxiPathNode")?;
    let (pid_c, idx_c, c_c, l0_c, l1_c, l2_c, fl_c, del_c) = (
        tpn.col("PathID")?,
        tpn.col("NodeIndex")?,
        tpn.col("ContinentID")?,
        tpn.col("Loc_0")?,
        tpn.col("Loc_1")?,
        tpn.col("Loc_2")?,
        tpn.col("Flags")?,
        tpn.col("Delay")?,
    );
    let mut points: HashMap<i32, Vec<PathNodeRow>> = HashMap::new();
    for r in &tpn.rows {
        let pid: i32 = tpn.get(r, pid_c).parse()?;
        points.entry(pid).or_default().push(PathNodeRow {
            node_idx: tpn.get(r, idx_c).parse()?,
            c: tpn.get(r, c_c).parse()?,
            pt: [
                tpn.get(r, l0_c).parse()?,
                tpn.get(r, l1_c).parse()?,
                tpn.get(r, l2_c).parse()?,
            ],
            flags: tpn.get(r, fl_c).parse()?,
            delay: tpn.get(r, del_c).parse()?,
        });
    }
    for list in points.values_mut() {
        list.sort_by_key(|r| r.node_idx);
    }

    // TaxiPath
    let tp = gamedata::load_table(build_str, "TaxiPath")?;
    let (id_c, from_c, to_c, cost_c) = (
        tp.col("ID")?,
        tp.col("FromTaxiNode")?,
        tp.col("ToTaxiNode")?,
        tp.col("Cost")?,
    );
    let mut flights: BTreeMap<i32, BTreeMap<i32, Flight>> = BTreeMap::new();
    let mut transports: BTreeMap<i32, Transport> = BTreeMap::new();
    for r in &tp.rows {
        let pid: i32 = tp.get(r, id_c).parse()?;
        let a: i32 = tp.get(r, from_c).parse()?;
        let b: i32 = tp.get(r, to_c).parse()?;
        let cost: i64 = tp.get(r, cost_c).parse()?;
        let Some(rows) = points.get(&pid) else {
            continue;
        };
        if rows.is_empty() {
            continue;
        }
        if rows.iter().any(|p| (p.flags & STOP) != 0) {
            let mut legs: Vec<TransportLeg> = Vec::new();
            let mut stops_with_row: Vec<(TransportStop, usize)> = Vec::new();
            let mut leg_of: Vec<usize> = Vec::with_capacity(rows.len());
            let mut moved = false;
            for p in rows {
                if moved || legs.is_empty() || legs.last().unwrap().c != p.c {
                    legs.push(TransportLeg {
                        c: p.c,
                        yards: 0.0,
                        points: Vec::new(),
                    });
                }
                legs.last_mut().unwrap().points.push(p.pt);
                if (p.flags & STOP) != 0 {
                    stops_with_row.push((
                        TransportStop {
                            c: p.c,
                            at: p.pt,
                            wait: p.delay,
                            next_yards: 0.0,
                        },
                        leg_of.len(),
                    ));
                }
                leg_of.push(legs.len() - 1);
                moved = (p.flags & TELEPORT) != 0;
            }
            if stops_with_row.len() < 2 {
                continue;
            }
            let mut sailed = Vec::with_capacity(rows.len());
            for i in 0..(rows.len() - 1) {
                if leg_of[i] == leg_of[i + 1] {
                    sailed.push(dist3(rows[i].pt, rows[i + 1].pt));
                } else {
                    sailed.push(0.0);
                }
            }
            sailed.push(0.0);

            let at: Vec<usize> = stops_with_row.iter().map(|&(_, r)| r).collect();
            let mut stops: Vec<TransportStop> = stops_with_row.into_iter().map(|(s, _)| s).collect();
            for si in 0..stops.len() {
                let start = at[si];
                let end = at[(si + 1) % stops.len()];
                let sum: f64 = if start < end {
                    sailed[start..end].iter().sum()
                } else {
                    sailed[start..].iter().sum::<f64>() + sailed[..end].iter().sum::<f64>()
                };
                stops[si].next_yards = (sum * 10.0).round_ties_even() / 10.0;
            }
            for (k, leg) in legs.iter_mut().enumerate() {
                leg.yards = sailed
                    .iter()
                    .zip(&leg_of)
                    .filter_map(|(&y, &of)| if of == k { Some(y) } else { None })
                    .sum();
                leg.points = simplify(&leg.points, TRACK);
            }
            transports.insert(pid, Transport { legs, stops });
            continue;
        }
        if a == b
            || !nodes.get(&a).is_some_and(|n| n.side.is_some())
            || !nodes.get(&b).is_some_and(|n| n.side.is_some())
        {
            continue;
        }
        let pts: Vec<[f64; 3]> = rows.iter().map(|p| p.pt).collect();
        flights.entry(a).or_default().insert(
            b,
            Flight {
                yards: path_length(&pts),
                cost,
                track: simplify(&pts, TRACK),
                second: pts[1],
                penult: pts[pts.len() - 2],
                seconds: None,
                players: None,
            },
        );
    }

    // EG Link timed direct flights
    let routes = eglink_routes()?;
    let mut speeds = Vec::new();
    let mut timed: Vec<(i32, i32, i64, i64)> = Vec::new();
    for (hops, sec_opt, src) in &routes {
        if let Some(t) = *sec_opt {
            if t != 0 && hops.len() == 2 {
                if let Some(f) = flights.get(&hops[0]).and_then(|m| m.get(&hops[1])) {
                    speeds.push(f.yards / (t as f64));
                    timed.push((hops[0], hops[1], t, *src));
                }
            }
        }
    }
    ensure!(!speeds.is_empty(), "no EG Link timed direct flights found");
    let speed = median(speeds);
    for (a, b, t, src) in timed {
        let f = flights.get_mut(&a).unwrap().get_mut(&b).unwrap();
        if (f.yards / speed - t as f64).abs() > DIRECT {
            f.seconds = Some(t);
            f.players = Some(src);
        }
    }

    let mut used = BTreeSet::new();
    for (&a, tos) in &flights {
        used.insert(a);
        for &b in tos.keys() {
            used.insert(b);
        }
    }
    nodes.retain(|k, _| used.contains(k));

    // TransportAnimation (lifts)
    let ta = gamedata::load_table(build_str, "TransportAnimation")?;
    let (tid_c, ti_c, p0_c, p1_c, p2_c) = (
        ta.col("TransportID")?,
        ta.col("TimeIndex")?,
        ta.col("Pos_0")?,
        ta.col("Pos_1")?,
        ta.col("Pos_2")?,
    );
    let mut lift_frames: BTreeMap<i32, Vec<(i64, f64, f64, f64)>> = BTreeMap::new();
    for r in &ta.rows {
        let tid: i32 = ta.get(r, tid_c).parse()?;
        lift_frames.entry(tid).or_default().push((
            ta.get(r, ti_c).parse()?,
            ta.get(r, p0_c).parse()?,
            ta.get(r, p1_c).parse()?,
            ta.get(r, p2_c).parse()?,
        ));
    }
    let mut lifts = BTreeMap::new();
    for (tid, mut frames) in lift_frames {
        frames.sort_by(|a, b| {
            a.0.cmp(&b.0)
                .then_with(|| a.1.total_cmp(&b.1))
                .then_with(|| a.2.total_cmp(&b.2))
                .then_with(|| a.3.total_cmp(&b.3))
        });
        let period = frames.iter().map(|f| f.0).max().unwrap_or(0);
        lifts.insert(tid, Lift { period, frames });
    }

    // Map (instance entrances)
    let mp = gamedata::load_table(build_str, "Map")?;
    let (id_c, it_c, cm_c, c0_c, c1_c, mn_c) = (
        mp.col("ID")?,
        mp.col("InstanceType")?,
        mp.col("CorpseMapID")?,
        mp.col("Corpse_0")?,
        mp.col("Corpse_1")?,
        mp.col("MapName_lang")?,
    );
    let mut entrances = BTreeMap::new();
    for r in &mp.rows {
        let it = mp.get(r, it_c);
        let cm = mp.get(r, cm_c);
        let c0 = mp.get(r, c0_c);
        let c1 = mp.get(r, c1_c);
        let name = mp.get(r, mn_c);
        if (it == "1" || it == "2")
            && !cm.is_empty()
            && cm != "-1"
            && !(c0 == "0" && c1 == "0")
            && !name.starts_with("<unused>")
        {
            let id: i32 = mp.get(r, id_c).parse()?;
            entrances.insert(
                id,
                Entrance {
                    c: cm.parse()?,
                    x: c0.parse()?,
                    y: c1.parse()?,
                    name: name.to_string(),
                },
            );
        }
    }

    // AreaPOI
    let ap = gamedata::load_table(build_str, "AreaPOI")?;
    let (id_c, cid_c, p0_c, p1_c, p2_c, nm_c) = (
        ap.col("ID")?,
        ap.col("ContinentID")?,
        ap.col("Pos_0")?,
        ap.col("Pos_1")?,
        ap.col("Pos_2")?,
        ap.col("Name_lang")?,
    );
    let mut pois = BTreeMap::new();
    for r in &ap.rows {
        let cid = ap.get(r, cid_c);
        let name = ap.get(r, nm_c);
        if (cid == "0" || cid == "1") && !name.is_empty() {
            let id: i32 = ap.get(r, id_c).parse()?;
            pois.insert(
                id,
                Poi {
                    c: cid.parse()?,
                    x: ap.get(r, p0_c).parse()?,
                    y: ap.get(r, p1_c).parse()?,
                    z: ap.get(r, p2_c).parse()?,
                    name: name.to_string(),
                },
            );
        }
    }

    Ok(TravelData {
        build: build_str.to_string(),
        speed: (speed * 100.0).round_ties_even() / 100.0,
        nodes,
        flights,
        transports,
        lifts,
        entrances,
        pois,
    })
}

pub const CREDIT: &str = "\
WoW Companion: Travel, its data
==============================

TravelData.lua is made by `wc-nav travel` (crates/wc-nav) in the WoW Companion repository from the game client's
own tables (World of Warcraft (c) Blizzard Entertainment: names, places and tracks are Blizzard's).

The flights' `speed`, and `seconds` and `players` where a flight is off its client track, are from Efficient
Games (https://efficient.games), licensed under CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/):
EG Link output for World of Warcraft: Forever, https://github.com/JIVESCORP/eg-link-output-wowf, at the
commit tools/data/eglink.py pins, every build combined as the Compendium's pack combines them. Changes
made: of each flight its players flew direct, the most often timed seconds and how many players' files
timed it; the speed is their median over the client's tracks.
";

fn fmt_num(v: f64) -> String {
    // Match Python `"%.2f" % v` (banker's rounding on ties to 2 decimal places) with trailing zeros stripped
    let scaled = (v * 100.0).round_ties_even() / 100.0;
    let s = format!("{scaled:.2}");
    let trimmed = s.trim_end_matches('0').trim_end_matches('.');
    if trimmed == "-0" {
        "-0".to_string()
    } else {
        trimmed.to_string()
    }
}

fn fmt_str(s: &str) -> String {
    format!("\"{}\"", s.replace('\\', "\\\\").replace('"', "\\\""))
}

fn fmt_flat3(pts: &[[f64; 3]]) -> String {
    let mut parts = Vec::with_capacity(pts.len() * 3);
    for p in pts {
        parts.push(fmt_num(p[0]));
        parts.push(fmt_num(p[1]));
        parts.push(fmt_num(p[2]));
    }
    format!("{{{}}}", parts.join(","))
}

fn fmt_frames(frames: &[(i64, f64, f64, f64)]) -> String {
    let mut parts = Vec::with_capacity(frames.len() * 4);
    for &(t, x, y, z) in frames {
        parts.push(t.to_string());
        parts.push(fmt_num(x));
        parts.push(fmt_num(y));
        parts.push(fmt_num(z));
    }
    format!("{{{}}}", parts.join(","))
}

pub fn render_lua(d: &TravelData) -> String {
    let mut out = vec![
        format!(
            "-- Generated by wc-nav travel (crates/wc-nav) from the game client's own tables (build {}) and EG Link's players' timed",
            d.build
        ),
        "-- flights (CC BY 4.0: LICENSE-DATA.txt); never edited by hand. What each table holds is Travel.lua's header.".to_string(),
        "-- dev-load: never (generated travel facts and their derived routes load together at a reload)".to_string(),
        "WowCompanionNavData = WowCompanionNavData or {".to_string(),
        format!("build = {},", fmt_str(&d.build)),
        format!("speed = {},", fmt_num(d.speed)),
        "nodes = {".to_string(),
    ];
    for (&i, n) in &d.nodes {
        let side = match n.side {
            Some(s) => fmt_str(s),
            None => "nil".to_string(),
        };
        out.push(format!(
            "[{i}]={{c={},x={},y={},z={},side={side},name={}}},",
            n.c,
            fmt_num(n.x),
            fmt_num(n.y),
            fmt_num(n.z),
            fmt_str(&n.name)
        ));
    }
    out.push("},\nflights = {".to_string());
    for (&a, tos) in &d.flights {
        out.push(format!("[{a}]={{"));
        for (&b, f) in tos {
            let timed = match (f.seconds, f.players) {
                (Some(s), Some(p)) => format!(",seconds={s},players={p}"),
                _ => String::new(),
            };
            out.push(format!(
                "[{b}]={{yards={},cost={}{timed},second={},penult={},track={}}},",
                fmt_num(f.yards),
                f.cost,
                fmt_flat3(&[f.second]),
                fmt_flat3(&[f.penult]),
                fmt_flat3(&f.track)
            ));
        }
        out.push("},".to_string());
    }
    out.push("},\ntransports = {".to_string());
    for (&pid, t) in &d.transports {
        let legs: Vec<String> = t
            .legs
            .iter()
            .map(|l| {
                format!(
                    "{{c={},yards={},points={}}}",
                    l.c,
                    fmt_num(l.yards),
                    fmt_flat3(&l.points)
                )
            })
            .collect();
        let stops: Vec<String> = t
            .stops
            .iter()
            .map(|s| {
                format!(
                    "{{c={},x={},y={},z={},wait={},nextYards={}}}",
                    s.c,
                    fmt_num(s.at[0]),
                    fmt_num(s.at[1]),
                    fmt_num(s.at[2]),
                    s.wait,
                    fmt_num(s.next_yards)
                )
            })
            .collect();
        out.push(format!(
            "[{pid}]={{legs={{{}}},stops={{{}}}}},",
            legs.join(","),
            stops.join(",")
        ));
    }
    out.push("},\nlifts = {".to_string());
    for (&tid, l) in &d.lifts {
        out.push(format!(
            "[{tid}]={{period={},frames={}}},",
            l.period,
            fmt_frames(&l.frames)
        ));
    }
    out.push("},\nentrances = {".to_string());
    for (&m, e) in &d.entrances {
        out.push(format!(
            "[{m}]={{c={},x={},y={},name={}}},",
            e.c,
            fmt_num(e.x),
            fmt_num(e.y),
            fmt_str(&e.name)
        ));
    }
    out.push("},\npois = {".to_string());
    for (&i, p) in &d.pois {
        out.push(format!(
            "[{i}]={{c={},x={},y={},z={},name={}}},",
            p.c,
            fmt_num(p.x),
            fmt_num(p.y),
            fmt_num(p.z),
            fmt_str(&p.name)
        ));
    }
    out.push("},\n}\n".to_string());
    out.join("\n")
}

pub fn write(checkout: &Path, build_str: &str) -> Result<(TravelData, usize)> {
    let d = build(build_str)?;
    let text = render_lua(&d);
    let nav = checkout.join("addon").join("WowCompanion_Travel");
    let out = nav.join("TravelData.lua");
    let part = nav.join("TravelData.lua.part");
    std::fs::write(&part, text.as_bytes())?;
    std::fs::rename(&part, &out)?;
    std::fs::write(nav.join("LICENSE-DATA.txt"), CREDIT.as_bytes())?;
    Ok((d, text.len()))
}
