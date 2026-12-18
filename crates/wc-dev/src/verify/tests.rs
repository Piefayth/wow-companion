use super::{Environment, Plan, Scratch, State, command, plan, prerequisite};
use crate::{
    contain,
    graph::Set,
    source,
    suites::{
        self, ADDONS, AGENT, BINARY, CHECKLIST, CLI, CLIENT, DEV, GUIDES, LINT, MARKET, NAV,
        NAVIGATION, ORCH, REPOSITORY, SETUP, SHIPPING, SIM_UI, TESTS, TICKETS, WORKBENCH, WORKSPACE, WOWSIM_CORE,
        affected_cargo_suites,
    },
};
use anyhow::Result;
use std::{env, fs, sync::Barrier};
fn ids(s: &str) -> Vec<String> {
    s.split_whitespace().map(String::from).collect()
}
fn set(s: &str) -> Set {
    ids(s).into_iter().collect()
}

#[test]
fn native_plans() -> Result<()> {
    let full = plan(&ids("all"))?;
    assert_eq!(full.prepare, [DEV, WORKSPACE]);
    assert_eq!(
        full.checks,
        [TESTS, SHIPPING, CLI, REPOSITORY, NAV, SETUP, WOWSIM_CORE, TICKETS, ORCH, LINT]
    );
    for area in [
        "agent",
        "motion",
        "nav",
        "mcp",
        "bags",
        "errands",
        "common",
        "compendium",
        "market",
    ] {
        let p = plan(&ids(area))?;
        assert_eq!(
            p.checks.contains(&AGENT),
            !matches!(area, "common" | "compendium" | "market")
        );
        assert_eq!(p.checks.contains(&CHECKLIST), area != "common");
        assert_eq!(
            p.checks.contains(&MARKET),
            !matches!(area, "agent" | "common")
        );
        assert_eq!(
            p.checks.contains(&GUIDES),
            matches!(area, "nav" | "errands")
        );
        assert_eq!(p.checks.contains(&CLIENT), area == "agent");
        assert_eq!(
            p.checks.contains(&WORKBENCH),
            matches!(area, "bags" | "errands" | "motion")
        );
        for name in p.prepare.iter().chain(&p.checks) {
            assert!(*name == LINT || name.starts_with("cargo "));
        }
    }
    for areas in ["", "all all", "mot", "MOTION", "unknown"] {
        assert!(plan(&ids(areas)).is_err())
    }
    Ok(())
}

#[test]
fn commands_and_shared_preparation() -> Result<()> {
    let empty = Environment::new();
    let lint = command(LINT, &empty)?;
    assert_eq!(
        lint.get_program(),
        "crates/wc-dev/target/release/wc-dev.exe"
    );
    assert_eq!(lint.get_args().collect::<Vec<_>>(), ["lint"]);
    assert!(command("unknown", &empty).is_err());
    let plan = plan(&ids("all"))?;
    for fail in [DEV, BINARY] {
        let done = plan.schedule(|s| match s {
            WORKSPACE => State::Same,
            _ if s == fail => State::Fail,
            _ => State::Ok,
        })?;
        assert_eq!(done[WORKSPACE], State::Same);
        assert_eq!(done[fail], State::Fail);
        for &check in &plan.checks {
            assert_eq!(
                done[check],
                if prerequisite(check) == Some(fail) {
                    State::Blocked
                } else {
                    State::Ok
                }
            );
        }
    }
    Ok(())
}

#[test]
fn workspace_finishes_before_simulators_launch_the_companion() -> Result<()> {
    use std::sync::Mutex;
    let plan = Plan::new(vec![WOWSIM_CORE, WORKSPACE]);
    for state in [State::Ok, State::Same, State::Fail] {
        let calls = Mutex::new(Vec::new());
        let done = plan.schedule(|name| {
            if matches!(name, WORKSPACE | BINARY | WOWSIM_CORE) {
                calls.lock().unwrap().push(name.to_owned());
            }
            if name == WORKSPACE { state } else { State::Ok }
        })?;
        assert_eq!(done[WORKSPACE], state);
        assert_eq!(done[WOWSIM_CORE], State::Ok);
        let calls = calls.into_inner().unwrap();
        if state == State::Ok {
            assert_eq!(calls, [WORKSPACE, WOWSIM_CORE]);
        } else {
            assert_eq!(calls, [WORKSPACE, BINARY, WOWSIM_CORE]);
        }
    }
    Ok(())
}

