//! Combine verified personal observations with profession data and published quest records.
use crate::{
    eglink::Generation,
    harvest::{self, Record, records, stamp},
    items::gamedata,
    savedvars,
};
use std::{collections::BTreeMap as Map, fs, io};

fn characters() -> io::Result<Map<String, String>> {
    let mut names = Map::new();
    let settings = wow_companion_settings::Settings::load();
    let Some(client) = settings.get("addons").and_then(|a| wow_companion_settings::client_dir(std::path::Path::new(a))) else {
        return Ok(names);
    };
    let mut dirs = vec![client.join("WTF/Account")];
    for _ in 0..3 {
        let mut next = Vec::new();
        for dir in dirs {
            if !dir.is_dir() {
                continue;
            }
            for entry in fs::read_dir(dir)? {
                let e = entry?;
                if e.file_type()?.is_dir() {
                    next.push(e.path());
                }
            }
        }
        dirs = next;
    }
    for dir in dirs {
        let file = dir.join("SavedVariables/Harvest.lua");
        if file.is_file()
            && let Some(db) = savedvars::global(&savedvars::read(&file)?, "HarvestCharacterDB")
        {
            names.insert(
                db.text_of("id"),
                dir.file_name().unwrap().to_string_lossy().into_owned(),
            );
        }
    }
    Ok(names)
}

#[derive(Default)]
struct History<'a> {
    base: Option<i64>,
    done: Map<i64, Option<i64>>,
    dropped: Vec<(i64, Option<i64>)>,
    levels: Vec<(i64, Option<i64>)>,
    log: Map<i64, Record<'a>>,
    log_at: Option<i64>,
}

fn numbers(s: &str) -> impl Iterator<Item = i64> + '_ {
    s.split(',').filter_map(|n| n.parse().ok())
}

fn histories<'a>(chunks: &'a [&'a str]) -> Map<&'a str, History<'a>> {
    let mut out = Map::new();
    for r in records(chunks).filter(|r| r.who != "-" && matches!(r.kind, "done" | "log" | "level")) {
        let h = out.entry(r.who).or_insert_with(History::default);
        match r.kind {
            "done" => {
                if r.get("base") == "1" {
                    h.done.clear();
                    h.base = r.at;
                }
                for id in numbers(r.get("add")) {
                    h.done.insert(id, r.at);
                }
                for id in numbers(r.get("drop")) {
                    h.done.remove(&id);
                    h.dropped.push((id, r.at));
                }
            }
            "log" => {
                h.log = r.rows().filter_map(|row| Some((row.number("quest")?, row))).collect();
                h.log_at = r.at;
            }
            _ => {
                if let Some(level) = r.number("level") {
                    h.levels.push((level, r.at));
                }
            }
        }
    }
    out
}

