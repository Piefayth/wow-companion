use super::{BTreeMap, BTreeSet, Value, json};
pub(super) fn array(v: &Value) -> &[Value] {
    v.as_array().map_or(&[], Vec::as_slice)
}
pub(super) fn kind(r: &Value) -> &str {
    r["kind"].as_str().unwrap()
}
fn session(r: &Value) -> bool {
    r["kind"] == "session" && r["start"] != "chunk"
}
fn push(v: &mut Value, x: Value) {
    if v.is_null() {
        *v = json!([])
    }
    v.as_array_mut().unwrap().push(x)
}

pub(super) fn quests(rows: &[Value]) -> Value {
    let mut all = json!({});
    let mut who = None;
    for r in rows {
        if kind(r) == "session" {
            who = r["character"].as_str()
        }
        let Some(w) = who else { continue };
        if !matches!(kind(r), "done" | "log" | "level") {
            continue;
        }
        let c = &mut all[w];
        if c.is_null() {
            *c = json!({"done":{},"base":null,"dropped":[],"log":{},"log_at":null,"levels":[]})
        }
        match kind(r) {
            "done" => {
                if r["base"] == true {
                    c["done"] = json!({});
                    c["base"] = r["at"].clone()
                }
                for id in array(&r["add"]) {
                    c["done"][id.to_string()] = r["at"].clone()
                }
                for id in array(&r["drop"]) {
                    c["done"].as_object_mut().unwrap().remove(&id.to_string());
                    push(&mut c["dropped"], json!([r["at"], id]));
                }
            }
            "log" => {
                c["log"] = Value::Object(
                    array(&r["rows"])
                        .iter()
                        .map(|v| (v["quest"].to_string(), v.clone()))
                        .collect(),
                );
                c["log_at"] = r["at"].clone();
            }
            _ => push(&mut c["levels"], json!([r["at"], r["level"]])),
        }
    }
    all
}

