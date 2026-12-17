//! Speculative batch merge queue onto the always-green base branch.
//! Merges up to 4 `ready` branches in `S:\wc-pool\merge`, runs `wc-dev verify all` once,
//! fast-forwards the main checkout & pushes on green, and bisects (`O(log K)`) on red.
use crate::orch::{
    pool,
    state::{Store, Task, now_unix, p0_lock_active},
    worker::tail_lines,
};
use anyhow::{Context, Result, bail};
use std::{fs::OpenOptions, path::Path, process::Command};

const MAX_BATCH: usize = 4;

#[derive(Debug, Default)]
pub struct MergeReport {
    pub merged: Vec<String>,
    pub blocked: Vec<String>,
}

/// Returns true if another process currently holds `S:\wc-orch\.merge.lock` (e.g. `verify all` in flight).
pub fn is_busy(store: &Store) -> bool {
    let lock_path = store.root.join(".merge.lock");
    let Ok(file) = OpenOptions::new().create(true).read(true).write(true).open(&lock_path) else {
        return false;
    };
    match file.try_lock() {
        Ok(()) => {
            let _ = file.unlock();
            false
        }
        Err(_) => true,
    }
}

pub fn run(store: &Store, repo_root: &Path, wc_dev_exe: &Path, push: bool) -> Result<MergeReport> {
    // Exclusive cross-process lock so two merge-queue callers can never collide in S:\wc-pool\merge.
    let lock_path = store.root.join(".merge.lock");
    let lock_file = OpenOptions::new()
        .create(true)
        .read(true)
        .write(true)
        .open(&lock_path)
        .with_context(|| format!("opening {}", lock_path.display()))?;
    lock_file
        .lock()
        .with_context(|| format!("locking {}", lock_path.display()))?;
    let res = run_locked(store, repo_root, wc_dev_exe, push);
    let _ = lock_file.unlock();
    res
}

fn run_locked(store: &Store, repo_root: &Path, wc_dev_exe: &Path, push: bool) -> Result<MergeReport> {
    let queue = store.load_queue()?;
    let base_branch = queue.policy.base_branch.clone();
    let lock = p0_lock_active(&queue);
    let backfill = queue.policy.p0_backfill_disjoint;

    let mut ready: Vec<Task> = queue
        .tasks
        .into_iter()
        .filter(|t| t.status == "ready")
        .filter(|t| !lock || t.is_p0() || (backfill && t.priority == "P1"))
        .collect();
    ready.sort_by_key(|t| t.priority_rank());
    ready.truncate(MAX_BATCH);

    let mut report = MergeReport::default();
    if ready.is_empty() {
        return Ok(report);
    }

    // Refuse to fast-forward a dirty main checkout.
    let main_dirty = pool::git(repo_root, &["status", "--porcelain"])?;
    if !main_dirty.is_empty() {
        bail!("main checkout has uncommitted changes; commit or stash before running merge-queue");
    }

    land_batch(store, repo_root, wc_dev_exe, &base_branch, &ready, push, &mut report)?;
    Ok(report)
}

