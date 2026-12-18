//! Deterministic Stripe-Minions blueprint runner for a single task in a pool slot:
//!   SPEC -> IMPLEMENT (Astra/Claude) -> VERIFY (0-token wc-dev)
//!        -> FIX (max 2 fresh rounds) -> REVIEW (optional single-pass Opus diff-only) -> ready
use crate::orch::{
    metrics::{self, CardMetrics, CmdTiming, SuiteCount},
    pool,
    state::{
        ModelInfo, SlotState, Store, Task, VerifyPermit, check_disk_headroom, kill_process_tree, now_unix,
        parse_verify_eligible,
    },
};
use anyhow::{Context, Result, bail};
use std::{
    collections::BTreeMap,
    fs::{self, File},
    io::{BufRead, BufReader, Read, Seek, SeekFrom, Write},
    path::{Path, PathBuf},
    process::{Command, Stdio},
    time::{Duration, Instant},
};

const WORKER_TIMEOUT_SECS: u64 = 2700; // 45 min hard wall fuse per worker invocation
const CLAUDE_EFFORT: &str = "medium";

#[derive(Debug, Clone)]
pub struct WorkerOutcome {
    pub turns: u32,
    pub tokens: u64,
    pub exit_ok: bool,
    pub capped: Option<String>,
    pub last_message: String,
    pub cmds: Vec<CmdTiming>,
}

struct MetricsAccum {
    started: Instant,
    prepare_s: u64,
    implement_s: u64,
    verify_wait_s: u64,
    verify_s: u64,
    fix_s: u64,
    review_s: u64,
    fix_rounds: u32,
    cmds: Vec<CmdTiming>,
    uncached_suites: Vec<SuiteCount>,
}

impl MetricsAccum {
    fn new() -> Self {
        Self {
            started: Instant::now(),
            prepare_s: 0,
            implement_s: 0,
            verify_wait_s: 0,
            verify_s: 0,
            fix_s: 0,
            review_s: 0,
            fix_rounds: 0,
            cmds: Vec::new(),
            uncached_suites: Vec::new(),
        }
    }

    fn flush(&self, store: &Store, task_id: &str, worker: &str, outcome: &str, steps: u32, tokens: u64) {
        let (cmd_count, cmd_failed, slowest_cmds, repeat_failures) = metrics::summarize_commands(&self.cmds);
        let entry = CardMetrics {
            ts: now_unix(),
            task_id: task_id.to_string(),
            worker: worker.to_string(),
            outcome: outcome.to_string(),
            total_s: self.started.elapsed().as_secs(),
            prepare_s: self.prepare_s,
            implement_s: self.implement_s,
            verify_wait_s: self.verify_wait_s,
            verify_s: self.verify_s,
            fix_s: self.fix_s,
            review_s: self.review_s,
            merge_s: 0,
            fix_rounds: self.fix_rounds,
            steps,
            tokens,
            cmd_count,
            cmd_failed,
            slowest_cmds,
            repeat_failures,
            uncached_suites: self.uncached_suites.clone(),
        };
        let _ = metrics::append(&store.root, &entry);
    }
}