fn quest(chunks: &[&str], args: &[String]) -> io::Result<()> {
    let blizzard = args.last().is_some_and(|s| s == "--blizzard");
    let args = &args[..args.len() - usize::from(blizzard)];
    if args.is_empty() {
        return Err(io::Error::other("quest requires an ID or title"));
    }
    let generation = Generation::load()?;
    let ids = if let Ok(ids) = args.iter().map(|s| s.parse::<u32>()).collect::<Result<Vec<_>, _>>() {
        ids
    } else {
        generation.quest_ids(&args.join(" "))?
    };
    if ids.is_empty() {
        println!("No matching recorded quest");
        return Ok(());
    }
    let mut data = Map::new();
    let mut hidden = Map::<_, Vec<_>>::new();
    generation.tables(&["quest", "questText", "also", "instance"], |kind, key, row| {
        if kind == "instance" {
            for entry in row.split('\t').nth(3).unwrap_or("").split(';') {
                if let Some((q, _)) = entry.split_once(',')
                    && let Ok(id) = q.parse::<u32>()
                    && ids.contains(&id)
                {
                    hidden
                        .entry(id)
                        .or_default()
                        .push(format!("instance:{key} (NPC hidden)"));
                }
            }
        } else if let Ok(id) = key.parse::<u32>()
            && ids.contains(&id)
        {
            data.insert((id, kind.to_owned()), row.to_owned());
        }
        Ok(())
    })?;
    let histories = histories(chunks);
    let names = characters()?;
    let name = |who: &str| names.get(who).cloned().unwrap_or_else(|| who.to_owned());
    let mut offers = Map::<_, Vec<_>>::new();
    for r in records(chunks).filter(|r| r.kind == "offer") {
        for row in r.rows() {
            if let Some(id) = row
                .number("quest")
                .filter(|&q| u32::try_from(q).is_ok_and(|n| ids.contains(&n)))
            {
                let (source, n) = r.source();
                offers.entry(id).or_default().push(format!(
                    "{} {} {} {source} {n} {}",
                    name(r.who),
                    stamp(r.at),
                    r.get("window"),
                    row.get("state")
                ));
            }
        }
    }
    for &id in &ids {
        let field = |kind: &str, i: usize| {
            data.get(&(id, kind.into()))
                .and_then(|r| r.split('\t').nth(i))
                .filter(|s| !s.is_empty())
        };
        let q = |i| field("quest", i).unwrap_or("unrecorded");
        println!("Quest {id}  {}", q(0));
        for (i, label) in ["Instructions", "Description"].iter().enumerate() {
            if let Some(text) = field("questText", i) {
                println!("{label}: {text}");
            }
        }
        if let Some(build) = field("quest", 12) {
            println!(
                "Cache links (EG Link {}): incoming [{}], successor {}",
                generation.build(build)?,
                q(15),
                q(4)
            );
            let mut recipients = hidden.remove(&id).unwrap_or_default();
            for code in q(14).split([',', ';']) {
                if let Some(n) = code.strip_prefix('n') {
                    recipients.push(format!("npc:{n}"));
                }
                if let Some(n) = code.strip_prefix('o') {
                    recipients.push(format!("object:{n}"));
                }
            }
            let list = |rows: Vec<String>| {
                if rows.is_empty() {
                    "none recorded".to_owned()
                } else {
                    rows.join(", ")
                }
            };
            let items = |i| {
                list(
                    q(i).split(';')
                        .filter_map(|r| r.split_once(','))
                        .map(|(id, n)| format!("item {id} x{n}"))
                        .collect(),
                )
            };
            let objectives = list(
                q(6).split(';')
                    .filter_map(|r| {
                        let mut parts = r.split(',');
                        let (kind, id) = (parts.next()?, parts.next()?);
                        let count = parts.next().filter(|s| !s.is_empty()).unwrap_or("1");
                        Some(format!("{kind} {id} x{count}"))
                    })
                    .collect(),
            );
            println!("EG Link hand-in windows: {}", list(recipients));
            println!(
                "Asks for (objectives): {objectives} | rewards: {}, choices {}, copper {}",
                items(9),
                items(10),
                q(7)
            );
        }
        if let Some(build) = field("also", 2) {
            println!(
                "Also done ({} characters, {} members, EG Link {}): [{}]",
                field("also", 0).unwrap_or("?"),
                field("also", 1).unwrap_or("?"),
                generation.build(build)?,
                field("also", 3).unwrap_or("")
            );
        }
        let id = i64::from(id);
        for (&who, h) in &histories {
            let who = name(who);
            if let Some(&at) = h.done.get(&id) {
                println!(
                    "{who} {} {}",
                    if at == h.base {
                        "completed by"
                    } else {
                        "completion recorded"
                    },
                    stamp(at)
                );
            } else if h.base.is_some() {
                println!("{who} absent from recorded completion set (base {})", stamp(h.base));
            } else {
                println!("{who} completion unknown");
            }
            if h.log_at.is_some() {
                println!(
                    "{who} log {} {}",
                    stamp(h.log_at),
                    h.log.get(&id).map(|r| r.summary()).unwrap_or_else(|| "absent".into())
                );
            }
        }
        for line in offers.get(&id).into_iter().flatten() {
            println!("{line}");
        }
    }
    if blizzard {
        crate::auctions::quest_requirements(&ids.iter().map(u32::to_string).collect::<Vec<_>>())?;
    }
    Ok(())
}

