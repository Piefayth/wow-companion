//! Eager Companion group, transitive requirements and present optional dependencies.
use crate::vm::Simulator;
use mlua::{Error, Result, Table};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    path::Path,
};
#[derive(Default)]
struct Toc {
    group: bool,
    lazy: bool,
    required: Vec<String>,
    optional: Vec<String>,
    files: Vec<String>,
    metadata: BTreeMap<String, String>,
}
fn parse(src: &str) -> Toc {
    let mut t = Toc::default();
    for line in src.trim_start_matches('\u{feff}').lines().map(str::trim) {
        if let Some((key, val)) = line.strip_prefix("##").and_then(|s| s.split_once(':')) {
            let key = key.trim();
            let val = val.trim();
            t.metadata.insert(key.into(), val.into());
            let names = val
                .split(',')
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(String::from);
            match key {
                "Group" => t.group = val == "WowCompanion",
                "Dependencies" | "RequiredDeps" | "Deps" | "Dep" => t.required.extend(names),
                "OptionalDeps" => t.optional.extend(names),
                "LoadOnDemand" => t.lazy = matches!(val, "1" | "true" | "yes"),
                _ => {}
            }
        } else if !line.starts_with('#') && !line.is_empty() {
            t.files.push(line.replace('\\', "/"))
        }
    }
    t
}
fn order(all: &BTreeMap<String, Toc>) -> Result<Vec<String>> {
    let mut wanted = BTreeSet::new();
    let mut queue: Vec<_> = all
        .iter()
        .filter(|(_, t)| t.group && !t.lazy)
        .map(|(k, _)| k.clone())
        .collect();
    while let Some(name) = queue.pop() {
        if wanted.insert(name.clone()) {
            let t = all
                .get(&name)
                .ok_or_else(|| Error::runtime(format!("missing dependency {name}")))?;
            queue.extend(t.required.iter().cloned())
        }
    }
    fn visit(
        name: &str,
        all: &BTreeMap<String, Toc>,
        wanted: &BTreeSet<String>,
        seen: &mut BTreeSet<String>,
        out: &mut Vec<String>,
    ) -> Result<()> {
        if !seen.insert(name.into()) {
            return if out.iter().any(|n| n == name) {
                Ok(())
            } else {
                Err(Error::runtime(format!("dependency cycle through {name}")))
            };
        }
        let t = &all[name];
        for dep in t
            .required
            .iter()
            .chain(&t.optional)
            .filter(|d| wanted.contains(*d))
        {
            visit(dep, all, wanted, seen, out)?
        }
        out.push(name.into());
        Ok(())
    }
    let mut seen = BTreeSet::new();
    let mut out = vec![];
    for name in &wanted {
        visit(name, all, &wanted, &mut seen, &mut out)?
    }
    Ok(out)
}
// Only wc-dev coverage supplies a collector. The workbench can load alternate
// trees, so only substitute bytecode for identical files in this checkout.
fn coverage(lua: &mlua::Lua) -> Result<Option<std::path::PathBuf>> {
    use std::{env, io::Write};
    let Some(dir) = env::var_os("WC_COVERAGE") else {
        return Ok(None);
    };
    let trace = Path::new(&dir).join(format!("{}.cells", std::process::id()));
    let out = fs::File::options().create(true).append(true).open(trace)?;
    let emit = lua.create_function(move |_, row: mlua::String| {
        (&out).write_all(&row.as_bytes()).map_err(Error::external)
    })?;
    let hook = env::var("WC_COVERAGE_HOOK").map_err(Error::external)?;
    let base = Path::new(
        &env::var_os("WC_COVERAGE_ROOT").ok_or_else(|| Error::runtime("missing coverage root"))?,
    )
    .join("chunks");
    lua.load_std_libs(mlua::StdLib::PACKAGE)?;
    lua.load(fs::read(
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tools/cover.lua"),
    )?)
    .set_name("@cover.lua")
    .call::<()>((hook, mlua::Value::Nil, emit))?;
    Ok(Some(base))
}

