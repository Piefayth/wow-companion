//! Counts use the last verdict for each kill and only complete, attributable windows.
use super::{
    quantities,
    records::{Record, records},
    stamp,
};
use crate::{
    items::gamedata,
    market::money,
    savedvars::{self, Lua},
};
use std::{
    collections::{BTreeMap as Map, BTreeSet as Set},
    fs, io,
};

#[derive(Default)]
struct Tally {
    windows: u64,
    busy: u64,
    mixed: u64,
    known: u64,
    coins: u64,
    copper: i64,
    items: Map<i64, Map<i64, u64>>,
}

fn interval(k: u64, n: u64, z: f64) -> (f64, f64) {
    let (k, n) = (k as f64, n as f64);
    let centre = (k + z * z / 2.) / (n + z * z);
    let half = z * (k * (n - k) / n + z * z / 4.).sqrt() / (n + z * z);
    ((centre - half).max(0.), (centre + half).min(1.))
}

fn rate(k: u64, n: u64) -> String {
    if n == 0 {
        return "no known trials".into();
    }
    let (lo, hi) = interval(k, n, 1.959964);
    format!(
        "{k}/{n} = {:.1}% [{:.1}-{:.1}%]",
        100. * k as f64 / n as f64,
        100. * lo,
        100. * hi
    )
}

impl Tally {
    fn add(&mut self, r: Record) {
        self.windows += 1;
        if r.get("busy") == "1" {
            self.busy += 1;
            return;
        }
        if r.kind == "empty" {
            self.coins += 1;
            self.known += 1;
            return;
        }
        if let Some(c) = r.number("copper") {
            self.coins += 1;
            self.copper += c;
        }
        if r.get("mixed") == "1" {
            self.mixed += 1;
            return;
        }
        if r.get("items") == "-" && r.schema >= 12 {
            return;
        }
        self.known += 1;
        for (item, n) in quantities(r.get("items"), ',', ':') {
            *self.items.entry(item).or_default().entry(n).or_default() += 1;
        }
    }

    fn show(&self, first: Option<(u64, u64)>) {
        let mean = if self.coins == 0 {
            "unknown".into()
        } else {
            money(self.copper as f64 / self.coins as f64)
        };
        println!(
            "{} windows, {} busy, {} mixed, {} item trials, {} coin trials, mean coin {mean}",
            self.windows, self.busy, self.mixed, self.known, self.coins
        );
        for (id, stacks) in &self.items {
            let n = stacks.values().sum();
            let total: i64 = stacks.iter().map(|(&qty, &n)| qty * n as i64).sum();
            let mut line = rate(n, self.known);
            if let Some((had, of)) = first
                && of != 0
            {
                let a = interval(had, of, 2.241403);
                let b = interval(n, self.known, 2.241403);
                line.push_str(&format!(
                    " per kill {:.1}% [{:.1}-{:.1}%]",
                    100. * had as f64 / of as f64 * n as f64 / self.known as f64,
                    100. * a.0 * b.0,
                    100. * a.1 * b.1
                ));
            }
            println!("  item {id}: {line}, {total} in all, stack counts {stacks:?}");
        }
    }
}

#[derive(Default)]
struct Creature<'a> {
    kills: u64,
    had: u64,
    empty: u64,
    unopened: u64,
    skinned: u64,
    verdicts: Map<&'a str, u64>,
    opened: Tally,
}

#[derive(Default)]
struct Facts<'a> {
    creatures: Map<(i64, bool), Creature<'a>>,
    other: Map<(&'a str, &'a str, &'a str), Tally>,
    hidden: u64,
}