fn character_report(chunks: &[&str], action: &str, query: &str) -> io::Result<()> {
    let names = characters()?;
    let target = query.replace(' ', "-").to_lowercase();
    let chosen = |id: &str| {
        let name = names.get(id).map(String::as_str).unwrap_or(id).to_lowercase();
        id != "-" && (target.is_empty() || name == target || name.split('-').next() == Some(&target))
    };
    let name = |id: &str| names.get(id).cloned().unwrap_or_else(|| id.to_owned());
    let mut shown = false;
    match action {
        "quests" => {
            for (id, h) in histories(chunks) {
                if !chosen(id) {
                    continue;
                }
                shown = true;
                println!(
                    "{} ({id}) completed {} quests, base {}, dropped {:?}, levels {:?}",
                    name(id),
                    h.done.len(),
                    stamp(h.base),
                    h.dropped,
                    h.levels
                );
                for (q, at) in h.done {
                    println!(
                        "  quest {q} {} {}",
                        if at == h.base { "by" } else { "recorded" },
                        stamp(at)
                    );
                }
                if h.log_at.is_some() {
                    println!("  log {}", stamp(h.log_at));
                }
                for row in h.log.values() {
                    println!("  {}", row.summary());
                }
            }
        }
        "reps" => {
            for r in records(chunks).filter(|r| r.kind == "rep" && chosen(r.who)) {
                for row in r.rows() {
                    shown = true;
                    let rank = match row.number("reaction") {
                        Some(1) => "hated",
                        Some(2) => "hostile",
                        Some(3) => "unfriendly",
                        Some(4) => "neutral",
                        Some(5) => "friendly",
                        Some(6) => "honored",
                        Some(7) => "revered",
                        Some(8) => "exalted",
                        _ => "unknown",
                    };
                    println!("{} {} {} {rank}", name(r.who), stamp(r.at), row.summary());
                }
            }
        }
        _ => {
            let mut known = Map::new();
            for r in records(chunks).filter(|r| r.kind == "recipes" && chosen(r.who)) {
                let entry = known.entry((r.who, r.get("line"))).or_insert((r, Map::new()));
                entry.0 = r;
                if r.get("filtered") == "0" {
                    entry.1.clear();
                }
                for row in r.rows() {
                    if let Some(spell) = row.number("spell") {
                        entry.1.insert(spell, row);
                    }
                }
            }
            if known.is_empty() {
                println!("no recipes recorded yet for {query}");
                return Ok(());
            }
            let cooldowns = crate::crafts::cooldowns(&gamedata::game_build()?)?;
            let now = time::OffsetDateTime::now_utc().unix_timestamp();
            for ((id, line), (r, spells)) in known {
                shown = true;
                println!(
                    "{} skill line {line}, rank {} (seen {}): {} recipes known: {}",
                    name(id),
                    r.get("rank"),
                    stamp(r.at),
                    spells.len(),
                    spells.keys().map(i64::to_string).collect::<Vec<_>>().join(" ")
                );
                for (spell, row) in spells {
                    let cooldown = cooldowns
                        .get(&spell.to_string())
                        .map(|(ms, group)| {
                            format!(
                                ", cooldown {} s{}",
                                *ms as f64 / 1000.,
                                group.as_ref().map(|g| format!(", shared by {g}")).unwrap_or_default()
                            )
                        })
                        .unwrap_or_default();
                    let ready = match row.number("ready") {
                        None if cooldown.is_empty() => continue,
                        None => "when seen".to_owned(),
                        Some(t) => format!("{} {}", if t <= now { "since" } else { "at" }, stamp(Some(t))),
                    };
                    println!("  spell {spell} ready {ready} (seen {}){cooldown}", stamp(row.at));
                }
            }
        }
    }
    if !shown {
        println!("no {action} recorded yet for {query}");
    }
    Ok(())
}