pub(super) fn standings(rows: &[Value]) -> Value {
    let mut all = json!({});
    let mut who = None;
    for r in rows {
        if kind(r) == "session" {
            who = r["character"].as_str()
        }
        if let Some(w) = who
            && kind(r) == "rep"
        {
            for row in array(&r["rows"]) {
                push(
                    &mut all[w][row["faction"].to_string()],
                    json!([r["at"], row["reaction"], row["standing"]]),
                );
            }
        }
    }
    all
}
pub(super) fn recipes(rows: &[Value]) -> Value {
    let mut all = json!({});
    let mut who = None;
    for r in rows {
        if kind(r) == "session" {
            who = r["character"].as_str()
        }
        if let Some(w) = who
            && kind(r) == "recipes"
        {
            let line = &mut all[w][r["line"].to_string()];
            if line.is_null() || r["filtered"] == false {
                *line = json!({"spells":{}})
            }
            line["at"] = r["at"].clone();
            line["rank"] = r["rank"].clone();
            for row in array(&r["rows"]) {
                line["spells"][row["spell"].to_string()] = json!({"ready":row["ready"],"at":r["at"]});
            }
        }
    }
    all
}
pub(super) fn layered(rows: &[Value]) -> Vec<u32> {
    let mut n = 0;
    rows.iter()
        .map(|r| {
            if session(r) || matches!(kind(r), "layer" | "instance" | "group") {
                n += 1
            }
            n
        })
        .collect()
}
pub(super) fn respawns(rows: &[Value]) -> Value {
    let mut out = json!({});
    let mut kills = Vec::<(&Value, usize, f64)>::new();
    let mut last = None;
    for (r, layer) in rows.iter().zip(layered(rows)) {
        if last.replace(layer) != Some(layer)
            || kind(r) == "done" && r["base"] != true && !array(&r["add"]).is_empty()
        {
            kills.clear()
        }
        if r["at"].is_null() {
            continue;
        }
        if kind(r) == "kill" {
            let log = &mut out[r["npc"].to_string()];
            push(
                log,
                json!({"at":r["at"],"map":r["map"],"x":r["x"],"y":r["y"],"seen":[]}),
            );
            if !r["x"].is_null() {
                kills.push((r, array(log).len() - 1, f64::INFINITY))
            }
        } else if kind(r) == "unit" && r["via"] == "plate" && r["dead"] == false && !r["x"].is_null() {
            for (k, i, nearest) in &mut kills {
                if k["npc"] != r["npc"] || k["map"] != r["map"] {
                    continue;
                }
                let dt = r["at"].as_i64().unwrap() - k["at"].as_i64().unwrap();
                let d = distance(k, r, (1000., 1000.));
                if dt >= 0 && d < *nearest {
                    *nearest = d;
                    push(
                        &mut out[r["npc"].to_string()][*i]["seen"],
                        json!([dt, r["x"], r["y"]]),
                    );
                }
            }
        }
    }
    out
}
fn distance(a: &Value, b: &Value, (w, h): (f64, f64)) -> f64 {
    let delta = |k: &str| a[k].as_f64().unwrap() - b[k].as_f64().unwrap();
    (delta("x") * w).hypot(delta("y") * h) / 1000.
}
pub(super) fn path_tracking(rows: &[Value]) -> Value {
    let mut out = vec![];
    let mut counts = BTreeMap::<&str, i64>::new();
    let mut start: Option<&Value> = None;
    for r in rows {
        if session(r) {
            if let Some(s) = start
                && !counts.is_empty()
            {
                out.push(json!([s["time"], s["character"], counts]))
            }
            counts.clear();
            start = Some(r);
        } else if kind(r) == "at" {
            *counts.entry("records").or_default() += 1
        } else if kind(r) == "count" {
            for (k, v) in r.as_object().unwrap() {
                if let Some(n) = v.as_i64() {
                    if k == "height" {
                        *counts.entry("height").or_default() += n
                    }
                    if let Some(name) = k.strip_prefix("path.")
                        && (matches!(
                            name,
                            "free"
                                | "fight"
                                | "dungeonnav"
                                | "unplaced"
                                | "anchorless"
                                | "busy"
                                | "restore"
                                | "tooltip"
                                | "falling"
                                | "inactive"
                        ) || name.starts_with("tracked."))
                    {
                        *counts.entry(name).or_default() += n
                    }
                }
            }
        }
    }
    if let Some(s) = start
        && !counts.is_empty()
    {
        out.push(json!([s["time"], s["character"], counts]))
    }
    Value::Array(out)
}

pub(super) fn walked(rows: &[Value], maps: &BTreeMap<u64, (f64, f64)>) -> String {
    let mut before = None;
    let mut total = BTreeMap::new();
    for r in rows {
        if session(r) || matches!(kind(r), "jump" | "layer" | "instance") {
            before = None
        }
        if kind(r) != "at" {
            continue;
        }
        let mode = r["as"].as_str().unwrap_or(if r["mounted"] == true {
            "mounted"
        } else {
            "on foot"
        });
        let map = r["map"].as_u64().unwrap();
        if r["x"].is_null()
            || r["y"].is_null()
            || r["loading"] == true
            || matches!(mode, "taxi" | "ghost")
            || !maps.contains_key(&map)
        {
            before = None;
            continue;
        }
        let key = (map, &r["art"], mode);
        if let Some((k, p)) = before.replace((key, r))
            && k == key
        {
            *total.entry((map, mode)).or_insert(0.) += distance(r, p, maps[&map]);
        }
    }
    total
        .into_iter()
        .map(|((map, mode), n)| format!("{map} {mode} {n:.1} yd\n"))
        .collect()
}

