//! Git as the jobs use it: reusable worktree slots, syncing a branch with base, and landing.
mod landing;

use crate::machine::{DiffStat, WorktreeChanges};
use anyhow::{Context, Result, bail};
use serde::Serialize;
use std::{
    fs,
    path::{Path, PathBuf},
    process::Command,
    sync::atomic::{AtomicU64, Ordering},
};

fn run_git(dir: &Path, no_optional_locks: bool, index: Option<&Path>, args: &[&str]) -> Result<String> {
    let mut cmd = Command::new("git");
    if no_optional_locks {
        cmd.arg("--no-optional-locks");
    }
    if let Some(idx) = index {
        cmd.env("GIT_INDEX_FILE", idx);
    }
    output(dir, cmd.args(args))
}

fn output(dir: &Path, cmd: &mut Command) -> Result<String> {
    let args = |cmd: &Command| cmd.get_args().map(|arg| arg.to_string_lossy()).collect::<Vec<_>>().join(" ");
    let out = cmd.current_dir(dir).output().with_context(|| format!("running git {} in {}", args(cmd), dir.display()))?;
    if !out.status.success() {
        bail!(
            "git {} failed in {}:\n{}{}",
            args(cmd),
            dir.display(),
            String::from_utf8_lossy(&out.stdout).trim(),
            String::from_utf8_lossy(&out.stderr).trim()
        );
    }
    Ok(String::from_utf8_lossy(&out.stdout).trim().to_string())
}

pub fn git(dir: &Path, args: &[&str]) -> Result<String> {
    run_git(dir, false, None, args)
}

pub fn git_ok(dir: &Path, args: &[&str]) -> bool {
    Command::new("git").args(args).current_dir(dir).output().is_ok_and(|o| o.status.success())
}

pub fn rev(dir: &Path, what: &str) -> Result<String> {
    git(dir, &["rev-parse", "--verify", what])
}

/// A checked commit must still own HEAD, the index and tracked working files.
/// Setup and actions may themselves produce untracked outputs.
pub fn verify_tree(dir: &Path, target: &str) -> Result<()> {
    let head = rev(dir, "HEAD")?;
    if head != target {
        bail!("expected checkout at {target}, found {head}");
    }
    let changes = git_ro(dir, &["status", "--porcelain", "--untracked-files=no", "--ignore-submodules=none"])?;
    if !changes.is_empty() {
        bail!("tracked files differ from {target}:\n{changes}");
    }
    Ok(())
}

/// Read-only git command that never touches `.git/index.lock`, safe while an agent runs in `dir`.
fn git_ro(dir: &Path, args: &[&str]) -> Result<String> {
    run_git(dir, true, None, args)
}

struct TempIndex(PathBuf);