pub fn run_task(
    store: &Store,
    repo_root: &Path,
    wc_dev_exe: &Path,
    slot_name: &str,
    task_id: &str,
) -> Result<String> {
    check_disk_headroom(&store.pool)?;
    let queue = store.load_queue()?;
    let policy = queue.policy.clone();
    let mut task = queue
        .tasks
        .into_iter()
        .find(|t| t.id == task_id)
        .ok_or_else(|| anyhow::anyhow!("unknown task id: {task_id}"))?;

    let worker_kind = validate_worker(task.effective_worker())?;
    let branch = task.branch_name();

    // Spec check: if marked spec_needed, do not run until Sean approves.
    if task.status == "spec_needed" {
        bail!("task {task_id} is waiting for spec approval");
    }
    store.clear_cancel(task_id);

    store.append_feed(
        task_id,
        "phase",
        format!("Starting on {slot_name} (branch {branch}, worker {worker_kind})"),
    )?;
    let now_start = now_unix();
    let card_started_at = task.started_at.unwrap_or(now_start);
    store.update_task(task_id, |t| {
        t.status = "in_progress".into();
        t.branch = Some(branch.clone());
        t.attempts = t.attempts.saturating_add(1);
        t.decision_answer = None;
        if t.started_at.is_none() {
            t.started_at = Some(card_started_at);
        }
    })?;
    slot_claim(
        store,
        slot_name,
        task_id,
        &branch,
        &worker_kind,
        card_started_at,
        "Preparing worktree slot",
    )?;

    let mut m = MetricsAccum::new();
    let t_prep = Instant::now();
    let has_existing_commits = pool::git_ok(
        repo_root,
        &["show-ref", "--verify", "--quiet", &format!("refs/heads/{branch}")],
    );
    let slot_dir = pool::prepare_slot(
        repo_root,
        &store.pool,
        slot_name,
        &policy.base_branch,
        &branch,
        !has_existing_commits,
    )?;
    m.prepare_s = t_prep.elapsed().as_secs();

    let spec_text = load_spec(store, &task);
    let decisions = store.matching_decisions(&task)?;

    // Detect any pre-existing merge conflict against base_branch BEFORE IMPLEMENT starts so the
    // worker resolves it up front instead of coding on top of an unmergeable branch.
    let mut pre_conflict = match pool::sync_with_base(&slot_dir, &policy.base_branch)? {
        pool::BaseSync::Conflict(detail) => {
            store.append_feed(
                task_id,
                "warn",
                format!("Branch conflicts with {} at start; instructing worker to resolve first", policy.base_branch),
            )?;
            Some(detail)
        }
        pool::BaseSync::Merged => {
            store.append_feed(task_id, "info", format!("Synced branch with latest {}", policy.base_branch))?;
            None
        }
        _ => None,
    };
    if let Some(detail) = pre_conflict.take() {
        let prev = task.merge_feedback.take().unwrap_or_default();
        task.merge_feedback = Some(if prev.is_empty() {
            detail
        } else {
            format!("{prev}\n\n{detail}")
        });
    }

    let prior_commits = pool::git(
        &slot_dir,
        &["log", "--oneline", &format!("{}..HEAD", policy.base_branch)],
    )
    .unwrap_or_default();

    // Phase 1: IMPLEMENT
    let impl_prompt = build_implement_prompt(&task, &spec_text, &decisions, &prior_commits, &policy.base_branch);
    store.append_step(task_id, "phase", "impl", None, format!("IMPLEMENT ({worker_kind})"))?;
    slot_phase(store, slot_name, "IMPLEMENT", &worker_kind, 0, "Launching worker")?;

    let mut total_turns: u32 = 0;
    let mut total_tokens: u64 = 0;

    let t_impl = Instant::now();
    let outcome = invoke_worker(
        store,
        slot_name,
        task_id,
        &worker_kind,
        &slot_dir,
        wc_dev_exe,
        &impl_prompt,
        0,
        0,
        None,
    )?;
    let impl_s = t_impl.elapsed().as_secs();
    m.implement_s = impl_s;
    let _ = store.append_step(task_id, "phase_end", "impl", Some(impl_s), format!("IMPLEMENT finished ({impl_s}s)"));
    m.cmds.extend(outcome.cmds);
    total_turns += outcome.turns;
    total_tokens += outcome.tokens;

    if store.is_cancelled(task_id) {
        m.flush(store, task_id, &worker_kind, "cancelled", total_turns, total_tokens);
        return cancel_task(store, slot_name, &policy.base_branch, task_id);
    }
    if !outcome.exit_ok && outcome.capped.is_none() {
        store.append_feed(task_id, "warn", "Worker exited non-zero; proceeding to VERIFY to inspect diff")?;
    }
    if let Some(reason) = outcome.capped {
        m.flush(store, task_id, &worker_kind, "blocked", total_turns, total_tokens);
        return block_task(
            store,
            slot_name,
            &policy.base_branch,
            task_id,
            &format!("Worker hit cap during IMPLEMENT: {reason}. Review diff on branch {branch} or approve retry."),
        );
    }

    // Phase 2: VERIFY + bounded FIX loop (hard max policy.max_ci_rounds)
    let mut ci_round: u32 = 0;
    loop {
        if store.is_cancelled(task_id) {
            m.flush(store, task_id, &worker_kind, "cancelled", total_turns, total_tokens);
            return cancel_task(store, slot_name, &policy.base_branch, task_id);
        }
        // Auto-commit any forgotten uncommitted edits before syncing/verifying so we never burn a
        // full FIX round solely because the worker left a dirty tree.
        if let Some(sha) = autosave_wip(&slot_dir, task_id) {
            let _ = store.append_feed(
                task_id,
                "info",
                format!("Auto-committed uncommitted edits ({sha}) before VERIFY"),
            );
        }
        // Check mergeability against base_branch BEFORE even waiting for a verify permit so we
        // NEVER burn 20+ minutes verifying a branch guaranteed to conflict at merge-queue.
        let pre_sync = pool::sync_with_base(&slot_dir, &policy.base_branch)?;
        let verify_res = if let pool::BaseSync::Conflict(detail) = pre_sync {
            Err(format!(
                "Branch conflicts with {} (refusing to run VERIFY on an unmergeable branch — run `git merge {}`, resolve conflicts, drop unrelated edits outside spec, and commit):\n{detail}",
                policy.base_branch, policy.base_branch
            ))
        } else {
            if pre_sync == pool::BaseSync::Merged {
                let _ = store.append_feed(
                    task_id,
                    "info",
                    format!("Synced branch with latest {} before VERIFY", policy.base_branch),
                );
            }
            store.update_task(task_id, |t| t.status = "verifying".into())?;
            slot_phase(
                store,
                slot_name,
                "VERIFY",
                &worker_kind,
                ci_round,
                "Acquiring verify slot...",
            )?;
            let t_wait = Instant::now();
            let Some(_verify_permit) = acquire_verify_permit(store, slot_name, task_id, task.priority_rank(), policy.max_verify)? else {
                let w_s = t_wait.elapsed().as_secs();
                m.verify_wait_s += w_s;
                let _ = store.append_step(task_id, "phase_end", "verify_wait", Some(w_s), format!("Verify wait ended ({w_s}s)"));
                m.flush(store, task_id, &worker_kind, "cancelled", total_turns, total_tokens);
                return cancel_task(store, slot_name, &policy.base_branch, task_id);
            };
            let wait_s = t_wait.elapsed().as_secs();
            m.verify_wait_s += wait_s;
            if wait_s > 0 {
                let _ = store.append_step(task_id, "phase_end", "verify_wait", Some(wait_s), format!("Verify wait finished ({wait_s}s)"));
            }
            // Re-check mergeability after acquiring permit in case base_branch advanced while waiting.
            let res = match pool::sync_with_base(&slot_dir, &policy.base_branch)? {
                pool::BaseSync::Conflict(detail) => Err(format!(
                    "Branch conflicts with {} (refusing to run VERIFY on an unmergeable branch — run `git merge {}`, resolve conflicts, drop unrelated edits outside spec, and commit):\n{detail}",
                    policy.base_branch, policy.base_branch
                )),
                sync => {
                    if sync == pool::BaseSync::Merged {
                        let _ = store.append_feed(
                            task_id,
                            "info",
                            format!("Synced branch with latest {} before VERIFY", policy.base_branch),
                        );
                    }
                    slot_activity(store, slot_name, "Running wc-dev lint + verify --changed")?;
                    let _ = store.append_step(task_id, "phase", "verify", None, "VERIFY (lint + verify --changed)");
                    let t_ver = Instant::now();
                    let r = verify_slot(
                        store,
                        slot_name,
                        task_id,
                        &slot_dir,
                        wc_dev_exe,
                        &policy.base_branch,
                        &mut m.uncached_suites,
                    )?;
                    let ver_s = t_ver.elapsed().as_secs();
                    m.verify_s += ver_s;
                    let _ = store.append_step(task_id, "phase_end", "verify", Some(ver_s), format!("VERIFY finished ({ver_s}s)"));
                    r
                }
            };
            drop(_verify_permit);
            res
        };
        if store.is_cancelled(task_id) {
            m.flush(store, task_id, &worker_kind, "cancelled", total_turns, total_tokens);
            return cancel_task(store, slot_name, &policy.base_branch, task_id);
        }
        match verify_res {
            Ok(()) => {
                store.append_feed(task_id, "check", "VERIFY passed (lint + verify --changed + privacy)")?;
                break;
            }
            Err(failure_excerpt) => {
                store.append_feed(
                    task_id,
                    "warn",
                    format!("VERIFY failed (round {}/{}): {}", ci_round, policy.max_ci_rounds, first_line(&failure_excerpt)),
                )?;
                if ci_round >= policy.max_ci_rounds {
                    m.fix_rounds = ci_round;
                    m.flush(store, task_id, &worker_kind, "blocked", total_turns, total_tokens);
                    return block_task(
                        store,
                        slot_name,
                        &policy.base_branch,
                        task_id,
                        &format!(
                            "VERIFY failed after {} fix round(s) on branch {branch}:\n{}",
                            policy.max_ci_rounds,
                            extract_failure_summary(&failure_excerpt, 45)
                        ),
                    );
                }
                ci_round += 1;
                m.fix_rounds = ci_round;
                let diff_stat = pool::git(&slot_dir, &["diff", "--stat", &format!("{}...HEAD", policy.base_branch)])
                    .unwrap_or_default();
                let fix_prompt = build_fix_prompt(&task, &spec_text, &diff_stat, &failure_excerpt);
                store.append_step(
                    task_id,
                    "phase",
                    "fix",
                    None,
                    format!("FIX round {ci_round}/{} ({worker_kind})", policy.max_ci_rounds),
                )?;
                slot_phase(
                    store,
                    slot_name,
                    &format!("FIX-{ci_round}"),
                    &worker_kind,
                    ci_round,
                    "Spawning fresh fix worker",
                )?;
                let t_fix = Instant::now();
                let fix_out = invoke_worker(
                    store,
                    slot_name,
                    task_id,
                    &worker_kind,
                    &slot_dir,
                    wc_dev_exe,
                    &fix_prompt,
                    total_turns,
                    total_tokens,
                    None,
                )?;
                let fix_s = t_fix.elapsed().as_secs();
                m.fix_s += fix_s;
                let _ = store.append_step(task_id, "phase_end", "fix", Some(fix_s), format!("FIX round {ci_round} finished ({fix_s}s)"));
                m.cmds.extend(fix_out.cmds);
                total_turns += fix_out.turns;
                total_tokens += fix_out.tokens;
                if store.is_cancelled(task_id) {
                    m.flush(store, task_id, &worker_kind, "cancelled", total_turns, total_tokens);
                    return cancel_task(store, slot_name, &policy.base_branch, task_id);
                }
                if let Some(reason) = fix_out.capped {
                    m.flush(store, task_id, &worker_kind, "blocked", total_turns, total_tokens);
                    return block_task(
                        store,
                        slot_name,
                        &policy.base_branch,
                        task_id,
                        &format!("Fix worker round {ci_round} hit cap: {reason}"),
                    );
                }
            }
        }
    }

    // Phase 3: Optional single-pass diff-only Opus review
    if store.is_cancelled(task_id) {
        m.flush(store, task_id, &worker_kind, "cancelled", total_turns, total_tokens);
        return cancel_task(store, slot_name, &policy.base_branch, task_id);
    }
    if task.reviewer.as_deref() == Some("opus-diff-only") {
        store.update_task(task_id, |t| t.status = "reviewing".into())?;
        store.append_step(task_id, "phase", "review", None, "REVIEW (opus diff-only)")?;
        slot_phase(
            store,
            slot_name,
            "REVIEW",
            "opus",
            ci_round,
            "Single-pass Opus diff review",
        )?;
        let diff_stat = pool::git(&slot_dir, &["diff", "--stat", &format!("{}...HEAD", policy.base_branch)])
            .unwrap_or_default();
        let diff_text = pool::git(&slot_dir, &["diff", &format!("{}...HEAD", policy.base_branch)])
            .unwrap_or_default();
        let review_prompt = build_review_prompt(&task, &spec_text, &decisions, &policy.base_branch, &diff_stat, &diff_text);
        let t_rev = Instant::now();
        let rev_out = invoke_worker(
            store,
            slot_name,
            task_id,
            "claude",
            &slot_dir,
            wc_dev_exe,
            &review_prompt,
            total_turns,
            total_tokens,
            Some("opus"),
        )?;
        let rev_s = t_rev.elapsed().as_secs();
        m.review_s += rev_s;
        let _ = store.append_step(task_id, "phase_end", "review", Some(rev_s), format!("REVIEW finished ({rev_s}s)"));
        total_turns += rev_out.turns;
        total_tokens += rev_out.tokens;
        if store.is_cancelled(task_id) {
            m.flush(store, task_id, &worker_kind, "cancelled", total_turns, total_tokens);
            return cancel_task(store, slot_name, &policy.base_branch, task_id);
        }

        if let Some(verdict) = parse_review_verdict(&rev_out.last_message) {
            if !verdict.backlog.is_empty() {
                let note = format!("Review backlog (non-blocking): {}", verdict.backlog.join("; "));
                store.append_feed(task_id, "info", note)?;
                store.update_task(task_id, |t| {
                    for item in &verdict.backlog {
                        if !t.review_backlog.contains(item) {
                            t.review_backlog.push(item.clone());
                        }
                    }
                })?;
            }
            if verdict.verdict == "must_fix" && !verdict.must_fix.is_empty() {
                let items = verdict.must_fix.join("\n- ");
                store.append_step(task_id, "warn", "review_fix", None, format!("Review requested must_fix:\n- {items}"))?;
                let fix_prompt = build_fix_prompt(&task, &spec_text, "", &format!("Reviewer must-fix items (strictly in spec):\n- {items}"));
                slot_phase(
                    store,
                    slot_name,
                    "REVIEW-FIX",
                    &worker_kind,
                    ci_round,
                    "Fixing review must-fix items",
                )?;
                let t_rfix = Instant::now();
                let fix_out = invoke_worker(
                    store,
                    slot_name,
                    task_id,
                    &worker_kind,
                    &slot_dir,
                    wc_dev_exe,
                    &fix_prompt,
                    total_turns,
                    total_tokens,
                    None,
                )?;
                let rfix_s = t_rfix.elapsed().as_secs();
                m.fix_s += rfix_s;
                let _ = store.append_step(task_id, "phase_end", "review_fix", Some(rfix_s), format!("REVIEW-FIX finished ({rfix_s}s)"));
                m.cmds.extend(fix_out.cmds);
                total_turns += fix_out.turns;
                total_tokens += fix_out.tokens;
                if store.is_cancelled(task_id) {
                    m.flush(store, task_id, &worker_kind, "cancelled", total_turns, total_tokens);
                    return cancel_task(store, slot_name, &policy.base_branch, task_id);
                }
                slot_phase(
                    store,
                    slot_name,
                    "VERIFY",
                    &worker_kind,
                    ci_round,
                    "Acquiring verify slot after review fixes...",
                )?;
                let t_wait2 = Instant::now();
                let Some(_verify_permit2) = acquire_verify_permit(store, slot_name, task_id, task.priority_rank(), policy.max_verify)? else {
                    let w_s = t_wait2.elapsed().as_secs();
                    m.verify_wait_s += w_s;
                    let _ = store.append_step(task_id, "phase_end", "verify_wait", Some(w_s), format!("Verify wait ended ({w_s}s)"));
                    m.flush(store, task_id, &worker_kind, "cancelled", total_turns, total_tokens);
                    return cancel_task(store, slot_name, &policy.base_branch, task_id);
                };
                let wait2_s = t_wait2.elapsed().as_secs();
                m.verify_wait_s += wait2_s;
                if wait2_s > 0 {
                    let _ = store.append_step(task_id, "phase_end", "verify_wait", Some(wait2_s), format!("Verify wait finished ({wait2_s}s)"));
                }
                slot_activity(store, slot_name, "Re-running verify after review fixes")?;
                let _ = store.append_step(task_id, "phase", "verify", None, "VERIFY (after review fixes)");
                let t_ver2 = Instant::now();
                let ver2 = verify_slot(
                    store,
                    slot_name,
                    task_id,
                    &slot_dir,
                    wc_dev_exe,
                    &policy.base_branch,
                    &mut m.uncached_suites,
                )?;
                drop(_verify_permit2);
                let ver2_s = t_ver2.elapsed().as_secs();
                m.verify_s += ver2_s;
                let _ = store.append_step(task_id, "phase_end", "verify", Some(ver2_s), format!("VERIFY finished ({ver2_s}s)"));
                if store.is_cancelled(task_id) {
                    m.flush(store, task_id, &worker_kind, "cancelled", total_turns, total_tokens);
                    return cancel_task(store, slot_name, &policy.base_branch, task_id);
                }
                if let Err(err) = ver2 {
                    m.flush(store, task_id, &worker_kind, "blocked", total_turns, total_tokens);
                    return block_task(
                        store,
                        slot_name,
                        &policy.base_branch,
                        task_id,
                        &format!(
                            "Post-review VERIFY failed on {branch}:\n{}",
                            extract_failure_summary(&err, 45)
                        ),
                    );
                }
            } else {
                store.append_feed(task_id, "check", "REVIEW approved")?;
            }
        } else {
            store.append_feed(task_id, "info", "REVIEW completed (no structured must_fix emitted; proceeding)")?;
        }
    }

    if store.is_cancelled(task_id) {
        m.flush(store, task_id, &worker_kind, "cancelled", total_turns, total_tokens);
        return cancel_task(store, slot_name, &policy.base_branch, task_id);
    }
    let head = pool::git(&slot_dir, &["rev-parse", "--short", "HEAD"])?;
    store.update_task(task_id, |t| {
        t.status = "ready".into();
        t.branch = Some(branch.clone());
        t.commit = Some(head.clone());
        t.merge_feedback = None;
    })?;
    m.flush(store, task_id, &worker_kind, "ready", total_turns, total_tokens);
    clear_slot(store, slot_name)?;
    pool::release_slot(&store.pool, slot_name, &policy.base_branch)?;
    store.append_step(
        task_id,
        "done",
        "ready",
        None,
        format!(
            "READY for merge-queue ({branch} @ {head}, {}s total: impl {}s / verify {}s / rev {}s, {total_turns} steps, {}k tok)",
            m.started.elapsed().as_secs(),
            m.implement_s,
            m.verify_s,
            m.review_s,
            total_tokens / 1000
        ),
    )?;
    Ok(format!("ready:{head}"))
}

