use super::*;
use std::collections::HashSet;
#[test]
fn pack() {
    offline(|py| {
        let eg = py.import("data.eglink_pack")?;
        let f: Value = serde_json::from_str(include_str!("eglink.json")).unwrap();
        let game = eg.getattr("game")?;
        let graph = data(
            py,
            json!({"1":{"before":[]},"2":{"before":[1]},"3":{"before":[2]},"4":{"before":[1,3,5,95998]},"5":{"before":[]}}),
        )?;
        let dict = py.import("builtins")?.getattr("dict")?;
        let before = dict.call1((eg.call_method1("observed_before", (graph,))?,))?;
        assert_eq!(before.get_item(4)?.extract::<Vec<u32>>()?, [3, 5]);
        let table = py.import("unittest.mock")?.call_method0("Mock")?;
        table.setattr(
            "side_effect",
            data(py, json!([f["TABLES"]["enUS"], f["TABLES"]["koKR"]]))?,
        )?;
        let db2 = patch(&game, "db2_table", &table)?;
        let lines = eg.call_method0("skill_lines")?;
        for (name, id) in [
            ("Poisons", 40),
            ("Leatherworking", 165),
            ("가죽세공", 165),
            ("독", 40),
        ] {
            assert_eq!(
                eg.call_method1("skill_line", (&lines, name))?
                    .extract::<u32>()?,
                id
            );
        }
        for name in ["Survival", "Lederverarbeitung", "poisons"] {
            assert!(
                eg.call_method1("skill_line", (&lines, name))
                    .unwrap_err()
                    .is_instance_of::<pyo3::exceptions::PySystemExit>(py)
            )
        }
        drop(db2);
        let tables = data(py, f["GAME"].clone())?;
        let _game = patch(&game, "db2_table", &tables.getattr("get")?)?;
        let maps = eg.call_method0("area_maps")?;
        for (id, want, parent) in [
            (100, vec![10], false),
            (101, vec![10], true),
            (102, vec![20, 21], false),
            (103, vec![], false),
        ] {
            assert_eq!(
                maps.call1((id,))?.extract::<(HashSet<i32>, bool)>()?,
                (want.into_iter().collect(), parent)
            );
        }
        for (key, func, cases) in [
            (
                "race_ids",
                "races_of",
                vec![
                    ("0000000100000000", "95"),
                    ("0000000300000002", "2;95;96"),
                    ("0000000300800003", "*"),
                    ("", ""),
                ],
            ),
            (
                "race_sides",
                "side_of",
                vec![
                    ("1;95", "A"),
                    ("2;96", "H"),
                    ("1;2", ""),
                    ("*", ""),
                    ("1;24", "A"),
                    ("24", ""),
                    ("", ""),
                ],
            ),
        ] {
            let rows = eg.call_method0(key)?;
            for (arg, want) in cases {
                assert_eq!(
                    eg.call_method1(func, (arg, &rows))?.extract::<String>()?,
                    want
                )
            }
        }
        let xp = eg.call_method0("quest_xp")?;
        for (q, want) in [
            (
                json!({"level":10,"xpDifficulty":4,"xpMultiplier":1.5}),
                "750",
            ),
            (json!({"level":-1,"xpDifficulty":4,"xpMultiplier":1}), ""),
            (json!({"level":10,"xpDifficulty":4}), ""),
        ] {
            assert_eq!(
                eg.call_method1("xp_of", (data(py, q)?, &xp))?
                    .extract::<String>()?,
                want
            )
        }
        let types = eg.call_method0("creature_types")?;
        for (id, want) in [(10, ""), (1, "Beast")] {
            assert_eq!(
                eg.call_method1("type_name", (id, &types))?
                    .extract::<String>()?,
                want
            )
        }
        let source = eg.getattr("eglink")?;
        let product: String = source.getattr("PRODUCT")?.extract()?;
        let build = |key: &str| -> PyResult<Obj> {
            let builds = if key == "by_build" {
                f[key].clone()
            } else {
                json!({"1.60.1.1":f[key]})
            };
            let content = PyDict::new(py);
            for (b, rows) in builds.as_object().unwrap() {
                for (k, row) in rows.as_object().unwrap() {
                    content.set_item(format!("data/{product}/{b}/{k}.json"), row.to_string())?
                }
            }
            let _builds = patch(&source, "builds", &constant(py, data(py, builds.clone())?)?)?;
            let _get = patch(&source, "get", &content.getattr("__getitem__")?)?;
            let pack = eg.call_method0("Pack")?;
            for b in builds.as_object().unwrap().keys() {
                pack.call_method1("add", (b,))?;
            }
            if key == "by_build" {
                assert_eq!(
                    pack.getattr("quest")?
                        .get_item(500)?
                        .get_item("title")?
                        .extract::<String>()?,
                    "Alliance errand"
                )
            }
            pack.call_method0("records")
        };
        let row = |r: &Obj, kind: &str, id: &str| -> PyResult<String> {
            let map = dict.call1((r.get_item(kind)?,))?;
            match id.parse::<u32>() {
                Ok(n) => map.get_item(n)?,
                Err(_) => map.get_item(id)?,
            }
            .extract()
        };
        let rows = build("datasets")?;
        let fields = |kind: &str, id: &str| {
            row(&rows, kind, id)
                .unwrap()
                .split('\t')
                .map(String::from)
                .collect::<Vec<_>>()
        };
        assert_eq!(
            &fields("vendor", "600")[0].split(',').collect::<Vec<_>>()[6..],
            ["item:8#2", "2:4:23+?:5:0", "1"]
        );
        assert_eq!(
            &fields("trainer", "600")[0].split(',').collect::<Vec<_>>()[5..],
            ["1:7:5", "A%2BB%2C%202", "0", "1", "1"]
        );
        assert_eq!(
            row(&rows, "questText", "500")?,
            "Bring [amount] to Marin; then return.\tHello [name].\n\nGo upstairs."
        );
        let q = fields("quest", "500");
        assert!(q[14].is_empty() && q[11] == "A" && q[8] == "500");
        assert_eq!(fields("quest", "502")[14], "o800");
        assert_eq!(fields("npc", "600")[6], "Beast");
        let loot = fields("loot", "npc:600|quest");
        assert_eq!(loot[4], "1413");
        assert_eq!(loot[..2], ["6,1,0,5", "700,3,3;701,1,0,1"]);
        assert_eq!(
            row(&rows, "lootQuest", "npc:600|quest")?,
            "500:5,1,0,4:700,3,6"
        );
        let rows = build("by_build")?;
        for (kind, id, name) in [
            ("npc", "600", "Wolf"),
            ("npc", "601", ""),
            ("object", "800", "Copper Vein"),
        ] {
            assert_eq!(row(&rows, kind, id)?.split('\t').next().unwrap(), name);
        }
        let rows = build("gap4_ds")?;
        assert_eq!(
            row(&rows, "quest", "29")?.split('\t').nth(6),
            Some("item,15883,1,379945")
        );
        assert_eq!(
            row(&rows, "questObj", "29")?,
            "15877\t15884,2\t1,item,1,3,2\t1,1450,364,420\t2,2\t1450,364,420\t1,1\tn10668,96232,2,1,1\t15877,19719,4,3,2\t15877,n10668,2;15877,other,2\t15877,1,3\t15877,1450,364,420\t1"
        );
        assert!(row(&rows, "lootQuest", "npc:600|quest")?.contains("29:2,0,0,2:15884,2,2"));
        let rows = build("gap6_ds")?;
        assert_eq!(
            row(&rows, "encounter", "236")?,
            "General Angerforge\t230\t5,4,4\t1,5\t9033\t237,3\t230,0,712,-249\t1\t2"
        );
        assert_eq!(
            row(&rows, "roll", "encounter:236|threshold:2")?,
            "2,1\t11816,1,1\t1\t2"
        );
        assert_eq!(
            row(&rows, "instance", "230")?,
            "Blackrock Depths\t236;237\t4001,3\t3802,2\t1\t2"
        );
        let rows = build("gap8_ds")?;
        assert_eq!(
            row(&rows, "turnIn", "8467")?,
            "1,0,H,Scourge,55,566,0,,,,e,2;2,1,H,Skyborne,60,0,1200,1,1,5,c,1\t1,576,50,-2785,5;2,576,55,-2730,\t576,3,,50;87,-5,,-500;529,0,7500,75\t1"
        );
        assert_eq!(
            row(&rows, "creaturePay", "3381")?,
            "Scourge,,470,5,12;Skyborne,5,470,6,4\t22,20,119,2\t1\t3"
        );
        assert_eq!(row(&rows, "factionRep", "576")?, "8467\t");
        assert_eq!(row(&rows, "factionRep", "470")?, "\t3381");
        Ok(())
    })
}