fn land_batch(
    store: &Store,
    repo_root: &Path,
    wc_dev_exe: &Path,
    base_branch: &str,
    batch: &[Task],
    push: bool,
    report: &mut MergeReport,
) -> Result<()> {
    if batch.is_empty() {
        return Ok(());
    }
    let ids: Vec<&str> = batch.iter().map(|t| t.id.as_str()).collect();
    for t in batch {
        let _ = store.append_feed(
            &t.id,
            "phase",
            format!("Merge-queue testing batch [{}] onto {base_branch}", ids.join(", ")),
        );
    }

    let start_base = pool::git(repo_root, &["rev-parse", base_branch])?;
    let merge_dir = pool::prepare_slot(repo_root, &store.pool, "merge", base_branch, "--detach", false)?;

    // Attempt clean merges for every task in the batch.
    let mut merged_into_worktree = Vec::new();
    for t in batch {
        let br = t.branch_name();
        let msg = format!("Merge {br} ({}): {}", t.id, t.title);
        let merge_res = match pool::git(&merge_dir, &["merge", "--no-ff", "-m", &msg, &br]) {
            Ok(_) => Ok(()),
            Err(err) => try_resolve_generated_shipping_conflict(&merge_dir, &msg).map_err(|_| err),
        };
        match merge_res {
            Ok(_) => merged_into_worktree.push(t.clone()),
            Err(err) => {
                let _ = pool::git_ok(&merge_dir, &["merge", "--abort"]);
                if batch.len() == 1 {
                    block_culprit(store, &t.id, &format!("Merge conflict on {br} -> {base_branch}:\n{err}"))?;
                    report.blocked.push(t.id.clone());
                    let _ = pool::release_slot(&store.pool, "merge", base_branch);
                    return Ok(());
                }
                // Conflict inside a multi-task batch: bisect cleanly.
                let mid = batch.len() / 2;
                let _ = pool::release_slot(&store.pool, "merge", base_branch);
                land_batch(store, repo_root, wc_dev_exe, base_branch, &batch[..mid], push, report)?;
                land_batch(store, repo_root, wc_dev_exe, base_branch, &batch[mid..], push, report)?;
                return Ok(());
            }
        }
    }

    // Check if compiled crates/wc-dev sources changed in this batch (board.html is read live).
    let touched = pool::git(&merge_dir, &["diff", "--name-only", &format!("{start_base}..HEAD")])
        .unwrap_or_default();
    let wc_dev_changed = touched
        .lines()
        .any(|l| l.starts_with("crates/wc-dev/") && !l.ends_with(".html"));
    let verify_exe = if wc_dev_changed {
        for t in batch {
            let _ = store.append_feed(&t.id, "check", "Rebuilding wc-dev inside merge slot...");
        }
        rebuild_wc_dev(&merge_dir)?;
        // Copy out of target/release/wc-dev.exe so cargo test --release --no-run inside
        // verify does not fail with Windows os error 5 (Access denied) overwriting itself.
        let built = merge_dir.join("crates").join("wc-dev").join("target").join("release").join("wc-dev.exe");
        let runner = merge_dir.join("crates").join("wc-dev").join("target").join("wc-dev-verify.exe");
        std::fs::copy(&built, &runner)
            .with_context(|| format!("copying {} -> {}", built.display(), runner.display()))?;
        runner
    } else {
        wc_dev_exe.to_path_buf()
    };

    const FULL_VERIFY_EVERY_N_MERGES: u64 = 4;

    // Run impact-scoped verification (`verify --changed --base <base> --jobs 6`) on routine merges,
    // and full warm `verify all --jobs 6` every N merges or whenever a card's proof names `verify all`.
    let merges_since = store
        .load_runtime()
        .map(|r| r.totals.merges_since_full_verify)
        .unwrap_or(0);
    let want_all = merges_since + (batch.len() as u64) >= FULL_VERIFY_EVERY_N_MERGES
        || batch
            .iter()
            .any(|t| t.proof.as_deref().is_some_and(|p| p.contains("verify all")));
    let verify_args: Vec<&str> = if want_all {
        vec!["verify", "all", "--jobs", "6"]
    } else {
        vec!["verify", "--changed", "--base", base_branch, "--jobs", "6"]
    };
    let verify_label = verify_args.join(" ");
    for t in batch {
        let _ = store.append_feed(&t.id, "check", format!("Merge-queue running `wc-dev {verify_label}`..."));
    }

    let verify_out = Command::new(&verify_exe)
        .args(&verify_args)
        .current_dir(&merge_dir)
        .output()
        .with_context(|| format!("running {} {verify_label}", verify_exe.display()))?;

    if verify_out.status.success() {
        let sha = pool::git(&merge_dir, &["rev-parse", "HEAD"])?;
        let short = pool::git(&merge_dir, &["rev-parse", "--short", "HEAD"])?;

        // Fast-forward main checkout's base_branch to the verified merge commit.
        // If base_branch moved strictly on `crates/wc-dev/src/orch/` files (excluded from verify
        // digests, e.g. board.html edits) while we verified, complete a 3-way merge cleanly instead
        // of throwing away the verified run.
        pool::git(repo_root, &["checkout", base_branch])?;
        if let Err(ff_err) = pool::git(repo_root, &["merge", "--ff-only", &sha]) {
            let moved = pool::git(repo_root, &["diff", "--name-only", &format!("{start_base}..{base_branch}")])
                .unwrap_or_default();
            let orch_only = !moved.trim().is_empty()
                && moved.lines().all(|l| l.starts_with("crates/wc-dev/src/orch/"));
            if orch_only {
                pool::git(repo_root, &["merge", "--no-edit", &sha])?;
            } else {
                return Err(ff_err);
            }
        }

        if wc_dev_changed {
            rebuild_wc_dev(repo_root)?;
        }
        if push {
            pool::git(repo_root, &["push", "origin", base_branch])?;
        }

        let merged_ts = now_unix();
        for t in &merged_into_worktree {
            store.update_task(&t.id, |task| {
                task.status = "done".into();
                task.commit = Some(short.clone());
                task.merged_at = Some(merged_ts);
            })?;
            let _ = store.append_feed(
                &t.id,
                "done",
                format!(
                    "MERGED onto {base_branch} @ {short}{}",
                    if push { " (pushed)" } else { "" }
                ),
            );
            report.merged.push(t.id.clone());
        }
        let merged_n = merged_into_worktree.len() as u64;
        store.mutate_runtime(|rt| {
            if want_all {
                rt.totals.merges_since_full_verify = 0;
            } else {
                rt.totals.merges_since_full_verify += merged_n;
            }
        })?;

        let _ = pool::release_slot(&store.pool, "merge", base_branch);
        for t in &merged_into_worktree {
            let br = t.branch_name();
            if br != base_branch {
                let _ = pool::git_ok(repo_root, &["branch", "-d", &br]);
            }
        }
        return Ok(());
    }

    // Verification failed.
    let mut err_text = String::from_utf8_lossy(&verify_out.stdout).into_owned();
    if !verify_out.stderr.is_empty() {
        err_text.push('\n');
        err_text.push_str(&String::from_utf8_lossy(&verify_out.stderr));
    }
    let _ = pool::release_slot(&store.pool, "merge", base_branch);

    if batch.len() == 1 {
        let t = &batch[0];
        block_culprit(
            store,
            &t.id,
            &format!("Merge-queue `wc-dev {verify_label}` failed:\n{}", extract_failure_summary(&err_text)),
        )?;
        report.blocked.push(t.id.clone());
        return Ok(());
    }

    // Bisect O(log K)
    let mid = batch.len() / 2;
    for t in batch {
        let _ = store.append_feed(
            &t.id,
            "warn",
            format!("Batch [{}] failed verify all; bisecting into halves", ids.join(", ")),
        );
    }
    land_batch(store, repo_root, wc_dev_exe, base_branch, &batch[..mid], push, report)?;
    land_batch(store, repo_root, wc_dev_exe, base_branch, &batch[mid..], push, report)?;
    Ok(())
}

