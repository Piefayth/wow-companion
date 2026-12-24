#[macro_use]
extern crate wc_tickets;

mod common;
#[path = "../../../.orch/src/steps.rs"]
mod steps;
use std::{fs, path::Path, process::Command};

#[test]
fn base_must_repeat_every_named_and_unnamed_failure() {
    use serde_json::json;
    let report = json!({"failed":{"workspace":["a", "b"]}, "checks":{
        "cli":["cli"], "build":["dev_unit","shipping"], "wc-dev lint":[]
    }});
    for missing in [None, Some("a"), Some("b"), Some("cli"), Some("build"), Some("lint")] {
        let mut tried = Vec::new();
        let broken = steps::compare(&report, |args| {
            let (name, result) = match args {
                ["verify", "--suite", "workspace", "--", test, "--exact"] =>
                    (*test, json!({"failed":{"workspace":[test]}})),
                ["verify", "--strict", "--suite", "cli"] => ("cli", json!({"checks":{"cli":["cli"]}})),
                ["verify", "--strict", "--suite", "dev_unit", "--suite", "shipping"] =>
                    ("build", json!({"checks":{"build":["dev_unit","shipping"]}})),
                ["lint"] => ("lint", json!(null)),
                _ => panic!("{args:?}"),
            };
            tried.push(name.to_owned());
            (Some(name) != missing).then_some(result)
        });
        assert_eq!(broken, missing.is_none());
        tried.sort();
        assert_eq!(tried, ["a", "b", "build", "cli", "lint"]);
    }
    let other = json!({"failed":{"workspace":["different"]}, "checks":{"other":["other"]}});
    assert!(!steps::compare(&report, |_| Some(other.clone())));
    assert!(!steps::compare(&json!({"failed":{}, "checks":{}}), |_| unreachable!()));
}

/// One test that base refuses the simulator pack too, or passes, speaks for all that were refused it.
#[test]
fn tests_refused_for_one_reason_ask_base_once() {
    use serde_json::json;
    enum Base { Passes, Refuses, Fails, Lacks }
    use Base::*;
    let refused = json!({"agent": ["new", "old", "other"], "lua": ["more"]});
    let compare = |failed: &serde_json::Value, base: fn(&str) -> Base| {
        let mut tried = Vec::new();
        let report = json!({"failed": failed, "refused": {"old game data": refused}, "checks": {}});
        let broken = steps::compare(&report, |args| {
            let ["verify", "--suite", suite, "--", test, "--exact"] = args else { panic!("{args:?}") };
            tried.push(test.to_string());
            let tests = json!({*suite: [test]});
            match base(test) {
                Passes => None,
                Refuses => Some(json!({"failed": tests, "refused": {"older game data": tests}})),
                Fails => Some(json!({"failed": tests, "refused": {}})),
                Lacks => Some(json!({"failed": {}, "refused": {}})),
            }
        });
        (broken, tried.join(" "))
    };
    assert_eq!(compare(&refused, |test| if test == "new" { Lacks } else { Refuses }), (true, "new old".into()));
    assert_eq!(compare(&refused, |_| Passes), (false, "new".into()));
    assert_eq!(compare(&refused, |_| Lacks), (false, "new old other more".into()));
    // Failing on base for another reason hides no pack that the change broke.
    assert_eq!(compare(&refused, |test| if test == "new" { Fails } else { Passes }), (false, "new old".into()));
    assert_eq!(compare(&refused, |_| Fails), (true, "new old other more".into()));
    // A failure with a cause of its own is still compared by itself.
    let failed = json!({"agent": ["new", "old", "other"], "lua": ["more", "own"]});
    assert_eq!(compare(&failed, |test| if test == "own" { Passes } else { Refuses }), (false, "new own".into()));
    assert_eq!(compare(&failed, |test| if test == "own" { Fails } else { Refuses }), (true, "new own".into()));
}

#[test]
fn base_probe_restores_the_supplied_commit_even_on_failure() -> anyhow::Result<()> {
    let tmp = tempfile::tempdir()?;
    let dir = tmp.path();
    let git = |args: &[&str]| assert!(steps::run(Command::new("git").current_dir(dir)
        .args(["-c", "user.email=test@example.org", "-c", "user.name=test"]).args(args)));
    git(&["init", "-q"]);
    let file = dir.join("file");
    fs::write(&file, "base")?;
    git(&["add", "file"]);
    git(&["commit", "-qm", "base"]);
    fs::write(&file, "head")?;
    git(&["commit", "-qam", "head"]);
    let head = steps::commit(dir, "HEAD");
    let base = steps::commit(dir, "HEAD^");
    for broken in [true, false] {
        fs::write(&file, "head check")?;
        assert_eq!(steps::on_base(dir, &head, &base, || {
            assert_eq!(steps::commit(dir, "HEAD"), base);
            assert_eq!(fs::read_to_string(&file).unwrap(), "base");
            fs::write(&file, "base check").unwrap();
            broken
        }), broken);
        assert_eq!(steps::commit(dir, "HEAD"), head);
        assert_eq!(fs::read_to_string(&file)?, "head");
    }
    let failed = std::panic::catch_unwind(|| steps::on_base(dir, &head, &base, || panic!("probe failed")));
    assert!(failed.is_err());
    assert_eq!(steps::commit(dir, "HEAD"), head);
    Ok(())
}

#[test]
fn a_passing_check_publishes_its_inventory_where_verify_reads_it() -> anyhow::Result<()> {
    const NAME: &str = "a_passing_check_publishes_its_inventory_where_verify_reads_it";
    const CHECKOUT: &str = "WC_TEST_DISPOSABLE_CHECKOUT";
    let Some(dir) = std::env::var_os(CHECKOUT).map(std::path::PathBuf::from) else {
        let tmp = tempfile::tempdir()?;
        let (checkout, player) = (tmp.path().join("checkout"), tmp.path().join("player"));
        for dir in [&checkout, &player] {
            assert!(steps::run(Command::new("git").args(["init", "-q"]).arg(dir)));
        }
        fs::write(checkout.join("file"), "head")?;
        for args in [&["add", "file"][..], &["commit", "-qm", "head"]] {
            assert!(steps::run(Command::new("git").current_dir(&checkout)
                .args(["-c", "user.email=test@example.org", "-c", "user.name=test"]).args(args)));
        }
        let tree = steps::commit(&checkout, "HEAD^{tree}");
        // The player's checkout holds the inventories; without a valid one they stay in the checkout.
        for (named, holder) in [(&player, &player), (&tmp.path().join("missing"), &checkout)] {
            fs::write(checkout.join("file"), "head")?;
            let out = Command::new(std::env::current_exe()?).args(["--exact", NAME, "--nocapture"])
                .env(CHECKOUT, &checkout).env(steps::inventories::PLAYER, named).output()?;
            assert!(out.status.success(), "{out:?}");
            let trees = holder.join("target/verify/trees");
            assert_eq!(fs::read_to_string(trees.join(&tree))?, "passed");
            assert_eq!(fs::read_dir(trees)?.count(), 1);
        }
        return Ok(());
    };
    let trees = steps::inventories::directory(&dir);
    fs::create_dir_all(&trees)?;
    let receipt = trees.join("receipt");
    let head = steps::commit(&dir, "HEAD");
    let publish = |head: &str| steps::publish(&dir, head, &receipt, &trees);
    publish(&head);
    assert_eq!(fs::read_dir(&trees)?.count(), 0);
    fs::write(&receipt, "another commit")?;
    publish("another commit");
    assert_eq!(fs::read_dir(&trees)?.count(), 0);
    fs::write(&receipt, "passed")?;
    publish(&head);
    fs::write(dir.join("file"), "edited by a check")?;
    fs::write(&receipt, "dirty")?;
    publish(&head);
    Ok(())
}

