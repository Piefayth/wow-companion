//! Exercise the offline producers through their public functions. All test logic
//! lives in Rust. Addon consumers use the simulator's Lua 5.1 VM.
use super::{Game, Input, ROOT, Random};
use pyo3::{
    prelude::*,
    types::{PyBytes, PyDict, PyList, PySet, PyTuple},
};
use serde_json::{Value, json};
use std::{
    fs,
    path::{Path, PathBuf},
    sync::{Mutex, Once},
};
type Obj<'py> = Bound<'py, PyAny>;
fn offline(f: impl FnOnce(Python<'_>) -> PyResult<()>) {
    static LOCK: Mutex<()> = Mutex::new(());
    static INIT: Once = Once::new();
    let _guard = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    Python::with_gil(|py| {
        INIT.call_once(|| {
            let path = py.import("sys").unwrap().getattr("path").unwrap();
            let tools = Path::new(ROOT).join("tools");
            path.call_method1("insert", (0, tools.to_str().unwrap()))
                .unwrap();
            path.call_method1("insert", (0, tools.join("data").to_str().unwrap()))
                .unwrap();
            let packages = py
                .import("guard")
                .unwrap()
                .call_method0("packages")
                .unwrap();
            path.call_method1("insert", (0, packages)).unwrap();
        });
        if let Err(err) = f(py) {
            panic!("offline tool failed: {err}")
        }
    })
}
fn data(py: Python<'_>, value: Value) -> PyResult<Obj<'_>> {
    py.import("json")?
        .call_method1("loads", (value.to_string(),))
}
#[test]
fn drop_geography() {
    offline(|py| {
        let pack = py.import("data.droptables_pack")?;
        let beta: String = pack.getattr("BETA")?.extract()?;
        let build = |live: Value,
                     counts: Value,
                     cells: Value,
                     reset: &str,
                     included: bool|
         -> PyResult<(String, Vec<String>)> {
            let archive = data(
                py,
                json!({"source":{"collectedUntil":"2026-10-21"},"result":{"sources":{&beta:{"mobs":{"1":{"maps":counts,"cells":cells}}}}}}),
            )?;
            let since = data(
                py,
                if reset.is_empty() {
                    json!({})
                } else {
                    json!({"1":{"since":reset}})
                },
            )?;
            let eligible = pack.call_method1("beta_geography", (archive, since))?;
            let from = if included {
                json!({&beta:8})
            } else {
                json!({})
            };
            let raw = data(py, json!({"mobs":{"1":{"maps":live,"from":from}}}))?;
            let rows = pack.call_method1("reduce", (raw, eligible))?;
            let row: String = rows.get_item(0)?.get_item(1)?.extract()?;
            let fields: Vec<_> = row.split('\t').map(str::to_string).collect();
            Ok((fields[7].clone(), fields[10..].to_vec()))
        };
        assert_eq!(
            build(
                json!({"99":12,"101":2}),
                json!({"99":8,"101":2}),
                json!({"101":{"7":2}}),
                "",
                true
            )?,
            ("99,4;101,2".into(), vec!["99,8".into()])
        );
        for (n, reset, included, want, extra) in [
            (8, "", true, "", true),
            (8, "2026-10-22", true, "99,8", false),
            (8, "2026-10-21", true, "", true),
            (4, "", false, "99,4", false),
        ] {
            let result = build(
                json!({"99":n}),
                json!({"99":8}),
                Value::Null,
                reset,
                included,
            )?;
            assert_eq!(
                result,
                (
                    want.into(),
                    if extra { vec!["99,8".into()] } else { vec![] }
                )
            );
        }
        assert!(
            build(json!({"99":4}), json!({"99":8}), Value::Null, "", true)
                .unwrap_err()
                .is_instance_of::<pyo3::exceptions::PyValueError>(py)
        );
        Ok(())
    })
}
struct Patch<'py>(Obj<'py>);
impl Drop for Patch<'_> {
    fn drop(&mut self) {
        self.0.call_method0("stop").unwrap();
    }
}
fn patch<'py>(owner: &Obj<'py>, name: &str, value: &Obj<'py>) -> PyResult<Patch<'py>> {
    let p = owner
        .py()
        .import("unittest.mock")?
        .getattr("patch")?
        .call_method1("object", (owner, name, value))?;
    p.call_method0("start")?;
    Ok(Patch(p))
}
fn constant<'py>(py: Python<'py>, value: impl IntoPyObject<'py>) -> PyResult<Obj<'py>> {
    let mock = py.import("unittest.mock")?.call_method0("Mock")?;
    mock.setattr("return_value", value)?;
    Ok(mock)
}
#[test]
fn provider_queries() {
    offline(|py| {
        let out = py.import("io")?.call_method0("StringIO")?;
        let sys = py.import("sys")?;
        let _capture = patch(&sys, "stdout", &out)?;
        let recs = data(
            py,
            json!([
                {"kind":"session","character":"fixture"},
                {"kind":"done","base":true,"add":[4903],"drop":[],"at":100},
                {"kind":"offer","window":"detail","src":"npc","id":9077,"at":110,"rows":[{"quest":4941,"state":"offer"}]},
                {"kind":"log","at":120,"rows":[{"quest":4941,"state":"held"}]}
            ]),
        )?;
        py.import("harvest")?
            .call_method1("quest_lookup", (vec!["Eitrigg's", "Wisdom"], recs))?;
        let result: String = out.call_method0("getvalue")?.extract()?;
        for s in [
            "[4903]",
            "successor 4974",
            "fixture log",
            "held",
            "detail npc 9077 offer",
        ] {
            assert!(result.contains(s), "{result}")
        }
        let terms = py
            .import("recipes")?
            .call_method1("seller_terms", (252850,))?;
        assert_eq!(terms.try_iter()?.collect::<PyResult<Vec<_>>>()?.len(), 2);
        Ok(())
    })
}