fn facts<'a>(chunks: &'a [&'a str]) -> Facts<'a> {
    let mut out = Facts::default();
    let mut kills = Map::new();
    let mut last = Map::new();
    let mut opened = Set::new();
    let mut skinned = Set::new();
    let mut install = "-";
    for r in records(chunks).filter(|r| matches!(r.kind, "session" | "kill" | "corpse" | "loot")) {
        let key = (install, r.get("k"));
        match r.kind {
            "session" => install = r.get("install"),
            "kill" => {
                if let Some(npc) = r.number("npc") {
                    kills.insert(key, (npc, r.get("group") == "0"));
                }
            }
            "corpse" => {
                last.insert(key, r);
            }
            "loot" if key.1 != "-" => match r.get("window") {
                "kill" => {
                    opened.insert(key);
                }
                "skin" => {
                    skinned.insert(key);
                }
                _ => {}
            },
            _ => {}
        }
    }
    for (key, &id) in &kills {
        let c = out.creatures.entry(id).or_default();
        c.kills += 1;
        let verdict = last.get(key).map_or("unsaid", |r| r.get("result"));
        *c.verdicts.entry(verdict).or_default() += 1;
        if last.get(key).is_some_and(|r| r.get("tap") == "0") {
            c.had += u64::from(verdict == "lootable");
            c.empty += u64::from(verdict == "empty");
        }
        if verdict == "lootable" && !opened.contains(key) {
            c.unopened += 1;
            c.skinned += u64::from(skinned.contains(key));
        }
    }
    for r in records(chunks) {
        let (src, id) = r.source();
        let window = r.get("window");
        let key = match r.kind {
            "session" => {
                install = r.get("install");
                continue;
            }
            "container" => ("container", "item", r.get("id")),
            "empty" if src != "unnamed" && window != "-" => (window, src, id),
            "loot"
                if ["hid", "odd", "taken"]
                    .iter()
                    .any(|k| r.number(k).is_some_and(|v| v != 0)) =>
            {
                out.hidden += 1;
                continue;
            }
            "loot" if window == "kill" && src == "npc" => {
                if let Some(&mob) = kills.get(&(install, r.get("k")))
                    && Some(mob.0) == id.parse().ok()
                {
                    out.creatures.get_mut(&mob).unwrap().opened.add(r);
                    continue;
                }
                ("unlinked kill", src, id)
            }
            "loot" if window == "fish" && r.get("area") != "-" => (window, "area", r.get("area")),
            "loot" if window == "fish" => (window, "map", r.get("map")),
            "loot" => (window, src, id),
            _ => continue,
        };
        out.other.entry(key).or_default().add(r);
    }
    out
}

fn rates(chunks: &[&str], ids: &[i64]) {
    let facts = facts(chunks);
    for ((npc, solo), c) in facts.creatures {
        if !ids.is_empty() && !ids.contains(&npc) {
            continue;
        }
        println!(
            "npc {npc} {}: kills {}, corpses {:?}, lootable unopened {} ({} skinned)",
            if solo { "solo" } else { "group" },
            c.kills,
            c.verdicts,
            c.unopened,
            c.skinned
        );
        if solo {
            println!("  held loot: {}", rate(c.had, c.had + c.empty));
        }
        c.opened.show(solo.then_some((c.had, c.had + c.empty)));
    }
    for ((window, src, id), t) in facts.other {
        if !ids.is_empty() && !(src == "npc" && id.parse().is_ok_and(|n| ids.contains(&n))) {
            continue;
        }
        print!("{window} {src} {id}: ");
        t.show(None);
    }
    if ids.is_empty() {
        println!("{} hidden, taken or inconsistent windows excluded", facts.hidden);
    }
}

fn compare(chunks: &[&str]) -> io::Result<()> {
    let Some(path) = super::newest_save("WowCompanion_Loot")? else {
        println!("no WowCompanion_Loot save to compare with");
        return Ok(());
    };
    let db = savedvars::global(&savedvars::read(&path)?, "WowCompanionLootDB")
        .ok_or_else(|| io::Error::other("missing Loot database"))?;
    let since = records(chunks).filter_map(|r| r.at).min();
    let mut counts = Map::<i64, (u64, u64)>::new();
    for (_, v) in db.get("log").map(Lua::entries).unwrap_or_default() {
        let text = v.text();
        let mut fields = text.split(' ');
        if let (Some(start), Some(t), Some(npc)) = (
            since,
            fields.next().and_then(|s| s.parse::<i64>().ok()),
            fields.next().and_then(|s| s.parse().ok()),
        ) && t >= start
        {
            counts.entry(npc).or_default().1 += 1;
        }
    }
    let mobs: Map<_, _> = super::numbered(db.get("mobs"))
        .into_iter()
        .map(|(id, m)| (id as i64, m))
        .collect();
    for ((npc, solo), c) in facts(chunks).creatures {
        counts.entry(npc).or_default().0 += c.kills;
        if !solo || c.opened.windows == 0 {
            continue;
        }
        let Some(m) = mobs.get(&npc) else { continue };
        let num = |r: &Lua, k: &str| r.get(k).and_then(Lua::number).unwrap_or_default() as u64;
        let corpses = num(m, "n") + num(m, "e");
        let mut items = Map::new();
        for (_, r) in m.get("q").map(Lua::entries).unwrap_or_default() {
            items.insert(num(r, "id") as i64, num(r, "n"));
        }
        for (id, r) in super::numbered(m.get("i")) {
            items.insert(id as i64, num(r, "n"));
        }
        for (id, stacks) in c.opened.items {
            println!(
                "npc {npc} item {id}: journal {} | Loot all time {}",
                rate(stacks.values().sum(), c.opened.known),
                rate(items.get(&id).copied().unwrap_or_default(), corpses)
            );
        }
    }
    println!(
        "kills since the journal began: journal {}, Loot {}",
        counts.values().map(|v| v.0).sum::<u64>(),
        counts.values().map(|v| v.1).sum::<u64>()
    );
    for (npc, (a, b)) in counts {
        if a != b {
            println!("npc {npc}: {a} against {b}");
        }
    }
    Ok(())
}

type Sizes = Map<i64, (f64, f64)>;
fn sizes() -> io::Result<Sizes> {
    let path = gamedata::table_path("UiMapAssignment", None, &gamedata::game_build()?)?;
    let (header, rows) = gamedata::parse_csv(&fs::read(path)?);
    let mut seen = Map::new();
    let mut maps = Map::new();
    for row in rows {
        let get = |k: &str| {
            header
                .iter()
                .position(|s| s == k)
                .and_then(|i| row.get(i))
                .and_then(|s| s.parse::<f64>().ok())
                .ok_or_else(|| io::Error::other(format!("invalid map assignment {k}")))
        };
        let id = get("UiMapID")? as i64;
        *seen.entry(id).or_insert(0) += 1;
        if [get("UiMin_0")?, get("UiMin_1")?, get("UiMax_0")?, get("UiMax_1")?] == [0., 0., 1., 1.] {
            maps.insert(
                id,
                (get("Region_4")? - get("Region_1")?, get("Region_3")? - get("Region_0")?),
            );
        }
    }
    maps.retain(|id, _| seen[id] == 1);
    Ok(maps)
}

fn distance(a: Record, b: Record, maps: &Sizes) -> Option<f64> {
    let id = a.number("map")?;
    if b.number("map")? != id {
        return None;
    }
    let (w, h) = maps.get(&id)?;
    Some(((a.float("x")? - b.float("x")?) * w).hypot((a.float("y")? - b.float("y")?) * h) / 1000.)
}

fn path(chunks: &[&str], maps: &Sizes) -> String {
    let mut before = None;
    let mut routes = Map::new();
    let mut scans = Map::new();
    for r in records(chunks) {
        if matches!(r.kind, "jump" | "layer" | "instance") || r.kind == "session" && r.get("start") != "chunk" {
            before = None;
        }
        if r.kind != "at" {
            continue;
        }
        let mode = match r.get("as") {
            "-" if r.get("mounted") == "1" => "mounted",
            "-" => "on foot",
            s => s,
        };
        let key = (r.get("map"), r.get("art"), mode);
        let (count, walked, bounds) = routes
            .entry(key)
            .or_insert((0, 0., [(f64::INFINITY, f64::NEG_INFINITY, 0); 3]));
        *count += 1;
        for (i, k) in ["x", "y", "z"].iter().enumerate() {
            if let Some(v) = r.float(k) {
                let b = &mut bounds[i];
                b.0 = b.0.min(v);
                b.1 = b.1.max(v);
                b.2 += 1;
            }
        }
        if r.get("sample") != "-" {
            let props = r
                .pairs()
                .filter(|(k, _)| {
                    matches!(
                        *k,
                        "map" | "art" | "mounted" | "as" | "loading" | "restricted" | "eligible"
                    ) || k.starts_with("nameplate")
                })
                .collect::<Vec<_>>();
            let c = scans.entry(props).or_insert([0i64; 4]);
            c[0] += 1;
            if r.get("complete") == "1" {
                c[1] += 1;
            } else if let Some(n) = r.number("missing") {
                c[2] += n;
            } else {
                c[3] += 1;
            }
        }
        if matches!(mode, "taxi" | "ghost") || r.get("loading") == "1" {
            before = None;
            continue;
        }
        if let Some((old, prev)) = before
            && key == old
            && let Some(d) = distance(prev, r, maps)
        {
            *walked += d;
        }
        before = Some((key, r));
    }
    let mut out = Vec::new();
    for ((map, art, mode), (n, d, bounds)) in routes {
        let ranges = bounds
            .iter()
            .zip(["x", "y", "z"])
            .filter(|((_, _, count), _)| *count > 0)
            .map(|((lo, hi, count), k)| format!("{k} {lo:.1}-{hi:.1} ({count})"))
            .collect::<Vec<_>>();
        out.push(format!(
            "map {map} art {art}: {n} breadcrumbs {} {mode} {d:.1} yd",
            ranges.join(", ")
        ));
    }
    for (props, [n, complete, missing, unknown]) in scans {
        out.push(format!(
            "{props:?}: {complete}/{n} complete, {unknown} unavailable, {missing} partial or unread plates"
        ));
    }
    if out.is_empty() {
        "no ground walked yet".into()
    } else {
        out.join("\n")
    }
}

fn respawns(chunks: &[&str], ids: &[i64], maps: &Sizes) {
    let mut active = Map::<_, Vec<usize>>::new();
    let mut kills = Vec::new();
    for r in records(chunks).filter(|r| {
        matches!(
            r.kind,
            "layer" | "group" | "instance" | "session" | "done" | "unit" | "kill"
        )
    }) {
        if matches!(r.kind, "layer" | "group" | "instance")
            || r.kind == "session" && r.get("start") != "chunk"
            || r.kind == "done" && r.get("base") != "1" && r.get("add") != "-"
        {
            active.clear();
        }
        let Some((npc, t)) = r.number("npc").zip(r.at) else {
            continue;
        };
        if !ids.is_empty() && !ids.contains(&npc) {
            continue;
        }
        let key = (npc, r.get("map"));
        if r.kind == "kill" {
            active.entry(key).or_default().push(kills.len());
            kills.push((r, t, f64::INFINITY, Vec::new()));
        } else if r.kind == "unit" && r.get("via") == "plate" && r.get("dead") == "0" {
            for &i in active.get(&key).into_iter().flatten() {
                let (k, start, nearest, seen) = &mut kills[i];
                if t < *start {
                    continue;
                }
                if let (Some(x), Some(y), Some(a), Some(b)) = (r.float("x"), r.float("y"), k.float("x"), k.float("y")) {
                    let d = (x - a).hypot(y - b);
                    if d < *nearest {
                        *nearest = d;
                        let off = distance(*k, r, maps)
                            .map(|n| format!("{n:.0} yd"))
                            .unwrap_or_else(|| format!("{d:.1} thousandths"));
                        seen.push(format!("{} s later {off} off", t - *start));
                    }
                }
            }
        }
    }
    for (r, _, _, seen) in kills {
        println!(
            "{} {}: {}",
            stamp(r.at),
            r.summary(),
            if seen.is_empty() {
                "none seen after".into()
            } else {
                seen.join(", ")
            }
        );
    }
}

#[derive(Default)]
struct Edges {
    distances: Map<String, Vec<(f64, Option<f64>)>>,
    outs: Map<&'static str, usize>,
    unplaced: usize,
}

fn edges(chunks: &[&str], ids: &[i64], maps: &Sizes, detail: bool) -> Edges {
    let mut guids = Map::new();
    let mut spots = Map::new();
    let mut lines = Map::<_, Vec<_>>::new();
    let (mut session, mut height, mut reach, mut rungs) = (0, None, "-", None);
    for r in records(chunks).filter(|r| matches!(r.kind, "session" | "at" | "rungs" | "life" | "dialog" | "edge")) {
        if r.kind == "session" {
            if r.get("start") != "chunk" {
                session += 1;
                guids.clear();
                height = None;
                rungs = None;
            }
            reach = r.get("nameplateMaxDistance");
        }
        if r.kind == "at" {
            height = r.float("z").map(|z| (r.get("map"), z));
        }
        if r.kind == "rungs" && r.get("rows") != "-" {
            rungs = Some(r);
        }
        let Some(life) = r.number("life") else { continue };
        if r.kind == "life" && r.get("guid") != "-" {
            guids.insert(life, r.get("guid"));
        }
        let key = guids
            .get(&life)
            .map(|s| s.to_string())
            .unwrap_or_else(|| format!("session {session} life {life}"));
        let z = height.filter(|(m, _)| *m == r.get("map")).map(|(_, z)| z);
        if r.kind == "dialog" && r.source().0 == "npc" && r.float("x").is_some() {
            spots.entry(key).or_insert((r, z));
        } else if r.kind == "edge" && (ids.is_empty() || r.number("npc").is_some_and(|n| ids.contains(&n))) {
            lines.entry(key).or_default().push((r, z, reach, rungs));
        }
    }
    let mut report = Edges::default();
    for (key, events) in lines {
        let Some(&(spot, sz)) = spots.get(&key) else { continue };
        let mut last = None;
        let mut ranges = Map::new();
        if detail {
            println!("{key}: dialog {}", spot.summary());
        }
        for (e, z, reach, rungs) in events {
            let edge = e.get("edge");
            let near = e.number("near");
            let now = quantities(e.get("range"), ',', ':');
            let condition = if e.get("dead") == "1" {
                "dead"
            } else if e.get("loading") == "1" {
                "loading"
            } else if near.is_none() {
                "unread"
            } else if near == Some(0) {
                "reach"
            } else {
                "within"
            };
            if edge == "out" {
                *report.outs.entry(condition).or_insert(0) += 1;
            }
            if let Some(d) = distance(spot, e, maps) {
                let distance = (d, z.zip(sz).map(|(a, b)| d.hypot(a - b)));
                let mut push = |key: String| report.distances.entry(key).or_default().push(distance);
                if matches!(edge, "in" | "out") && condition == "reach" {
                    push(format!("plate {edge} reach {reach}"));
                }
                if edge == "near"
                    && let Some((a, b)) = last.zip(near)
                {
                    for bit in [1, 2, 4, 8] {
                        if (a ^ b) & bit != 0 {
                            push(format!("interaction bit {bit}"));
                        }
                    }
                }
                if let Some(rungs) = rungs {
                    for row in rungs.rows() {
                        if let Some(spell) = row.number("spell")
                            && let Some((a, b)) = ranges.get(&spell).zip(now.get(&spell))
                            && a != b
                        {
                            push(format!("range {}", row.summary()));
                        }
                    }
                }
                if detail {
                    println!("{} {:.1} yd {}", stamp(e.at), d, e.summary());
                }
            } else {
                report.unplaced += 1;
                if detail {
                    println!("unplaced {}", e.summary());
                }
            }
            if edge == "out" {
                last = None;
                ranges.clear();
            } else {
                last = near;
                ranges = now;
            }
        }
    }
    report
}

fn show_edges(
    Edges {
        distances,
        outs,
        unplaced,
    }: Edges,
) {
    println!("plates gone {outs:?}, {unplaced} unplaced edges");
    for (label, values) in distances {
        for (dim, mut list) in [
            ("2D", values.iter().map(|v| v.0).collect::<Vec<_>>()),
            ("3D", values.iter().filter_map(|v| v.1).collect()),
        ] {
            if list.is_empty() {
                continue;
            }
            let n = list.len() as f64;
            let mean = list.iter().sum::<f64>() / n;
            let sd = (list.iter().map(|x| (x - mean).powi(2)).sum::<f64>() / n).sqrt();
            list.sort_by(f64::total_cmp);
            let median = (list[(list.len() - 1) / 2] + list[list.len() / 2]) / 2.;
            println!(
                "{label} {dim}: {n} observations, mean {mean:.2} yd, sd {sd:.2}, min {:.2}, median {median:.2}, max {:.2}",
                list[0],
                list[list.len() - 1]
            );
        }
    }
}

fn measure(chunks: &[&str]) {
    let mut totals = Map::new();
    let mut drops = Vec::new();
    let mut again = Set::new();
    let mut known = false;
    let mut stretches = 0;
    let mut sessions = Vec::new();
    let mut behind = Map::new();
    for r in records(chunks) {
        if matches!(r.kind, "layer" | "instance" | "group") || r.kind == "session" && r.get("start") != "chunk" {
            stretches += 1;
        }
        match r.kind {
            "session" if r.get("start") != "chunk" => sessions.push((r, Map::new())),
            "at" => {
                if let Some((_, c)) = sessions.last_mut() {
                    *c.entry("records").or_insert(0) += 1;
                }
            }
            "unit" if r.get("via") == "plate" => *behind.entry(r.get("behind")).or_insert(0) += 1,
            "done" => drops.extend(r.get("drop").split(',').filter(|s| *s != "-")),
            "offer" => {
                for row in r.rows() {
                    known |= row.get("repeatable") != "-" || row.get("frequency") != "-";
                    if row.get("repeatable") == "1" || row.number("frequency").is_some_and(|v| v > 0) {
                        again.insert(row.get("quest"));
                    }
                }
            }
            "count" => {
                for (k, v) in r.header() {
                    if let Ok(n) = v.parse::<i64>() {
                        *totals.entry(k).or_insert(0) += n;
                        if (k == "height" || k.starts_with("path."))
                            && let Some((_, c)) = sessions.last_mut()
                        {
                            *c.entry(k).or_insert(0) += n;
                        }
                    }
                }
            }
            _ => {}
        }
    }
    println!(
        "{stretches} layer stretches, plates behind camera {behind:?}, {} quests dropped",
        drops.len()
    );
    if known {
        drops.retain(|k| !again.contains(k));
        println!("drops without repeatable offers {drops:?}");
    } else {
        println!("repeatability unknown");
    }
    for (r, c) in sessions {
        println!("{} {} path {c:?}", stamp(r.at), r.line);
    }
    for (k, v) in totals {
        println!("{k} {v}");
    }
}

pub(crate) fn analyze(chunks: &[&str], action: &str, ids: &[i64]) -> io::Result<()> {
    if action == "compare" {
        return compare(chunks);
    }
    println!(
        "{} chunks, {} records",
        chunks.len(),
        chunks.iter().map(|s| s.lines().count()).sum::<usize>()
    );
    if matches!(action, "all" | "rates") {
        rates(chunks, ids);
    }
    if action == "rates" {
        return Ok(());
    }
    let maps = if records(chunks).any(|r| {
        matches!(
            (action, r.kind),
            ("all" | "path", "at") | ("respawns", "kill") | ("all" | "measure" | "edges", "edge")
        )
    }) {
        sizes()?
    } else {
        Map::new()
    };
    if matches!(action, "all" | "path") {
        println!("{}", path(chunks, &maps));
    }
    if matches!(action, "all" | "measure") {
        measure(chunks);
    }
    if matches!(action, "all" | "edges" | "measure") {
        show_edges(edges(chunks, ids, &maps, action == "edges"));
    }
    if action == "respawns" {
        respawns(chunks, ids, &maps);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn plate_distances_require_the_same_life_and_a_measured_crossing() {
        let chunks = [
            "0 session start=login schema=13 time=1000 nameplateMaxDistance=45
1 at 1413 500 500 - 10 - - -
2 edge in 3242 1 0 0 0 1413 545 500 100
3 dialog gossip n3242 1413 500 500 1
4 edge near 3242 1 8 0 0 1413 528 500 200
5 edge near 3242 1 9 0 0 1413 510 500 300
6 edge out 3242 1 0 0 0 1413 500 544 400
7 edge in 3242 2 0 0 0 1413 900 900 500
8 edge in 3242 1 0 0 1 1413 520 500 600
9 edge out 3242 1 - 1 0 1413 500 500 700",
            "0 session start=chunk schema=13 time=1900 nameplateMaxDistance=45\n1 edge in 3242 1 9 0 0 1414 500 500 800",
            "0 session start=reload schema=13 time=2000 nameplateMaxDistance=45\n1 edge in 3242 1 0 0 0 1413 700 500 900",
        ];
        let stats = edges(&chunks, &[], &Map::from([(1413, (1000., 1000.))]), false);
        assert_eq!(stats.unplaced, 1);
        assert_eq!(stats.outs, Map::from([("reach", 1), ("dead", 1)]));
        for (key, d) in [
            ("plate in reach 45", 45.),
            ("plate out reach 45", 44.),
            ("interaction bit 8", 28.),
            ("interaction bit 1", 10.),
        ] {
            assert_eq!(stats.distances[key], [(d, Some(d))]);
        }
    }

    #[test]
    fn path_continues_only_across_chunks_of_the_same_walk() {
        let chunks = [
            "0 session schema=31 time=1\n1 at 1 0 0 -\n0 session start=chunk schema=31 time=2\n1 at 1 3 8 -\n2 at 1 10 0 taxi\n3 at 1 0 30 -",
        ];
        assert!(path(&chunks, &Map::from([(1, (1000., 500.))])).contains("on foot 5.0 yd"));
    }
    #[test]
    fn busy_hidden_and_unopened_are_not_empty_trials() {
        let chunks = [
            "0 session schema=31 time=1 install=A\n1 container 42 - - - 1\n2 kill 1 9 0 1 10 10\n3 corpse 1 9 lootable x 0\n4 loot skin n9 1 0 1 10 10 0 . - 0\n5 loot kill n9 2 0 1 10 10 0 . - 1",
        ];
        let f = facts(&chunks);
        let c = &f.creatures[&(9, true)];
        assert_eq!((c.unopened, c.skinned, c.opened.windows, f.hidden), (1, 1, 0, 1));
        let t = &f.other[&("container", "item", "42")];
        assert_eq!((t.busy, t.known, t.coins), (1, 0, 0));
        assert_eq!(rate(5, 10), "5/10 = 50.0% [23.7-76.3%]");
    }
}
