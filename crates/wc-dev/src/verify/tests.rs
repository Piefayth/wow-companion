use super::{
    ADDONS, BINARY, CHECKLIST, CLI, DEV, LINT, NAV, PROVE_RESTORE, Plan, SETUP, SHIPPING, Scratch, State, Stats, TESTS, TIMEOUT, TRAVEL,
    WORK_CLOCK, WORKSPACE, WOWSIM_CORE, command, inputs, passed, plan, plan_from_impact,
};
use crate::{contain, graph::Set, queue, source, suites};
use anyhow::{Result, ensure};
use inputs::{Environment, Inputs};
use rayon::prelude::*;
use std::sync::{Barrier, Mutex};
use std::{
    env, fs,
    path::{Path, PathBuf},
};

fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .parent()
        .unwrap()
        .into()
}
fn ids(s: &str) -> Vec<String> {
    s.split_whitespace().map(String::from).collect()
}
fn set(s: &str) -> Set {
    ids(s).into_iter().collect()
}
fn files() -> Vec<String> {
    suites::discover(&root()).unwrap()
}

#[test]
fn coverage_is_never_scheduled() -> Result<()> {
    let all = plan(&ids("all"), &files(), &Set::new(), &[])?;
    for name in all.prepare.into_iter().chain(all.cargo).chain(all.checks.iter().map(String::as_str)) {
        assert!(!name.contains("wc-dev coverage") && !name.contains("cover_lua") && !name.contains("line_hook"));
    }
    let cmd = command("test_luagame.py", Path::new("python"), true, &Environment::new()).unwrap();
    assert!(!format!("{cmd:?}").contains("cover_lua"));
    Ok(())
}

#[test]
fn prove_restore_selection_follows_impact() -> Result<()> {
    let files = files();
    let mut affected = crate::impact::Impact::default();
    affected.files.insert("crates/wowsim-core/src/arena.rs".into());
    affected.tests.insert("tools/test_input_latency.py".into());
    let p = plan_from_impact(&affected, &files, &Set::new(), &[])?;
    assert!(p.checks.contains(&PROVE_RESTORE.into()));
    assert!(p.prepare.contains(&BINARY));

    let mut unrelated = crate::impact::Impact::default();
    unrelated.files.insert("tools/market.py".into());
    unrelated.tests.insert("tools/test_market_price.py".into());
    let p_off = plan_from_impact(&unrelated, &files, &Set::new(), &[])?;
    assert!(!p_off.checks.contains(&PROVE_RESTORE.into()));

    let p_dep = plan_from_impact(&unrelated, &files, &Set::new(), &ids("test_input_latency.py"))?;
    assert!(p_dep.checks.contains(&PROVE_RESTORE.into()));
    assert!(p_dep.prepare.contains(&BINARY));

    let p_direct = plan(&[PROVE_RESTORE.into()], &files, &Set::new(), &[])?;
    assert_eq!(p_direct.checks, [PROVE_RESTORE]);
    assert_eq!(p_direct.prepare, [WORK_CLOCK, BINARY]);

    let cmd = command(PROVE_RESTORE, Path::new("python"), false, &Environment::new()).unwrap();
    let args: Vec<_> = cmd.get_args().map(|a| a.to_string_lossy().into_owned()).collect();
    assert_eq!(args.last().map(String::as_str), Some("--prove-restore"));
    assert!(args[args.len() - 2].ends_with("test_input_latency.py"));
    Ok(())
}

#[test]
fn addon_runtime_inputs() {
    use super::affected_cargo_suites;
    assert_eq!(affected_cargo_suites(&set("tools/channel_traces/seed-204.json")), [WORKSPACE, ADDONS]);
    assert_eq!(affected_cargo_suites(&set("docs/api-1.60.1-signatures.txt")), [ADDONS]);
    for input in ["tools/data_coverage_allow.txt", "tools/luagame_ui.lua"] {
        assert_eq!(affected_cargo_suites(&set(input)), [WORKSPACE, CHECKLIST]);
    }
    for suite in [ADDONS, CHECKLIST, WOWSIM_CORE] {
        assert!(super::cargo_suite_digest(suite).is_none());
    }
}