fn validate_worker(worker: &str) -> Result<String> {
    match worker.to_lowercase().as_str() {
        "astra" | "codex" => Ok("astra".into()),
        "claude" | "sonnet" | "opus" => Ok("claude".into()),
        "neon" | "gemini" => bail!(
            "worker '{worker}' is blocked by D003 (channel/message-model/nav run on Astra or Claude, never Neon)"
        ),
        other => bail!("unknown worker '{other}' (expected 'astra' or 'claude')"),
    }
}

fn load_spec(store: &Store, task: &Task) -> String {
    let path = store.spec_path(&task.id);
    if let Ok(text) = fs::read_to_string(&path)
        && !text.trim().is_empty()
    {
        return text;
    }
    let mut s = format!("# {}\n\n", task.title);
    if let Some(r) = &task.design_ref {
        s.push_str(&format!("Design reference: `{r}`\n"));
    }
    if let Some(d) = &task.deletes {
        s.push_str(&format!("Must delete: {d}\n"));
    }
    if let Some(p) = &task.proof {
        s.push_str(&format!("Required proof: {p}\n"));
    }
    if let Some(n) = &task.notes {
        s.push_str(&format!("\nNotes:\n{n}\n"));
    }
    s
}

fn format_decisions(decisions: &[crate::orch::state::Decision]) -> String {
    if decisions.is_empty() {
        return String::new();
    }
    let mut out = String::from("\n## Applicable Human Decisions (verbatim, binding)\n");
    for d in decisions {
        out.push_str(&format!("- **{}**: {}\n", d.id, d.rule));
    }
    out
}

fn build_implement_prompt(
    task: &Task,
    spec: &str,
    decisions: &[crate::orch::state::Decision],
    prior_commits: &str,
    base_branch: &str,
) -> String {
    let answer = task
        .decision_answer
        .as_deref()
        .map(|a| format!("\n## Human Decision Answer\n{a}\n"))
        .unwrap_or_default();
    let merge_fb = task
        .merge_feedback
        .as_deref()
        .map(|fb| {
            format!(
                "\n## Merge-Queue Feedback (auto-requeued — resolve against latest base branch and re-verify)\n\
                 Run `git merge {base_branch}` (or resolve the listed files), revert any unrelated edits, verify cleanly, and commit.\n\
                 ```\n{fb}\n```\n"
            )
        })
        .unwrap_or_default();
    let prior = if prior_commits.trim().is_empty() {
        String::new()
    } else {
        format!(
            "\n## Existing Commits on This Branch (continue from here, do not redo completed work)\n```\n{}\n```\n",
            prior_commits.trim()
        )
    };
    format!(
        "You are an autonomous implementation worker in an isolated git worktree.\n\
         Task ID: `{id}`\n\
         Title: {title}\n\
         \n\
         ## Spec\n\
         {spec}\n\
         {decisions}\
         {answer}\
         {merge_fb}\
         {prior}\
         ## Rules (strict)\n\
         1. Removing obsolete code is top priority — never keep backwards-compatibility shims or old versions.\n\
         2. Stay strictly inside the task spec; do not touch `player/`, `crates/wc-dev/src/orch/` (unless this task is explicitly an orch task), or unrelated subsystems.\n\
         3. `wc-dev` is on PATH. Never run bare `cargo` — always run `wc-dev cargo ...` directly (no path variables).\n\
         4. NEVER run `wc-dev verify all`, `wc-dev verify --changed`, or any test unrelated to your task during IMPLEMENT. Run ONLY `wc-dev lint` and the exact targeted test(s) for the files you are changing; the orchestrator runs impact-scoped verification automatically.\n\
         5. Leave the working tree clean with all changes committed on the current branch.\n\
         6. Keep your final reply concise: files changed, code deleted, and tests run.\n",
        id = task.id,
        title = task.title,
        spec = spec.trim(),
        decisions = format_decisions(decisions),
        answer = answer,
        merge_fb = merge_fb,
        prior = prior,
    )
}

fn build_fix_prompt(
    task: &Task,
    spec: &str,
    diff_stat: &str,
    failure: &str,
) -> String {
    format!(
        "You are a fresh fix worker in an isolated git worktree for task `{id}` ({title}).\n\
         A prior attempt failed deterministic verification. Fix ONLY the root cause of the failure below\n\
         without weakening tests, bypassing checks, or introducing shims.\n\
         \n\
         ## Spec\n\
         {spec}\n\
         \n\
         ## Current Branch Diff Summary\n\
         {diff_stat}\n\
         \n\
         ## Failure Excerpt\n\
         ```\n\
         {failure}\n\
         ```\n\
         \n\
         `wc-dev` is on PATH. Run ONLY `wc-dev lint` and the specific failing test(s) — NEVER run `wc-dev verify --changed` or `wc-dev verify all` during FIX (the orchestrator runs `verify --changed` automatically under its verify lock). Commit your fix cleanly on this branch.\n",
        id = task.id,
        title = task.title,
        spec = spec.trim(),
        diff_stat = diff_stat.trim(),
        failure = extract_failure_summary(failure, 90),
    )
}