fn extract_failure_summary(output: &str) -> String {
    let lines: Vec<&str> = output.lines().collect();
    let mut picked: Vec<&str> = Vec::new();
    for (i, line) in lines.iter().enumerate() {
        let t = line.trim();
        if t.starts_with("FAIL ") || t.starts_with("blocked ") || t.contains("AssertionError") || t.starts_with("error:") {
            let end = (i + 15).min(lines.len());
            for l in &lines[i..end] {
                if !picked.contains(l) {
                    picked.push(l);
                }
            }
            if picked.len() >= 45 {
                break;
            }
        }
    }
    if picked.is_empty() {
        tail_lines(output, 35)
    } else {
        if let Some(last) = lines.last()
            && !picked.contains(last)
        {
            picked.push(last);
        }
        picked.join("\n")
    }
}

fn block_culprit(store: &Store, task_id: &str, reason: &str) -> Result<()> {
    store.update_task(task_id, |t| {
        t.status = "blocked_on_decision".into();
        t.decision_prompt = Some(reason.to_string());
    })?;
    store.append_feed(task_id, "error", format!("Merge-queue BLOCKED: {task_id}"))?;
    Ok(())
}

/// If a merge conflicted ONLY in the generated `docs/shipping.md` index, regenerate it via
/// `packaging/index.ps1` and finish the merge commit cleanly.
fn try_resolve_generated_shipping_conflict(merge_dir: &Path, msg: &str) -> Result<()> {
    let conflicted = pool::git(merge_dir, &["diff", "--name-only", "--diff-filter=U"])?;
    let files: Vec<&str> = conflicted.lines().map(str::trim).filter(|s| !s.is_empty()).collect();
    if files != ["docs/shipping.md"] {
        bail!("non-generated merge conflicts: {files:?}");
    }
    let out = Command::new("powershell")
        .args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "packaging/index.ps1"])
        .current_dir(merge_dir)
        .output()
        .context("regenerating docs/shipping.md")?;
    if !out.status.success() {
        bail!("packaging/index.ps1 failed during merge conflict resolution");
    }
    pool::git(merge_dir, &["add", "docs/shipping.md"])?;
    pool::git(merge_dir, &["commit", "-m", msg])?;
    Ok(())
}

fn rebuild_wc_dev(dir: &Path) -> Result<()> {
    let out = Command::new("powershell")
        .args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "crates/wc-dev/bootstrap.ps1"])
        .current_dir(dir)
        .output()
        .context("running crates/wc-dev/bootstrap.ps1")?;
    if !out.status.success() {
        bail!(
            "bootstrap.ps1 failed in {}:\n{}{}",
            dir.display(),
            String::from_utf8_lossy(&out.stdout),
            String::from_utf8_lossy(&out.stderr)
        );
    }
    Ok(())
}
