//! Speculative batch merge queue onto the always-green base branch.
//! Merges up to 4 `ready` branches in `S:\wc-pool\merge`, runs impact-scoped `wc-dev verify --changed`
//! (with periodic full `verify all`), fast-forwards the main checkout & pushes on green, and bisects on red.
use crate::orch::{
    metrics, pool,
    state::{MergeProgress, Store, Task, now_unix, p0_lock_active, parse_verify_eligible},
    worker::tail_lines,
};
use anyhow::{Context, Result, bail};
use std::{
    fs::OpenOptions,
    io::{BufRead, BufReader, Read},
    path::Path,
    process::{Command, Stdio},
    time::Instant,
};

const MAX_BATCH: usize = 4;

#[derive(Debug, Default)]
pub struct MergeReport {
    pub merged: Vec<String>,
    pub blocked: Vec<String>,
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
    clear_merge_progress(store);
    let _ = lock_file.unlock();
    res
}

fn set_merge_progress(
    store: &Store,
    batch: &[Task],
    stage: &str,
    done: Option<u32>,
    total: Option<u32>,
    last_line: &str,
) {
    let tasks: Vec<String> = batch.iter().map(|t| t.id.clone()).collect();
    let _ = store.mutate_runtime(|rt| {
        rt.merge_progress = Some(MergeProgress {
            tasks,
            stage: stage.to_string(),
            done,
            total,
            last_line: last_line.to_string(),
        });
    });
}

fn clear_merge_progress(store: &Store) {
    let _ = store.mutate_runtime(|rt| rt.merge_progress = None);
}

fn blocking_dirty_paths(porcelain: &str) -> Vec<&str> {
    porcelain
        .lines()
        .filter_map(|l| l.split_whitespace().last())
        .filter(|p| !p.is_empty() && *p != "crates/wc-dev/src/orch/board.html")
        .collect()
}

