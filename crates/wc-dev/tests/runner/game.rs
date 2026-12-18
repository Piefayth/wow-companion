use super::*;
use pyo3::exceptions::PyPermissionError;
use std::path::PathBuf;

#[test]
fn worktree_and_release() -> PyResult<()> {
    let tmp = tempfile::tempdir()?;
    let main = tmp.path().join("main");
    let wt = main.join(".claude/worktrees/w");
    let git = main.join(".git/worktrees/w");
    let data = main.join("player");
    let profile = data.join("profile.md");
    write(&profile, "terms");
    write(&git.join("commondir"), "../..\n");
    write(&wt.join(".git"), format!("gitdir: {}\n", git.display()));
    for (checkout, binary) in [
        (&*wt, main.join("target/companion/wow-companion.exe")),
        (tmp.path(), tmp.path().join("wow-companion.exe")),
    ] {
        let tools = checkout.join("tools");
        fs::create_dir(&tools)?;
        fs::copy(root().join("tools/game.py"), tools.join("game.py"))?;
        write(&binary, "");
        let agent = checkout.join("agent.exe");
        let resolve = |exe: &Path| {
            interpreter()
                .args([
                    "-c",
                    "import sys; sys.path[:0] = sys.argv[1:]; import game; print(game.companion())",
                ])
                .arg(&tools)
                .arg(root().join("tools"))
                .env("WOW_COMPANION_EXE", exe)
                .output()
                .unwrap()
        };
        let found = |exe: &Path, expected: &Path| {
            let r = resolve(exe);
            assert!(r.status.success(), "{r:?}");
            assert_eq!(Path::new(String::from_utf8_lossy(&r.stdout).trim()), expected);
        };
        found(Path::new(""), &binary);
        let r = resolve(&agent);
        assert!(
            !r.status.success() && String::from_utf8_lossy(&r.stderr).contains(agent.to_str().unwrap()),
            "{r:?}"
        );
        write(&agent, "");
        found(&agent, &agent);
    }
    tools(|py| {
        let game = py.import("game")?;
        let dir = |p: &Path| {
            game.call_method1("data_dir", (p.to_str().unwrap(),))?
                .extract::<(PathBuf, bool)>()
        };
        assert_eq!(dir(&main)?, (data.clone(), false));
        assert_eq!(dir(&wt)?, (data.clone(), true));
        fs::create_dir(wt.join("player"))?;
        assert_eq!(dir(&wt)?, (wt.join("player"), false));
        let other = if wt.starts_with("Q:") {
            r"R:\player\modules\M.lua"
        } else {
            r"Q:\player\modules\M.lua"
        };
        for (p, expected) in [(wt.join("addon/x.lua"), "addon/x.lua"), (PathBuf::from(other), other)] {
            assert_eq!(
                game.call_method1("rel", (p, &wt))?.extract::<PathBuf>()?,
                Path::new(expected)
            );
        }
        let os = py.import("os")?;
        let open = py.import("builtins")?.getattr("open")?;
        let elsewhere = tmp.path().join("elsewhere");
        write(&elsewhere.join("mine.txt"), "x");
        game.call_method1("guard", (&data,))?;
        assert_eq!(
            open.call1((&profile,))?.call_method0("read")?.extract::<String>()?,
            "terms"
        );
        let denied = |result: PyResult<Bound<'_, PyAny>>| {
            let e = result.unwrap_err();
            assert!(e.is_instance_of::<PyPermissionError>(py), "{e}");
        };
        for (file, mode) in [("profile.md", "w"), ("new.txt", "a"), ("sub/../made.txt", "x")] {
            denied(open.call1((data.join(file), mode)));
        }
        let flags = os.getattr("O_WRONLY")?.extract::<i32>()? | os.getattr("O_CREAT")?.extract::<i32>()?;
        denied(os.call_method1("open", (data.join("low.txt"), flags)));
        denied(os.call_method1("remove", (&profile,)));
        denied(os.call_method1("replace", (elsewhere.join("mine.txt"), data.join("moved.txt"))));
        denied(os.call_method1("mkdir", (data.join("dir"),)));
        open.call1((elsewhere.join("ok.txt"), "w"))?
            .call_method1("write", ("x",))?;
        assert_eq!(fs::read_to_string(profile)?, "terms");
        Ok(())
    })
}
