use super::*;
use std::collections::BTreeSet;

// Exercise the audited operations in the two interpreters being observed.
const ROUTES: &str = r#"
import os, subprocess, sys, winreg
T = %(T)r
sys.path.insert(0, os.path.join(T, "mods"))
import routed_module
try:
    import never_there
except ImportError:
    pass
open(os.path.join(T, "data.txt")).read()
open(%(outside)r).read()
os.listdir(os.path.join(T, "listed"))
os.path.exists(os.path.join(T, "missing.txt"))
os.environ.get("WC_TEST_INPUTS_VAR")
with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\Microsoft\Windows NT\CurrentVersion") as key:
    winreg.QueryValueEx(key, "CurrentBuild")
from lupa import lua51
lua = lua51.LuaRuntime()
lua.globals().loadfile(os.path.join(T, "chunk.lua").replace("\\", "/"))()
lua.execute('local f = io.open("%(lua_open)s") f:read("*a") f:close()')
lua.execute('package.path = "%(lua_dir)s/?.lua" require("required")')
open(os.path.join(T, "made.txt"), "w").write("mine")
open(os.path.join(T, "made.txt")).read()
os.environ["WC_TEST_INPUTS_SET"] = "mine"
os.environ["WC_TEST_INPUTS_SET"]
subprocess.run([sys.executable, "-I", "-c", %(child)r], check=True)
"#;
const CHILD: &str = r#"import os, tempfile
own = os.path.join(tempfile.mkdtemp(dir=os.getcwd()), "own.txt")
open(own, "w").write("1")
open(own).read()
open(%r).read()
os.environ.get("WC_TEST_INPUTS_SET")
"#;

#[test]
fn recorded_routes() -> PyResult<()> {
    let temp = tempfile::tempdir()?;
    let dir = temp.path().join("r");
    let outside = temp.path().join("outside.txt");
    let slash = |p: &Path| p.to_str().unwrap().replace('\\', "/");
    write(&outside, "outside");
    let script = dir.join("routes.py");
    let child = CHILD.replace("%r", &format!("{:?}", dir.join("child.txt")));
    write(
        &script,
        ROUTES
            .replace("%(T)r", &format!("{dir:?}"))
            .replace("%(outside)r", &format!("{outside:?}"))
            .replace("%(lua_dir)s", &slash(&dir.join("lua")))
            .replace("%(lua_open)s", &slash(&dir.join("lua_opened.txt")))
            .replace("%(child)r", &format!("{child:?}")),
    );
    for file in [
        "mods/routed_module.py",
        "data.txt",
        "listed/one.txt",
        "chunk.lua",
        "lua_opened.txt",
        "lua/required.lua",
        "child.txt",
    ] {
        write(&dir.join(file), if file.ends_with(".lua") { "return 1" } else { "" });
    }
    let folder = dir.join("audit");
    fs::create_dir(&folder)?;
    tools(|py| {
        let python = py.import("sys")?.getattr("executable")?.extract::<String>()?;
        let args = py
            .import("inputs")?
            .call_method1("python_child", (vec![python.as_str(), "-I", script.to_str().unwrap()],))?
            .extract::<Vec<String>>()?;
        let out = Command::new(&args[0])
            .args(&args[1..])
            .current_dir(&dir)
            .env("WC_INPUTS", &folder)
            .env("WC_TEST_INPUTS_VAR", "one")
            .output()?;
        assert!(out.status.success(), "{out:?}");
        Ok(())
    })?;
    let mut starts = 0;
    let mut keys = BTreeSet::new();
    for file in fs::read_dir(folder)? {
        for line in fs::read_to_string(file?.path())?.lines() {
            let row = line.split('\t').collect::<Vec<_>>();
            assert_ne!(row[0], "V", "{line}");
            if row[0] == "P" {
                starts += 1;
                assert_eq!(row[3], "start");
            }
            keys.insert(format!("{} {}", row[0], row[2]));
        }
    }
    assert_eq!(starts, 2);
    for (tag, file) in [
        ("F", "mods/routed_module.py"),
        ("I", "mods|never_there"),
        ("F", "data.txt"),
        ("D", "listed"),
        ("S", "missing.txt"),
        ("F", "chunk.lua"),
        ("F", "lua_opened.txt"),
        ("F", "lua/required.lua"),
        ("F", "child.txt"),
        ("F", "routes.py"),
        ("W", "made.txt"),
        ("F", outside.to_str().unwrap()),
    ] {
        let key = format!(
            "{tag} {}",
            dir.join(file).display().to_string().replace('/', "\\").to_lowercase()
        );
        assert!(keys.contains(&key), "{key}");
    }
    assert!(keys.contains("E WC_TEST_INPUTS_VAR") && keys.contains("X WC_TEST_INPUTS_SET"));
    assert!(keys.iter().any(|k| k.starts_with("R ") && k.contains("CurrentBuild")));
    assert!(keys.iter().any(|k| k.starts_with("W ") && k.ends_with("own.txt")));
    Ok(())
}
