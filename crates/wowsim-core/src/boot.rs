//! The addon manager (`addons.lua`) for every simulator: booted, the eager Companion group with transitive
//! requirements and present optional dependencies; headless, each addon loaded on request.
use crate::{
    host::{Addon, Toc, host_ptr},
    lua_ffi::{self as ffi, Error, LUA_GLOBALSINDEX, LUA_REGISTRYINDEX, Result, lua_State},
    vm::Simulator,
};
use std::{
    collections::BTreeMap,
    env,
    ffi::c_int,
    fs,
    io::Write,
    path::{Path, PathBuf},
};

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

/// Push `(specs, roots)` tables onto the Lua stack.
unsafe fn push_catalog<'a>(
    l: *mut lua_State,
    all: impl IntoIterator<Item = (&'a str, &'a Toc)>,
) {
    let items: Vec<_> = all.into_iter().collect();
    unsafe {
        ffi::lua_createtable(l, 0, items.len() as c_int);
        let specs = ffi::lua_gettop(l);
        ffi::lua_newtable(l);
        let roots = ffi::lua_gettop(l);
        let mut root_idx = 0 as c_int;

        for (name, t) in items {
            ffi::lua_createtable(l, 0, 3);
            let info = ffi::lua_gettop(l);

            // info.meta
            ffi::lua_createtable(l, 0, t.metadata.len() as c_int);
            for (k, v) in &t.metadata {
                ffi::push_str(l, k);
                ffi::push_str(l, v);
                ffi::lua_rawset(l, -3);
            }
            ffi::lua_setfield(l, info, c"meta".as_ptr());

            // info.requires
            ffi::lua_createtable(l, t.required.len() as c_int, 0);
            for (i, dep) in t.required.iter().enumerate() {
                ffi::push_str(l, dep);
                ffi::lua_rawseti(l, -2, (i + 1) as c_int);
            }
            ffi::lua_setfield(l, info, c"requires".as_ptr());

            // info.optional
            ffi::lua_createtable(l, t.optional.len() as c_int, 0);
            for (i, dep) in t.optional.iter().enumerate() {
                ffi::push_str(l, dep);
                ffi::lua_rawseti(l, -2, (i + 1) as c_int);
            }
            ffi::lua_setfield(l, info, c"optional".as_ptr());

            ffi::push_str(l, name);
            ffi::lua_pushvalue(l, info);
            ffi::lua_rawset(l, specs);
            ffi::lua_pop(l, 1);

            if companion(t) {
                root_idx += 1;
                ffi::push_str(l, name);
                ffi::lua_rawseti(l, roots, root_idx);
            }
        }
    }
}

unsafe extern "C-unwind" fn emit_coverage(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let row = ffi::arg_bytes(l, 1)?;
            if let Some(ref file) = *(&raw const (*host_ptr(l)).coverage_file) {
                (&*file).write_all(&row).map_err(|e| e.to_string())?;
            }
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn record_nondet(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let reason = ffi::arg_string(l, 1)?;
            crate::record::nondet(&reason);
            Ok(0)
        })
    }
}

// Only wc-dev coverage supplies a collector. The workbench can load alternate
// trees, so only substitute bytecode for identical files in the checkout coverage names.
/// The checkout whose addon/ the coverage chunks were compiled from and whose tools/cover.lua
/// collects (`WC_COVERAGE_SOURCE`, set by wc-dev coverage): never the one this exe was built in.
fn coverage_source() -> Result<PathBuf> {
    env::var_os("WC_COVERAGE_SOURCE").map(PathBuf::from).ok_or_else(|| Error("missing coverage source".into()))
}