#[test]
fn addon_runtime_inputs() {
    assert_eq!(
        affected_cargo_suites(&set(suites::SHARED_RANDOM)),
        [REPOSITORY, WORKSPACE, WOWSIM_CORE]
    );
    assert_eq!(
        affected_cargo_suites(&set("tools/channel_traces/seed-204.json")),
        [REPOSITORY, WORKSPACE, ADDONS]
    );
    assert_eq!(
        affected_cargo_suites(&set("docs/api-1.60.1-signatures.txt")),
        [REPOSITORY, ADDONS, CLIENT, AGENT, MARKET]
    );
    assert_eq!(
        affected_cargo_suites(&set("tools/data_coverage_allow.txt")),
        [REPOSITORY, WORKSPACE, CHECKLIST]
    );
    assert_eq!(
        affected_cargo_suites(&set("tools/luagame_ui.lua")),
        [REPOSITORY, WORKSPACE, CHECKLIST, CLIENT, AGENT, MARKET]
    );
    assert_eq!(
        affected_cargo_suites(&set("src/mcp/live/place.lua")),
        [REPOSITORY, WORKSPACE, SHIPPING, CHECKLIST, CLIENT, MARKET]
    );
    for path in [
        "tools/wowsim/probe.lua",
        "tools/wowsim/forever_1601_golden.json",
    ] {
        assert_eq!(
            affected_cargo_suites(&set(path)),
            [REPOSITORY, WORKSPACE, CLIENT]
        );
    }
    for input in [
        "src/commands.rs",
        "src/stream/mod.rs",
        "src/turn/draft.rs",
        "crates/wc-nav/src/casc.rs",
    ] {
        assert!(affected_cargo_suites(&set(input)).contains(&CLIENT));
    }
    for input in ["tools/compendium.py", "tools/data/eglink_pack.py"] {
        assert_eq!(
            affected_cargo_suites(&set(input)),
            [REPOSITORY, WORKSPACE]
        );
    }
    for input in suites::shipped_tools() {
        assert_eq!(
            affected_cargo_suites(&set(input)),
            [REPOSITORY, WORKSPACE, TESTS, AGENT]
        );
    }
    assert_eq!(affected_cargo_suites(&set("crates/wc-orch/src/machine.rs")), [REPOSITORY, ORCH]);
    assert_eq!(affected_cargo_suites(&set("crates/wc-tickets/src/lib.rs")), [REPOSITORY, TESTS, CLI, TICKETS, ORCH]);
    for input in ["src/items.rs", "src/items/gamedata.rs"] {
        assert_eq!(
            affected_cargo_suites(&set(input)),
            [REPOSITORY, WORKSPACE, SHIPPING, CLIENT, MARKET]
        );
    }
    for (path, suite) in [
        ("addon/WowCompanion_Nav/Arrow.lua", WOWSIM_CORE),
        ("addon/WowCompanion_Pins/Route.lua", NAVIGATION),
        ("addon/WowCompanion/Nav.lua", NAVIGATION),
        ("crates/wc-nav/audit_manifest.json", ADDONS),
        ("crates/wowsim-core/src/addons.lua", WOWSIM_CORE),
        ("addon/Harvest_Checklist/Book.lua", NAVIGATION),
        (
            "crates/wowsim-core/tests/addons/arrow/stand_in.lua",
            WOWSIM_CORE,
        ),
        ("addon/SimpleController/SimpleController.toc", WOWSIM_CORE),
        ("addon/WowCompanion_Bags/BagsEvaluate.lua", WOWSIM_CORE),
        ("addon/WowCompanion/Art/Slate-6.tga", WOWSIM_CORE),
        ("crates/wowsim-core/src/layout.rs", WOWSIM_CORE),
        ("CLAUDE.md", REPOSITORY),
        (".gitignore", REPOSITORY),
        ("src/backups.rs", REPOSITORY),
    ] {
        assert!(affected_cargo_suites(&set(path)).contains(&suite), "{path}");
    }
    for suite in [
        ADDONS,
        AGENT,
        CHECKLIST,
        MARKET,
        SIM_UI,
        CLIENT,
        WORKBENCH,
        WOWSIM_CORE,
        REPOSITORY,
    ] {
        assert!(super::cargo_suite_digest(suite).is_none());
    }
}

