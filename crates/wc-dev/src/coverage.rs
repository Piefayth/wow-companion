//! On-demand coverage of a native addon reload.
mod bytecode;
mod probes;
mod report;

use crate::{contain, source};
use anyhow::{Result, ensure};
use std::{
    fs,
    num::NonZeroUsize,
    os::windows::fs::OpenOptionsExt,
    path::{Path, PathBuf},
    process::Command,
};

#[derive(clap::Subcommand)]
pub enum Action {
    /// Record and report addon line and behaviour coverage.
    Run,
    /// Collect evidence without rendering reports.
    Record {
        /// Concurrent build jobs.
        #[arg(long)]
        jobs: Option<NonZeroUsize>,
    },
    /// Regenerate reports from the most recent recording.
    Report,
}
fn player_addons() -> Result<PathBuf> {
    let base = if Path::new("player").is_dir() {
        PathBuf::from("player")
    } else {
        source::checkout()?.join("player")
    };
    Ok(base.join("addons"))
}

pub fn execute(action: Action) -> Result<bool> {
    let root = std::path::absolute("target/coverage")?;
    fs::create_dir_all(&root)?;
    let _lock = fs::File::options()
        .create(true)
        .write(true)
        .share_mode(0)
        .open(root.join("lock"))?;
    let jobs = match action {
        Action::Report => return report::write(&root),
        Action::Record { jobs } => jobs,
        Action::Run => None,
    };
    for command in [
        "build --release --locked --manifest-path crates/wc-dev/Cargo.toml --example line_hook",
        "build --release --locked --manifest-path crates/wowsim-core/Cargo.toml --bin wowsim",
        "build --locked --bin wow-companion",
    ] {
        let mut args: Vec<_> = command.split_whitespace().map(String::from).collect();
        if let Some(n) = jobs {
            args.push(format!("--jobs={n}"))
        }
        let mut build = contain::cargo(&args)?;
        ensure!(
            contain::run(&mut build, contain::DEFAULT_TIMEOUT)?.exit_code == Some(0),
            "{command} failed"
        )
    }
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
    let size = bytecode::prepare(&root, &player_addons()?)?;
    let mut cmd = Command::new("crates/wowsim-core/target/release/wowsim.exe");
    cmd.args([TEST, "--repo", "--open"])
        .env("WC_COVERAGE", &dir)
        .env("WC_COVERAGE_ROOT", &root)
        .env("WC_COVERAGE_SOURCE", fs::canonicalize(".")?)
        .env(
            "WC_COVERAGE_HOOK",
            std::path::absolute("crates/wc-dev/target/release/examples/line_hook.dll")?,
        )
        .env("WC_COVERAGE_SIZE", size.to_string())
        .env("WC_COVERAGE_PROBES", "1")
        .env(
            "WOW_COMPANION_EXE",
            std::path::absolute("target/debug/wow-companion.exe")?,
        );
    let stats = contain::run(&mut cmd, contain::DEFAULT_TIMEOUT)?;
    fs::write(dir.join("stats.json"), serde_json::to_vec(&stats)?)?;
    if matches!(action, Action::Run) {
        report::write(&root)
    } else {
        Ok(stats.exit_code == Some(0))
    }
}