#[test]
fn inventory_and_ownership() -> Result<()> {
    let files = files();
    assert_eq!(files.len(), 144);
    let registry = suites::registry(&files)?;
    assert_eq!(
        registry["common"],
        set(
            "test_agent_ergonomics.py test_api_surface.py test_game_data.py test_guard.py test_inputs.py test_luagame.py test_plants.py test_repository_paths.py test_requirements.py"
        )
    );
    assert!(registry["nav"].contains("test_plan.py"));
    assert!(
        set("test_auction_safety.py test_bags_full.py test_bags_swap.py test_market_pages.py test_market_planner.py")
            .is_subset(&registry["market"])
    );
    assert!(registry["motion"].contains("test_bags_full.py"));
    let mcp = "agent_panel link_receipts sandbox export jobs stream_channel compendium_providers
        compendium_precompute presence_batch items harvest combatlog crafts farm market_price
        market_scan auctions scans money_words saves errand_kinds errands_route";
    assert_eq!(
        registry["mcp"],
        mcp.split_whitespace().map(|s| format!("test_{s}.py")).collect()
    );
    let private = set("test_arrow_incidents.py");
    let full = plan(&ids("all"), &files, &Set::new(), &[])?;
    assert_eq!(full.excluded, private);
    assert_eq!(full.prepare, [WORK_CLOCK, DEV, BINARY, TRAVEL]);
    assert_eq!(full.cargo, [WORKSPACE, TESTS, SHIPPING, CLI, NAV, SETUP, WOWSIM_CORE]);
    let mut expected: Vec<_> = files.iter().filter(|id| !private.contains(*id)).cloned().collect();
    expected.push(PROVE_RESTORE.into());
    expected.sort();
    expected.push(LINT.into());
    assert_eq!(full.checks, expected);
    assert!(plan(&ids("all"), &files, &private, &[])?.excluded.is_empty());
    for (area, count) in [
        ("common", 0),
        ("compendium", 54),
        ("agent", 39),
        ("nav", 17),
        ("market", 44),
        ("motion", 27),
        ("mcp", 22),
    ] {
        let p = plan(&ids(area), &files, &Set::new(), &[])?;
        assert_eq!(p.checks.len() + p.excluded.len(), count + registry["common"].len() + 1, "{area}");
        let mut expected = &registry[area] | &registry["common"];
        expected.insert(LINT.into());
        assert_eq!(p.checks.into_iter().chain(p.excluded).collect::<Set>(), expected);
        assert_eq!(
            p.prepare,
            match area {
                "nav" => vec![WORK_CLOCK, DEV, BINARY, TRAVEL],
                _ => vec![WORK_CLOCK, DEV, BINARY],
            },
            "{area}"
        );
        assert_eq!(
            p.cargo,
            match area {
                "nav" => vec![WORKSPACE, TESTS, SHIPPING, CLI, NAV, ADDONS, CHECKLIST],
                "compendium" | "motion" => vec![WORKSPACE, TESTS, SHIPPING, CLI, ADDONS, CHECKLIST],
                _ => vec![WORKSPACE, TESTS, SHIPPING, CLI, ADDONS],
            }
        );
    }
    let p = plan(&ids("motion"), &files, &private, &ids("test_plan.py"))?;
    assert!(p.checks.contains(&"test_plan.py".into()));
    assert_eq!(p.prepare, [WORK_CLOCK, DEV, BINARY]);
    assert_eq!(plan(&ids("test_offline_ui.py"), &files, &private, &[])?.prepare, [WORK_CLOCK, BINARY]);
    for name in ["bags", "errands"] {
        let p = plan(&ids(name), &files, &private, &[])?;
        assert!(p.cargo.contains(&CHECKLIST));
        assert!(p.checks.contains(&"test_bags_full.py".into()));
        assert!(p.checks.contains(&"test_errands_route.py".into()));
    }
    let p = plan(&ids("test_nav.py"), &files, &private, &[])?;
    assert_eq!(p.checks, ["test_nav.py"]);
    assert_eq!(suites::seeds(&p.checks[0]), ["300", "71346"]);
    assert_eq!(TIMEOUT, 900);
    assert!(passed(&Stats { exit_code: Some(0), processes: 1, peak_mb: 10.0, cpu_ms: 999_999.0, wall_ms: 999_999.0 }));
    assert!(!passed(&Stats { exit_code: Some(1), processes: 1, peak_mb: 10.0, cpu_ms: 1.0, wall_ms: 1.0 }));
    assert!(!passed(&Stats { exit_code: None, processes: 1, peak_mb: 10.0, cpu_ms: 1.0, wall_ms: 1.0 }));
    Ok(())
}