/// A player's checkout whose companion was built from two crates and a file of the driver's.
fn built_checkout() -> tempfile::TempDir {
    let temp = tempfile::tempdir().unwrap();
    let player = temp.path().join("player checkout");
    for (file, text) in [
        ("Cargo.toml", "[dependencies]\nserde = \"1\"\n[target.'cfg(windows)'.dependencies]\npad = { path = \"crates/pad\" }\n[dev-dependencies]\nprobe = { path = \"crates/probe\" }\n"),
        ("crates/pad/Cargo.toml", "[dependencies.inner]\npath = \"../inner\"\n"),
        ("crates/inner/Cargo.toml", ""),
    ] {
        fs::create_dir_all(player.join(file).parent().unwrap()).unwrap();
        fs::write(player.join(file), text).unwrap();
    }
    let built = player.join("target/companion");
    fs::create_dir_all(&built).unwrap();
    let escaped = |file: &str| player.join(file).display().to_string().replace(' ', "\\ ");
    let inputs = ["src/main.rs", "src/mcp/bags.lua", r"crates\pad\src\lib.rs", "crates/inner/src/../../../.orch/shared/config.rs"];
    fs::write(built.join("wow-companion.d"),
        format!("{}: {}\n", escaped("target/companion/wow-companion.exe"), inputs.map(escaped).join(" "))).unwrap();
    temp
}

const INSTALLED: [&str; 11] = ["addon/A/file.lua", "src/main.rs", "src/mcp/bags.lua", "crates/pad/src/lib.rs",
    ".orch/shared/config.rs", "Cargo.toml", "Cargo.lock", "rust-toolchain.toml", "crates/pad/Cargo.toml",
    "crates/inner/Cargo.toml", "crates/inner/build.rs"];
const NOT_INSTALLED: [&str; 9] = ["docs/a.md", "addons/a", "docs/addon/b", "docs/src/main.rs", "tests/a.rs",
    ".orch/Cargo.toml", "crates/pad/Cargo.lock", "crates/probe/Cargo.toml", "crates/setup/src/main.rs"];

#[test]
fn landed_steps_install_what_the_addons_or_companion_are_built_from() {
    use serde_json::json;
    let temp = built_checkout();
    let player = temp.path().join("player checkout");
    let plan = |changed: &[&str], player| steps::plan(&json!({"request": "landed", "changed": changed}), player);
    let checkout = json!({"name": "checkout", "needs": ["windows"]});
    let addons = json!({"name": "addons", "needs": ["windows"]});
    assert_eq!(plan(&[], Some(&player)), json!({"steps": [checkout]}));
    assert_eq!(plan(&NOT_INSTALLED, Some(&player)), json!({"steps": [checkout]}));
    for path in INSTALLED {
        assert_eq!(plan(&["docs/a.md", path], Some(&player)), json!({"steps": [checkout, addons]}), "{path}");
    }
    // With no build to compare with, the install makes one.
    assert_eq!(plan(&["docs/a.md"], Some(temp.path())), json!({"steps": [checkout, addons]}));
}

#[test]
fn addon_deployment_always_updates_the_checkout_and_selects_installs() {
    use serde_json::json;
    let driver = std::env::current_exe().unwrap();
    let temp = built_checkout();
    let player = temp.path().join("player checkout");
    let plan = |question| steps::plan(&question, Some(&player));
    assert_eq!(plan(json!({"request":"deployments"})),
        json!({"deployments":[{"name":"addon","needs":["windows"],"deployable":true}]}));
    assert_eq!(plan(json!({"request":"status","name":"addon"})),
        json!({"command":[driver, "status"]}));
    let deploy = |changed: &[&str]| plan(json!({"request":"deploy","name":"addon","changed":changed}));
    assert_eq!(deploy(&[]), json!({"command":[driver, "deploy"]}));
    assert_eq!(deploy(&NOT_INSTALLED), json!({"command":[driver, "check", "checkout"]}));
    for path in INSTALLED {
        assert_eq!(deploy(&["docs/a.md", path]), json!({"command":[driver, "deploy"]}), "{path}");
    }
}

