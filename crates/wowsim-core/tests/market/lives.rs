use super::*;
use std::fmt::Write;

fn reader<'py>(h: &Bound<'py, PyModule>, out: &[Value]) -> PyResult<Bound<'py, PyList>> {
    let lines = out
        .iter()
        .map(|r| r["line"].as_str().unwrap())
        .collect::<Vec<_>>();
    let parsed = h
        .py()
        .import("builtins")?
        .call_method1("map", (h.getattr("parse_line")?, lines))?;
    let list = PyList::new(h.py(), parsed.try_iter()?.collect::<PyResult<Vec<_>>>()?)?;
    let decoded = value(&list)?;
    let fields = value(&h.getattr("FIELDS")?)?;
    let lists = h.getattr("LISTS")?.extract::<BTreeSet<String>>()?;
    for (back, r) in decoded.as_array().unwrap().iter().zip(out) {
        for field in fields[r["kind"].as_str().unwrap()].as_array().unwrap() {
            let key = field.as_str().unwrap();
            if key == "source" {
                for key in ["src", "id"] {
                    assert_eq!(back[key], r[key], "{r}");
                }
            } else if lists.contains(key) && r[key].is_null() {
                assert_eq!(back[key], json!([]), "{r}");
            } else {
                assert_eq!(back[key], r[key], "{r}");
            }
        }
    }
    Ok(list)
}

