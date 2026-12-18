use super::*;
use std::{
    collections::{BTreeMap, HashSet},
    process::Command,
};
fn availability(path: Option<&Path>) -> Value {
    let out = Command::new(companion())
        .args(["items", "availability"])
        .args(path)
        .output()
        .unwrap();
    assert!(out.status.success(), "{out:?}");
    serde_json::from_slice(&out.stdout).unwrap()
}

#[test]
fn projections() {
    offline(|py| {
        let mut g = lua();
        addon(&mut g, "WowCompanion_Items", "Items");
        g.exec("local a,b,c=WowCompanionItems.Availability(1) assert(not a and not b and c=='Evidence not loaded')").unwrap();
        addon(&mut g, "WowCompanion_Items", "Availability");
        let status = availability(None);
        g.call_chunk_json(include_str!("availability.lua"), "@availability", &status)
            .unwrap();
        let items = Command::new(companion())
            .args(["items", "--", "1000000"])
            .output()?;
        assert!(
            items.status.success()
                && String::from_utf8_lossy(&items.stdout).contains("1000000: definition unknown"),
            "{items:?}"
        );
        addon(&mut g, "Compendium_Professions", "Data");
        for name in [
            "Compendium_EGLink",
            "Compendium_DropTables",
            "WowCompanion_Items",
        ] {
            load_pack(&mut g, &Path::new(ROOT).join("addon").join(name));
        }
        addon(&mut g, "Harvest_Checklist", "Sources Claims Find");
        g.exec(include_str!("catalogue.lua")).unwrap();
        if let Some(dir) = std::env::var_os("WC_PRESENCE_AUDIT") {
            let dir = Path::new(&dir);
            let json_file = |path: PathBuf| -> Value {
                serde_json::from_slice(&fs::read(path).unwrap()).unwrap()
            };
            let hits = json_file(dir.join("casts.json"));
            g.call_chunk_json("local t=... assert(next(t)) for s in pairs(t) do assert((CompendiumProfessions.Recipes[tonumber(s)][4] or ''):find('Cast by a player')) end","@casts",&hits["hits"]).unwrap();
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
        let (_tmp, root) = temp(py)?;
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
            Command::new(companion())
                .args(["items", name])
                .env("LOCALAPPDATA", &root)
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
        let log = root.join("log");
        let head =
            "t  COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,0,BUILD_VERSION,1.60.1,PROJECT_ID,";
        let cast = "t  SPELL_CAST_SUCCESS,Player-1,\"Test\",0,0,0,nil,0,0,";
        fs::write(
            &log,
            format!(
                "{cast}1,x\n{head}18\n{cast}2,x\n{}3,x\n{}4,x\n{head}1\n{cast}5,x\n",
                cast.replace("Player-", "Creature-"),
                cast.replace("SUCCESS", "FAILED")
            ),
        )?;
        assert_eq!(
            py.import("make_profession_spells")?
                .call_method1("player_casts", (vec![log],))?
                .extract::<HashSet<u32>>()?,
            HashSet::from([2])
        );
        Ok(())
    })
}

#[test]
fn map_overlays() {
    offline(|py| {
        let game = py.import("game")?;
        let _exe = patch(&game, "companion", &constant(py, companion())?)?;
        let make = py.import("make_map_overlays")?;
        let written = fs::read_to_string(
            Path::new(ROOT).join("addon/WowCompanion_Compendium/MapOverlays.lua"),
        )?
        .replace('\r', "");
        let build = written
            .split_once("build = \"")
            .unwrap()
            .1
            .split('"')
            .next()
            .unwrap();
        let _build = patch(&game, "BUILD", &build.into_bound_py_any(py)?)?;
        let arts = make.call_method0("build")?;
        assert!(
            make.call_method1("lua", (&arts, build))?
                .extract::<String>()?
                == written
        );
        let rows = |name: &str| {
            game.call_method1("db2_table", (name,))?
                .extract::<Vec<BTreeMap<String, String>>>()
        };
        let mut tiles = BTreeMap::<_, Vec<_>>::new();
        for t in rows("WorldMapOverlayTile")? {
            let n = |key: &str| t[key].parse::<i64>().unwrap();
            tiles.entry(n("WorldMapOverlayID")).or_default().push((
                n("RowIndex"),
                n("ColIndex"),
                n("FileDataID"),
            ));
        }
        let art_of = rows("UiMapXMapArt")?
            .into_iter()
            .map(|r| (r["UiMapID"].clone(), r["UiMapArtID"].clone()))
            .collect::<BTreeMap<_, _>>();
        let mut overlays = rows("WorldMapOverlay")?;
        overlays.sort_by_key(|r| r["ID"].parse::<i64>().unwrap());
        let mut g = lua();
        g.exec(include_str!("overlays.lua")).unwrap();
        addon(&mut g, "Harvest_Checklist", "Game");
        addon(&mut g, "WowCompanion_Compendium", "MapOverlays MapArt");
        for (zone, count) in [(1411, 11), (1429, 12), (1420, 17)] {
            let art = &art_of[&zone.to_string()];
            let mut want = vec![];
            let mut pieces = 0;
            for r in overlays.iter().filter(|r| &r["UiMapArtID"] == art) {
                let n = |key: &str| r[key].parse::<i64>().unwrap();
                let list = tiles.get_mut(&n("ID")).unwrap();
                list.sort();
                let (w, h) = (n("TextureWidth"), n("TextureHeight"));
                pieces += ((w + 255) / 256) * ((h + 255) / 256);
                want.push(json!([
                    w,
                    h,
                    n("OffsetX"),
                    n("OffsetY"),
                    list.iter().map(|t| t.2).collect::<Vec<_>>()
                ]));
            }
            assert_eq!(want.len(), count);
            let id = art.parse::<u32>().unwrap();
            assert_eq!(value(&arts.get_item(id)?)?, json!(want));
            g.call_chunk_json("draw(...)", "@overlay", &json!([zone, id, pieces, want[0]]))
                .unwrap();
        }
        Ok(())
    })
}