#[test]
fn invalid_selections() {
    let files = files();
    for areas in [
        "",
        "all all",
        "mot",
        "MOTION",
        "test_missing.py",
        "test_nav.py test_nav.py",
    ] {
        assert!(plan(&ids(areas), &files, &Set::new(), &[]).is_err());
    }
    let mut unknown = files.clone();
    unknown.push("test_new.py".into());
    for list in [
        vec![],
        files[1..].to_vec(),
        [files.clone(), files.clone()].concat(),
        unknown,
        files.iter().map(|s| s.to_uppercase()).collect(),
    ] {
        assert!(suites::registry(&list).is_err());
    }
    for deps in ["nav.py", "test_nav.py test_nav.py"] {
        assert!(plan(&ids("motion"), &files, &Set::new(), &ids(deps)).is_err());
    }
}

#[test]
fn commands_and_shared_preparation() -> Result<()> {
    let py = Path::new("python");
    let empty = Environment::new();
    let lint = command(LINT, py, false, &empty)?;
    assert_eq!(lint.get_program(), "crates/wc-dev/target/release/wc-dev.exe");
    assert_eq!(lint.get_args().collect::<Vec<_>>(), ["lint"]);
    assert_eq!(
        command(DEV, py, false, &empty)?.get_args().collect::<Vec<_>>(),
        [
            "test",
            "--no-fail-fast",
            "--manifest-path",
            "crates/wc-dev/Cargo.toml",
            "--release",
            "--locked",
            "--quiet",
            "--no-run"
        ]
    );
    for (prepare, checks, blocked) in [
        (vec![DEV], vec![LINT], vec![LINT, TESTS, SHIPPING, CLI]),
        (
            vec![BINARY, TRAVEL],
            vec!["test_fullstack_sim.py", "independent"],
            vec![NAV, "test_fullstack_sim.py"],
        ),
    ] {
        let p = Plan {
            prepare,
            checks: checks.into_iter().map(String::from).collect(),
            cargo: vec![WORKSPACE, TESTS, SHIPPING, CLI, NAV, SETUP],
            excluded: Set::new(),
        };
        let calls = Mutex::new(Vec::new());
        let result = p.schedule(2, |name| {
            calls.lock().unwrap().push(name.to_owned());
            if p.prepare.contains(&name) {
                State::Fail
            } else {
                State::Ok
            }
        })?;
        let mut expected = Vec::new();
        for &prep in &p.prepare {
            if prep == TRAVEL && p.prepare.contains(&BINARY) {
                assert_eq!(result[TRAVEL], State::Blocked);
                continue;
            }
            expected.push(prep);
        }
        expected.extend(p.cargo.iter().filter(|name| !blocked.contains(name)));
        if p.prepare.contains(&TRAVEL) {
            expected.push("independent")
        }
        assert_eq!(calls.into_inner().unwrap(), expected);
        for id in blocked {
            assert_eq!(result[id], State::Blocked)
        }
    }
    // Without the measured VM's library no Python check runs; Lint and Cargo still do.
    let p = Plan {
        prepare: vec![WORK_CLOCK],
        checks: vec!["test_a.py".into(), PROVE_RESTORE.into(), LINT.into()],
        cargo: vec![WORKSPACE],
        excluded: Set::new(),
    };
    let calls = Mutex::new(Vec::new());
    let result = p.schedule(2, |name| {
        calls.lock().unwrap().push(name.to_owned());
        if name == WORK_CLOCK { State::Fail } else { State::Ok }
    })?;
    assert_eq!(calls.into_inner().unwrap(), [WORK_CLOCK, WORKSPACE, LINT]);
    assert_eq!(result["test_a.py"], State::Blocked);
    assert_eq!(result[PROVE_RESTORE], State::Blocked);
    Ok(())
}

