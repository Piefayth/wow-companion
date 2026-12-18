use super::*;
use sha2::{Digest, Sha256};

#[test]
fn precompute() {
    let mut g = pack_world(17);
    g.projection();
    for source in ["EGLink", "DropTables", "Baseline"] {
        let dir = format!("Compendium_{source}");
        let toc = addon(&format!("{dir}/{dir}.toc"));
        let indices = toc
            .lines()
            .filter(|s| s.starts_with("Data_Index"))
            .collect::<Vec<_>>();
        assert_eq!(indices.len(), 1);
        if source == "Baseline" {
            let folder = Path::new(ROOT).join("addon").join(&dir);
            assert_eq!(
                folder
                    .read_dir()
                    .unwrap()
                    .filter(|f| f
                        .as_ref()
                        .unwrap()
                        .file_name()
                        .to_str()
                        .unwrap()
                        .starts_with("Data_Index_"))
                    .count(),
                1
            );
            for file in toc.lines().filter(|s| s.ends_with(".lua")) {
                let data = fs::read(folder.join(file)).unwrap();
                assert!(!data.contains(&b'\r') && data.len() < 32_000_000, "{file}");
            }
            g.toc(&dir);
        }
        let pack = format!("Compendium{source}");
        g.set("PACK_NAME", &json!(pack));
        let body = g.eval(include_str!("regenerate.lua"));
        let body = body.as_str().unwrap();
        assert_eq!(
            indices[0],
            format!(
                "Data_Index_{:.16}.lua",
                format!("{:x}", Sha256::digest(body))
            )
        );
        assert!(body.len() < 32_000_000);
        assert_eq!(addon(&format!("{dir}/{}", indices[0])), body);
        assert!(g.eval(include_str!("constants.lua")).as_u64().unwrap() < 131072);
    }
    g.fixture("compendium/demand");
}
#[test]
fn travel() {
    let mut g = empty();
    g.exec("cpu=WOWSIM_WALL_MS");
    g.fixture("compendium/travel");
    let mut g = Game::setup(Input::Journal(json!([]), 17), true);
    g.files("WowCompanion_Panels", "PanelBuild");
    g.fixture("compendium/evidence");
}
#[test]
fn eglink_gaps() {
    let mut g = pack_world(0);
    for gap in [
        include_str!("gap4.lua"),
        include_str!("gap6.lua"),
        include_str!("gap8.lua"),
    ] {
        assert_eq!(g.eval(gap), json!({}));
    }
    let mut g = pack_world(0);
    g.files("WowCompanion_Items", "Items Data");
    g.exec(
        "assert(not HarvestChecklist.Claims.BaselineHas()); HarvestChecklist.Claims.Generation()",
    );
    g.toc("Compendium_Baseline");
    g.fixture("compendium/baseline");
}
#[test]
fn spell_catalog() {
    let mut g = Game::new();
    g.files("Harvest_Checklist", "Spells");
    g.exec("assert(not HarvestChecklist.Spells.Has(1))");
    g.files("Harvest_Checklist", "Sources");
    for file in addon("Compendium_Spells/Compendium_Spells.toc")
        .lines()
        .filter(|s| s.ends_with(".lua"))
    {
        let source = addon(&format!("Compendium_Spells/{file}"));
        let constants = g.0.eval_json(
            include_str!("spell_chunk.lua"),
            &format!("@{file}"),
            &json!(source),
        ).unwrap();
        assert!(constants.as_u64().unwrap() < 262143, "{file}: {constants}");
    }
    g.exec("local p=CompendiumSpells.shipped assert(p.schema==1 and p.build and p.counts.total>0)");
    g.fixture("compendium/spell_catalog");
    g.fixture("compendium/spell_mine");
    g.exec("local n=0 HarvestChecklist.Spells.Each(function(_,_,_,seen) if seen then n=n+1 end end) assert(n==3)");
    g.fixture("compendium/spell_casters");
}
#[test]
fn optional_spell_packs() {
    for local_first in [true, false] {
        let mut g = empty();
        g.exec("CompendiumSpells={}");
        g.fixture("compendium/spell_search");
        if local_first {
            g.fixture("compendium/spell_mine");
            g.exec("assert(S.Has(1) and S.Get(1).name=='Spell #1' and S.Get(1).kinds==3 and #S.OfItem(100)==0)");
            g.fixture("compendium/spell_data");
        } else {
            g.fixture("compendium/spell_data");
            g.exec("assert(S.Has(1) and not S.Get(55) and #S.OfCreature(20)==0)");
            g.fixture("compendium/spell_mine");
        }
        g.fixture("compendium/spell_filters");
        g.files("Harvest_Checklist", "Spells Sources");
        g.exec(
            "assert(S==HarvestChecklist.Spells and S.Get(1).seen and S.PlayerCast(19049))
 CompendiumSpells.mine=nil
 local seen=0 S.Each(function(_,_,_,obs) if obs then seen=seen+1 end end)
 assert(not S.Get(4) and seen==0)
 CompendiumSpells.shipped=nil
 S.Each(function() error('stale catalog') end)",
        );
    }
}
#[test]
fn plate_contract() {
    empty().fixture("compendium/plate_contract")
}
#[test]
fn passes() {
    let mut g = empty();
    g.fixture("spatial");
    g.fixture("compendium/passes")
}
#[test]
fn drop_geography() {
    claimed().fixture("compendium/drop_geography")
}
#[test]
fn orgrimmar() {
    let mut g = maps::bookmap();
    for file in addon("Compendium_EGLink/Compendium_EGLink.toc")
        .lines()
        .filter(|f| f.starts_with("Data_Init_") || f.starts_with("Data_npc_"))
    {
        g.files("Compendium_EGLink", file.strip_suffix(".lua").unwrap());
    }
    g.fixture("compendium/orgrimmar");
}