#[test]
fn baseline_drops() {
    use std::collections::HashMap;
    offline(|py| {
        let bp = py.import("data.baseline_pack")?;
        let src = bp.getattr("SOURCE")?;
        if !src.call_method0("exists")?.is_truthy()? {
            return Ok(());
        }
        let mut own = HashMap::new();
        for r in bp
            .call_method1("tables", (src,))?
            .call1(("Item", 2))?
            .try_iter()?
        {
            let (id, row): (u32, Obj) = r?.extract()?;
            let mobs = row
                .call_method1("get", (2,))?
                .extract::<Option<Vec<u32>>>()?
                .unwrap_or_default();
            own.insert(id, mobs);
        }
        let pack =
            fs::read_to_string(Path::new(ROOT).join("addon/Compendium_Baseline/Data_item.lua"))?;
        for line in pack.lines().skip(1) {
            let (id, v) = line.strip_prefix("d[").unwrap().split_once("]=\"").unwrap();
            let id: u32 = id.parse().unwrap();
            let (mut value, mut scale, mut last) = (0, 1, 0);
            for ch in v.split('\t').next().unwrap().replace("\\\\", "\\").bytes() {
                let x = u32::from(ch) - 63;
                value += (x % 32) * scale;
                if x < 32 {
                    last += value;
                    assert!(own[&id].contains(&last), "{id} {last}");
                    value = 0;
                    scale = 1;
                } else {
                    scale *= 32
                }
            }
        }
        Ok(())
    })
}
mod eglink;