#[test]
fn changed_paths_defaults_to_shared_merge_base_and_plans_from_impact() -> Result<()> {
    let tmp = Scratch::new(&env::temp_dir())?;
    let git = |args: &[&str]| source::git_at(&tmp.0, args);
    git(&["init", "-q"])?;
    let tools = tmp.0.join("tools");
    fs::create_dir(&tools)?;
    fs::write(tools.join("a.lua"), "")?;
    fs::write(tools.join("b.lua"), "")?;
    git(&["add", "."])?;
    git(&[
        "-c",
        "user.name=tests",
        "-c",
        "user.email=tests@example.org",
        "commit",
        "-qm",
        "base",
    ])?;
    // Create the shared base branch and commit a feature change on top.
    git(&["branch", suites::SHARED_BASE])?;
    git(&["checkout", "-qb", "feature"])?;
    fs::write(tmp.0.join("CLAUDE.md"), "# docs\n")?;
    git(&["add", "CLAUDE.md"])?;
    git(&[
        "-c",
        "user.name=tests",
        "-c",
        "user.email=tests@example.org",
        "commit",
        "-qm",
        "feature commit",
    ])?;
    // Even with a clean working tree, default base is merge-base with probe-windows-findings.
    let (_base, committed_paths) = suites::changed_paths(&tmp.0, None, None)?;
    assert_eq!(committed_paths, set("CLAUDE.md"));

    // Explicit --base HEAD sees only working-tree / index edits.
    git(&["mv", "tools/a.lua", "tools/c.lua"])?;
    fs::remove_file(tools.join("b.lua"))?;
    fs::write(tools.join("d.lua"), "")?;
    let (_head, paths) = suites::changed_paths(&tmp.0, Some("HEAD"), None)?;
    assert_eq!(
        paths,
        set("tools/a.lua tools/b.lua tools/c.lua tools/d.lua")
    );
    // --head chooses from a commit's change alone, whatever the working tree holds.
    let (_base, at_head) = suites::changed_paths(&tmp.0, Some("HEAD~1"), Some("HEAD"))?;
    assert_eq!(at_head, set("CLAUDE.md"));

    assert_eq!(affected_cargo_suites(&committed_paths), [REPOSITORY]);
    let sim = Plan::new(affected_cargo_suites(&set(
        "crates/wowsim-core/tests/agent/main.rs",
    )));
    assert_eq!(sim.checks, [REPOSITORY, WOWSIM_CORE, LINT]);
    assert_eq!(sim.prepare, [DEV, BINARY]);
    assert_eq!(
        affected_cargo_suites(&set("crates/wc-nav/src/lib.rs")),
        [REPOSITORY, NAV]
    );
    Ok(())
}

#[test]
fn scratch_and_atomic_publication() -> Result<()> {
    let outer = Scratch::new(&env::temp_dir())?;
    let path = outer.0.join("same");
    let barrier = Barrier::new(2);
    let publish = |n| {
        let tmp = Scratch::new(&outer.0).unwrap();
        let marker = tmp.0.join("same");
        fs::write(&marker, [n]).unwrap();
        barrier.wait();
        assert_eq!(fs::read(marker).unwrap(), [n]);
        tmp.publish(&path, &[n; 100]).unwrap();
        tmp.0.clone()
    };
    std::thread::scope(|s| {
        let a = s.spawn(|| publish(1));
        let b = publish(2);
        let a = a.join().unwrap();
        assert_ne!(a, b);
        assert!(!a.exists() && !b.exists());
    });
    assert!([[1; 100], [2; 100]].contains(&fs::read(path)?.try_into().unwrap()));
    Ok(())
}

#[test]
fn verify_cargo_runs_on_tickets_with_the_cache_resolved_once_against_its_env() -> Result<()> {
    let tmp = Scratch::new(&env::temp_dir())?;
    fs::write(tmp.0.join("sccache.cmd"), "@echo off\r\n")?;
    let envs_of = |env: &Environment| -> Result<std::collections::HashMap<String, String>> {
        let (cmd, resolutions) = contain::count_cache_resolutions(|| command(DEV, env).unwrap());
        assert_eq!(resolutions, 1, "verify cargo must resolve its build environment exactly once");
        Ok(cmd
            .get_envs()
            .filter_map(|(k, v)| Some((k.to_string_lossy().into_owned(), v?.to_string_lossy().into_owned())))
            .collect())
    };
    let tickets = |e: &std::collections::HashMap<String, String>| e["RUSTC_WRAPPER"].to_ascii_lowercase().ends_with("wc-tickets.exe");

    let mut with_cache = Environment::new();
    with_cache.insert("PATH".into(), tmp.0.to_string_lossy().into_owned());
    with_cache.insert("SYSTEMDRIVE".into(), "Z:".into());
    let active = envs_of(&with_cache)?;
    assert!(tickets(&active));
    assert!(active[wc_tickets::NEXT_WRAPPER_ENV].to_ascii_lowercase().ends_with("sccache.cmd"));
    assert!(active["SCCACHE_DIR"].ends_with(r":\wc-sccache"));
    assert_eq!(active["SCCACHE_ALLOW_INCREMENTAL"], "1");

    let mut without_cache = Environment::new();
    without_cache.insert("PATH".into(), String::new());
    let none = envs_of(&without_cache)?;
    assert!(tickets(&none));
    assert!(none[wc_tickets::NEXT_WRAPPER_ENV].is_empty() && !none.contains_key("SCCACHE_DIR"));

    let mut opted_out = with_cache.clone();
    opted_out.insert("RUSTC_WRAPPER".into(), String::new());
    let off = envs_of(&opted_out)?;
    assert!(tickets(&off), "tickets are not optional; only the cache is");
    assert!(off[wc_tickets::NEXT_WRAPPER_ENV].is_empty() && !off.contains_key("SCCACHE_DIR"));
    Ok(())
}
