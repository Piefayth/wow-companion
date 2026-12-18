//! Deterministic orchestration control plane (`wc-dev orch`).
//! Owns status, reusable worktree pool, bounded worker blueprint runner, speculative
//! batch merge-queue, localhost Kanban live-feed server, and closed-game bundle install.
pub mod guard_hook;
pub mod install;
pub mod merge_queue;
pub mod metrics;
pub mod panel;
pub mod pool;
pub mod serve;
pub mod shot;
pub mod stack;
pub mod state;
pub mod worker;

use anyhow::{Result, bail};
use std::{
    collections::BTreeMap,
    path::PathBuf,
    process::{Child, Command, Stdio},
    thread,
    time::Duration,
};

#[derive(clap::Args)]
pub struct Orch {
    /// Override orchestration state directory (default: S:\wc-orch or $WC_ORCH_DIR).
    #[arg(long, global = true)]
    pub dir: Option<PathBuf>,
    /// Override worktree pool directory (default: S:\wc-pool or $WC_POOL_DIR).
    #[arg(long, global = true)]
    pub pool: Option<PathBuf>,
    #[command(subcommand)]
    pub action: Action,
}

#[derive(clap::Subcommand)]
pub enum Action {
    /// Print zero-token ground-truth orchestration state (slots, queue, P0 lock, disk headroom).
    Status {
        #[arg(long)]
        json: bool,
        #[arg(long, default_value_t = 4)]
        feed: usize,
    },
    /// Manage the reusable worktree pool (`S:\wc-pool\slot-1..N` + `merge`).
    Pool {
        #[command(subcommand)]
        op: PoolOp,
    },
    /// Run a single task or drive the queue deterministically (respecting P0 lock & WIP cap).
    Run {
        /// Run a specific task id instead of the next runnable task.
        #[arg(long)]
        task: Option<String>,
        /// Pool slot to run in when executing a single task (default: slot-1).
        #[arg(long, default_value = "slot-1")]
        slot: String,
        /// Keep running runnable tasks and landing ready branches until paused or empty.
        #[arg(long)]
        r#loop: bool,
        /// Skip running merge-queue after tasks become ready.
        #[arg(long)]
        no_merge: bool,
        /// Do not push after merge-queue succeeds.
        #[arg(long)]
        no_push: bool,
    },
    /// Merge up to 4 `ready` branches speculatively onto the always-green base branch.
    MergeQueue {
        #[arg(long)]
        no_push: bool,
    },
    /// Serve the simple Kanban live-feed board on localhost (front with Cloudflare Tunnel for phone).
    Serve {
        #[arg(long, default_value_t = 7420)]
        port: u16,
        /// Serve a static state JSON fixture (for repeatable UI checks/screenshots, no auth).
        #[arg(long)]
        fixture: Option<PathBuf>,
        /// Also run the autonomous worker + merge-queue loop in the background.
        #[arg(long)]
        with_loop: bool,
        #[arg(long)]
        no_push: bool,
    },
    /// Print live feed events for a task card.
    Logs {
        id: String,
        #[arg(long, default_value_t = 40)]
        tail: usize,
    },
    /// Approve a blocked or spec_needed card and return it to the queue.
    Approve {
        id: String,
        #[arg(long)]
        answer: Option<String>,
    },
    /// Pause launching new workers.
    Pause,
    /// Resume launching workers.
    Resume,
    /// Stop an active task and park it.
    Stop { id: String },
    /// Enqueue a new task card from the CLI.
    Enqueue {
        title: String,
        #[arg(long, default_value = "P1")]
        priority: String,
        #[arg(long)]
        notes: Option<String>,
    },
    /// Atomic closed-game bundle install (`wc-dev companion` + `wow-companion install`).
    Install {
        #[arg(long)]
        allow_live: bool,
    },
    /// Push live Kanban cards once to a WoW Companion panel (default slot `c2`, Orch tab).
    PanelPush {
        #[arg(long, default_value = "c2")]
        slot: String,
        #[arg(long)]
        dry_run: bool,
    },
    /// Watch `S:\wc-orch\` and live-push Kanban updates to a WoW Companion panel (0 tokens).
    PanelWatch {
        #[arg(long, default_value = "c2")]
        slot: String,
    },
    /// Claude Code PreToolUse stdin guardrail (blocks sleep/poll, bare cargo, destructive player/ rm).
    GuardHook,
    /// Print zero-token friction & slowness telemetry across completed cards.
    Report {
        #[arg(long)]
        json: bool,
    },
    /// Capture a headless CDP screenshot of the Kanban board at exact viewport width (e.g. 390x844).
    Shot {
        /// Output PNG path.
        #[arg(long)]
        out: PathBuf,
        /// Viewport width in CSS pixels (default: 390 phone width).
        #[arg(long, default_value_t = 390)]
        width: u32,
        /// Viewport height in CSS pixels (default: 844).
        #[arg(long, default_value_t = 844)]
        height: u32,
        /// Optional URL hash to drive tabs or card sheets (e.g. `#tab=queued&open=msg-step-5`).
        #[arg(long)]
        hash: Option<String>,
        /// Optional static fixture JSON (defaults to live store on an ephemeral no-auth server).
        #[arg(long)]
        fixture: Option<PathBuf>,
        /// Optional explicit URL instead of starting an ephemeral loopback server.
        #[arg(long)]
        url: Option<String>,
        /// Capture full scrollable height beyond the viewport.
        #[arg(long)]
        full_page: bool,
        /// Milliseconds to wait after navigation for data & paint (default: 800).
        #[arg(long, default_value_t = 800)]
        wait_ms: u64,
        /// Hard overall timeout in seconds before killing the browser tree (default: 15).
        #[arg(long, default_value_t = 15)]
        timeout_secs: u64,
    },
    /// Supervise the persistent stack (serve + panel-watch + cloudflared + optional worker loop) with 7-day idle reminder.
    Up {
        #[arg(long, default_value_t = 7420)]
        port: u16,
        #[arg(long, default_value = "c2")]
        slot: String,
        #[arg(long)]
        with_loop: bool,
        #[arg(long)]
        no_push: bool,
    },
    /// Stop the running `wc-dev orch up` supervisor and all its children.
    Down,
    /// Manage the user-level Windows logon auto-start task (`WC-Orch`).
    Startup {
        #[command(subcommand)]
        op: StartupOp,
    },
}