fn setup_coverage(sim: &mut Simulator) -> Result<()> {
    let Some(dir) = env::var_os("WC_COVERAGE") else {
        return Ok(());
    };
    let use_probes = env::var_os("WC_COVERAGE_PROBES").is_none_or(|v| v != "0");
    let out = if use_probes {
        let trace = Path::new(&dir).join(format!("{}.cells", std::process::id()));
        Some(fs::File::options().create(true).append(true).open(trace)?)
    } else {
        None
    };
    let hook = env::var("WC_COVERAGE_HOOK").map_err(|e| Error(e.to_string()))?;
    let base = Path::new(
        &env::var_os("WC_COVERAGE_ROOT").ok_or_else(|| Error("missing coverage root".into()))?,
    )
    .join("chunks");
    unsafe {
        let host = sim.host_ptr();
        *(&raw mut (*host).coverage_file) = out;
        *(&raw mut (*host).coverage_chunks) = Some(base);
    }
    let cover = fs::read(coverage_source()?.join("tools/cover.lua"))?;
    let l = sim.raw_state();
    unsafe {
        let top = ffi::lua_gettop(l);
        ffi::lua_pushcfunction(l, ffi::luaopen_package);
        ffi::lua_pushstring(l, c"package".as_ptr());
        if let Err(e) = ffi::pcall(l, 1, 0) {
            ffi::lua_settop(l, top);
            return Err(e);
        }
        if let Err(e) = ffi::load_chunk(l, &cover, "@cover.lua") {
            ffi::lua_settop(l, top);
            return Err(e);
        }
        ffi::push_str(l, &hook);
        ffi::lua_pushnil(l);
        if use_probes {
            ffi::lua_pushcfunction(l, emit_coverage);
        } else {
            ffi::lua_pushnil(l);
        }
        ffi::lua_pushcfunction(l, record_nondet);
        let res = ffi::pcall(l, 4, 0);
        ffi::lua_settop(l, top);
        res
    }
}

/// Installs `C_AddOns` over the stack's `specs`, loading with `files` and dispatching with
/// `event`; pushes the eager boot's `plan`.
unsafe fn install(l: *mut lua_State, specs: c_int, files: c_int, event: c_int) -> Result<()> {
    unsafe {
        ffi::load_host_chunk(l, include_bytes!("addons.lua"), "@addons.lua")?;
        ffi::lua_pushvalue(l, specs);
        ffi::lua_pushvalue(l, files);
        ffi::lua_pushvalue(l, event);
        ffi::pcall(l, 3, 1)
    }
}

/// Expects `(specs, roots, files_fn, event_fn)` on top of stack; pops them and pushes `next_fn`.
unsafe fn prepare(l: *mut lua_State) -> Result<()> {
    unsafe {
        let base = ffi::lua_gettop(l) - 4;
        let specs = base + 1;
        let roots = base + 2;
        install(l, specs, base + 3, base + 4)?;
        // Stack top is `plan` function. Call `plan(roots)` -> `(next, problem)`.
        ffi::lua_pushvalue(l, roots);
        ffi::pcall(l, 1, 2)?;
        if ffi::lua_type(l, -1) != ffi::LUA_TNIL {
            let problem = ffi::arg_string(l, -1).unwrap_or_else(|_| "addon plan error".into());
            ffi::lua_settop(l, base);
            return Err(Error(problem));
        }
        ffi::lua_pop(l, 1); // pop nil problem, leaving `next` on top
        ffi::lua_replace(l, specs);
        ffi::lua_settop(l, specs);
        Ok(())
    }
}

unsafe fn load_files(
    l: *mut lua_State,
    dir: &Path,
    name: &str,
    files: &[String],
    coverage: Option<&Path>,
) -> Result<()> {
    unsafe {
        let top = ffi::lua_gettop(l);
        ffi::lua_newtable(l);
        let ns = ffi::lua_gettop(l);
        for file in files {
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
                ffi::lua_settop(l, top);
                return Err(Error(format!("unsupported TOC entry {rel}")));
            }
            crate::record::file(&path);
            let mut bytes = fs::read(&path).map_err(|e| Error(format!("{rel}: {e}")))?;
            let mut covered = false;
            if let Some(chunks) = coverage {
                let source = coverage_source()?.join("addon");
                if fs::read(source.join(&rel)).is_ok_and(|original| original == bytes) {
                    bytes = fs::read(chunks.join(&rel))?;
                    covered = true;
                }
            }
            if !covered {
                crate::record::opaque(&path);
            }
            let src = bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&bytes);
            let chunk_name = format!("@{rel}");
            if let Err(e) = ffi::load_chunk(l, src, &chunk_name) {
                ffi::lua_settop(l, top);
                return Err(e);
            }
            ffi::push_str(l, name);
            ffi::lua_pushvalue(l, ns);
            if let Err(e) = ffi::pcall(l, 2, 0) {
                ffi::lua_settop(l, top);
                return Err(e);
            }
        }
        ffi::lua_settop(l, top);
        Ok(())
    }
}

