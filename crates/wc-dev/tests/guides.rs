mod python;
use pyo3::prelude::*;
use python::{path, tools};
use std::{collections::BTreeSet, fs};

#[test]
fn thunder_bluff() -> PyResult<()> {
    tools(|py| {
        let lua = py.import("audit_service_approach")?.call_method1("runtime", (false,))?;
        lua.call_method1("execute", (include_str!("guides/thunder_bluff.lua"),))?;
        Ok(())
    })
}

#[test]
fn npc_guides() -> PyResult<()> {
    tools(|py| {
        let lua = py.import("audit_service_approach")?.call_method1("runtime", (false,))?;
        let g = lua.call_method0("globals")?;
        let mut missing = BTreeSet::new();
        for r in g.call_method0("flights")?.call_method0("values")?.try_iter()? {
            let row = r?;
            let key = (row.get_item(1)?.extract::<u32>()?, row.get_item(2)?.extract::<u32>()?);
            assert_eq!(row.get_item(4)?.extract::<String>()?, "walk", "{key:?}");
            missing.insert(key);
        }
        assert!(!missing.is_empty());
        lua.call_method1("execute", (include_str!("guides/contacts.lua"),))?;
        let audit = py.import("audit_npc_guides")?;
        let rows = audit.call_method1("audit", (&lua,))?;
        g.call_method0("coverage")?;
        for r in rows.try_iter()? {
            let row = r?;
            if row.get_item(3)?.eq("flight")? && row.get_item(6)?.eq("3D")? {
                missing.remove(&(row.get_item(0)?.extract()?, row.get_item(2)?.extract()?));
            }
        }
        assert!(missing.is_empty(), "{missing:?}");
        Ok(())
    })
}

#[test]
fn review() -> PyResult<()> {
    tools(|py| {
        let audit = py.import("audit_npc_guides")?;
        let temp = tempfile::tempdir()?;
        let prior = temp.path().join("controls.csv");
        let header = audit.getattr("HEADER")?.extract::<Vec<String>>()?.join(",");
        let row = |status, evidence| (1, "A", 1, "bank", "personal", status, evidence, 1.0, 2.0);
        let good = row("reachable", "3D");
        let edge = row("boundary", "XY");
        fs::write(
            &prior,
            format!("{header}\n1,A,1,bank,personal,reachable,3D,1.0,2.0\n1,A,1,bank,personal,boundary,XY,1.0,2.0\n"),
        )?;
        for (rows, n) in [
            (vec![edge, good], 0),
            (vec![good, good], 0),
            (vec![edge, edge], 3),
            (vec![edge], 2),
        ] {
            assert_eq!(audit.call_method1("review", (path(py, &prior)?, rows))?.len()?, n);
        }
        Ok(())
    })
}