#[test]
fn landed_checkout_fast_forwards_and_rebuilds_only_when_safe() -> anyhow::Result<()> {
    let temp = tempfile::tempdir()?;
    let landed = temp.path().join("landed");
    let player = temp.path().join("player checkout");
    let git = |dir: &Path, args: &[&str]| {
        let out = Command::new("git").current_dir(dir)
            .args(["-c", "user.email=test@example.org", "-c", "user.name=test", "-c", "core.autocrlf=false"])
            .args(args).output().unwrap();
        assert!(out.status.success(), "{args:?}: {out:?}");
        String::from_utf8(out.stdout).unwrap().trim_end().to_owned()
    };
    let head = |dir: &Path| git(dir, &["rev-parse", "HEAD"]);
    fs::create_dir_all(landed.join("crates/wc-dev"))?;
    git(&landed, &["init", "-q", "-b", wc_landing::SHARED_BASE]);
    // The scratch project's bootstrap records which tree it built. Run the actual landed wc-dev.
    fs::write(landed.join("crates/wc-dev/bootstrap.ps1"), "git rev-parse HEAD | Add-Content -Encoding ascii builds\n")?;
    fs::write(landed.join("file"), "before")?;
    git(&landed, &["add", "."]);
    git(&landed, &["commit", "-qm", "base"]);
    git(temp.path(), &["clone", "-q", "landed", "player checkout"]);
    git(temp.path(), &["clone", "-q", "landed", "diverged"]);
    let diverged = temp.path().join("diverged");
    git(&diverged, &["commit", "--allow-empty", "-qm", "own commit"]);
    fs::write(landed.join("file"), "after")?;
    git(&landed, &["commit", "-qam", "landed"]);
    let bin = landed.join("crates/wc-dev/target/bin");
    fs::create_dir_all(&bin)?;
    fs::copy(env!("CARGO_BIN_EXE_wc-dev"), bin.join("wc-dev.exe"))?;

    let hook = ".git/hooks/reference-transaction";
    let old = "#!/bin/sh\nexit 1\n";
    fs::write(player.join("file"), "my edit")?;
    for dir in [&player, &diverged] {
        fs::write(dir.join(hook), old)?;
        let before = head(dir);
        let index = git(dir, &["write-tree"]);
        let objects = git(dir, &["count-objects", "-v"]);
        let file = fs::read(dir.join("file"))?;
        assert!(!steps::checkout(&landed, dir));
        assert_eq!(head(dir), before);
        assert_eq!(git(dir, &["write-tree"]), index);
        assert_eq!(git(dir, &["count-objects", "-v"]), objects);
        assert_eq!(fs::read(dir.join("file"))?, file);
        assert_eq!(fs::read_to_string(dir.join(hook))?, old);
        assert!(!dir.join("builds").exists());
    }

    git(&player, &["restore", "file"]);
    // Change only the timestamp, leaving Git's cached stat data stale.
    {
        let file = fs::File::options().write(true).open(player.join("file"))?;
        file.set_modified(file.metadata()?.modified()? - std::time::Duration::from_secs(1))?;
    }
    let target = head(&landed);
    for count in 1..=2 {
        assert!(steps::checkout(&landed, &player));
        assert_eq!(head(&player), target);
        assert_eq!(fs::read_to_string(player.join("file"))?, "after");
        assert!(fs::read_to_string(player.join(hook))?.ends_with(&wc_landing::hook()));
        assert_eq!(fs::read_to_string(player.join("builds"))?.lines().collect::<Vec<_>>(), vec![&target; count]);
    }
    Ok(())
}

#[test]
fn refuses_to_run_under_a_companion_tool() {
    let out = Command::new(env!("CARGO_BIN_EXE_wc-dev"))
        .env("WOW_COMPANION_TOOL", "triage.py")
        .arg("--help")
        .output()
        .unwrap();
    assert!(!out.status.success(), "{out:?}");
    let error = String::from_utf8_lossy(&out.stderr);
    assert!(error.contains("tools/triage.py was run by our Rust and cannot run wc-dev"), "{out:?}");
}

