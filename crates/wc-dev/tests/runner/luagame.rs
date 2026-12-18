use super::*;
use pyo3::types::{PyDict, PyTuple};
use std::{collections::BTreeSet, path::PathBuf};

fn measured(py: Python<'_>) -> PyResult<Bound<'_, PyAny>> {
    let vm = py.import("luagame")?.call_method0("runtime")?;
    py.import("work_budget")?.call_method1("install_clock", (&vm,))?;
    Ok(vm)
}

#[test]
fn exact_clock() -> PyResult<()> {
    tools(|py| {
        let lua = measured(py)?;
        let span = lua.call_method1(
            "eval",
            (r#"function(prefix, n)
        local function sum(limit)
            local s = 0
            for i = 1, limit do s = s + i end
            return s
        end
        sum(prefix)
        local t = WORK_INSTRUCTIONS()
        sum(n)
        return WORK_INSTRUCTIONS() - t
    end"#,),
        )?;
        let base = span.call1((0, 300))?.extract::<i64>()?;
        for prefix in 0..1024 {
            for n in [300, 500] {
                assert_eq!(span.call1((prefix, n))?.extract::<i64>()?, base + 2 * (n - 300));
            }
        }
        let first = lua.call_method1("eval", ("math.random()",))?;
        assert!(measured(py)?.call_method1("eval", ("math.random()",))?.eq(first)?);
        let mut inputs = BTreeSet::new();
        for p in py.import("work_budget")?.call_method0("lupa_inputs")?.try_iter()? {
            inputs.insert(p?.extract::<PathBuf>()?);
        }
        for module in ["lupa.lua51", "tempfile"] {
            assert!(inputs.contains(&py.import(module)?.getattr("__file__")?.extract::<PathBuf>()?));
        }
        let dll = py
            .import("_winapi")?
            .call_method1("GetModuleFileName", (py.import("sys")?.getattr("dllhandle")?,))?;
        assert!(inputs.contains(&dll.extract::<PathBuf>()?));
        Ok(())
    })
}

fn placed(py: Python<'_>, padding: usize) -> PyResult<String> {
    let clutter = py.import("builtins")?.getattr("bytearray")?.call1((padding,))?;
    let vm = measured(py)?;
    drop(clutter);
    vm.call_method1(
        "execute",
        (r#"
    local keys, byRef, byName = {}, {}, {}
    for i = 1, 400 do keys[i] = {} end
    for i = 1, 400 do byRef[keys[i]] = i; byName[tostring(keys[i])] = i end
    local function until200(set)
        local n = 0
        for _, v in pairs(set) do n = n + 1 if v == 200 then return n end end
    end
    local t = WORK_INSTRUCTIONS()
    local a, b = until200(byRef), until200(byName)
    return a .. " " .. b .. " " .. (WORK_INSTRUCTIONS() - t) .. " " .. tostring(keys[1])
"#,),
    )?
    .extract()
}

#[test]
fn heap_placement() -> PyResult<()> {
    tools(|py| {
        if let Ok(n) = std::env::var("WC_HEAP_PADDING") {
            println!("placement={}", placed(py, n.parse().unwrap())?);
            return Ok(());
        }
        let temp = tempfile::tempdir()?;
        let answer = placed(py, 3)?;
        assert_eq!(placed(py, 5 << 20)?, answer);
        for (seed, padding, cwd) in [(1, 17, root()), (2, 1 << 20, temp.path())] {
            let out = Command::new(std::env::current_exe()?)
                .args(["--exact", "luagame::heap_placement", "--nocapture"])
                .current_dir(cwd)
                .env("WC_HEAP_PADDING", padding.to_string())
                .env("PYTHONHASHSEED", seed.to_string())
                .output()?;
            assert!(out.status.success(), "{out:?}");
            let stdout = String::from_utf8_lossy(&out.stdout);
            assert_eq!(
                stdout.lines().find_map(|s| s.strip_prefix("placement=")),
                Some(answer.as_str()),
                "{stdout}"
            );
        }
        Ok(())
    })
}

#[test]
fn failed_construction() -> PyResult<()> {
    tools(|py| {
        let budget = py.import("work_budget")?;
        let used = py.import("guard")?.getattr("used_mb")?;
        let committed = || used.call0()?.extract::<f64>();
        let lupa = py.import("lupa.lua51")?;
        let runtime = lupa.getattr("LuaRuntime")?;
        let init = py.import("functools")?.getattr("partialmethod")?.call1((
            runtime.getattr("execute")?,
            "t={} for i=1,20000 do t[i]={i} end error('made, then failed')",
        ))?;
        let attrs = PyDict::new(py);
        attrs.set_item("__init__", init)?;
        let fails = py
            .import("builtins")?
            .getattr("type")?
            .call1(("Fails", PyTuple::new(py, [runtime])?, attrs))?;
        let module = py.import("types")?.call_method0("SimpleNamespace")?;
        module.setattr("LuaRuntime", fails)?;
        module.setattr("__file__", lupa.getattr("__file__")?)?;
        let kw = PyDict::new(py);
        kw.set_item("encoding", "no-such-codec")?;
        for (provider, kwargs, msg) in [
            (lupa.as_any(), Some(&kw), "no-such-codec"),
            (&module, None, "made, then failed"),
        ] {
            let before = committed()?;
            assert!(before > 0.);
            for _ in 0..60 {
                let err = budget.getattr("runtime")?.call((provider,), kwargs).unwrap_err();
                assert!(err.to_string().contains(msg), "{err}");
            }
            let growth = (committed()? - before) * 1048576.;
            assert!(growth < 20_000_000., "retained {growth} bytes");
        }
        assert_eq!(placed(py, 3)?, placed(py, 3)?);
        Ok(())
    })
}

#[test]
fn ui_and_cached_chunks() -> PyResult<()> {
    tools(|py| {
        let game = py.import("luagame")?;
        let lua = game.call_method0("ui")?;
        lua.call_method1(
            "execute",
            (include_str!("ui.lua"), std::env::var_os("WC_COVERAGE").is_some()),
        )?;
        game.call_method0("ui")?.call_method1(
            "execute",
            ("TICK(2) assert(not calls and not GetCurrentKeyBoardFocus())",),
        )?;
        lua.call_method1("execute", ("TICK(0) assert(calls==2)",))?;
        let temp = tempfile::tempdir()?;
        let file = temp.path().join("addon.lua");
        fs::write(&file, "calls = (calls or 0) + 1")?;
        let run = |vm: &Bound<'_, PyAny>| -> PyResult<i32> {
            game.call_method1("execute_file", (vm, path(py, &file)?, "addon.lua"))?;
            vm.call_method0("globals")?.getattr("calls")?.extract()
        };
        assert_eq!(run(&lua)?, 3);
        let fresh = game.call_method0("runtime")?;
        assert_eq!(run(&fresh)?, 1);
        assert_eq!(lua.call_method0("globals")?.getattr("calls")?.extract::<i32>()?, 3);
        rewrite(&file, "calls = (calls or 0) + 2")?;
        assert_eq!(run(&fresh)?, 3);
        Ok(())
    })
}

fn scratch(test: impl FnOnce(Python<'_>, &Bound<'_, PyModule>, &Path) -> PyResult<()>) -> PyResult<()> {
    tools(|py| {
        let tmp = tempfile::tempdir()?;
        let repo = tmp.path();
        let cache = path(py, &repo.join("cache"))?;
        let budget = py.import("work_budget")?;
        let mock = py.import("unittest.mock")?;
        let stack = py.import("contextlib")?.call_method0("ExitStack")?;
        for (name, value) in [("ROOT", path(py, repo)?), ("CACHE", cache.clone())] {
            let patch = mock.getattr("patch")?.call_method1("object", (&budget, name, value))?;
            stack.call_method1("enter_context", (patch,))?;
        }
        let result = test(py, &budget, repo);
        budget.call_method1("release", (cache,))?;
        stack.call_method0("close")?;
        result
    })
}

#[test]
fn working_files() -> PyResult<()> {
    scratch(|py, budget, repo| {
        let folder = repo.join("addon/Example");
        let tracked = folder.join("tracked.lua");
        let deleted = folder.join("deleted.lua");
        write(&tracked, "original");
        write(&deleted, "");
        budget.call_method1("git", ("init", "-q"))?;
        budget.call_method1("git", ("add", "addon"))?;
        fs::remove_file(deleted)?;
        write(&tracked, "edited");
        write(&repo.join(".gitignore"), "Modules.lua\ntracked.lua\n");
        write(&folder.join("Modules.lua"), "private");
        write(&folder.join("new [file].lua"), "new");
        let index = repo.join(".git/index");
        let staged = fs::read(&index)?;
        let working = || budget.call_method0("working_tree")?.extract::<String>();
        let extract = |tree: &str| budget.call_method1("extract", (tree,))?.extract::<PathBuf>();
        let tree = working()?;
        let addon = extract(&tree)?;
        let snapshot = addon.join("Example/tracked.lua");
        let files = path(py, &addon)?
            .call_method1("rglob", ("*.lua",))?
            .try_iter()?
            .map(|p| p?.extract::<PathBuf>())
            .collect::<PyResult<BTreeSet<_>>>()?;
        assert_eq!(files, [snapshot.clone(), addon.join("Example/new [file].lua")].into());
        assert_eq!(fs::read_to_string(&snapshot)?, "edited");
        assert_eq!(fs::read_to_string(addon.join("Example/new [file].lua"))?, "new");
        assert!(
            !path(py, &snapshot)?
                .call_method1("samefile", (&tracked,))?
                .is_truthy()?
        );
        use std::io::Write;
        if let Err(e) = fs::OpenOptions::new()
            .append(true)
            .open(&snapshot)
            .and_then(|mut f| f.write_all(b"leak"))
        {
            assert_eq!(e.kind(), std::io::ErrorKind::PermissionDenied);
        }
        assert_eq!(fs::read_to_string(&tracked)?, "edited");
        let patch = py
            .import("unittest.mock")?
            .getattr("patch")?
            .call_method1("object", (budget, "git"))?;
        let mock = patch.call_method0("start")?;
        let second = extract(&tree);
        patch.call_method0("stop")?;
        assert_eq!(second?, addon);
        mock.call_method0("assert_not_called")?;
        write(&tracked, "newest");
        let newer = working()?;
        assert_ne!(newer, tree);
        assert_eq!(fs::read_to_string(&snapshot)?, "edited");
        assert_eq!(fs::read(index)?, staged);
        assert!(extract(&newer)?.is_dir() && addon.is_dir());
        budget.call_method1("release", (budget.getattr("CACHE")?,))?;
        let stage = repo.join("cache").join(format!("{tree}.stage"));
        fs::create_dir(&stage)?;
        let original = budget.call_method1("git", ("write-tree",))?.extract::<String>()?;
        assert!(extract(&original)?.is_dir() && !addon.exists() && !stage.exists());
        Ok(())
    })
}

#[test]
fn base_cache() -> PyResult<()> {
    scratch(|py, budget, repo| {
        let fixture = repo.join("fixture");
        write(&fixture, "a");
        let mock = py.import("unittest.mock")?;
        let patch = mock.getattr("patch")?;
        let stack = py.import("contextlib")?.call_method0("ExitStack")?;
        let enter = stack.getattr("enter_context")?;
        let head = path(py, &repo.join("addon"))?;
        let base = path(py, repo)?;
        let tree = enter.call1((patch.call_method1("object", (budget, "working_tree"))?,))?;
        tree.setattr("return_value", "working")?;
        let lookup = PyDict::new(py);
        lookup.set_item("working", &head)?;
        lookup.set_item("base", &base)?;
        let extract = enter.call1((patch.call_method1("object", (budget, "extract"))?,))?;
        extract.setattr("side_effect", lookup.getattr("__getitem__")?)?;
        let git = enter.call1((patch.call_method1("object", (budget, "git"))?,))?;
        git.setattr("return_value", "base")?;
        enter.call1((patch.call_method1("object", (py.import("sys")?, "argv", vec!["runner", "--base", "HEAD"]))?,))?;
        let env = py.import("os")?.getattr("environ")?;
        enter.call1((patch.call_method1("dict", (&env,))?,))?;
        env.call_method1("pop", ("WC_COVERAGE", py.None()))?;
        let measure = mock.call_method0("Mock")?;
        let metrics = PyDict::new(py);
        metrics.set_item("steps", 1)?;
        measure.setattr("return_value", metrics)?;
        let inputs = mock.call_method0("Mock")?;
        inputs.setattr("return_value", vec![path(py, &fixture)?])?;
        let kw = PyDict::new(py);
        kw.set_item("inputs", inputs)?;
        let compare = || budget.call_method("compare_to_base", ("probe", &measure), Some(&kw));
        let calls = || -> PyResult<Vec<PathBuf>> {
            let paths = measure
                .getattr("call_args_list")?
                .try_iter()?
                .map(|c| c?.getattr("args")?.get_item(0)?.extract())
                .collect::<PyResult<_>>()?;
            measure.call_method0("reset_mock")?;
            Ok(paths)
        };
        let result = (|| -> PyResult<()> {
            let head = repo.join("addon");
            let cache = repo.join("cache");
            fs::create_dir(&cache)?;
            env.set_item("WC_COVERAGE", repo.to_str().unwrap())?;
            compare()?;
            assert!(fs::read_dir(&cache)?.next().is_none());
            assert_eq!(calls()?, [&head, repo]);
            env.del_item("WC_COVERAGE")?;
            compare()?;
            compare()?;
            assert_eq!(calls()?, [&head, repo, &head]);
            env.set_item("WC_COVERAGE", repo.to_str().unwrap())?;
            compare()?;
            assert_eq!(calls()?, [&head, repo]);
            env.del_item("WC_COVERAGE")?;
            rewrite(&fixture, "b")?;
            compare()?;
            assert_eq!(calls()?, [&head, repo]);
            for entry in fs::read_dir(&cache)? {
                let p = entry?.path();
                if p.extension().is_some_and(|s| s == "json") {
                    let text = fs::read_to_string(&p)?.replace("\"steps\": 1", "\"steps\": 2");
                    fs::write(&p, text)?;
                }
            }
            let err = compare().unwrap_err();
            assert!(
                err.is_instance_of::<pyo3::exceptions::PyValueError>(py)
                    && err.to_string().contains("damaged work measurement"),
                "{err}"
            );
            Ok(())
        })();
        stack.call_method0("close")?;
        result
    })
}