#[test]
fn expiry_and_skinning() {
    let mut g = model();
    g.fixture("life");
    g.run(r#"start()
 local guid="Creature-0-1-2-3-9-000001"
 assert(kill(guid,9,0)==1)
 assert(kill(guid,9,1800)==2)
 assert(#out==3 and out[2].k==1 and out[2].kind=="corpse" and out[2].result=="unknown" and out[2].by=="expire")
 M.Tap(m,guid,false)
 M.Verdict(m,guid,false,0)
 M.Window(m,1805,0,{{guid=guid,src="npc",id=9,window="kill",copper=0,items={}}})
 local results={}
 for _,r in ipairs(out) do if r.kind=="corpse" and r.k==2 then table.insert(results,r) end end
 assert(#results==2)
 assert(results[1].result=="empty" and results[1].was==nil and results[1].by=="read")
 assert(results[2].result=="lootable" and results[2].was=="empty" and results[2].by=="open")"#);
    with_tools(|py| {
        let h = py.import("harvest")?;
        reader(&h, g.eval("return out").as_array().unwrap())?;
        g.run(
            r#"start()
 local guid="Creature-0-1-2-3-9-0000A1"
 kill(guid,9,0)
 M.Verdict(m,guid,true,0)
 M.Window(m,5,0,{{guid=guid,src="npc",id=9,window="skin",copper=0,items={}}})"#,
        );
        let recs = reader(&h, g.eval("return out").as_array().unwrap())?;
        let c = h
            .call_method1("facts", (recs,))?
            .get_item(0)?
            .get_item("solo")?
            .get_item(9)?;
        assert!(
            c.getattr("unopened")?.eq(1)?
                && c.getattr("skinned")?.eq(1)?
                && c.getattr("opened")?.getattr("n")?.eq(0)?
        );
        Ok(())
    })
}

struct Life {
    guid: String,
    npc: u32,
    at: u32,
    group: u32,
    tagged: bool,
    loot: bool,
    opened: bool,
    k: Option<usize>,
}

fn sample(mut ids: Vec<usize>, r: &mut Random) -> Vec<usize> {
    let n = ids.len().min(r.pick(&[1, 1, 1, 3]));
    let mut chosen = vec![];
    while chosen.len() < n {
        let j = r.below(ids.len() as u32) as usize;
        if ids.len() + chosen.len() <= 21 {
            chosen.push(ids.swap_remove(j));
        } else if !chosen.contains(&ids[j]) {
            chosen.push(ids[j]);
        }
    }
    chosen
}

fn world(g: &mut Game, h: &Bound<'_, PyModule>, seed: u32) -> PyResult<()> {
    let mut r = Random::new(seed);
    let mut lives = Vec::<Life>::new();
    let mut kills = vec![];
    let mut sent = BTreeSet::new();
    let mut first = BTreeMap::new();
    let mut expected = vec![];
    let (mut now, mut group, mut casts) = (1800000000u32, 0, 0);
    g.run("start()");
    for step in 1..=r.int(20, 120) {
        now += r.pick(&[1, 3, 10, 40]);
        if r.unit() < 0.08 {
            group = 4 - group;
        }
        g.run(&format!("dt={step} group={group}"));
        let mut sources = vec![];
        match r.below(24) {
            k @ (0..=5 | 18) => {
                let npc = r.pick(&[3242, 3243, 3244]);
                let guid = format!("Creature-0-1-2-3-{npc}-{:06X}", lives.len() + 1);
                let tagged = k != 18 && r.unit() < 0.12;
                let loot = k == 18 || (!tagged && r.unit() < 0.7);
                let id = if k == 18 {
                    None
                } else {
                    kills.push(lives.len());
                    assert_eq!(
                        g.eval(&format!("return kill('{guid}',{npc},{now})")),
                        kills.len()
                    );
                    if r.unit() < 0.7 {
                        g.run(&format!("M.Tap(m,'{guid}',{tagged})"));
                    }
                    if r.unit() < 0.2 {
                        g.run(&format!(
                            "assert(M.Kill(m,'{guid}',{now},{{npc={npc},group=group}})==nil)"
                        ));
                    }
                    Some(kills.len())
                };
                lives.push(Life {
                    guid,
                    npc,
                    at: now,
                    group,
                    tagged,
                    loot,
                    opened: false,
                    k: id,
                });
            }
            6..=10 => {
                let asked = g.eval(
                    "local q=M.Unasked(m) table.sort(q,function(a,b) return a.k<b.k end) return q",
                );
                for q in asked.as_array().into_iter().flatten() {
                    let life = &lives[kills[q["k"].as_u64().unwrap() as usize - 1]];
                    assert_eq!(q["guid"], life.guid);
                    if r.unit() < 0.5 {
                        g.run(&format!("M.Tap(m,'{}',{})", life.guid, life.tagged));
                    }
                    let answer = if now - life.at >= 300 || r.unit() < 0.15 {
                        "nil"
                    } else if life.loot && !life.opened {
                        "true"
                    } else {
                        "false"
                    };
                    g.run(&format!("M.Verdict(m,'{}',{answer},group)", life.guid));
                }
            }
            act @ 11..=17 => {
                let skin = act >= 16;
                let ids = lives
                    .iter()
                    .enumerate()
                    .filter(|(_, l)| {
                        now - l.at < 300
                            && if skin {
                                l.opened || !l.loot
                            } else {
                                l.loot || l.k.is_none()
                            }
                    })
                    .map(|(i, _)| i)
                    .collect::<Vec<_>>();
                if ids.is_empty() {
                    continue;
                }
                let chosen = if skin {
                    vec![r.pick(&ids)]
                } else {
                    sample(ids, &mut r)
                };
                for i in chosen {
                    let l = &mut lives[i];
                    if skin {
                        if r.unit() < 0.5 && l.k.is_some() {
                            g.run(&format!("M.Tap(m,'{}',{})", l.guid, l.tagged));
                        }
                    } else {
                        l.opened = true;
                    }
                    let win = if skin { "skin" } else { "kill" };
                    sources.push((l.guid.clone(), "npc", l.npc, win, "nil".to_owned(), l.k));
                }
            }
            // Every spawned creature enters these schedules dead. Pickpocketing requires a living target.
            19 => continue,
            20 => {
                let guid = format!("GameObject-0-1-2-3-1731-{:06X}", r.below(4));
                casts += u32::from(r.unit() < 0.7);
                let start = first.entry(guid.clone()).or_insert(now);
                if now - *start >= 1800 {
                    *start = now;
                    sent.retain(|(g, _, _)| g != &guid);
                }
                sources.push((
                    guid,
                    "object",
                    1731,
                    "mine",
                    format!("'Cast-3-1-2-3-2575-{casts:010X}'"),
                    None,
                ));
            }
            21 => sources.push((
                "Item-1-0-ABCDEF".into(),
                "item",
                5523,
                "item",
                "nil".into(),
                None,
            )),
            22 => sources.push((
                "GameObject-0-1-2-3-35591-000001".into(),
                "object",
                35591,
                "fish",
                "nil".into(),
                None,
            )),
            _ => {
                let active = lives
                    .iter()
                    .filter(|l| now - l.at <= 1400)
                    .map(|l| &l.guid)
                    .collect::<Vec<_>>();
                g.call("reload(...)", &json!(active));
            }
        }
        if sources.is_empty() {
            continue;
        }
        let mut code = String::new();
        let mut repeats = 0;
        for (guid, src, id, win, cast, k) in sources {
            if matches!(win, "item" | "fish") || sent.insert((guid.clone(), win, cast.clone())) {
                expected.push((k, win, id));
            } else {
                repeats += 1;
            }
            let copper = r.below(50);
            let n = if r.unit() < 0.6 {
                r.int(1, 3).to_string()
            } else {
                "nil".into()
            };
            write!(
                code,
                "source('{guid}','{src}',{id},'{win}',{cast},{copper},{n}),"
            )
            .unwrap();
        }
        g.run(&format!(
            "assert(M.Window(m,{now},group,{{{code}}})=={repeats})"
        ));
    }
    let out = g.eval(&format!("M.Expire(m,{}) return out", now + 1801));
    let out = out.as_array().map(Vec::as_slice).unwrap_or_default();
    let mut count = 0;
    let mut got = vec![];
    let mut said = BTreeMap::new();
    for row in out {
        let k = row["k"].as_u64().map(|k| k as usize);
        match row["kind"].as_str().unwrap() {
            "kill" => {
                count += 1;
                assert_eq!(k, Some(count));
            }
            "corpse" => {
                let k = k.unwrap();
                let life = &lives[kills[k - 1]];
                let result = row["result"].as_str().unwrap();
                let before = said.insert(k, result);
                assert!(!matches!(before, Some("unknown" | "lootable")));
                assert_eq!(row["was"].as_str(), before);
                assert!(
                    match result {
                        "lootable" => life.loot,
                        "tagged" => life.tagged,
                        "empty" =>
                            !life.loot && !life.tagged && life.group == 0 && row["group_now"] == 0,
                        "unknown" => true,
                        _ => false,
                    },
                    "{seed} {row}"
                );
            }
            "loot" => got.push((
                k,
                row["window"].as_str().unwrap(),
                row["id"].as_u64().unwrap() as u32,
            )),
            _ => panic!("{row}"),
        }
    }
    assert_eq!(count, kills.len());
    assert_eq!(said.len(), count);
    expected.sort();
    got.sort();
    assert_eq!(got, expected, "seed {seed}");
    let (mut linked, mut unlinked) = (0, 0);
    for (k, win, _) in got {
        if win == "kill" {
            if let Some(k) = k {
                assert_eq!(said[&k], "lootable");
                linked += 1;
            } else {
                unlinked += 1;
            }
        }
    }
    let facts = h.call_method1("facts", (reader(h, out)?,))?;
    let (mut total, mut opened, mut other) = (0, 0, 0);
    for bucket in facts.get_item(0)?.call_method0("values")?.try_iter()? {
        for c in bucket?.call_method0("values")?.try_iter()? {
            let c = c?;
            total += c.getattr("kills")?.extract::<usize>()?;
            opened += c.getattr("opened")?.getattr("n")?.extract::<usize>()?;
        }
    }
    for pair in facts.get_item(1)?.call_method0("items")?.try_iter()? {
        let pair = pair?;
        if pair.get_item(0)?.get_item(0)?.eq("unlinked kill")? {
            other += pair.get_item(1)?.getattr("n")?.extract::<usize>()?;
        }
    }
    assert_eq!((total, opened, other), (count, linked, unlinked));
    Ok(())
}

#[test]
fn lives() {
    let mut g = model();
    g.fixture("life");
    with_tools(|py| {
        let h = py.import("harvest")?;
        for seed in 1..=300 {
            world(&mut g, &h, seed)?;
        }
        Ok(())
    })
}

struct Opening {
    slot: usize,
    closed: bool,
    stayed: bool,
    coin: u32,
    items: u32,
    busy: bool,
}
#[test]
fn pouches() {
    let mut g = model();
    g.fixture("life");
    g.fixture("pouches");
    with_tools(|py| {
        let h = py.import("harvest")?;
        for seed in 1..=300 {
            let mut r = Random::new(seed);
            let mut slots = [0; 5].map(|_| r.int(1, 3));
            let mut flight = Vec::<Opening>::new();
            let mut busy = false;
            let mut owed = vec![];
            g.call("pouches(...)", &json!(slots));
            for _ in 0..r.int(5, 40) {
                if r.unit() < 0.08 {
                    busy = !busy;
                    g.run(&format!("M.Busy(m,{busy})"));
                    for o in &mut flight {
                        o.busy |= busy;
                    }
                    continue;
                }
                let step = r.unit();
                let free = (0..slots.len())
                    .filter(|&i| slots[i] > 0 && flight.iter().all(|o| o.slot != i))
                    .collect::<Vec<_>>();
                let waiting = flight.iter().position(|o| !o.closed);
                if step < 0.35 && !free.is_empty() && flight.len() < 3 {
                    let slot = r.pick(&free);
                    g.run(&format!("lock({},true)", slot + 1));
                    if r.unit() < 0.15 {
                        g.run(&format!("lock({},false)", slot + 1));
                    } else if r.unit() < 0.15 && waiting.is_none() {
                        g.run("M.Window(m,0,0,{}) M.Closed(m,true)");
                    } else {
                        flight.push(Opening {
                            slot,
                            closed: false,
                            stayed: false,
                            coin: r.int(1, 499),
                            items: if r.unit() < 0.5 { r.int(1, 2) } else { 0 },
                            busy,
                        });
                    }
                } else if step < 0.7
                    && let Some(i) = waiting
                {
                    let o = &mut flight[i];
                    o.closed = true;
                    g.run(&format!("close({})", o.coin));
                } else if flight.iter().any(|o| o.closed) {
                    let mut leaving = vec![];
                    flight.retain_mut(|o| {
                        if !o.closed {
                            return true;
                        }
                        if !o.stayed && r.unit() >= 0.7 {
                            o.stayed = true;
                            return true;
                        }
                        slots[o.slot] -= 1;
                        g.run(&format!("remove({},{})", o.slot + 1, o.items));
                        leaving.push((o.busy, o.coin, o.items));
                        false
                    });
                    let mixed = leaving.len() > 1 && leaving.iter().any(|o| o.2 > 0);
                    for (busy, coin, n) in leaving {
                        let items = if mixed || busy || n == 0 {
                            json!({})
                        } else {
                            json!({"4306":n})
                        };
                        owed.push(json!([
                            5523,
                            (!busy).then_some(coin),
                            items,
                            (!busy).then_some(mixed),
                            busy.then_some(true)
                        ]));
                    }
                    g.run("bags()");
                } else if flight.is_empty() {
                    g.run("bags()");
                }
            }
            let out = g.eval("return out");
            let out = out.as_array().map(Vec::as_slice).unwrap_or_default();
            reader(&h, out)?;
            let got = out
                .iter()
                .map(|r| {
                    json!([
                        r["id"],
                        r["copper"],
                        r.get("items").cloned().unwrap_or(json!({})),
                        r["mixed"],
                        r["busy"]
                    ])
                })
                .collect::<Vec<_>>();
            assert_eq!(got, owed, "seed {seed}");
        }
        Ok(())
    })
}

#[derive(Default)]
struct Character {
    done: BTreeSet<u32>,
    rep: BTreeMap<u32, (u32, u32)>,
}

#[test]
fn character_state() {
    let mut g = model();
    g.fixture("state");
    with_tools(|py| {
        let h = py.import("harvest")?;
        for seed in 1..=300 {
            let mut r = Random::new(seed);
            let mut chars = [Character::default(), Character::default()];
            let mut chunks = Vec::<String>::new();
            let (mut on, mut t, mut t0, mut who) = (true, 1000, 0, 0);
            g.run("reset()");
            for _ in 0..r.int(5, 60) {
                let step = r.unit();
                t += r.int(1, 100);
                if step < 0.15 || chunks.is_empty() {
                    who = r.below(2) as usize;
                    chunks.push(format!(
                        "0 session start=login schema=7 time={t} character=c{}",
                        who + 1
                    ));
                    t0 = t;
                    continue;
                }
                if step < 0.2 {
                    on = !on;
                    continue;
                }
                if step < 0.23 {
                    g.run("reset()");
                    continue;
                }
                let c = &mut chars[who];
                let name = ["c1", "c2"][who];
                let mut input = json!({"who":name,"on":on,"dt":t-t0});
                let quests = step < 0.6;
                if quests {
                    for _ in 0..r.pick(&[0, 1, 1, 3]) {
                        c.done.insert(r.int(1, 40));
                    }
                    if r.unit() < 0.1 && !c.done.is_empty() {
                        let id = r.pick(&c.done.iter().copied().collect::<Vec<_>>());
                        c.done.remove(&id);
                    }
                    input["done"] = json!(c.done);
                } else {
                    for _ in 0..r.int(0, 3) {
                        let reaction = r.int(1, 8);
                        let standing = r.int(0, 42000);
                        c.rep.insert(r.int(1, 6), (reaction, standing));
                    }
                    if c.rep.is_empty() {
                        continue;
                    }
                    input["rows"]=Value::Array(c.rep.iter().map(|(id,(reaction,standing))|json!({"faction":id,"reaction":reaction,"standing":standing})).collect());
                }
                let line = g.call("return update(...)", &input);
                if let Some(line) = line.as_str() {
                    write!(chunks.last_mut().unwrap(), "\n{line}").unwrap();
                    let recs = h.call_method1("records", (&chunks,))?;
                    if quests {
                        let state = h
                            .call_method1("quests", (recs,))?
                            .get_item(name)?
                            .get_item("done")?;
                        assert_eq!(
                            state
                                .extract::<BTreeMap<u32, u32>>()?
                                .into_keys()
                                .collect::<BTreeSet<_>>(),
                            c.done,
                            "seed {seed}"
                        );
                    } else {
                        let state = h.call_method1("standings", (recs,))?.get_item(name)?;
                        assert_eq!(state.len()?, c.rep.len());
                        for (f, (reaction, _)) in &c.rep {
                            assert!(
                                state.get_item(f)?.get_item(-1)?.get_item(1)?.eq(reaction)?,
                                "seed {seed}"
                            );
                        }
                    }
                }
            }
        }
        Ok(())
    })
}
