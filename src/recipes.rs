//! Resolve each query against one client census, with personal and recorded sources kept distinct.
use crate::{
    compendium,
    crafts::{self, Craft},
    eglink::Generation,
    harvest,
    items::{self, Census},
    market::money,
};
use std::{
    collections::{BTreeMap, BTreeSet},
    io,
};

fn item(census: &Census, id: &str) -> String {
    let Some(it) = id.parse().ok().and_then(|n| census.get(n)) else {
        return format!("item {id} (no source names it)");
    };
    let skill = it
        .skill
        .filter(|&s| s != 0)
        .map(|s| {
            let name = crafts::skill_name(&s.to_string())
                .map(str::to_owned)
                .unwrap_or_else(|| format!("skill {s}"));
            format!(", needs {name} {}", it.skill_rank.unwrap_or_default())
        })
        .unwrap_or_default();
    let bind = match it.bonding {
        Some(0) => "no bind",
        Some(1) => "binds on pickup",
        Some(2) => "binds on equip",
        Some(3) => "binds on use",
        Some(4) => "quest item",
        _ => "binding unknown",
    };
    let price = |n: Option<i64>| n.map(|v| money(v as f64)).unwrap_or_else(|| "?".into());
    format!(
        "{id} {} ({}){skill}, {bind}, buy {}, sells for {}",
        it.name.as_deref().unwrap_or("?"),
        it.state,
        price(it.buy),
        price(it.sell)
    )
}

#[derive(Default)]
struct Terms {
    sellers: BTreeMap<u32, Vec<String>>,
    lessons: BTreeMap<(u32, u32), Vec<String>>,
}

fn prices(regular: &str, discounted: &str) -> String {
    let mut lines = Vec::new();
    for (i, price) in regular.split('/').enumerate() {
        if let Ok(n) = price.parse::<u64>() {
            lines.push(format!("standing {}: {}", i + 4, money(n as f64)));
        }
    }
    for row in discounted.split('+') {
        if let Some((rank, rest)) = row.split_once(':')
            && let Some((standing, price)) = rest.split_once(':')
            && let Ok(n) = price.parse::<u64>()
        {
            lines.push(format!("Bartering {rank} standing {standing}: {}", money(n as f64)));
        }
    }
    if lines.is_empty() {
        "price unknown".into()
    } else {
        lines.join(", ")
    }
}

impl Terms {
    fn load() -> io::Result<Self> {
        let mut out = Self::default();
        let generation = Generation::load()?;
        generation.tables(&["vendor","trainer"],|kind,id,text| {
            let npc = id.parse::<u32>().map_err(io::Error::other)?;
            let mut fields = text.split('\t');
            let rows = fields.next().unwrap_or("");
            let build = fields.next().unwrap_or("");
            for row in rows.split(';') {
                let parts: Vec<_> = row.split(',').collect();
                let p = |i:usize|parts.get(i).copied().filter(|s|!s.is_empty()).unwrap_or("?");
                if kind=="vendor" {
                    let Some(item) = p(0).strip_prefix('i').and_then(|v|v.parse().ok()) else {continue};
                    let costs = p(5).split('+').filter_map(|v| {
                        let (id, count)=v.split_once('x')?;
                        let (kind,id)=id.split_at_checked(1)?;
                        let label=match kind {"i"=>"item","c"=>"currency",_=>return None};
                        Some(format!("{count} x {label} {id}"))
                    }).collect::<Vec<_>>();
                    out.sellers.entry(item).or_default().push(format!(
                        "EG Link seller NPC {npc}, build {}: {}, stack {}, limited {}, maximum seen {}, {}, additional costs {:?}",
                        generation.build(build)?,p(6),p(1).parse::<u32>().unwrap_or(1),p(2)=="1",p(3),prices(p(4),p(7)),costs));
                } else if let Ok(spell) = p(0).parse() {
                    let abilities = p(6).split('+')
                        .map(|s|percent_encoding::percent_decode_str(s).decode_utf8_lossy())
                        .collect::<Vec<_>>().join(", ");
                    let version = if p(9)=="?" {build} else {p(9)};
                    out.lessons.entry((spell,npc)).or_default().push(format!(
                        "EG Link trainer NPC {npc}, build {}: service {spell}, level {}, skill {}, rank {}, abilities {}, profession {}, step {}, {}",
                        generation.build(version)?,p(1),p(2),p(3),abilities,p(7),p(8),prices(p(4),p(5))));
                }
            }
            Ok(())
        })?;
        Ok(out)
    }

    fn sellers(&self, id: u32) {
        for line in self.sellers.get(&id).into_iter().flatten() {
            println!("{line}");
        }
    }

