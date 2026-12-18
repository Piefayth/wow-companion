use super::*;
use pyo3::types::PyBytes;
use std::{process::Output, sync::Barrier, thread};

#[test]
fn publication() -> PyResult<()> {
    tools(|py| {
        let temp = tempfile::tempdir()?;
        let file = temp.path().join("pack");
        let producer = py.import("guard")?.getattr("produce")?;
        let manager = producer.call1((&file,))?;
        manager
            .call_method0("__enter__")?
            .call_method1("write", (PyBytes::new(py, b"partial"),))?;
        let interrupt = py.import("builtins")?.getattr("InterruptedError")?;
        assert!(
            !manager
                .call_method1("__exit__", (&interrupt, interrupt.call0()?, py.None()))?
                .is_truthy()?
        );
        assert!(!file.exists());
        let barrier = Barrier::new(2);
        let build = |value: u8| -> PyResult<bool> {
            barrier.wait();
            Python::with_gil(|py| {
                let ctx = py.import("guard")?.call_method1("produce", (&file,))?;
                let stage = ctx.call_method0("__enter__")?;
                if !stage.is_none() {
                    stage.call_method1("write", (PyBytes::new(py, &[value]),))?;
                }
                ctx.call_method1("__exit__", (py.None(), py.None(), py.None()))?;
                Ok(!stage.is_none())
            })
        };
        let (a, b) = py.allow_threads(|| {
            thread::scope(|s| {
                let t = s.spawn(|| build(b'a'));
                let b = build(b'b');
                (t.join().unwrap(), b)
            })
        });
        let a = a?;
        assert_ne!(a, b?);
        assert_eq!(fs::read(file)?, if a { b"a" } else { b"b" });
        Ok(())
    })
}

// Process inputs from the original containment test. The child must import
// guard itself so that its own job, priority and memory errors are observable.
const GROW: &str = r#"
import sys
sys.path.insert(0, %r)
import guard
guard.contain(process_gb=0.25)
held = []
for _ in range(64):
    held.append(bytearray(8 * 2 ** 20))  # 512 MB in all, touched
print("ALLOCATED")
"#;
const CHILD: &str = r#"
import subprocess, sys
sys.path.insert(0, %r)
import guard
guard.contain(process_gb=0.25)
grow = "held = [bytearray(8 * 2 ** 20) for _ in range(64)]\nprint('ALLOCATED')"
sys.exit(subprocess.call([sys.executable, "-I", "-c", grow]))
"#;
const PRIORITY: &str = r#"
import ctypes, subprocess, sys
sys.path.insert(0, %r)
import guard
k = ctypes.windll.kernel32
k.GetCurrentProcess.restype = ctypes.c_void_p
k.GetPriorityClass.argtypes = [ctypes.c_void_p]
mine = k.GetPriorityClass(k.GetCurrentProcess())
child = subprocess.run([sys.executable, "-I", "-c", "import ctypes; k = ctypes.windll.kernel32; k.GetCurrentProcess.restype = ctypes.c_void_p; k.GetPriorityClass.argtypes = [ctypes.c_void_p]; print(k.GetPriorityClass(k.GetCurrentProcess()))"], capture_output=True, text=True).stdout.strip()
print(mine, child)
"#;
const FIRST: &str = r#"import os
if os.name == 'nt':
    import ctypes
    k = ctypes.windll.kernel32
    k.GetPriorityClass.argtypes = [ctypes.c_void_p]
    assert k.GetPriorityClass(ctypes.c_void_p(-1)) == 0x4000
    from guard import _jobs, PROCESS_GB
    k, limits = _jobs()
    job = limits()
    assert k.QueryInformationJobObject(None, 9, ctypes.byref(job), ctypes.sizeof(job), None)
    assert job.ProcessMemoryLimit == PROCESS_GB * 2**30
    ids = (ctypes.c_size_t * 12)()
    assert k.QueryInformationJobObject(None, 3, ids, ctypes.sizeof(ids), None)
    assert os.getppid() in ids and os.getpid() in ids
    assert PARENT_ID not in ids
else:
    import resource
    assert resource.getrlimit(resource.RLIMIT_AS)[0] <= 4 * 2**30
