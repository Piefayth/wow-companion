use std::{fs, path::Path, process::Command};

#[test]
fn edits_and_dependency_ratchet() {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("target/cli-{}", std::process::id()));
    fs::create_dir(&root).unwrap();
    for dir in ["addon/A", "addon/B", "tools", "crates"] {
        fs::create_dir_all(root.join(dir)).unwrap();
    }
    let run = |args: &[&str], success| {
        let out = Command::new(env!("CARGO_BIN_EXE_wc-dev"))
            .current_dir(&root)
            .args(args)
            .output()
            .unwrap();
        assert_eq!(out.status.success(), success, "{out:?}");
        String::from_utf8(out.stdout).unwrap()
    };
    let write = |path: &str, text: &str| fs::write(root.join(path), text).unwrap();
    write("addon/A/A.toc", "Defs.lua");
    write("addon/A/Defs.lua", "Shared = {}");
    write("addon/B/B.toc", "Read.lua");
    let file = "addon/B/Read.lua";
    write(file, "local x=Shared");
    assert!(run(&["luacheck"], true).contains("2 file(s)"));
    let edit = |path: &str, text: &str| {
        let meta = root.join(path).metadata().unwrap();
        assert_eq!(meta.len(), text.len() as u64);
        write(path, text);
        fs::File::options()
            .write(true)
            .open(root.join(path))
            .unwrap()
            .set_modified(meta.modified().unwrap())
            .unwrap();
    };
    edit(file, "local  =Shared");
    assert!(run(&["luacheck"], false).contains("1 problem(s)"));
    edit(file, "local x=Shared");
    assert!(run(&["check-deps"], false).contains("NEW   undeclared B -> A (Shared)"));
    write("tools/deps_known.txt", "undeclared B -> A (Shared) # known");
    assert!(run(&["check-deps"], true).contains("0 new"));
    write("addon/B/B.toc", "## Dependencies: A\nRead.lua");
    assert!(run(&["check-deps"], false).contains("GONE  undeclared B -> A (Shared)"));

    write("tools/harness_one.py", "FILE='Read.lua'");
    write("tools/harness_two.py", "");
    write("tools/ordinary.py", "FILE='Read.lua'");
    write("tools/test_other.py", "import ordinary");
    write("tools/test_b.py", "import harness_one");
    let tests = || serde_json::from_str::<serde_json::Value>(&run(&["impact", "--json", file], true)).unwrap();
    assert_eq!(tests()["tests_direct"], serde_json::json!(["tools/test_b.py"]));
    edit("tools/test_b.py", "import harness_two");
    assert_eq!(tests()["tests"], serde_json::json!([]));
    fs::remove_dir_all(root).unwrap();
}
