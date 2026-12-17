//! Deterministic Stripe-Minions blueprint runner for a single task in a pool slot:
//!   SPEC -> IMPLEMENT (Astra/Claude, bounded turns) -> VERIFY (0-token wc-dev)
//!        -> FIX (max 2 fresh rounds) -> REVIEW (optional single-pass Opus diff-only) -> ready
use crate::orch::{
    pool,
    state::{SlotState, Store, Task, check_disk_headroom, kill_pid, now_unix},
};
use anyhow::{Context, Result, bail};
use std::{
    fs,
    io::{BufRead, BufReader, Write},
    path::{Path, PathBuf},
    process::{Command, Stdio},
    time::{Duration, Instant},
};

const WORKER_TIMEOUT_SECS: u64 = 1800; // 30 min hard wall cap per worker invocation
const FIX_MAX_TURNS: u32 = 20;

#[derive(Debug, Clone)]
pub struct WorkerOutcome {
    pub turns: u32,
    pub tokens: u64,
    pub exit_ok: bool,
    pub capped: Option<String>,
    pub last_message: String,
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
    let task = queue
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

    store.append_feed(
        task_id,
        "phase",
        format!("Starting on {slot_name} (branch {branch}, worker {worker_kind})"),
    )?;
    store.update_task(task_id, |t| {
        t.status = "in_progress".into();
        t.branch = Some(branch.clone());
    })?;
    set_slot(store, slot_name, task_id, &branch, "PREPARE", &worker_kind, None, 0, 0, 0, "Preparing worktree slot")?;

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

    let spec_text = load_spec(store, &task);
    let decisions = store.matching_decisions(&task)?;

    // Phase 1: IMPLEMENT
    let impl_prompt = build_implement_prompt(&task, &spec_text, &decisions, wc_dev_exe);
    store.append_feed(task_id, "phase", format!("IMPLEMENT ({worker_kind}, cap {} turns)", policy.default_max_turns))?;
    set_slot(store, slot_name, task_id, &branch, "IMPLEMENT", &worker_kind, None, 0, 0, 0, "Launching worker")?;

    let mut total_turns: u32 = 0;
    let mut total_tokens: u64 = 0;

    let outcome = invoke_worker(
        store,
        slot_name,
        task_id,
        &branch,
        "IMPLEMENT",
        &worker_kind,
        &slot_dir,
        &impl_prompt,
        policy.default_max_turns,
        None,
    )?;
    total_turns += outcome.turns;
    total_tokens += outcome.tokens;

    if !outcome.exit_ok && outcome.capped.is_none() {
        store.append_feed(task_id, "warn", "Worker exited non-zero; proceeding to VERIFY to inspect diff")?;
    }
    if let Some(reason) = outcome.capped {
        return block_task(
            store,
            slot_name,
            &policy.base_branch,
            task_id,
            &format!("Worker hit cap during IMPLEMENT: {reason}. Review diff on branch {branch} or approve retry."),
            total_turns,
            total_tokens,
        );
    }

