//! Git as the jobs use it: reusable worktree slots, syncing a branch with base, and landing.
use anyhow::{Context, Result, bail};
use std::{
    fs,
    path::{Path, PathBuf},
    process::Command,
};

pub fn git(dir: &Path, args: &[&str]) -> Result<String> {
    let out = Command::new("git")
        .args(args)
        .current_dir(dir)
        .output()
        .with_context(|| format!("running git {} in {}", args.join(" "), dir.display()))?;
    if !out.status.success() {
        bail!(
            "git {} failed in {}:\n{}{}",
            args.join(" "),
            dir.display(),
            String::from_utf8_lossy(&out.stdout).trim(),
            String::from_utf8_lossy(&out.stderr).trim()
        );
    }
    Ok(String::from_utf8_lossy(&out.stdout).trim().to_string())
}

pub fn git_ok(dir: &Path, args: &[&str]) -> bool {
    Command::new("git").args(args).current_dir(dir).output().is_ok_and(|o| o.status.success())
}

pub fn rev(dir: &Path, what: &str) -> Result<String> {
    git(dir, &["rev-parse", what])
}

/// A clean worktree at `pool/slot`, on `branch` (created from `base` when new), or detached at
/// `base` when `branch` is `None`. Build outputs survive so the next build stays warm.
pub fn prepare(repo: &Path, pool: &Path, slot: &str, base: &str, branch: Option<&str>) -> Result<PathBuf> {
    fs::create_dir_all(pool)?;
    let dir = pool.join(slot);
    if !dir.join(".git").exists() {
        if dir.exists() {
            fs::remove_dir_all(&dir)?;
        }
        git(repo, &["worktree", "add", "--detach", &dir.to_string_lossy(), base])?;
    }
    clean(&dir)?;
    match branch {
        None => git(&dir, &["checkout", "-q", "--detach", base])?,
        Some(branch) => match git(&dir, &["checkout", "-q", branch]) {
            Ok(out) => out,
            Err(_) => git(&dir, &["checkout", "-q", "-b", branch, base])?,
        },
    };
    Ok(dir)
}

/// Drop every change and untracked file but the build outputs. A hard reset also ends any merge
/// left half-done.
pub fn clean(dir: &Path) -> Result<()> {
    git(dir, &["reset", "--hard", "-q"])?;
    git(dir, &["clean", "-fdq", "-e", "target/"])?;
    Ok(())
}

/// Commit whatever the agent left uncommitted, so a slot can always be reset without loss.
pub fn commit_all(dir: &Path, message: &str) -> Result<()> {
    if git(dir, &["status", "--porcelain"])?.is_empty() {
        return Ok(());
    }
    git(dir, &["add", "-A"])?;
    git(dir, &["commit", "-q", "--no-verify", "-m", message])?;
    Ok(())
}

/// Merge `base` into the checked-out branch. `Err` carries the conflict, already aborted.
pub fn sync(dir: &Path, base: &str) -> Result<std::result::Result<(), String>> {
    if git_ok(dir, &["merge-base", "--is-ancestor", base, "HEAD"]) {
        return Ok(Ok(()));
    }
    match git(dir, &["merge", "--no-edit", "-q", base]) {
        Ok(_) => Ok(Ok(())),
        Err(err) => {
            let files = git(dir, &["diff", "--name-only", "--diff-filter=U"]).unwrap_or_default();
            let _ = git_ok(dir, &["merge", "--abort"]);
            Ok(Err(format!("Merging {base} into the branch conflicts in:\n{files}\n\n{err}")))
        }
    }
}

/// Move `base` from `from` to `to` in the main checkout, refusing if `base` moved meanwhile.
/// When the main checkout has `base` checked out, a fast-forward merge keeps its files in step
/// (git refuses if that would overwrite someone's uncommitted edits).
pub fn land(repo: &Path, base: &str, from: &str, to: &str) -> Result<()> {
    let checked_out = git(repo, &["symbolic-ref", "-q", "--short", "HEAD"]).is_ok_and(|b| b == base);
    if checked_out {
        if rev(repo, "HEAD")? != from {
            bail!("{base} moved while the batch was being checked");
        }
        git(repo, &["merge", "--ff-only", "-q", to])?;
    } else {
        git(repo, &["update-ref", &format!("refs/heads/{base}"), to, from])?;
    }
    Ok(())
}