use pyo3::IntoPyObjectExt;
use wowsim_core::{pack::load_headless, vm::Simulator};
fn lua() -> Simulator {
    let mut sim = load_headless(Default::default()).unwrap();
    sim.exec("debug.counter(false)").unwrap();
    sim
}
fn addon(sim: &mut Simulator, dir: &str, files: &str) {
    for file in files.split_whitespace() {
        sim.exec_file(
            &Path::new(ROOT)
                .join("addon")
                .join(dir)
                .join(format!("{file}.lua")),
        )
        .unwrap();
    }
}
fn load_pack(sim: &mut Simulator, dir: &Path) {
    let files = fs::read_dir(dir)
        .unwrap()
        .map(|e| e.unwrap().path())
        .filter(|p| p.extension().is_some_and(|e| e == "toc"))
        .collect::<Vec<_>>();
    assert_eq!(files.len(), 1);
    for line in fs::read_to_string(&files[0]).unwrap().lines() {
        if line.ends_with(".lua") {
            sim.exec_file(&dir.join(line)).unwrap()
        }
        if let Some(name) = line.strip_prefix("## X-Data-License: ") {
            assert!(dir.join(name).is_file())
        }
    }
}
fn value(obj: &Obj) -> PyResult<Value> {
    let text: String = obj
        .py()
        .import("json")?
        .call_method1("dumps", (obj,))?
        .extract()?;
    Ok(serde_json::from_str(&text).unwrap())
}
fn companion() -> PathBuf {
    Path::new(ROOT).join("target/debug/wow-companion.exe")
}
fn temp(py: Python<'_>) -> PyResult<(Obj<'_>, PathBuf)> {
    let tmp = py.import("tempfile")?.call_method0("TemporaryDirectory")?;
    let path = tmp.getattr("name")?.extract()?;
    Ok((tmp, path))
}
mod archive;
mod combatlog;
mod presence;
mod publish;
mod spells;
fn collector() -> Game {
    let mut g = Game::ui();
    g.exec(include_str!("collector.lua"));
    g.files("Harvest","Model Core Journal Edges Units Soft Path Layers Kills Vendors Recipes Windows Travel Handins");
    g.exec(include_str!("collect.lua"));
    g
}
#[test]
fn record_off() {
    let mut g = collector();
    g.exec(include_str!("epoch.lua"));
    let chunk = g.eval("return HarvestDB.chunks[2]");
    let text = chunk.as_str().unwrap();
    assert!(!text.contains("offonly") && !text.contains("Creature-0-1-1-1-123-1"));
    offline(|py| {
        let rows = value(
            &py.import("harvest")?
                .call_method1("records", (vec![text],))?,
        )?;
        let rows = rows.as_array().unwrap();
        let of = |kind: &str| {
            rows.iter()
                .enumerate()
                .filter(|(_, r)| r["kind"] == kind)
                .collect::<Vec<_>>()
        };
        let life = of("life");
        assert_eq!(life.len(), 1);
        assert!(life[0].1["guid"].as_str().unwrap().ends_with("-2"));
        assert_eq!(life[0].1["life"], 1);
        let units = of("unit");
        assert_eq!(units.len(), 2);
        assert!(life[0].0 < units[0].0);
        for ((_, unit), via) in units.iter().zip(["plate", "target"]) {
            assert_eq!(unit["via"], via);
            assert_eq!(unit["life"], 1)
        }
        assert_eq!(units[0].1["behind"], false);
        let vendors = of("vendor");
        assert_eq!(vendors.len(), 1);
        assert_eq!(vendors[0].1["x"], 600);
        assert!(rows.iter().all(|r| r["k"].is_null() && r["kind"] != "kill"));
        assert!(of("loot").iter().any(|(_, r)| r["id"] == 500));
        Ok(())
    });
    let mut g = Game::new();
    g.fixture("compendium/loot_setup");
    g.files("WowCompanion_Loot", "Loot");
    g.exec(include_str!("off_kill.lua"));
    g.exec("assert(WowCompanionLootDB.mobs[3100].k==1)");
    let mut g = Game::stage();
    g.exec("NOW=0 HarvestCharacterDB={id='c1'} HarvestDB={seq=0,chunks={}}");
    g.load_checklist();
    g.files("Harvest_Checklist", "Places Creatures Book");
    g.fixture("canon");
    g.exec(include_str!("off_fold.lua"));
}
mod fusion;
mod harvest;
mod places;