impl Drop for TempIndex {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

/// Copy `dir`'s git index to a private temp file and mark untracked non-ignored files with
/// `git add -N -A`, so git itself owns binary sniffing, ignore rules, and line counting without
/// touching or locking the worktree's real index.
fn temp_index_with_untracked(dir: &Path, real_index: &Path) -> Result<TempIndex> {
    static SEQ: AtomicU64 = AtomicU64::new(0);
    let tmp = std::env::temp_dir().join(format!(
        "wc-orch-index-{}-{}",
        std::process::id(),
        SEQ.fetch_add(1, Ordering::Relaxed)
    ));
    fs::copy(real_index, &tmp)
        .with_context(|| format!("copying git index {} to {}", real_index.display(), tmp.display()))?;
    let guard = TempIndex(tmp);
    run_git(dir, true, Some(&guard.0), &["add", "-N", "-A"])?;
    Ok(guard)
}

/// Committed file-change summary of `head` relative to its merge-base with `base` (`base...head`).
pub fn diff_stat(dir: &Path, base: &str, head: &str) -> Result<DiffStat> {
    parse_numstat(&git_ro(dir, &["diff", "--numstat", &format!("{base}...{head}")])?)
}

/// Live file-change summary for a worktree on a card's branch: commits ahead of `base`, total
/// net diff from `merge-base(base, HEAD)` to the working tree (including untracked non-ignored
/// files), and uncommitted diff relative to `HEAD`.
pub fn worktree_changes(dir: &Path, base: &str) -> Result<WorktreeChanges> {
    // A worker can commit during a board read. Pin both revisions for the whole snapshot.
    let resolved = git_ro(dir, &["rev-parse", "HEAD", base, "--git-path", "index", "--"])?;
    let mut lines = resolved.lines();
    let (Some(head), Some(base_commit), Some(index_path)) = (lines.next(), lines.next(), lines.next()) else {
        bail!("could not resolve HEAD, {base} and the worktree index");
    };
    let merge_base = git_ro(dir, &["merge-base", base_commit, head])?;
    let commits = if head == merge_base {
        0
    } else {
        let raw = git_ro(dir, &["rev-list", "--count", &format!("{base_commit}..{head}")])?;
        raw.parse::<u32>()
            .with_context(|| format!("parsing commit count {raw:?} beyond {base}"))?
    };
    let index = temp_index_with_untracked(dir, &dir.join(index_path))?;
    let total = parse_numstat(&run_git(dir, true, Some(&index.0), &["diff", "--numstat", &merge_base])?)?;
    let uncommitted = if head == merge_base {
        total
    } else {
        parse_numstat(&run_git(dir, true, Some(&index.0), &["diff", "--numstat", head])?)?
    };
    Ok(WorktreeChanges { commits, total, uncommitted })
}

fn parse_numstat_count(field: &str) -> Result<u64> {
    if field == "-" {
        return Ok(0);
    }
    field.parse::<u64>().with_context(|| format!("parsing git diff --numstat count {field:?}"))
}

/// One file's line counts in a `git diff --numstat` (binary files count zero lines).
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct FileStat {
    pub path: String,
    pub added: u64,
    pub removed: u64,
}

fn parse_numstat_files(out: &str) -> Result<Vec<FileStat>> {
    out.lines()
        .filter(|l| !l.trim().is_empty())
        .map(|line| {
            let mut parts = line.splitn(3, '\t');
            let (Some(a), Some(r), Some(path)) = (parts.next(), parts.next(), parts.next()) else {
                bail!("unexpected git diff --numstat line: {line:?}");
            };
            Ok(FileStat { path: path.to_string(), added: parse_numstat_count(a)?, removed: parse_numstat_count(r)? })
        })
        .collect()
}

fn parse_numstat(out: &str) -> Result<DiffStat> {
    Ok(parse_numstat_files(out)?.iter().fold(DiffStat::default(), |stat, f| DiffStat {
        files: stat.files.saturating_add(1),
        added: stat.added.saturating_add(f.added),
        removed: stat.removed.saturating_add(f.removed),
    }))
}

/// Per-file edits in a worktree beyond `head` (staged, unstaged, and untracked non-ignored files),
/// read without touching the worktree's real index. Pass a resolved commit, not `HEAD`, so a
/// concurrent commit shows here instead of vanishing between this and the caller's other reads.
pub fn uncommitted_files(dir: &Path, head: &str) -> Result<Vec<FileStat>> {
    let index_path = git_ro(dir, &["rev-parse", "--git-path", "index"])?;
    let index = temp_index_with_untracked(dir, &dir.join(index_path))?;
    parse_numstat_files(&run_git(dir, true, Some(&index.0), &["diff", "--numstat", head])?)
}

/// Prepare the reusable slot without selecting a branch. Build outputs stay warm.
fn slot_dir(repo: &Path, pool: &Path, slot: &str, start: &str) -> Result<PathBuf> {
    fs::create_dir_all(pool)?;
    let dir = pool.join(slot);
    if !dir.join(".git").try_exists()? {
        git(repo, &["worktree", "add", "--detach", &dir.to_string_lossy(), start])?;
    } else {
        let branch = git(&dir, &["branch", "--show-current"])?;
        if !branch.is_empty() {
            bail!("{slot} still belongs to {branch}");
        }
        clean(&dir)?;
    }
    Ok(dir)
}

pub fn prepare_work(repo: &Path, pool: &Path, slot: &str, base: &str, branch: &str) -> Result<PathBuf> {
    let dir = slot_dir(repo, pool, slot, base)?;
    if !git_ok(&dir, &["switch", "-q", "--no-guess", branch]) {
        git(&dir, &["switch", "-q", "-c", branch, base])?;
    }
    Ok(dir)
}

pub fn detached(repo: &Path, pool: &Path, slot: &str, commit: &str) -> Result<PathBuf> {
    let dir = slot_dir(repo, pool, slot, commit)?;
    git(&dir, &["switch", "-q", "--detach", commit])?;
    Ok(dir)
}

/// Drop every change and untracked file but the build outputs. A hard reset also ends any merge
/// left half-done.
pub fn clean(dir: &Path) -> Result<()> {
    git(dir, &["reset", "--hard", "-q"])?;
    git(dir, &["clean", "-fdq", "-e", "target/"])?;
    Ok(())
}

/// Save only the named worker's checkout. A retry after detach or a crash before
/// checkout finds a detached slot and must never discard edits there.
pub(crate) fn save_work(dir: &Path, branch: &str) -> Result<()> {
    if !dir.try_exists()? {
        return Ok(());
    }
    let current = git(dir, &["branch", "--show-current"])?;
    let dirty = || git(dir, &["status", "--porcelain", "--untracked-files=normal", "--ignore-submodules=none"])
        .map(|s| !s.is_empty());
    if current.is_empty() && !dirty()? {
        return Ok(());
    }
    if current != branch {
        bail!("cannot preserve {}: expected {branch}, found {current:?}", dir.display());
    }
    if dirty()? {
        git(dir, &["add", "-A"])?;
        git(dir, &["commit", "-q", "--no-verify", "-m", &format!("WIP: {branch} (saved by the orchestrator)")])?;
        if dirty()? {
            bail!("unsaved changes remain on {branch}");
        }
    }
    git(dir, &["switch", "-q", "--detach"])?;
    Ok(())
}

/// Merge the resolved base into the detached revision. `Err` carries the conflict, already aborted.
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

/// Base may have advanced again since a crash. Only a definite negative permits a retry.
pub(crate) fn landing_status(repo: &Path, base: &str, target: &str) -> Result<Land> {
    let out = Command::new("git").current_dir(repo)
        .args(["merge-base", "--is-ancestor", target, &format!("refs/heads/{base}")]).output()?;
    match out.status.code() {
        Some(0) => Ok(Land::Landed),
        Some(1) => Ok(Land::BaseMoved),
        _ => bail!("cannot verify landing of {target} on {base}: {}", String::from_utf8_lossy(&out.stderr)),
    }
}

/// Move `base` from `from` to `to` in the main checkout, reporting `Land::BaseMoved` if `base`
/// moved meanwhile. When the main checkout has `base` checked out, a fast-forward merge keeps its
/// files in step (git refuses if that would overwrite someone's uncommitted edits).
pub fn land(repo: &Path, base: &str, from: &str, to: &str) -> Result<Land> {
    let base_ref = format!("refs/heads/{base}");
    if rev(repo, &base_ref)? != from {
        return Ok(Land::BaseMoved);
    }
    let checked_out = git(repo, &["symbolic-ref", "-q", "HEAD"]).is_ok_and(|b| b == base_ref);
    match output(repo, &mut landing::command(&base_ref, from, to, checked_out)) {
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

    #[test]
    fn worktree_changes_counts_uncommitted_untracked_committed_and_ignores_base_moves() {
        let repo = init_repo("changes");
        fs::write(repo.join(".gitignore"), "ignored.log\ntarget/\n").unwrap();
        git(&repo, &["add", ".gitignore"]).unwrap();
        git(&repo, &["commit", "-q", "-m", "gitignore"]).unwrap();
        git(&repo, &["checkout", "-q", "-b", "orch/c1"]).unwrap();

        // Clean branch right after creation.
        assert_eq!(worktree_changes(&repo, "main").unwrap(), WorktreeChanges::default());

        // Ignored files never count.
        fs::write(repo.join("ignored.log"), "noise\n").unwrap();
        fs::create_dir_all(repo.join("target")).unwrap();
        fs::write(repo.join("target/out.txt"), "build\n").unwrap();
        assert_eq!(worktree_changes(&repo, "main").unwrap(), WorktreeChanges::default());

        // Before any commit: modified tracked file + untracked text in subdir + untracked binary + empty file.
        fs::write(repo.join("base.txt"), "changed\nline2\n").unwrap();
        fs::create_dir_all(repo.join("sub")).unwrap();
        fs::write(repo.join("sub/new.rs"), "fn a() {}\nfn b() {}").unwrap(); // 2 lines, no trailing newline
        fs::write(repo.join("pic.bin"), b"\x89PNG\r\n\x1a\n\x00binary").unwrap();
        fs::write(repo.join("empty.txt"), "").unwrap();
        let pre = worktree_changes(&repo, "main").unwrap();
        assert_eq!(pre.commits, 0);
        assert_eq!(pre.total, DiffStat { files: 4, added: 4, removed: 1 });
        assert_eq!(pre.uncommitted, pre.total);
        // The same edits per file, before any commit.
        let before_commit = rev(&repo, "HEAD").unwrap();
        let first_edits =
            [("base.txt", 2, 1), ("empty.txt", 0, 0), ("pic.bin", 0, 0), ("sub/new.rs", 2, 0)].map(|(p, a, r)| (p.to_string(), a, r));
        let paths = |files: Vec<FileStat>| files.into_iter().map(|f| (f.path, f.added, f.removed)).collect::<Vec<_>>();
        assert_eq!(
            paths(uncommitted_files(&repo, &before_commit).unwrap()),
            first_edits
        );

        // Stage the new file and verify no double-counting.
        git(&repo, &["add", "sub/new.rs"]).unwrap();
        let staged = worktree_changes(&repo, "main").unwrap();
        assert_eq!(staged.total, DiffStat { files: 4, added: 4, removed: 1 });
        assert_eq!(staged.uncommitted, staged.total);

        // Commit everything, then advance `main` separately: this card's diff stays exact.
        git(&repo, &["add", "-A"]).unwrap();
        git(&repo, &["commit", "-q", "-m", "work 1"]).unwrap();
        let after_commit = worktree_changes(&repo, "main").unwrap();
        assert_eq!(after_commit.commits, 1);
        assert_eq!(after_commit.total, DiffStat { files: 4, added: 4, removed: 1 });
        assert_eq!(after_commit.uncommitted, DiffStat::default());
        assert_eq!(uncommitted_files(&repo, &rev(&repo, "HEAD").unwrap()).unwrap(), []);
        // Read against the head resolved before the commit, the committed files still show, so a
        // reader pinned to that head never sees them vanish from both its lists.
        assert_eq!(paths(uncommitted_files(&repo, &before_commit).unwrap()), first_edits);
        assert_eq!(diff_stat(&repo, "main", "HEAD").unwrap(), after_commit.total);

        // Advance main with an unrelated commit; merge-base diff must ignore it.
        git(&repo, &["checkout", "-q", "main"]).unwrap();
        commit(&repo, "other.txt", "1\n2\n3\n4\n5\n");
        git(&repo, &["checkout", "-q", "orch/c1"]).unwrap();
        assert_eq!(worktree_changes(&repo, "main").unwrap(), after_commit);

        // Round 2 uncommitted edit to an already-committed file plus a brand-new file:
        // total reports net union (5 files, not 4+2=6) while uncommitted reports only round 2 (2 files).
        fs::write(repo.join("base.txt"), "changed\nline2\nline3\n").unwrap();
        fs::write(repo.join("extra.txt"), "x\ny\n").unwrap();
        let mixed = worktree_changes(&repo, "main").unwrap();
        assert_eq!(mixed.commits, 1);
        assert_eq!(mixed.total, DiffStat { files: 5, added: 7, removed: 1 });
        assert_eq!(mixed.uncommitted, DiffStat { files: 2, added: 3, removed: 0 });
        assert_eq!(paths(uncommitted_files(&repo, &rev(&repo, "HEAD").unwrap()).unwrap()), [("base.txt".to_string(), 1, 0), ("extra.txt".to_string(), 2, 0)]);

        // Real git index is untouched (untracked `extra.txt` stays untracked, not intent-to-add).
        assert_eq!(git(&repo, &["ls-files", "--others", "--exclude-standard"]).unwrap(), "extra.txt");
        // Errors (e.g. missing base ref) surface instead of returning empty stats.
        assert!(worktree_changes(&repo, "no-such-branch").is_err());

        let _ = fs::remove_dir_all(&repo);
    }
}
