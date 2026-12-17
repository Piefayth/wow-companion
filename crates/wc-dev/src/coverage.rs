//! On demand only. Never run by tests, verify (including changed), CI or release.
//! One private directory per test file, inherited by all its Python and native children.
mod bytecode;
mod probes;
mod report;

use crate::{contain, graph, python, source, verify::suites};
use anyhow::{Result, ensure};
use std::{fs, os::windows::fs::OpenOptionsExt, path::Path, process::Command, time::Instant};

#[derive(clap::Subcommand)]
pub enum Action {
    /// Record both reports. Default to every Lua-driving suite and the offline reload.
    Run { tests: Vec<String> },
    /// Rebuild both views from the last recording without running tests.
    Report,
}

fn tests(requested: Vec<String>, player: &Path) -> Result<Vec<String>> {
    let mut files = suites::discover(Path::new("."))?;
    files.push("load_all.py".into());
    if !requested.is_empty() {
        let mut selected = Vec::new();
        for name in requested {
            let id = name.replace('\\', "/");
            let id = id.strip_prefix("tools/").unwrap_or(&id).to_owned();
            ensure!(
                files.contains(&id) && !selected.contains(&id),
                "unknown or repeated test: {id}"
            );
            selected.push(id);
        }
        return Ok(selected);
    }
    let mut tools = python::scan()?;
    tools.lua.insert("wowsim/native".into());
    files.retain(|id| {
        !suites::PRIVATE
            .iter()
            .any(|&(test, file)| id == test && !player.join("WowCompanion_Preferences").join(file).is_file())
            && !graph::closure(&tools.graph, id.trim_end_matches(".py")).is_disjoint(&tools.lua)
    });
    files.sort_by_key(|id| std::cmp::Reverse(suites::budget(id)));
    Ok(files)
}

pub fn execute(action: Action) -> Result<bool> {
    let root = std::path::absolute("target/coverage")?;
    fs::create_dir_all(&root)?;
    let _lock = fs::File::options()
        .create(true)
        .write(true)
        .share_mode(0)
        .open(root.join("lock"))?;
    let Action::Run { tests: requested } = action else {
        return report::write(&root);
    };
    let player = source::checkout()?.join("player/addons");
    let tests = tests(requested, &player)?;
    let start = Instant::now();
    for file in ["coverage.txt", "behaviour.tsv", "lines.tsv", "functions.txt"] {
        let path = root.join(file);
        if path.exists() {
            fs::remove_file(path)?;
        }
    }
    let traces = root.join("traces");
    if traces.exists() {
        fs::remove_dir_all(&traces)?;
    }
    fs::create_dir(&traces)?;
    fs::write(root.join("tests.json"), serde_json::to_vec(&tests)?)?;
    let mut build = contain::cargo(
        &"build --locked --release --manifest-path crates/wc-dev/Cargo.toml --example line_hook"
            .split_whitespace()
            .map(String::from)
            .collect::<Vec<_>>(),
    );
    ensure!(
        contain::run(&mut build, contain::DEFAULT_TIMEOUT)?.exit_code == Some(0),
        "line hook build failed"
    );
    let hook = std::path::absolute("crates/wc-dev/target/release/examples/line_hook.dll")?;
    let python = which::which("python")?;
    let mut fixtures = Command::new(&python);
    fixtures
        .args([
            "-I",
            "-c",
            "import sys,os; sys.path.insert(0,os.path.abspath('tools')); import guard; guard.run()",
            "tools/cover_lua.py",
        ])
        .arg(root.join("forced.json"));
    ensure!(
        contain::run(&mut fixtures, contain::DEFAULT_TIMEOUT)?.exit_code == Some(0),
        "forced yield fixture failed"
    );
    let size = bytecode::prepare(&root, &player)?;
    let mut passed = true;
    for id in &tests {
        let dir = traces.join(id);
        fs::create_dir_all(&dir)?;
        let log = fs::File::create(dir.join("output.txt"))?;
        let mut cmd = Command::new(&python);
        cmd.args(["-I", "-c", "import sys,os; sys.path.insert(0,os.path.abspath('tools')); import cover_lua; cover_lua.start(); import guard; guard.run()"])
            .arg(Path::new("tools").join(id))
            .args(suites::seeds(id))
            .env("WC_COVERAGE", &dir)
            .env("WC_COVERAGE_ROOT", &root)
            .env("WC_COVERAGE_HOOK", &hook)
            .env("WC_COVERAGE_SIZE", size.to_string())
            .stdout(log.try_clone()?).stderr(log);
        if id == "load_all.py" {
            cmd.args(["--repo", "--open"]);
        }
        let stats = contain::run(&mut cmd, contain::DEFAULT_TIMEOUT)?;
        fs::write(dir.join("stats.json"), serde_json::to_vec(&stats)?)?;
        let ok = stats.exit_code == Some(0);
        passed &= ok;
        println!(
            "{} {id} {:.2}s ({} processes)",
            if ok { "ok" } else { "FAIL" },
            stats.wall_ms / 1000.,
            stats.processes
        );
    }
    println!("{} tests in {:.2}s", tests.len(), start.elapsed().as_secs_f64());
    Ok(passed)
}
