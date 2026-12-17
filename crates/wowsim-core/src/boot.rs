//! Eager Companion group, transitive requirements and present optional dependencies.
use crate::vm::Simulator;
use mlua::{Error, Function, Lua, LuaSerdeExt, Result, Table};
use std::{
    collections::BTreeMap,
    fs,
    path::{Path, PathBuf},
};
struct Addon {
    dir: PathBuf,
    toc: Toc,
}
#[derive(Default)]
struct Toc {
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
            if key == "RequiredDeps" || key.starts_with("Dep") {
                t.required.extend(names);
            } else if key == "OptionalDeps" {
                t.optional.extend(names);
            }
        } else if !line.starts_with('#') && !line.is_empty() {
            t.files.push(line.replace('\\', "/"))
        }
    }
    t
}

fn catalog<'a>(
    lua: &Lua,
    all: impl IntoIterator<Item = (&'a str, &'a Toc)>,
) -> Result<(Table, Table)> {
    let specs = lua.create_table()?;
    let roots = lua.create_table()?;
    for (name, t) in all {
        let info = lua.create_table()?;
        info.set("meta", lua.to_value(&t.metadata)?)?;
        info.set("requires", lua.to_value(&t.required)?)?;
        info.set("optional", lua.to_value(&t.optional)?)?;
        specs.set(name, info)?;
        if t.metadata.get("Group").is_some_and(|g| g == "WowCompanion") {
            roots.raw_push(name)?;
        }
    }
    Ok((specs, roots))
}
// Only wc-dev coverage supplies a collector. The workbench can load alternate
// trees, so only substitute bytecode for identical files in this checkout.
fn coverage(lua: &mlua::Lua) -> Result<Option<std::path::PathBuf>> {
    use std::{env, io::Write};
    let Some(dir) = env::var_os("WC_COVERAGE") else {
        return Ok(None);
    };
    let use_probes = env::var_os("WC_COVERAGE_PROBES").is_none_or(|v| v != "0");
    let emit = if use_probes {
        let trace = Path::new(&dir).join(format!("{}.cells", std::process::id()));
        let out = fs::File::options().create(true).append(true).open(trace)?;
        mlua::Value::Function(lua.create_function(move |_, row: mlua::String| {
            (&out).write_all(&row.as_bytes()).map_err(Error::external)
        })?)
    } else {
        mlua::Value::Nil
    };
    let nondet = lua.create_function(|_, reason: String| {
        crate::record::nondet(&reason);
        Ok(())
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
    .call::<()>((hook, mlua::Value::Nil, emit, nondet))?;
    Ok(Some(base))
}

fn prepare(
    lua: &Lua,
    (specs, roots): (Table, Table),
    files: Function,
    event: Function,
) -> Result<Function> {
    let plan: Function = crate::vm::host(lua, "@addons.lua", include_str!("addons.lua"))?
        .call((specs, files, event))?;
    let (next, problem): (Function, Option<String>) = plan.call(roots)?;
    if let Some(problem) = problem {
        return Err(Error::runtime(problem));
    }
    Ok(next)
}

fn load_files(
    lua: &Lua,
    dir: &Path,
    name: &str,
    toc: &Toc,
    coverage: Option<&Path>,
) -> Result<()> {
    let namespace = lua.create_table()?;
    for file in &toc.files {
        let rel = format!("{name}/{file}");
        if rel == "WowCompanion_Agent/Modules.lua" {
            continue;
        }
        let path = dir.join(file);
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
        crate::record::file(&path);
        let mut bytes = fs::read(&path).map_err(|e| Error::runtime(format!("{rel}: {e}")))?;
        let mut covered = false;
        if let Some(chunks) = coverage {
            let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon");
            if fs::read(source.join(&rel)).is_ok_and(|original| original == bytes) {
                bytes = fs::read(chunks.join(&rel))?;
                covered = true;
            }
        }
        if !covered {
            crate::record::opaque(&path);
        }
        lua.load(bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&bytes))
            .set_name(format!("@{rel}"))
            .call::<()>((name, namespace.clone()))?;
    }
    Ok(())
}

/// Load one TOC without dispatching login events during an offline fold.
pub fn load_addon(lua: &Lua, root: &Path, name: &str) -> Result<()> {
    let dir = root.join(name);
    let toc_path = dir.join(format!("{name}.toc"));
    crate::record::file(&toc_path);
    let toc = fs::read_to_string(toc_path)?;
    load_files(lua, &dir, name, &parse(&toc), None)
}

impl Simulator {
    pub fn boot(&self, root: &Path) -> Result<Vec<String>> {
        self.boot_with(root, &[], 3, None)
    }
    pub fn boot_with(
        &self,
        root: &Path,
        extra: &[PathBuf],
        frames: u32,
        fixture: Option<&str>,
    ) -> Result<Vec<String>> {
        let coverage = coverage(&self.lua)?;
        let mut all = BTreeMap::new();
        crate::record::dir(root);
        for dir in fs::read_dir(root)? {
            let dir = dir?;
            let name = dir.file_name().to_string_lossy().into_owned();
            let path = dir.path().join(format!("{name}.toc"));
            if path.is_file() {
                crate::record::file(&path);
                all.insert(
                    name,
                    Addon {
                        dir: dir.path(),
                        toc: parse(&fs::read_to_string(path)?),
                    },
                );
            }
        }
        for dir in extra {
            let name = dir
                .file_name()
                .ok_or_else(|| Error::runtime(format!("invalid addon folder {}", dir.display())))?
                .to_string_lossy()
                .into_owned();
            let path = dir.join(format!("{name}.toc"));
            if !path.is_file() {
                return Err(Error::runtime(format!("missing TOC {}", path.display())));
            }
            if all.contains_key(&name) {
                return Err(Error::runtime(format!("duplicate addon {name}")));
            }
            crate::record::file(&path);
            all.insert(
                name,
                Addon {
                    dir: dir.clone(),
                    toc: parse(&fs::read_to_string(path)?),
                },
            );
        }
        let lua = &self.lua;
        let addons = catalog(lua, all.iter().map(|(k, v)| (k.as_str(), &v.toc)))?;
        let files = lua.create_function(move |lua, name: String| {
            let addon = all
                .get(&name)
                .ok_or_else(|| Error::runtime("unknown addon"))?;
            load_files(lua, &addon.dir, &name, &addon.toc, coverage.as_deref())
        })?;
        let dispatch = lua.named_registry_value::<Table>("dispatch")?;
        let next = prepare(lua, addons, files, dispatch.get("event")?)?;
        dispatch.get::<Function>("secure")?.call::<()>(())?;
        let mut names = Vec::new();
        while let Some(name) = next.call::<Option<String>>(())? {
            if name == "Harvest"
                && let Some(script) = fixture
            {
                crate::vm::host(lua, "@fixtures.lua", script)?.call::<()>(())?;
            }
            names.push(name);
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

    fn boot(graph: &BTreeMap<String, Toc>) -> Result<Lua> {
        let lua = Lua::new();
        lua.load("C_AddOns, log, events = {}, {}, {}").exec()?;
        let files = lua
            .load("return function(n) table.insert(log, n) end")
            .eval()?;
        let event = lua
            .load(
                r#"return function(e, n)
            assert(e == "ADDON_LOADED" and C_AddOns.IsAddOnLoaded(n))
            assert(log[#events+1] == n)
            table.insert(events, n)
        end"#,
            )
            .eval()?;
        let next = prepare(
            &lua,
            catalog(&lua, graph.iter().map(|(k, v)| (k.as_str(), v)))?,
            files,
            event,
        );
        assert_eq!(lua.globals().get::<Table>("log")?.raw_len(), 0);
        let next = next?;
        while next.call::<Option<String>>(())?.is_some() {}
        Ok(lua)
    }

    #[test]
    fn demand_checks_the_whole_chain_before_files_or_events() -> Result<()> {
        let mut graph = BTreeMap::from([
            (
                "Tile".into(),
                parse(
                    "## Group: WowCompanion\n## LoadOnDemand: 1\n## Dependencies: Base, Header\n## OptionalDeps: Absent",
                ),
            ),
            ("Base".into(), parse("## LoadOnDemand: 1")),
        ]);
        boot(&graph)?
            .load(
                r#"
            local A = C_AddOns
            for i = 1, 2 do
                local ok, why = A.IsAddOnLoadable("Tile", nil, true)
                assert(not ok and why == "DEP_MISSING")
                local loaded, reason = A.LoadAddOn("Tile")
                assert(not loaded and reason == why)
                assert(#log == 0 and #events == 0 and not A.IsAddOnLoaded("Base"))
            end
        "#,
            )
            .exec()?;
        graph.insert(
            "Header".into(),
            parse("## LoadOnDemand: 1\n## RequiredDeps: Base"),
        );
        boot(&graph)?
            .load(
                r#"
            local A = C_AddOns
            assert(A.IsAddOnLoadable("Tile", nil, true))
            assert(#log == 0 and #events == 0)
            assert(A.LoadAddOn("Tile") and A.LoadAddOn("Tile"))
            assert(table.concat(log, ",") == "Base,Header,Tile" and #events == 3)
        "#,
            )
            .exec()
    }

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
        let lua = boot(&graph).unwrap();
        assert_eq!(
            lua.globals().get::<Vec<String>>("log").unwrap(),
            ["C", "B", "A"]
        );
    }

    #[test]
    fn broken_dependency_graphs_fail_before_loading_any_files() {
        let mut graph = BTreeMap::from([(
            "A".into(),
            parse("## Group: WowCompanion\n## Dependencies: B"),
        )]);
        assert!(
            boot(&graph)
                .unwrap_err()
                .to_string()
                .contains("A requires B (DEP_MISSING)")
        );
        graph.insert("B".into(), parse("## Dependencies: A"));
        assert!(
            boot(&graph)
                .unwrap_err()
                .to_string()
                .contains("DEP_CIRCULAR")
        );
    }
}
