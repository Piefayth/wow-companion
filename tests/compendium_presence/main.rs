use mlua::{Lua, LuaSerdeExt};
use serde_json::{Value, json};
use std::{
    fs,
    path::{Path, PathBuf},
    process::Command,
};

const COMPANION: &str = env!("CARGO_BIN_EXE_wow-companion");

fn availability(path: Option<&Path>) -> Value {
    let out = Command::new(COMPANION)
        .args(["items", "availability"])
        .args(path)
        .output()
        .unwrap();
    assert!(out.status.success(), "{out:?}");
    serde_json::from_slice(&out.stdout).unwrap()
}

#[test]
fn projections() -> Result<(), Box<dyn std::error::Error>> {
    let lua = Lua::new();
    let load = |file: &str| lua.load(Path::new("addon").join(file).as_path()).exec();
    load("WowCompanion_Items/Items.lua")?;
    lua.load("local a,b,c=WowCompanionItems.Availability(1) assert(not a and not b and c=='Evidence not loaded')").exec()?;
    load("WowCompanion_Items/Availability.lua")?;
    let status = availability(None);
    lua.load(include_str!("availability.lua"))
        .call::<()>(lua.to_value(&status)?)?;
    let items = Command::new(COMPANION)
        .args(["items", "--", "1000000"])
        .output()?;
    assert!(
        items.status.success()
            && String::from_utf8_lossy(&items.stdout).contains("1000000: definition unknown"),
        "{items:?}"
    );
    load("Compendium_Professions/Data.lua")?;
    for dir in [
        "Compendium_EGLink",
        "Compendium_DropTables",
        "WowCompanion_Items",
    ] {
        for file in fs::read_to_string(format!("addon/{dir}/{dir}.toc"))?.lines() {
            if file.ends_with(".lua") {
                load(&format!("{dir}/{file}"))?;
            }
            if let Some(name) = file.strip_prefix("## X-Data-License: ") {
                assert!(Path::new("addon").join(dir).join(name).is_file());
            }
        }
    }
    for file in ["Sources", "Claims", "Find"] {
        load(&format!("Harvest_Checklist/{file}.lua"))?;
    }
    lua.load(include_str!("catalogue.lua")).exec()?;
    if let Some(dir) = std::env::var_os("WC_PRESENCE_AUDIT") {
        let dir = Path::new(&dir);
        let json_file =
            |path: PathBuf| -> Value { serde_json::from_slice(&fs::read(path).unwrap()).unwrap() };
        let hits = json_file(dir.join("casts.json"));
        lua.load("local t=... assert(next(t)) for s in pairs(t) do assert((CompendiumProfessions.Recipes[tonumber(s)][4] or ''):find('Cast by a player')) end").call::<()>(lua.to_value(&hits["hits"])?)?;
        let mut used = false;
        for entry in fs::read_dir(dir)? {
            let path = entry?.path();
            let name = path.file_name().unwrap().to_string_lossy();
            if name.starts_with("uses-") && name.ends_with(".json") {
                for q in json_file(path)["quests"].as_object().unwrap().values() {
                    for (id, v) in q.as_object().unwrap() {
                        if v["uses"].as_u64().unwrap() > 0 {
                            assert!(status["rows"][id].get("observed:eglink-use").is_some());
                            used = true;
                        }
                    }
                }
            }
        }
        assert!(used);
        assert!(json_file(dir.join("controls.json"))["publisher_control_notes_day_spell_teacher_seenTeacher_default"].is_object());
    }
    Ok(())
}

#[test]
fn bake_build() -> std::io::Result<()> {
    let root = std::env::temp_dir().join(format!("wc-bake-build-{}", std::process::id()));
    fs::create_dir(&root)?;
    assert_eq!(
        availability(Some(&root.join("status"))),
        json!({"rows": {}, "stamp": "not baked"})
    );
    fs::write(
        root.join(".build.info"),
        "Active!DEC:1|Product!STRING:0|Version!STRING:0\n0|wowf|1.60.1.71091\n1|wowf|1.60.1.71309\n1|wowt|1.60.1.99999\n",
    )?;
    let cfg = root.join("wow-companion");
    let addons = root.join("_forever_/Interface/AddOns");
    fs::create_dir_all(&cfg)?;
    fs::create_dir_all(&addons)?;
    fs::write(
        cfg.join("settings.toml"),
        format!("schema_version = \"1\"\naddons = {addons:?}\n"),
    )?;
    let run = |name: &str| {
        Command::new(COMPANION)
            .args(["items", name])
            .env("LOCALAPPDATA", &root)
            .env_remove("WOW_COMPANION_DATA")
            .output()
    };
    for (build, name) in [(71309, "bake-build"), (99999, "build")] {
        fs::write(
            cfg.join("character.txt"),
            format!("client 1.60.1 build {build}"),
        )?;
        let out = run(name)?;
        assert!(out.status.success(), "{out:?}");
        let text = String::from_utf8(out.stdout).unwrap();
        assert_eq!(
            if name == "build" {
                text.split_whitespace().next().unwrap()
            } else {
                text.trim()
            },
            "1.60.1.71309"
        );
    }
    assert!(!run("bake-build")?.status.success());
    fs::remove_dir_all(root)
}
