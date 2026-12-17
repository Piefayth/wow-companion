//! Reusable worktree pool (`S:\wc-pool\slot-1..N` plus `S:\wc-pool\merge`).
//! Keeping fixed worktree slots avoids repeated `target/` cold builds and eliminates
//! 30-worktree disk sprawl.
use anyhow::{Context, Result, bail};
use std::{
    fs,
    path::{Path, PathBuf},
    process::Command,
};

pub fn slot_dir(pool: &Path, slot_name: &str) -> PathBuf {
    pool.join(slot_name)
}

pub fn git(dir: &Path, args: &[&str]) -> Result<String> {
    let out = Command::new("git")
        .args(args)
        .current_dir(dir)
        .output()
        .with_context(|| format!("running git {} in {}", args.join(" "), dir.display()))?;
    if !out.status.success() {
        let stderr = String::from_utf8_lossy(&out.stderr);
        let stdout = String::from_utf8_lossy(&out.stdout);
        bail!(
            "git {} failed (rc={:?}) in {}:\n{}{}",
            args.join(" "),
            out.status.code(),
            dir.display(),
            stdout.trim(),
            stderr.trim()
        );
    }
    Ok(String::from_utf8_lossy(&out.stdout).trim().to_string())
}

pub fn git_ok(dir: &Path, args: &[&str]) -> bool {
    Command::new("git")
        .args(args)
        .current_dir(dir)
        .output()
        .is_ok_and(|o| o.status.success())
}

/// Ensure a reusable worktree exists at `<pool>/<slot_name>`, reset cleanly, and checked out
/// on `branch` (created from `base_branch` if it does not yet exist, or reset to `base_branch`
/// when `reset_to_base` is true).
pub fn prepare_slot(
    repo_root: &Path,
    pool: &Path,
    slot_name: &str,
    base_branch: &str,
    branch: &str,
    reset_to_base: bool,
) -> Result<PathBuf> {
    fs::create_dir_all(pool).with_context(|| format!("creating {}", pool.display()))?;
    let dir = slot_dir(pool, slot_name);
    if !dir.join(".git").exists() {
        if dir.exists() {
            fs::remove_dir_all(&dir).with_context(|| format!("clearing stale {}", dir.display()))?;
        }
        let dir_str = dir.to_string_lossy().into_owned();
        git(
            repo_root,
            &["worktree", "add", "--detach", &dir_str, base_branch],
        )?;
    }

    // Abort any leftover merge/rebase state and clean non-target temp artifacts.
    let _ = git_ok(&dir, &["merge", "--abort"]);
    let _ = git_ok(&dir, &["rebase", "--abort"]);
    let _ = git(&dir, &["reset", "--hard"]);
    let _ = git(&dir, &["clean", "-fd", "-e", "target/", "-e", "crates/wc-dev/target/"]);
    let wb = dir.join("target").join("work-budget");
    if wb.exists() {
        let _ = fs::remove_dir_all(&wb);
    }

    // Detach first so branch checkout cannot collide with another ref update.
    git(&dir, &["checkout", "--detach", base_branch])?;
    if branch == "--detach" {
        return Ok(dir);
    }

    let branch_exists = git_ok(repo_root, &["show-ref", "--verify", "--quiet", &format!("refs/heads/{branch}")]);
    if branch_exists && !reset_to_base {
        git(&dir, &["checkout", branch])?;
    } else if branch_exists {
        git(&dir, &["checkout", "-B", branch, base_branch])?;
    } else {
        git(&dir, &["checkout", "-b", branch, base_branch])?;
    }
    Ok(dir)
}

/// Detach the slot back to `base_branch` so the task branch can be merged or deleted freely
/// while keeping the slot's compiled `target/` warm.
pub fn release_slot(pool: &Path, slot_name: &str, base_branch: &str) -> Result<()> {
    let dir = slot_dir(pool, slot_name);
    if !dir.join(".git").exists() {
        return Ok(());
    }
    let _ = git_ok(&dir, &["merge", "--abort"]);
    let _ = git(&dir, &["reset", "--hard"]);
    let _ = git(&dir, &["clean", "-fd", "-e", "target/", "-e", "crates/wc-dev/target/"]);
    let _ = git(&dir, &["checkout", "--detach", base_branch]);
    Ok(())
}

/// Initialize slots `slot-1..=count` and `merge`.
pub fn init_pool(repo_root: &Path, pool: &Path, count: usize, base_branch: &str) -> Result<Vec<PathBuf>> {
    let mut paths = Vec::new();
    for i in 1..=count {
        let name = format!("slot-{i}");
        paths.push(prepare_slot(repo_root, pool, &name, base_branch, "--detach", false)?);
    }
    paths.push(prepare_slot(repo_root, pool, "merge", base_branch, "--detach", false)?);
    Ok(paths)
}

/// Clean temp directories (`target/work-budget`, untracked files) in all pool slots.
pub fn clean_pool(pool: &Path, base_branch: &str) -> Result<usize> {
    if !pool.exists() {
        return Ok(0);
    }
    let mut cleaned = 0;
    for entry in fs::read_dir(pool)? {
        let entry = entry?;
        let path = entry.path();
        if path.join(".git").exists() {
            let name = entry.file_name().to_string_lossy().into_owned();
            release_slot(pool, &name, base_branch)?;
            let wb = path.join("target").join("work-budget");
            if wb.exists() {
                let _ = fs::remove_dir_all(&wb);
            }
            cleaned += 1;
        }
    }
    Ok(cleaned)
}