fn companion(t: &Toc) -> bool {
    t.metadata.get("Group").is_some_and(|g| g == "WowCompanion")
}

/// Account saves for the eager Companion group and its required dependencies.
pub fn companion_saves(root: &Path, dirs: &[PathBuf]) -> Result<Vec<PathBuf>> {
    let all = catalog(root, &[])?;
    let mut pending: Vec<_> = all.iter()
        .filter(|(_, a)| companion(&a.toc) && !a.toc.metadata.get("LoadOnDemand")
            .is_some_and(|v| v == "1" || v.eq_ignore_ascii_case("true") || v.eq_ignore_ascii_case("yes")))
        .map(|(n, _)| n).collect();
    let mut seen = std::collections::BTreeSet::new();
    while let Some(name) = pending.pop() {
        if !seen.insert(name) {
            continue;
        }
        let toc = &all.get(name).ok_or_else(|| Error(format!("missing {name}")))?.toc;
        pending.extend(&toc.required);
    }
    for dir in dirs {
        let paths: Vec<_> = seen.iter().map(|name| dir.join(format!("{name}.lua")))
            .filter(|p| p.is_file()).collect();
        if !paths.is_empty() {
            return Ok(paths);
        }
    }
    Err(Error("no Companion saves found".into()))
}

/// Every addon folder in `root`, then each of `extra`, by name.
fn catalog(root: &Path, extra: &[PathBuf]) -> Result<BTreeMap<String, Addon>> {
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
                    saved: None,
                },
            );
        }
    }
    for dir in extra {
        let name = dir
            .file_name()
            .ok_or_else(|| Error(format!("invalid addon folder {}", dir.display())))?
            .to_string_lossy()
            .into_owned();
        let path = dir.join(format!("{name}.toc"));
        if !path.is_file() {
            return Err(Error(format!("missing TOC {}", path.display())));
        }
        if all.contains_key(&name) {
            return Err(Error(format!("duplicate addon {name}")));
        }
        crate::record::file(&path);
        all.insert(
            name,
            Addon {
                dir: dir.clone(),
                toc: parse(&fs::read_to_string(path)?),
                saved: None,
            },
        );
    }
    Ok(all)
}

unsafe extern "C-unwind" fn load_addon_files(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let name = ffi::arg_string(l, 1)?;
            let (dir, files, saved, coverage) = {
                let host = host_ptr(l);
                let addon = (*(&raw const (*host).addons))
                    .get(&name)
                    .ok_or_else(|| "unknown addon".to_owned())?;
                let cov = (*(&raw const (*host).coverage_chunks)).clone();
                (addon.dir.clone(), addon.toc.files.clone(), addon.saved.clone(), cov)
            };
            load_files(l, &dir, &name, &files, coverage.as_deref()).map_err(|e| e.0)?;
            if let Some(saved) = saved {
                let src = saved.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&saved);
                ffi::load_host_chunk(l, src, &format!("@SavedVariables/{name}.lua"))
                    .and_then(|()| ffi::pcall(l, 0, 0))
                    .map_err(|e| e.0)?;
            }
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn is_logged_in_true(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            ffi::lua_pushboolean(l, 1);
            Ok(1)
        })
    }
}

impl Simulator {
    /// Gives the host `all` and pushes their `(specs, roots)`.
    unsafe fn register(&mut self, all: BTreeMap<String, Addon>) {
        unsafe {
            push_catalog(self.raw_state(), all.iter().map(|(k, v)| (k.as_str(), &v.toc)));
            *(&raw mut (*self.host_ptr()).addons) = all;
        }
    }

    /// The addon manager over `root` and `extra` for a headless host: `C_AddOns` knows every
    /// addon and has loaded none, and nothing loads until `load_addon` asks. `saves` are the
    /// SavedVariables files by addon; each load runs as the game's does: the addon's files,
    /// its save, then ADDON_LOADED.
    pub fn manage_addons(
        &mut self,
        root: &Path,
        extra: &[PathBuf],
        saves: BTreeMap<String, Vec<u8>>,
    ) -> Result<()> {
        let mut all = catalog(root, extra)?;
        for (name, save) in saves {
            all.get_mut(&name)
                .ok_or_else(|| Error(format!("save for unknown addon {name}")))?
                .saved = Some(save);
        }
        let l = self.raw_state();
        unsafe {
            let top = ffi::lua_gettop(l);
            self.register(all);
            ffi::lua_pushcfunction(l, load_addon_files);
            ffi::lua_getfield(l, LUA_REGISTRYINDEX, c"dispatch".as_ptr());
            ffi::lua_getfield(l, -1, c"event".as_ptr());
            ffi::lua_remove(l, -2);
            let res = install(l, top + 1, top + 3, top + 4);
            ffi::lua_settop(l, top);
            res
        }
    }