fn build_review_prompt(
    task: &Task,
    spec: &str,
    decisions: &[crate::orch::state::Decision],
    base_branch: &str,
    diff_stat: &str,
    diff: &str,
) -> String {
    const MAX_INLINE_DIFF_BYTES: usize = 60_000;
    let truncated_diff = if diff.len() > MAX_INLINE_DIFF_BYTES {
        let cut = diff.floor_char_boundary(MAX_INLINE_DIFF_BYTES);
        format!(
            "{}\n\n... [inline diff truncated at {cut} of {} bytes — inspect the remaining files in the worktree with `git diff {base_branch}...HEAD -- <path>` before approving] ...",
            &diff[..cut],
            diff.len()
        )
    } else {
        diff.to_string()
    };
    let stat_section = if diff_stat.trim().is_empty() {
        String::new()
    } else {
        format!("\n## Full Diff Stat (`git diff --stat {base_branch}...HEAD`)\n```\n{}\n```\n", diff_stat.trim())
    };
    format!(
        "You are a single-pass, diff-only reviewer for task `{id}` ({title}).\n\
         Judge STRICTLY against the spec and binding human decisions below.\n\
         Do NOT edit files. Do NOT invent new requirements or block on out-of-scope ideas.\n\
         Use `must_fix` ONLY for: (1) correctness bugs, broken invariants, or weakened/orphaned tests; \
         (2) kept shims, old versions, or duplicate owners; (3) violations of binding decisions (e.g. D010 no new Python features); \
         (4) missing required deletions/deliverables from the spec; or (5) `player/` privacy leaks.\n\
         ALWAYS put stale comments, doc wording, naming/style nits, and out-of-scope cleanup in `backlog` (non-blocking — never block a merge on comments or nits).\n\
         \n\
         ## Spec\n\
         {spec}\n\
         {decisions}\
         {stat_section}\
         \n\
         ## Diff\n\
         ```diff\n\
         {truncated_diff}\n\
         ```\n\
         \n\
         Reply with ONLY a JSON object:\n\
         {{\"verdict\": \"approve\" | \"must_fix\", \"must_fix\": [\"...\"], \"backlog\": [\"...\"]}}\n",
        id = task.id,
        title = task.title,
        spec = spec.trim(),
        decisions = format_decisions(decisions),
        stat_section = stat_section,
        truncated_diff = truncated_diff,
    )
}

#[derive(serde::Deserialize)]
struct ReviewVerdict {
    verdict: String,
    #[serde(default)]
    must_fix: Vec<String>,
    #[serde(default)]
    backlog: Vec<String>,
}

fn parse_review_verdict(text: &str) -> Option<ReviewVerdict> {
    let start = text.find('{')?;
    let end = text.rfind('}')?;
    if end <= start {
        return None;
    }
    serde_json::from_str::<ReviewVerdict>(&text[start..=end]).ok()
}

#[allow(clippy::too_many_arguments)]
fn invoke_worker(
    store: &Store,
    slot_name: &str,
    task_id: &str,
    worker: &str,
    slot_dir: &Path,
    wc_dev_exe: &Path,
    prompt: &str,
    base_turns: u32,
    base_tokens: u64,
    model_override: Option<&str>,
) -> Result<WorkerOutcome> {
    let last_msg_path = store.root.join("feeds").join(format!("{task_id}.last.txt"));
    let _ = fs::remove_file(&last_msg_path);

    let mut cmd = build_worker_command(worker, slot_dir, wc_dev_exe, &last_msg_path, model_override)?;
    cmd.stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());

    let mut child = cmd
        .spawn()
        .with_context(|| format!("spawning {worker} worker in {}", slot_dir.display()))?;
    let pid = child.id();
    let mut last_line = "Worker started".to_string();
    slot_pid(store, slot_name, pid, &last_line)?;

    if let Some(mut stdin) = child.stdin.take() {
        let _ = stdin.write_all(prompt.as_bytes());
    }

    let stdout = child.stdout.take().expect("piped stdout");
    let reader = BufReader::new(stdout);
    let started = Instant::now();
    let mut stream = WorkerStream::new(worker, model_override);
    let mut reported = ModelInfo::default();
    let mut report_model = |info: &ModelInfo| {
        if info != &reported
            && (info.model.is_some() || info.effort.is_some())
            && store.append_model(task_id, info).is_ok()
        {
            reported.clone_from(info);
        }
    };
    let mut last_text = String::new();
    let mut capped: Option<String> = None;
    let mut active_cmds: BTreeMap<String, (Instant, String)> = BTreeMap::new();
    let mut cmds: Vec<CmdTiming> = Vec::new();
    let mut last_reported_turns: u32 = 0;
    let mut last_reported_tokens: u64 = 0;

    for line in reader.lines() {
        let Ok(line) = line else {
            break;
        };
        if store.is_cancelled(task_id) {
            let _ = kill_process_tree(pid);
            let _ = child.kill();
            break;
        }
        if started.elapsed() > Duration::from_secs(WORKER_TIMEOUT_SECS) {
            capped = Some(format!("wall timeout ({WORKER_TIMEOUT_SECS}s)"));
            let _ = kill_process_tree(pid);
            let _ = child.kill();
            break;
        }
        if let Some(parsed) = stream.parse(&line) {
            if let Some((cid, ctext)) = parsed.cmd_started {
                active_cmds.insert(cid, (Instant::now(), ctext));
            }
            if let Some((cid, exit_code)) = parsed.cmd_completed
                && let Some((t0, ctext)) = active_cmds.remove(&cid)
            {
                cmds.push(CmdTiming {
                    cmd: ctext,
                    secs: t0.elapsed().as_secs(),
                    exit_code,
                });
            }
            if let Some(txt) = parsed.assistant_text {
                last_text = txt;
            }
            let (cur_turns, cur_tokens, info) = stream.usage();
            report_model(info);
            let usage_changed = cur_turns != last_reported_turns || cur_tokens != last_reported_tokens;
            let has_message = parsed.feed_msg.is_some();
            if let Some(feed_msg) = parsed.feed_msg {
                let _ = store.append_feed(task_id, parsed.kind, &feed_msg);
                last_line = feed_msg;
            }
            if has_message || usage_changed {
                last_reported_turns = cur_turns;
                last_reported_tokens = cur_tokens;
                let _ = slot_progress(
                    store,
                    slot_name,
                    base_turns + cur_turns,
                    base_tokens + cur_tokens,
                    &last_line,
                );
            }
        }
    }

    let status = child.wait().context("waiting for worker process")?;
    if let WorkerStream::Codex(tracker) = &mut stream {
        tracker.poll();
    }
    let (turns, tokens, info) = stream.usage();
    report_model(info);
    let last_message = fs::read_to_string(&last_msg_path)
        .ok()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or(last_text);

    Ok(WorkerOutcome {
        turns,
        tokens,
        exit_ok: status.success(),
        capped,
        last_message,
        cmds,
    })
}

fn build_worker_command(
    worker: &str,
    slot_dir: &Path,
    wc_dev_exe: &Path,
    last_msg_path: &Path,
    model_override: Option<&str>,
) -> Result<Command> {
    let mut cmd = if worker == "astra" {
        let mut c = Command::new("cmd");
        c.args([
            "/C",
            "codex",
            "exec",
            "-C",
            &slot_dir.to_string_lossy(),
            "--json",
            "--dangerously-bypass-approvals-and-sandbox",
            "-o",
            &last_msg_path.to_string_lossy(),
        ]);
        if let Some(m) = model_override {
            c.args(["-m", m]);
        }
        c.arg("-");
        c
    } else {
        let mut c = Command::new("claude");
        c.args([
            "-p",
            "--output-format",
            "stream-json",
            "--verbose",
            "--strict-mcp-config",
            "--dangerously-skip-permissions",
            "--effort",
            CLAUDE_EFFORT,
        ]);
        if let Some(m) = model_override {
            c.args(["--model", m]);
        }
        c
    };
    cmd.current_dir(slot_dir);
    if let Some(bin_dir) = wc_dev_exe.parent() {
        let mut paths = vec![bin_dir.to_path_buf()];
        if let Some(existing) = std::env::var_os("PATH") {
            paths.extend(std::env::split_paths(&existing));
        }
        if let Ok(joined) = std::env::join_paths(paths) {
            cmd.env("PATH", joined);
        }
    }
    Ok(cmd)
}

enum WorkerStream {
    Codex(CodexRolloutTracker),
    Claude(ClaudeUsageTracker),
}

impl WorkerStream {
    fn new(worker: &str, model_override: Option<&str>) -> Self {
        if worker == "astra" {
            Self::Codex(CodexRolloutTracker::default())
        } else {
            Self::Claude(ClaudeUsageTracker {
                model_info: ModelInfo {
                    model: model_override.map(String::from),
                    effort: Some(CLAUDE_EFFORT.into()),
                    ..Default::default()
                },
                ..Default::default()
            })
        }
    }

    fn usage(&self) -> (u32, u64, &ModelInfo) {
        match self {
            Self::Codex(c) => (c.turns, c.tokens, &c.model_info),
            Self::Claude(c) => (c.turns(), c.tokens(), &c.model_info),
        }
    }

    fn parse(&mut self, line: &str) -> Option<ParsedEvent> {
        let v: serde_json::Value = serde_json::from_str(line).ok()?;
        let ty = v["type"].as_str()?;
        match self {
            Self::Codex(c) => c.parse(ty, &v),
            Self::Claude(c) => c.parse(ty, &v),
        }
    }
}

#[derive(Default)]
struct ParsedEvent {
    kind: &'static str,
    feed_msg: Option<String>,
    assistant_text: Option<String>,
    cmd_started: Option<(String, String)>,
    cmd_completed: Option<(String, Option<i32>)>,
}

fn claude_usage_tokens(u: &serde_json::Value) -> u64 {
    u.get("input_tokens").and_then(|n| n.as_u64()).unwrap_or(0)
        + u.get("cache_creation_input_tokens").and_then(|n| n.as_u64()).unwrap_or(0)
        + u.get("cache_read_input_tokens").and_then(|n| n.as_u64()).unwrap_or(0)
        + u.get("output_tokens").and_then(|n| n.as_u64()).unwrap_or(0)
}

#[derive(Default)]
struct ClaudeUsageTracker {
    model_info: ModelInfo,
    per_msg: BTreeMap<String, u64>,
    anon_seq: u64,
    final_turns: Option<u32>,
    final_tokens: Option<u64>,
}