fn observations(chunks: &[&str], action: &str, ids: &[i64]) -> String {
    let matches = |keys: &[&str]| ids.is_empty() || keys.iter().any(|k| k.parse().is_ok_and(|n| ids.contains(&n)));
    let mut lines = Map::new();
    let mut stock = Map::new();
    let kind = match action {
        "stock" => "vendor",
        "questgivers" => "questline",
        "taxis" => "taxi",
        _ => action.trim_end_matches('s'),
    };
    for r in records(chunks).filter(|r| r.kind == kind) {
        let npc = r.get("npc");
        let (source, id) = r.source();
        let at = stamp(r.at);
        match action {
            "stock" => {
                for row in r.rows() {
                    let item = row.get("item");
                    if !matches(&[npc, item]) {
                        continue;
                    }
                    let Some(n) = row.number("stock").filter(|&n| n >= 0) else {
                        continue;
                    };
                    let key = format!("npc {npc} item {item}");
                    let last = stock.get(&key).copied();
                    if let (Some((Some(t), v)), Some(now)) = (last, r.at)
                        && n == v
                        && now - t <= 600
                    {
                        continue;
                    }
                    let text = lines.entry(key.clone()).or_insert_with(String::new);
                    if let Some((before, v)) = last
                        && n > v
                    {
                        text.push_str(&format!(" restock between {} and {at}", stamp(before)));
                    }
                    text.push_str(&format!(" {at} stock {n}"));
                    stock.insert(key, (r.at, n));
                }
            }
            "handins" => {
                if let Some((item, n)) = r.get("items").split_once(':')
                    && !n.contains(',')
                    && matches(&[item])
                {
                    lines.insert(format!("item {item} x{n}"), format!("{} seen {at}", r.summary()));
                }
            }
            "vignettes" if matches(&[id, r.get("vignette")]) => {
                let key = format!("vignette {} {source} {id}", r.get("vignette"));
                lines
                    .entry(key)
                    .or_default()
                    .push_str(&format!(" {} seen {at}", r.summary()));
            }
            "offers" => {
                for row in r.rows() {
                    let quest = row.get("quest");
                    if matches(&[id, quest]) {
                        lines.insert(
                            format!("{source} {id} quest {quest}"),
                            format!("{} in {} window seen {at}", row.summary(), r.get("window")),
                        );
                    }
                }
            }
            "questgivers" | "taxis" | "pois" => {
                let key = match action {
                    "questgivers" => "quest",
                    "taxis" => "node",
                    _ => "poi",
                };
                let map = r.get("map");
                for row in r.rows() {
                    if matches(&[map, row.get(key)]) {
                        lines.insert(
                            format!("map {map} {key} {}", row.get(key)),
                            format!("{} seen {at}", row.summary()),
                        );
                    }
                }
            }
            _ => {}
        }
    }
    lines
        .into_iter()
        .map(|(k, v)| format!("{k}: {v}"))
        .collect::<Vec<_>>()
        .join("\n")
}

fn check(chunks: &[&str]) -> Vec<String> {
    let mut kills = Map::new();
    let mut issues = Vec::new();
    for r in records(chunks) {
        let mut report = |why: &str| issues.push(format!("chunk {} line {}: {} ({why})", r.chunk, r.ordinal, r.line));
        if let (Some(x), Some(y)) = (r.float("x"), r.float("y"))
            && (!(0.0..=1000.).contains(&x) || !(0.0..=1000.).contains(&y) || x == 0. && y == 0.)
        {
            report("a place off its map");
        }
        if r.kind == "unit" && r.get("drunk") != "1" && r.number("level").is_some_and(|n| !matches!(n, -1 | 1..=63)) {
            report("a level no creature has");
        }
        if r.kind == "kill"
            && let Some(k) = r.number("k")
            && let Some(old) = kills.insert(k, r.chunk)
        {
            report(&format!("kill number {k} used before (chunk {old})"));
        }
    }
    issues
}

