//! On-demand coverage of a native addon reload.
pub(crate) mod bytecode;
mod probes;
mod report;

pub(crate) use probes::SOURCES as PROBE_SOURCES;

use crate::contain;
use anyhow::{Result, ensure};
use std::{
    fs,
    os::windows::fs::OpenOptionsExt,
    process::Command,
};

#[derive(clap::Subcommand)]
pub enum Action {
    /// Record and report addon line and behaviour coverage.
    Run,
    /// Collect evidence without rendering reports.
    Record,
    /// Regenerate reports from the most recent recording.
    Report,
}

pub fn execute(action: Action) -> Result<bool> {
    let root = std::path::absolute("target/coverage")?;
    fs::create_dir_all(&root)?;
    let _lock = fs::File::options()
        .create(true)
        .write(true)
        .share_mode(0)
        .open(root.join("lock"))?;
    if matches!(action, Action::Report) {
        return report::write(&root);
    }
    let build_cmd = "build --release --locked --manifest-path crates/wowsim-core/Cargo.toml --bin wowsim";
    let args: Vec<_> = build_cmd.split_whitespace().map(String::from).collect();
    let mut build = contain::cargo(&args)?;
    ensure!(
        contain::run(&mut build)?.exit_code == Some(0),
        "{build_cmd} failed"
    );
    const TEST: &str = "load-all";
    for file in [
        "coverage.txt",
        "behaviour.tsv",
        "lines.tsv",
        "functions.txt",
    ] {
        let path = root.join(file);
        if path.exists() {
            fs::remove_file(path)?
        }
    }
    let dir = root.join("traces").join(TEST);
    if dir.exists() {
        fs::remove_dir_all(&dir)?
    }
    fs::create_dir_all(&dir)?;
    fs::write(root.join("tests.json"), serde_json::to_vec(&[TEST])?)?;
    let size = bytecode::prepare(&root)?;
    let mut cmd = Command::new("crates/wowsim-core/target/release/wowsim.exe");
    cmd.args([TEST, "--repo", "--open"])
        .env("WC_COVERAGE", &dir)
        .env("WC_COVERAGE_ROOT", &root)
        .env("WC_COVERAGE_SOURCE", fs::canonicalize(".")?)
        .env("WC_COVERAGE_SIZE", size.to_string())
        .env("WC_COVERAGE_PROBES", "1");
    let stats = contain::run_on_ticket(&mut cmd)?;
    fs::write(dir.join("stats.json"), serde_json::to_vec(&stats)?)?;
    if matches!(action, Action::Run) {
        report::write(&root)
    } else {
        Ok(stats.exit_code == Some(0))
    }
}