impl ClaudeUsageTracker {
    fn parse(&mut self, ty: &str, v: &serde_json::Value) -> Option<ParsedEvent> {
        let mut event = ParsedEvent::default();
        match ty {
            "system" if v["subtype"] == "init" && v["parent_tool_use_id"].is_null() => {
                if let Some(model) = v["model"].as_str() {
                    self.model_info.model = Some(model.into());
                }
                self.model_info.cli_version = v["claude_code_version"].as_str().map(String::from);
            }
            "assistant" => {
                let m = v.get("message")?;
                if v["parent_tool_use_id"].is_null()
                    && let Some(model) = m["model"].as_str()
                {
                    self.model_info.model = Some(model.into());
                }
                self.record_assistant(m["id"].as_str().map(String::from), claude_usage_tokens(&m["usage"]));
                event.kind = "tool";
                for block in m["content"].as_array().into_iter().flatten() {
                    match block["type"].as_str() {
                        Some("tool_use") => {
                            let name = block["name"].as_str().unwrap_or("tool");
                            event.feed_msg = Some(format!("tool: {name}"));
                        }
                        Some("text") => {
                            if let Some(t) = block["text"].as_str() {
                                event.assistant_text = Some(t.into());
                                event.feed_msg.get_or_insert_with(|| truncate(&first_line(t), 120));
                            }
                        }
                        _ => {}
                    }
                }
            }
            "result" => {
                let turns = v["num_turns"].as_u64().map(|n| n as u32);
                self.record_result(turns, claude_usage_tokens(&v["usage"]));
                event.assistant_text = v["result"].as_str().map(String::from);
            }
            _ => return None,
        }
        Some(event)
    }

    fn record_assistant(&mut self, msg_id: Option<String>, tokens: u64) {
        let key = msg_id.unwrap_or_else(|| {
            self.anon_seq += 1;
            format!("anon-{}", self.anon_seq)
        });
        let entry = self.per_msg.entry(key).or_insert(0);
        *entry = (*entry).max(tokens);
    }

    fn record_result(&mut self, num_turns: Option<u32>, tokens: u64) {
        if let Some(n) = num_turns
            && n > 0
        {
            self.final_turns = Some(n);
        }
        if tokens > 0 {
            self.final_tokens = Some(tokens);
        }
    }

    fn turns(&self) -> u32 {
        self.final_turns.unwrap_or(self.per_msg.len() as u32)
    }

    fn tokens(&self) -> u64 {
        let streamed: u64 = self.per_msg.values().sum();
        self.final_tokens.map(|f| f.max(streamed)).unwrap_or(streamed)
    }
}

/// Read only complete rollout records. Increasing cumulative token counts mark distinct turns.
#[derive(Default)]
struct CodexRolloutTracker {
    model_info: ModelInfo,
    thread_id: Option<String>,
    last_poll: Option<Instant>,
    path: Option<PathBuf>,
    offset: u64,
    turns: u32,
    tokens: u64,
}

impl CodexRolloutTracker {
    fn parse(&mut self, ty: &str, v: &serde_json::Value) -> Option<ParsedEvent> {
        match ty {
            "thread.started" => {
                self.thread_id = Some(v["thread_id"].as_str()?.into());
                self.poll();
            }
            "turn.started" => self.poll(),
            "turn.completed" => {
                self.poll();
                let usage = &v["usage"];
                let input = usage["input_tokens"].as_u64().unwrap_or(0);
                let output = usage["output_tokens"].as_u64().unwrap_or(0);
                self.record_turn_completed_floor(input + output);
            }
            _ => {
                let item = parse_codex_item(ty, &v["item"]);
                if self.last_poll.is_none_or(|t| t.elapsed() < Duration::from_secs(2)) {
                    return item;
                }
                self.poll();
                return Some(item.unwrap_or_default());
            }
        }
        Some(ParsedEvent::default())
    }

    fn poll(&mut self) {
        self.last_poll = Some(Instant::now());
        if self.path.is_none() {
            let Some(tid) = self.thread_id.as_deref() else {
                return;
            };
            self.path = find_codex_rollout_path(tid);
        }
        if let Some(path) = self.path.clone() {
            self.poll_path(&path);
        }
    }

    fn poll_path(&mut self, path: &Path) {
        let Ok(mut f) = File::open(path) else {
            return;
        };
        if f.seek(SeekFrom::Start(self.offset)).is_err() {
            return;
        }
        let mut buf = Vec::new();
        if f.read_to_end(&mut buf).is_err() || buf.is_empty() {
            return;
        }
        let Some(last_nl) = buf.iter().rposition(|&b| b == b'\n') else {
            return;
        };
        let complete = &buf[..=last_nl];
        self.offset += complete.len() as u64;
        for line in complete.split(|&b| b == b'\n') {
            let Ok(record) = serde_json::from_slice::<RolloutRecord>(line) else {
                continue;
            };
            match record {
                RolloutRecord::SessionMeta { model_provider, cli_version } => {
                    self.model_info.model_provider = model_provider;
                    self.model_info.cli_version = cli_version;
                }
                RolloutRecord::TurnContext { model, effort } => {
                    if self.model_info.model.as_ref() != Some(&model) {
                        self.model_info.context_window = None;
                    }
                    self.model_info.model = Some(model);
                    self.model_info.effort = effort;
                }
                RolloutRecord::EventMsg { kind, info: Some(info) } if kind == "token_count" => {
                    if let Some(window) = info.model_context_window {
                        self.model_info.context_window = Some(window);
                    }
                    if let Some(usage) = info.total_token_usage
                        && usage.total_tokens > self.tokens
                    {
                        self.turns += 1;
                        self.tokens = usage.total_tokens;
                    }
                }
                _ => {}
            }
        }
    }

    fn record_turn_completed_floor(&mut self, total_tokens: u64) {
        if total_tokens > self.tokens {
            self.tokens = total_tokens;
        }
        if self.turns == 0 {
            self.turns = 1;
        }
    }
}

#[derive(serde::Deserialize)]
#[serde(tag = "type", content = "payload", rename_all = "snake_case")]
enum RolloutRecord {
    SessionMeta { model_provider: Option<String>, cli_version: Option<String> },
    TurnContext { model: String, effort: Option<String> },
    EventMsg {
        #[serde(rename = "type")]
        kind: String,
        info: Option<TokenInfo>,
    },
}

#[derive(serde::Deserialize)]
struct TokenInfo {
    model_context_window: Option<u64>,
    total_token_usage: Option<TokenUsage>,
}

#[derive(serde::Deserialize)]
struct TokenUsage {
    total_tokens: u64,
}

fn parse_codex_item(ty: &str, item: &serde_json::Value) -> Option<ParsedEvent> {
    let mut event = ParsedEvent {
        kind: "tool",
        ..Default::default()
    };
    let id = || item["id"].as_str().filter(|s| !s.is_empty()).map(String::from);
    match (ty, item["type"].as_str()?) {
        ("item.started", "command_execution") => {
            let cmd = strip_shell_wrapper(item["command"].as_str().unwrap_or(""));
            let short = truncate(cmd, 110);
            event.feed_msg = Some(format!("$ {short}"));
            event.cmd_started = id().map(|id| (id, short));
        }
        ("item.completed", "command_execution") => {
            let rc = item["exit_code"].as_i64().map(|n| n as i32);
            event.cmd_completed = id().map(|id| (id, rc));
        }
        ("item.completed", "file_change") => {
            let count = item["changes"].as_array().map_or(1, Vec::len);
            event.feed_msg = Some(format!("Edited {count} file(s)"));
        }
        ("item.completed", "agent_message") => {
            let text = item["text"].as_str()?;
            event.kind = "info";
            event.feed_msg = Some(truncate(&first_line(text), 120));
            event.assistant_text = Some(text.into());
        }
        _ => return None,
    }
    Some(event)
}