print('contained first import')
"#;
#[test]
fn limits() -> PyResult<()> {
    let temp = tempfile::tempdir()?;
    let version = Python::with_gil(|py| -> PyResult<String> {
        let v = py.import("sys")?.getattr("version_info")?;
        Ok(format!("{}.{}", v.get_item(0)?, v.get_item(1)?))
    })?;
    let package = temp.path().join("wow-companion/python").join(version);
    write(
        &package.join("first_import.py"),
        FIRST.replace("PARENT_ID", &std::process::id().to_string()),
    );
    let script = temp.path().join("tool.py");
    write(&script, "import first_import\n");
    let out = interpreter()
        .env("LOCALAPPDATA", temp.path())
        .arg(root().join("tools/guard.py"))
        .arg(script)
        .output()?;
    assert!(out.status.success(), "{out:?}");
    assert_eq!(String::from_utf8_lossy(&out.stdout).trim(), "contained first import");
    let probe = |src: &str| {
        interpreter()
            .arg("-c")
            .arg(src.replace("%r", &format!("{:?}", root().join("tools"))))
            .output()
            .unwrap()
    };
    for (src, expected) in [(GROW, "memory limit"), (CHILD, "MemoryError")] {
        let r = probe(src);
        assert!(
            !r.status.success()
                && !String::from_utf8_lossy(&r.stdout).contains("ALLOCATED")
                && String::from_utf8_lossy(&r.stderr).contains(expected),
            "{r:?}"
        );
    }
    let priority = probe(PRIORITY);
    assert_eq!(
        String::from_utf8_lossy(&priority.stdout)
            .split_whitespace()
            .collect::<Vec<_>>(),
        ["16384", "16384"],
        "{priority:?}"
    );
    Ok(())
}

#[test]
fn permissions() {
    let temp = tempfile::tempdir().unwrap();
    let settings = temp.path().join("wow-companion/settings.toml");
    write(
        &settings,
        r#"schema_version = "1"
conversations = "main l1 -quick c2"
dev_load_l1 = "on"
dev_load_quick = "on"
"#,
    );
    let outside = temp.path().join("scratch.py");
    write(&outside, "print('OUTSIDE_RAN')\n");
    let outside = [outside.to_str().unwrap()];
    let run = |slot: Option<&str>, args: &[&str], tool: bool| {
        let mut cmd = interpreter();
        cmd.env("LOCALAPPDATA", temp.path())
            .env_remove("WOW_COMPANION_TOOL")
            .env("WOW_COMPANION_EXE", root().join("target/debug/wow-companion.exe"));
        if let Some(s) = slot {
            cmd.env("WOW_COMPANION_SLOT", s);
        }
        if tool {
            cmd.env("WOW_COMPANION_TOOL", "test");
        }
        cmd.current_dir(root())
            .arg("tools/guard.py")
            .args(args)
            .output()
            .unwrap()
    };
    let denied = |out: Output| {
        assert!(
            !out.status.success()
                && String::from_utf8_lossy(&out.stderr).contains("refused")
                && !String::from_utf8_lossy(&out.stdout).contains("OUTSIDE_RAN"),
            "{out:?}"
        )
    };
    let allowed = |out: Output| {
        assert!(out.status.success(), "{out:?}");
        assert_eq!(String::from_utf8_lossy(&out.stdout).trim(), "OUTSIDE_RAN");
    };
    for args in [
        &["-c", "print('NO')"][..],
        &["-m", "timeit", "-n", "1", "pass"],
        &outside,
        &["tools/../README.md"],
    ] {
        denied(run(Some("c2"), args, false));
    }
    denied(run(Some(""), &["-c", "print('NO')"], false));
    denied(run(Some("quick"), &outside, false));
    assert!(run(Some("c2"), &["tools/game.py", "packages"], false).status.success());
    allowed(run(Some("l1"), &outside, false));
    assert!(
        run(Some("l1"), &["-m", "timeit", "-n", "1", "-r", "1", "pass"], false)
            .status
            .success()
    );
    denied(run(Some("l1"), &outside, true));
    write(&settings, "schema_version = \"1\"\ndev_load_main = \"on\" junk\n");
    denied(run(Some(""), &outside, false));
    allowed(run(None, &outside, false));
}
