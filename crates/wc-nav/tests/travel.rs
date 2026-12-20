//! Travel facts and flight rules against what players recorded.

#[macro_use]
extern crate wc_tickets;

use mlua::{Function, Table};
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::path::PathBuf;

use wc_nav::{gamedata, places, travel};

const LATE: f64 = 5.0;
const JUMP: f64 = 2000.0;
const FASTER: &[(i32, i32)] = &[(10, 13), (13, 10), (11, 21), (53, 3242), (3242, 53)];
const DETOUR: [i32; 3] = [22, 77, 25];

fn checkout() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .parent()
        .unwrap()
        .to_path_buf()
}

fn dist3(a: [f64; 3], b: [f64; 3]) -> f64 {
    let dx = b[0] - a[0];
    let dy = b[1] - a[1];
    let dz = b[2] - a[2];
    (dx * dx + dy * dy + dz * dz).sqrt()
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

fn tracks(build: &str) -> HashMap<(i32, i32), Vec<[f64; 3]>> {
    let tp = gamedata::load_table(build, "TaxiPath").unwrap();
    let id_c = tp.col("ID").unwrap();
    let from_c = tp.col("FromTaxiNode").unwrap();
    let to_c = tp.col("ToTaxiNode").unwrap();
    let mut ends: HashMap<String, (i32, i32)> = HashMap::new();
    for r in &tp.rows {
        ends.insert(
            tp.get(r, id_c).to_string(),
            (
                tp.get(r, from_c).parse().unwrap(),
                tp.get(r, to_c).parse().unwrap(),
            ),
        );
    }
    let tpn = gamedata::load_table(build, "TaxiPathNode").unwrap();
    let pid_c = tpn.col("PathID").unwrap();
    let ni_c = tpn.col("NodeIndex").unwrap();
    let l0_c = tpn.col("Loc_0").unwrap();
    let l1_c = tpn.col("Loc_1").unwrap();
    let l2_c = tpn.col("Loc_2").unwrap();
    let mut pts: HashMap<String, Vec<(i32, [f64; 3])>> = HashMap::new();
    for r in &tpn.rows {
        pts.entry(tpn.get(r, pid_c).to_string()).or_default().push((
            tpn.get(r, ni_c).parse().unwrap(),
            [
                tpn.get(r, l0_c).parse().unwrap(),
                tpn.get(r, l1_c).parse().unwrap(),
                tpn.get(r, l2_c).parse().unwrap(),
            ],
        ));
    }
    let mut out = HashMap::new();
    for (p, mut v) in pts {
        if let Some(&key) = ends.get(&p) {
            v.sort_by_key(|(idx, _)| *idx);
            out.insert(key, v.into_iter().map(|(_, q)| q).collect());
        }
    }
    out
}

fn joined_len(paths: &[&Vec<[f64; 3]>], k: usize) -> f64 {
    let mut out: Vec<[f64; 3]> = Vec::new();
    let last = paths.len() - 1;
    for (i, p) in paths.iter().enumerate() {
        let lo = if i > 0 { k } else { 0 };
        let hi = if i < last { p.len().saturating_sub(k) } else { p.len() };
        if lo < hi {
            out.extend_from_slice(&p[lo..hi]);
        }
    }
    out.windows(2).map(|w| dist3(w[0], w[1])).sum()
}

fn flight_inputs() {
    use std::{fs, process::Command};
    let commit = travel::EGLINK_COMMIT;
    let dir = wc_nav::env::home_dir().join("data/eglink").join(commit).join("data");
    let fetch = |name: &str| {
        let path = dir.join(name);
        if !path.is_file() {
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            let url = format!("https://raw.githubusercontent.com/JIVESCORP/eg-link-output-wowf/{commit}/data/{name}");
            let reply = Command::new("curl")
                .args(["--fail", "--silent", "--show-error", "--max-time", "30", &url])
                .output().unwrap();
            assert!(reply.status.success(), "{url}: {}", String::from_utf8_lossy(&reply.stderr));
            serde_json::from_slice::<serde_json::Value>(&reply.stdout).unwrap();
            let part = path.with_extension(format!("{}.part", std::process::id()));
            fs::write(&part, reply.stdout).unwrap();
            fs::rename(part, &path).unwrap();
        }
        path
    };
    let index: serde_json::Value = serde_json::from_slice(&fs::read(fetch("index.json")).unwrap()).unwrap();
    for (build, datasets) in index["products"]["wowf"].as_object().unwrap() {
        if datasets.get("flights").is_some() {
            assert!(build.split('.').all(|n| n.parse::<u32>().is_ok()));
            fetch(&format!("wowf/{build}/flights.json"));
        }
    }
}

#[test]
fn travel_data_and_flight_rules() {
    flight_inputs();
    let root = checkout();
    let nav = root.join("addon").join("WowCompanion_Travel");
    let written = std::fs::read_to_string(nav.join("TravelData.lua"))
        .unwrap()
        .replace("\r\n", "\n");
    let build = written
        .lines()
        .find_map(|l| l.strip_prefix("build = \"").and_then(|s| s.strip_suffix("\",")))
        .expect("build line not found in TravelData.lua")
        .to_string();

    let data = travel::build(&build).expect("travel::build failed");
    let made = travel::render_lua(&data);
    if written != made {
        let a: Vec<&str> = written.lines().collect();
        let b: Vec<&str> = made.lines().collect();
        let k = a
            .iter()
            .zip(b.iter())
            .position(|(x, y)| x != y)
            .unwrap_or(a.len().min(b.len()));
        panic!(
            "1 TravelData.lua is not what wc-nav travel makes now: line {}: file={:?} made={:?} ({} vs {} lines)",
            k + 1,
            a.get(k),
            b.get(k),
            a.len(),
            b.len()
        );
    }

    assert_eq!(data.nodes[&2].side, Some("A"), "Stormwind must be Alliance");
    assert_eq!(data.nodes[&23].side, Some("H"), "Orgrimmar must be Horde");

    let mut named: BTreeSet<i32> = BTreeSet::new();
    for (&a, tos) in &data.flights {
        named.insert(a);
        assert!(!tos.contains_key(&a), "flight from node {a} to itself");
        for &b in tos.keys() {
            named.insert(b);
        }
    }
    let node_keys: BTreeSet<i32> = data.nodes.keys().copied().collect();
    assert_eq!(node_keys, named, "nodes no flight names");

    let lua = places::lua_runtime().unwrap();
    lua.load("WC = {}").exec().unwrap();
    lua.load(&written).set_name("TravelData.lua").exec().unwrap();
    let travel_lua = std::fs::read(nav.join("Travel.lua")).unwrap();
    lua.load(&travel_lua).set_name("Travel.lua").exec().unwrap();

    let t_tbl: Table = lua.load("return WC.Travel").eval().unwrap();
    let speed: f64 = lua.load("return WC.Travel.Data.speed").eval().unwrap();
    let flight_seconds_fn: Function = t_tbl.get("FlightSeconds").unwrap();
    let flight_fn: Function = t_tbl.get("Flight").unwrap();

    let seconds = |hops: &[i32]| -> f64 {
        let tbl = lua.create_table().unwrap();
        for (i, &h) in hops[1..].iter().enumerate() {
            tbl.set(i + 1, h).unwrap();
        }
        let (s, _): (f64, mlua::Value) = flight_seconds_fn.call((hops[0], tbl)).unwrap();
        s
    };

    let rs = travel::eglink_routes().unwrap();
    let mut direct: Vec<(i32, i32, i64)> = Vec::new();
    for (h, t_opt, _) in &rs {
        if let Some(t) = *t_opt {
            if t != 0 && h.len() == 2 && data.flights.get(&h[0]).is_some_and(|m| m.contains_key(&h[1])) {
                direct.push((h[0], h[1], t));
            }
        }
    }
    let mut off: BTreeMap<(i32, i32), f64> = BTreeMap::new();
    for &(a, b, t) in &direct {
        off.insert((a, b), data.flights[&a][&b].yards / speed - t as f64);
    }
    let faster: BTreeSet<(i32, i32)> = off
        .iter()
        .filter(|(_, v)| v.abs() > travel::DIRECT)
        .map(|(&k, _)| k)
        .collect();
    let expected_faster: BTreeSet<(i32, i32)> = FASTER.iter().copied().collect();
    assert_eq!(faster, expected_faster, "2 legs off their tracks mismatch");

    let kept: BTreeSet<(i32, i32)> = data
        .flights
        .iter()
        .flat_map(|(&a, tos)| {
            tos.iter()
                .filter(|(_, f)| f.seconds.is_some())
                .map(move |(&b, _)| (a, b))
        })
        .collect();
    assert_eq!(kept, faster, "2 kept players' seconds mismatch");

    // 3: multi-hop times
    let mut multi: Vec<(&Vec<i32>, i64, f64)> = Vec::new();
    for (h, t_opt, _) in &rs {
        if let Some(t) = *t_opt {
            if t != 0 && h.len() > 2 {
                multi.push((h, t, seconds(h)));
            }
        }
    }
    let longer: Vec<_> = multi
        .iter()
        .filter(|(_, t, ours)| *t as f64 - *ours > travel::DIRECT)
        .collect();
    assert!(longer.is_empty(), "3 multi-hop flights longer than ours: {longer:?}");

    let paths = tracks(&build);
    let fair: Vec<_> = multi
        .iter()
        .filter(|(h, t, ours)| {
            *ours - *t as f64 <= LATE && !h.windows(2).any(|w| faster.contains(&(w[0], w[1])))
        })
        .collect();
    let mut medians = [(0usize, 0.0f64); 3];
    for k in 0..=2 {
        let diffs: Vec<f64> = fair
            .iter()
            .map(|(h, t, _)| {
                let ps: Vec<&Vec<[f64; 3]>> = h.windows(2).map(|w| &paths[&(w[0], w[1])]).collect();
                joined_len(&ps, k) / speed - *t as f64
            })
            .collect();
        medians[k] = (k, median(diffs));
    }
    let best_k = medians
        .iter()
        .min_by(|a, b| a.1.abs().total_cmp(&b.1.abs()))
        .unwrap()
        .0;
    assert_eq!(best_k, 1, "3 joining nearest players' times was {best_k} ({medians:?}), expected 1");

    // 4: multi-hop routes
    let side_known = |start: i32| -> BTreeSet<i32> {
        let side = data.nodes[&start].side;
        data.nodes
            .iter()
            .filter(|(_, v)| v.side == Some("B") || v.side == side || side == Some("B"))
            .map(|(&n, _)| n)
            .collect()
    };
    let route = |start: i32, end: i32, known: &BTreeSet<i32>| -> Option<Vec<i32>> {
        let kset = known.clone();
        let cb = lua
            .create_function(move |_, n: i32| Ok(kset.contains(&n)))
            .unwrap();
        let (_, hops_val): (mlua::Value, mlua::Value) = flight_fn.call((start, end, cb)).unwrap();
        if let mlua::Value::Table(ht) = hops_val {
            let mut out = Vec::new();
            for i in 1..=ht.raw_len() {
                out.push(ht.get::<i32>(i).unwrap());
            }
            Some(out)
        } else {
            None
        }
    };

    let mut unexplained: Vec<Vec<i32>> = Vec::new();
    for (h, _, _) in &rs {
        if h.len() <= 2 {
            continue;
        }
        let mut known = side_known(h[0]);
        for &n in h {
            known.insert(n);
        }
        let mut got = route(h[0], *h.last().unwrap(), &known);
        if got.as_deref() == Some(&h[1..]) {
            continue;
        }
        for _ in 0..10 {
            if got.is_none() || got.as_deref() == Some(&h[1..]) {
                break;
            }
            let hset: BTreeSet<i32> = h.iter().copied().collect();
            for n in got.as_ref().unwrap() {
                if !hset.contains(n) {
                    known.remove(n);
                }
            }
            got = route(h[0], *h.last().unwrap(), &known);
        }
        if got.as_deref() != Some(&h[1..]) {
            unexplained.push(h.clone());
        }
    }
    let detour: Vec<_> = unexplained
        .iter()
        .filter(|h| h.windows(3).any(|w| w == DETOUR))
        .cloned()
        .collect();
    assert_eq!(detour, unexplained, "4 unexplained multi-hop routes");
    assert!(!detour.is_empty(), "4 no route flown through Camp Taurajo any more");

    // 5: transports, lifts, entrances
    for (&pid, t) in &data.transports {
        let conts: BTreeSet<i32> = t.legs.iter().map(|l| l.c).collect();
        assert!(
            t.stops.len() >= 2 && t.stops.iter().all(|s| s.wait > 0 && conts.contains(&s.c)),
            "5 transport {pid} stops"
        );
        let sailed: f64 = t.stops.iter().map(|s| s.next_yards).sum();
        let legs: f64 = t.legs.iter().map(|l| l.yards).sum();
        assert!(
            (sailed - legs).abs() <= 0.05 * t.stops.len() as f64,
            "5 transport {pid}: sailed {sailed} vs legs {legs}"
        );
        for leg in &t.legs {
            let step = leg
                .points
                .windows(2)
                .map(|w| dist3(w[0], w[1]))
                .fold(0.0f64, f64::max);
            assert!(step <= JUMP, "5 transport {pid}: leg step {step}");
        }
    }
    for (&tid, l) in &data.lifts {
        let min_z = l.frames.iter().map(|f| f.3).fold(f64::INFINITY, f64::min);
        let max_z = l.frames.iter().map(|f| f.3).fold(f64::NEG_INFINITY, f64::max);
        assert!(l.period > 0 && max_z - min_z > 0.0, "5 lift {tid}");
    }
    assert!(
        !data.entrances.is_empty() && data.entrances.values().all(|e| e.c == 0 || e.c == 1),
        "5 entrances on continents"
    );

    // 6: M6 N-stop TransportEstimate & Deeprun Tram LiftSeconds & transport dock wiring
    lua.load(
        r#"
        local T = WC.Travel
        local est_ms = T.TransportEstimate(11167, 1, 2)
        local est_ma = T.TransportEstimate(11167, 1, 3)
        local est_am = T.TransportEstimate(11167, 3, 1)
        local est_sw = T.TransportEstimate(11616, 2, 1)
        assert(0 < est_ms and est_ms < est_ma and 0 < est_am and est_am < est_ma and 0 < est_sw and est_sw < est_ma,
            ("6 N-stop estimates out of order: %s %s %s %s"):format(est_ms, est_ma, est_am, est_sw))
        local tram_sec = T.LiftSeconds(176080, 2)
        assert(tram_sec >= 90.0 and tram_sec <= 100.0, "6 Deeprun Tram LiftSeconds=" .. tostring(tram_sec))
        assert(T.Data.transports[295].docks == nil and T.Data.transports[11167].docks ~= nil, "6 t295/t11167 wiring")
        for tid, tr in pairs(T.Data.transports) do
            if tr.docks then
                assert(#tr.docks == #tr.stops, ("6 transport %d dock/stop mismatch"):format(tid))
            end
        end
        "#,
    )
    .exec()
    .unwrap();
}