#[test]
fn changed_paths_defaults_to_shared_merge_base_and_plans_from_impact() -> Result<()> {
    let tmp = Scratch::new(&env::temp_dir())?;
    let git = |args: &[&str]| source::git_at(&tmp.0, args);
    git(&["init", "-q"])?;
    let tools = tmp.0.join("tools");
    fs::create_dir(&tools)?;
    fs::write(tools.join("preview.py"), "")?;
    fs::write(tools.join("market.py"), "")?;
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
    let (_base, committed_paths) = suites::changed_paths(&tmp.0, None)?;
    assert_eq!(committed_paths, set("CLAUDE.md"));

    // Explicit --base HEAD sees only working-tree / index edits.
    git(&["mv", "tools/preview.py", "tools/harness_arrow.py"])?;
    fs::remove_file(tools.join("market.py"))?;
    fs::write(tools.join("spells_pack.py"), "")?;
    let (_head, paths) = suites::changed_paths(&tmp.0, Some("HEAD"))?;
    assert_eq!(
        paths,
        set("tools/preview.py tools/market.py tools/harness_arrow.py tools/spells_pack.py")
    );

    // plan_from_impact selects only affected Python suites and only the Cargo crates whose static
    // inputs actually changed (never running unrelated `wc-nav`, `setup`, or `wc-dev` suites).
    let mut doc_impact = crate::impact::Impact::default();
    doc_impact.files.insert("docs/history.md".into());
    doc_impact.tests.insert("tools/test_repository_paths.py".into());
    doc_impact.tests.insert("tools/test_agent_ergonomics.py".into());
    let doc_plan = plan_from_impact(&doc_impact, &files(), &Set::new(), &[])?;
    assert!(doc_plan.cargo.is_empty(), "doc edit should not trigger unrelated Cargo suites: {:?}", doc_plan.cargo);
    assert_eq!(
        doc_plan.checks,
        vec![
            "test_agent_ergonomics.py".to_owned(),
            "test_repository_paths.py".to_owned(),
            LINT.to_owned(),
        ]
    );

    // Adding a Rust test under crates/wowsim-core/tests/ runs ONLY wowsim-core + lint (no wc-nav/setup/workspace).
    let mut sim_test_impact = crate::impact::Impact::default();
    sim_test_impact.files.insert("crates/wowsim-core/tests/checklist.rs".into());
    let sim_test_plan = plan_from_impact(&sim_test_impact, &files(), &Set::new(), &[])?;
    assert_eq!(sim_test_plan.cargo, vec![WOWSIM_CORE]);

    // Editing crates/wc-nav/ selects NAV without SETUP or WOWSIM_CORE.
    let mut nav_impact = crate::impact::Impact::default();
    nav_impact.files.insert("crates/wc-nav/src/lib.rs".into());
    let nav_plan = plan_from_impact(&nav_impact, &files(), &Set::new(), &[])?;
    assert_eq!(nav_plan.cargo, vec![NAV]);

    // An unmapped new suite file (not yet in suites::AREAS) is selected by plan_from_impact, never refused.
    let mut files_with_new = files();
    files_with_new.push("test_zz_probe.py".into());
    let mut new_suite_impact = crate::impact::Impact::default();
    new_suite_impact.files.insert("tools/test_zz_probe.py".into());
    new_suite_impact.tests.insert("tools/test_zz_probe.py".into());
    let new_suite_plan = plan_from_impact(&new_suite_impact, &files_with_new, &Set::new(), &[])?;
    assert!(new_suite_plan.checks.contains(&"test_zz_probe.py".to_owned()));
    assert_eq!(new_suite_plan.cargo, vec![WORKSPACE]);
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
fn no_imports_of_runnable_tests() -> Result<()> {
    for example in [
        "import a, test_b as b",
        "from . import test_b",
        "from tools.nav.test_b import x",
    ] {
        assert!(crate::python::imports_suite(example, "example")?)
    }
    let paths = source::git_at(
        &root(),
        &[
            "ls-files",
            "-z",
            "--cached",
            "--others",
            "--exclude-standard",
            "--",
            "*.py",
        ],
    )?;
    paths
        .split_terminator('\0')
        .collect::<Vec<_>>()
        .par_iter()
        .try_for_each(|p| -> Result<()> {
            let path = root().join(p);
            if path.is_file() {
                ensure!(
                    !crate::python::imports_suite(&source::read(path)?, p)?,
                    "{p} imports a runnable test"
                )
            }
            Ok(())
        })
}

fn record(script: &Path, env: &Environment) -> Result<Inputs> {
    let folder = Scratch::new(&env::temp_dir())?;
    let mut cmd = command(script.to_str().unwrap(), &which::which("python")?, true, env)?;
    cmd.current_dir(root()).env("WC_INPUTS", &folder.0);
    let stats = contain::run(&mut cmd, 10)?;
    ensure!(stats.exit_code == Some(0), "fixture failed: {stats:?}");
    inputs::fingerprints(&folder.0, stats.processes)
}

#[test]
fn verify_cargo_resolves_compile_cache_once_against_final_env() -> Result<()> {
    let tmp = Scratch::new(&env::temp_dir())?;
    fs::write(tmp.0.join("sccache.cmd"), "@echo off\r\n")?;
    let py = Path::new("python");
    let envs_of = |env: &Environment| -> Result<std::collections::HashMap<String, String>> {
        let (cmd, resolutions) = contain::count_cache_resolutions(|| command(DEV, py, false, env).unwrap());
        assert_eq!(resolutions, 1, "verify cargo must resolve compile cache exactly once");
        Ok(cmd
            .get_envs()
            .filter_map(|(k, v)| Some((k.to_string_lossy().into_owned(), v?.to_string_lossy().into_owned())))
            .collect())
    };

    let mut with_cache = Environment::new();
    with_cache.insert("PATH".into(), tmp.0.to_string_lossy().into_owned());
    with_cache.insert("SYSTEMDRIVE".into(), "Z:".into());
    let active = envs_of(&with_cache)?;
    assert!(active["RUSTC_WRAPPER"].to_ascii_lowercase().ends_with("sccache.cmd"));
    assert!(active["SCCACHE_DIR"].ends_with(r":\wc-sccache"));
    assert_eq!(active["CARGO_INCREMENTAL"], "0");

    let mut without_cache = Environment::new();
    without_cache.insert("PATH".into(), String::new());
    let none = envs_of(&without_cache)?;
    assert!(!none.contains_key("RUSTC_WRAPPER"));
    assert!(!none.contains_key("SCCACHE_DIR"));
    assert!(!none.contains_key("CARGO_INCREMENTAL"));

    let mut opted_out = with_cache.clone();
    opted_out.insert("RUSTC_WRAPPER".into(), String::new());
    let off = envs_of(&opted_out)?;
    assert_eq!(off["RUSTC_WRAPPER"], "");
    assert!(!off.contains_key("SCCACHE_DIR"));
    assert!(!off.contains_key("CARGO_INCREMENTAL"));
    Ok(())
}

#[test]
fn verify_environment_matches_jobserver_makeflags_for_cache_reuse() -> Result<()> {
    let tmp = Scratch::new(&env::temp_dir())?;
    let mut env = inputs::environment()?;
    let default_makeflags = env
        .get(queue::CARGO_MAKEFLAGS_ENV)
        .expect("verify environment must populate CARGO_MAKEFLAGS")
        .clone();
    assert!(
        default_makeflags.starts_with("--jobserver-auth=Global\\") && default_makeflags.ends_with("-jobserver"),
        "unexpected default CARGO_MAKEFLAGS: {default_makeflags}"
    );

    let ns = format!("wc-dev-verify-js-{}", std::process::id());
    env.insert("WC_DEV_QUEUE".into(), ns.clone());
    let expected = format!("--jobserver-auth=Global\\{ns}-jobserver");
    env.insert(queue::CARGO_MAKEFLAGS_ENV.into(), expected.clone());

    let probe = tmp.0.join("probe_js.py");
    fs::write(
        &probe,
        format!(
            "import os\n\
             assert os.environ['CARGO_MAKEFLAGS'] == {expected:?}\n\
             _ = dict(os.environ)\n"
        ),
    )?;
    let recorded = record(&probe, &env)?;
    let changed: Vec<_> = recorded
        .iter()
        .filter(|(k, v)| !inputs::unchanged(&Inputs::from([(k.to_string(), v.to_string())]), &env))
        .collect();
    assert!(
        inputs::unchanged(&recorded, &env),
        "recorded E/E* inputs must match verify environment when CARGO_MAKEFLAGS is injected; changed={changed:?}"
    );
    Ok(())
}

#[test]
fn exact_inputs_and_invalidation() -> Result<()> {
    let tmp = Scratch::new(&env::temp_dir())?;
    let base = &tmp.0;
    for dir in ["first", "second", "listed"] {
        fs::create_dir(base.join(dir))?
    }
    for f in [
        "a.txt",
        "b.txt",
        "shared.txt",
        "listed/x.txt",
        "first/README",
        "second/helper_a.py",
    ] {
        fs::write(base.join(f), "1")?;
    }
    let mut env = inputs::environment()?;
    env.insert("WC_TEST_INPUTS_VAR".into(), "one".into());
    let mut entries = Vec::new();
    for (name, extra) in [
        (
            "a",
            r#"
import helper_a, winreg, subprocess
os.environ.get('WC_TEST_INPUTS_VAR')
with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, r'SOFTWARE\Microsoft\Windows NT\CurrentVersion') as key:
    winreg.QueryValueEx(key,'CurrentBuild')
os.environ['WC_TEST_INPUTS_SET']='mine'
open(c+'/made.txt','w').write('mine')
open(c+'/made.txt').read()
subprocess.run([sys.executable,'-I','-c',"import os,sys; os.environ['WC_TEST_INPUTS_SET']; p=sys.argv[1]; open(p,'w').close(); open(p).read()",c+'/own.txt'],check=True)
"#,
        ),
        ("b", "os.listdir(c+'/listed')"),
    ] {
        let path = base.join(format!("{name}.py"));
        fs::write(
            &path,
            format!(
                r#"import os, sys
c=os.path.dirname(__file__)
sys.path[:0]=[c+'/first', c+'/second']
open(c+'/{name}.txt').read()
open(c+'/shared.txt').read()
{extra}
"#
            ),
        )?;
        entries.push(record(&path, &env)?);
    }
    assert!(
        entries[0]
            .keys()
            .any(|k| k.starts_with("R ") && k.ends_with("CurrentBuild"))
    );
    assert!(
        !entries[0]
            .keys()
            .any(|k| k.ends_with("made.txt") || k.ends_with("own.txt") || k == "E WC_TEST_INPUTS_SET")
    );
    let rerun = |env: &Environment| {
        entries
            .iter()
            .map(|entry| !inputs::unchanged(entry, env))
            .collect::<Vec<_>>()
    };
    assert_eq!(rerun(&env), [false, false]);
    for (name, want) in [
        ("a.txt", [true, false]),
        ("b.txt", [false, true]),
        ("shared.txt", [true, true]),
        ("listed/new", [false, true]),
        ("first/helper_a.py", [true, false]),
        ("first/unrelated.py", [false, false]),
        ("a.py", [true, false]),
    ] {
        let path = base.join(name);
        let before = fs::read(&path).ok();
        fs::write(&path, "2")?;
        assert_eq!(rerun(&env), want, "{name}");
        match before {
            Some(data) => fs::write(&path, data)?,
            None => fs::remove_file(&path)?,
        }
        assert_eq!(rerun(&env), [false, false], "reverted {name}");
    }
    env.insert("WC_TEST_INPUTS_VAR".into(), "two".into());
    assert_eq!(rerun(&env), [true, false]);
    Ok(())
}

#[test]
fn unobserved_processes_invalidate_the_result() -> Result<()> {
    let tmp = Scratch::new(&env::temp_dir())?;
    let path = tmp.0.join("stranger.py");
    for body in [
        "subprocess.run(['cmd','/c','exit 0'],check=True)",
        r#"subprocess.run(subprocess.list2cmdline([sys.executable,'-I','-c',"import sys; sys.path.insert(0,'tools'); import guard"]),check=True)"#,
    ] {
        fs::write(&path, format!("import sys,subprocess\n{body}"))?;
        assert!(
            record(&path, &inputs::environment()?)
                .unwrap_err()
                .to_string()
                .contains("unrecorded")
        );
    }
    Ok(())
}