impl Simulator {
    pub fn boot(&self, root: &Path) -> Result<Vec<String>> {
        self.boot_with(root, 3, None)
    }
    pub fn boot_with(
        &self,
        root: &Path,
        frames: u32,
        fixture: Option<&str>,
    ) -> Result<Vec<String>> {
        let coverage = coverage(&self.lua)?;
        let mut all = BTreeMap::new();
        for dir in fs::read_dir(root)? {
            let dir = dir?;
            let name = dir.file_name().to_string_lossy().into_owned();
            let path = dir.path().join(format!("{name}.toc"));
            if path.is_file() {
                all.insert(name, parse(&fs::read_to_string(path)?));
            }
        }
        let names = order(&all)?;
        let lua = &self.lua;
        let meta = lua.create_table()?;
        for (name, t) in &all {
            let info =
                lua.create_table_from(t.metadata.iter().map(|(k, v)| (k.as_str(), v.as_str())))?;
            info.set(
                "requires",
                lua.create_sequence_from(t.required.iter().map(String::as_str))?,
            )?;
            info.set("lazy", t.lazy)?;
            meta.set(name.as_str(), info)?;
        }
        let keys = lua.create_sequence_from(all.keys().map(String::as_str))?;
        let root = root.to_owned();
        let files = lua.create_function(move |lua, name: String| {
            let toc = all
                .get(&name)
                .ok_or_else(|| Error::runtime("unknown addon"))?;
            let namespace = lua.create_table()?;
            for file in &toc.files {
                let rel = format!("{name}/{file}");
                if rel == "WowCompanion_Agent/Modules.lua" {
                    continue;
                }
                let path = root.join(&rel);
                if !path.exists()
                    && matches!(
                        rel.as_str(),
                        "WowCompanion_Link/Build.lua"
                            | "WowCompanion_Mailbox/Mail.lua"
                            | "WowCompanion_Market/Sales.lua"
                    )
                {
                    continue;
                }
                if !file.ends_with(".lua") {
                    return Err(Error::runtime(format!("unsupported TOC entry {rel}")));
                }
                let mut bytes =
                    fs::read(&path).map_err(|e| Error::runtime(format!("{rel}: {e}")))?;
                if let Some(chunks) = &coverage {
                    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon");
                    if fs::read(source.join(&rel)).is_ok_and(|original| original == bytes) {
                        bytes = fs::read(chunks.join(&rel))?;
                    }
                }
                lua.load(bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&bytes))
                    .set_name(format!("@{rel}"))
                    .call::<()>((name.as_str(), namespace.clone()))?;
            }

            Ok(())
        })?;
        let event = lua
            .named_registry_value::<Table>("dispatch")?
            .get::<mlua::Function>("event")?;
        let load: mlua::Function = lua
            .load(include_str!("addons.lua"))
            .set_name("@addons.lua")
            .call((keys, meta, files, event))?;
        for name in &names {
            load.call::<()>(name.as_str())?;
            if name == "Harvest"
                && let Some(script) = fixture
            {
                lua.load(script).set_name("@fixtures.lua").exec()?;
            }
        }
        lua.globals()
            .set("IsLoggedIn", lua.create_function(|_, ()| Ok(true))?)?;
        self.event("VARIABLES_LOADED", ())?;
        self.event("PLAYER_LOGIN", ())?;
        self.event("PLAYER_ENTERING_WORLD", (true, false))?;
        for _ in 0..frames {
            self.tick(1. / 60.)?
        }
        Ok(names)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn eager_closure_orders_optional_members_and_loads_required_lazy_addons() {
        let graph = BTreeMap::from([
            (
                "A".into(),
                parse(
                    "\u{feff}## Group: WowCompanion\n## RequiredDeps: C\n## OptionalDeps: B, D, Unknown\nPath\\file.lua",
                ),
            ),
            (
                "B".into(),
                parse("## Group: WowCompanion\n## Dependencies: C"),
            ),
            ("C".into(), parse("## LoadOnDemand: 1")),
            (
                "D".into(),
                parse("## Group: WowCompanion\n## LoadOnDemand: 1"),
            ),
        ]);
        assert_eq!(graph["A"].files, ["Path/file.lua"]);
        assert_eq!(order(&graph).unwrap(), ["C", "B", "A"]);
    }

    #[test]
    fn broken_dependency_graphs_fail_before_loading_any_files() {
        let mut graph = BTreeMap::from([(
            "A".into(),
            parse("## Group: WowCompanion\n## Dependencies: B"),
        )]);
        assert!(
            order(&graph)
                .unwrap_err()
                .to_string()
                .contains("missing dependency B")
        );
        graph.insert("B".into(), parse("## Dependencies: A"));
        assert!(order(&graph).unwrap_err().to_string().contains("cycle"));
    }
}