    // Phase 2: VERIFY + bounded FIX loop (hard max policy.max_ci_rounds)
    let mut ci_round: u32 = 0;
    loop {
        store.update_task(task_id, |t| t.status = "verifying".into())?;
        set_slot(
            store,
            slot_name,
            task_id,
            &branch,
            "VERIFY",
            &worker_kind,
            None,
            total_turns,
            total_tokens,
            ci_round,
            "Running wc-dev lint + verify --changed",
        )?;
        match verify_slot(store, task_id, &slot_dir, wc_dev_exe, &policy.base_branch)? {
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
                    return block_task(
                        store,
                        slot_name,
                        &policy.base_branch,
                        task_id,
                        &format!(
                            "VERIFY failed after {} fix round(s) on branch {branch}:\n{}",
                            policy.max_ci_rounds,
                            tail_lines(&failure_excerpt, 30)
                        ),
                        total_turns,
                        total_tokens,
                    );
                }
                ci_round += 1;
                let diff_stat = pool::git(&slot_dir, &["diff", "--stat", &format!("{}..HEAD", policy.base_branch)])
                    .unwrap_or_default();
                let fix_prompt = build_fix_prompt(&task, &spec_text, &diff_stat, &failure_excerpt, wc_dev_exe);
                store.append_feed(
                    task_id,
                    "phase",
                    format!("FIX round {ci_round}/{} ({worker_kind}, cap {FIX_MAX_TURNS} turns)", policy.max_ci_rounds),
                )?;
                set_slot(
                    store,
                    slot_name,
                    task_id,
                    &branch,
                    &format!("FIX-{ci_round}"),
                    &worker_kind,
                    None,
                    total_turns,
                    total_tokens,
                    ci_round,
                    "Spawning fresh fix worker",
                )?;
                let fix_out = invoke_worker(
                    store,
                    slot_name,
                    task_id,
                    &branch,
                    &format!("FIX-{ci_round}"),
                    &worker_kind,
                    &slot_dir,
                    &fix_prompt,
                    FIX_MAX_TURNS,
                    None,
                )?;
                total_turns += fix_out.turns;
                total_tokens += fix_out.tokens;
                if let Some(reason) = fix_out.capped {
                    return block_task(
                        store,
                        slot_name,
                        &policy.base_branch,
                        task_id,
                        &format!("Fix worker round {ci_round} hit cap: {reason}"),
                        total_turns,
                        total_tokens,
                    );
                }
            }
        }
    }

    // Phase 3: Optional single-pass diff-only Opus review
    if task.reviewer.as_deref() == Some("opus-diff-only") {
        store.update_task(task_id, |t| t.status = "reviewing".into())?;
        store.append_feed(task_id, "phase", format!("REVIEW (opus diff-only, cap {} turns)", policy.review_max_turns))?;
        set_slot(
            store,
            slot_name,
            task_id,
            &branch,
            "REVIEW",
            "opus",
            None,
            total_turns,
            total_tokens,
            ci_round,
            "Single-pass Opus diff review",
        )?;
        let diff_text = pool::git(&slot_dir, &["diff", &format!("{}..HEAD", policy.base_branch)])
            .unwrap_or_default();
        let review_prompt = build_review_prompt(&task, &spec_text, &decisions, &diff_text);
        let rev_out = invoke_worker(
            store,
            slot_name,
            task_id,
            &branch,
            "REVIEW",
            "claude",
            &slot_dir,
            &review_prompt,
            policy.review_max_turns,
            Some("opus"),
        )?;
        total_turns += rev_out.turns;
        total_tokens += rev_out.tokens;

        if let Some(verdict) = parse_review_verdict(&rev_out.last_message) {
            if !verdict.backlog.is_empty() {
                let note = format!("Review backlog (non-blocking): {}", verdict.backlog.join("; "));
                store.append_feed(task_id, "info", note.clone())?;
                store.update_task(task_id, |t| {
                    let prev = t.notes.take().unwrap_or_default();
                    t.notes = Some(if prev.is_empty() { note } else { format!("{prev}\n{note}") });
                })?;
            }
            if verdict.verdict == "must_fix" && !verdict.must_fix.is_empty() {
                let items = verdict.must_fix.join("\n- ");
                store.append_feed(task_id, "warn", format!("Review requested must_fix:\n- {items}"))?;
                let fix_prompt = build_fix_prompt(&task, &spec_text, "", &format!("Reviewer must-fix items (strictly in spec):\n- {items}"), wc_dev_exe);
                let fix_out = invoke_worker(
                    store,
                    slot_name,
                    task_id,
                    &branch,
                    "REVIEW-FIX",
                    &worker_kind,
                    &slot_dir,
                    &fix_prompt,
                    FIX_MAX_TURNS,
                    None,
                )?;
                total_turns += fix_out.turns;
                total_tokens += fix_out.tokens;
                if let Err(err) = verify_slot(store, task_id, &slot_dir, wc_dev_exe, &policy.base_branch)? {
                    return block_task(
                        store,
                        slot_name,
                        &policy.base_branch,
                        task_id,
                        &format!("Post-review VERIFY failed on {branch}:\n{}", tail_lines(&err, 30)),
                        total_turns,
                        total_tokens,
                    );
                }
            } else {
                store.append_feed(task_id, "check", "REVIEW approved")?;
            }
        } else {
            store.append_feed(task_id, "info", "REVIEW completed (no structured must_fix emitted; proceeding)")?;
        }
    }

    let head = pool::git(&slot_dir, &["rev-parse", "--short", "HEAD"])?;
    store.update_task(task_id, |t| {
        t.status = "ready".into();
        t.branch = Some(branch.clone());
        t.commit = Some(head.clone());
    })?;
    record_totals(store, total_turns, total_tokens, false)?;
    clear_slot(store, slot_name)?;
    pool::release_slot(&store.pool, slot_name, &policy.base_branch)?;
    store.append_feed(
        task_id,
        "done",
        format!("READY for merge-queue ({branch} @ {head}, {total_turns} turns, {total_tokens} tokens)"),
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
    wc_dev: &Path,
) -> String {
    let answer = task
        .decision_answer
        .as_deref()
        .map(|a| format!("\n## Human Decision Answer\n{a}\n"))
        .unwrap_or_default();
    format!(
        "You are an autonomous implementation worker in an isolated git worktree.\n\
         Task ID: `{id}`\n\
         Title: {title}\n\
         \n\
         ## Spec\n\
         {spec}\n\
         {decisions}\
         {answer}\
         ## Rules (strict)\n\
         1. Removing obsolete code is top priority — never keep backwards-compatibility shims or old versions.\n\
         2. Stay strictly inside the task spec; do not touch `player/` or unrelated subsystems.\n\
         3. Never run bare `cargo` — always use `{wc_dev} cargo ...`.\n\
         4. Before finishing, run `{wc_dev} lint` and the proof tests named in the spec.\n\
         5. Leave the working tree clean with all changes committed on the current branch.\n\
         6. Keep your final reply concise: files changed, code deleted, and tests run.\n",
        id = task.id,
        title = task.title,
        spec = spec.trim(),
        decisions = format_decisions(decisions),
        answer = answer,
        wc_dev = wc_dev.display(),
    )
}

