//! Publish Availability.lua from positive observations and separately labelled definitions.
use crate::{
    auctions, crafts, eglink, harvest,
    items::{self, gamedata},
};
use serde_json::Value;
use std::{
    collections::{BTreeMap as Map, BTreeSet},
    fmt::Write,
    io::{self, Error},
    path::Path,
};

#[derive(Default)]
struct Evidence(Map<u32, Map<String, (i64, String)>>);

fn entries(v: &Value) -> impl Iterator<Item = (&String, &Value)> {
    v.as_object().into_iter().flatten()
}

impl Evidence {
    fn add(&mut self, id: u32, source: &str, why: &str, at: i64) {
        if id == 0 {
            return;
        }
        let e = self.0.entry(id).or_default().entry(source.to_owned()).or_default();
        if (at, why) > (e.0, e.1.as_str()) {
            *e = (at, why.to_owned())
        }
    }

    fn quests(&mut self, generation: &eglink::Generation) -> io::Result<()> {
        let mut quests = 0;
        generation.tables(&["quest"], |_, q, row| {
            quests += 1;
            let cols: Vec<_> = row.split('\t').collect();
            let index = cols.get(12).ok_or_else(|| Error::other("invalid quest record"))?;
            if cols[9].is_empty() && cols[10].is_empty() {
                return Ok(());
            }
            let build = generation.build(index)?;
            let why = format!("EG Link quest cache lists a reward for quest {q} (Forever {build})");
            for rewards in &cols[9..=10] {
                for reward in rewards.split(';').filter(|s| !s.is_empty()) {
                    let (id, _) = reward.split_once(',').ok_or_else(|| Error::other("invalid quest reward"))?;
                    self.add(id.parse().map_err(Error::other)?, "defined:eglink-quest", &why, 0);
                }
            }
            Ok(())
        })?;
        if quests == 0 {
            return Err(Error::other("missing quest catalog"));
        }
        Ok(())
    }

    fn crowd(&mut self, base: &Path) -> io::Result<()> {
        let generation = eglink::Generation::load()?;
        self.quests(&generation)?;
        generation.datasets(base, &["item_uses", "loot", "vendors"], |build, name, data| {
            let doc: Value = serde_json::from_slice(data)?;
            let m = &doc["meta"];
            if m["product"] != "wowf" || m["clientBuild"] != build || m["dataset"] != name {
                return Err(Error::other(format!("wrong {name} provenance for {build}")));
            }
            let (section, field, key, why) = match name {
                "item_uses" => ("quests", "uses", "observed:eglink-use", "Used by a player"),
                "loot" => ("sources", "drops", "observed:eglink-loot", "Recorded in loot"),
                "vendors" => ("vendors", "sources", "observed:eglink-vendor", "Listed by a vendor"),
                _ => unreachable!(),
            };
            let why = format!("{why} (EG Link, Forever {build} dataset)");
            for (_, r) in entries(&doc[section]) {
                let rows = match name {
                    "loot" => &r["items"],
                    "vendors" => &r["entries"],
                    _ => r,
                };
                for (i, v) in entries(rows) {
                    if v[field].as_u64().unwrap_or_default() > 0 {
                        let id = if name == "vendors" {
                            v["itemId"].as_u64().unwrap_or_default() as u32
                        } else {
                            i.parse().map_err(Error::other)?
                        };
                        self.add(id, key, &why, 0)
                    }
                }
            }
            Ok(())
        })
    }

    fn recipes(&mut self, outputs: impl Iterator<Item = (u32, u32)>) {
        let mut routes: Map<u32, BTreeSet<u32>> = Map::new();
        for (item, spell) in outputs {
            routes.entry(item).or_default().insert(spell);
        }
        for (id, spells) in routes {
            let list = spells.iter().map(u32::to_string).collect::<Vec<_>>().join(", ");
            self.add(id, "defined:recipe", &format!("Recipe in client data: {list}"), 0)
        }
    }