#[test]
fn edits_and_dependency_ratchet() {
    let root =
        Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("target/cli-{}", std::process::id()));
    fs::create_dir(&root).unwrap();
    for dir in ["addon/A", "addon/B", "tools", "crates"] {
        fs::create_dir_all(root.join(dir)).unwrap();
    }
    let run = |args: &[&str], success| {
        // Its own data home: luacheck also reads the player's modules, never this machine's.
        let out = Command::new(env!("CARGO_BIN_EXE_wc-dev"))
            .current_dir(&root)
            .env("WOW_COMPANION_DATA", root.join("data"))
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
    write("tools/deps_known.txt", "");
    write("addon/A/A.toc", "Defs.lua\nSecond.lua");
    write(
        "addon/A/Defs.lua",
        "-- Generated by a tool\nShared = {}\nfunction Shared.set() Shared.value = 1 end",
    );
    write("addon/A/Second.lua", "local s=Shared; return s.value");
    let fact = "xf-read A Shared.value Second.lua";
    assert!(run(&["check-deps"], false).contains(&format!("NEW   {fact}")));
    write("tools/seams_known.txt", fact);
    assert!(run(&["check-deps"], true).contains("seams: 1 known"));
    let score =
        serde_json::from_str::<serde_json::Value>(&run(&["seams", "--summary", "--json"], true))
            .unwrap();
    assert_eq!(score["A"]["xf_read"], 1);
    edit("addon/A/Second.lua", "local s=Shared; return s.other");
    assert!(run(&["check-deps"], false).contains(&format!("GONE  {fact}")));
    write("tools/seams_known.txt", "");

    let impact =
        serde_json::from_str::<serde_json::Value>(&run(&["impact", "--json", file], true)).unwrap();
    assert!(
        impact["tests"]
            .as_array()
            .unwrap()
            .iter()
            .all(|id| id.as_str().unwrap().starts_with("cargo test "))
    );

    fs::create_dir(root.join("addon/Harvest_Checklist")).unwrap();
    write(
        "addon/Harvest_Checklist/Harvest_Checklist.toc",
        "BookPlaces.lua\nBookStore.lua\nEncounters.lua",
    );
    write(
        "addon/Harvest_Checklist/BookPlaces.lua",
        "HarvestChecklist.BookPlaces = {}",
    );
    write(
        "addon/Harvest_Checklist/BookStore.lua",
        "local C=HarvestChecklist; return C.BookPlaces",
    );
    write(
        "addon/Harvest_Checklist/Encounters.lua",
        "HarvestChecklist.BookPlaces = nil",
    );
    let reports =
        serde_json::from_str::<serde_json::Value>(&run(&["seams", "--json"], true)).unwrap();
    assert_eq!(reports["Harvest_Checklist"]["score"]["files"], 2);
    assert_eq!(reports["Harvest_Checklist"]["score"]["xf_write"], 0);
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn native_tree_limits_accounting_and_exit_code() {
    let exe = std::env::current_exe().unwrap();
    let spawn = |cmd: &mut Command, role: &str| {
        cmd.args([
            "--exact",
            "native_tree_limits_accounting_and_exit_code",
            "--nocapture",
        ])
        .env("WC_MEMORY_PROBE", role)
        .output()
        .unwrap()
    };
    if let Ok(role) = std::env::var("WC_MEMORY_PROBE") {
        unsafe extern "system" {
            fn GetPriorityClass(handle: isize) -> u32;
        }
        assert_eq!(unsafe { GetPriorityClass(-1) }, 0x4000);
        assert!(Vec::<u8>::new().try_reserve_exact(256 << 20).is_err());
        if role == "parent" {
            let child = spawn(&mut Command::new(exe), "child");
            assert!(child.status.success(), "{child:?}");
            println!("contained");
            std::process::exit(7)
        }
        // Use CPU for longer than Windows' accounting tick (~16 ms), so the job's CPU time is
        // never recorded as zero for a process that did run.
        let start = std::time::Instant::now();
        let mut spin = 0u64;
        while start.elapsed() < std::time::Duration::from_millis(60) {
            spin = std::hint::black_box(spin.wrapping_add(1));
        }
        return;
    }
    let t = tickets("limits", 1);
    let output = spawn(
        t.cmd()
            .args(["queue", "--mem-gb", "0.125", "--total-gb", "0.25", "--"])
            .arg(exe),
        "parent",
    );
    assert_eq!(output.status.code(), Some(7), "{output:?}");
    assert!(
        String::from_utf8(output.stdout)
            .unwrap()
            .contains("contained")
    );
    let stats: serde_json::Value = serde_json::from_slice(&output.stderr).unwrap();
    assert_eq!(stats["exit_code"], 7);
    assert_eq!(stats["processes"], 2);
    assert!(stats["wall_ms"].as_f64().unwrap() > 0.);
    assert!(stats["cpu_ms"].as_f64().unwrap() > 0.);
    assert!((0.0..128.0).contains(&stats["peak_mb"].as_f64().unwrap()));
}


#[test]
fn repository_impact() {
    use serde_json::{Value, json};
    let repo = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let impact = |root: &Path, paths: &[&str]| -> Value {
        let output = Command::new(env!("CARGO_BIN_EXE_wc-dev"))
            .current_dir(root)
            .env_remove("GITHUB_BASE_REF")
            .env_remove(steps::inventories::PLAYER)
            .args(["impact", "--json"])
            .args(paths)
            .output()
            .unwrap();
        assert!(output.status.success(), "{output:?}");
        serde_json::from_slice(&output.stdout).unwrap()
    };
    let analyze = |paths: &[&str]| impact(&repo, paths);
    let has = |values: &Value, name: &str| values.as_array().unwrap().contains(&json!(name));
    for (paths, file) in [
        (&[".mcp.json", "./.mcp.json"][..], ".mcp.json"),
        (&[r".\.codex\config.toml"], ".codex/config.toml"),
        (
            &[".agents/plugins/wc/mcp_config.json"],
            ".agents/plugins/wc/mcp_config.json",
        ),
    ] {
        let config = analyze(paths);
        assert_eq!(config["files"], json!([file]));
        assert!(has(&config["cargo_filters"], "mcp::"));
    }
    let arrow = analyze(&["addon/WowCompanion_Nav/Arrow.lua"]);
    assert!(has(&arrow["addons"], "WowCompanion_Nav"));
    assert!(has(&arrow["addon_dependents"], "WowCompanion_Errands"));
    assert!(
        arrow["capability_consumers"]
            .get("WowCompanion_Nav:nav")
            .is_some()
    );
    assert_eq!(
        arrow["linters"],
        json!(["wc-dev lint"])
    );
    let pins = analyze(&["addon/WowCompanion_Pins/Route.lua"]);
    let sim_prefix =
        "cargo test --manifest-path crates/wowsim-core/Cargo.toml --release --locked --quiet";
    let has_sim = |v: &Value, suffix: &str| has(&v["tests"], &format!("{sim_prefix} {suffix}"));
    assert!(has_sim(&pins, "--test addons"));
    let engine = analyze(&["crates/wowsim-core/src/addons.lua"]);
    for target in ["--lib", "--test engine", "--test lua"] {
        assert!(has_sim(&engine, target));
    }
    let sandbox = analyze(&["crates/wowsim-core/tests/agent/sandbox.lua"]);
    assert!(has_sim(&sandbox, "--test agent"));
    assert!(has(&sandbox["tests"], "cargo test --workspace --locked --quiet"));
    assert!(has(&sandbox["cargo_filters"], "mcp::"));
    assert!(has_sim(&analyze(&["tools/panel_contract.txt"]), "--test agent"));
    let bags = analyze(&[
        "addon/WowCompanion_Bags/BagsEvaluate.lua",
        "addon/WowCompanion_Errands/WowCompanion_Errands.toc",
    ]);
    assert!(has(
        &bags["capability_consumers"]["WowCompanion_Bags:bagsEval"],
        "WowCompanion_Market"
    ));
    assert!(has_sim(&bags, "--test market"));
    assert!(has(
        &analyze(&["addon/WowCompanion_Errands/ErrandsRoute.lua"])["addons"],
        "WowCompanion_Errands"
    ));
    let backups = analyze(&["src/backups.rs"]);
    assert!(has(&backups["rust_modules"], "backups"));
    assert!(has(&backups["cargo_filters"], "backups::"));
    assert!(has(&backups["linters"], "wc-dev lint"));
    for impact in [backups, analyze(&["crates/settings/src/lib.rs"])] {
        assert!(has(
            &impact["tests"],
            "cargo test --workspace --locked --quiet"
        ));
        assert!(
            impact["tests"]
                .as_array()
                .unwrap()
                .iter()
                .any(|s| s.as_str().unwrap().contains("tests::stream::"))
        );
    }

    let art = analyze(&["addon/WowCompanion/Art/Slate-6.tga"]);
    assert!(has_sim(
        &art,
        "--bin wowsim -- --skip latency:: --skip tests::stream:: --skip tests::thirdparty::"
    ));
    assert!(has_sim(&art, "--bin wowsim -- tests::stream::"));

    // A crate the companion compiles is the companion's, by its manifest alone.
    let catalog = analyze(&["crates/agent-catalog/src/lib.rs"]);
    assert!(has(&catalog["tests"], "cargo test --workspace --locked --quiet"));
    assert!(has(&catalog["tests"], "cargo test --manifest-path crates/wc-dev/Cargo.toml --release --locked --quiet --test shipping"));

    // A fresh clone has no orch inventory unless the player's checkout is named.
    let cold = tempfile::tempdir().unwrap();
    assert!(Command::new("git").args(["clone", "--quiet", "--shared", "--no-checkout"])
        .arg(&repo).arg(cold.path()).status().unwrap().success());
    for dir in ["addon", "crates", "tools"] {
        fs::create_dir(cold.path().join(dir)).unwrap();
    }
    let all = Command::new(env!("CARGO_BIN_EXE_wc-dev")).current_dir(&repo)
        .args(["verify", "all", "--plan"]).output().unwrap();
    assert!(all.status.success(), "{all:?}");
    let plan = String::from_utf8(all.stdout).unwrap();
    let sim: Vec<_> = plan.lines().map(str::trim)
        .filter(|line| line.starts_with(sim_prefix) && !line.contains("--no-run")).collect();
    assert_eq!(sim.len(), 12);
    let claude_doc = impact(cold.path(), &["CLAUDE.md"]);
    assert_eq!(claude_doc["tests"], json!(sim));
    assert_eq!(claude_doc["linters"], json!(["wc-dev lint"]));
}

/// wc-dev on tickets of its own, in a folder of this test's.
struct Tickets {
    dir: std::path::PathBuf,
}

const PATIENCE: std::time::Duration = std::time::Duration::from_secs(60);

fn tickets(test: &str, budget: u32) -> Tickets {
    let dir = std::env::temp_dir().join(format!("wc-dev-test-{test}-{}", std::process::id()));
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).unwrap();
    let t = Tickets { dir };
    t.set_budget(budget);
    t
}

