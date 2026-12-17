//! Whether this wc-dev is built from the sources it was compiled from as they are now. A verdict
//! (impact's selection, lint, verify, coverage) is the rules the binary was built with, so a binary
//! older than any input Cargo compiled it from refuses to judge until it is rebuilt: a checkout
//! merged forward without rebuilding once selected tests by a rule the sources had already
//! replaced. Cargo's own dep-info beside the binary (`wc-dev.d`) is the one list of those inputs.
//! Running, queueing and Cargo judge nothing and stay available.
use anyhow::{Result, bail};
use std::{fs, path::Path, time::SystemTime};

pub fn check() -> Result<()> {
    let exe = std::env::current_exe()?;
    let Ok(info) = fs::read_to_string(exe.with_extension("d")) else {
        return Ok(());
    };
    let built = fs::metadata(&exe)?.modified()?;
    if let Some(input) = newer_input(&info, built) {
        bail!(
            "{} is older than {input}, one of the sources it was built from: rebuild it with ./crates/wc-dev/bootstrap.ps1",
            exe.display()
        );
    }
    Ok(())
}

/// The first input of a dep-info record changed (or gone) since `built`.
fn newer_input(info: &str, built: SystemTime) -> Option<String> {
    let line = info.lines().next()?;
    // the target, then its inputs: a space ends a path unless escaped ("\ ")
    let (_, inputs) = line.split_once(": ")?;
    let mut paths = vec![String::new()];
    let mut chars = inputs.chars().peekable();
    while let Some(c) = chars.next() {
        match c {
            '\\' if chars.peek() == Some(&' ') => paths.last_mut().unwrap().push(chars.next().unwrap()),
            ' ' => paths.push(String::new()),
            _ => paths.last_mut().unwrap().push(c),
        }
    }
    paths.into_iter().filter(|p| !p.is_empty() && !is_orch_input(p)).find(|p| {
        fs::metadata(Path::new(p)).and_then(|m| m.modified()).map_or(true, |t| t > built)
    })
}

/// Orchestration UI/supervisor files (`src/orch/*`, `src/orch.rs`) never change repo check
/// verdicts (`lint`, `verify`, `impact`, `coverage`), so editing them must not mark `wc-dev` stale.
fn is_orch_input(path: &str) -> bool {
    let norm = path.replace('\\', "/");
    norm.ends_with("/src/orch.rs") || norm.contains("/src/orch/")
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Duration;

    #[test]
    fn an_input_changed_after_the_build_or_gone_makes_the_binary_stale() -> Result<()> {
        let dir = std::env::temp_dir().join(format!("wc-dev-fresh-{}", std::process::id()));
        fs::create_dir_all(dir.join("with space"))?;
        let old = dir.join("with space").join("old.rs");
        fs::write(&old, "")?;
        let built = SystemTime::now() + Duration::from_secs(5);
        let record = |extra: &str| format!("exe: {} {extra}\n", old.display().to_string().replace(' ', "\\ "));
        assert_eq!(newer_input(&record(""), built), None, "an input older than the build is fresh");
        let gone = dir.join("gone.rs").display().to_string();
        assert_eq!(newer_input(&record(&gone), built), Some(gone), "an input gone since the build is stale");
        assert!(newer_input(&record(""), SystemTime::UNIX_EPOCH).is_some(), "an input newer than the build is stale");
        fs::remove_file(&old)?;
        fs::remove_dir(dir.join("with space"))?;
        fs::remove_dir(&dir)?;
        Ok(())
    }
}