#[derive(Default)]
pub(super) struct Creature {
    pub kills: usize,
    pub opened: usize,
    pub skinned: usize,
    pub unopened: usize,
}
#[derive(Default)]
pub(super) struct Facts {
    pub creatures: BTreeMap<(bool, u64), Creature>,
    pub unlinked: usize,
    pub containers: BTreeMap<u64, Tally>,
}
#[derive(Default)]
pub(super) struct Tally {
    pub busy: usize,
    pub items: usize,
    pub coins: usize,
}
pub(super) fn facts(rows: &[Value]) -> Facts {
    let mut out = Facts::default();
    let mut kills = BTreeMap::new();
    let mut last = BTreeMap::new();
    let (mut opened, mut skinned) = (BTreeSet::new(), BTreeSet::new());
    let mut install = None;
    let mut trials = vec![];
    for r in rows {
        let key = (install, r["k"].as_u64());
        match kind(r) {
            "session" => install = r["install"].as_str(),
            "kill" => {
                kills.insert(key, (r["group"] == 0, r["npc"].as_u64().unwrap()));
            }
            "corpse" => {
                last.insert(key, r);
            }
            "container" => {
                let t = out.containers.entry(r["id"].as_u64().unwrap()).or_default();
                if r["busy"] == true {
                    t.busy += 1;
                    continue;
                }
                t.coins += usize::from(!r["copper"].is_null());
                t.items += usize::from(r["mixed"] != true && !r["items"].is_null());
            }
            "loot" => {
                if key.1.is_some() {
                    if r["window"] == "kill" {
                        opened.insert(key);
                    }
                    if r["window"] == "skin" {
                        skinned.insert(key);
                    }
                }
                if r["window"] == "kill"
                    && r["src"] == "npc"
                    && ["hid", "odd", "taken"]
                        .iter()
                        .all(|k| r[k].is_null() || r[k] == 0 || r[k] == false)
                {
                    trials.push((key, r));
                }
            }
            _ => {}
        }
    }
    for (key, id) in &kills {
        let c = out.creatures.entry(*id).or_default();
        c.kills += 1;
        if last.get(key).is_some_and(|v| v["result"] == "lootable") && !opened.contains(key) {
            c.unopened += 1;
            c.skinned += usize::from(skinned.contains(key))
        }
    }
    for (key, r) in trials {
        if let Some(id) = kills.get(&key)
            && r["id"] == id.1
        {
            out.creatures.get_mut(id).unwrap().opened += 1
        } else {
            out.unlinked += 1
        }
    }
    out
}
pub(super) fn impossible(rows: &[Value]) -> Vec<(usize, String)> {
    let mut issues = vec![];
    let mut kills = BTreeSet::new();
    for (i, r) in rows.iter().enumerate() {
        if let (Some(x), Some(y)) = (r["x"].as_f64(), r["y"].as_f64())
            && (x == 0. && y == 0. || !(0.0..=1000.).contains(&x) || !(0.0..=1000.).contains(&y))
        {
            issues.push((i, "a place off its map".into()))
        }
        if kind(r) == "unit"
            && r["drunk"] != true
            && r["level"].as_i64().is_some_and(|v| !matches!(v, -1 | 1..=63))
        {
            issues.push((i, "a level no creature has".into()))
        }
        if kind(r) == "kill"
            && let Some(n) = r["k"].as_u64()
            && !kills.insert(n)
        {
            issues.push((i, format!("kill number {n} used before")))
        }
    }
    issues
}

#[derive(PartialEq, Eq, PartialOrd, Ord, Debug, Clone)]
pub(super) enum Life {
    Guid(String),
    Session(u64, u64),
}