impl Tickets {
    /// wc-dev as the outermost build, whatever build runs these tests.
    fn cmd(&self) -> Command {
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_wc-dev"));
        for key in wc_tickets::ENV_VARS.iter().chain(&["RUSTC_WRAPPER"]) {
            cmd.env_remove(key);
        }
        cmd.env(wc_tickets::DIR_ENV, &self.dir);
        cmd
    }

    /// Both budgets, so the test is the same whether or not WoW happens to be running.
    fn set_budget(&self, n: u32) {
        fs::write(self.dir.join("budget"), format!("idle {n}\nplaying {n}\n")).unwrap();
    }

    /// Wait until the pool's status satisfies `ok`.
    fn until(&self, what: &str, ok: impl Fn(&wc_tickets::Status) -> bool) {
        let deadline = std::time::Instant::now() + PATIENCE;
        loop {
            let now = wc_tickets::Pool::new(&self.dir).status();
            if now.as_ref().is_ok_and(&ok) {
                return;
            }
            assert!(std::time::Instant::now() < deadline, "waited too long for: {what} (last: {now:?})");
            std::thread::sleep(std::time::Duration::from_millis(20));
        }
    }
}

/// A Python job that prints `enter`, waits for a line on stdin, then prints `leave`.
fn holder(t: &Tickets) -> (std::process::Child, std::io::BufReader<std::process::ChildStdout>) {
    use std::process::Stdio;
    let hold = "import sys; print('enter', flush=True); sys.stdin.readline(); print('leave', flush=True)";
    let mut child = t
        .cmd()
        .args(["queue", "--", "python", "-I", "-c", hold])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let reader = std::io::BufReader::new(child.stdout.take().unwrap());
    (child, reader)
}

fn line(reader: &mut impl std::io::BufRead) -> String {
    let mut l = String::new();
    reader.read_line(&mut l).unwrap();
    l.trim().to_string()
}

fn release(child: std::process::Child) {
    use std::io::Write;
    let mut child = child;
    writeln!(child.stdin.take().unwrap(), "go").unwrap();
    let out = child.wait_with_output().unwrap();
    assert!(out.status.success(), "{out:?}");
    let stats: serde_json::Value = serde_json::from_slice(&out.stderr).unwrap();
    assert_eq!(stats["exit_code"], 0);
}

#[test]
fn queued_jobs_run_on_tickets_and_the_next_waits_for_one() {
    let t = tickets("queue", 2);
    let rejected = t.cmd().args(["queue", "--light", "--", "python", "-I", "-c", "pass"]).output().unwrap();
    assert!(!rejected.status.success(), "--light must be rejected: {rejected:?}");

    let mut holders: Vec<_> = (0..2).map(|_| holder(&t)).collect();
    for (_, out) in &mut holders {
        assert_eq!(line(out), "enter");
    }
    let third = t
        .cmd()
        .args(["queue", "--", "python", "-I", "-c", "print('third')"])
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::piped())
        .spawn()
        .unwrap();
    t.until("the third job waits for a ticket", |s| s.held == 2 && s.waiting == 1);
    let (first, mut first_out) = holders.pop().unwrap();
    release(first);
    assert_eq!(line(&mut first_out), "leave");
    let third = third.wait_with_output().unwrap();
    assert!(third.status.success(), "{third:?}");
    assert_eq!(String::from_utf8(third.stdout).unwrap().trim(), "third");
    for (child, _) in holders {
        release(child);
    }
    t.until("every ticket back", |s| s.held == 0 && s.waiting == 0);
}

/// Observe EOF before Child::wait closes stdin. A surviving worker would otherwise
/// either exit normally on its own or leave the test blocked reading its output.
fn worker_stdout(out: std::io::BufReader<std::process::ChildStdout>) -> impl Fn() -> Option<u8> {
    use std::io::Read;
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        for byte in out.bytes() {
            if tx.send(Some(byte.unwrap())).is_err() {
                return;
            }
        }
        let _ = tx.send(None);
    });
    move || rx.recv_timeout(PATIENCE).expect("waiting for worker stdout")
}

#[test]
fn a_killed_queued_job_returns_its_ticket() {
    let t = tickets("killed", 1);
    let (mut child, mut out) = holder(&t);
    assert_eq!(line(&mut out), "enter");
    t.until("the queue holds the ticket", |s| s.held == 1);
    let stdout = worker_stdout(out);
    child.kill().unwrap();
    assert_eq!(stdout(), None);
    assert!(!child.wait().unwrap().success());
    t.until("the killed queue returns its ticket", |s| s.held == 0);
    let next = t.cmd().args(["queue", "--", "python", "-I", "-c", "print('next')"]).output().unwrap();
    assert!(next.status.success(), "{next:?}");
    assert_eq!(String::from_utf8(next.stdout).unwrap().trim(), "next");
}

/// The queue writes its overtime diagnostic before stopping the job. Fill the pipe so
/// that write waits for the test to drain it, even if startup takes the entire second.
fn full_pipe() -> (std::io::PipeReader, std::io::PipeWriter, Vec<u8>) {
    use std::{io::Write, os::windows::io::{AsRawHandle, RawHandle}, ptr::null_mut};
    unsafe extern "system" {
        fn GetNamedPipeInfo(pipe: RawHandle, flags: *mut u32, out_size: *mut u32, in_size: *mut u32, instances: *mut u32) -> i32;
    }
    let (reader, mut writer) = std::io::pipe().unwrap();
    let mut capacity = 0;
    // SAFETY: the read end owns the inbound pipe and capacity is writable for the call.
    let ok = unsafe { GetNamedPipeInfo(reader.as_raw_handle(), null_mut(), null_mut(), &mut capacity, null_mut()) };
    assert_ne!(ok, 0, "{}", std::io::Error::last_os_error());
    let padding = vec![0; capacity as usize];
    writer.write_all(&padding).unwrap();
    (reader, writer, padding)
}