    fn craft(&self, c: &Craft, census: &Census, lists: &harvest::HarvestLists) -> io::Result<()> {
        println!("== {} {}", c.spell, c.name);
        if let (Some(y), Some(g)) = (c.yellow, c.grey) {
            println!(
                "{}, learnt at {}, yellow {y}, grey {g}, AcquireMethod {}",
                c.skill.as_deref().unwrap_or("?"),
                c.learn
                    .map(|v| v.to_string())
                    .unwrap_or_else(|| "the rank its trainer asks".into()),
                c.acquire.as_deref().unwrap_or("?")
            );
        }
        for (id, n) in &c.reagents {
            let name = id
                .parse()
                .ok()
                .and_then(|id| census.get(id))
                .and_then(|i| i.name.as_deref())
                .unwrap_or("?");
            println!("reagent: {id} {name} x{n}");
        }
        for (id, n) in &c.makes {
            println!("makes: {n} x {}", item(census, id));
        }
        if c.cooldown == 0 {
            println!("cooldown: none");
        } else {
            println!(
                "cooldown: {} s{}",
                c.cooldown as f64 / 1000.,
                c.shared
                    .as_ref()
                    .map(|s| format!(", shared by {s}"))
                    .unwrap_or_default()
            );
        }
        if let Some(id) = &c.used {
            println!("by using item {}", item(census, id));
        }
        let spell = c.spell.parse().map_err(io::Error::other)?;
        let (patterns, teachers) = compendium::recipe_sources(spell)?;
        let patterns: BTreeSet<_> = patterns
            .iter()
            .copied()
            .chain(c.taught.iter().filter_map(|v| v.parse::<u32>().ok()))
            .collect();
        for &id in &patterns {
            println!("taught by item {}", item(census, &id.to_string()));
            self.sellers(id);
            let seen = lists.vendor_lines(|_, item| item == i64::from(id));
            if !seen.is_empty() {
                println!("{seen}");
            }
        }
        for &npc in teachers {
            if let Some(lines) = self.lessons.get(&(spell, npc)) {
                for line in lines {
                    println!("{line}");
                }
            } else {
                println!("Recorded teacher NPC {npc} (Compendium recipe index)");
            }
        }
        let seen = lists.trainer_lines(|_, id, _| id == Some(i64::from(spell)));
        if !seen.is_empty() {
            println!("{seen}");
        }
        if c.acquire.as_deref() == Some("1") {
            println!("learned with the profession (AcquireMethod 1)");
        } else if seen.is_empty() && teachers.is_empty() && patterns.is_empty() && c.used.is_none() {
            println!("No recorded teacher or pattern");
        }
        Ok(())
    }
}

pub(crate) fn command(args: &[String]) -> io::Result<()> {
    let Some((mode, words)) = args.split_first() else {
        return Err(io::Error::other("expected a recipe mode"));
    };
    let census = items::load()?;
    if mode == "catalogue" && words.is_empty() {
        let all = crafts::load_crafts(&census)?;
        let catalog: BTreeMap<_, _> = all.iter().map(|c| (&c.spell, c)).collect();
        println!("{}", serde_json::to_string(&catalog)?);
        return Ok(());
    }
    if words.is_empty() || !matches!(mode.as_str(), "recipe" | "item" | "uses" | "makes") {
        return Err(io::Error::other("expected recipe|item|uses|makes NAME_OR_ID"));
    }
    let query = words.join(" ");
    let lists = harvest::vendors_and_trainers()?;
    let terms = Terms::load()?;
    if mode == "item" {
        for id in census.resolve(&query) {
            println!("== {}", item(&census, &id.to_string()));
            terms.sellers(id);
            for e in census.effects_by_item.get(&id).into_iter().flatten() {
                println!(
                    "{} spell {} {}",
                    if e.trigger == 6 { "teaches" } else { &e.trigger_name },
                    e.spell_id,
                    e.spell_name
                );
            }
            let seen = lists.vendor_lines(|_, item| item == i64::from(id));
            if !seen.is_empty() {
                println!("{seen}");
            }
        }
        return Ok(());
    }
    let crafts = crafts::load_crafts(&census)?;
    if mode == "recipe" {
        let want = query.to_lowercase();
        let mut hits: Vec<_> = crafts
            .iter()
            .filter(|c| c.skill.as_deref().is_some_and(|s| s.to_lowercase() == want))
            .collect();
        if hits.is_empty() {
            let mut ids: Vec<u32> = census
                .spell_names
                .iter()
                .filter_map(|(&id, s)| (s.to_lowercase() == want).then_some(id))
                .collect();
            if let Ok(id) = query.parse() {
                ids = vec![id];
            } else if ids.is_empty() {
                ids.extend(
                    census
                        .spell_names
                        .iter()
                        .filter_map(|(&id, s)| s.to_lowercase().contains(&want).then_some(id)),
                );
                ids.sort_unstable();
                ids.truncate(10);
            }
            ids.sort_unstable();
            for id in ids {
                if let Some(c) = crafts.iter().find(|c| c.spell == id.to_string()) {
                    hits.push(c);
                } else {
                    println!(
                        "== {id} {}: no recipe line and no item makes anything with it",
                        census.spell_names.get(&id).map_or("?", String::as_str)
                    );
                }
            }
        }
        for c in hits {
            terms.craft(c, &census, &lists)?;
        }
    } else {
        for id in census.resolve(&query) {
            let key = id.to_string();
            let mut hits: Vec<_> = crafts
                .iter()
                .filter(|c| {
                    if mode == "uses" {
                        c.reagents.iter().any(|(i, _)| i == &key)
                    } else {
                        c.makes.iter().any(|(i, _)| i == &key)
                    }
                })
                .collect();
            hits.sort_by_key(|c| (&c.skill, c.learn.or(c.yellow).unwrap_or_default(), &c.name));
            println!(
                "### {id} {}: {} crafts ({mode})",
                census.get(id).and_then(|i| i.name.as_deref()).unwrap_or("?"),
                hits.len()
            );
            for c in hits {
                terms.craft(c, &census, &lists)?;
            }
        }
    }
    Ok(())
}

#[test]
fn both_recorded_sellers_retain_their_terms() {
    let terms = Terms::load().unwrap();
    assert_eq!(terms.sellers[&252850].len(), 2);
}