#[derive(clap::Subcommand)]
pub enum StartupOp {
    /// Register `WC-Orch` logon task (with automatic 7-day idle reminder).
    Install {
        #[arg(long, default_value_t = 7420)]
        port: u16,
        #[arg(long, default_value = "c2")]
        slot: String,
        #[arg(long)]
        with_loop: bool,
    },
    /// Unregister `WC-Orch` logon task and stop the running stack.
    Remove,
    /// Show whether `WC-Orch` auto-start and stack children are active.
    Status,
}

#[derive(clap::Subcommand)]
pub enum PoolOp {
    /// Pre-create reusable worktree slots (`slot-1..max_wip` and `merge`).
    Init,
    /// Clean temp files and detach idle pool slots back to the base branch.
    Clean,
    /// List pool slots and their git HEAD state.
    List,
}

pub fn execute(cmd: Orch) -> Result<bool> {
    let store = state::Store::open(cmd.dir, cmd.pool)?;
    let exe = std::env::current_exe()?;
    let repo_root = worker::repo_root_from_exe(&exe);

    match cmd.action {
        Action::Status { json, feed } => {
            let snap = store.snapshot(Some(&repo_root), feed)?;
            if json {
                println!("{}", serde_json::to_string_pretty(&snap)?);
            } else {
                print_status(&snap);
            }
            Ok(true)
        }
        Action::Pool { op } => {
            let q = store.load_queue()?;
            match op {
                PoolOp::Init => {
                    let paths = pool::init_pool(&repo_root, &store.pool, q.policy.max_wip, &q.policy.base_branch)?;
                    for p in paths {
                        println!("ready: {}", p.display());
                    }
                }
                PoolOp::Clean => {
                    let n = pool::clean_pool(&store.pool, &q.policy.base_branch)?;
                    let _ = store.reap_dead_slots();
                    println!("cleaned {n} pool slot(s)");
                }
                PoolOp::List => {
                    if !store.pool.exists() {
                        println!("pool not initialized ({})", store.pool.display());
                    } else {
                        for entry in std::fs::read_dir(&store.pool)? {
                            let p = entry?.path();
                            if p.join(".git").exists() {
                                let head = pool::git(&p, &["rev-parse", "--short", "HEAD"]).unwrap_or_else(|_| "?".into());
                                let br = pool::git(&p, &["rev-parse", "--abbrev-ref", "HEAD"]).unwrap_or_else(|_| "?".into());
                                println!("{:<10} {:<24} @ {}", p.file_name().unwrap().to_string_lossy(), br, head);
                            }
                        }
                    }
                }
            }
            Ok(true)
        }
        Action::Run {
            task,
            slot,
            r#loop,
            no_merge,
            no_push,
        } => {
            if r#loop {
                run_loop(&store, &repo_root, &exe, !no_merge, !no_push)?;
                return Ok(true);
            }
            let target_id = if let Some(id) = task {
                id
            } else {
                let q = store.load_queue()?;
                let rt = store.load_runtime()?;
                match state::next_runnable(&q, &rt) {
                    Some(t) => t.id.clone(),
                    None => {
                        println!("No runnable task right now (paused={}, p0_lock={}).", rt.paused, state::p0_lock_active(&q));
                        return Ok(true);
                    }
                }
            };
            let result = match worker::run_task(&store, &repo_root, &exe, &slot, &target_id) {
                Ok(res) => res,
                Err(e) => {
                    eprintln!("[orch] {target_id} error: {e:#}");
                    let _ = worker::clear_slot(&store, &slot);
                    let _ = store.append_feed(&target_id, "error", format!("Runner error: {e:#}"));
                    let _ = store.update_task(&target_id, |t| {
                        t.status = "blocked_on_decision".into();
                        t.decision_prompt = Some(format!("Runner error: {e:#}"));
                    });
                    return Err(e);
                }
            };
            println!("{target_id}: {result}");
            if !no_merge && result.starts_with("ready:") {
                let rep = merge_queue::run(&store, &repo_root, &exe, !no_push)?;
                println!("merge-queue: {} merged, {} blocked", rep.merged.len(), rep.blocked.len());
            }
            Ok(!result.starts_with("blocked:"))
        }
        Action::MergeQueue { no_push } => {
            let rep = merge_queue::run(&store, &repo_root, &exe, !no_push)?;
            println!(
                "merge-queue: {} merged ({:?}), {} blocked ({:?})",
                rep.merged.len(),
                rep.merged,
                rep.blocked.len(),
                rep.blocked
            );
            Ok(rep.blocked.is_empty())
        }
        Action::Serve {
            port,
            fixture,
            with_loop,
            no_push,
        } => {
            if with_loop && fixture.is_none() {
                let dir = store.root.clone();
                let pool_dir = store.pool.clone();
                let repo = repo_root.clone();
                let exe_clone = exe.clone();
                thread::spawn(move || {
                    if let Ok(bg_store) = state::Store::open(Some(dir), Some(pool_dir)) {
                        let _ = run_loop(&bg_store, &repo, &exe_clone, true, !no_push);
                    }
                });
            }
            serve::run(&store, repo_root, port, fixture)?;
            Ok(true)
        }
        Action::Logs { id, tail } => {
            for ev in store.read_feed(&id, tail) {
                println!("[{}] ({}) {}", ev.ts, ev.kind, ev.msg);
            }
            Ok(true)
        }
        Action::Approve { id, answer } => {
            serve::approve_task(&store, &id, answer.as_deref())?;
            println!("approved & queued: {id}");
            Ok(true)
        }
        Action::Pause => {
            store.set_paused(true)?;
            println!("orch paused");
            Ok(true)
        }
        Action::Resume => {
            store.set_paused(false)?;
            println!("orch resumed");
            Ok(true)
        }
        Action::Stop { id } => {
            serve::stop_task(&store, &id)?;
            println!("stopped & parked: {id}");
            Ok(true)
        }
        Action::Enqueue {
            title,
            priority,
            notes,
        } => {
            let id = serve::enqueue_task(&store, &title, &priority, notes)?;
            println!("enqueued: {id}");
            Ok(true)
        }
        Action::Install { allow_live } => {
            install::run(&repo_root, &exe, allow_live)?;
            Ok(true)
        }
        Action::PanelPush { slot, dry_run } => {
            panel::push_once(&store, &repo_root, &slot, dry_run)?;
            Ok(true)
        }
        Action::PanelWatch { slot } => {
            panel::watch(&store, &repo_root, &slot)?;
            Ok(true)
        }
        Action::GuardHook => {
            let code = guard_hook::run()?;
            if code != 0 {
                std::process::exit(code);
            }
            Ok(true)
        }
        Action::Report { json } => {
            metrics::print_report(&store.root, json)?;
            Ok(true)
        }
        Action::Up {
            port,
            slot,
            with_loop,
            no_push,
        } => {
            stack::up(&store, &exe, port, &slot, with_loop, no_push)?;
            Ok(true)
        }
        Action::Down => {
            let stopped = stack::down(&store)?;
            println!("{}", if stopped { "WC-Orch stack stopped." } else { "WC-Orch stack was not running." });
            Ok(true)
        }
        Action::Startup { op } => {
            match op {
                StartupOp::Install {
                    port,
                    slot,
                    with_loop,
                } => stack::startup_install(&exe, port, &slot, with_loop)?,
                StartupOp::Remove => stack::startup_remove(&store)?,
                StartupOp::Status => stack::startup_status(&store)?,
            }
            Ok(true)
        }
        Action::Shot {
            out,
            width,
            height,
            hash,
            fixture,
            url,
            full_page,
            wait_ms,
            timeout_secs,
        } => {
            shot::run(
                &store,
                &repo_root,
                shot::ShotOptions {
                    out,
                    width,
                    height,
                    hash,
                    fixture,
                    url,
                    full_page,
                    wait_ms,
                    timeout_secs,
                },
            )?;
            Ok(true)
        }
    }
}