#[test]
fn queue_cwd_containment_and_timeout() {
    use std::{io::Read, process::Stdio};
    let t = tickets("cwd", 2);
    let dir_a = t.dir.join("a");
    let dir_b = t.dir.join("b");
    fs::create_dir_all(&dir_a).unwrap();
    fs::create_dir_all(&dir_b).unwrap();

    let probe = "import ctypes, os, sys; assert ctypes.windll.kernel32.GetPriorityClass(ctypes.c_void_p(-1)) == 0x4000; print(os.getcwd()); sys.exit(5)";
    let default_cwd = t.cmd().current_dir(&dir_a).args(["queue", "--", "python", "-I", "-c", probe]).output().unwrap();
    assert_eq!(default_cwd.status.code(), Some(5), "{default_cwd:?}");
    assert_eq!(
        fs::canonicalize(String::from_utf8(default_cwd.stdout).unwrap().trim()).unwrap(),
        fs::canonicalize(&dir_a).unwrap()
    );
    let stats: serde_json::Value = serde_json::from_slice(&default_cwd.stderr).unwrap();
    assert_eq!(stats["exit_code"], 5);

    let explicit_cwd = t
        .cmd()
        .current_dir(&dir_a)
        .args(["queue", "--cwd", dir_b.to_str().unwrap(), "--", "python", "-I", "-c", "import os; print(os.getcwd())"])
        .output()
        .unwrap();
    assert!(explicit_cwd.status.success(), "{explicit_cwd:?}");
    assert_eq!(
        fs::canonicalize(String::from_utf8(explicit_cwd.stdout).unwrap().trim()).unwrap(),
        fs::canonicalize(&dir_b).unwrap()
    );

    let missing = t
        .cmd()
        .args(["queue", "--cwd", t.dir.join("missing").to_str().unwrap(), "--", "python", "-I", "-c", "pass"])
        .output()
        .unwrap();
    assert!(!missing.status.success());
    assert!(String::from_utf8_lossy(&missing.stderr).contains("working directory does not exist"));

    // The outer cmd waits for the inner cmd, which prints its prompt and blocks on stdin.
    let (mut diagnostic, writer, mut padding) = full_pipe();
    let mut queue = t
        .cmd()
        .env(wc_tickets::HOLD_ENV, "1")
        .args(["queue", "--", "cmd", "/d", "/c", "cmd", "/d", "/c", "set", "/p", "wait=?"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(writer)
        .spawn()
        .unwrap();
    let stdout = worker_stdout(std::io::BufReader::new(queue.stdout.take().unwrap()));
    assert_eq!(stdout(), Some(b'?'));
    diagnostic.read_exact(&mut padding).unwrap();
    assert_eq!(stdout(), None);
    let mut stderr = String::new();
    diagnostic.read_to_string(&mut stderr).unwrap();
    assert_eq!(queue.wait().unwrap().code(), Some(wc_tickets::OVERTIME_EXIT), "{stderr}");
    assert!(stderr.contains(wc_tickets::OVERTIME), "{stderr}");
    let stats: serde_json::Value = serde_json::from_str(stderr.lines().last().unwrap()).unwrap();
    assert!(stats["exit_code"].is_null());
    assert_eq!(stats["processes"], 2);
    t.until("the stopped job's ticket back", |s| s.held == 0);
}

/// A crate of `leaves` independent library crates under one top crate, compiled through
/// `logger.cmd`, which records when each compiler starts and ends, each in a new file: Windows
/// soon gives a process id out again.
fn workspace(root: &Path, leaves: usize) {
    let names: Vec<String> = (0..leaves).map(|i| format!("leaf{i}")).collect();
    fs::create_dir_all(root.join("top/src")).unwrap();
    let list = names.iter().map(|m| format!("\"{m}\"")).collect::<Vec<_>>().join(", ");
    fs::write(root.join("Cargo.toml"), format!("[workspace]\nmembers = [\"top\", {list}]\nresolver = \"2\"\n")).unwrap();
    let deps: String = names.iter().map(|m| format!("{m} = {{ path = \"../{m}\" }}\n")).collect();
    fs::write(root.join("top/Cargo.toml"), format!("[package]\nname = \"top\"\nversion = \"0.1.0\"\nedition = \"2021\"\n[dependencies]\n{deps}")).unwrap();
    fs::write(root.join("top/src/lib.rs"), names.iter().map(|m| format!("pub use {m}::f as {m};\n")).collect::<String>()).unwrap();
    for m in &names {
        fs::create_dir_all(root.join(m).join("src")).unwrap();
        fs::write(root.join(m).join("Cargo.toml"), format!("[package]\nname = \"{m}\"\nversion = \"0.1.0\"\nedition = \"2021\"\n")).unwrap();
        // Enough generic code that each compile lasts long enough to overlap with others.
        let body: String = (0..300)
            .map(|i| format!("pub fn g{i}<T: Clone + std::fmt::Debug>(t: T) -> String {{ format!(\"{{:?}}{i}\", t.clone()) }}\n"))
            .collect();
        fs::write(root.join(m).join("src/lib.rs"), format!("{body}pub fn f() -> String {{ g0(1u8) }}\n")).unwrap();
    }
    let log = root.join("log.py");
    fs::write(
        &log,
        "import os, subprocess, sys, tempfile, time\n\
         start = time.time_ns()\n\
         code = subprocess.call(sys.argv[2:])\n\
         os.write(tempfile.mkstemp(dir=sys.argv[1])[0], f'{start} {time.time_ns()}'.encode())\n\
         sys.exit(code)\n",
    )
    .unwrap();
    fs::create_dir_all(root.join("logs")).unwrap();
    fs::write(
        root.join("logger.cmd"),
        format!("@python -I \"{}\" \"{}\" %*\r\n", log.display(), root.join("logs").display()),
    )
    .unwrap();
}

/// Most compilers that ran at once, from the logger's records.
fn peak_compilers(root: &Path) -> usize {
    let mut edges: Vec<(u128, i32)> = Vec::new();
    for e in fs::read_dir(root.join("logs")).unwrap().flatten() {
        let text = fs::read_to_string(e.path()).unwrap();
        let mut it = text.split(' ').map(|n| n.parse::<u128>().unwrap());
        edges.push((it.next().unwrap(), 1));
        edges.push((it.next().unwrap(), -1));
    }
    edges.sort();
    let (mut now, mut top) = (0, 0);
    for (_, d) in edges {
        now += d;
        top = top.max(now);
    }
    top as usize
}

#[test]
fn cargo_builds_together_never_run_more_compilers_than_the_budget() {
    let t = tickets("cargo", 2);
    let build = |ws: &Path, target: &str| {
        t.cmd()
            .current_dir(ws)
            .env("RUSTC_WRAPPER", ws.join("logger.cmd"))
            .env("CARGO_TARGET_DIR", ws.join(target))
            .env(wc_tickets::RUSTC_MAX_ENV, "1")
            .args(["cargo", "build", "--offline", "-q", "-j", "16"])
            .spawn()
            .unwrap()
    };
    let ws = t.dir.join("ws");
    workspace(&ws, 6);
    // Two builds at once, each free to start 16 compilers.
    let (mut a, mut b) = (build(&ws, "target-a"), build(&ws, "target-b"));
    assert!(a.wait().unwrap().success() && b.wait().unwrap().success());
    assert!(fs::read_dir(ws.join("logs")).unwrap().count() >= 14, "every compile went through the logger");
    assert!(peak_compilers(&ws) <= 2, "ran {} compilers at once on 2 tickets", peak_compilers(&ws));
    // With room, the same build does run more at once: the budget is what bound it.
    fs::remove_dir_all(ws.join("logs")).unwrap();
    fs::create_dir_all(ws.join("logs")).unwrap();
    t.set_budget(8);
    t.until("the larger budget", |s| s.budget == 8);
    assert!(build(&ws, "target-c").wait().unwrap().success());
    assert!(peak_compilers(&ws) > 2, "a budget of 8 ran only {} at once", peak_compilers(&ws));
}

#[test]
fn work_nested_under_a_held_ticket_draws_from_it_and_cannot_deadlock() {
    let t = tickets("nested", 1);
    let exe = env!("CARGO_BIN_EXE_wc-dev");
    let inner = t.cmd().args(["queue", "--", exe, "queue", "--", "python", "-I", "-c", "print('inner')"]).output().unwrap();
    assert!(inner.status.success(), "{inner:?}");
    assert!(String::from_utf8_lossy(&inner.stdout).contains("inner"));
    // A whole Cargo build inside a queued job, on that job's one ticket.
    let ws = t.dir.join("ws");
    workspace(&ws, 2);
    let built = t
        .cmd()
        .current_dir(&ws)
        .env("RUSTC_WRAPPER", ws.join("logger.cmd"))
        .args(["queue", "--", exe, "cargo", "build", "--offline", "-q"])
        .output()
        .unwrap();
    assert!(built.status.success(), "{built:?}");
    assert_eq!(peak_compilers(&ws), 1);
}

#[test]
fn tests_have_one_entry_point() {
    let run = |args: &[&str]| Command::new(env!("CARGO_BIN_EXE_wc-dev")).args(args).output().unwrap();
    for args in [&["cargo", "test"][..], &["cargo", "-q", "test"], &["cargo", "t"]] {
        let out = run(args);
        assert!(!out.status.success());
        assert!(String::from_utf8_lossy(&out.stderr).contains("wc-dev verify --suite <name>"), "{out:?}");
    }
    for args in [
        &["verify", "--plan", "--suite", "missing"][..],
        &["verify", "--plan", "--suite", "agent", "--changed"],
        &["verify", "--plan", "--suite", "agent", "common"],
        &["verify", "--plan", "--changed", "--", "test"],
        &["verify", "--plan", "common", "--", "test"],
        &["verify", "--plan", "--suite", "agent", "--base", "HEAD"],
        &["verify", "--plan", "--suite", "cli", "--suite", "shipping", "--", "test"],
    ] {
        assert!(!run(args).status.success(), "{args:?}");
    }
    let out = run(&["verify", "--plan", "--suite", "agent"]);
    assert!(out.status.success(), "{out:?}");
    let plan = String::from_utf8(out.stdout).unwrap();
    assert!(plan.contains("2 eligible") && plan.contains("build --locked --bin wow-companion")
        && plan.contains("--test agent") && !plan.contains("lint"), "{plan}");
    let out = run(&["verify", "--plan", "--suite", "cli", "--suite", "shipping"]);
    assert!(out.status.success(), "{out:?}");
    let plan = String::from_utf8(out.stdout).unwrap();
    assert!(plan.contains("3 eligible") && plan.contains("--no-run --test cli --test shipping"), "{plan}");
}

/// Each running test holds one ticket and gives it back as it ends. The doctest runs under
/// the same target runner. Only the whole Work run can satisfy Check.
#[test]
fn a_test_binary_holds_one_ticket_per_running_test() {
    let t = tickets("threads", 3);
    // Borrow the checkout's pinned UI source just as a plant overlay does.
    let tmp = tempfile::tempdir_in(&t.dir).unwrap();
    let root = tmp.path().join("repo");
    assert!(Command::new("git").args(["clone", "--quiet", "--shared", "--no-checkout", "--separate-git-dir"])
        .arg(tmp.path().join("git")).arg(Path::new(env!("CARGO_MANIFEST_DIR")).join("../.."))
        .arg(&root).status().unwrap().success());
    let signals = root.join("crates");
    let dir = signals.join("setup");
    fs::create_dir_all(dir.join("src")).unwrap();
    // Give this fixture its own source digest even when other runs share the pass cache.
    fs::write(dir.join("signals"), signals.to_str().unwrap()).unwrap();
    let gate = Path::new(env!("CARGO_MANIFEST_DIR")).join("../wc-tickets").display().to_string().replace('\\', "/");
    fs::write(
        dir.join("Cargo.toml"),
        format!("[package]\nname = \"threads\"\nversion = \"0.1.0\"\nedition = \"2021\"\n\n[dev-dependencies]\nwc-tickets = {{ path = \"{gate}\" }}\n"),
    )
    .unwrap();
    fs::write(
        dir.join("src/lib.rs"),
        r#"
#[cfg(test)]
#[macro_use]
extern crate wc_tickets;

fn run(name: &str) {
    let root = std::path::Path::new(include_str!("../signals"));
    let ry = std::env::var("RAYON_NUM_THREADS").unwrap();
    std::fs::write(root.join(format!("started-{name}")), ry).unwrap();
    while !root.join(format!("gate-{name}")).exists() {
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
}
#[test] fn a() { run("a"); }
#[test] fn b() { run("b"); }
#[test] fn slow() { run("slow"); }
/// A doctest: rustdoc runs it under the same target runner.
///
/// ```
/// assert_eq!(threads::two(), 2);
/// std::fs::write("../doctest", "ran").unwrap();
/// ```
pub fn two() -> u32 { 2 }
"#,
    )
    .unwrap();
    assert!(t.cmd().current_dir(&dir).args(["cargo", "generate-lockfile", "--offline"]).status().unwrap().success());
    let verify = || {
        let mut cmd = t.cmd();
        cmd.current_dir(&root).env("CARGO_NET_OFFLINE", "true").env("CARGO_TARGET_DIR", dir.join("target"))
            .args(["verify", "--suite", "setup"]);
        cmd
    };
    let filtered = || {
        let out = verify().args(["--", "slow", "--list"]).output().unwrap();
        assert!(out.status.success(), "{out:?}");
        let output = String::from_utf8(out.stdout).unwrap();
        assert!(output.contains("slow: test") && !output.contains("a: test"), "{output}");
    };
    filtered();
    let child = verify()
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::piped())
        .spawn()
        .unwrap();
    t.until("three running tests hold three tickets", |s| s.held == 3 && s.waiting == 0);
    for name in ["a", "b", "slow"] {
        let started = signals.join(format!("started-{name}"));
        let deadline = std::time::Instant::now() + PATIENCE;
        while !started.exists() {
            assert!(std::time::Instant::now() < deadline, "waiting for {name}");
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
        assert_eq!(fs::read_to_string(&started).unwrap(), "1");
    }
    fs::write(signals.join("gate-a"), "").unwrap();
    fs::write(signals.join("gate-b"), "").unwrap();
    t.until("only slow still running -> holds one ticket", |s| s.held == 1 && s.waiting == 0);
    fs::write(signals.join("gate-slow"), "").unwrap();
    let out = child.wait_with_output().unwrap();
    assert!(out.status.success(), "{out:?}");
    assert_eq!(fs::read_to_string(signals.join("doctest")).unwrap(), "ran");
    t.until("all tickets back", |s| s.held == 0 && s.waiting == 0);
    let out = verify().output().unwrap();
    assert!(out.status.success() && String::from_utf8_lossy(&out.stdout).contains("1 same"), "{out:?}");
    filtered();
}

/// A cache behind the tickets: sccache gets every compile with the shared folder and the
/// checkouts to strip, and Cargo's aliases, flags and program arguments pass through untouched.
#[test]
fn compiles_reach_the_shared_cache_behind_the_tickets() {
    let t = tickets("cache", 4);
    let dir = t.dir.join("crate");
    fs::create_dir_all(dir.join("src")).unwrap();
    fs::create_dir_all(dir.join(".cargo")).unwrap();
    fs::write(dir.join("Cargo.toml"), "[package]\nname = \"probe\"\nversion = \"0.1.0\"\nedition = \"2021\"\n").unwrap();
    fs::write(dir.join(".cargo/config.toml"), "[alias]\nbx = \"check\"\nb8 = \"check -j 8\"\n").unwrap();
    fs::write(dir.join("src/lib.rs"), "pub fn f() {}\n").unwrap();
    let log = t.dir.join("sccache.log");
    fs::write(
        t.dir.join("sccache.cmd"),
        format!(
            "@echo off\r\nif \"%~1\"==\"--start-server\" echo sccache: Listening on address 127.0.0.1:4321& exit /b 0\r\n\
             echo %SCCACHE_DIR%^|%SCCACHE_BASEDIRS%^|%SCCACHE_SERVER_PORT%>>\"{}\"\r\n%*\r\n",
            log.display()
        ),
    )
    .unwrap();
    let mut path = std::ffi::OsString::from(t.dir.as_os_str());
    path.push(";");
    path.push(std::env::var_os("PATH").unwrap_or_default());
    for args in [&["cargo", "check", "--offline"][..], &["cargo", "check", "--offline", "-j", "2"], &["cargo", "bx", "--offline"], &["cargo", "b8", "--offline"]] {
        let _ = fs::remove_dir_all(dir.join("target"));
        let out = t
            .cmd()
            .current_dir(&dir)
            .env("PATH", &path)
            .env("SYSTEMDRIVE", "Z:")
            .env_remove("SCCACHE_DIR")
            .env_remove("CARGO_TARGET_DIR")
            .args(args)
            .output()
            .unwrap();
        assert!(out.status.success(), "{args:?}: {out:?}");
        assert!(!String::from_utf8_lossy(&out.stderr).contains("ignoring the `-j`"), "no outside jobserver overrides -j");
    }
    let logged = fs::read_to_string(&log).expect("compiles reached sccache");
    assert!(logged.lines().all(|l| l.split('|').next().unwrap().ends_with(r":\wc-sccache")), "{logged}");
    assert!(logged.lines().all(|l| l.ends_with("|4321")), "every compile uses the port the server was given: {logged}");
}

/// Two builds share the cache folder, each in a job that forbids breakaway and kills its members
/// when it ends, as orch runs them: ending the first while rustc compiles for the second must not
/// disturb the second.
#[test]
fn a_build_survives_the_end_of_the_one_before_it() {
    let t = tickets("cache-owner", 4);
    let package = |dir: &Path, manifest: &str, lib: &str| {
        fs::create_dir_all(dir.join("src")).unwrap();
        fs::write(dir.join("Cargo.toml"), format!("[package]\nname = \"{}\"\nversion = \"0.1.0\"\nedition = \"2021\"\n{manifest}", dir.file_name().unwrap().to_str().unwrap())).unwrap();
        fs::write(dir.join("src/lib.rs"), lib).unwrap();
    };
    let wait = "while !std::path::Path::new(concat!(env!(\"CARGO_MANIFEST_DIR\"), \"/gate\")).exists() { std::thread::sleep(std::time::Duration::from_millis(5)); }";
    let up = "std::fs::write(concat!(env!(\"CARGO_MANIFEST_DIR\"), \"/up\"), \"\").unwrap();";
    let (first, second) = (t.dir.join("first"), t.dir.join("second"));
    package(&first, "[workspace]\n", "");
    fs::write(first.join("build.rs"), format!("fn main() {{ {up} {wait} }}")).unwrap();
    // The macro runs inside the second build's rustc and holds it there until its gate opens.
    let hold = second.join("hold");
    package(&hold, "[lib]\nproc-macro = true\n", &format!("#[proc_macro] pub fn hold(_: proc_macro::TokenStream) -> proc_macro::TokenStream {{ {up} {wait} Default::default() }}"));
    package(&second, "[dependencies]\nhold = { path = \"hold\" }\n[workspace]\n", "hold::hold!();\n");
    let start = |dir: &Path| {
        let job = wc_tickets::Job::new(false, true).unwrap();
        let mut cmd = t.cmd();
        cmd.args(["cargo", "build", "--offline"])
            .current_dir(dir)
            .env("SCCACHE_DIR", t.dir.join("cache"))
            // sccache compiles incremental crates in the client, not in its server.
            .env("CARGO_INCREMENTAL", "0")
            // Nor may they use the server of the build that runs this test.
            .env_remove("SCCACHE_SERVER_PORT")
            .env_remove("CARGO_TARGET_DIR")
            .stdout(std::process::Stdio::null())
            .stderr(fs::File::create(dir.join("log")).unwrap());
        let child = wc_tickets::Job::spawn(&mut cmd, &[&job]).unwrap();
        (job, child)
    };
    let until_up = |dir: &Path, build: &Path| {
        let deadline = std::time::Instant::now() + PATIENCE;
        while !dir.join("up").exists() {
            assert!(std::time::Instant::now() < deadline, "{}", fs::read_to_string(build.join("log")).unwrap());
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
    };
    let (first_job, mut first_build) = start(&first);
    until_up(&first, &first);
    let (_second_job, mut second_build) = start(&second);
    until_up(&hold, &second);
    drop(first_job);
    first_build.wait().unwrap();
    fs::write(hold.join("gate"), "").unwrap();
    let status = second_build.wait().unwrap();
    assert!(status.success(), "{}", fs::read_to_string(second.join("log")).unwrap());
}
