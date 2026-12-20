//! Cargo dep-info paths are relative to the producing workspace, including examples.
//! A stale wc-dev must never select checks or issue verdicts.
use anyhow::{Context, Result, bail};
use std::{fs, path::{Path, PathBuf}, time::SystemTime};

/// A Makefile rule as Cargo writes dep-info: `targets: inputs`, spaces in paths escaped.
pub fn parse_dep_info(text: &str) -> Result<(Vec<PathBuf>, Vec<PathBuf>)> {
    let line = text.lines().next().unwrap_or_default();
    let split = line.find(": ").context("malformed dep-info")?;
    let words = |s: &str| -> Vec<PathBuf> {
        let mut out = Vec::new();
        let mut word = String::new();
        let mut chars = s.chars().peekable();
        while let Some(c) = chars.next() {
            match c {
                '\\' if chars.peek() == Some(&' ') => word.push(chars.next().unwrap()),
                ' ' => out.extend((!word.is_empty()).then(|| PathBuf::from(std::mem::take(&mut word)))),
                _ => word.push(c),
            }
        }
        out.extend((!word.is_empty()).then(|| PathBuf::from(word)));
        out
    };
    Ok((words(&line[..split]), words(&line[split + 2..])))
}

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
        let src = dir.join("examples/stack_test.rs");
        let absolute = dir.join("with space.rs");
        let manifest = dir.join("Cargo.toml");
        let exe = dir.join("target/release/examples/stack_test.exe");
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
        fs::write(&dep, format!(r"{}: examples\stack_test.rs {}", dep.display(),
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
