//! Publish Availability.lua from EG Link and client recipe definitions.
use crate::{
    crafts, eglink,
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
struct Evidence(Map<u32, Map<String, String>>);

fn entries(v: &Value) -> impl Iterator<Item = (&String, &Value)> {
    v.as_object().into_iter().flatten()
}

impl Evidence {
    fn add(&mut self, id: u32, source: &str, why: &str) {
        if id != 0 {
            self.0.entry(id).or_default().insert(source.into(), why.into());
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
                    self.add(id.parse().map_err(Error::other)?, "defined:eglink-quest", &why);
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
                        self.add(id, key, &why)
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
            self.add(id, "defined:recipe", &format!("Recipe in client data: {list}"))
        }
    }

    fn publish(self, path: &Path, batch: &str) -> io::Result<()> {
        let mut out = format!("WowCompanionItems.baked = \"{batch}\"\nWowCompanionItems.evidence = [==[\n\n");
        for (id, fields) in &self.0 {
            let label = gamedata::availability_label(fields);
            write!(out, "{id}\t{label}").unwrap();
            for (key, value) in fields {
                write!(out, "\t{key}={value}").unwrap();
            }
            out.push('\n');
        }
        out.push_str("]==]\n");
        if gamedata::decode_availability(&out)? != (self.0.into_iter().collect(), batch.to_owned()) {
            return Err(Error::other("availability batch failed round trip"));
        }
        wow_companion_settings::replace_file(path, out)
    }
}

pub(crate) fn bake() -> io::Result<()> {
    let base = wow_companion_settings::resolve_dir()?;
    let settings = wow_companion_settings::Settings::load();
    let client = settings.get("addons").and_then(|a| wow_companion_settings::client_dir(Path::new(a)));
    let target = gamedata::bake_build(&base, client)?;
    let mut evidence = Evidence::default();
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
    let batch = format!("{target} / {}", items::format_local_minute(now));
    let n = evidence.0.len();
    evidence.publish(&gamedata::availability_path(), &batch)?;
    println!("{n} items with evidence");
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
            let reason = &fields["defined:eglink-quest"];
            let (_, build) = reason.strip_suffix(')').unwrap().split_once("Forever ").unwrap();
            gamedata::validate_build(build).unwrap();
        }
    }

    #[test]
    fn only_public_evidence_can_replace_a_shipped_pack() {
        let path = std::env::temp_dir().join(format!("wc-availability-{}.lua", std::process::id()));
        std::fs::write(&path, "previous batch").unwrap();
        let mut public = Evidence::default();
        public.add(1, "defined:eglink-quest", "Reward");
        public.add(2, "observed:eglink-use", "Used");
        public.recipes([(4, 22), (4, 10), (4, 22)].into_iter());
        public.publish(&path, "test").unwrap();
        let text = std::fs::read_to_string(&path).unwrap();
        assert!(text.contains("1\tEG Link quest data\t"));
        assert!(text.contains("2\tRecorded by EG Link players\t"));
        assert!(text.contains("4\tGame data only\tdefined:recipe=Recipe in client data: 10, 22\n"));
        for source in ["observed:harvest-loot", "observed:ah", "observed:unknown"] {
            let mut mixed = Evidence::default();
            mixed.add(2, "observed:eglink-use", "Used");
            mixed.add(2, source, "private");
            let error = mixed.publish(&path, "mixed").unwrap_err();
            assert!(error.to_string().contains(source));
            assert_eq!(std::fs::read_to_string(&path).unwrap(), text);
        }
        std::fs::remove_file(path).unwrap();
    }
}