fn find_codex_rollout_path(thread_id: &str) -> Option<PathBuf> {
    let home = std::env::var_os("CODEX_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("USERPROFILE").map(|p| PathBuf::from(p).join(".codex")))?;
    let sessions = home.join("sessions");
    let now_days = now_unix() / 86_400;
    for day in [now_days + 1, now_days, now_days.saturating_sub(1)] {
        let (y, m, d) = civil_from_days(day);
        let dir = sessions.join(format!("{y:04}")).join(format!("{m:02}")).join(format!("{d:02}"));
        let Ok(entries) = fs::read_dir(&dir) else {
            continue;
        };
        for e in entries.flatten() {
            let name = e.file_name().to_string_lossy().into_owned();
            if name.contains(thread_id) && name.ends_with(".jsonl") {
                return Some(e.path());
            }
        }
    }
    None
}

fn civil_from_days(days: u64) -> (i64, u64, u64) {
    let z = days as i64 + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = (z - era * 146_097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let y = yoe as i64 + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = y + if m <= 2 { 1 } else { 0 };
    (y, m, d)
}

/// Acquire a priority-aware file-locked verify permit shared with `merge-queue`.
/// P1/P2 slots yield whenever a higher-priority P0 is waiting and leave 1 express permit open
/// for P0s whenever `p0_lock_active` and `max_verify > 1`.
fn acquire_verify_permit(
    store: &Store,
    slot_name: &str,
    task_id: &str,
    my_rank: u8,
    fallback_max_verify: usize,
) -> Result<Option<VerifyPermit>> {
    let set_waiting = |w: bool| {
        let _ = store.mutate_runtime(|rt| {
            if let Some(s) = rt.slots.get_mut(slot_name) {
                s.waiting_verify = w;
            }
        });
    };
    set_waiting(true);
    let mut last_msg = String::new();
    loop {
        if store.is_cancelled(task_id) {
            set_waiting(false);
            return Ok(None);
        }
        let msg = match store.verify_slot_budget(my_rank) {
            Ok(Ok((limit, max_verify))) => {
                if let Some(permit) = store.try_acquire_verify_permit(limit, max_verify) {
                    set_waiting(false);
                    return Ok(Some(permit));
                }
                if limit < max_verify {
                    format!("Waiting for P1 verify slot ({limit}/{limit} busy; P0 express lane reserved)")
                } else {
                    format!("Waiting for verify slot ({limit}/{limit} busy)")
                }
            }
            Ok(Err(yield_msg)) => yield_msg,
            Err(_) => {
                let limit = fallback_max_verify.max(1);
                if let Some(permit) = store.try_acquire_verify_permit(limit, limit) {
                    set_waiting(false);
                    return Ok(Some(permit));
                }
                format!("Waiting for verify slot ({limit}/{limit} busy)")
            }
        };
        if msg != last_msg {
            let first_wait = last_msg.is_empty();
            last_msg = msg.clone();
            if first_wait {
                let _ = store.append_step(task_id, "wait", "verify_wait", None, &msg);
            } else {
                let _ = store.append_feed(task_id, "wait", &msg);
            }
        }
        let _ = slot_activity(store, slot_name, &msg);
        std::thread::sleep(Duration::from_secs(1));
    }
}

pub fn verify_slot(
    store: &Store,
    slot_name: &str,
    task_id: &str,
    slot_dir: &Path,
    wc_dev_exe: &Path,
    base_branch: &str,
    uncached_out: &mut Vec<SuiteCount>,
) -> Result<std::result::Result<(), String>> {
    let dirty = pool::git(slot_dir, &["status", "--porcelain"])?;
    if !dirty.is_empty() {
        return Ok(Err(format!(
            "Working tree has uncommitted changes (commit all work before finishing):\n{dirty}"
        )));
    }
    let ahead = pool::git(slot_dir, &["rev-list", "--count", &format!("{base_branch}..HEAD")])?;
    if ahead.trim() == "0" {
        return Ok(Err(format!("Branch has 0 commits ahead of {base_branch}")));
    }

    store.append_feed(task_id, "check", "Running wc-dev lint...")?;
    if let Err(err) = run_check(store, slot_name, task_id, wc_dev_exe, &["lint"], slot_dir)? {
        return Ok(Err(format!("wc-dev lint failed:\n{err}")));
    }
    if store.is_cancelled(task_id) {
        return Ok(Err("cancelled".into()));
    }

    store.append_feed(task_id, "check", "Running wc-dev verify --changed...")?;
    match run_check(store, slot_name, task_id, wc_dev_exe, &["verify", "--changed"], slot_dir)? {
        Ok(stdout) => {
            metrics::record_uncached_suites(uncached_out, &stdout);
        }
        Err(err) => {
            metrics::record_uncached_suites(uncached_out, &err);
            return Ok(Err(format!("wc-dev verify --changed failed:\n{err}")));
        }
    }
    if store.is_cancelled(task_id) {
        return Ok(Err("cancelled".into()));
    }

    let changed = pool::git(slot_dir, &["diff", "--name-only", &format!("{base_branch}...HEAD")])
        .unwrap_or_default();
    if changed.lines().any(|l| l.starts_with("src/") || l.starts_with("crates/")) {
        store.append_feed(task_id, "check", "Running privacy check (data::tests)...")?;
        if let Err(err) = run_check(
            store,
            slot_name,
            task_id,
            wc_dev_exe,
            &["cargo", "test", "--bin", "wow-companion", "data::tests"],
            slot_dir,
        )? {
            return Ok(Err(format!("privacy check data::tests failed:\n{err}")));
        }
    }

    Ok(Ok(()))
}

fn run_check(
    store: &Store,
    slot_name: &str,
    task_id: &str,
    exe: &Path,
    args: &[&str],
    cwd: &Path,
) -> Result<std::result::Result<String, String>> {
    // Wait out any in-progress main wc-dev.exe rebuild so fresh::check() never spuriously fails.
    store.wait_for_rebuild(task_id);
    if store.is_cancelled(task_id) {
        return Ok(Err("cancelled".into()));
    }
    let mut child = Command::new(exe)
        .args(args)
        .current_dir(cwd)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .with_context(|| format!("spawning {} {}", exe.display(), args.join(" ")))?;
    let pid = child.id();
    let _ = slot_pid(store, slot_name, pid, &format!("Running {}", args.join(" ")));

    let stdout = child.stdout.take().expect("piped stdout");
    let stderr = child.stderr.take().expect("piped stderr");
    let err_thread = std::thread::spawn(move || {
        let mut s = String::new();
        let mut r = BufReader::new(stderr);
        let _ = std::io::Read::read_to_string(&mut r, &mut s);
        s
    });

    let mut out_buf = String::new();
    let track_progress = args.first().copied() == Some("verify");
    let mut verify_done: u32 = 0;
    let mut verify_total: Option<u32> = None;
    for line in BufReader::new(stdout).lines() {
        let Ok(line) = line else {
            break;
        };
        if store.is_cancelled(task_id) {
            let _ = kill_process_tree(pid);
            let _ = child.kill();
            break;
        }
        out_buf.push_str(&line);
        out_buf.push('\n');
        let trimmed = line.trim();
        if track_progress
            && verify_total.is_none()
            && let Some(total) = parse_verify_eligible(trimmed)
        {
            verify_total = Some(total);
            let _ = slot_verify_progress(store, slot_name, 0, Some(total), &format!("0/{total} checks"));
        }
        if trimmed.starts_with("ok ")
            || trimmed.starts_with("same ")
            || trimmed.starts_with("FAIL ")
            || trimmed.starts_with("blocked ")
        {
            let kind = if trimmed.starts_with("FAIL ") { "error" } else { "check" };
            let short = truncate(trimmed, 120);
            let _ = store.append_feed(task_id, kind, &short);
            if track_progress {
                verify_done += 1;
                let _ = slot_verify_progress(store, slot_name, verify_done, verify_total, &short);
            } else {
                let _ = slot_activity(store, slot_name, &short);
            }
        }
    }

    let status = child.wait()?;
    let err_buf = err_thread.join().unwrap_or_default();
    if !err_buf.is_empty() {
        out_buf.push('\n');
        out_buf.push_str(&err_buf);
    }
    if status.success() && !store.is_cancelled(task_id) {
        return Ok(Ok(out_buf));
    }
    Ok(Err(out_buf))
}

/// Auto-commit any uncommitted edits onto the task branch before releasing a slot on a
/// block/cap/timeout so zero agent work is ever lost by `git reset --hard`.
pub fn autosave_wip(slot_dir: &Path, task_id: &str) -> Option<String> {
    if !slot_dir.join(".git").exists() {
        return None;
    }
    let dirty = pool::git(slot_dir, &["status", "--porcelain"]).ok()?;
    if dirty.is_empty() {
        return None;
    }
    let _ = pool::git(slot_dir, &["add", "-A"]);
    let msg = format!("WIP: autosaved {task_id} before slot release");
    pool::git(slot_dir, &["commit", "-m", &msg]).ok()?;
    pool::git(slot_dir, &["rev-parse", "--short", "HEAD"]).ok()
}

fn cancel_task(store: &Store, slot_name: &str, base_branch: &str, task_id: &str) -> Result<String> {
    let slot_dir = pool::slot_dir(&store.pool, slot_name);
    let saved_sha = autosave_wip(&slot_dir, task_id);
    store.update_task(task_id, |t| {
        t.status = "parked".into();
        if let Some(sha) = &saved_sha {
            t.commit = Some(sha.clone());
        }
    })?;
    clear_slot(store, slot_name)?;
    let _ = pool::release_slot(&store.pool, slot_name, base_branch);
    store.clear_cancel(task_id);
    let note = match saved_sha {
        Some(sha) => format!("Stopped & parked by operator (autosaved WIP {sha})"),
        None => "Stopped & parked by operator".into(),
    };
    store.append_step(task_id, "warn", "parked", None, note)?;
    Ok(format!("cancelled:{task_id}"))
}

fn block_task(
    store: &Store,
    slot_name: &str,
    base_branch: &str,
    task_id: &str,
    reason: &str,
) -> Result<String> {
    let slot_dir = pool::slot_dir(&store.pool, slot_name);
    let saved_sha = autosave_wip(&slot_dir, task_id);
    let full_reason = match &saved_sha {
        Some(sha) => format!("{reason}\n\n(Autosaved uncommitted WIP as commit {sha} so retry resumes cleanly.)"),
        None => reason.to_string(),
    };
    store.update_task(task_id, |t| {
        t.status = "blocked_on_decision".into();
        t.decision_prompt = Some(full_reason.clone());
        if let Some(sha) = &saved_sha {
            t.commit = Some(sha.clone());
        }
    })?;
    clear_slot(store, slot_name)?;
    let _ = pool::release_slot(&store.pool, slot_name, base_branch);
    store.append_step(task_id, "error", "blocked", None, format!("BLOCKED: {}", first_line(&full_reason)))?;
    Ok(format!("blocked:{task_id}"))
}

/// Claim a slot for a task at `PREPARE`, initializing all fields once.
fn slot_claim(
    store: &Store,
    slot_name: &str,
    task_id: &str,
    branch: &str,
    worker: &str,
    started_at: u64,
    last_line: &str,
) -> Result<()> {
    let now = now_unix();
    store.mutate_runtime(|rt| {
        rt.slots.insert(
            slot_name.to_string(),
            SlotState {
                slot: slot_name.to_string(),
                task_id: Some(task_id.to_string()),
                branch: Some(branch.to_string()),
                phase: "PREPARE".into(),
                worker: Some(worker.to_string()),
                pid: None,
                owner_pid: Some(std::process::id()),
                started_at,
                last_activity: now,
                turns: 0,
                tokens: 0,
                ci_round: 0,
                verify_done: None,
                verify_total: None,
                waiting_verify: false,
                last_line: truncate(last_line, 140),
            },
        );
    })
}

/// Transition a claimed slot to a new pipeline phase without touching `task_id`, `branch`,
/// `started_at`, `turns`, or `tokens`.
fn slot_phase(
    store: &Store,
    slot_name: &str,
    phase: &str,
    worker: &str,
    ci_round: u32,
    last_line: &str,
) -> Result<()> {
    let now = now_unix();
    store.mutate_runtime(|rt| {
        if let Some(s) = rt.slots.get_mut(slot_name) {
            s.phase = phase.to_string();
            s.worker = Some(worker.to_string());
            s.pid = None;
            s.ci_round = ci_round;
            s.verify_done = None;
            s.verify_total = None;
            s.waiting_verify = false;
            s.last_activity = now;
            s.last_line = truncate(last_line, 140);
        }
    })
}

/// Update structured `verify` suite counts (`done / total`) and last check line.
fn slot_verify_progress(
    store: &Store,
    slot_name: &str,
    done: u32,
    total: Option<u32>,
    last_line: &str,
) -> Result<()> {
    let now = now_unix();
    store.mutate_runtime(|rt| {
        if let Some(s) = rt.slots.get_mut(slot_name) {
            s.verify_done = Some(done);
            if total.is_some() {
                s.verify_total = total;
            }
            s.last_activity = now;
            s.last_line = truncate(last_line, 140);
        }
    })
}

/// Record the live child PID spawned for the current phase without overwriting `phase`,
/// `ci_round`, `turns`, or `tokens`.
fn slot_pid(store: &Store, slot_name: &str, pid: u32, last_line: &str) -> Result<()> {
    let now = now_unix();
    store.mutate_runtime(|rt| {
        if let Some(s) = rt.slots.get_mut(slot_name) {
            s.pid = Some(pid);
            s.last_activity = now;
            s.last_line = truncate(last_line, 140);
        }
    })
}

/// Update live turn/token progress and feed line without overwriting `phase`, `pid`, or `ci_round`.
fn slot_progress(
    store: &Store,
    slot_name: &str,
    turns: u32,
    tokens: u64,
    last_line: &str,
) -> Result<()> {
    let now = now_unix();
    store.mutate_runtime(|rt| {
        if let Some(s) = rt.slots.get_mut(slot_name) {
            s.turns = turns;
            s.tokens = tokens;
            s.last_activity = now;
            s.last_line = truncate(last_line, 140);
        }
    })
}

/// Bump `last_activity` and `last_line` during non-LLM checks without touching any other field.
fn slot_activity(store: &Store, slot_name: &str, last_line: &str) -> Result<()> {
    let now = now_unix();
    store.mutate_runtime(|rt| {
        if let Some(s) = rt.slots.get_mut(slot_name) {
            s.last_activity = now;
            s.last_line = truncate(last_line, 140);
        }
    })
}

pub(crate) fn clear_slot(store: &Store, slot_name: &str) -> Result<()> {
    store.mutate_runtime(|rt| {
        rt.slots.insert(
            slot_name.to_string(),
            SlotState {
                slot: slot_name.to_string(),
                task_id: None,
                branch: None,
                phase: "IDLE".into(),
                worker: None,
                pid: None,
                owner_pid: None,
                started_at: 0,
                last_activity: 0,
                turns: 0,
                tokens: 0,
                ci_round: 0,
                verify_done: None,
                verify_total: None,
                waiting_verify: false,
                last_line: "Idle".into(),
            },
        );
    })
}

pub fn tail_lines(s: &str, n: usize) -> String {
    let lines: Vec<&str> = s.lines().collect();
    if lines.len() <= n {
        s.trim().to_string()
    } else {
        lines[lines.len() - n..].join("\n")
    }
}

/// Extract every failing check headline plus assertion/panic details from `wc-dev verify` output
/// so neither FIX prompts nor `decision_prompt` drop earlier `FAIL` suites behind long Cargo tails.
pub fn extract_failure_summary(output: &str, max_lines: usize) -> String {
    let lines: Vec<&str> = output.lines().collect();
    let mut headers: Vec<&str> = Vec::new();
    for &line in &lines {
        let t = line.trim();
        let is_header = t.starts_with("FAIL ")
            || t.starts_with("blocked ")
            || t.starts_with("error: ")
            || t.ends_with("--- FAILED")
            || t.ends_with(" ... FAILED");
        if is_header && !headers.contains(&line) {
            headers.push(line);
        }
    }

    let mut details: Vec<&str> = Vec::new();
    let detail_budget = max_lines.saturating_sub(headers.len() + 4);
    for (i, &line) in lines.iter().enumerate() {
        if details.len() >= detail_budget {
            break;
        }
        let t = line.trim();
        let is_detail_start = t.starts_with("FAIL ")
            || t.starts_with("blocked ")
            || (t.starts_with("---- ") && t.ends_with(" stdout ----"))
            || t.contains("AssertionError")
            || t.contains("panicked at")
            || t.starts_with("error[")
            || t.starts_with("error: ");
        if !is_detail_start {
            continue;
        }
        let end = (i + 12).min(lines.len());
        for &l in &lines[i..end] {
            if details.len() >= detail_budget {
                break;
            }
            if l.trim_start().starts_with("ok   ") && l != line {
                break;
            }
            if !details.contains(&l) {
                details.push(l);
            }
        }
    }

    if headers.is_empty() && details.is_empty() {
        return tail_lines(output, max_lines);
    }

    let mut out: Vec<&str> = Vec::new();
    if !headers.is_empty() {
        out.push("Failing checks:");
        out.extend(headers);
    }
    if !details.is_empty() {
        if !out.is_empty() {
            out.push("");
            out.push("Details:");
        }
        out.extend(details);
    }
    if let Some(&last) = lines.iter().rev().find(|l| !l.trim().is_empty())
        && !out.contains(&last)
    {
        out.push(last);
    }
    out.join("\n")
}

fn first_line(s: &str) -> String {
    s.lines()
        .find(|l| !l.trim().is_empty())
        .unwrap_or("")
        .trim()
        .to_string()
}

fn strip_shell_wrapper(cmd: &str) -> &str {
    for marker in ["-Command '", "-Command \"", "-Command "] {
        if let Some((_, rest)) = cmd.split_once(marker) {
            return rest.trim_end_matches(['\'', '"']).trim();
        }
    }
    cmd.trim()
}

fn truncate(s: &str, max: usize) -> String {
    let clean = s.replace(['\r', '\n'], " ");
    if clean.chars().count() <= max {
        clean
    } else {
        let mut out: String = clean.chars().take(max.saturating_sub(3)).collect();
        out.push_str("...");
        out
    }
}

pub fn repo_root_from_exe(exe: &Path) -> PathBuf {
    // <repo>/crates/wc-dev/target/release/wc-dev.exe -> <repo>
    for ancestor in exe.ancestors() {
        if ancestor.join(".git").exists() && ancestor.join("crates").join("wc-dev").exists() {
            return ancestor.to_path_buf();
        }
    }
    std::env::current_dir().unwrap_or_else(|_| PathBuf::from("."))
}

#[cfg(test)]
mod tests {
    use super::{
        CodexRolloutTracker, WorkerStream, autosave_wip, parse_review_verdict, validate_worker,
    };
    use crate::orch::pool;
    use std::fs;

    #[test]
    fn autosave_wip_commits_dirty_files_before_reset() {
        let dir = std::env::temp_dir().join(format!("wc-orch-wip-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        pool::git(&dir, &["init"]).unwrap();
        pool::git(&dir, &["config", "user.email", "test@example.com"]).unwrap();
        pool::git(&dir, &["config", "user.name", "Test"]).unwrap();
        fs::write(dir.join("a.txt"), "base\n").unwrap();
        pool::git(&dir, &["add", "-A"]).unwrap();
        pool::git(&dir, &["commit", "-m", "init"]).unwrap();

        // Clean repo returns None.
        assert!(autosave_wip(&dir, "t1").is_none());

        // Dirty file gets autosaved as a commit.
        fs::write(dir.join("b.txt"), "unsaved work\n").unwrap();
        let sha = autosave_wip(&dir, "t1").expect("autosaved commit sha");
        assert!(!sha.is_empty());
        assert!(pool::git(&dir, &["status", "--porcelain"]).unwrap().is_empty());
        let log = pool::git(&dir, &["log", "-1", "--pretty=%s"]).unwrap();
        assert!(log.contains("WIP: autosaved t1"));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn d003_rejects_neon_and_accepts_astra_and_claude() {
        assert_eq!(validate_worker("astra").unwrap(), "astra");
        assert_eq!(validate_worker("codex").unwrap(), "astra");
        assert_eq!(validate_worker("claude").unwrap(), "claude");
        assert!(validate_worker("neon").is_err());
        assert!(validate_worker("gemini").is_err());
    }

    #[test]
    fn parses_codex_and_claude_jsonl_events_accurately() {
        let mut codex = WorkerStream::new("astra", None);
        codex.parse(r#"{"type":"turn.completed","usage":{"input_tokens":1200,"output_tokens":300}}"#).unwrap();
        let cmd = codex.parse(
            r#"{"type":"item.started","item":{"type":"command_execution","command":"wc-dev lint"}}"#,
        ).unwrap();
        assert_eq!(cmd.feed_msg.as_deref(), Some("$ wc-dev lint"));
        assert_eq!(codex.usage(), (1, 1500, &Default::default()));

        let mut claude = WorkerStream::new("claude", Some("opus"));
        assert_eq!(claude.usage().2.model.as_deref(), Some("opus"));
        claude.parse(r#"{"type":"system","subtype":"init","model":"claude-opus","claude_code_version":"2.1"}"#).unwrap();
        assert_eq!(claude.usage().2.model.as_deref(), Some("claude-opus"));
        for line in [
            r#"{"type":"assistant","message":{"id":"msg_1","model":"claude-opus-resolved","usage":{"input_tokens":10,"cache_creation_input_tokens":500,"cache_read_input_tokens":400,"output_tokens":20},"content":[{"type":"text","text":"Checking"}]}}"#,
            r#"{"type":"assistant","message":{"id":"msg_1","usage":{"input_tokens":10,"cache_creation_input_tokens":500,"cache_read_input_tokens":400,"output_tokens":50},"content":[{"type":"tool_use","name":"Edit"}]}}"#,
            r#"{"type":"assistant","parent_tool_use_id":"sub","message":{"id":"msg_2","model":"child","usage":{"input_tokens":5,"cache_creation_input_tokens":0,"cache_read_input_tokens":950,"output_tokens":45},"content":[{"type":"text","text":"Done"}]}}"#,
        ] {
            claude.parse(line).unwrap();
        }
        let (turns, tokens, info) = claude.usage();
        assert_eq!((turns, tokens), (2, 960 + 1000));
        assert_eq!(info.model.as_deref(), Some("claude-opus-resolved"));
        assert_eq!(info.effort.as_deref(), Some("medium"));
        assert_eq!(info.cli_version.as_deref(), Some("2.1"));

        claude.parse(
            r#"{"type":"result","num_turns":2,"result":"ok","usage":{"input_tokens":15,"cache_creation_input_tokens":500,"cache_read_input_tokens":1350,"output_tokens":95}}"#,
        ).unwrap();
        let (turns, tokens, _) = claude.usage();
        assert_eq!((turns, tokens), (2, 1960));
    }

    #[test]
    fn codex_rollout_tracker_counts_real_llm_turns_incrementally() {
        let path = std::env::temp_dir().join(format!("wc-orch-rollout-{}.jsonl", std::process::id()));
        let _ = fs::remove_file(&path);
        fs::write(
            &path,
            [
                r#"{"type":"session_meta","payload":{"model_provider":"openai","cli_version":"1.2"}}"#,
                r#"{"type":"turn_context","payload":{"model":"test-model","effort":"high"}}"#,
                r#"{"type":"event_msg","payload":{"type":"token_count","info":null}}"#,
                r#"{"type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":258400,"total_token_usage":{"total_tokens":14398}}}}"#,
                r#"{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":14398}}}}"#,
                r#"{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":31389}}}}"#,
            ].join("\n"),
        ).unwrap();

        let mut tr = CodexRolloutTracker::default();
        tr.poll_path(&path);
        assert_eq!(tr.model_info.model.as_deref(), Some("test-model"));
        assert_eq!(tr.model_info.effort.as_deref(), Some("high"));
        assert_eq!(tr.model_info.model_provider.as_deref(), Some("openai"));
        assert_eq!(tr.model_info.cli_version.as_deref(), Some("1.2"));
        assert_eq!(tr.model_info.context_window, Some(258400));
        assert_eq!(tr.turns, 1);
        assert_eq!(tr.tokens, 14398);

        // Finish the partial record and append the third turn.
        let mut f = fs::OpenOptions::new().append(true).open(&path).unwrap();
        use std::io::Write;
        writeln!(
            f,
            "\n{{\"type\":\"event_msg\",\"payload\":{{\"type\":\"token_count\",\"info\":{{\"total_token_usage\":{{\"total_tokens\":55454}}}}}}}}"
        )
        .unwrap();
        drop(f);

        tr.poll_path(&path);
        assert_eq!(tr.turns, 3);
        assert_eq!(tr.tokens, 55454);
        let mut f = fs::OpenOptions::new().append(true).open(&path).unwrap();
        f.write_all(b"{\"type\":\"turn_context\",\"payload\":{\"model\":\"next\"}}").unwrap();
        tr.poll_path(&path);
        assert_eq!(tr.model_info.model.as_deref(), Some("test-model"));
        f.write_all(b"\n").unwrap();
        drop(f);
        tr.poll_path(&path);
        assert_eq!(tr.model_info.model.as_deref(), Some("next"));
        assert_eq!(tr.model_info.effort, None);
        assert_eq!(tr.model_info.context_window, None);
        let _ = fs::remove_file(&path);
    }

    #[test]
    fn model_follows_the_active_slot_and_stays_with_its_step() -> anyhow::Result<()> {
        use super::{ModelInfo, Store, slot_claim, slot_phase, slot_pid};
        let dir = std::env::temp_dir().join(format!("wc-orch-model-{}", std::process::id()));
        let store = Store::open(Some(dir.clone()), Some(dir.join("pool")))?;
        store.save_queue(&toml::from_str(
            r#"tasks = [{ id = "t", priority = "P0", status = "in_progress", title = "Model" }]"#,
        )?)?;
        slot_claim(&store, "slot", "t", "branch", "astra", 1, "starting")?;
        slot_phase(&store, "slot", "IMPLEMENT", "astra", 0, "starting")?;
        slot_pid(&store, "slot", std::process::id(), "working")?;
        store.append_step("t", "phase", "impl", None, "IMPLEMENT")?;
        store.append_model("t", &ModelInfo {
            model: Some("implementation".into()),
            effort: Some("high".into()),
            ..Default::default()
        })?;
        store.append_feed("t", "info", "working")?;
        let snap = serde_json::to_value(store.snapshot(None, 1)?)?;
        assert_eq!(snap["slots"][0]["model"], "implementation");
        assert_eq!(snap["slots"][0]["effort"], "high");
        assert_eq!(snap["tasks"][0]["cycles"]["steps"][0]["effort"], "high");
        assert_eq!(snap["tasks"][0]["feed"][0]["msg"], "working");

        store.append_step("t", "phase_end", "impl", Some(1), "done")?;
        assert_eq!(store.snapshot(None, 1)?.slots[0].model_info, ModelInfo::default());
        store.append_step("t", "phase", "verify", None, "VERIFY")?;
        store.append_step("t", "phase", "review", None, "REVIEW")?;
        let review = WorkerStream::new("claude", Some("opus"));
        store.append_model("t", review.usage().2)?;
        let (cycles, _) = store.read_activity("t", 1, true);
        assert_eq!(cycles.steps[0].model_info.model.as_deref(), Some("implementation"));
        assert_eq!(cycles.steps[0].detail.as_deref(), Some("working"));
        assert_eq!(cycles.steps[1].model_info, ModelInfo::default());
        assert_eq!(cycles.steps[2].model_info, *review.usage().2);
        fs::remove_dir_all(dir)?;
        Ok(())
    }

    #[test]
    fn parses_review_verdict_json_block() {
        let v = parse_review_verdict(
            "Here is my review:\n```json\n{\"verdict\":\"must_fix\",\"must_fix\":[\"missing test\"],\"backlog\":[\"refactor later\"]}\n```",
        )
        .expect("verdict");
        assert_eq!(v.verdict, "must_fix");
        assert_eq!(v.must_fix, vec!["missing test"]);
        assert_eq!(v.backlog, vec!["refactor later"]);
    }

    #[test]
    fn extract_failure_summary_keeps_all_earlier_python_fails_before_long_cargo_tail() {
        let mut lines = vec![
            "FAIL test_input_latency.py 10.0s wall".to_string(),
            "AssertionError: expected usage snapshot".to_string(),
            "FAIL test_offline_ui.py 50.9s wall".to_string(),
            "FAIL test_presence_batch.py 18.0s wall".to_string(),
        ];
        for i in 0..120 {
            lines.push(format!("ok   test_unrelated_{i}.py 1.0s wall"));
        }
        lines.extend([
            "FAIL cargo test --workspace --locked --quiet 180s wall".to_string(),
            "test usage::tests::fresh_resets_once ... FAILED".to_string(),
            "---- usage::tests::fresh_resets_once stdout ----".to_string(),
            "thread 'usage::tests::fresh_resets_once' panicked at src/usage.rs:42".to_string(),
            "105 ok, 0 same, 4 FAIL, 0 blocked, 919.7s wall".to_string(),
        ]);
        let summary = super::extract_failure_summary(&lines.join("\n"), 45);
        for needle in [
            "FAIL test_input_latency.py",
            "FAIL test_offline_ui.py",
            "FAIL test_presence_batch.py",
            "FAIL cargo test --workspace",
            "usage::tests::fresh_resets_once ... FAILED",
            "AssertionError: expected usage snapshot",
            "panicked at src/usage.rs:42",
            "105 ok, 0 same, 4 FAIL",
        ] {
            assert!(summary.contains(needle), "missing {needle:?} in:\n{summary}");
        }
    }

    #[test]
    fn build_review_prompt_handles_multibyte_utf8_at_truncation_boundary() {
        let task = crate::orch::state::Task {
            id: "t-utf8".into(),
            priority: "P0".into(),
            status: "reviewing".into(),
            title: "UTF-8 diff test".into(),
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
            attempts: 1,
            attempt_budget: None,
            review_backlog: vec![],
        };
        // Place a 3-byte em-dash right across byte 60_000 (59_999..60_002).
        let mut diff = "a".repeat(59_999);
        diff.push_str("—tail");
        let prompt = super::build_review_prompt(&task, "spec", &[], "main", "foo.rs | 1 +", &diff);
        assert!(prompt.contains("git diff main...HEAD -- <path>"));
        assert!(prompt.contains("foo.rs | 1 +"));
    }
}