/// True multi-slot coordinator (`slot-1..=max_wip`) with lane exclusion, P0-first priority +
/// disjoint P1 backfill, and batched `merge-queue`.
fn spawn_detached(exe: &std::path::Path, args: &[String]) -> Result<Child> {
    let mut cmd = Command::new(exe);
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    Ok(cmd.spawn()?)
}

fn run_loop(
    store: &state::Store,
    _repo_root: &std::path::Path,
    wc_dev_exe: &std::path::Path,
    do_merge: bool,
    push: bool,
) -> Result<()> {
    let q = store.load_queue()?;
    if q.policy.max_wip == 0 {
        bail!("policy.max_wip must be >= 1");
    }
    let _ = store.reap_dead_slots();
    // Each slot and merge-queue runs in its own independent child process so `stack.rs` can
    // hot-reload `loop` on rebuild without interrupting any in-flight worker or verify run.
    let mut children: BTreeMap<String, (String, Child)> = BTreeMap::new();
    let mut merge_child: Option<Child> = None;

    loop {
        let finished_slots: Vec<String> = children
            .iter_mut()
            .filter_map(|(s, (_, ch))| match ch.try_wait() {
                Ok(Some(_)) | Err(_) => Some(s.clone()),
                Ok(None) => None,
            })
            .collect();
        for s in finished_slots {
            if let Some((id, _)) = children.remove(&s) {
                println!("[orch] {s} finished {id}");
            }
        }
        if let Some(ch) = merge_child.as_mut()
            && !matches!(ch.try_wait(), Ok(None))
        {
            merge_child = None;
        }

        let mut q = store.load_queue()?;
        let mut rt = store.load_runtime()?;
        // Self-heal any dead inherited slot runner or dead merge-queue (e.g. after a loop hot-reload).
        let stale_slot = rt.slots.values().any(|st| st.task_id.is_some() && !st.is_alive());
        let stale_merge = q.tasks.iter().any(|t| t.status == "merging") && !store.merge_lock_held();
        if stale_slot || stale_merge {
            let _ = store.reap_dead_slots();
            q = store.load_queue()?;
            rt = store.load_runtime()?;
        }
        if !rt.paused {
            // Network-bound IMPLEMENT slots launch freely as long as physical RAM/disk stay above
            // safety floors; heavy VERIFY concurrency is bounded independently by VerifyPermit.
            let res_hold = store.resource_hold_reason();
            let free_slots: Vec<String> = if res_hold.is_some() {
                Vec::new()
            } else {
                (1..=q.policy.max_wip)
                    .map(|i| format!("slot-{i}"))
                    .filter(|s| !children.contains_key(s))
                    .filter(|s| {
                        rt.slots.get(s).is_none_or(|st| {
                            st.task_id.is_none() || (st.phase == "IDLE" && !st.is_alive())
                        })
                    })
                    .collect()
            };

            if !free_slots.is_empty() {
                let batch = state::pick_launch_batch(&q, &rt, free_slots.len());
                for (slot_name, task) in free_slots.into_iter().zip(batch.into_iter()) {
                    let task_id = task.id.clone();
                    let args = vec![
                        "orch".into(),
                        "--dir".into(),
                        store.root.to_string_lossy().into_owned(),
                        "--pool".into(),
                        store.pool.to_string_lossy().into_owned(),
                        "run".into(),
                        "--slot".into(),
                        slot_name.clone(),
                        "--task".into(),
                        task_id.clone(),
                        "--no-merge".into(),
                    ];
                    match spawn_detached(wc_dev_exe, &args) {
                        Ok(ch) => {
                            let child_pid = ch.id();
                            let now = state::now_unix();
                            let card_started = task.started_at.unwrap_or(now);
                            let _ = store.update_task(&task_id, |t| {
                                t.status = "in_progress".into();
                                if t.started_at.is_none() {
                                    t.started_at = Some(card_started);
                                }
                            });
                            let _ = store.mutate_runtime(|r| {
                                // Don't clobber if the fast-starting child already called slot_claim.
                                let already_claimed = r.slots.get(&slot_name).is_some_and(|st| {
                                    st.task_id.as_deref() == Some(task_id.as_str())
                                        && st.owner_pid == Some(child_pid)
                                });
                                if !already_claimed {
                                    r.slots.insert(
                                        slot_name.clone(),
                                        state::SlotState {
                                            slot: slot_name.clone(),
                                            task_id: Some(task_id.clone()),
                                            branch: Some(task.branch_name()),
                                            phase: "PREPARE".into(),
                                            worker: Some(task.effective_worker().to_string()),
                                            pid: None,
                                            owner_pid: Some(child_pid),
                                            started_at: card_started,
                                            last_activity: now,
                                            turns: 0,
                                            tokens: 0,
                                            ci_round: 0,
                                            verify_done: None,
                                            verify_total: None,
                                            waiting_verify: false,
                                            last_line: "Launching worker process".into(),
                                        },
                                    );
                                }
                            });
                            println!("[orch] launching {task_id} on {slot_name} (pid={child_pid})");
                            children.insert(slot_name, (task_id, ch));
                        }
                        Err(e) => {
                            eprintln!("[orch] failed to spawn {task_id} on {slot_name}: {e:#}");
                        }
                    }
                }
            }

            if do_merge && merge_child.is_none() && !store.merge_lock_held() {
                let q2 = store.load_queue()?;
                if q2.tasks.iter().any(|t| t.status == "ready") {
                    let mut args = vec![
                        "orch".into(),
                        "--dir".into(),
                        store.root.to_string_lossy().into_owned(),
                        "--pool".into(),
                        store.pool.to_string_lossy().into_owned(),
                        "merge-queue".into(),
                    ];
                    if !push {
                        args.push("--no-push".into());
                    }
                    match spawn_detached(wc_dev_exe, &args) {
                        Ok(ch) => {
                            println!("[orch] launched merge-queue (pid={})", ch.id());
                            merge_child = Some(ch);
                        }
                        Err(e) => eprintln!("[orch] failed to spawn merge-queue: {e:#}"),
                    }
                }
            }
        }
        thread::sleep(Duration::from_secs(3));
    }
}

