use super::*;
use regex::Regex;
use std::collections::{BTreeMap, BTreeSet};

#[test]
fn shipped_imports() -> PyResult<()> {
    tools(|py| {
        let game = py.import("game")?;
        let missing = game.call_method0("lacking")?;
        assert!(!missing.is_truthy()?, "{missing}");
        for name in ["numpy", "scipy"] {
            assert!(
                !py.import("importlib.util")?
                    .call_method1("find_spec", (name,))?
                    .is_none(),
                "{name}"
            );
        }
        let mut own = BTreeMap::new();
        for prefix in ["", "data/"] {
            for f in fs::read_dir(root().join("tools").join(prefix))? {
                let path = f?.path();
                if path.extension().is_some_and(|ext| ext == "py") {
                    let name = path.file_stem().unwrap().to_str().unwrap();
                    own.insert(format!("{prefix}{name}"), path.clone());
                    own.entry(name.to_owned()).or_insert(path);
                }
            }
        }
        let stdlib = py.import("sys")?.getattr("stdlib_module_names")?;
        let mut imported = BTreeSet::new();
        let ast = py.import("ast")?;
        let manifest = fs::read_to_string(root().join("packaging/shipped.ps1"))?;
        for m in Regex::new(r#""tools/([\w/]+)\.py""#).unwrap().captures_iter(&manifest) {
            let tree = ast.call_method1("parse", (fs::read_to_string(&own[&m[1]])?,))?;
            for node in ast.call_method1("walk", (tree,))?.try_iter()? {
                let node = node?;
                if node.is_instance(&ast.getattr("Import")?)? {
                    for alias in node.getattr("names")?.try_iter()? {
                        imported.insert(alias?.getattr("name")?.extract::<String>()?);
                    }
                } else if node.is_instance(&ast.getattr("ImportFrom")?)? && !node.getattr("level")?.is_truthy()? {
                    if let Some(name) = node.getattr("module")?.extract::<Option<String>>()? {
                        imported.insert(name);
                    }
                }
            }
        }
        let by_module = py
            .import("importlib.metadata")?
            .call_method0("packages_distributions")?;
        let mut needed = BTreeSet::new();
        for name in imported {
            let m = name.split('.').next().unwrap();
            if m == "data" || own.contains_key(m) || stdlib.contains(m)? {
                continue;
            }
            for d in by_module.get_item(m)?.extract::<Vec<String>>()? {
                needed.insert(d.to_lowercase());
            }
        }
        let listed = fs::read_to_string(root().join("tools/requirements.txt"))?
            .lines()
            .filter(|l| !l.trim().is_empty() && !l.starts_with('#'))
            .map(|l| {
                l.trim()
                    .split(|c: char| c.is_whitespace() || "<>=!~;[".contains(c))
                    .next()
                    .unwrap()
                    .to_lowercase()
            })
            .collect();
        assert_eq!(needed, listed);
        Ok(())
    })
}