    /// `C_AddOns.LoadAddOn(name)` with its requirements; the manager's reason when it refuses.
    pub fn load_addon(&mut self, name: &str) -> Result<()> {
        let l = self.raw_state();
        unsafe {
            let top = ffi::lua_gettop(l);
            ffi::lua_getfield(l, LUA_GLOBALSINDEX, c"C_AddOns".as_ptr());
            ffi::lua_getfield(l, -1, c"LoadAddOn".as_ptr());
            ffi::push_str(l, name);
            let res = ffi::pcall(l, 1, 2).and_then(|()| {
                if ffi::lua_toboolean(l, -2) != 0 {
                    return Ok(());
                }
                let why = ffi::arg_string(l, -1).unwrap_or_default();
                Err(Error(format!("{name} not loaded ({why})")))
            });
            ffi::lua_settop(l, top);
            res
        }
    }

    pub fn boot(&mut self, root: &Path) -> Result<Vec<String>> {
        self.boot_with(root, &[], 3, None)
    }

    pub fn boot_with(
        &mut self,
        root: &Path,
        extra: &[PathBuf],
        frames: u32,
        fixture: Option<&str>,
    ) -> Result<Vec<String>> {
        setup_coverage(self)?;
        let all = catalog(root, extra)?;
        let l = self.raw_state();
        let mut names = Vec::new();
        unsafe {
            let top = ffi::lua_gettop(l);
            self.register(all);
            ffi::lua_pushcfunction(l, load_addon_files);
            ffi::lua_getfield(l, LUA_REGISTRYINDEX, c"dispatch".as_ptr());
            ffi::lua_getfield(l, -1, c"event".as_ptr());
            ffi::lua_remove(l, -2);
            prepare(l)?;
            let next_idx = ffi::lua_gettop(l);

            // dispatch.secure()
            ffi::lua_getfield(l, LUA_REGISTRYINDEX, c"dispatch".as_ptr());
            ffi::lua_getfield(l, -1, c"secure".as_ptr());
            ffi::lua_remove(l, -2);
            if let Err(e) = ffi::pcall(l, 0, 0) {
                ffi::lua_settop(l, top);
                return Err(e);
            }

            loop {
                ffi::lua_pushvalue(l, next_idx);
                if let Err(e) = ffi::pcall(l, 0, 1) {
                    ffi::lua_settop(l, top);
                    return Err(e);
                }
                if ffi::lua_type(l, -1) == ffi::LUA_TNIL {
                    ffi::lua_pop(l, 1);
                    break;
                }
                let name = ffi::arg_string(l, -1).map_err(Error)?;
                ffi::lua_pop(l, 1);
                if name == "Harvest"
                    && let Some(script) = fixture
                {
                    ffi::load_host_chunk(l, script.as_bytes(), "@fixtures.lua")?;
                    if let Err(e) = ffi::pcall(l, 0, 0) {
                        ffi::lua_settop(l, top);
                        return Err(e);
                    }
                }
                names.push(name);
            }

            ffi::set_field_cfunc(l, LUA_GLOBALSINDEX, c"IsLoggedIn", is_logged_in_true);
            ffi::lua_settop(l, top);
        }

        self.event("VARIABLES_LOADED", ())?;
        self.event("PLAYER_LOGIN", ())?;
        self.event("PLAYER_ENTERING_WORLD", (true, false))?;
        for _ in 0..frames {
            self.tick(1. / 60.)?;
        }
        Ok(names)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{assets::Assets, text::Fonts, tree::Tree};

    fn boot(graph: &BTreeMap<String, Toc>) -> Result<Simulator> {
        let bytes = include_bytes!("../../../addon/WowCompanion_Fonts/Fonts/BarlowSemiCondensed.ttf");
        let font = ab_glyph::FontArc::try_from_slice(bytes).unwrap();
        let mut sim = Simulator::new(Tree::new(100, 100, Fonts::new(font)), Assets::default(), &[])?;
        sim.exec("C_AddOns, log, events = {}, {}, {}")?;
        let l = sim.raw_state();
        unsafe {
            let top = ffi::lua_gettop(l);
            push_catalog(l, graph.iter().map(|(k, v)| (k.as_str(), v)));
            ffi::load_chunk(l, b"return function(n) table.insert(log, n) end", "@files")?;
            ffi::pcall(l, 0, 1)?;
            ffi::load_chunk(
                l,
                br#"return function(e, n)
            assert(e == "ADDON_LOADED" and C_AddOns.IsAddOnLoaded(n))
            assert(log[#events+1] == n)
            table.insert(events, n)
        end"#,
                "@event",
            )?;
            ffi::pcall(l, 0, 1)?;
            let res = prepare(l);
            let log_len = {
                ffi::lua_getfield(l, LUA_GLOBALSINDEX, c"log".as_ptr());
                let n = ffi::lua_objlen(l, -1);
                ffi::lua_pop(l, 1);
                n
            };
            assert_eq!(log_len, 0);
            res?;
            let next_idx = ffi::lua_gettop(l);
            loop {
                ffi::lua_pushvalue(l, next_idx);
                ffi::pcall(l, 0, 1)?;
                let done = ffi::lua_type(l, -1) == ffi::LUA_TNIL;
                ffi::lua_pop(l, 1);
                if done {
                    break;
                }
            }
            ffi::lua_settop(l, top);
        }
        Ok(sim)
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
        boot(&graph)?.exec(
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
        )?;
        graph.insert(
            "Header".into(),
            parse("## LoadOnDemand: 1\n## RequiredDeps: Base"),
        );
        boot(&graph)?.exec(
            r#"
            local A = C_AddOns
            assert(A.IsAddOnLoadable("Tile", nil, true))
            assert(#log == 0 and #events == 0)
            assert(A.LoadAddOn("Tile") and A.LoadAddOn("Tile"))
            assert(table.concat(log, ",") == "Base,Header,Tile" and #events == 3)
        "#,
        )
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
        let mut sim = boot(&graph).unwrap();
        let log = sim
            .eval_json("return log", "@check", &serde_json::Value::Null)
            .unwrap();
        assert_eq!(log, serde_json::json!(["C", "B", "A"]));
    }

    #[test]
    fn broken_dependency_graphs_fail_before_loading_any_files() {
        let mut graph = BTreeMap::from([(
            "A".into(),
            parse("## Group: WowCompanion\n## Dependencies: B"),
        )]);
        assert!(
            boot(&graph)
                .err()
                .unwrap()
                .to_string()
                .contains("A requires B (DEP_MISSING)")
        );
        graph.insert("B".into(), parse("## Dependencies: A"));
        assert!(
            boot(&graph)
                .err()
                .unwrap()
                .to_string()
                .contains("DEP_CIRCULAR")
        );
    }

    #[test]
    fn a_managed_load_runs_files_then_save_then_addon_loaded() -> std::result::Result<(), Box<dyn std::error::Error>> {
        let root = env::temp_dir().join(format!("wowsim-manage-{}", std::process::id()));
        let dir = root.join("Saver");
        fs::create_dir_all(&dir)?;
        fs::write(dir.join("Saver.toc"), "## SavedVariables: SaverDB\nSaver.lua\n")?;
        fs::write(
            dir.join("Saver.lua"),
            r#"SEEN = {file = SaverDB, save = false}
            SaverDB = "file"
            local f = CreateFrame("Frame")
            f:RegisterEvent("ADDON_LOADED")
            f:SetScript("OnEvent", function(_, _, name) SEEN.event, SEEN.loaded = SaverDB, name end)"#,
        )?;
        let mut sim = crate::pack::load_headless(BTreeMap::new())?;
        let managed = sim.manage_addons(
            &root,
            &[],
            BTreeMap::from([("Saver".into(), b"SaverDB = {n = 1}".to_vec())]),
        );
        let loaded = managed.and_then(|()| sim.load_addon("Saver"));
        fs::remove_dir_all(&root)?;
        loaded?;
        sim.exec(
            r#"assert(SEEN.file == nil and SEEN.loaded == "Saver")
            assert(SEEN.event == SaverDB and SaverDB.n == 1)"#,
        )?;
        Ok(())
    }
}