pub(crate) fn command(args: &[String]) -> io::Result<()> {
    let (action, args) = args
        .split_first()
        .map_or(("all", &[][..]), |(a, rest)| (a.as_str(), rest));
    if action == "snapshot" {
        return harvest::snapshot(args);
    }
    let chunks = harvest::journal()?;
    let chunks = chunks.iter().map(String::as_str).collect::<Vec<_>>();
    if action == "quest" {
        return quest(&chunks, args);
    }
    if chunks.is_empty() {
        println!("no journal yet: Harvest writes HarvestDB at the first reload or logout after it is installed");
        return Ok(());
    }
    if matches!(action, "quests" | "recipes" | "reps") {
        return character_report(&chunks, action, &args.join(" "));
    }
    let ids = args
        .iter()
        .map(|s| s.parse())
        .collect::<Result<Vec<i64>, _>>()
        .map_err(io::Error::other)?;
    if !ids.is_empty() && matches!(action, "path" | "measure" | "compare" | "check" | "all") {
        return Err(io::Error::other(format!("{action} takes no arguments")));
    }
    let lines = match action {
        "vendors" => harvest::parse_vendors_and_trainers(&chunks)
            .vendor_lines(|npc, item| ids.is_empty() || ids.contains(&npc) || ids.contains(&item)),
        "trainers" => harvest::parse_vendors_and_trainers(&chunks).trainer_lines(|npc, spell, item| {
            ids.is_empty()
                || [Some(npc), spell, item]
                    .into_iter()
                    .flatten()
                    .any(|id| ids.contains(&id))
        }),
        "stock" | "handins" | "offers" | "vignettes" | "questgivers" | "taxis" | "pois" => {
            observations(&chunks, action, &ids)
        }
        "check" => {
            let issues = check(&chunks);
            format!(
                "{}\n{} lines no game could have written",
                issues.join("\n"),
                issues.len()
            )
        }
        "all" | "measure" | "rates" | "compare" | "path" | "respawns" | "edges" => {
            return harvest::analyze(&chunks, action, &ids);
        }
        _ => return Err(io::Error::other(format!("unknown Harvest action {action}"))),
    };
    if lines.is_empty() {
        println!("no matching {action} recorded yet");
    } else {
        println!("{lines}");
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn history_keeps_each_characters_base_log_and_delta() {
        let chunks = [
            "0 session schema=7 time=1000 character=c1\n1 done 1 27,31 -\n2 log 27/held/1+3\n5 level 12\n9 done 0 28 31",
            "0 session schema=7 time=2000 character=c2\n1 done 0 5 -",
            "0 session schema=7 time=3000 character=c1\n1 log -\n2 done 1 40 -\n3 done 0 41 -",
        ];
        let first = histories(&chunks[..1]);
        let one = &first["c1"];
        assert_eq!(one.done, Map::from([(27, Some(1001)), (28, Some(1009))]));
        assert_eq!(one.log[&27].get("objectives"), "1+3");
        assert_eq!(one.dropped, [(31, Some(1009))]);
        let all = histories(&chunks);
        assert!(all["c1"].log.is_empty());
        assert_eq!(all["c1"].done, Map::from([(40, Some(3002)), (41, Some(3003))]));
        assert_eq!(all["c2"].base, None);
    }
    #[test]
    fn check_reports_every_impossible_observation() {
        let chunk = "0 session schema=11 time=1\n\
            1 kill 5 3242 0 1411 10 10\n\
            2 kill 5 3242 0 1411 1001 10\n\
            3 unit plate 1 0 normal 2 1411 0 0\n\
            4 unit plate 2 -1 elite 2 1411 4 5\n\
            5 kill 6 3242 0 1411 3 3\n\
            6 dialog quest n7 1411 3 3\n\
            6 dialog quest n7 1411 3 3";
        assert_eq!(check(&[chunk]), [
            "chunk 1 line 3: 2 kill 5 3242 0 1411 1001 10 (a place off its map)",
            "chunk 1 line 3: 2 kill 5 3242 0 1411 1001 10 (kill number 5 used before (chunk 1))",
            "chunk 1 line 4: 3 unit plate 1 0 normal 2 1411 0 0 (a place off its map)",
            "chunk 1 line 4: 3 unit plate 1 0 normal 2 1411 0 0 (a level no creature has)",
        ]);
    }

    #[test]
    fn trainer_items_and_spells_are_independent() {
        let chunks = [
            "0 session schema=31 install=A time=1\n1 container 42 - - - 1\n1 trainer 42 1 2 3 0 - -/10/1/2/available/99,-/2/1/2/available/98,99/4/1/2/available/- 4 3",
        ];
        let lists = harvest::parse_vendors_and_trainers(&chunks);
        let text = lists.trainer_lines(|_, _, _| true);
        for s in ["item 99", "item 98", "spell 99", "10 training points"] {
            assert!(text.contains(s), "{text}");
        }
        assert!(!lists.trainer_lines(|_, _, item| item == Some(98)).contains("item 99"));
    }
}
