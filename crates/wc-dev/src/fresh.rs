//! Cargo dep-info paths are relative to the producing workspace.
//! A stale wc-dev must never select checks or issue verdicts.
use crate::cargo_inputs::parse_dep_info;
use anyhow::{Result, bail};
use std::{fs, path::{Path, PathBuf}, time::SystemTime};

pub fn inputs(dir: &Path, info: &str) -> Result<Vec<PathBuf>> {
    let (_, paths) = parse_dep_info(info)?;
    anyhow::ensure!(!paths.is_empty(), "empty dep-info");
    Ok(paths.into_iter().map(|p| dir.join(p)).collect())
}

pub fn check() -> Result<()> {
    let exe = std::env::current_exe()?;
    let Ok(info) = fs::read_to_string(exe.with_extension("d")) else {
        return Ok(());
    };
    let built = fs::metadata(&exe)?.modified()?;
    if let Some(input) = newer_input(inputs(Path::new(env!("CARGO_MANIFEST_DIR")), &info)?, built) {
        bail!(
            "{} is older than {}, one of the sources it was built from: rebuild it with ./crates/wc-dev/bootstrap.ps1",
            exe.display(), input.display()
        );
    }
    Ok(())
}

pub fn binary_fresh(exe: &Path, dir: &Path, extra: &[PathBuf]) -> bool {
    let Ok(built) = fs::metadata(exe).and_then(|m| m.modified()) else {
        return false;
    };
    let Ok(info) = fs::read_to_string(exe.with_extension("d")) else {
        return false;
    };
    let Ok(mut paths) = inputs(dir, &info) else { return false };
    paths.extend_from_slice(extra);
    newer_input(paths, built).is_none()
}

fn newer_input(paths: Vec<PathBuf>, built: SystemTime) -> Option<PathBuf> {
    paths.into_iter().find(|p| {
        fs::metadata(p).and_then(|m| m.modified()).map_or(true, |t| t > built)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn binary_fresh_tracks_dep_info_and_extra_manifests() -> Result<()> {
        let tmp = tempfile::tempdir()?;
        let dir = tmp.path();
        let src = dir.join("src/main.rs");
        let absolute = dir.join("with space.rs");
        let manifest = dir.join("Cargo.toml");
        let exe = dir.join(crate::suites::COMPANION_PATH);
        fs::create_dir_all(src.parent().unwrap())?;
        fs::create_dir_all(exe.parent().unwrap())?;
        for p in [&src, &absolute, &manifest, &exe] {
            fs::write(p, "")?;
        }
        let dep = exe.with_extension("d");
        let fresh = || binary_fresh(&exe, dir, std::slice::from_ref(&manifest));
        assert!(!fresh());
        fs::write(&dep, "malformed")?;
        assert!(!fresh());
        fs::write(&dep, format!(r"{}: src\main.rs {}", dep.display(),
            absolute.display().to_string().replace(' ', "\\ ")))?;
        assert!(fresh());
        let built = fs::metadata(&exe)?.modified()?;
        for p in [&src, &absolute, &manifest] {
            let file = fs::File::options().write(true).open(p)?;
            file.set_modified(built + std::time::Duration::from_secs(1))?;
            assert!(!fresh(), "newer {}", p.display());
            file.set_modified(built)?;
            assert!(fresh());
            drop(file);
            fs::remove_file(p)?;
            assert!(!fresh(), "missing {}", p.display());
            fs::File::create(p)?.set_modified(built)?;
        }
        Ok(())
    }
}