    fn publish(self, path: &Path, batch: &str) -> io::Result<()> {
        let mut out = format!("WowCompanionItems.baked = \"{batch}\"\nWowCompanionItems.evidence = [==[\n\n");
        let mut expected = std::collections::HashMap::new();
        for (id, fields) in self.0 {
            let label = if fields.keys().any(|s| s.starts_with("observed:harvest-")) {
                "Recorded in play"
            } else if fields.contains_key("observed:ah") {
                "Seen at auction"
            } else if fields.keys().any(|s| s.starts_with("observed:eglink-")) {
                "Recorded by EG Link players"
            } else if fields.contains_key("defined:eglink-quest") {
                "EG Link quest data"
            } else {
                "Game data only"
            };
            write!(out, "{id}\t{label}").unwrap();
            let mut values = Map::new();
            for (k, (at, mut v)) in fields {
                if !k
                    .bytes()
                    .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || matches!(b, b':' | b'-'))
                    || v.is_empty()
                    || v.contains(['\n', '\r', '\t'])
                    || v.contains("]==]")
                {
                    return Err(Error::other(format!("invalid evidence for item {id}")));
                }
                if at > 0 {
                    write!(v, " {}", auctions::utc_day(at)).unwrap()
                }
                write!(out, "\t{k}={v}").unwrap();
                values.insert(k, v);
            }
            out.push('\n');
            expected.insert(id, values);
        }
        out.push_str("]==]\n");
        if gamedata::decode_availability(&out)? != (expected, batch.to_owned()) {
            return Err(Error::other("availability batch failed round trip"));
        }
        wow_companion_settings::replace_file(path, out)
    }
}

pub(crate) fn bake() -> io::Result<()> {
    let base = gamedata::home_dir()?;
    let target = gamedata::bake_build(&base, gamedata::client_dir().as_deref())?;
    let mut evidence = Evidence::default();
    let chunks = harvest::item_observations(|id, at, key, why| evidence.add(id, &format!("observed:harvest-{key}"), why, at))?;
    if chunks == 0 {
        return Err(Error::other("missing Harvest journal"));
    }
    let (games, histories) = auctions::witnesses(&base, |id, at, why| evidence.add(id, "observed:ah", why, at))?;
    if games + histories == 0 {
        return Err(Error::other("no auction records"));
    }
    evidence.crowd(&base)?;
    let census = items::load()?;
    let mut outputs = vec![];
    for c in crafts::load_crafts(&census)? {
        for (i, _) in c.makes {
            outputs.push((i.parse().map_err(Error::other)?, c.spell.parse().map_err(Error::other)?))
        }
    }
    evidence.recipes(outputs.into_iter());
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_err(Error::other)?
        .as_secs() as i64;
    let batch = format!("{target} / {} {}", auctions::local_ymd(now), auctions::local_hm(now));
    let n = evidence.0.len();
    evidence.publish(&gamedata::availability_path(), &batch)?;
    println!("{n} items with evidence, {games} game scans, {histories} snapshot histories, {chunks} journal chunks");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn quest_rewards_identify_the_client_build() {
        let generation = eglink::Generation::load().unwrap();
        let mut evidence = Evidence::default();
        evidence.quests(&generation).unwrap();
        assert!(!evidence.0.is_empty());
        for fields in evidence.0.values() {
            let reason = &fields["defined:eglink-quest"].1;
            let (_, build) = reason.strip_suffix(')').unwrap().split_once("Forever ").unwrap();
            gamedata::validate_build(build).unwrap();
        }
    }

    #[test]
    fn observations_and_definitions_survive_atomic_publication() {
        let path = std::env::temp_dir().join(format!("wc-availability-{}.lua", std::process::id()));
        for value in ["a", "b"] {
            let mut e = Evidence::default();
            e.add(1, "defined:eglink-quest", "Reward", 0);
            e.add(2, "observed:eglink-use", "Used", 0);
            e.add(3, "observed:harvest-loot", value, 1700000000);
            e.add(3, "observed:harvest-loot", "older", 1699999999);
            e.add(5, "observed:ah", "listing", 0);
            e.recipes([(4, 22), (4, 10), (4, 22)].into_iter());
            e.publish(&path, "test / now").unwrap();
            let text = std::fs::read_to_string(&path).unwrap();
            for (i, label) in [
                "EG Link quest data",
                "Recorded by EG Link players",
                "Recorded in play",
                "Game data only",
                "Seen at auction",
            ]
            .iter()
            .enumerate()
            {
                assert!(text.contains(&format!("{}\t{label}\t", i + 1)))
            }
            let (rows, _) = gamedata::decode_availability(&text).unwrap();
            assert_eq!(rows[&3]["observed:harvest-loot"], format!("{value} 2023-11-14"));
            assert_eq!(rows[&4]["defined:recipe"], "Recipe in client data: 10, 22");
            assert_eq!(rows[&5].len(), 1);
            assert!(!rows.contains_key(&21409));
        }
        std::fs::remove_file(path).unwrap();
    }
}