fn print_status(s: &state::StatusSnapshot) {
    let disk = s
        .free_gb
        .map(|g| format!("{g:.1} GB disk"))
        .unwrap_or_else(|| "disk ?".into());
    let ram = s
        .free_ram_gb
        .map(|g| format!("{g:.1} GB RAM free"))
        .unwrap_or_else(|| "RAM ?".into());
    println!(
        "WC Orch | base={} @ {} | {disk}, {ram} | paused={} | p0_lock={} | next={}",
        s.base_branch,
        s.head_commit.as_deref().unwrap_or("?"),
        s.paused,
        s.p0_lock_active,
        s.next_runnable.as_deref().unwrap_or("none")
    );
    let merged_n = s.tasks.iter().filter(|t| t.column == "merged").count();
    let blocked_n = s.tasks.iter().filter(|t| t.column == "blocked").count();
    println!(
        "Totals  | merged={merged_n} blocked={blocked_n} turns={} tokens={}",
        s.totals.total_turns, s.totals.total_tokens
    );
    if !s.slots.is_empty() {
        println!("\nSlots:");
        for sl in &s.slots {
            println!(
                "  {:<8} {:<10} task={:<22} turns={:<3} {}",
                sl.slot,
                sl.phase,
                sl.task_id.as_deref().unwrap_or("-"),
                sl.turns,
                sl.last_line
            );
        }
    }
    for (col, label) in [
        ("blocked", "Blocked / Decisions"),
        ("in_flight", "In Flight"),
        ("queued", "Queued"),
        ("merged", "Merged"),
    ] {
        let items: Vec<_> = s.tasks.iter().filter(|t| t.column == col).collect();
        println!("\n{} ({}):", label, items.len());
        for item in items {
            let t = &item.task;
            let mark = if t.status == "queued" && item.held_by.is_none() { "*" } else { " " };
            println!(
                " {mark} [{:<6}] {:<24} {:<18} {}",
                t.priority, t.id, t.status, t.title
            );
            if let Some(last) = item.feed.last() {
                println!("      feed: ({}) {}", last.kind, last.msg);
            }
        }
    }
}
