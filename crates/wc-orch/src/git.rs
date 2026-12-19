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

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Land {
    Landed,
    BaseMoved,
}

/// Move `base` from `from` to `to` in the main checkout, reporting `Land::BaseMoved` if `base`
/// moved meanwhile. When the main checkout has `base` checked out, a fast-forward merge keeps its
/// files in step (git refuses if that would overwrite someone's uncommitted edits).
pub fn land(repo: &Path, base: &str, from: &str, to: &str) -> Result<Land> {
    let base_ref = format!("refs/heads/{base}");
    if rev(repo, &base_ref)? != from {
        return Ok(Land::BaseMoved);
    }
    let checked_out = git(repo, &["symbolic-ref", "-q", "--short", "HEAD"]).is_ok_and(|b| b == base);
    let result = if checked_out {
        git(repo, &["merge", "--ff-only", "-q", to])
    } else {
        git(repo, &["update-ref", &base_ref, to, from])
    };
    match result {
        Ok(_) => Ok(Land::Landed),
        Err(_) if rev(repo, &base_ref).is_ok_and(|now| now != from) => Ok(Land::BaseMoved),
        Err(e) => Err(e),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn init_repo(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("wc-orch-git-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        for args in [
            &["init", "-q", "-b", "main"][..],
            &["config", "user.email", "orch@test"],
            &["config", "user.name", "orch"],
            &["config", "core.autocrlf", "false"],
        ] {
            git(&dir, args).unwrap();
        }
        fs::write(dir.join("base.txt"), "base\n").unwrap();
        git(&dir, &["add", "-A"]).unwrap();
        git(&dir, &["commit", "-q", "-m", "base"]).unwrap();
        dir
    }

    fn commit(dir: &Path, file: &str, body: &str) -> String {
        fs::write(dir.join(file), body).unwrap();
        git(dir, &["add", "-A"]).unwrap();
        git(dir, &["commit", "-q", "-m", file]).unwrap();
        rev(dir, "HEAD").unwrap()
    }

    /// Build a candidate merge commit on top of `from` in a detached checkout, then return to `main`.
    fn candidate_on(repo: &Path, from: &str, file: &str, body: &str) -> String {
        git(repo, &["checkout", "-q", "--detach", from]).unwrap();
        let to = commit(repo, file, body);
        git(repo, &["checkout", "-q", "main"]).unwrap();
        to
    }

    #[test]
    fn land_distinguishes_moved_base_from_dirty_checkout_and_clean_landing() {
        let repo = init_repo("land");
        let from = rev(&repo, "main").unwrap();
        let to = candidate_on(&repo, &from, "card.txt", "card\n");

        // Dirty main checkout with base unchanged is a real landing failure, not BaseMoved.
        fs::write(repo.join("card.txt"), "untracked conflict\n").unwrap();
        assert!(land(&repo, "main", &from, &to).is_err());
        assert_eq!(rev(&repo, "refs/heads/main").unwrap(), from);
        fs::remove_file(repo.join("card.txt")).unwrap();

        // Moving base while checked out reports BaseMoved without touching base.
        let moved = commit(&repo, "outside.txt", "outside\n");
        assert_eq!(land(&repo, "main", &from, &to).unwrap(), Land::BaseMoved);
        assert_eq!(rev(&repo, "refs/heads/main").unwrap(), moved);

        // Moving base while detached (update-ref path) also reports BaseMoved.
        git(&repo, &["checkout", "-q", "--detach", &moved]).unwrap();
        assert_eq!(land(&repo, "main", &from, &to).unwrap(), Land::BaseMoved);
        assert_eq!(rev(&repo, "refs/heads/main").unwrap(), moved);

        // Landing onto the new base succeeds on both detached and checked-out paths.
        let to2 = commit(&repo, "card2.txt", "card2\n");
        assert_eq!(land(&repo, "main", &moved, &to2).unwrap(), Land::Landed);
        assert_eq!(rev(&repo, "refs/heads/main").unwrap(), to2);

        git(&repo, &["checkout", "-q", "main"]).unwrap();
        let to3 = candidate_on(&repo, &to2, "card3.txt", "card3\n");
        assert_eq!(land(&repo, "main", &to2, &to3).unwrap(), Land::Landed);
        assert_eq!(rev(&repo, "HEAD").unwrap(), to3);
        assert_eq!(fs::read_to_string(repo.join("card3.txt")).unwrap(), "card3\n");

        let _ = fs::remove_dir_all(&repo);
    }
}