#[test]
fn published_chunks() {
    use std::collections::BTreeSet;
    for pack in [
        "Compendium_Spells",
        "Compendium_DropTables",
        "Compendium_EGLink",
    ] {
        let dir = Path::new(ROOT).join("addon").join(pack);
        let manifest = addon(&format!("{pack}/{pack}.toc"));
        let mut listed = BTreeSet::new();
        for file in manifest.lines().filter_map(|line| {
            line.strip_prefix("## X-Data-License: ")
                .or_else(|| line.ends_with(".lua").then_some(line))
        }) {
            assert!(listed.insert(file.to_owned()), "{file}");
            let data = fs::read(dir.join(file)).unwrap();
            let stem = Path::new(file).file_stem().unwrap().to_str().unwrap();
            if let Some((_, digest)) = stem.rsplit_once('_')
                && digest.len() == 16
            {
                assert_eq!(
                    digest,
                    &format!("{:x}", Sha256::digest(&data))[..16],
                    "{file}"
                );
            } else {
                assert!(
                    Regex::new(r"^Data(_[a-zA-Z]+\d+)?$")
                        .unwrap()
                        .is_match(stem),
                    "{file}"
                );
            }
            assert!(!data.is_empty());
        }
        assert!(!listed.is_empty());
        let present = fs::read_dir(dir)
            .unwrap()
            .map(|f| f.unwrap().file_name().into_string().unwrap())
            .filter(|f| f.ends_with(".lua") || f.starts_with("LICENSE-DATA_"))
            .collect::<BTreeSet<_>>();
        assert_eq!(listed, present);
    }
}
#[test]
fn eglink_records() {
    claimed().fixture("compendium/eglink_records");
}

#[test]
fn place_evidence() {
    empty().fixture("compendium/place_evidence");
}

#[test]
fn catalog_db2() {
    let mut g = Game::new();
    g.toc("Compendium_Spells");
    let build = g.eval("return CompendiumSpells.shipped.build");
    let table = |name| wc_nav::gamedata::load_table(build.as_str().unwrap(), name).unwrap();
    let names = table("SpellName");
    let id = names.col("ID").unwrap();
    let name = names.col("Name_lang").unwrap();
    let mut rows = json!({});
    for row in &names.rows {
        rows[&row[id]] = json!([row[name].trim(), 0, false, 0]);
    }
    for (file, keys) in [
        ("SpellMisc", ["SchoolMask", "Attributes_0"]),
        ("SpellCooldowns", ["RecoveryTime", "CategoryRecoveryTime"]),
    ] {
        let t = table(file);
        let id = t.col("SpellID").unwrap();
        let difficulty = t.col("DifficultyID").unwrap();
        let [a, b] = keys.map(|name| t.col(name).unwrap());
        for row in &t.rows {
            if row[difficulty] != "0" {
                continue;
            }
            let Some(entry) = rows.get_mut(&row[id]) else {
                continue;
            };
            let a = row[a].parse::<i64>().unwrap();
            let b = row[b].parse::<i64>().unwrap();
            if file == "SpellMisc" {
                entry[1] = json!(a);
                entry[2] = json!(b & 32 != 0);
            } else {
                entry[3] = json!(a.max(b))
            }
        }
    }
    g.set("DB2", &rows);
    g.exec(
        "local p=CompendiumSpells.shipped local n=0
 for id,row in pairs(p.spells) do
 local r=assert(DB2[tostring(id)],id)
 assert(row[1]==r[1] and #row[1]>0,id)
 assert((row[2].school or 0)==r[2] and (row[2].passive or false)==r[3],id)
 assert((row[2].cdMs or 0)==r[4],id)
 n=n+1
 end
 assert(n==p.counts.total)",
    );
}