fn spawn_coverage_refresh(repo_root: &Path, wc_dev_exe: &Path) {
    let mut cmd = Command::new(wc_dev_exe);
    cmd.args(["coverage", "record", "--jobs", "4"])
        .current_dir(repo_root)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    let _ = cmd.spawn();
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

    // Refuse to fast-forward a dirty main checkout, except live uncommitted `board.html` edits
    // (which `serve.rs` reads directly from disk and which never overlap non-board merges).
    let main_dirty = pool::git(repo_root, &["status", "--porcelain"])?;
    let blocking_dirty = blocking_dirty_paths(&main_dirty);
    if !blocking_dirty.is_empty() {
        bail!(
            "main checkout has uncommitted changes ({}); commit or stash before running merge-queue",
            blocking_dirty.join(", ")
        );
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
    let t_merge = Instant::now();
    let ids: Vec<&str> = batch.iter().map(|t| t.id.as_str()).collect();
    set_merge_progress(store, batch, "merge", None, None, &format!("Merging [{}] onto {base_branch}", ids.join(", ")));
    for t in batch {
        let _ = store.update_task(&t.id, |task| task.status = "merging".into());
        let _ = store.append_step(
            &t.id,
            "merge_step",
            "merge",
            None,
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
                    let merge_s = t_merge.elapsed().as_secs();
                    let _ = store.append_step(
                        &t.id,
                        "phase_end",
                        "merge",
                        Some(merge_s),
                        format!("Merge conflicted ({merge_s}s)"),
                    );
                    let escalated = handle_culprit(
                        store,
                        &t.id,
                        base_branch,
                        &format!("Merge conflict on {br} -> {base_branch}:\n{err}"),
                        merge_s,
                    )?;
                    if escalated {
                        report.blocked.push(t.id.clone());
                    }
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
        set_merge_progress(store, batch, "rebuild", None, None, "Rebuilding wc-dev inside merge slot");
        for t in batch {
            let _ = store.append_feed(&t.id, "merge_step", "Rebuilding wc-dev inside merge slot...");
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

    // For a single-card batch where base_branch did not move on any non-orch file since the card's
    // merge-base, worker.rs JUST verified this exact tree — skip the duplicate re-verify pass.
    let skip_dup_verify = !want_all && batch.len() == 1 && {
        let br = batch[0].branch_name();
        let mb = pool::git(&merge_dir, &["merge-base", start_base.trim(), &br]).unwrap_or_default();
        let mb = mb.trim();
        if mb.is_empty() {
            false
        } else if mb == start_base.trim() {
            true
        } else {
            let moved = pool::git(&merge_dir, &["diff", "--name-only", &format!("{mb}..{}", start_base.trim())])
                .unwrap_or_default();
            moved.lines().all(|l| l.starts_with("crates/wc-dev/src/orch"))
        }
    };

    let verify_args: Vec<&str> = if want_all {
        vec!["verify", "all", "--jobs", "6"]
    } else {
        vec!["verify", "--changed", "--base", base_branch, "--jobs", "6"]
    };
    let verify_label = verify_args.join(" ");

    let verify_result: std::result::Result<(), String> = if skip_dup_verify {
        let _ = store.append_feed(
            &batch[0].id,
            "check",
            "Skipping duplicate verify (base unchanged since worker verify)",
        );
        Ok(())
    } else {
        let prep_s = t_merge.elapsed().as_secs();
        for t in batch {
            let _ = store.append_step(
                &t.id,
                "phase_end",
                "merge",
                Some(prep_s),
                format!("Merge prep finished ({prep_s}s)"),
            );
        }
        // Shares worker.rs's priority-aware verify permits so P1 batches never jump ahead of P0s.
        let batch_rank = batch.iter().map(Task::priority_rank).min().unwrap_or(2);
        let mut last_wait = String::new();
        let mut wait_started: Option<Instant> = None;
        let _verify_permit = loop {
            let msg = match store.verify_slot_budget(batch_rank) {
                Ok(Ok((limit, max_verify))) => {
                    if let Some(p) = store.try_acquire_verify_permit(limit, max_verify) {
                        break p;
                    }
                    if limit < max_verify {
                        format!("Waiting for P1 verify slot ({limit}/{limit} busy; P0 express lane reserved)")
                    } else {
                        format!("Waiting for verify slot ({limit}/{limit} busy)")
                    }
                }
                Ok(Err(yield_msg)) => yield_msg,
                Err(_) => {
                    if let Some(p) = store.try_acquire_verify_permit(2, 2) {
                        break p;
                    }
                    "Waiting for verify slot (2/2 busy)".into()
                }
            };
            if msg != last_wait {
                let first_wait = wait_started.is_none();
                if first_wait {
                    wait_started = Some(Instant::now());
                }
                set_merge_progress(store, batch, "waiting", None, None, &msg);
                for t in batch {
                    if first_wait {
                        let _ = store.append_step(&t.id, "wait", "merge_verify_wait", None, &msg);
                    } else {
                        let _ = store.append_feed(&t.id, "wait", &msg);
                    }
                }
                last_wait = msg;
            }
            std::thread::sleep(std::time::Duration::from_secs(1));
        };
        if let Some(tw) = wait_started {
            let wait_s = tw.elapsed().as_secs();
            for t in batch {
                let _ = store.append_step(
                    &t.id,
                    "phase_end",
                    "merge_verify_wait",
                    Some(wait_s),
                    format!("Merge verify slot acquired ({wait_s}s)"),
                );
            }
        }
        let t_verify = Instant::now();
        set_merge_progress(store, batch, "verify", Some(0), None, &format!("Running wc-dev {verify_label}"));
        for t in batch {
            let _ = store.append_step(
                &t.id,
                "merge_step",
                "merge_verify",
                None,
                format!("Merge-queue running `wc-dev {verify_label}`..."),
            );
        }
        let res = run_merge_verify(store, batch, &verify_exe, &verify_args, &merge_dir)?;
        let verify_s = t_verify.elapsed().as_secs();
        let outcome = if res.is_ok() { "passed" } else { "failed" };
        for t in batch {
            let _ = store.append_step(
                &t.id,
                "phase_end",
                "merge_verify",
                Some(verify_s),
                format!("Merge verify {outcome} ({verify_s}s)"),
            );
        }
        res
    };

    if verify_result.is_ok() {
        let sha = pool::git(&merge_dir, &["rev-parse", "HEAD"])?;
        let short = pool::git(&merge_dir, &["rev-parse", "--short", "HEAD"])?;

        set_merge_progress(store, batch, "fast_forward", None, None, &format!("Fast-forwarding {base_branch} to {short}"));
        for t in batch {
            let _ = store.append_feed(&t.id, "merge_step", format!("Fast-forwarding {base_branch} to {short}"));
        }

        // Hold .rebuild.lock across fast-forward + checkout wc-dev rebuild so no worker calls
        // wc-dev lint/verify while main's sources are temporarily newer than wc-dev.exe.
        let _rebuild_guard = if wc_dev_changed {
            Some(store.acquire_rebuild_lock()?)
        } else {
            None
        };

        // Fast-forward main checkout's base_branch to the verified merge commit.
        // If base_branch moved strictly on `crates/wc-dev/src/orch/` files (excluded from verify
        // digests, e.g. board.html edits) while we verified, complete a 3-way merge cleanly instead
        // of throwing away the verified run.
        pool::git(repo_root, &["checkout", base_branch])?;
        if let Err(ff_err) = pool::git(repo_root, &["merge", "--ff-only", &sha]) {
            let moved = pool::git(repo_root, &["diff", "--name-only", &format!("{start_base}..{base_branch}")])
                .unwrap_or_default();
            let orch_only = !moved.trim().is_empty()
                && moved.lines().all(|l| l.starts_with("crates/wc-dev/src/orch"));
            if orch_only {
                pool::git(repo_root, &["merge", "--no-edit", &sha])?;
            } else {
                for t in batch {
                    let _ = store.update_task(&t.id, |task| task.status = "ready".into());
                }
                return Err(ff_err);
            }
        }

        if wc_dev_changed {
            set_merge_progress(store, batch, "rebuild", None, None, "Rebuilding checkout wc-dev.exe");
            rebuild_wc_dev(repo_root)?;
        }
        drop(_rebuild_guard);
        if push {
            set_merge_progress(store, batch, "push", None, None, &format!("Pushing {base_branch} ({short})"));
            for t in batch {
                let _ = store.append_feed(&t.id, "merge_step", format!("Pushing {base_branch} ({short})"));
            }
            pool::git(repo_root, &["push", "origin", base_branch])?;
        }

        let merged_ts = now_unix();
        let merge_s = t_merge.elapsed().as_secs();
        for t in &merged_into_worktree {
            store.update_task(&t.id, |task| {
                task.status = "done".into();
                task.commit = Some(short.clone());
                task.merged_at = Some(merged_ts);
                task.merge_retries = 0;
                task.merge_feedback = None;
            })?;
            let _ = metrics::record_merge_outcome(&store.root, &t.id, "merged", merge_s);
            if skip_dup_verify {
                let _ = store.append_step(
                    &t.id,
                    "phase_end",
                    "merge",
                    Some(merge_s),
                    format!("Merge finished ({merge_s}s)"),
                );
            }
            let _ = store.append_step(
                &t.id,
                "done",
                "merged",
                None,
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
        // Incrementally refresh any invalidated base coverage recordings in the background so
        // `merge-queue` returns immediately while keeping future `verify --changed` runs narrow.
        let non_orch_changed = touched
            .lines()
            .any(|l| !l.trim().is_empty() && !l.starts_with("crates/wc-dev/src/orch"));
        if non_orch_changed {
            spawn_coverage_refresh(repo_root, wc_dev_exe);
        }
        return Ok(());
    }

    // Verification failed.
    let err_text = verify_result.unwrap_err();
    let _ = pool::release_slot(&store.pool, "merge", base_branch);

    if batch.len() == 1 {
        let t = &batch[0];
        let merge_s = t_merge.elapsed().as_secs();
        let escalated = handle_culprit(
            store,
            &t.id,
            base_branch,
            &format!("Merge-queue `wc-dev {verify_label}` failed:\n{}", extract_failure_summary(&err_text)),
            merge_s,
        )?;
        if escalated {
            report.blocked.push(t.id.clone());
        }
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

/// Auto-requeue mechanical merge conflicts / post-merge verify failures for a worker to resolve
/// against the latest `base_branch` up to `policy.max_ci_rounds` times. Only escalates to
/// `blocked_on_decision` (human Decide column) after bounded autonomous retries are exhausted.
/// Returns `true` if escalated to human decision, `false` if auto-requeued.
fn handle_culprit(
    store: &Store,
    task_id: &str,
    base_branch: &str,
    reason: &str,
    merge_s: u64,
) -> Result<bool> {
    let q = store.load_queue()?;
    let max_retries = q.policy.max_ci_rounds.max(1);
    let current = q
        .tasks
        .iter()
        .find(|t| t.id == task_id)
        .map(|t| t.merge_retries)
        .unwrap_or(0);
    if current < max_retries {
        let attempt = current + 1;
        store.update_task(task_id, |t| {
            t.status = "queued".into();
            t.merge_retries = attempt;
            t.merge_feedback = Some(reason.to_string());
            t.decision_prompt = None;
        })?;
        let _ = metrics::record_merge_outcome(&store.root, task_id, "merge_retry", merge_s);
        let _ = store.append_step(task_id, "phase_end", "merge", Some(merge_s), format!("Merge ended ({merge_s}s)"));
        store.append_step(
            task_id,
            "warn",
            "merge_retry",
            None,
            format!(
                "Merge-queue conflict/failure with {base_branch} — auto-requeued for worker resolution ({attempt}/{max_retries})"
            ),
        )?;
        Ok(false)
    } else {
        store.update_task(task_id, |t| {
            t.status = "blocked_on_decision".into();
            t.decision_prompt = Some(format!(
                "Merge-queue failed after {max_retries} autonomous resolution attempt(s):\n{reason}"
            ));
        })?;
        let _ = metrics::record_merge_outcome(&store.root, task_id, "merge_blocked", merge_s);
        let _ = store.append_step(task_id, "phase_end", "merge", Some(merge_s), format!("Merge ended ({merge_s}s)"));
        store.append_step(task_id, "error", "blocked", None, format!("Merge-queue BLOCKED: {task_id}"))?;
        Ok(true)
    }
}

fn run_merge_verify(
    store: &Store,
    batch: &[Task],
    exe: &Path,
    args: &[&str],
    cwd: &Path,
) -> Result<std::result::Result<(), String>> {
    let mut child = Command::new(exe)
        .args(args)
        .current_dir(cwd)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .with_context(|| format!("spawning {} {}", exe.display(), args.join(" ")))?;
    let stdout = child.stdout.take().expect("piped stdout");
    let stderr = child.stderr.take().expect("piped stderr");
    let err_thread = std::thread::spawn(move || {
        let mut s = String::new();
        let mut r = BufReader::new(stderr);
        let _ = r.read_to_string(&mut s);
        s
    });
    let mut out_buf = String::new();
    let mut done: u32 = 0;
    let mut total: Option<u32> = None;
    for line in BufReader::new(stdout).lines() {
        let Ok(line) = line else {
            break;
        };
        out_buf.push_str(&line);
        out_buf.push('\n');
        let trimmed = line.trim();
        if total.is_none()
            && let Some(n) = parse_verify_eligible(trimmed)
        {
            total = Some(n);
            set_merge_progress(store, batch, "verify", Some(0), Some(n), &format!("0/{n} checks"));
        }
        if trimmed.starts_with("ok ")
            || trimmed.starts_with("same ")
            || trimmed.starts_with("FAIL ")
            || trimmed.starts_with("blocked ")
        {
            done += 1;
            let kind = if trimmed.starts_with("FAIL ") { "error" } else { "check" };
            let short = if trimmed.chars().count() > 120 {
                let prefix: String = trimmed.chars().take(117).collect();
                format!("{prefix}...")
            } else {
                trimmed.to_string()
            };
            set_merge_progress(store, batch, "verify", Some(done), total, &short);
            for t in batch {
                let _ = store.append_feed(&t.id, kind, &short);
            }
        }
    }
    let status = child.wait()?;
    let err_buf = err_thread.join().unwrap_or_default();
    if !err_buf.is_empty() {
        out_buf.push('\n');
        out_buf.push_str(&err_buf);
    }
    if status.success() {
        Ok(Ok(()))
    } else {
        Ok(Err(out_buf))
    }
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

#[cfg(test)]
mod tests {
    use super::{blocking_dirty_paths, handle_culprit};
    use crate::orch::state::{Policy, QueueFile, Store, Task};
    use std::fs;

    #[test]
    fn board_html_dirty_does_not_block_merge_queue_even_when_porcelain_is_trimmed() {
        assert!(blocking_dirty_paths("M crates/wc-dev/src/orch/board.html").is_empty());
        assert!(blocking_dirty_paths(" M crates/wc-dev/src/orch/board.html\n").is_empty());
        assert_eq!(
            blocking_dirty_paths("M crates/wc-dev/src/orch/board.html\n M src/main.rs"),
            vec!["src/main.rs"]
        );
    }

    #[test]
    fn merge_conflict_auto_requeues_until_retries_exhausted() {
        let dir = std::env::temp_dir().join(format!("wc-orch-remerge-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let store = Store::open(Some(dir.clone()), Some(dir.join("pool"))).unwrap();
        let q = QueueFile {
            policy: Policy {
                max_ci_rounds: 2,
                ..Policy::default()
            },
            tasks: vec![Task {
                id: "card-x".into(),
                priority: "P0".into(),
                status: "merging".into(),
                title: "Conflict test".into(),
                design_ref: None,
                depends_on: vec![],
                worker: None,
                reviewer: None,
                deletes: None,
                proof: None,
                branch: None,
                lane: None,
                commit: None,
                started_at: None,
                merged_at: None,
                tags: vec![],
                notes: None,
                decision_prompt: None,
                decision_answer: None,
                merge_retries: 0,
                merge_feedback: None,
            }],
        };
        store.save_queue(&q).unwrap();

        assert!(!handle_culprit(&store, "card-x", "main", "CONFLICT a.rs", 2).unwrap());
        let t1 = &store.load_queue().unwrap().tasks[0];
        assert_eq!(t1.status, "queued");
        assert_eq!(t1.merge_retries, 1);
        assert!(t1.merge_feedback.as_deref().unwrap().contains("CONFLICT a.rs"));

        assert!(!handle_culprit(&store, "card-x", "main", "CONFLICT a.rs again", 3).unwrap());
        let t2 = &store.load_queue().unwrap().tasks[0];
        assert_eq!(t2.status, "queued");
        assert_eq!(t2.merge_retries, 2);

        assert!(handle_culprit(&store, "card-x", "main", "CONFLICT a.rs third", 4).unwrap());
        let t3 = &store.load_queue().unwrap().tasks[0];
        assert_eq!(t3.status, "blocked_on_decision");
        assert!(t3.decision_prompt.as_deref().unwrap().contains("2 autonomous resolution"));
        let _ = fs::remove_dir_all(&dir);
    }
}
