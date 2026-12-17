//! The measured Lupa VM's native library (examples/work_clock.rs): how it is built and where it
//! lands. verify prepares it once, coverage builds it, and Python asks `wc-dev work-clock`.
use crate::contain;
use anyhow::{Result, ensure};
use std::{env::consts, path::PathBuf};

pub const BUILD: &str =
    "cargo build --manifest-path crates/wc-dev/Cargo.toml --release --locked --quiet --example work_clock";

/// Where BUILD puts the library, from the checkout root.
pub fn library() -> Result<PathBuf> {
    let name = format!("{}work_clock{}", consts::DLL_PREFIX, consts::DLL_SUFFIX);
    Ok(std::path::absolute("crates/wc-dev/target/release/examples")?.join(name))
}

/// Build the library and give its path.
pub fn build() -> Result<PathBuf> {
    let args: Vec<String> = BUILD.split_whitespace().skip(1).map(String::from).collect();
    let stats = contain::run(&mut contain::cargo(&args), contain::DEFAULT_TIMEOUT)?;
    ensure!(stats.exit_code == Some(0), "work_clock build failed");
    library()
}