#[derive(Default)]
pub(super) struct Edges {
    pub keys: BTreeSet<Life>,
    pub reach: BTreeSet<u64>,
    pub stats: Value,
    pub rungs: BTreeMap<(u64, i64, i64), Vec<(f64, Option<f64>)>>,
}
pub(super) fn edges(rows: &[Value], maps: &BTreeMap<u64, (f64, f64)>) -> Edges {
    let mut seen = BTreeMap::new();
    let mut spots = BTreeMap::new();
    let mut lines = BTreeMap::<_, Vec<_>>::new();
    let (mut scope, mut z, mut reach, mut rungs) = (0, None, None, &Value::Null);
    for r in rows {
        if session(r) {
            scope += 1;
            z = None;
            rungs = &Value::Null
        }
        let height = |pt: Option<&Value>| pt.filter(|v| v["map"] == r["map"]).and_then(|v| v["z"].as_f64());
        match kind(r) {
            "session" => reach = r["nameplateMaxDistance"].as_u64(),
            "at" => z = Some(r),
            "rungs" if !r["rows"].is_null() => rungs = &r["rows"],
            "life" | "dialog" | "edge" => {
                let Some(n) = r["life"].as_u64() else { continue };
                let key = seen.get(&(scope, n)).cloned().unwrap_or(Life::Session(scope, n));
                match kind(r) {
                    "life" => {
                        if let Some(g) = r["guid"].as_str() {
                            seen.insert((scope, n), Life::Guid(g.into()));
                        }
                    }
                    "dialog" if r["src"] == "npc" && !r["x"].is_null() => {
                        spots.entry(key).or_insert((r, height(z)));
                    }
                    "edge" => lines.entry(key).or_default().push((r, height(z), reach, rungs)),
                    _ => {}
                }
            }
            _ => {}
        }
    }
    let mut out = Edges::default();
    let mut stats = json!({"in":[],"out":[],"near":{},"outs":{},"unplaced":0});
    for (life, events) in lines {
        let Some(&(spot, sz)) = spots.get(&life) else {
            continue;
        };
        out.keys.insert(life);
        let mut last: Option<u64> = None;
        let mut ranges = &Value::Null;
        for (e, z, reach, rungs) in events {
            let tag = e["edge"].as_str().unwrap();
            let near = e["near"].as_u64();
            let dead = e["dead"] == true;
            let loading = e["loading"] == true;
            if tag == "out" {
                let why = if dead {
                    "dead"
                } else if loading {
                    "loading"
                } else if near.is_none() {
                    "unread"
                } else if near != Some(0) {
                    "within"
                } else {
                    "reach"
                };
                stats["outs"][why] = json!(stats["outs"][why].as_u64().unwrap_or(0) + 1);
            }
            if spot["map"] == e["map"]
                && !e["x"].is_null()
                && let Some(size) = e["map"].as_u64().and_then(|m| maps.get(&m))
            {
                let flat = distance(spot, e, *size);
                let d = (flat, z.zip(sz).map(|(a, b)| flat.hypot(a - b)));
                if matches!(tag, "in" | "out") && !dead && !loading && near == Some(0) {
                    push(&mut stats[tag], json!(d));
                    out.reach.extend(reach);
                } else if tag == "near"
                    && let Some((a, b)) = last.zip(near)
                {
                    for bit in [1u64, 2, 4, 8] {
                        if (a ^ b) & bit != 0 {
                            push(&mut stats["near"][bit.to_string()], json!(d))
                        }
                    }
                }
                for rung in array(rungs) {
                    let spell = rung["spell"].as_u64().unwrap();
                    let key = spell.to_string();
                    if let Some(old) = ranges.get(&key)
                        && let Some(new) = e["range"].get(&key)
                        && old != new
                    {
                        out.rungs
                            .entry((
                                spell,
                                rung["min"].as_i64().unwrap(),
                                rung["max"].as_i64().unwrap(),
                            ))
                            .or_default()
                            .push(d);
                    }
                }
            } else {
                stats["unplaced"] = json!(stats["unplaced"].as_u64().unwrap() + 1)
            }
            last = if tag == "out" { None } else { near };
            ranges = if tag == "out" { &Value::Null } else { &e["range"] };
        }
    }
    out.stats = stats;
    out
}

pub(super) fn wilson(k: f64, n: f64) -> Option<(f64, f64)> {
    if n == 0. {
        return None;
    }
    let z = 1.959964;
    let centre = (k + z * z / 2.) / (n + z * z);
    let half = z * (k * (n - k) / n + z * z / 4.).sqrt() / (n + z * z);
    Some(((centre - half).max(0.), (centre + half).min(1.)))
}
