//! Player bundle installer: builds `target/companion/wow-companion.exe` via `wc-dev companion`,
//! then installs addons and slots via `wow-companion install` (live-reload safe per `src/install.rs`).
use crate::contain;
use anyhow::{Context, Result, bail};
use std::{path::Path, process::Command};

pub fn run(repo_root: &Path) -> Result<()> {
    println!("Building player companion (`wc-dev companion`)...");
    let mut build = contain::companion(&[])?;
    build.current_dir(repo_root);
    let stats = contain::run(&mut build).context("running wc-dev companion")?;
    if stats.exit_code != Some(0) {
        bail!("wc-dev companion failed with {:?}", stats.exit_code);
    }

    let companion = repo_root.join("target").join("companion").join("wow-companion.exe");
    if !companion.exists() {
        bail!("expected companion binary at {}", companion.display());
    }

    let settings = wow_companion_settings::Settings::load();
    let Some(addons) = settings.get("addons") else {
        bail!("settings.toml has no `addons` folder configured; run wow-companion-setup first");
    };

    println!("Installing addons and slots into {addons}...");
    let status = Command::new(&companion)
        .args(["install", addons])
        .current_dir(repo_root)
        .status()
        .context("running wow-companion install")?;
    if !status.success() {
        bail!("wow-companion install failed with {:?}", status.code());
    }

    println!("Bundle install complete. /reload in WoW (and restart the companion app if running).");
    Ok(())
}