fn build_fix_prompt(
    task: &Task,
    spec: &str,
    diff_stat: &str,
    failure: &str,
    wc_dev: &Path,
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
         Run `{wc_dev} lint` and the failing test(s), then commit your fix cleanly on this branch.\n",
        id = task.id,
        title = task.title,
        spec = spec.trim(),
        diff_stat = diff_stat.trim(),
        failure = tail_lines(failure, 80),
        wc_dev = wc_dev.display(),
    )
}

fn build_review_prompt(
    task: &Task,
    spec: &str,
    decisions: &[crate::orch::state::Decision],
    diff: &str,
) -> String {
    let truncated_diff = if diff.len() > 60_000 {
        format!("{}\n\n... [diff truncated at 60 KB] ...", &diff[..60_000])
    } else {
        diff.to_string()
    };
    format!(
        "You are a single-pass, diff-only reviewer for task `{id}` ({title}).\n\
         Judge STRICTLY against the spec and binding human decisions below.\n\
         Do NOT edit files. Do NOT invent new requirements or block on out-of-scope ideas.\n\
         Put out-of-scope suggestions in `backlog` (non-blocking).\n\
         \n\
         ## Spec\n\
         {spec}\n\
         {decisions}\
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
    branch: &str,
    phase: &str,
    worker: &str,
    slot_dir: &Path,
    prompt: &str,
    max_turns: u32,
    model_override: Option<&str>,
) -> Result<WorkerOutcome> {
    let last_msg_path = store.root.join("feeds").join(format!("{task_id}.last.txt"));
    let _ = fs::remove_file(&last_msg_path);

    let mut cmd = build_worker_command(worker, slot_dir, &last_msg_path, model_override)?;
    cmd.stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());

    let mut child = cmd
        .spawn()
        .with_context(|| format!("spawning {worker} worker in {}", slot_dir.display()))?;
    let pid = child.id();
    set_slot(store, slot_name, task_id, branch, phase, worker, Some(pid), 0, 0, 0, "Worker started")?;

    if let Some(mut stdin) = child.stdin.take() {
        let _ = stdin.write_all(prompt.as_bytes());
    }

    let stdout = child.stdout.take().expect("piped stdout");
    let reader = BufReader::new(stdout);
    let started = Instant::now();
    let mut turns: u32 = 0;
    let mut tokens: u64 = 0;
    let mut last_text = String::new();
    let mut capped: Option<String> = None;

    for line in reader.lines() {
        let Ok(line) = line else {
            break;
        };
        if started.elapsed() > Duration::from_secs(WORKER_TIMEOUT_SECS) {
            capped = Some(format!("wall timeout ({WORKER_TIMEOUT_SECS}s)"));
            kill_pid(pid);
            let _ = child.kill();
            break;
        }
        if let Some(parsed) = parse_stream_event(worker, &line) {
            if parsed.is_turn {
                turns += 1;
            }
            tokens += parsed.tokens;
            if let Some(txt) = parsed.assistant_text {
                last_text = txt;
            }
            if let Some(feed_msg) = parsed.feed_msg {
                let _ = store.append_feed(task_id, parsed.kind, &feed_msg);
                let _ = set_slot(
                    store,
                    slot_name,
                    task_id,
                    branch,
                    phase,
                    worker,
                    Some(pid),
                    turns,
                    tokens,
                    0,
                    &feed_msg,
                );
            }
            let effective_cap = if worker == "astra" {
                max_turns.saturating_mul(3)
            } else {
                max_turns
            };
            if turns > effective_cap {
                capped = Some(format!("step/turn cap ({effective_cap})"));
                kill_pid(pid);
                let _ = child.kill();
                break;
            }
        }
    }

    let status = child.wait().context("waiting for worker process")?;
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
    })
}

