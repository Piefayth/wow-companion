//! Player bundle installer: builds `target/companion/wow-companion.exe` via `wc-dev companion`,
//! then installs addons and slots via `wow-companion install` (live-reload safe per `src/install.rs`)
//! and asks the running companion and watcher to move to that build via `wow-companion restart`.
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
    deliver(&companion, addons, repo_root)?;
    println!("Bundle install complete. /reload in WoW.");
    Ok(())
}

/// A failed install asks for no restart.
fn deliver(companion: &Path, addons: &str, repo_root: &Path) -> Result<()> {
    for args in [&["install", addons][..], &["restart"]] {
        let status = Command::new(companion)
            .args(args)
            .current_dir(repo_root)
            .status()
            .with_context(|| format!("running wow-companion {}", args[0]))?;
        if !status.success() {
            bail!("wow-companion {} failed with {:?}", args[0], status.code());
        }
    }
    Ok(())
}

#[cfg(all(test, windows))]
#[test]
fn only_a_successful_install_asks_for_the_restart() {
    let dir = tempfile::tempdir().unwrap();
    let companion = dir.path().join("wow-companion.cmd");
    let calls = dir.path().join("calls");
    for (code, expected) in [(1, "install AddOns\n"), (0, "install AddOns\nrestart\n")] {
        std::fs::write(&companion, format!("@echo %*>>calls\r\n@exit /b {code}\r\n")).unwrap();
        assert_eq!(deliver(&companion, "AddOns", dir.path()).is_ok(), code == 0);
        assert_eq!(std::fs::read_to_string(&calls).unwrap().replace("\r\n", "\n").replace('"', ""), expected);
        std::fs::remove_file(&calls).unwrap();
    }
}
