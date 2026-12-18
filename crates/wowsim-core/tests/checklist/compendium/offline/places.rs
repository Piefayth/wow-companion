use super::super::maps::bookmap;
use super::*;
use pyo3::exceptions::{PyOSError, PyValueError};
use std::collections::{BTreeMap, HashMap};
fn fused() -> Game {
    let mut g = Game::new();
    g.fixture("spatial");
    g.files("Harvest_Checklist", "Game Grid Places");
    g.exec(include_str!("sources.lua"));
    g.files("Harvest_Checklist", "Fused");
    g
}
#[test]
fn maps() {
    let mut g = Game::new();
    g.exec("WC={Kept=function() return {} end} HarvestChecklist={BookStore={},BookFormat={}}");
    g.files("Harvest_Checklist", "BookLayers");
    g.exec(include_str!("ramp.lua"));
    for case in ["floor", "guard", "frontier"] {
        fused().fixture(&format!("compendium/offline/{case}"))
    }
    for case in ["pins", "siblings", "refresh", "framing"] {
        bookmap().fixture(&format!("compendium/offline/{case}"))
    }
    let mut g = bookmap();
    g.exec(include_str!("mapview.lua"));
    g.files("WowCompanion", "MapView");
    g.exec(include_str!("paced.lua"));
    let mut g = super::super::planted();
    g.fixture("spatial");
    g.exec("RAW=ENTRY('',0,0)");
    g.exec(include_str!("panel.lua"));
}
fn places(f: impl for<'py> FnOnce(Python<'py>, &Obj<'py>) -> PyResult<()>) {
    offline(|py| {
        let game = py.import("game")?;
        let _settings = patch(&game, "addons", &constant(py, py.None())?)?;
        f(py, py.import("places_pack")?.as_any())
    })
}
fn prefix<'py>(py: Python<'py>, g: &mut Game, id: &str, n: u32) -> PyResult<Obj<'py>> {
    g.exec(&format!("manifest={{install='{id}',generation='Gen',cut={n},roots={{[{n}]=77}}}} Harvest={{Chunks=function() return manifest.cut,nil,manifest.install,manifest end}}"));
    data(
        py,
        json!({"install":id,"generation":"Gen","seq":n,"root":77,"sha256":"a".repeat(64)}),
    )
}
#[test]
fn generations() {
    places(|py, p| {
        let (_tmp, root) = temp(py)?;
        let old = root.join("prior");
        fs::create_dir(&old)?;
        fs::write(
            old.join("Compendium_PlacesLocal.toc"),
            "Data.lua\nData_1.lua\n",
        )?;
        for name in ["Data.lua", "Data_1.lua", "Data_2.lua"] {
            fs::write(old.join(name), "prior")?
        }
        let empty = PyDict::new(py);
        p.call_method1("write_pack", (&old, &empty, &empty, 4, "new", &empty))?;
        assert!(!old.join("Data.lua").exists() && !old.join("Data_1.lua").exists());
        assert_eq!(fs::read_to_string(old.join("Data_2.lua"))?, "prior");
        let out = root.join("places");
        let _limit = patch(p, "PER_FILE", &1.into_bound_py_any(py)?)?;
        let write = |entries: Value, name: &str| {
            p.call_method1(
                "write_pack",
                (&out, data(py, entries)?, &empty, 4, name, &empty),
            )?
            .extract::<Vec<PathBuf>>()
        };
        let old = write(json!({"1:2":"x","2:2":"y"}), "old")?;
        let toc = out.join("Compendium_PlacesLocal.toc");
        let before = old
            .into_iter()
            .chain([toc.clone()])
            .map(|f| {
                let b = fs::read(&f).unwrap();
                (f, b)
            })
            .collect::<Vec<_>>();
        let (guard, mock) = publish::interrupt(py, "replace", 1)?;
        let err = write(json!({"1:2":"x","2:2":"y","3:2":"changed"}), "new").unwrap_err();
        drop(guard);
        assert!(err.is_instance_of::<PyOSError>(py) && err.to_string().contains("interrupted"));
        let path = mock
            .getattr("call_args")?
            .getattr("args")?
            .get_item(0)?
            .extract::<PathBuf>()?;
        assert_eq!(path.parent().unwrap().parent(), Some(root.as_path()));
        assert!(
            path.file_name()
                .unwrap()
                .to_str()
                .unwrap()
                .starts_with("Data_Entries")
        );
        for (path, bytes) in before {
            assert_eq!(fs::read(path)?, bytes)
        }
        let lock = p
            .getattr("combatlog")?
            .call_method1("writer", (root.join(".places.pack-lock"),))?;
        lock.call_method0("__enter__")?;
        assert!(
            write(json!({}), "busy")
                .unwrap_err()
                .is_instance_of::<PyOSError>(py)
        );
        lock.call_method1("__exit__", (py.None(), py.None(), py.None()))?;
        let last = write(json!({}), "last")?;
        assert_eq!(last.len(), 1);
        assert_eq!(publish::files(&out, ".lua"), last.iter().cloned().collect());
        assert!(fs::read_to_string(toc)?.contains(last[0].file_name().unwrap().to_str().unwrap()));
        Ok(())
    })
}
#[test]
fn closed_prefix() {
    places(|py, p| {
        let head = "0 session start=login install=000123 time=1000 schema=29";
        let chunk = &format!("{head}\n0 count");
        let d = PyDict::new(py);
        let extract = |rows: Vec<(i32, &str)>| p.call_method1("extract_harvest", (rows, &d));
        extract(vec![(1, chunk), (2, chunk)])?;
        for bad in [vec![(1, head)], vec![(1, chunk), (3, chunk)]] {
            assert!(extract(bad).unwrap_err().is_instance_of::<PyValueError>(py))
        }
        let (_tmp, root) = temp(py)?;
        let write = |journal: &Obj| {
            p.call_method1("write_pack", (&root, &d, journal, 4, "test", &d))
                .map(drop)
        };
        let err = write(&data(py, json!({"000123":2}))?).unwrap_err();
        assert!(
            err.is_instance_of::<PyValueError>(py)
                && err.to_string().contains("incomplete journal prefix")
        );
        let mut g = fused();
        let journal = prefix(py, &mut g, "000123", 2)?;
        write(&journal)?;
        load_pack(&mut g.0, &root);
        assert_eq!(
            g.eval("return CompendiumPlaces.mine.prefix"),
            value(&journal)?
        );
        assert_eq!(
            g.eval("return CompendiumPlaces.mine.journal"),
            json!({"000123":2})
        );
        for change in [
            "manifest.generation='other'",
            "manifest.generation='Gen' manifest.cut=1",
            "manifest.cut=2 manifest.roots[2]=78",
        ] {
            g.exec(change);
            g.exec(
                "assert(not CompendiumPlaces.mine.journal and HarvestChecklist.Fused.Packs()==nil)",
            );
        }
        assert_eq!(
            g.eval("return CompendiumPlaces.mine.formatVersion"),
            p.getattr("SCHEMA")?.extract::<i64>()?
        );
        g.exec("assert(CompendiumPlaces.mine.provenance:find('Harvest'))");
        for key in ["saved", "harvest", "through_chunk", "logs", "log_index"] {
            let args = py.import("types")?.call_method0("SimpleNamespace")?;
            args.setattr("namespace", "shipped")?;
            for k in ["saved", "harvest", "through_chunk", "logs", "log_index"] {
                args.setattr(k, k == key)?
            }
            let err = p.call_method1("build_cmd", (args,)).unwrap_err();
            assert!(err.is_instance_of::<PyValueError>(py) && err.to_string().contains("private"));
        }
        Ok(())
    })
}
fn frame(py: Python<'_>) -> PyResult<Obj<'_>> {
    py.import("places_truth")?
        .call_method1("Frame", (1, 1000., 1000., 1000., 1000.))
}
#[test]
fn plates() {
    places(|py, p| {
        let maps = PyDict::new(py);
        maps.set_item(7, frame(py)?)?;
        let mut g = fused();
        g.exec("Harvest={}");
        g.files("Harvest", "Model");
        g.exec("HarvestChecklist.Sources.RecordSchema=function() return Harvest.Model.Schema end");
        g.files("Harvest_Checklist", "Records");
        let cases = g.eval(include_str!("plate.lua"));
        let extract = |text: &str| p.call_method1("extract_harvest", (vec![(1, text)], &maps));
        for case in cases.as_array().unwrap() {
            let text = case[0].as_str().unwrap();
            let lives = extract(text)?.get_item(0)?;
            let mut calm = false;
            for rows in lives.call_method0("values")?.try_iter()? {
                for e in rows?.try_iter()? {
                    calm |= e?.call_method0("calm")?.is_truthy()?
                }
            }
            assert_eq!(case[1], calm, "{text}");
        }
        let row = "1/123/0/0/0/-1/9/339*1+444*0/0/0/7";
        let at = |n, r: &str| format!("1 at 7 500 500 - - - - 4 1001 {n} 0 1 0 0 45 1 1 1 1 1 {r}");
        let chunk = [
            "0 session start=login time=1000 schema=29 install=A nameplateMaxDistance=45",
            "1 life 1 123 Creature-1",
            &at(1, &format!("1 0 {row},2/123/0/0/0/-1/0/./0/0/7")),
            &at(2, "1 0 ."),
            "1 layer 7 500 500",
            &at(3, &format!("0 1 {row}")),
            &at(4, &format!("0 1 {}", row.replace("/0/0/0/", "/-/0/0/"))),
            "1 count",
        ]
        .join("\n");
        let out = extract(&chunk)?;
        let lives = out.get_item(0)?;
        assert!(lives.len()? == 2 && lives.contains("Creature-1")? && lives.contains((1, 2))?);
        let rows = lives.get_item("Creature-1")?;
        assert_eq!(rows.len()?, 2);
        let first = rows.get_item(0)?;
        assert_eq!(first.getattr("edge")?.extract::<String>()?, "sample");
        assert_eq!(first.getattr("near")?.extract::<u32>()?, 9);
        assert_eq!(value(&first.getattr("range")?)?, json!({"339":1,"444":0}));
        assert!(rows.get_item(1)?.getattr("prev")?.is_none() && !out.get_item(3)?.is_truthy()?);
        Ok(())
    })
}

fn build<'py>(
    p: &Obj<'py>,
    map: i32,
    lives: &Obj<'py>,
    soft: &Obj<'py>,
    tracks: Value,
    census: Option<&Obj<'py>>,
) -> PyResult<Obj<'py>> {
    let py = p.py();
    let maps = PyDict::new(py);
    maps.set_item(map, frame(py)?)?;
    let args = PyDict::new(py);
    args.set_item("census", census)?;
    let d = PyDict::new(py);
    let tracks = data(py, tracks)?;
    for rows in tracks.call_method0("values")?.try_iter()? {
        let rows = rows?;
        for i in 0..rows.len()? {
            rows.set_item(i, py.get_type::<PyTuple>().call1((rows.get_item(i)?,))?)?
        }
    }
    p.call_method(
        "build_entries",
        (lives, &d, PyList::empty(py), &d, soft, tracks, &d, maps),
        Some(&args),
    )
}
#[test]
fn protocol() {
    places(|py, p| {
        let f = frame(py)?;
        let r = json!({"map":7,"x":500,"y":500,"ms":10,"art":1,"sample":1,"loading":false,"eligible":true,
            "complete":true,"restricted":false,"missing":0,"rows":[],"nameplateMaxDistance":45,
            "nameplateShowAll":1,"nameplateShowEnemyMinus":1,"nameplateShowFriendlyNpcs":1,"nameplateShowEnemies":1,"nameplateShowOffscreen":1});
        let c = p.call_method0("Census")?;
        let d = PyDict::new(py);
        let sample = |changes: Value| -> PyResult<()> {
            let mut row = r.clone();
            row.as_object_mut()
                .unwrap()
                .extend(changes.as_object().unwrap().clone());
            c.call_method1("sample", (data(py, row)?, &f, &d))?;
            Ok(())
        };
        for schema in 29..=31 {
            for addon in [1, 2] {
                sample(
                    json!({"schema":schema,"addon":addon,"eligible":false,"complete":false,"restricted":true,"missing":null,"rows":null}),
                )?;
            }
        }
        assert!(!c.getattr("samples")?.is_truthy()?);
        for (key,val) in json!({"rows":null,"eligible":false,"complete":false,"restricted":true,"missing":1,"art":null,"loading":true,"as":"taxi","x":null}).as_object().unwrap(){
            sample(json!({key:val}))?;
        }
        let mut edge = r.clone();
        edge.as_object_mut().unwrap().extend(json!({"life":1,"npc":123,"near":9,"edge":"in","tap":false,"dead":false,"combat":false,"threat":-1}).as_object().unwrap().clone());
        sample(json!({"rows":[edge]}))?;
        let rows = c.getattr("samples")?.get_item(7)?;
        assert_eq!(rows.len()?, 1);
        assert_eq!(
            rows.get_item(0)?.get_item(2)?.extract::<String>()?,
            "synchronous"
        );
        let counts = p.call_method1("pass_counts", (rows, &f))?;
        let exposure = counts.get_item(0)?;
        assert!(exposure.is_truthy()?);
        for v in exposure.call_method0("values")?.try_iter()? {
            assert_eq!(v?.extract::<i32>()?, 1)
        }
        let total = py
            .import("builtins")?
            .call_method1(
                "sum",
                (counts.get_item(1)?.get_item(123)?.call_method0("values")?,),
            )?
            .extract::<f64>()?;
        let unit = p.getattr("UNIT")?.extract::<f64>()?;
        assert!((total / unit - 1.).abs() < 5e-7);
        let out = build(p, 7, &d, &d, json!({}), Some(&c))?;
        assert_eq!(
            out.get_item(1)?
                .get_item("maps")?
                .get_item(7)?
                .get_item("protocol")?
                .extract::<String>()?,
            "synchronous"
        );
        for n in [1i32, 2, 5, 6, 15, 16, 100] {
            let a = HashMap::from([((0, 0), n)]);
            let b = HashMap::from([((0, 0), unit)]);
            let q = p
                .call_method1("display", (a, b))?
                .get_item(1)?
                .get_item((0, 0))?
                .extract::<i32>()?;
            assert!(q % 16 < 15);
            assert_eq!(q / 16, (4 * n + n + 4) / (n + 5));
        }
        assert!(
            p.call_method1(
                "build_entries",
                (&d, &d, PyList::empty(py), &d, &d, &d, &d, &d, 4.5)
            )
            .unwrap_err()
            .is_instance_of::<PyValueError>(py)
        );
        Ok(())
    })
}
#[test]
fn passes() {
    places(|py, p| {
        let d = PyDict::new(py);
        let c = p.call_method0("Census")?;
        let row = (123, 9, ((0, 30, 1), (8, 25, 0)));
        let sample = |i, x, n| (i, 4, "synchronous", x, 202, vec![row; n]);
        let first = sample(1, 206, 2);
        c.getattr("samples")?.set_item(7, vec![&first])?;
        c.setattr("last", (7, 4))?;
        let out = build(
            p,
            7,
            &d,
            &d,
            json!({"Creature-0-1-1-1-888-1":[[1,7,900,900,true,1,"hit","src"]]}),
            Some(&c),
        )?;
        let mut g = fused();
        let (_tmp, tmp) = temp(py)?;
        p.call_method1(
            "write_pack",
            (
                &tmp,
                out.get_item(0)?,
                prefix(py, &mut g, "A", 1)?,
                4,
                "test",
                out.get_item(1)?.get_item("maps")?,
            ),
        )?;
        load_pack(&mut g.0, &tmp);
        let frames = PyDict::new(py);
        frames.set_item(7, frame(py)?)?;
        let _frames = patch(
            py.import("places_truth")?.as_any(),
            "frames",
            &constant(py, frames)?,
        )?;
        let args = py.import("types")?.call_method0("SimpleNamespace")?;
        args.setattr("pack", &tmp)?;
        args.setattr("data", py.None())?;
        p.call_method1("verify_cmd", (args,))?;
        g.exec(include_str!("passes.lua"));
        let all = vec![
            first,
            sample(1, 206, 0),
            sample(1, 202, 0),
            sample(2, 202, 2),
            sample(2, 310, 0),
            sample(2, 202, 0),
            sample(3, 202, 0),
        ];
        let counts = p.call_method1("pass_counts", (all, frame(py)?))?;
        let e = counts.get_item(0)?;
        let y = counts.get_item(1)?.get_item(123)?;
        let display = p.call_method1("display", (&e, &y))?;
        let peak = display.get_item(0)?.extract::<f64>()?;
        assert_eq!(g.eval("return final.peak").as_f64().unwrap(), peak);
        type Grid = BTreeMap<(i32, i32), i64>;
        let mut extract = |key: &str| {
            g.set("FIELD", &json!(key));
            let flat=g.eval("local t={} for j,r in pairs(final[FIELD]) do if FIELD=='rows' then for k=1,#r,4 do for i=r[k],r[k+1] do t[#t+1]={i,j,16*r[k+3]+r[k+2]} end end else for i,w in pairs(r) do t[#t+1]={i,j,w} end end end return t");
            flat.as_array()
                .unwrap()
                .iter()
                .map(|r| {
                    (
                        (r[0].as_i64().unwrap() as i32, r[1].as_i64().unwrap() as i32),
                        r[2].as_i64().unwrap(),
                    )
                })
                .collect::<Grid>()
        };
        assert_eq!(extract("E"), e.extract::<Grid>()?);
        assert_eq!(extract("Y"), y.call_method0("__pos__")?.extract::<Grid>()?);
        assert_eq!(extract("rows"), display.get_item(1)?.extract::<Grid>()?);
        Ok(())
    })
}
#[test]
fn pins() {
    places(|py, p| {
        let d = PyDict::new(py);
        let out = build(
            p,
            1,
            &d,
            &d,
            json!({"Creature-0-1-1-1-4949-0001":[[10,1,3.99,3.99,false,1,"SPELL_CAST_SUCCESS","src"],[11,1,3.99,3.99,false,1,"SPELL_CAST_SUCCESS","src"]]}),
            None,
        )?;
        let (_tmp, tmp) = temp(py)?;
        p.call_method1(
            "write_pack",
            (
                &tmp,
                out.get_item(0)?,
                &d,
                4,
                "test",
                out.get_item(1)?.get_item("maps")?,
            ),
        )?;
        let mut g = fused();
        load_pack(&mut g.0, &tmp);
        g.exec(include_str!("pin.lua"));
        let mut g = bookmap();
        for line in super::super::super::addon("Compendium_EGLink/Compendium_EGLink.toc")
            .lines()
            .filter(|l| l.starts_with("Data_Init_") || l.starts_with("Data_npc_"))
        {
            g.files("Compendium_EGLink", line.strip_suffix(".lua").unwrap());
        }
        let mut tracks = json!({});
        g.exec("OLD={}");
        for (npc, pins) in [
            (
                6929,
                "501.2,669.5;527.6,685.6;540,681.3;540.6,690.7;541.1,684.4",
            ),
            (3310, "451,638.6"),
            (3313, ""),
            (2857, ""),
            (5606, ""),
        ] {
            tracks[format!("Creature-0-1-1-1-{npc}-0001")] = json!([
                [1, 1454, 110., 210., false, 1, "SPELL_CAST_SUCCESS", "src"],
                [2, 1454, 110., 210., false, 1, "SPELL_CAST_SUCCESS", "src"]
            ]);
            g.exec(&format!("OLD['{npc}:1454']=ENTRY('{pins}',50,50)"));
        }
        g.set(
            "NEW",
            &value(&build(p, 1454, &d, &d, tracks, None)?.get_item(0)?)?,
        );
        g.exec(include_str!("orgrimmar.lua"));
        Ok(())
    })
}
#[test]
fn log_only() {
    places(|py, p| {
        let (_tmp, tmp) = temp(py)?;
        fs::write(tmp.join("UiMapAssignment.csv"), "UiMapID\n")?;
        let stamp = "12/11/2026 08:00:00.000-6  ";
        fs::write(
            tmp.join("WoWCombatLog-test.txt"),
            format!(
                "{stamp}COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,1\n{stamp}UNIT_DIED,0,x,x,x,Creature-0-1-1-1-4949-0001,x,0xa48,0x0\n"
            ),
        )?;
        let out = tmp.join("pack");
        let args = py.import("types")?.call_method0("SimpleNamespace")?;
        for key in ["harvest", "through_chunk", "log_index", "addon_name"] {
            args.setattr(key, py.None())?
        }
        args.setattr("saved", false)?;
        args.setattr("step", 4)?;
        args.setattr("namespace", "mine")?;
        args.setattr("out", &out)?;
        args.setattr("data", &tmp)?;
        args.setattr("logs", &tmp)?;
        let capture = py.import("io")?.call_method0("StringIO")?;
        let _capture = patch(py.import("sys")?.as_any(), "stdout", &capture)?;
        p.call_method1("build_cmd", (args,))?;
        assert!(
            capture
                .call_method0("getvalue")?
                .extract::<String>()?
                .contains("1 death GUIDs")
        );
        let mut g = fused();
        load_pack(&mut g.0, &out);
        g.exec("assert(not next(CompendiumPlaces.mine.journal))");
        Ok(())
    })
}

