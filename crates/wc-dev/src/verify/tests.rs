use super::{
    evidence, Environment, FileHasher, Plan,
    Scratch, State, Repo, Inputs, attach_records,
    cargo_suite_digest, command, hash_suite_inputs, plan,
    test_records,
};
use crate::{
    contain,
    graph::Set,
    source,
    suites::{
        self, ADDONS, AGENT, CHECKLIST, CLI, CLIENT, COMPENDIUM_INT,
        DEV_UNIT, GUIDES, LATENCY, LINT, MARKET, MCP_INT, NAV_ALL, NAV_CORE,
        NAV_TRAVEL, NAVIGATION, ORCH, SETUP, SHIPPING, STREAM, THIRDPARTY,
        TICKETS, WORKBENCH, WORKSPACE, WORKSPACE_AGENT, WORKSPACE_BUILD, WORKSPACE_HARVEST,
        WORKSPACE_ITEMS, WORKSPACE_LINK, WORKSPACE_MARKET, WOWSIM_ALL,
        WOWSIM_UI, WOWSIM_UNIT,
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
    assert_eq!(full.prepare.len(), 4);
    assert_eq!(full.prepare[0].0, [DEV_UNIT, SHIPPING, CLI]);
    assert_eq!(full.prepare[1].0, [WORKSPACE, AGENT, MARKET, STREAM]);
    assert_eq!(full.prepare[2].0, WOWSIM_ALL);
    assert_eq!(full.prepare[3].0, NAV_ALL);
    assert_eq!(full.prepare[1].1, WORKSPACE_BUILD);
    assert_eq!(
        full.prepare[0].1,
        format!("{} --no-run --bin wc-dev --test shipping --test cli", suites::DEV_PREFIX)
    );
    assert_eq!(full.prepare[3].1, format!("{} --no-run --lib --test nav", suites::NAV_PREFIX));
    assert!(Plan::new(vec![DEV_UNIT]).prepare.is_empty());
    assert!(Plan::new(vec![LINT, DEV_UNIT]).prepare.is_empty());
    assert!(Plan::new(vec![LINT, CLI]).prepare.is_empty());
    let focused = Plan::new(vec![WORKSPACE_LINK, WORKSPACE_AGENT]);
    assert_eq!(focused.prepare[0].1, "cargo test --locked --quiet --no-run --bin wow-companion");
    let mut expected = vec![DEV_UNIT, SHIPPING, CLI];
    expected.extend(NAV_ALL);
    expected.push(SETUP);
    expected.extend(WOWSIM_ALL);
    expected.extend([TICKETS, ORCH, LINT]);
    assert!(full.checks.contains(&WORKSPACE));
    for check in expected {
        assert!(full.checks.contains(&check), "missing {check}");
    }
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
        assert_eq!(p.checks.contains(&suites::CHECKLIST_GROWTH), area != "common");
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
        for (_, name) in &p.prepare {
            assert!(name.starts_with("cargo "));
        }
        for name in &p.checks {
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
        env::current_exe()?
    );
    assert_eq!(lint.get_args().collect::<Vec<_>>(), ["lint"]);
    assert!(command("unknown", &empty).is_err());
    let plan = plan(&ids("all"))?;
    for (members, fail_cmd) in &plan.prepare {
        let done = plan.schedule(|s| if s == fail_cmd { State::Fail } else { State::Ok })?;
        assert_eq!(done[fail_cmd], State::Fail);
        let failed = plan.failed_checks(&done, &Default::default());
        assert_eq!(failed.len(), 1);
        let group = &failed[fail_cmd];
        let retry = Plan::new(group.iter().map(|s| <suites::Suite as clap::ValueEnum>::from_str(s, false).unwrap().command()).collect());
        assert!(retry.prepare.contains(&(members.clone(), fail_cmd.clone())));
        for &check in &plan.checks {
            let blocked = members.contains(&check);
            assert_eq!(check != LINT && group.contains(&suites::label(check)), blocked);
            assert_eq!(
                done[check],
                if blocked { State::Blocked } else { State::Ok },
                "fail={fail_cmd} check={check}"
            );
        }
    }
    let failures = Plan::new(vec![LINT, WORKSPACE, CLI]);
    let results = failures.schedule(|_| State::Fail)?;
    let named = [("workspace".into(), set("a"))].into();
    assert_eq!(failures.failed_checks(&results, &named), [
        (LINT.to_owned(), vec![]), ("cli".into(), ids("cli")),
    ].into());
    Ok(())
}

#[test]
fn workspace_build_prevents_exe_conflict_and_wowsim_no_run_is_target_scoped() -> Result<()> {
    use std::sync::Mutex;
    let p = Plan::new(vec![LINT, STREAM, WORKSPACE]);
    assert_eq!(
        p.prepare,
        [
            (vec![WORKSPACE, STREAM], WORKSPACE_BUILD.to_owned())
        ]
    );
    let order = Mutex::new(Vec::<String>::new());
    let done = p.schedule(|name| {
        if matches!(name, WORKSPACE_BUILD | WORKSPACE | STREAM) {
            order.lock().unwrap().push(name.to_owned());
        }
        State::Ok
    })?;
    assert_eq!(done[WORKSPACE_BUILD], State::Ok);
    assert_eq!(done[WORKSPACE], State::Ok);
    assert_eq!(done[STREAM], State::Ok);
    assert_eq!(order.into_inner().unwrap()[0], WORKSPACE_BUILD);

    // Non-binary simulator suites skip companion build and compile ONLY the selected wowsim-core
    // targets (never unselected ones like market or lua).
    let pure_sim = Plan::new(vec![LINT, ADDONS, CHECKLIST, WOWSIM_UI, THIRDPARTY, LATENCY]);
    assert_eq!(pure_sim.prepare.len(), 1);
    assert_eq!(pure_sim.prepare[0].0, [ADDONS, CHECKLIST, WOWSIM_UI, THIRDPARTY, LATENCY]);
    let ws_prep = &pure_sim.prepare[0].1;
    assert!(ws_prep.contains("--no-run") && ws_prep.contains("--test addons") && ws_prep.contains("--test checklist"));
    assert!(!ws_prep.contains("--test market") && !ws_prep.contains("--lib"));

    // Root integration test + simulator binary consumer builds root integration tests once.
    let int_sim = Plan::new(vec![LINT, COMPENDIUM_INT, STREAM]);
    assert_eq!(int_sim.prepare[0].0, [COMPENDIUM_INT, STREAM]);
    assert!(int_sim.prepare[0].1.contains("--no-run"));
    assert!(int_sim.prepare[0].1.contains("--test compendium_characterization"));

    // An exact simulator selection with no companion reads must not alter the build on retry.
    let mut selection = super::Selection::default();
    selection.exact.insert(STREAM, set("stream::one"));
    let selected = Plan::selected(vec![WORKSPACE_AGENT, WORKSPACE_LINK, STREAM], &selection);
    assert_eq!(selected.prepare[0].0, [WORKSPACE_AGENT, WORKSPACE_LINK]);
    assert_eq!(Plan::new(selected.prepare[0].0.clone()).prepare, selected.prepare);
    Ok(())
}

pub(super) fn checkout() -> Result<Repo> {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    Repo::new(&root, root.join("target/verify"), &Set::new())
}

#[test]
fn non_rust_edits_plan_only_readers() -> Result<()> {
    let mut repo = checkout()?;
    for doc in ["docs/CLAUDE.md", "CLAUDE.md", "addon/CLAUDE.md", "docs/architecture.md"] {
        let plan = Plan::new(repo.affected(&set(doc))?);
        assert_eq!(plan.checks, [LINT], "{doc}");
        assert!(plan.prepare.is_empty(), "{doc}");
    }
    for (path, readers) in [
        ("crates/wc-orch/board.html", vec![LINT, SHIPPING]),
        ("crates/wc-orch/palette.css", vec![LINT, SHIPPING]),
        ("crates/wc-orch/tests/fixtures/running-work.json", vec![LINT, SHIPPING, ORCH]),
        ("crates/wc-dev/bootstrap.ps1", vec![LINT, SHIPPING]),
    ] {
        let plan = Plan::new(repo.affected(&set(path))?);
        assert!(plan.prepare.is_empty(), "{path}");
        assert_eq!(plan.checks, readers, "{path}");
        for suite in [SHIPPING, ORCH, DEV_UNIT, CLI, WORKSPACE] {
            assert_eq!(repo.inputs(suite)?.files().contains(path), readers.contains(&suite), "{path} in {suite}");
        }
    }
    Ok(())
}

#[test]
fn compiler_and_non_simulator_inputs() -> Result<()> {
    let mut repo = checkout()?;
    let mut affected_checks = |changed: &Set| {
        let mut checks = repo.affected(changed).unwrap();
        for name in WOWSIM_ALL {
            let inputs = repo.inputs(name).unwrap();
            if !inputs.compiled().is_disjoint(changed) { checks.push(name); }
        }
        checks
    };
    for (path, expected) in [
        ("crates/wowsim-core/tests/shared/random.rs", vec![LINT, WORKSPACE, SHIPPING, suites::CHECKLIST_GROWTH, AGENT, MARKET, CHECKLIST]),
        ("tools/channel_traces/seed-204.json", vec![LINT, WORKSPACE_AGENT]),
        ("tools/data_coverage_allow.txt", vec![LINT]),
        ("src/mcp/live/place.lua", vec![LINT, WORKSPACE, SHIPPING]),
        ("crates/wc-orch/src/machine.rs", vec![LINT, SHIPPING, CLI, ORCH]),
        ("crates/agent-catalog/src/lib.rs", vec![LINT, WORKSPACE, SHIPPING, CLI, ORCH]),
        ("crates/wowsim-core/tests/addons/arrow/bounds.lua", vec![LINT, SHIPPING, ADDONS]),
        ("crates/wowsim-core/tests/agent/main.rs", vec![LINT, SHIPPING, AGENT]),
        ("crates/wowsim-core/tests/market/schedules.rs", vec![LINT, SHIPPING, MARKET]),
        ("crates/wowsim-core/tests/market/admission.lua", vec![LINT, SHIPPING]),
        ("crates/wowsim-core/tests/checklist/cache.rs", vec![LINT, SHIPPING, CHECKLIST]),
        ("crates/wowsim-core/tests/lua.rs", vec![LINT, SHIPPING, suites::LUA]),
        ("crates/wowsim-core/tests/checklist/golden.json", vec![LINT, SHIPPING, CHECKLIST]),
        ("crates/wowsim-core/tests/market/records.json", vec![LINT, SHIPPING, MARKET]),
        ("crates/wc-nav/tests/nav/walks.json", vec![LINT, SHIPPING, NAV_CORE, NAV_TRAVEL]),
    ] {
        assert_eq!(affected_checks(&set(path)), expected, "{path}");
    }
    for path in ["crates/wowsim-core/tests/client/probe.lua", "crates/wowsim-core/tests/client/forever_1601_golden.json"] {
        let mut expected = vec![LINT, SHIPPING];
        expected.extend([WOWSIM_UI, THIRDPARTY, STREAM, LATENCY]);
        assert_eq!(affected_checks(&set(path)), expected, "{path}");
    }
    for input in ["src/items.rs", "src/items/gamedata.rs", "src/commands.rs", "src/stream/mod.rs", "src/turn/draft.rs"] {
        assert_eq!(affected_checks(&set(input)), [LINT, WORKSPACE, SHIPPING, CLI], "{input}");
    }
    for input in ["tools/compendium.py", "tools/data/eglink_pack.py"] {
        assert_eq!(affected_checks(&set(input)), [LINT, CLI], "{input}");
    }
    for input in suites::shipped_tools() {
        let checks = affected_checks(&set(input));
        assert!(checks.contains(&SHIPPING), "{input}");
        assert_eq!(checks.contains(&DEV_UNIT), input.ends_with(".py") || matches!(input, "tools/requirements.txt" | "tools/luarules_control.lua"), "{input}");
    }
    for input in ["crates/wc-tickets/src/lib.rs", "crates/settings/src/platform.rs", "crates/settings/src/lib.rs", "crates/wc-casc/src/lib.rs"] {
        let mut expected = vec![LINT, WORKSPACE];
        if !input.contains("wc-casc") { expected.push(DEV_UNIT); }
        expected.extend([SHIPPING, CLI]);
        if input.contains("wc-tickets") { expected.push(TICKETS); }
        if !input.contains("wc-casc") { expected.push(ORCH); }
        expected.extend(NAV_ALL);
        expected.push(SETUP);
        expected.extend(WOWSIM_ALL);
        assert_eq!(affected_checks(&set(input)), expected, "{input}");
    }
    for input in ["docs/api-1.60.1-signatures.txt", "tools/luagame_ui.lua"] {
        let checks = affected_checks(&set(input));
        for suite in [AGENT, MARKET, WOWSIM_UI, THIRDPARTY, STREAM, LATENCY] {
            assert!(checks.contains(&suite), "{input} missing {suite}");
        }
        assert!(checks.contains(&if input.ends_with(".txt") { ADDONS } else { CHECKLIST }));
    }
    let mut cold = |changed: &str| affected_checks(&set(changed));
    let nav_arrow = cold("addon/WowCompanion_Nav/Arrow.lua");
    assert!(!nav_arrow.contains(&WORKSPACE));
    assert!(!nav_arrow.iter().any(|s| s.starts_with("cargo test --bin wow-companion")));
    assert!(nav_arrow.contains(&NAV_CORE) && !nav_arrow.contains(&NAV_TRAVEL));

    // Addon-specific workspace filters stay exact.
    assert!(cold("addon/WowCompanion_Link/Stream.lua").contains(&WORKSPACE_LINK));
    assert!(cold("addon/WowCompanion_Agent/Steps.lua").contains(&WORKSPACE_AGENT));
    assert!(cold("addon/WowCompanion_Market/Coins.lua").contains(&WORKSPACE_MARKET));
    assert!(cold("addon/Harvest/Model.lua").contains(&WORKSPACE_HARVEST));
    assert!(cold("addon/Compendium_EGLink/Compendium_EGLink.toc").contains(&WORKSPACE_ITEMS));
    assert!(cold("addon/Compendium_EGLink/Compendium_EGLink.toc").contains(&COMPENDIUM_INT));
    assert!(!cold("addon/WowCompanion/Row.lua").contains(&MCP_INT));
    assert!(cold("addon/WowCompanion/Perf.lua").contains(&WORKSPACE_LINK));
    assert!(cold("addon/WowCompanion_Window/WindowKeys.lua").contains(&DEV_UNIT));
    assert!(cold("addon/WowCompanion_Market/Stats.lua").contains(&WORKSPACE_MARKET));

    for (path, suite) in [
        ("addon/WowCompanion_Pins/Route.lua", NAVIGATION),
        ("addon/WowCompanion/Nav.lua", NAVIGATION),
        ("crates/wc-nav/audit_manifest.json", ADDONS),
        ("crates/wowsim-core/src/addons.lua", WOWSIM_UNIT),
        ("addon/Harvest_Checklist/Grid.lua", NAVIGATION),
        ("crates/wowsim-core/src/layout.rs", WOWSIM_UNIT),
        ("crates/agent-catalog/src/lib.rs", WORKSPACE),
        ("CLAUDE.md", LINT),
        (".gitignore", LINT),
        ("src/backups.rs", LINT),
    ] {
        assert!(
            cold(path).contains(&suite),
            "{path}"
        );
    }

    assert!(affected_checks(&Set::new()).is_empty());
    // Lint and suites with untracked external inputs always run.
    let empty_env = Environment::new();
    let hasher = FileHasher::default();
    for uncached in [LINT, CLIENT, NAV_TRAVEL].into_iter().chain(WOWSIM_ALL) {
        assert!(
            cargo_suite_digest(uncached, &Inputs::default(), &empty_env, &hasher).is_none(),
            "{uncached} must not be cached"
        );
    }
    Ok(())
}

#[test]
fn pass_inputs_are_suite_specific() {
    let hasher = FileHasher::default();
    let key = |suite, env: &Environment| {
        hash_suite_inputs(suite, vec![], &[0; 32], Some(env), &hasher).unwrap()
    };
    let empty = Environment::new();
    for prefix in ["WC_", "WOW_", "WOWSIM_", "RUST", "CARGO_"] {
        let noise = Environment::from([(format!("{prefix}UNDECLARED"), "value".into())]);
        assert_eq!(key(ADDONS, &empty), key(ADDONS, &noise));
    }
    let output = Environment::from([("CARGO_TARGET_DIR".into(), "slot/target".into())]);
    assert_eq!(key(ADDONS, &empty), key(ADDONS, &output));
    let mut env = Environment::from([("WC_HARNESS_SEEDS".into(), "3".into())]);
    assert_ne!(key(WORKSPACE_AGENT, &empty), key(WORKSPACE_AGENT, &env));
    assert_eq!(key(CHECKLIST, &empty), key(CHECKLIST, &env));
    let recorded = key(WORKSPACE_AGENT, &env);
    env.insert("WC_HARNESS_SEEDS".into(), "4".into());
    assert_ne!(key(WORKSPACE_AGENT, &env), recorded);

    for (name, value) in [
        ("CARGO_PROFILE_RELEASE_DEBUG_ASSERTIONS", "true"),
        ("CARGO_PROFILE_TEST_OVERFLOW_CHECKS", "false"),
        ("CARGO_PROFILE_DEV_OPT_LEVEL", "2"),
        ("CARGO_PROFILE_RELEASE_BUILD_OVERRIDE_OPT_LEVEL", "1"),
        ("CARGO_TARGET_X86_64_PC_WINDOWS_MSVC_LINKER", "lld-link"),
        ("CARGO_TARGET_AARCH64_PC_WINDOWS_MSVC_RUSTFLAGS", "-Cdebug-assertions"),
        ("CARGO_TARGET_AARCH64_PC_WINDOWS_MSVC_RUSTDOCFLAGS", "--cfg docs"),
        ("RUSTFLAGS", "-Cdebug-assertions"),
        ("RUSTDOCFLAGS", "--cfg docs"),
        ("CARGO_ENCODED_RUSTDOCFLAGS", "--cfg\x1fdocs"),
        ("CARGO_BUILD_RUSTDOCFLAGS", "--cfg docs"),
    ] {
        let build = Environment::from([(name.into(), value.into())]);
        for suite in [ADDONS, CHECKLIST, WORKSPACE, TICKETS] {
            assert_ne!(key(suite, &empty), key(suite, &build), "{suite}: {name}");
        }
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
    git(&["branch", wc_landing::SHARED_BASE])?;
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
    // The default comparison includes committed changes since the shared base.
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

    let mut repo = checkout()?;
    let mut affected_checks = |changed: &Set| repo.affected(changed).unwrap();
    assert_eq!(affected_checks(&committed_paths), [LINT]);
    let nav = affected_checks(&set("crates/wc-nav/src/lib.rs"));
    assert!(nav.contains(&LINT));
    for s in NAV_ALL {
        assert!(nav.contains(&s));
    }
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
        let (cmd, resolutions) = contain::count_cache_resolutions(|| command(DEV_UNIT, env).unwrap());
        assert_eq!(
            resolutions, 1,
            "verify cargo must resolve its build environment exactly once"
        );
        Ok(cmd
            .get_envs()
            .filter_map(|(k, v)| {
                Some((
                    k.to_string_lossy().into_owned(),
                    v?.to_string_lossy().into_owned(),
                ))
            })
            .collect())
    };
    let tickets = |e: &std::collections::HashMap<String, String>| {
        e["RUSTC_WRAPPER"]
            .to_ascii_lowercase()
            .ends_with("wc-tickets.exe")
    };

    let mut with_cache = Environment::new();
    with_cache.insert("PATH".into(), tmp.0.to_string_lossy().into_owned());
    with_cache.insert("SYSTEMDRIVE".into(), "Z:".into());
    let active = envs_of(&with_cache)?;
    assert!(tickets(&active));
    assert!(active[wc_tickets::NEXT_WRAPPER_ENV]
        .to_ascii_lowercase()
        .ends_with("sccache.cmd"));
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

#[test]
fn content_addressed_cache_and_file_hasher() -> Result<()> {
    let tmp = Scratch::new(&env::temp_dir())?;
    let a = tmp.0.join("a.txt");
    let b = tmp.0.join("b.txt");
    fs::write(&a, b"alpha")?;
    fs::write(&b, b"beta")?;

    let hasher = FileHasher::default();
    let first = hasher.hash_many(&[a.clone(), b.clone()]).unwrap();
    assert_eq!(first.len(), 2);
    assert_ne!(first[0].1, first[1].1);
    assert_eq!(hasher.hash_opt(&tmp.0.join("absent")).unwrap(), None);
    assert_eq!(hasher.hash_opt(&a).unwrap(), Some(first[0].1));

    let cache_dir = tmp.0.join("cache");
    fs::create_dir(&cache_dir)?;
    let d1 = first[0].1;
    let d2 = first[1].1;
    assert!(!super::cached_hit(&cache_dir, "suite-a", &d1));

    let pass = super::CargoPass {
        digest: d1,
        stats: contain::Stats {
            exit_code: Some(0),
            processes: 1,
            peak_mb: 10.0,
            cpu_ms: 50.0,
            wall_ms: 25.0,
        },
        when: std::time::SystemTime::now(),
    };
    let pub_scratch = Scratch::new(&cache_dir)?;
    pub_scratch.publish(&super::pass_cache_path(&cache_dir, &d1), &serde_json::to_vec(&pass)?)?;
    assert!(super::cached_hit(&cache_dir, "suite-a", &d1));
    assert!(!super::cached_hit(&cache_dir, "suite-a", &d2));

    // A failing pass is never treated as a cache hit.
    let fail = super::CargoPass {
        digest: d2,
        stats: contain::Stats {
            exit_code: Some(1),
            processes: 1,
            peak_mb: 10.0,
            cpu_ms: 50.0,
            wall_ms: 25.0,
        },
        when: std::time::SystemTime::now(),
    };
    pub_scratch.publish(&super::pass_cache_path(&cache_dir, &d2), &serde_json::to_vec(&fail)?)?;
    assert!(!super::cached_hit(&cache_dir, "suite-a", &d2));
    Ok(())
}

#[test]
fn pass_keys_include_native_build_and_runtime_inputs() -> Result<()> {
    let mut repo = checkout()?;
    let tmp = tempfile::tempdir()?;
    for (suite, path) in [
        (ORCH, "crates/wc-orch/tests/fixtures/running-work.json"),
        (WOWSIM_UNIT, "crates/wowsim-core/lua/src/blocks.h"),
        (WOWSIM_UNIT, "crates/wowsim-core/lua/src/count.h"),
        (NAV_CORE, "crates/wc-nav/cpp/rcbake_lib.cpp"),
        (NAV_CORE, "crates/wc-nav/recast/Include/Recast.h"),
        (NAV_CORE, "crates/wc-nav/recast/Source/Recast.cpp"),
        (WORKSPACE, "addon/Harvest/Model.lua"),
    ] {
        let files = repo.inputs(suite)?.files();
        assert!(files.contains(path), "{path}");
        assert!(!files.iter().any(|p| p.contains("/target/")));
        let input = tmp.path().join(path);
        fs::create_dir_all(input.parent().unwrap())?;
        let digest = || hash_suite_inputs(suite, files.iter().map(|p| tmp.path().join(p))
            .filter(|p| p.is_file()).collect(), &[0; 32], None, &FileHasher::default()).unwrap();
        fs::write(&input, "original")?;
        let before = digest();
        fs::write(tmp.path().join("output.o"), "ignored")?;
        assert_eq!(before, digest());
        fs::write(&input, "changed")?;
        assert_ne!(before, digest(), "{path}");
    }
    Ok(())
}

#[test]
fn tests_refused_the_pack_are_named_with_the_reason_and_not_quoted() -> Result<()> {
    let tmp = tempfile::tempdir()?;
    let dir = tmp.path().join("refusals");
    assert!(super::refusals(&dir)?.is_empty(), "no test asked for the pack");
    fs::create_dir(&dir)?;
    for (file, test) in ["agent::loot::opens", "agent::loot::closes"].into_iter().enumerate() {
        let row = evidence::Refusal { test: test.into(), reason: "old game data".into() };
        fs::write(dir.join(file.to_string()), bincode::serialize(&row)?)?;
    }
    let refused = super::refusals(&dir)?;
    assert_eq!(refused, ["loot::closes", "loot::opens"].map(|t| (t.to_owned(), "old game data".to_owned())).into());

    let log = "test loot::opens ... FAILED\ntest sums ... FAILED\n\nfailures:\n\n---- loot::opens stdout ----\nold game data\n\n\
        ---- sums stdout ----\n1 is not 2\n\n---- loot::closes stdout ----\nold game data\n\nfailures:\n    loot::opens\n    sums\n";
    let refused = refused.into_keys().collect();
    let told: Vec<_> = super::told(log, &refused).filter(|l| !l.is_empty()).collect();
    assert_eq!(told, ["test loot::opens ... FAILED", "test sums ... FAILED", "failures:", "---- sums stdout ----", "1 is not 2",
        "failures:", "    loot::opens", "    sums"]);
    Ok(())
}

#[test]
fn records_require_an_absolute_output_and_complete_rows() -> Result<()> {
    let scratch = Scratch::new(std::path::Path::new("target/verify-test-rel"))?;
    let mut cmd = std::process::Command::new("cargo");
    let attached = attach_records(&mut cmd, &scratch)?;
    assert!(attached.is_absolute());
    assert!(cmd.get_envs().any(|(key, value)| key == evidence::DIRECTORY && value == Some(attached.as_os_str())));
    assert!(test_records(&attached).is_err());
    fs::create_dir(&attached)?;
    assert!(test_records(&attached).is_err());
    fs::write(attached.join("partial.bin"), [])?;
    assert!(test_records(&attached).is_err());
    let files = set("addon/SimpleController_Spin/Spin.lua addon/WowCompanion_Agent/Steps.lua");
    let row = evidence::Test {
        name: "agent::load".into(), binary: evidence::Binary::Harness([1; 32]), cpu_ns: 100,
        evidence: evidence::Evidence {
            files: files.iter().map(|p| (p.clone(), evidence::Input::Data([2; 32]))).collect(),
            ..Default::default()
        },
    };
    fs::write(attached.join("partial.bin"), bincode::serialize(&row)?)?;
    let records = test_records(&attached)?;
    assert_eq!(records.len(), 1);
    assert_eq!(records[0].name, row.name);
    assert_eq!(records[0].evidence.files, row.evidence.files);
    Ok(())
}
