use super::gamedata;
use mlua::{Function, Lua, Table};
use std::{
    collections::{BTreeSet, HashMap, HashSet},
    fs,
    path::Path,
};

type TestResult = Result<(), Box<dyn std::error::Error>>;

fn professions(lua: &Lua) -> mlua::Result<Table> {
    lua.load(include_str!("../../addon/Compendium_Professions/Data.lua")).exec()?;
    lua.globals().get("CompendiumProfessions")
}

#[test]
fn trainer_lessons() -> TestResult {
    let lua = Lua::new();
    let pack = professions(&lua)?;
    let spells: HashMap<u32, u32> = pack.get("ProfessionSpells")?;
    let lines: BTreeSet<u32> = pack.get("ProfessionLines")?;
    assert!(spells.len() >= 100, "only {} profession spells", spells.len());
    for (spell, line) in &spells {
        assert!(lines.contains(line), "spell {spell} has unknown profession {line}");
    }

    let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("addon/Compendium_EGLink");
    for file in include_str!("../../addon/Compendium_EGLink/Compendium_EGLink.toc").lines() {
        if file.ends_with(".lua") && (file.starts_with("Data_Init_") || file.starts_with("Data_trainer_")) {
            lua.load(dir.join(file)).exec()?;
        }
    }
    lua.load("HarvestChecklist = {Sources = {
        EGLink = function() return CompendiumEGLink end,
        DropTables = function() end, Baseline = function() end
    }}").exec()?;
    lua.load(include_str!("../../addon/Harvest_Checklist/Claims.lua")).exec()?;
    let claims: Table = lua.globals().get::<Table>("HarvestChecklist")?.get("Claims")?;
    let ids: Function = claims.get("Ids")?;
    let trainer: Function = claims.get("Trainer")?;
    let mut agree = 0;
    for npc in ids.call::<Vec<u32>>("trainer")? {
        for lesson in trainer.call::<Table>(npc)?.get::<Vec<Table>>("rows")? {
            let spell = lesson.get::<u32>("spell")?;
            if let Some(&line) = spells.get(&spell)
                && let Some(skill) = lesson.get::<Option<u32>>("skill")?.filter(|&s| s != 0)
            {
                assert_eq!(skill, line, "trainer {npc} teaches spell {spell}");
                agree += 1;
            }
        }
    }
    assert!(agree > 0, "no profession lessons in EG Link");
    println!("{agree} trainer lessons agree with ProfessionSpells");
    Ok(())
}

#[test]
fn catalog() -> TestResult {
    let lua = Lua::new();
    let pack = professions(&lua)?;
    let skills: HashMap<u32, u32> = pack.get("RecipeSkill")?;
    for (spell, skill) in [(19058, 225), (10511, 185), (19049, 235), (2152, 1)] {
        assert_eq!(skills.get(&spell), Some(&skill), "skill for recipe {spell}");
    }
    let recipes: Table = pack.get("Recipes")?;
    let group: HashMap<u32, u32> = pack.get("RecipeGroup")?;
    let groups: HashMap<u32, Table> = pack.get("RecipeGroups")?;
    for (spell, id, name) in [(439116, 2597, "Season of Discovery"), (10511, 2563, "Mail Chestguards")] {
        assert_eq!(group.get(&spell), Some(&id), "group for recipe {spell}");
        assert_eq!(groups[&id].get::<String>(1)?, name);
    }
    let last = groups[&2597].get::<u32>(2)?;
    assert_eq!(groups[&2597].get::<mlua::Value>(3)?, mlua::Value::Boolean(true));
    for (&id, row) in &groups {
        assert!(row.get::<u32>(2)? <= last, "group {id} follows Season of Discovery");
    }
    for (spell, id) in group {
        assert!(recipes.contains_key(spell)?, "group {id} contains unknown recipe {spell}");
        assert!(groups.contains_key(&id), "recipe {spell} has unknown group {id}");
    }
    Ok(())
}

fn columns<const N: usize>(dir: &Path, table: &str, names: [&str; N]) -> impl Iterator<Item = [String; N]> {
    let path = dir.join(format!("{table}.csv"));
    let bytes = fs::read(&path).unwrap_or_else(|err| panic!("{}: {err}", path.display()));
    let (headers, rows) = gamedata::parse_csv(&bytes);
    let indices = names.map(|name| {
        headers.iter().position(|h| h == name).unwrap_or_else(|| panic!("{table} lacks {name}"))
    });
    rows.into_iter().map(move |mut row| indices.map(|i| std::mem::take(&mut row[i])))
}

#[test]
fn client_crafts() -> TestResult {
    let Some(build) = gamedata::local_build()? else {
        println!("no local Forever build");
        return Ok(());
    };
    gamedata::validate_build(&build)?;
    let dir = gamedata::home_dir()?.join("gamedata").join(&build);
    if !dir.join("Profession.csv").try_exists()? {
        println!("no Profession.csv for {build}");
        return Ok(());
    }
    let lua = Lua::new();
    let pack = professions(&lua)?;
    let lines: BTreeSet<u32> = columns(&dir, "Profession", ["SkillLineID"])
        .map(|[id]| id.parse()).collect::<Result<_, _>>()?;
    assert_eq!(lines, pack.get::<BTreeSet<u32>>("ProfessionLines")?);
    let mut crafts = HashSet::new();
    for [line, spell] in columns(&dir, "SkillLineAbility", ["SkillLine", "Spell"]) {
        if lines.contains(&line.parse::<u32>()?) {
            crafts.insert(spell);
        }
    }
    let linked: HashSet<_> = columns(&dir, "ItemXItemEffect", ["ItemEffectID", "ItemID"])
        .filter(|[_, item]| item.parse::<u32>().is_ok())
        .map(|[effect, _]| effect)
        .collect();
    for [id, trigger, spell] in columns(&dir, "ItemEffect", ["ID", "TriggerType", "SpellID"]) {
        if trigger == "0" && linked.contains(&id) {
            crafts.insert(spell);
        }
    }
    let making: HashMap<u32, Vec<u32>> = pack.get("RecipesMaking")?;
    let mut checked = 0;
    let effects = columns(&dir, "SpellEffect", ["SpellID", "Effect", "EffectItemType", "DifficultyID"]);
    for [spell, effect, item, difficulty] in effects {
        if effect != "24" || difficulty != "0" || item.is_empty() || item == "0" || !crafts.contains(&spell) {
            continue;
        }
        let (item, spell) = (item.parse::<u32>()?, spell.parse::<u32>()?);
        assert!(making.get(&item).is_some_and(|v| v.contains(&spell)), "RecipesMaking[{item}] lacks {spell}");
        checked += 1;
    }
    assert!(checked > 0, "no client crafts for {build}");
    println!("{checked} create-item effects checked for {build}");
    Ok(())
}
