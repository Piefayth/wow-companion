use super::*;
use pyo3::exceptions::{PyOSError, PyValueError};
use std::collections::{HashMap, HashSet};

pub(super) fn files(dir: &Path, suffix: &str) -> HashSet<PathBuf> {
    fs::read_dir(dir)
        .unwrap()
        .map(|e| e.unwrap().path())
        .filter(|p| p.to_str().unwrap().ends_with(suffix))
        .collect()
}
pub(super) fn interrupt<'py>(
    py: Python<'py>,
    method: &str,
    after: usize,
) -> PyResult<(Patch<'py>, Obj<'py>)> {
    let path = py.import("pathlib")?.getattr("Path")?;
    let mocks = py.import("unittest.mock")?;
    let kw = PyDict::new(py);
    kw.set_item("wraps", path.getattr(method)?)?;
    let calls = PyList::empty(py);
    for _ in 0..after {
        calls.append(mocks.getattr("DEFAULT")?)?
    }
    calls.append(py.get_type::<PyOSError>().call1(("interrupted",))?)?;
    kw.set_item("side_effect", calls)?;
    let mock = mocks.call_method("Mock", (), Some(&kw))?;
    let args = PyDict::new(py);
    args.set_item("autospec", true)?;
    args.set_item("side_effect", &mock)?;
    let patch = mocks
        .getattr("patch")?
        .call_method("object", (path, method), Some(&args))?;
    patch.call_method0("start")?;
    Ok((Patch(patch), mock))
}
#[test]
fn publication() {
    offline(|py| {
        let (_tmp, tmp) = temp(py)?;
        let dir = tmp.join("pack");
        let publish = py.import("pack_publish")?.getattr("publish_pack")?;
        let generation = |n: i32| -> PyResult<Vec<PathBuf>> {
            let kw = PyDict::new(py);
            kw.set_item("licence", n.to_string())?;
            let files = vec![
                ("Init", format!("pack = {{{n}}}")),
                ("Index", format!("pack[2] = {n}")),
            ];
            publish
                .call((&dir, "Fixture", "Test", "Test", files), Some(&kw))?
                .extract()
        };
        let read = |n| {
            let mut sim = lua();
            load_pack(&mut sim, &dir);
            sim.exec(&format!("assert(pack[1]=={n} and pack[2]=={n})"))
                .unwrap();
        };
        let old = generation(1)?;
        let before = files(&dir, "")
            .into_iter()
            .map(|p| {
                let b = fs::read(&p).unwrap();
                (p, b)
            })
            .collect::<HashMap<_, _>>();
        for i in 0..4 {
            let (guard, mock) = interrupt(py, "replace", i)?;
            let err = generation(i as i32 + 2).unwrap_err();
            drop(guard);
            assert!(
                err.is_instance_of::<PyOSError>(py) && err.to_string().contains("interrupted"),
                "{err}"
            );
            assert_eq!(
                mock.getattr("call_args")?
                    .getattr("args")?
                    .get_item(1)?
                    .extract::<PathBuf>()?
                    == dir.join("Fixture.toc"),
                i == 3
            );
            for (path, bytes) in &before {
                assert_eq!(&fs::read(path)?, bytes)
            }
            read(1);
        }
        let new = generation(6)?;
        assert_eq!(files(&dir, ".lua"), new.into_iter().collect());
        assert_eq!(files(&dir, ".txt").len(), 1);
        assert!(old.iter().all(|p| !p.exists()));
        let old = generation(1)?;
        let (guard, _) = interrupt(py, "unlink", 0)?;
        let err = generation(2).unwrap_err();
        drop(guard);
        assert!(
            err.is_instance_of::<PyOSError>(py) && err.to_string().contains("interrupted"),
            "{err}"
        );
        read(2);
        generation(2)?;
        assert!(old.iter().all(|p| !p.exists()));
        let initial = generation(1)?;
        let err = publish
            .call1((
                &dir,
                "Fixture",
                "Test",
                "Test",
                vec![("Init", "x=1"), ("Bad", "x=")],
            ))
            .unwrap_err();
        assert!(
            err.matches(py, py.import("lupa.lua51")?.getattr("LuaSyntaxError")?)
                .unwrap()
        );
        assert_eq!(files(&dir, ".lua"), initial.iter().cloned().collect());
        fs::write(&initial[0], "tampered")?;
        let err = generation(1).unwrap_err();
        assert!(
            err.is_instance_of::<PyValueError>(py) && err.to_string().contains("immutable chunk")
        );
        assert_eq!(fs::read_to_string(&initial[0])?, "tampered");
        Ok(())
    })
}
#[test]
fn claims() {
    offline(|py| {
        let (_tmp, tmp) = temp(py)?;
        let eg = py.import("data.eglink_pack")?;
        let dt = py.import("data.droptables_pack")?;
        let (e, d) = (tmp.join("eg"), tmp.join("dt"));
        fs::create_dir(&e)?;
        fs::write(e.join("Compendium_EGLink.toc"), "Data.lua\nData_npc1.lua\n")?;
        fs::write(e.join("Data_npc1.lua"), "old")?;
        fs::write(e.join("Data_other1.lua"), "unowned")?;
        let _eg = patch(&eg, "OUT", &e.clone().into_bound_py_any(py)?)?;
        let _dt = patch(&dt, "OUT", &d.clone().into_bound_py_any(py)?)?;
        let _tables = patch(
            &eg.getattr("game")?,
            "db2_table",
            &constant(py, PyList::empty(py))?,
        )?;
        let pack = eg.call_method0("Pack")?;
        pack.setattr("builds", vec!["1.2"])?;
        let npc = data(
            py,
            json!({"name":"Mira \"M\"","react":{},"pts":{},"died":{},"build":1}),
        )?;
        for (k, n) in [("offers", 1), ("takes", 2), ("levels", 4)] {
            npc.set_item(k, PySet::new(py, [n])?)?
        }
        npc.set_item("windows", PySet::new(py, ["merchant"])?)?;
        pack.getattr("npc")?.set_item(42, npc)?;
        eg.call_method1("write", (pack,))?;
        assert!(!e.join("Data_npc1.lua").exists() && e.join("Data_other1.lua").exists());
        let shared = data(
            py,
            json!({"mobs":{"42":{"buckets":{"1":{"kills":3,"items":{"55":{"drops":2,"qty":4}}}}}},"imports":[{"id":"sample","name":"Example","license":"MIT","notice":"credit"}]}),
        )?;
        let rows = dt.call_method1("reduce", (&shared, PyDict::new(py)))?;
        dt.call_method1("write", (shared, rows.get_item(0)?, rows.get_item(1)?))?;
        let mut sim = lua();
        load_pack(&mut sim, &e);
        load_pack(&mut sim, &d);
        addon(&mut sim, "Harvest_Checklist", "Sources Claims");
        sim.exec(include_str!("published.lua")).unwrap();
        Ok(())
    })
}