fn build_worker_command(
    worker: &str,
    slot_dir: &Path,
    last_msg_path: &Path,
    model_override: Option<&str>,
) -> Result<Command> {
    if worker == "astra" {
        let mut cmd = Command::new("cmd");
        cmd.args([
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
            cmd.args(["-m", m]);
        }
        cmd.arg("-");
        cmd.current_dir(slot_dir);
        Ok(cmd)
    } else {
        let mut cmd = Command::new("claude");
        cmd.args([
            "-p",
            "--output-format",
            "stream-json",
            "--verbose",
            "--strict-mcp-config",
            "--dangerously-skip-permissions",
            "--effort",
            "medium",
        ]);
        if let Some(m) = model_override {
            cmd.args(["--model", m]);
        }
        cmd.current_dir(slot_dir);
        Ok(cmd)
    }
}

struct ParsedEvent {
    is_turn: bool,
    tokens: u64,
    kind: &'static str,
    feed_msg: Option<String>,
    assistant_text: Option<String>,
}

fn parse_stream_event(worker: &str, line: &str) -> Option<ParsedEvent> {
    let v: serde_json::Value = serde_json::from_str(line.trim()).ok()?;
    let ty = v.get("type").and_then(|t| t.as_str()).unwrap_or("");
    if worker == "astra" {
        // Codex exec --json events: thread.started, turn.started, item.completed, turn.completed
        match ty {
            "turn.completed" => {
                let usage = v.get("usage");
                let input = usage.and_then(|u| u.get("input_tokens")).and_then(|n| n.as_u64()).unwrap_or(0);
                let output = usage.and_then(|u| u.get("output_tokens")).and_then(|n| n.as_u64()).unwrap_or(0);
                Some(ParsedEvent {
                    is_turn: true,
                    tokens: input + output,
                    kind: "info",
                    feed_msg: None,
                    assistant_text: None,
                })
            }
            "item.completed" | "item.started" => {
                let item = v.get("item")?;
                let item_type = item.get("type").and_then(|s| s.as_str()).unwrap_or("");
                if item_type == "command_execution" && ty == "item.started" {
                    let cmd = strip_shell_wrapper(item.get("command").and_then(|s| s.as_str()).unwrap_or(""));
                    return Some(ParsedEvent {
                        is_turn: true,
                        tokens: 0,
                        kind: "tool",
                        feed_msg: Some(format!("$ {}", truncate(cmd, 110))),
                        assistant_text: None,
                    });
                }
                if item_type == "file_change" && ty == "item.completed" {
                    let count = item.get("changes").and_then(|c| c.as_array()).map(|a| a.len()).unwrap_or(1);
                    return Some(ParsedEvent {
                        is_turn: true,
                        tokens: 0,
                        kind: "tool",
                        feed_msg: Some(format!("Edited {count} file(s)")),
                        assistant_text: None,
                    });
                }
                if item_type == "agent_message" && ty == "item.completed" {
                    let text = item.get("text").and_then(|s| s.as_str()).unwrap_or("").to_string();
                    return Some(ParsedEvent {
                        is_turn: false,
                        tokens: 0,
                        kind: "info",
                        feed_msg: Some(truncate(&first_line(&text), 120)),
                        assistant_text: Some(text),
                    });
                }
                None
            }
            _ => None,
        }
    } else {
        // Claude -p --output-format stream-json events: assistant, result
        match ty {
            "assistant" => {
                let mut msg = None;
                let mut text_out = None;
                let mut tokens = 0u64;
                if let Some(m) = v.get("message") {
                    if let Some(u) = m.get("usage") {
                        tokens += u.get("input_tokens").and_then(|n| n.as_u64()).unwrap_or(0);
                        tokens += u.get("output_tokens").and_then(|n| n.as_u64()).unwrap_or(0);
                        tokens += u.get("cache_read_input_tokens").and_then(|n| n.as_u64()).unwrap_or(0);
                    }
                    if let Some(arr) = m.get("content").and_then(|c| c.as_array()) {
                        for block in arr {
                            let bt = block.get("type").and_then(|s| s.as_str()).unwrap_or("");
                            if bt == "tool_use" {
                                let name = block.get("name").and_then(|s| s.as_str()).unwrap_or("tool");
                                msg = Some(format!("tool: {name}"));
                            } else if bt == "text"
                                && let Some(t) = block.get("text").and_then(|s| s.as_str())
                            {
                                text_out = Some(t.to_string());
                                if msg.is_none() {
                                    msg = Some(truncate(&first_line(t), 120));
                                }
                            }
                        }
                    }
                }
                Some(ParsedEvent {
                    is_turn: true,
                    tokens,
                    kind: "tool",
                    feed_msg: msg,
                    assistant_text: text_out,
                })
            }
            "result" => {
                let res = v.get("result").and_then(|s| s.as_str()).map(String::from);
                Some(ParsedEvent {
                    is_turn: false,
                    tokens: 0,
                    kind: "info",
                    feed_msg: None,
                    assistant_text: res,
                })
            }
            _ => None,
        }
    }
}

/// Deterministic 0-token verification in the slot:
/// 1. Working tree must be clean and have >= 1 commit ahead of `base_branch`.
/// 2. `wc-dev lint`
/// 3. `wc-dev verify --changed`
/// 4. Privacy check (`wc-dev cargo test --bin wow-companion data::tests`) if `src/` changed.
pub fn verify_slot(
    store: &Store,
    task_id: &str,
    slot_dir: &Path,
    wc_dev_exe: &Path,
    base_branch: &str,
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
    if let Err(err) = run_check(wc_dev_exe, &["lint"], slot_dir)? {
        return Ok(Err(format!("wc-dev lint failed:\n{err}")));
    }

    store.append_feed(task_id, "check", "Running wc-dev verify --changed...")?;
    if let Err(err) = run_check(wc_dev_exe, &["verify", "--changed"], slot_dir)? {
        return Ok(Err(format!("wc-dev verify --changed failed:\n{err}")));
    }

    let changed = pool::git(slot_dir, &["diff", "--name-only", &format!("{base_branch}..HEAD")])
        .unwrap_or_default();
    if changed.lines().any(|l| l.starts_with("src/") || l.starts_with("crates/")) {
        store.append_feed(task_id, "check", "Running privacy check (data::tests)...")?;
        if let Err(err) = run_check(
            wc_dev_exe,
            &["cargo", "test", "--bin", "wow-companion", "data::tests"],
            slot_dir,
        )? {
            return Ok(Err(format!("privacy check data::tests failed:\n{err}")));
        }
    }

    Ok(Ok(()))
}

fn run_check(exe: &Path, args: &[&str], cwd: &Path) -> Result<std::result::Result<(), String>> {
    let out = Command::new(exe)
        .args(args)
        .current_dir(cwd)
        .output()
        .with_context(|| format!("running {} {}", exe.display(), args.join(" ")))?;
    if out.status.success() {
        return Ok(Ok(()));
    }
    let mut combined = String::new();
    combined.push_str(&String::from_utf8_lossy(&out.stdout));
    if !out.stderr.is_empty() {
        combined.push('\n');
        combined.push_str(&String::from_utf8_lossy(&out.stderr));
    }
    Ok(Err(combined))
}

fn block_task(
    store: &Store,
    slot_name: &str,
    base_branch: &str,
    task_id: &str,
    reason: &str,
    turns: u32,
    tokens: u64,
) -> Result<String> {
    store.update_task(task_id, |t| {
        t.status = "blocked_on_decision".into();
        t.decision_prompt = Some(reason.to_string());
    })?;
    record_totals(store, turns, tokens, true)?;
    clear_slot(store, slot_name)?;
    let _ = pool::release_slot(&store.pool, slot_name, base_branch);
    store.append_feed(task_id, "error", format!("BLOCKED: {}", first_line(reason)))?;
    Ok(format!("blocked:{task_id}"))
}

#[allow(clippy::too_many_arguments)]
fn set_slot(
    store: &Store,
    slot_name: &str,
    task_id: &str,
    branch: &str,
    phase: &str,
    worker: &str,
    pid: Option<u32>,
    turns: u32,
    tokens: u64,
    ci_round: u32,
    last_line: &str,
) -> Result<()> {
    let mut rt = store.load_runtime()?;
    let started_at = rt
        .slots
        .get(slot_name)
        .filter(|s| s.task_id.as_deref() == Some(task_id))
        .map(|s| s.started_at)
        .unwrap_or_else(now_unix);
    rt.slots.insert(
        slot_name.to_string(),
        SlotState {
            slot: slot_name.to_string(),
            task_id: Some(task_id.to_string()),
            branch: Some(branch.to_string()),
            phase: phase.to_string(),
            worker: Some(worker.to_string()),
            pid,
            started_at,
            turns,
            tokens,
            ci_round,
            last_line: truncate(last_line, 140),
        },
    );
    store.save_runtime(&mut rt)
}

fn clear_slot(store: &Store, slot_name: &str) -> Result<()> {
    let mut rt = store.load_runtime()?;
    rt.slots.insert(
        slot_name.to_string(),
        SlotState {
            slot: slot_name.to_string(),
            task_id: None,
            branch: None,
            phase: "IDLE".into(),
            worker: None,
            pid: None,
            started_at: 0,
            turns: 0,
            tokens: 0,
            ci_round: 0,
            last_line: "Idle".into(),
        },
    );
    store.save_runtime(&mut rt)
}

fn record_totals(store: &Store, turns: u32, tokens: u64, blocked: bool) -> Result<()> {
    let mut rt = store.load_runtime()?;
    rt.totals.total_turns += turns as u64;
    rt.totals.total_tokens += tokens;
    if blocked {
        rt.totals.tasks_blocked += 1;
    }
    store.save_runtime(&mut rt)
}

pub fn tail_lines(s: &str, n: usize) -> String {
    let lines: Vec<&str> = s.lines().collect();
    if lines.len() <= n {
        s.trim().to_string()
    } else {
        lines[lines.len() - n..].join("\n")
    }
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
    use super::{parse_review_verdict, parse_stream_event, validate_worker};

    #[test]
    fn d003_rejects_neon_and_accepts_astra_and_claude() {
        assert_eq!(validate_worker("astra").unwrap(), "astra");
        assert_eq!(validate_worker("codex").unwrap(), "astra");
        assert_eq!(validate_worker("claude").unwrap(), "claude");
        assert!(validate_worker("neon").is_err());
        assert!(validate_worker("gemini").is_err());
    }

    #[test]
    fn parses_codex_and_claude_jsonl_events() {
        let ev = parse_stream_event(
            "astra",
            r#"{"type":"turn.completed","usage":{"input_tokens":1200,"output_tokens":300}}"#,
        )
        .expect("turn event");
        assert!(ev.is_turn);
        assert_eq!(ev.tokens, 1500);

        let cmd = parse_stream_event(
            "astra",
            r#"{"type":"item.started","item":{"type":"command_execution","command":"wc-dev lint"}}"#,
        )
        .expect("cmd event");
        assert_eq!(cmd.feed_msg.as_deref(), Some("$ wc-dev lint"));

        let cl = parse_stream_event(
            "claude",
            r#"{"type":"assistant","message":{"usage":{"input_tokens":100,"output_tokens":50,"cache_read_input_tokens":400},"content":[{"type":"tool_use","name":"Edit"}]}}"#,
        )
        .expect("claude event");
        assert!(cl.is_turn);
        assert_eq!(cl.tokens, 550);
        assert_eq!(cl.feed_msg.as_deref(), Some("tool: Edit"));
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
}