use super::fusion::{edge, soft};
#[test]
fn stationary() {
    places(|py, p| {
        let d = PyDict::new(py);
        let lives = PyDict::new(py);
        let actor = |e: &Obj, npc: i32, id: &str| -> PyResult<()> {
            e.setattr("npc", npc)?;
            e.setattr("ui", 1451)?;
            e.setattr("guid", id)
        };
        let mut edges = vec![];
        for (i, (dx, n)) in [(40., 0), (29.5, 9), (20., 9), (29.5, 0), (40., 0)]
            .into_iter()
            .enumerate()
        {
            let e = edge(
                py,
                10. + i as f64 * 0.5,
                n,
                if i == 0 { "in" } else { "near" },
                edges.last(),
                (300. + dx, 400.),
            )?;
            actor(&e, 4949, "H-4949")?;
            edges.push(e);
        }
        lives.set_item("H-4949", edges)?;
        let wide = edge(py, 30., 0, "in", None, (335., 400.))?;
        actor(&wide, 4949, "H-4949-wide")?;
        lives.set_item("H-4949-wide", vec![wide])?;
        let a = edge(py, 50., 0, "in", None, (500., 500.))?;
        let b = edge(py, 50.2, 9, "near", Some(&a), (500., 500.))?;
        for e in [&a, &b] {
            actor(e, 11737, "H-11737")?;
            e.setattr("speed", 2.5)?
        }
        lives.set_item("H-11737", vec![a, b])?;
        let tracks = json!({"Creature-0-1-1-1-4949-0001":[[10.,1451,300.,400.,false,1,"SPELL_CAST_SUCCESS","src"]],
                          "Creature-0-1-1-1-4949-0002":[[20.,1451,300.,400.,false,1,"SPELL_CAST_SUCCESS","src"]]});
        let base = build(p, 1451, &lives, &d, tracks.clone(), None)?;
        for id in ["4949:1451", "11737:1451"] {
            assert!(base.get_item(0)?.contains(id)?)
        }
        let pair = base.get_item(1)?.get_item("pair_details")?;
        let still = pair.get_item((4949, 1451))?;
        assert!(
            still.get_item("still")?.is_truthy()?
                && still.get_item("pins")?.len()? == 1
                && still.get_item("outline")?.extract::<u32>()? == 1
        );
        let mover = pair.get_item((11737, 1451))?;
        assert!(!mover.get_item("still")?.is_truthy()?);
        let samples = PyDict::new(py);
        let mut points = vec![];
        for i in 0..8 {
            let i = i as f64;
            let obs = soft(
                py,
                10. + i * 0.2,
                std::f64::consts::FRAC_PI_2 + (i - 3.) * 0.15,
                (320., 400.),
                1,
            )?;
            actor(&obs, 4949, "H-4949")?;
            points.push(obs)
        }
        samples.set_item("H-4949", points)?;
        let obs = soft(py, 50.2, 0., (500., 500.), 1)?;
        actor(&obs, 11737, "H-11737")?;
        samples.set_item("H-11737", vec![obs])?;
        let out = build(p, 1451, &lives, &samples, tracks, None)?;
        let stats = out.get_item(1)?;
        assert!(stats.get_item("soft_samples")?.extract::<u32>()? >= 5);
        assert!(
            stats
                .get_item("pair_details")?
                .get_item((11737, 1451))?
                .get_item("outline")?
                .lt(mover.get_item("outline")?)?
        );
        let (_tmp, tmp) = temp(py)?;
        p.call_method1(
            "write_pack",
            (
                &tmp,
                out.get_item(0)?,
                &d,
                4,
                "2026-12-11",
                stats.get_item("maps")?,
            ),
        )?;
        let mut g = fused();
        load_pack(&mut g.0, &tmp);
        g.exec("local F=HarvestChecklist.Fused local t=F.Get(4949,1451)
            assert(t.stationary and t.meta.origin=='station' and t.meta.support==2 and t.meta.radius==4)
            assert(F.Header(11737,1451).meta.motion=='speed' and t.outline.n==1 and not t.shape)");
        Ok(())
    })
}
#[test]
fn movement() {
    places(|py, p| {
        let d = PyDict::new(py);
        let visits = PyList::empty(py);
        for i in 0..16 {
            let a = i as f64 * std::f64::consts::TAU / 16.;
            let e = edge(
                py,
                i as f64,
                1,
                "in",
                None,
                (302. + 29. * a.cos(), 402. + 29. * a.sin()),
            )?;
            e.setattr("npc", 5606)?;
            e.setattr("ui", 1454)?;
            e.setattr("guid", "H-1")?;
            visits.append(e)?;
        }
        let pins = |edges: &Obj| -> PyResult<Vec<(f64, f64)>> {
            let lives = PyDict::new(py);
            lives.set_item("life", edges)?;
            build(p, 1454, &lives, &d, json!({}), None)?
                .get_item(1)?
                .get_item("pair_details")?
                .get_item((5606, 1454))?
                .get_item("pins")?
                .extract()
        };
        assert!(pins(&visits.get_slice(0, 1))?.is_empty());
        assert_eq!(pins(&visits)?, [(302., 402.)]);
        visits.get_item(0)?.setattr("speed", 2.5)?;
        assert!(pins(&visits)?.is_empty());
        let split = PyDict::new(py);
        split.set_item("cells", HashMap::from([((1, 1), 0.5), ((30, 30), 0.5)]))?;
        assert!(
            p.call_method1("_joint_home", (vec![&split, &split], 4))?
                .is_none()
        );
        let track =
            |i: i32, x: f64, y: f64| (i as f64, 1454, x, y, false, 1, "SPELL_CAST_SUCCESS", "src");
        let still = (0..100)
            .map(|i| track(i, if i == 50 { 449.2 } else { 445.1 }, 353.8))
            .collect::<Vec<_>>();
        let patrol = (0..10)
            .map(|i| track(i, 700. + i as f64 * 8., 670.))
            .collect::<Vec<_>>();
        let resolve = |npc, rows| {
            p.call_method1(
                "_pair_stationary",
                (
                    (npc, 1454),
                    &d,
                    PyList::empty(py),
                    PyList::empty(py),
                    HashMap::from([("guid", rows)]),
                    &d,
                    &d,
                    4,
                ),
            )
        };
        assert!(resolve(4949, still)?.get_item(0)?.is_truthy()?);
        for (npc, rows, motion) in [
            (3322, vec![patrol[0], patrol[9]], "none"),
            (3296, patrol, "displacement"),
        ] {
            let r = resolve(npc, rows)?;
            assert!(!r.get_item(0)?.is_truthy()?);
            if npc == 3322 {
                assert!(r.get_item(4)?.is_truthy()?)
            }
            assert_eq!(r.get_item(3)?.extract::<String>()?, motion);
        }
        Ok(())
    })
}
