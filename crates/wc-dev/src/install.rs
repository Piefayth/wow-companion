//! Atomic closed-game bundle installer (`D001`):
//! Checks WoW is closed (unless `--allow-live`), builds the player's companion via
//! `wc-dev companion`, and installs addons/slots via `target/companion/wow-companion.exe install`.
use anyhow::{Context, Result, bail};
use std::{path::Path, process::Command};

pub fn run(repo_root: &Path, wc_dev_exe: &Path, allow_live: bool) -> Result<()> {
    if !allow_live && wow_running() {
        bail!(
            "Wow.exe is running. Close WoW first (D001: message-format/bundle installs run with WoW closed), or pass --allow-live."
        );
    }

    println!("Building player companion (`wc-dev companion`)...");
    let status = Command::new(wc_dev_exe)
        .arg("companion")
        .current_dir(repo_root)
        .status()
        .context("running wc-dev companion")?;
    if !status.success() {
        bail!("wc-dev companion failed with {:?}", status.code());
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

    println!("Bundle install complete. Start WoW (and run `wow-companion restart` if daemon was running).");
    Ok(())
}

fn wow_running() -> bool {
    let Ok(out) = Command::new("tasklist")
        .args(["/FI", "IMAGENAME eq Wow.exe", "/NH"])
        .output()
    else {
        return false;
    };
    String::from_utf8_lossy(&out.stdout)
        .to_ascii_lowercase()
        .contains("wow.exe")
}
