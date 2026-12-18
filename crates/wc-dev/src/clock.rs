//! Build the standalone simulator's instruction clock on demand.
use crate::contain;
use anyhow::{Result, ensure};
use std::{env::consts, path::PathBuf};

pub fn build() -> Result<PathBuf> {
    let args = [
        "build", "--manifest-path", "crates/wc-dev/Cargo.toml", "--release",
        "--locked", "--quiet", "--example", "work_clock",
    ].map(String::from);
    let stats = contain::run(&mut contain::cargo(&args)?, contain::DEFAULT_TIMEOUT)?;
    ensure!(stats.exit_code == Some(0), "work_clock build failed");
    Ok(std::path::absolute(format!(
        "crates/wc-dev/target/release/examples/{}work_clock{}",
        consts::DLL_PREFIX, consts::DLL_SUFFIX
    ))?)
}
