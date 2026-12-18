use super::*;
use pyo3::exceptions::{PyOSError, PyValueError};
use std::collections::{HashMap, HashSet};
fn fixture<'py>(pack: &Obj<'py>) -> PyResult<Obj<'py>> {
    let py = pack.py();
    let db = py
        .import("json")?
        .call_method1("loads", (include_str!("spells.json"),))?;
    let items = data(
        py,
        json!([[100,{"SpellID":1}],[100,{"SpellID":1}],[101,{"SpellID":1}],[100,{"SpellID":2}],[null,{"SpellID":8}],[102,{"SpellID":4}]]),
    )?;
    pack.call_method1("catalog", (db.getattr("__getitem__")?, items))
}
fn observed<'py>(pack: &Obj<'py>) -> PyResult<Obj<'py>> {
    let rows = pack
        .py()
        .import("json")?
        .call_method1("loads", (include_str!("observed.json"),))?;
    pack.call_method1("observations", (rows,))
}
#[test]
fn catalog() {
    offline(|py| {
        let pack = py.import("spells_pack")?;
        let keep = [
            "Test of Faith",
            "Contest",
            "Light (Rank 2)",
            "Trial (Test of Strength)",
            "Alpha (Phase)",
        ];
        let tags = [
            "(DNT) Add Threat",
            "Spell Name (dnt)",
            "(NYI)",
            "Magic ( PH )",
            "Light (TEST)",
        ];
        let rows = keep
            .into_iter()
            .chain(tags)
            .enumerate()
            .map(|(id, name)| json!({"ID":id,"Name_lang":name}))
            .collect::<Vec<_>>();
        let tables = py
            .import("collections")?
            .call_method1("defaultdict", (py.get_type::<PyList>(),))?;
        tables.set_item("SpellName", data(py, json!(rows))?)?;
        let items = pack
            .call_method1(
                "catalog",
                (tables.getattr("__getitem__")?, PyList::empty(py)),
            )?
            .get_item("spells")?;
        let visible = items
            .call_method0("values")?
            .try_iter()?
            .map(|s| s?.get_item("name")?.extract::<String>())
            .collect::<PyResult<Vec<_>>>()?;
        assert_eq!(visible, keep);
        let catalog = fixture(&pack)?;
        let spells = value(&catalog.get_item("spells")?)?;
        let ids = spells
            .as_object()
            .unwrap()
            .keys()
            .map(|k| k.parse::<i32>().unwrap())
            .collect::<HashSet<_>>();
        assert_eq!(ids, HashSet::from([1, 2, 3, 6, 8, 10, 11]));
        assert_eq!(
            spells["1"],
            json!({"name":"Alpha [50%] \"X\"","subtext":"Rank 2","school":4,"cdMs":7,"passive":true,"skillLine":20,"classId":8,"classMask":128,"kinds":55})
        );
        let flag = |k: &str| pack.getattr(k)?.extract::<u32>();
        assert_eq!(
            spells["2"]["kinds"],
            flag("SPELL")? | flag("AURA")? | flag("PROFESSION")? | flag("ITEM")?
        );
        assert_eq!(spells["3"]["skillLines"], json!([20, 31]));
        assert_eq!(spells["3"]["classMask"], 129);
        assert!(
            ["classId", "skillLine"]
                .iter()
                .all(|k| spells["3"].get(k).is_none())
        );
        for s in ["10", "11"] {
            assert_eq!(spells[s]["kinds"], flag("SPELL")?)
        }
        for (name, a, b, c) in [("items", 100, 101, 1), ("itemsOf", 1, 2, 100)] {
            assert_eq!(
                catalog
                    .get_item(name)?
                    .extract::<HashMap<i32, HashSet<i32>>>()?,
                HashMap::from([(a, HashSet::from([c, c + 1])), (b, HashSet::from([c]))])
            );
        }
        let talents = value(&catalog.get_item("talents")?)?;
        assert_eq!(
            talents["Talent:7"][1],
            json!({"spell":6,"rank":2,"tree":10,"classId":8,"classMask":128})
        );
        assert_eq!(
            talents["TraitNodeEntry:7"],
            json!([{"spell":3,"tree":40,"classMask":129}])
        );
        assert_eq!(talents["TraitDefinition:21"], json!([{"spell":8}]));
        Ok(())
    })
}
#[test]
fn observations() {
    offline(|py| {
        let pack = py.import("spells_pack")?;
        let mine = observed(&pack)?;
        let m = value(&mine)?;
        assert_eq!(
            m["byNpc"]["20"],
            json!({"1":[1,2,3],"4":[2,4,0],"55":[0,0,6]})
        );
        assert_eq!(
            m["bySpell"],
            json!({"1":[[10,6],[20,6]],"4":[[20,6]],"55":[[10,8],[20,6]]})
        );
        assert!(m["byNpc"].get("30").is_none());
        assert_eq!(m["playerCasts"], json!({"19049":"2026-12-03"}));
        for key in ["01", "0", "-1", "+1", " 1", "１", "9007199254740992"]
            .map(|s| s.into_bound_py_any(py).unwrap())
            .into_iter()
            .chain([1.into_bound_py_any(py)?])
        {
            let a = data(py, json!({"creatures":{}}))?;
            a.get_item("creatures")?
                .set_item(&key, data(py, json!({"spells":{}}))?)?;
            let b = data(
                py,
                json!({"creatures":{"1":{"spells":{"1":["spell",1,0,0]}}}}),
            )?;
            b.get_item("creatures")?
                .get_item("1")?
                .get_item("spells")?
                .set_item(&key, data(py, json!(["spell", 1, 0, 0]))?)?;
            for bad in [a, b] {
                assert!(
                    pack.call_method1("observations", (bad,))
                        .unwrap_err()
                        .is_instance_of::<PyValueError>(py)
                );
            }
        }
        let bad = data(
            py,
            json!({"creatures":{"1":{"spells":{"2":["x","3",0,0]}}}}),
        )?;
        assert!(
            pack.call_method1("observations", (bad,))
                .unwrap_err()
                .is_instance_of::<PyValueError>(py)
        );
        let err = pack
            .call_method1(
                "write_pack",
                (
                    Path::new(ROOT).join("addon/Compendium_SpellsLocal"),
                    mine,
                    "fixture",
                ),
            )
            .unwrap_err();
        assert!(
            err.is_instance_of::<PyValueError>(py)
                && err.to_string().contains("outside the checkout")
        );
        Ok(())
    })
}
fn load(sim: &mut Simulator, path: &Path) {
    let manifest = fs::read_dir(path)
        .unwrap()
        .map(|p| p.unwrap().path())
        .find(|p| p.extension().is_some_and(|e| e == "toc"))
        .unwrap();
    for name in fs::read_to_string(manifest)
        .unwrap()
        .lines()
        .filter(|s| s.ends_with(".lua"))
    {
        let source = fs::read_to_string(path.join(name)).unwrap();
        sim.call_chunk_json(
            include_str!("bytecode.lua"),
            "@bytecode",
            &json!([source, name]),
        )
        .unwrap();
    }
}
#[test]
fn packs() {
    offline(|py| {
        let pack = py.import("spells_pack")?;
        let game = py.import("game")?;
        let _addons = patch(&game, "addons", &constant(py, py.None())?)?;
        let (_tmp, root) = temp(py)?;
        let (local, shipped) = (root.join("local"), root.join("shipped"));
        let mine = observed(&pack)?;
        let db = fixture(&pack)?;
        pack.call_method1("write_pack", (&local, &mine, "fixture"))?;
        pack.call_method1("write_pack", (&shipped, &db, "fixture", "fixture-build"))?;
        for p in fs::read_dir(&local)? {
            assert!(!fs::read_to_string(p?.path())?.contains("private"))
        }
        for (first, second) in [(&local, &shipped), (&shipped, &local)] {
            let mut g = Game::setup(Input::Random(17), false);
            g.exec(include_str!("spell_search.lua"));
            load(&mut g.0, first);
            g.exec("assert(S.Has(1)) local h=CompendiumSpells.mine or CompendiumSpells.shipped assert(h.formatVersion==1 and h.provenance)");
            g.exec(if first == &local {
                "assert(S.Get(1).name=='Spell #1' and S.Get(1).kinds==3 and #S.OfItem(100)==0)"
            } else {
                "assert(not S.Get(55) and #S.OfCreature(20)==0)"
            });
            load(&mut g.0, second);
            g.exec(include_str!("spell_checks.lua"));
            g.files("Harvest_Checklist", "Spells Sources");
            g.exec("assert(S==HarvestChecklist.Spells and S.Get(1).seen and S.PlayerCast(19049)) CompendiumSpells.mine=nil local n=0 S.Each(function(_,_,_,obs) if obs then n=n+1 end end) assert(not S.Get(4) and n==0)");
            if second == &local {
                let empty = pack.call_method1(
                    "observations",
                    (data(py, json!({"creatures":{},"playerCasts":{}}))?,),
                )?;
                pack.call_method1("write_pack", (&local, empty, "new"))?;
                assert_eq!(publish::files(&local, ".lua").len(), 1);
                load(&mut g.0, &local);
                g.exec(
                    "CompendiumSpells.shipped=nil S.Each(function() error('unexpected spell') end)",
                );
            }
        }
        let mut g = lua();
        addon(&mut g, "Harvest_Checklist", "Spells");
        g.exec("assert(not HarvestChecklist.Spells.Has(1))")
            .unwrap();
        let out = root.join("retry");
        let write = |built: &str| pack.call_method1("write_pack", (&out, &db, built, "build"));
        write("first")?;
        let toc = out.join("Compendium_Spells.toc");
        let first = fs::read(&toc)?;
        let (guard, mock) = publish::interrupt(py, "replace", 1)?;
        let err = write("second").unwrap_err();
        drop(guard);
        assert!(err.is_instance_of::<PyOSError>(py));
        assert_eq!(
            mock.getattr("call_args")?
                .getattr("args")?
                .get_item(1)?
                .extract::<PathBuf>()?,
            toc
        );
        assert_eq!(fs::read(&toc)?, first);
        load(&mut g, &out);
        g.exec("assert(CompendiumSpells.shipped.built=='first')")
            .unwrap();
        write("third")?;
        assert_eq!(
            publish::files(&out, ".lua"),
            fs::read_to_string(&toc)?
                .lines()
                .filter(|n| n.ends_with(".lua"))
                .map(|n| out.join(n))
                .collect()
        );
        let err = pack
            .call_method1("write_pack", (&out, &mine, "mixed"))
            .unwrap_err();
        assert!(
            err.is_instance_of::<PyValueError>(py)
                && err.to_string().contains("own output directory")
        );
        let mut g = lua();
        addon(&mut g, "Harvest_Checklist", "Sources Spells");
        load(&mut g, &Path::new(ROOT).join("addon/Compendium_Spells"));
        g.exec(include_str!("spell_shipped.lua")).unwrap();
        pack.call_method1("write_pack", (&local, &mine, "test"))?;
        load(&mut g, &local);
        g.exec(&format!("local n=0 HarvestChecklist.Spells.Each(function(_,_,_,obs) if obs then n=n+1 end end) assert(n=={})",mine.get_item("bySpell")?.len()?)).unwrap();
        g.exec(include_str!("spell_local.lua")).unwrap();
        Ok(())
    })
}
