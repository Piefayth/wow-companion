//! Single-owner orchestration state stored outside the repo (`S:\wc-orch\` by default).
//! Owns `queue.toml`, `decisions.toml`, `runtime.json`, `feeds/<id>.jsonl`, and `specs/<id>.md`.
use crate::orch::metrics;
use anyhow::{Context, Result, anyhow, bail};
use serde::{Deserialize, Serialize};
use std::{
    collections::{BTreeMap, BTreeSet},
    ffi::c_void,
    fs::{self, OpenOptions},
    io::Write,
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};

pub const DEFAULT_ORCH_DIR: &str = r"S:\wc-orch";
pub const DEFAULT_POOL_DIR: &str = r"S:\wc-pool";
pub const MIN_FREE_GB: f64 = 15.0;
pub const MIN_FREE_RAM_GB: f64 = 4.0;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct QueueFile {
    #[serde(default)]
    pub policy: Policy,
    #[serde(default)]
    pub tasks: Vec<Task>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Policy {
    #[serde(default = "default_max_wip")]
    pub max_wip: usize,
    #[serde(default = "default_max_verify")]
    pub max_verify: usize,
    #[serde(default = "default_base_branch")]
    pub base_branch: String,
    #[serde(default = "default_true")]
    pub require_green_base: bool,
    #[serde(default = "default_max_ci_rounds")]
    pub max_ci_rounds: u32,
    #[serde(default = "default_max_attempts")]
    pub max_attempts: u32,
    #[serde(default = "default_true")]
    pub p0_starvation_lock: bool,
    #[serde(default = "default_true")]
    pub p0_backfill_disjoint: bool,
}

impl Default for Policy {
    fn default() -> Self {
        Self {
            max_wip: default_max_wip(),
            max_verify: default_max_verify(),
            base_branch: default_base_branch(),
            require_green_base: true,
            max_ci_rounds: default_max_ci_rounds(),
            max_attempts: default_max_attempts(),
            p0_starvation_lock: true,
            p0_backfill_disjoint: true,
        }
    }
}

fn default_max_wip() -> usize {
    5
}
fn default_max_verify() -> usize {
    2
}
fn default_base_branch() -> String {
    "probe-windows-findings".to_string()
}
fn default_true() -> bool {
    true
}
fn default_max_ci_rounds() -> u32 {
    2
}
fn default_max_attempts() -> u32 {
    4
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Task {
    pub id: String,
    pub priority: String,
    pub status: String,
    pub title: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub design_ref: Option<String>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub depends_on: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub worker: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub reviewer: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub deletes: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub proof: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub branch: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub lane: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub commit: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub started_at: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub merged_at: Option<u64>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub tags: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub notes: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub decision_prompt: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub decision_answer: Option<String>,
    #[serde(default, skip_serializing_if = "is_zero_u32")]
    pub merge_retries: u32,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub merge_feedback: Option<String>,
    /// Monotonic count of full slot launches (covers crashes, retries, and merge requeues).
    #[serde(default, skip_serializing_if = "is_zero_u32")]
    pub attempts: u32,
    /// Per-card attempt budget override (extended by +1 on explicit human approval).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub attempt_budget: Option<u32>,
    /// Non-blocking reviewer backlog items (kept separate from `notes` so they never feed into specs).
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub review_backlog: Vec<String>,
}

fn is_zero_u32(v: &u32) -> bool {
    *v == 0
}

impl Task {
    pub fn priority_rank(&self) -> u8 {
        match self.priority.as_str() {
            "P0-PRE" => 0,
            "P0" => 1,
            "P1" => 2,
            "P2" => 3,
            _ => 4,
        }
    }

    pub fn is_p0(&self) -> bool {
        matches!(self.priority.as_str(), "P0-PRE" | "P0")
    }

    pub fn branch_name(&self) -> String {
        self.branch
            .clone()
            .unwrap_or_else(|| format!("orch/{}", self.id))
    }

    pub fn effective_worker(&self) -> &str {
        self.worker.as_deref().unwrap_or("astra")
    }

    pub fn effective_attempt_budget(&self, policy: &Policy) -> u32 {
        self.attempt_budget.unwrap_or(policy.max_attempts).max(1)
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct DecisionsFile {
    #[serde(default)]
    pub decision: Vec<Decision>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Decision {
    pub id: String,
    pub date: String,
    #[serde(default)]
    pub tags: Vec<String>,
    pub quote: String,
    pub rule: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct MergeProgress {
    pub tasks: Vec<String>,
    pub stage: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub done: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub total: Option<u32>,
    pub last_line: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct RuntimeState {
    #[serde(default)]
    pub paused: bool,
    #[serde(default)]
    pub updated_at: u64,
    #[serde(default)]
    pub slots: BTreeMap<String, SlotState>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub merge_progress: Option<MergeProgress>,
    #[serde(default)]
    pub totals: RunTotals,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct RunTotals {
    #[serde(default)]
    pub total_turns: u64,
    #[serde(default)]
    pub total_tokens: u64,
    #[serde(default)]
    pub merges_since_full_verify: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SlotState {
    pub slot: String,
    pub task_id: Option<String>,
    pub branch: Option<String>,
    pub phase: String,
    pub worker: Option<String>,
    pub pid: Option<u32>,
    /// PID of the orchestrator `loop`/`run` process owning this slot (never killed by `Stop`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub owner_pid: Option<u32>,
    pub started_at: u64,
    #[serde(default)]
    pub last_activity: u64,
    pub turns: u32,
    pub tokens: u64,
    pub ci_round: u32,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub verify_done: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub verify_total: Option<u32>,
    #[serde(default, skip_serializing_if = "is_false")]
    pub waiting_verify: bool,
    pub last_line: String,
}

fn is_false(v: &bool) -> bool {
    !*v
}

impl SlotState {
    /// True while either the slot's owning `orch run` process or its active child process is alive.
    /// Checking `owner_pid` unconditionally prevents `reap_dead_slots()` from falsely reaping a
    /// live slot in the window after a child (`verify`, `lint`, `codex`) exits before the owner
    /// clears or replaces `pid`.
    pub fn is_alive(&self) -> bool {
        self.owner_pid.is_some_and(pid_alive) || self.pid.is_some_and(pid_alive)
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ModelInfo {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub model: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub effort: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub context_window: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub model_provider: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cli_version: Option<String>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct FeedEvent {
    pub ts: u64,
    pub kind: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub step: Option<String>,
    /// Phase ends use the same monotonic timer as the run metrics.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub duration_s: Option<u64>,
    #[serde(flatten)]
    pub model_info: ModelInfo,
    pub msg: String,
}

#[derive(Debug, Clone, Serialize)]
pub struct StatusSnapshot {
    pub server_now: u64,
    pub orch_dir: String,
    pub pool_dir: String,
    pub base_branch: String,
    pub head_commit: Option<String>,
    pub free_gb: Option<f64>,
    pub free_ram_gb: Option<f64>,
    pub paused: bool,
    pub p0_lock_active: bool,
    pub next_runnable: Option<String>,
    pub policy: Policy,
    pub totals: RunTotals,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub merge_progress: Option<MergeProgress>,
    pub slots: Vec<SlotSnapshot>,
    pub tasks: Vec<TaskSnapshot>,
    pub decisions: Vec<Decision>,
}

#[derive(Debug, Clone, Serialize)]
pub struct SlotSnapshot {
    pub slot: String,
    pub task_id: Option<String>,
    pub branch: Option<String>,
    pub phase: String,
    pub worker: Option<String>,
    #[serde(flatten)]
    pub model_info: ModelInfo,
    pub pid: Option<u32>,
    pub alive: bool,
    pub started_at: u64,
    pub last_activity: u64,
    pub elapsed_secs: u64,
    pub idle_secs: u64,
    pub turns: u32,
    pub tokens: u64,
    pub ci_round: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub verify_done: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub verify_total: Option<u32>,
    pub last_line: String,
}

#[derive(Debug, Clone, Serialize)]
pub struct CycleStep {
    pub kind: String,
    pub ts: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub duration_s: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub detail: Option<String>,
    #[serde(flatten)]
    pub model_info: ModelInfo,
}

#[derive(Debug, Clone, Default, Serialize)]
pub struct TaskCycles {
    pub attempts: u32,
    pub verifies: u32,
    pub fixes: u32,
    pub reviews: u32,
    pub review_fixes: u32,
    pub merges: u32,
    pub trail: Vec<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub steps: Vec<CycleStep>,
}

#[derive(Debug, Clone, Serialize)]
pub struct TaskSnapshot {
    pub task: Task,
    pub column: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub held_by: Option<String>,
    pub has_spec: bool,
    pub cycles: TaskCycles,
    pub feed: Vec<FeedEvent>,
}

pub struct Store {
    pub root: PathBuf,
    pub pool: PathBuf,
}

impl Store {
    pub fn open(dir: Option<PathBuf>, pool: Option<PathBuf>) -> Result<Self> {
        let root = dir
            .or_else(|| std::env::var_os("WC_ORCH_DIR").map(PathBuf::from))
            .unwrap_or_else(|| PathBuf::from(DEFAULT_ORCH_DIR));
        let pool = pool
            .or_else(|| std::env::var_os("WC_POOL_DIR").map(PathBuf::from))
            .unwrap_or_else(|| PathBuf::from(DEFAULT_POOL_DIR));
        fs::create_dir_all(root.join("feeds"))
            .with_context(|| format!("creating {}", root.join("feeds").display()))?;
        fs::create_dir_all(root.join("specs"))
            .with_context(|| format!("creating {}", root.join("specs").display()))?;
        fs::create_dir_all(root.join("cancel"))
            .with_context(|| format!("creating {}", root.join("cancel").display()))?;
        Ok(Self { root, pool })
    }

    pub fn cancel_path(&self, id: &str) -> PathBuf {
        self.root.join("cancel").join(id)
    }

    pub fn request_cancel(&self, id: &str) -> Result<()> {
        fs::write(self.cancel_path(id), format!("{}\n", now_unix()))?;
        Ok(())
    }

    pub fn is_cancelled(&self, id: &str) -> bool {
        self.cancel_path(id).exists()
    }

    pub fn clear_cancel(&self, id: &str) {
        let _ = fs::remove_file(self.cancel_path(id));
    }

    pub fn queue_path(&self) -> PathBuf {
        self.root.join("queue.toml")
    }

    pub fn decisions_path(&self) -> PathBuf {
        self.root.join("decisions.toml")
    }

    pub fn runtime_path(&self) -> PathBuf {
        self.root.join("runtime.json")
    }

    pub fn spec_path(&self, id: &str) -> PathBuf {
        self.root.join("specs").join(format!("{id}.md"))
    }

    pub fn feed_path(&self, id: &str) -> PathBuf {
        self.root.join("feeds").join(format!("{id}.jsonl"))
    }

    pub fn load_queue(&self) -> Result<QueueFile> {
        let path = self.queue_path();
        if !path.exists() {
            return Ok(QueueFile {
                policy: Policy::default(),
                tasks: Vec::new(),
            });
        }
        let text = fs::read_to_string(&path).with_context(|| format!("reading {}", path.display()))?;
        toml::from_str(&text).with_context(|| format!("parsing {}", path.display()))
    }

    pub fn with_lock<T>(&self, f: impl FnOnce() -> Result<T>) -> Result<T> {
        let lock_path = self.root.join(".state.lock");
        let file = OpenOptions::new()
            .create(true)
            .read(true)
            .write(true)
            .open(&lock_path)
            .with_context(|| format!("opening {}", lock_path.display()))?;
        file.lock().with_context(|| format!("locking {}", lock_path.display()))?;
        let res = f();
        let _ = file.unlock();
        res
    }

    pub fn save_queue(&self, queue: &QueueFile) -> Result<()> {
        let text = toml::to_string_pretty(queue).context("serializing queue.toml")?;
        atomic_write(&self.queue_path(), text.as_bytes())
    }

    pub fn load_decisions(&self) -> Result<DecisionsFile> {
        let path = self.decisions_path();
        if !path.exists() {
            return Ok(DecisionsFile::default());
        }
        let text = fs::read_to_string(&path).with_context(|| format!("reading {}", path.display()))?;
        toml::from_str(&text).with_context(|| format!("parsing {}", path.display()))
    }

    pub fn save_decisions(&self, decisions: &DecisionsFile) -> Result<()> {
        let text = toml::to_string_pretty(decisions).context("serializing decisions.toml")?;
        atomic_write(&self.decisions_path(), text.as_bytes())
    }

    pub fn load_runtime(&self) -> Result<RuntimeState> {
        let path = self.runtime_path();
        if !path.exists() {
            return Ok(RuntimeState::default());
        }
        let text = fs::read_to_string(&path).with_context(|| format!("reading {}", path.display()))?;
        serde_json::from_str(&text).with_context(|| format!("parsing {}", path.display()))
    }

    pub fn save_runtime(&self, runtime: &mut RuntimeState) -> Result<()> {
        runtime.updated_at = now_unix();
        let text = serde_json::to_string_pretty(runtime).context("serializing runtime.json")?;
        atomic_write(&self.runtime_path(), text.as_bytes())
    }

    pub fn mutate_runtime(&self, f: impl FnOnce(&mut RuntimeState)) -> Result<()> {
        self.with_lock(|| {
            let mut rt = self.load_runtime()?;
            f(&mut rt);
            self.save_runtime(&mut rt)
        })
    }

    pub fn append_feed(&self, id: &str, kind: &str, msg: impl Into<String>) -> Result<()> {
        self.append_event(id, FeedEvent {
            kind: kind.into(),
            msg: msg.into(),
            ..Default::default()
        })
    }

    pub fn append_model(&self, id: &str, info: &ModelInfo) -> Result<()> {
        let mut fields = Vec::new();
        if let Some(model) = &info.model {
            fields.push(model.clone());
        }
        if let Some(effort) = &info.effort {
            fields.push(format!("{effort} effort"));
        }
        if let Some(window) = info.context_window {
            fields.push(format!("{window} token context"));
        }
        self.append_event(id, FeedEvent {
            kind: "model".into(),
            model_info: info.clone(),
            msg: fields.join(" · "),
            ..Default::default()
        })
    }

    pub fn append_step(
        &self,
        id: &str,
        kind: &str,
        step: &str,
        duration_s: Option<u64>,
        msg: impl Into<String>,
    ) -> Result<()> {
        self.append_event(id, FeedEvent {
            kind: kind.into(),
            step: Some(step.into()),
            duration_s,
            msg: msg.into(),
            ..Default::default()
        })
    }

    fn append_event(&self, id: &str, mut ev: FeedEvent) -> Result<()> {
        ev.ts = now_unix();
        let mut line = serde_json::to_string(&ev)?;
        line.push('\n');
        let mut f = OpenOptions::new()
            .create(true)
            .append(true)
            .open(self.feed_path(id))?;
        f.write_all(line.as_bytes())?;
        Ok(())
    }

    pub fn read_activity(&self, id: &str, tail: usize, include_detail: bool) -> (TaskCycles, Vec<FeedEvent>) {
        let events = self.read_feed(id, 0);
        let cycles = cycles_from_feed(&events, include_detail);
        (cycles, feed_tail(events, tail))
    }

    pub fn read_feed(&self, id: &str, tail: usize) -> Vec<FeedEvent> {
        let Ok(text) = fs::read_to_string(self.feed_path(id)) else {
            return Vec::new();
        };
        let events: Vec<FeedEvent> = text
            .lines()
            .filter_map(|l| serde_json::from_str::<FeedEvent>(l).ok())
            .collect();
        feed_tail(events, tail)
    }

    pub fn matching_decisions(&self, task: &Task) -> Result<Vec<Decision>> {
        let all = self.load_decisions()?;
        let mut wanted: BTreeSet<String> = task.tags.iter().map(|s| s.to_lowercase()).collect();
        wanted.insert("orchestration".to_string());
        if task.id.starts_with("msg-") {
            wanted.insert("message-model".to_string());
            wanted.insert("channel".to_string());
            wanted.insert("install".to_string());
            wanted.insert("stream".to_string());
        }
        Ok(all
            .decision
            .into_iter()
            .filter(|d| d.tags.iter().any(|t| wanted.contains(&t.to_lowercase())))
            .collect())
    }

    pub fn append_decision(&self, quote: &str, rule: &str, tags: Vec<String>) -> Result<Decision> {
        self.with_lock(|| {
            let mut file = self.load_decisions()?;
            let next_num = file
                .decision
                .iter()
                .filter_map(|d| d.id.strip_prefix('D')?.parse::<u32>().ok())
                .max()
                .unwrap_or(0)
                + 1;
            let d = Decision {
                id: format!("D{next_num:03}"),
                date: today_utc(),
                tags: if tags.is_empty() {
                    vec!["orchestration".to_string()]
                } else {
                    tags
                },
                quote: quote.to_string(),
                rule: rule.to_string(),
            };
            file.decision.push(d.clone());
            self.save_decisions(&file)?;
            Ok(d)
        })
    }

    pub fn update_task(&self, id: &str, f: impl FnOnce(&mut Task)) -> Result<Task> {
        self.with_lock(|| {
            let mut q = self.load_queue()?;
            let task = q
                .tasks
                .iter_mut()
                .find(|t| t.id == id)
                .ok_or_else(|| anyhow!("unknown task id: {id}"))?;
            f(task);
            let updated = task.clone();
            self.save_queue(&q)?;
            Ok(updated)
        })
    }

    pub fn set_paused(&self, paused: bool) -> Result<()> {
        self.mutate_runtime(|rt| rt.paused = paused)
    }

    /// Clear any slot in `runtime.json` whose worker/owner PID is no longer alive, and re-queue any
    /// `in_progress`/`verifying`/`reviewing` task in `queue.toml` not owned by a live slot.
    /// Prevents orphaned tasks from staying stranded in "In Flight" after `orch down` or a crash.
    pub fn reap_dead_slots(&self) -> Result<()> {
        let merge_busy = self.merge_lock_held();
        let mut live_tasks: BTreeSet<String> = BTreeSet::new();
        self.mutate_runtime(|rt| {
            if !merge_busy {
                rt.merge_progress = None;
            }
            for (name, slot) in rt.slots.iter_mut() {
                if let Some(tid) = slot.task_id.as_ref() {
                    if slot.is_alive() {
                        live_tasks.insert(tid.clone());
                    } else {
                        *slot = SlotState {
                            slot: name.clone(),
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
                        };
                    }
                }
            }
        })?;
        if !self.queue_path().exists() {
            return Ok(());
        }
        let mut requeued: Vec<String> = Vec::new();
        let mut crashed_blocked: Vec<(String, u32, u32)> = Vec::new();
        let mut restored_ready: Vec<String> = Vec::new();
        self.with_lock(|| {
            let mut q = self.load_queue()?;
            let policy = q.policy.clone();
            let mut changed = false;
            for t in &mut q.tasks {
                if matches!(t.status.as_str(), "in_progress" | "verifying" | "reviewing")
                    && !live_tasks.contains(&t.id)
                {
                    let budget = t.effective_attempt_budget(&policy);
                    // Ensure at least one attempt is counted even if the process died before run_task persisted it.
                    let used = t.attempts.max(1);
                    t.attempts = used;
                    if used >= budget {
                        t.status = "blocked_on_decision".into();
                        t.decision_prompt = Some(format!(
                            "Slot process exited unexpectedly and exhausted its attempt budget ({used}/{budget}). Inspect feed/branch before approving another retry."
                        ));
                        crashed_blocked.push((t.id.clone(), used, budget));
                    } else {
                        t.status = "queued".into();
                        requeued.push(t.id.clone());
                    }
                    changed = true;
                } else if t.status == "merging" && !merge_busy {
                    t.status = "ready".into();
                    restored_ready.push(t.id.clone());
                    changed = true;
                }
            }
            if changed {
                self.save_queue(&q)?;
            }
            Ok(())
        })?;
        for id in requeued {
            let _ = self.append_step(
                &id,
                "info",
                "requeued",
                None,
                "Re-queued after runner restart (branch commits preserved)",
            );
        }
        for (id, used, budget) in crashed_blocked {
            let _ = self.append_step(
                &id,
                "error",
                "blocked",
                None,
                format!("BLOCKED: slot exited unexpectedly after {used}/{budget} attempt(s)"),
            );
        }
        for id in restored_ready {
            let _ = self.append_step(
                &id,
                "info",
                "ready",
                None,
                "Restored to ready for merge-queue after runner restart",
            );
        }
        Ok(())
    }

    pub fn snapshot(&self, repo_root: Option<&Path>, feed_tail: usize) -> Result<StatusSnapshot> {
        let queue = self.load_queue()?;
        let runtime = self.load_runtime()?;
        let decisions = self.load_decisions()?.decision;
        let now = now_unix();

        let p0_lock_active = p0_lock_active(&queue);
        let next_runnable = next_runnable(&queue, &runtime).map(|t| t.id.clone());

        let free_gb = free_disk_gb(&self.pool).or_else(|| free_disk_gb(&self.root));
        let free_ram = free_ram_gb();
        let res_hold = resource_hold_from(free_gb, free_ram);

        let tasks: Vec<TaskSnapshot> = queue
            .tasks
            .iter()
            .map(|t| {
                let column = kanban_column(&t.status).to_string();
                let held_by = held_reason(&queue, &runtime, t, res_hold.as_deref());
                let has_spec = self.spec_path(&t.id).exists();
                let (cycles, feed) = self.read_activity(&t.id, feed_tail, false);
                TaskSnapshot {
                    task: t.clone(),
                    column,
                    held_by,
                    has_spec,
                    cycles,
                    feed,
                }
            })
            .collect();

        let slots: Vec<SlotSnapshot> = runtime
            .slots
            .values()
            .map(|s| {
                let alive = s.is_alive();
                let elapsed_secs = if s.started_at > 0 && now >= s.started_at {
                    now - s.started_at
                } else {
                    0
                };
                let act = if s.last_activity > 0 { s.last_activity } else { s.started_at };
                let idle_secs = if act > 0 && now >= act { now - act } else { 0 };
                let model_info = s.task_id.as_ref()
                    .filter(|_| s.pid.is_some())
                    .and_then(|id| tasks.iter().find(|item| &item.task.id == id))
                    .and_then(|item| item.cycles.steps.last())
                    .filter(|step| step.duration_s.is_none())
                    .map(|step| step.model_info.clone())
                    .unwrap_or_default();
                SlotSnapshot {
                    slot: s.slot.clone(),
                    task_id: s.task_id.clone(),
                    branch: s.branch.clone(),
                    phase: s.phase.clone(),
                    worker: s.worker.clone(),
                    model_info,
                    pid: s.pid,
                    alive,
                    started_at: s.started_at,
                    last_activity: act,
                    elapsed_secs,
                    idle_secs,
                    turns: s.turns,
                    tokens: s.tokens,
                    ci_round: s.ci_round,
                    verify_done: s.verify_done,
                    verify_total: s.verify_total,
                    last_line: s.last_line.clone(),
                }
            })
            .collect();

        // Single source of truth for cumulative turns & tokens: recorded `metrics.jsonl` runs
        // plus active in-flight slots (no separate drifting accumulator in `runtime.json`).
        let recorded = metrics::load_all(&self.root);
        let live_turns: u64 = slots.iter().map(|s| s.turns as u64).sum();
        let live_tokens: u64 = slots.iter().map(|s| s.tokens).sum();
        let totals = RunTotals {
            total_turns: recorded.iter().map(|m| m.steps as u64).sum::<u64>() + live_turns,
            total_tokens: recorded.iter().map(|m| m.tokens).sum::<u64>() + live_tokens,
            merges_since_full_verify: runtime.totals.merges_since_full_verify,
        };

        let head_commit = repo_root.and_then(git_head_short);

        Ok(StatusSnapshot {
            server_now: now,
            orch_dir: self.root.display().to_string(),
            pool_dir: self.pool.display().to_string(),
            base_branch: queue.policy.base_branch.clone(),
            head_commit,
            free_gb,
            free_ram_gb: free_ram,
            paused: runtime.paused,
            p0_lock_active,
            next_runnable,
            policy: queue.policy,
            totals,
            merge_progress: runtime.merge_progress,
            slots,
            tasks,
            decisions,
        })
    }

    pub fn resource_hold_reason(&self) -> Option<String> {
        let disk = free_disk_gb(&self.pool).or_else(|| free_disk_gb(&self.root));
        resource_hold_from(disk, free_ram_gb())
    }

    pub fn merge_lock_held(&self) -> bool {
        let path = self.root.join(".merge.lock");
        let Ok(file) = OpenOptions::new().create(true).read(true).write(true).open(&path) else {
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

    /// Exclusive lock held while fast-forwarding main and rebuilding `wc-dev.exe` so workers
    /// wait for the fresh binary instead of hitting `fresh::check()` during the swap window.
    pub fn acquire_rebuild_lock(&self) -> Result<RebuildLock> {
        let path = self.root.join(".rebuild.lock");
        let file = OpenOptions::new()
            .create(true)
            .read(true)
            .write(true)
            .open(&path)
            .with_context(|| format!("opening {}", path.display()))?;
        file.lock()
            .with_context(|| format!("locking {}", path.display()))?;
        Ok(RebuildLock { _file: file })
    }

    /// Wait until any in-progress `wc-dev.exe` rebuild finishes (or `task_id` is cancelled).
    pub fn wait_for_rebuild(&self, task_id: &str) {
        let path = self.root.join(".rebuild.lock");
        let Ok(file) = OpenOptions::new().create(true).read(true).write(true).open(&path) else {
            return;
        };
        while !self.is_cancelled(task_id) {
            if file.try_lock_shared().is_ok() {
                let _ = file.unlock();
                return;
            }
            std::thread::sleep(std::time::Duration::from_millis(250));
        }
    }

    /// Priority-aware verify permit budget shared by `worker.rs` and `merge_queue.rs`:
    /// - Yields (`Err(reason)`) if any strictly higher-priority live slot or waiting merge batch
    ///   is waiting for a verify permit (so P1/P2 can never jump ahead of a waiting P0).
    /// - While `p0_lock_active` and `max_verify > 1`, caps P1/P2 to `max_verify - 1` permits so
    ///   one verify permit always stays reserved as a zero-wait P0 express lane.
    pub fn verify_slot_budget(&self, my_rank: u8) -> Result<std::result::Result<(usize, usize), String>> {
        let q = self.load_queue()?;
        let rt = self.load_runtime()?;
        let max_verify = q.policy.max_verify.max(1);
        let p0_lock = p0_lock_active(&q);

        let rank_of = |tid: &str| -> u8 {
            q.tasks
                .iter()
                .find(|t| t.id == tid)
                .map(Task::priority_rank)
                .unwrap_or(4)
        };

        let higher_slot_waiting = rt.slots.values().any(|st| {
            st.waiting_verify
                && st.is_alive()
                && st.task_id.as_deref().is_some_and(|tid| rank_of(tid) < my_rank)
        });
        let higher_merge_waiting = rt.merge_progress.as_ref().is_some_and(|mp| {
            mp.stage == "waiting" && mp.tasks.iter().any(|tid| rank_of(tid) < my_rank)
        });
        if higher_slot_waiting || higher_merge_waiting {
            return Ok(Err("Yielding verify slot to higher-priority P0".into()));
        }

        let effective_limit = if my_rank > 1 && p0_lock && max_verify > 1 {
            max_verify - 1
        } else {
            max_verify
        };
        Ok(Ok((effective_limit, max_verify)))
    }

    /// Non-blocking file-locked semaphore for heavy `VERIFY` runs.
    /// Counts total active permits across `0..max_verify` before claiming one, so reserving an
    /// express lane (`effective_limit < max_verify`) can never be bypassed when a P0 holds a
    /// higher-indexed lock while a lower index frees up. OS releases locks automatically on drop/death.
    pub fn try_acquire_verify_permit(&self, effective_limit: usize, max_verify: usize) -> Option<VerifyPermit> {
        let total = max_verify.max(effective_limit).max(1);
        let cap = effective_limit.clamp(1, total);
        self.with_lock(|| {
            let mut busy = 0usize;
            let mut candidate: Option<fs::File> = None;
            for idx in 0..total {
                let path = self.root.join(format!(".verify-{idx}.lock"));
                let Ok(file) = OpenOptions::new().create(true).read(true).write(true).open(&path) else {
                    continue;
                };
                if file.try_lock().is_ok() {
                    if candidate.is_none() {
                        candidate = Some(file);
                    } else {
                        let _ = file.unlock();
                    }
                } else {
                    busy += 1;
                }
            }
            if busy >= cap {
                if let Some(f) = candidate {
                    let _ = f.unlock();
                }
                return Ok(None);
            }
            Ok(candidate.map(|file| VerifyPermit { _file: file }))
        })
        .ok()
        .flatten()
    }

    pub fn fingerprint(&self) -> u64 {
        let mut h = blake3::Hasher::new();
        for path in [self.queue_path(), self.decisions_path(), self.runtime_path()] {
            if let Ok(meta) = fs::metadata(&path) {
                h.update(&meta.len().to_le_bytes());
                if let Ok(m) = meta.modified()
                    && let Ok(d) = m.duration_since(UNIX_EPOCH)
                {
                    h.update(&d.as_nanos().to_le_bytes());
                }
            }
        }
        if let Ok(entries) = fs::read_dir(self.root.join("feeds")) {
            let mut names: Vec<_> = entries.flatten().collect();
            names.sort_by_key(|e| e.file_name());
            for entry in names {
                if let Ok(meta) = entry.metadata() {
                    h.update(entry.file_name().as_encoded_bytes());
                    h.update(&meta.len().to_le_bytes());
                }
            }
        }
        let bytes = h.finalize();
        u64::from_le_bytes(bytes.as_bytes()[..8].try_into().unwrap())
    }
}

pub fn kanban_column(status: &str) -> &'static str {
    match status {
        "blocked_on_decision" | "spec_needed" | "failed" => "blocked",
        "in_progress" | "verifying" | "reviewing" | "ready" | "merging" => "in_flight",
        "done" | "merged" => "merged",
        _ => "queued",
    }
}

pub fn p0_lock_active(queue: &QueueFile) -> bool {
    queue.policy.p0_starvation_lock
        && queue
            .tasks
            .iter()
            .any(|t| t.is_p0() && !matches!(t.status.as_str(), "done" | "merged"))
}

pub fn runnable_tasks<'a>(queue: &'a QueueFile, runtime: &RuntimeState) -> Vec<&'a Task> {
    if runtime.paused {
        return Vec::new();
    }
    let done: BTreeSet<&str> = queue
        .tasks
        .iter()
        .filter(|t| matches!(t.status.as_str(), "done" | "merged"))
        .map(|t| t.id.as_str())
        .collect();
    let active_ids: BTreeSet<&str> = runtime
        .slots
        .values()
        .filter(|s| s.is_alive())
        .filter_map(|s| s.task_id.as_deref())
        .chain(
            queue
                .tasks
                .iter()
                .filter(|t| matches!(t.status.as_str(), "in_progress" | "verifying" | "reviewing"))
                .map(|t| t.id.as_str()),
        )
        .collect();
    let occupied_lanes: BTreeSet<&str> = queue
        .tasks
        .iter()
        .filter(|t| active_ids.contains(t.id.as_str()))
        .filter_map(|t| t.lane.as_deref())
        .collect();

    let lock = p0_lock_active(queue);
    let backfill = queue.policy.p0_backfill_disjoint;

    let mut out: Vec<(usize, &Task)> = queue
        .tasks
        .iter()
        .enumerate()
        .filter(|(_, t)| t.status == "queued")
        .filter(|(_, t)| !active_ids.contains(t.id.as_str()))
        .filter(|(_, t)| t.lane.as_deref().is_none_or(|l| !occupied_lanes.contains(l)))
        .filter(|(_, t)| {
            if !lock || t.is_p0() {
                true
            } else {
                // P0 always claims slots first (sorted ahead); disjoint P1 may backfill idle slots
                // when p0_backfill_disjoint is enabled. P2 stays locked behind P0.
                backfill && t.priority == "P1"
            }
        })
        .filter(|(_, t)| t.depends_on.iter().all(|dep| done.contains(dep.as_str())))
        .collect();
    out.sort_by_key(|(idx, t)| (t.priority_rank(), *idx));
    out.into_iter().map(|(_, t)| t).collect()
}

pub struct VerifyPermit {
    _file: fs::File,
}

pub struct RebuildLock {
    _file: fs::File,
}

fn resource_hold_from(free_disk: Option<f64>, free_ram: Option<f64>) -> Option<String> {
    if let Some(gb) = free_disk
        && gb < MIN_FREE_GB
    {
        return Some(format!("low disk ({gb:.1} GB free < {MIN_FREE_GB:.0} GB)"));
    }
    if let Some(gb) = free_ram
        && gb < MIN_FREE_RAM_GB
    {
        return Some(format!("low RAM ({gb:.1} GB free < {MIN_FREE_RAM_GB:.0} GB)"));
    }
    None
}

/// Single owner of why a queued/parked card is currently held (matches `runnable_tasks` rules).
/// Returns `None` when the card is runnable now (or is already active/blocked/merged).
pub fn held_reason(
    queue: &QueueFile,
    runtime: &RuntimeState,
    task: &Task,
    resource_hold: Option<&str>,
) -> Option<String> {
    if task.status == "parked" {
        return Some("parked".into());
    }
    if task.status != "queued" {
        return None;
    }
    if runtime.paused {
        return Some("paused".into());
    }
    let done: BTreeSet<&str> = queue
        .tasks
        .iter()
        .filter(|t| matches!(t.status.as_str(), "done" | "merged"))
        .map(|t| t.id.as_str())
        .collect();
    let missing_deps: Vec<&str> = task
        .depends_on
        .iter()
        .map(String::as_str)
        .filter(|d| !done.contains(d))
        .collect();
    if !missing_deps.is_empty() {
        return Some(format!("deps: {}", missing_deps.join(", ")));
    }
    let lock = p0_lock_active(queue);
    if lock && !task.is_p0() && !(queue.policy.p0_backfill_disjoint && task.priority == "P1") {
        return Some("p0_lock".into());
    }
    let active_ids: BTreeSet<&str> = runtime
        .slots
        .values()
        .filter(|s| s.is_alive())
        .filter_map(|s| s.task_id.as_deref())
        .chain(
            queue
                .tasks
                .iter()
                .filter(|t| matches!(t.status.as_str(), "in_progress" | "verifying" | "reviewing"))
                .map(|t| t.id.as_str()),
        )
        .collect();
    if let Some(lane) = task.lane.as_deref()
        && let Some(holder) = queue
            .tasks
            .iter()
            .find(|t| active_ids.contains(t.id.as_str()) && t.lane.as_deref() == Some(lane))
    {
        return Some(format!("lane: {lane} ({})", holder.id));
    }
    let busy_count = active_ids.len().max(
        runtime
            .slots
            .values()
            .filter(|s| s.task_id.is_some() && s.is_alive())
            .count(),
    );
    if busy_count >= queue.policy.max_wip {
        return Some(format!("slots_full ({busy_count}/{})", queue.policy.max_wip));
    }
    if let Some(reason) = resource_hold {
        return Some(reason.to_string());
    }
    None
}

pub fn pick_launch_batch<'a>(
    queue: &'a QueueFile,
    runtime: &RuntimeState,
    free_slots: usize,
) -> Vec<&'a Task> {
    if free_slots == 0 {
        return Vec::new();
    }
    let mut picked: Vec<&Task> = Vec::new();
    let mut used_lanes: BTreeSet<&str> = BTreeSet::new();
    for t in runnable_tasks(queue, runtime) {
        if picked.len() >= free_slots {
            break;
        }
        if let Some(lane) = t.lane.as_deref()
            && !used_lanes.insert(lane)
        {
            continue;
        }
        picked.push(t);
    }
    picked
}

pub fn next_runnable<'a>(queue: &'a QueueFile, runtime: &RuntimeState) -> Option<&'a Task> {
    let active_count = runtime
        .slots
        .values()
        .filter(|s| s.task_id.is_some() && s.is_alive())
        .count();
    if active_count >= queue.policy.max_wip {
        return None;
    }
    runnable_tasks(queue, runtime).into_iter().next()
}

pub fn check_disk_headroom(path: &Path) -> Result<f64> {
    let Some(free) = free_disk_gb(path) else {
        return Ok(999.0);
    };
    if free < MIN_FREE_GB {
        bail!(
            "disk free space at {} is {:.2} GB (< {:.0} GB safety floor); free space before launching workers",
            path.display(),
            free,
            MIN_FREE_GB
        );
    }
    Ok(free)
}

pub fn now_unix() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

pub fn today_utc() -> String {
    let days = now_unix() / 86_400;
    // Civil date from Unix days (Howard Hinnant algorithm)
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
    format!("{y:04}-{m:02}-{d:02}")
}

fn atomic_write(path: &Path, bytes: &[u8]) -> Result<()> {
    use std::sync::atomic::{AtomicU64, Ordering};
    static SEQ: AtomicU64 = AtomicU64::new(0);
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let seq = SEQ.fetch_add(1, Ordering::Relaxed);
    let tmp = path.with_extension(format!("tmp.{}.{seq}", std::process::id()));
    fs::write(&tmp, bytes).with_context(|| format!("writing {}", tmp.display()))?;
    fs::rename(&tmp, path).with_context(|| format!("renaming {} -> {}", tmp.display(), path.display()))
}

fn git_head_short(repo: &Path) -> Option<String> {
    let out = std::process::Command::new("git")
        .args(["rev-parse", "--short", "HEAD"])
        .current_dir(repo)
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    Some(String::from_utf8_lossy(&out.stdout).trim().to_string())
}

#[cfg(windows)]
pub fn free_disk_gb(path: &Path) -> Option<f64> {
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::Storage::FileSystem::GetDiskFreeSpaceExW;

    let probe = if path.exists() {
        path.to_path_buf()
    } else {
        path.ancestors().find(|p| p.exists())?.to_path_buf()
    };
    let wide: Vec<u16> = probe.as_os_str().encode_wide().chain(Some(0)).collect();
    let mut avail: u64 = 0;
    let ok = unsafe {
        GetDiskFreeSpaceExW(wide.as_ptr(), &mut avail, std::ptr::null_mut(), std::ptr::null_mut())
    };
    if ok == 0 {
        return None;
    }
    Some(avail as f64 / (1024.0 * 1024.0 * 1024.0))
}

#[cfg(not(windows))]
pub fn free_disk_gb(_path: &Path) -> Option<f64> {
    None
}

#[cfg(windows)]
#[repr(C)]
struct MemoryStatusEx {
    dw_length: u32,
    dw_memory_load: u32,
    ull_total_phys: u64,
    ull_avail_phys: u64,
    ull_total_page_file: u64,
    ull_avail_page_file: u64,
    ull_total_virtual: u64,
    ull_avail_virtual: u64,
    ull_avail_extended_virtual: u64,
}

#[cfg(windows)]
pub fn free_ram_gb() -> Option<f64> {
    let mut mem = MemoryStatusEx {
        dw_length: std::mem::size_of::<MemoryStatusEx>() as u32,
        dw_memory_load: 0,
        ull_total_phys: 0,
        ull_avail_phys: 0,
        ull_total_page_file: 0,
        ull_avail_page_file: 0,
        ull_total_virtual: 0,
        ull_avail_virtual: 0,
        ull_avail_extended_virtual: 0,
    };
    let ok = unsafe { GlobalMemoryStatusEx(&mut mem) };
    if ok == 0 {
        return None;
    }
    Some(mem.ull_avail_phys as f64 / (1024.0 * 1024.0 * 1024.0))
}

#[cfg(not(windows))]
pub fn free_ram_gb() -> Option<f64> {
    None
}

#[cfg(windows)]
#[link(name = "kernel32")]
unsafe extern "system" {
    fn GlobalMemoryStatusEx(buf: *mut MemoryStatusEx) -> i32;
    fn OpenProcess(access: u32, inherit: i32, pid: u32) -> *mut c_void;
    fn GetExitCodeProcess(process: *mut c_void, code: *mut u32) -> i32;
    fn TerminateProcess(process: *mut c_void, code: u32) -> i32;
    fn CloseHandle(handle: *mut c_void) -> i32;
}

#[cfg(windows)]
pub fn pid_alive(pid: u32) -> bool {
    const PROCESS_QUERY_LIMITED_INFORMATION: u32 = 0x1000;
    const STILL_ACTIVE: u32 = 259;
    unsafe {
        let h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
        if h.is_null() {
            return false;
        }
        let mut code: u32 = 0;
        let ok = GetExitCodeProcess(h, &mut code);
        CloseHandle(h);
        ok != 0 && code == STILL_ACTIVE
    }
}

#[cfg(not(windows))]
pub fn pid_alive(_pid: u32) -> bool {
    false
}

#[cfg(windows)]
pub fn kill_pid(pid: u32) -> bool {
    const PROCESS_TERMINATE: u32 = 0x0001;
    unsafe {
        let h = OpenProcess(PROCESS_TERMINATE, 0, pid);
        if h.is_null() {
            return false;
        }
        let ok = TerminateProcess(h, 1);
        CloseHandle(h);
        ok != 0
    }
}

#[cfg(not(windows))]
pub fn kill_pid(_pid: u32) -> bool {
    false
}

/// Kill `pid` and its entire descendant process tree (cmd/codex/powershell/cargo/python).
pub fn kill_process_tree(pid: u32) -> bool {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        let ok = std::process::Command::new("taskkill")
            .args(["/PID", &pid.to_string(), "/T", "/F"])
            .creation_flags(CREATE_NO_WINDOW)
            .stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .status()
            .is_ok_and(|s| s.success());
        if ok {
            return true;
        }
    }
    kill_pid(pid)
}

#[cfg(test)]
mod tests {
    use super::{
        Policy, QueueFile, RuntimeState, Task, held_reason, next_runnable, p0_lock_active,
        pick_launch_batch, runnable_tasks,
    };

    fn mk(id: &str, priority: &str, status: &str, deps: &[&str], lane: Option<&str>) -> Task {
        Task {
            id: id.into(),
            priority: priority.into(),
            status: status.into(),
            title: id.into(),
            design_ref: None,
            depends_on: deps.iter().map(|s| s.to_string()).collect(),
            worker: None,
            reviewer: None,
            deletes: None,
            proof: None,
            branch: None,
            lane: lane.map(String::from),
            commit: None,
            started_at: None,
            merged_at: None,
            tags: Vec::new(),
            notes: None,
            decision_prompt: None,
            decision_answer: None,
            merge_retries: 0,
            merge_feedback: None,
            attempts: 0,
            attempt_budget: None,
            review_backlog: Vec::new(),
        }
    }

    #[test]
    fn held_reason_explains_deps_p0_lock_lane_and_slots_full_accurately() {
        let q = QueueFile {
            policy: Policy {
                max_wip: 2,
                p0_starvation_lock: true,
                p0_backfill_disjoint: true,
                ..Policy::default()
            },
            tasks: vec![
                mk("msg-4", "P0", "in_progress", &[], Some("channel")),
                mk("msg-5", "P0", "queued", &["msg-4"], Some("channel")),
                mk("msg-6", "P0", "queued", &[], Some("channel")),
                mk("p1-ok", "P1", "queued", &[], None),
                mk("p2-locked", "P2", "queued", &[], None),
                mk("p1-parked", "P1", "parked", &[], None),
            ],
        };
        let rt = RuntimeState::default();
        assert_eq!(held_reason(&q, &rt, &q.tasks[1], None).as_deref(), Some("deps: msg-4"));
        assert_eq!(held_reason(&q, &rt, &q.tasks[2], None).as_deref(), Some("lane: channel (msg-4)"));
        // P1 backfill is runnable right now (1/2 slots used), NOT p0_lock!
        assert_eq!(held_reason(&q, &rt, &q.tasks[3], None), None);
        // Resource safety floor holds otherwise-runnable cards cleanly.
        assert_eq!(
            held_reason(&q, &rt, &q.tasks[3], Some("low RAM (3.1 GB free < 4 GB)")).as_deref(),
            Some("low RAM (3.1 GB free < 4 GB)")
        );
        // P2 IS locked by p0_lock!
        assert_eq!(held_reason(&q, &rt, &q.tasks[4], None).as_deref(), Some("p0_lock"));
        assert_eq!(held_reason(&q, &rt, &q.tasks[5], None).as_deref(), Some("parked"));
    }

    #[test]
    fn p0_starvation_lock_blocks_p1_when_backfill_off_and_allows_disjoint_p1_when_on() {
        let mut q = QueueFile {
            policy: Policy {
                p0_backfill_disjoint: false,
                ..Policy::default()
            },
            tasks: vec![
                mk("p0-a", "P0", "queued", &[], Some("channel")),
                mk("p0-b", "P0", "queued", &["p0-a"], Some("channel")),
                mk("p1-a", "P1", "queued", &[], None),
                mk("p2-a", "P2", "queued", &[], None),
            ],
        };
        let rt = RuntimeState::default();
        assert!(p0_lock_active(&q));
        let ids: Vec<&str> = runnable_tasks(&q, &rt).iter().map(|t| t.id.as_str()).collect();
        assert_eq!(ids, vec!["p0-a"]);

        // Strict lock (backfill=false): P1/P2 stay blocked while p0-a is in_progress.
        q.tasks[0].status = "in_progress".into();
        assert!(runnable_tasks(&q, &rt).is_empty());

        // Backfill=true: disjoint P1 backfills idle slots while P2 stays locked behind P0.
        q.policy.p0_backfill_disjoint = true;
        let ids: Vec<&str> = runnable_tasks(&q, &rt).iter().map(|t| t.id.as_str()).collect();
        assert_eq!(ids, vec!["p1-a"]);

        // Once all P0 done, P1 runs before P2.
        q.tasks[0].status = "done".into();
        q.tasks[1].status = "done".into();
        assert!(!p0_lock_active(&q));
        let ids: Vec<&str> = runnable_tasks(&q, &rt).iter().map(|t| t.id.as_str()).collect();
        assert_eq!(ids, vec!["p1-a", "p2-a"]);
    }

    #[test]
    fn lane_exclusion_prevents_concurrent_channel_collisions() {
        let q = QueueFile {
            policy: Policy::default(),
            tasks: vec![
                mk("c1", "P0", "queued", &[], Some("channel")),
                mk("c2", "P0", "queued", &[], Some("channel")),
                mk("stream", "P0", "queued", &[], None),
                mk("p1", "P1", "queued", &[], None),
            ],
        };
        let rt = RuntimeState::default();
        let batch: Vec<&str> = pick_launch_batch(&q, &rt, 3)
            .iter()
            .map(|t| t.id.as_str())
            .collect();
        assert_eq!(batch, vec!["c1", "stream", "p1"]);
    }

    #[test]
    fn paused_runtime_returns_no_runnable_tasks() {
        let q = QueueFile {
            policy: Policy::default(),
            tasks: vec![mk("p0-a", "P0", "queued", &[], None)],
        };
        let mut rt = RuntimeState::default();
        rt.paused = true;
        assert!(runnable_tasks(&q, &rt).is_empty());
        assert!(next_runnable(&q, &rt).is_none());
    }

    #[test]
    fn reap_dead_slots_requeues_orphaned_in_flight_tasks() {
        use super::{SlotState, Store};
        use std::fs;
        let dir = std::env::temp_dir().join(format!("wc-orch-reap-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let store = Store::open(Some(dir.clone()), Some(dir.join("pool"))).unwrap();
        let q = QueueFile {
            policy: Policy::default(),
            tasks: vec![
                mk("orphan-verifying", "P1", "verifying", &[], None),
                mk("orphan-running", "P0", "in_progress", &[], None),
                mk("already-done", "P0", "done", &[], None),
            ],
        };
        store.save_queue(&q).unwrap();
        let mut rt = RuntimeState::default();
        rt.slots.insert(
            "slot-1".into(),
            SlotState {
                slot: "slot-1".into(),
                task_id: Some("orphan-verifying".into()),
                branch: Some("orch/orphan-verifying".into()),
                phase: "VERIFY".into(),
                worker: Some("astra".into()),
                pid: Some(999_999),
                owner_pid: None,
                started_at: 100,
                last_activity: 100,
                turns: 5,
                tokens: 0,
                ci_round: 0,
                verify_done: None,
                verify_total: None,
                waiting_verify: false,
                last_line: "verify".into(),
            },
        );
        store.save_runtime(&mut rt).unwrap();

        store.reap_dead_slots().unwrap();

        let q2 = store.load_queue().unwrap();
        assert_eq!(q2.tasks[0].status, "queued");
        assert_eq!(q2.tasks[1].status, "queued");
        assert_eq!(q2.tasks[2].status, "done");
        let rt2 = store.load_runtime().unwrap();
        assert_eq!(rt2.slots["slot-1"].phase, "IDLE");
        assert!(rt2.slots["slot-1"].task_id.is_none());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn verify_permit_enforces_limit_and_releases_on_drop() {
        use super::{Store, free_ram_gb};
        use std::fs;
        let dir = std::env::temp_dir().join(format!("wc-orch-vperm-basic-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let store = Store::open(Some(dir.clone()), Some(dir.join("pool"))).unwrap();

        let p0 = store.try_acquire_verify_permit(2, 2).expect("permit 0");
        let p1 = store.try_acquire_verify_permit(2, 2).expect("permit 1");
        assert!(store.try_acquire_verify_permit(2, 2).is_none(), "limit 2 reached");
        drop(p0);
        let p2 = store.try_acquire_verify_permit(2, 2).expect("re-acquired after drop");
        assert!(store.try_acquire_verify_permit(2, 2).is_none(), "limit 2 reached again");
        drop(p1);
        drop(p2);
        if cfg!(windows) {
            assert!(free_ram_gb().unwrap_or(0.0) > 0.1);
        }
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn reap_dead_slots_preserves_live_owner_pid_slots_across_loop_restart() {
        use super::{SlotState, Store};
        use std::fs;
        let dir = std::env::temp_dir().join(format!("wc-orch-live-owner-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let store = Store::open(Some(dir.clone()), Some(dir.join("pool"))).unwrap();
        let q = QueueFile {
            policy: Policy::default(),
            tasks: vec![mk("live-task", "P0", "verifying", &[], None)],
        };
        store.save_queue(&q).unwrap();
        let mut rt = RuntimeState::default();
        rt.slots.insert(
            "slot-1".into(),
            SlotState {
                slot: "slot-1".into(),
                task_id: Some("live-task".into()),
                branch: Some("orch/live-task".into()),
                phase: "VERIFY".into(),
                worker: Some("astra".into()),
                pid: None,
                owner_pid: Some(std::process::id()),
                started_at: 100,
                last_activity: 100,
                turns: 12,
                tokens: 5000,
                ci_round: 0,
                verify_done: None,
                verify_total: None,
                waiting_verify: false,
                last_line: "Waiting for verify slot".into(),
            },
        );
        store.save_runtime(&mut rt).unwrap();

        store.reap_dead_slots().unwrap();

        let q2 = store.load_queue().unwrap();
        assert_eq!(q2.tasks[0].status, "verifying");
        let rt2 = store.load_runtime().unwrap();
        assert_eq!(rt2.slots["slot-1"].task_id.as_deref(), Some("live-task"));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn parse_verify_eligible_extracts_total_from_header() {
        use super::parse_verify_eligible;
        assert_eq!(
            parse_verify_eligible("7 changed paths (base 613bed7e), 152 discovered, 57 eligible, 0 excluded"),
            Some(57)
        );
        assert_eq!(
            parse_verify_eligible("requested: all, 153 discovered, 165 eligible, 0 excluded"),
            Some(165)
        );
        assert_eq!(parse_verify_eligible("ok   test_plants.py 1.4s"), None);
    }

    #[test]
    fn cycles_from_feed_tracks_multi_round_ping_pong() {
        use super::{FeedEvent, cycles_from_feed};
        let ev = |ts: u64, kind: &str, step: Option<&str>, dur: Option<u64>, msg: &str| FeedEvent {
            ts,
            kind: kind.into(),
            step: step.map(String::from),
            duration_s: dur,
            model_info: Default::default(),
            msg: msg.into(),
        };
        let feed = vec![
            ev(100, "phase", Some("impl"), None, "IMPLEMENT (astra)"),
            ev(140, "phase_end", Some("impl"), Some(40), "IMPLEMENT finished (40s)"),
            ev(140, "phase", Some("verify"), None, "VERIFY"),
            ev(150, "error", None, None, "FAIL test_offline_ui.py 4.9s wall"),
            ev(160, "phase_end", Some("verify"), Some(20), "VERIFY finished (20s)"),
            ev(160, "phase", Some("fix"), None, "FIX round 1/2 (astra)"),
            ev(185, "info", None, None, "Fixed test_offline_ui.py and committed abc."),
            ev(190, "phase_end", Some("fix"), Some(30), "FIX finished (30s)"),
            ev(190, "phase", Some("verify"), None, "VERIFY"),
            ev(205, "check", None, None, "VERIFY passed (lint + verify --changed + privacy)"),
            ev(205, "phase_end", Some("verify"), Some(15), "VERIFY finished (15s)"),
            ev(205, "phase", Some("review"), None, "REVIEW (opus diff-only)"),
            ev(220, "phase_end", Some("review"), Some(15), "REVIEW finished (15s)"),
            ev(220, "warn", Some("review_fix"), None, "Review requested must_fix:\n- missing test"),
            ev(245, "phase_end", Some("review_fix"), Some(25), "REVIEW-FIX finished (25s)"),
            ev(245, "phase", Some("verify"), None, "VERIFY"),
            ev(255, "phase_end", Some("verify"), Some(10), "VERIFY finished (10s)"),
            ev(255, "done", Some("ready"), None, "READY for merge-queue (orch/x @ abc)"),
            ev(260, "merge_step", Some("merge"), None, "Merge-queue testing batch [x] onto main"),
            ev(270, "phase_end", Some("merge"), Some(10), "Merge finished (10s)"),
            ev(270, "warn", Some("merge_retry"), None, "Merge-queue conflict/failure with main — auto-requeued"),
            ev(275, "info", Some("parked"), None, "Parked from board"),
            // Large runner-down / parked gap (5000s) must NOT inflate any work phase duration.
            ev(5275, "info", Some("requeued"), None, "Re-queued from board"),
            ev(5280, "phase", Some("impl"), None, "IMPLEMENT (astra)"),
            ev(5300, "phase_end", Some("impl"), Some(20), "IMPLEMENT finished (20s)"),
            ev(5300, "phase", Some("verify"), None, "VERIFY"),
            ev(5310, "phase_end", Some("verify"), Some(10), "VERIFY finished (10s)"),
            ev(5310, "phase", Some("review"), None, "REVIEW (opus diff-only)"),
            ev(5320, "check", None, None, "REVIEW approved"),
            ev(5320, "phase_end", Some("review"), Some(10), "REVIEW finished (10s)"),
            ev(5320, "done", Some("ready"), None, "READY for merge-queue (orch/x @ def)"),
            ev(5325, "merge_step", Some("merge"), None, "Merge-queue testing batch [x] onto main"),
            ev(5335, "phase_end", Some("merge"), Some(10), "Merge finished (10s)"),
            ev(5335, "done", Some("merged"), None, "MERGED onto main @ 999 (pushed)"),
        ];

        // Compact mode (/api/state): keeps steps with kind/ts/duration_s, omits detail.
        let compact = cycles_from_feed(&feed, false);
        assert_eq!(compact.steps.len(), compact.trail.len());
        assert!(compact.steps.iter().all(|s| s.detail.is_none()));
        assert_eq!(compact.steps[0].duration_s, Some(40));
        assert_eq!(compact.steps[10].kind, "parked");
        assert_eq!(compact.steps[10].duration_s, Some(5000));
        assert_eq!(compact.steps.last().unwrap().kind, "merged");
        assert_eq!(compact.steps.last().unwrap().duration_s, Some(0));

        // Detailed mode (/api/card/<id>): includes failure/summary details.
        let c = cycles_from_feed(&feed, true);
        assert_eq!(c.attempts, 2);
        assert_eq!(c.verifies, 4);
        assert_eq!(c.fixes, 1);
        assert_eq!(c.reviews, 2);
        assert_eq!(c.review_fixes, 1);
        assert_eq!(c.merges, 2);
        assert_eq!(
            c.trail,
            vec![
                "impl", "verify", "fix", "verify", "review", "review_fix", "verify", "ready",
                "merge", "merge_retry", "parked", "requeued", "impl", "verify", "review", "ready",
                "merge", "merged"
            ]
        );
        assert_eq!(c.steps.len(), c.trail.len());
        assert_eq!(c.steps[1].duration_s, Some(20));
        assert!(
            c.steps[1].detail.as_deref().unwrap().contains("test_offline_ui.py"),
            "verify step should list failing test: {:?}",
            c.steps[1].detail
        );
        assert!(
            c.steps[2].detail.as_deref().unwrap().contains("Fixed test_offline_ui.py"),
            "fix step should capture summary: {:?}",
            c.steps[2].detail
        );
        assert_eq!(c.steps[3].detail.as_deref(), Some("PASSED"));
        assert_eq!(c.steps[14].detail.as_deref(), Some("Approved"));

        // Merge-queue wait and verify carry distinct step kinds and exact durations.
        let mq = vec![
            ev(100, "merge_step", Some("merge"), None, "Merge-queue testing batch [t1]"),
            ev(103, "phase_end", Some("merge"), Some(3), "Merge prep finished (3s)"),
            ev(103, "wait", Some("merge_verify_wait"), None, "Waiting for verify slot (4/4 busy)"),
            ev(163, "phase_end", Some("merge_verify_wait"), Some(60), "Merge verify slot acquired (60s)"),
            ev(163, "merge_step", Some("merge_verify"), None, "Merge-queue running verify"),
            ev(403, "phase_end", Some("merge_verify"), Some(240), "Merge verify passed (240s)"),
            ev(406, "done", Some("merged"), None, "MERGED"),
        ];
        let mc = cycles_from_feed(&mq, true);
        assert_eq!(mc.trail, vec!["merge", "merge_verify_wait", "merge_verify", "merged"]);
        assert_eq!(mc.steps[0].duration_s, Some(3));
        assert_eq!(mc.steps[1].duration_s, Some(60));
        assert_eq!(mc.steps[2].duration_s, Some(240));
        assert_eq!(mc.steps[3].duration_s, Some(0));
    }

    #[test]
    fn verify_slot_budget_gives_p0_express_lane_and_makes_p1_yield_to_waiting_p0() {
        use super::{SlotState, Store};
        use std::fs;
        let dir = std::env::temp_dir().join(format!("wc-orch-vbudget-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let store = Store::open(Some(dir.clone()), Some(dir.join("pool"))).unwrap();
        let q = QueueFile {
            policy: Policy {
                max_verify: 2,
                ..Policy::default()
            },
            tasks: vec![
                mk("p0-a", "P0", "verifying", &[], None),
                mk("p1-a", "P1", "verifying", &[], None),
            ],
        };
        store.save_queue(&q).unwrap();

        // With open P0 and nobody waiting yet: P0 gets 2/2 permits; P1 capped to 1/2 (P0 express lane).
        assert_eq!(store.verify_slot_budget(1).unwrap(), Ok((2, 2)));
        assert_eq!(store.verify_slot_budget(2).unwrap(), Ok((1, 2)));

        // When P0 is actively waiting for a verify slot, P1 must yield completely.
        store
            .mutate_runtime(|rt| {
                rt.slots.insert(
                    "slot-1".into(),
                    SlotState {
                        slot: "slot-1".into(),
                        task_id: Some("p0-a".into()),
                        branch: Some("orch/p0-a".into()),
                        phase: "VERIFY".into(),
                        worker: Some("astra".into()),
                        pid: None,
                        owner_pid: Some(std::process::id()),
                        started_at: 100,
                        last_activity: 100,
                        turns: 1,
                        tokens: 0,
                        ci_round: 0,
                        verify_done: None,
                        verify_total: None,
                        waiting_verify: true,
                        last_line: "Waiting".into(),
                    },
                );
            })
            .unwrap();
        assert_eq!(store.verify_slot_budget(1).unwrap(), Ok((2, 2)));
        assert!(store.verify_slot_budget(2).unwrap().is_err());

        // Once all P0s are done, P1 gets full 2/2 verify concurrency.
        store.update_task("p0-a", |t| t.status = "done".into()).unwrap();
        store.mutate_runtime(|rt| rt.slots.clear()).unwrap();
        assert_eq!(store.verify_slot_budget(2).unwrap(), Ok((2, 2)));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn rebuild_lock_blocks_workers_until_released_or_cancelled() {
        use super::Store;
        use std::{
            fs,
            sync::{
                Arc,
                atomic::{AtomicBool, Ordering},
            },
        };
        let dir = std::env::temp_dir().join(format!("wc-orch-rebuild-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let store = Arc::new(Store::open(Some(dir.clone()), Some(dir.join("pool"))).unwrap());

        let guard = store.acquire_rebuild_lock().unwrap();
        let done = Arc::new(AtomicBool::new(false));
        let s2 = Arc::clone(&store);
        let d2 = Arc::clone(&done);
        let handle = std::thread::spawn(move || {
            s2.wait_for_rebuild("t-rebuild");
            d2.store(true, Ordering::SeqCst);
        });
        std::thread::sleep(std::time::Duration::from_millis(80));
        assert!(!done.load(Ordering::SeqCst), "worker must wait while rebuild lock is held");
        drop(guard);
        handle.join().unwrap();
        assert!(done.load(Ordering::SeqCst));

        // Cancel wakes waiter immediately even if lock stays held.
        let _guard2 = store.acquire_rebuild_lock().unwrap();
        store.request_cancel("t-cancel").unwrap();
        store.wait_for_rebuild("t-cancel");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn verify_permit_counts_total_busy_so_p1_cannot_steal_reserved_p0_lane() {
        use super::Store;
        use std::fs;
        let dir = std::env::temp_dir().join(format!("wc-orch-vperm-express-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let store = Store::open(Some(dir.clone()), Some(dir.join("pool"))).unwrap();

        // Fill all 4 permits, then release index 2 while index 3 (the P0 express lane) stays held.
        let _p0 = store.try_acquire_verify_permit(4, 4).unwrap();
        let _p1 = store.try_acquire_verify_permit(4, 4).unwrap();
        let p2 = store.try_acquire_verify_permit(4, 4).unwrap();
        let _p3 = store.try_acquire_verify_permit(4, 4).unwrap();
        drop(p2);

        // 3 of 4 are busy (0, 1, 3): a P1 capped at 3/4 MUST be refused even though index 2 is free.
        assert!(
            store.try_acquire_verify_permit(3, 4).is_none(),
            "P1 must not take the 4th total slot when P0 express lane (index 3) is held"
        );
        // A P0 with limit 4/4 CAN claim the free slot (index 2).
        let p_p0 = store.try_acquire_verify_permit(4, 4);
        assert!(p_p0.is_some());
        drop(p_p0);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn live_owner_with_exited_child_pid_is_still_alive() {
        let s = super::SlotState {
            slot: "slot-1".into(),
            task_id: Some("t1".into()),
            branch: Some("orch/t1".into()),
            phase: "VERIFY".into(),
            worker: Some("astra".into()),
            pid: Some(u32::MAX), // dead child PID (e.g. verify just exited)
            owner_pid: Some(std::process::id()), // live per-slot runner
            started_at: 100,
            last_activity: 100,
            turns: 1,
            tokens: 0,
            ci_round: 0,
            verify_done: None,
            verify_total: None,
            waiting_verify: false,
            last_line: "VERIFY finished".into(),
        };
        assert!(s.is_alive(), "live owner_pid must keep slot alive after child exits");
    }

    #[test]
    fn reap_dead_slots_blocks_task_once_attempt_budget_is_exhausted() {
        use super::Store;
        use std::fs;
        let dir = std::env::temp_dir().join(format!("wc-orch-crashcap-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let store = Store::open(Some(dir.clone()), Some(dir.join("pool"))).unwrap();
        let mut t = mk("crasher", "P0", "in_progress", &[], None);
        t.attempts = 4;
        store
            .save_queue(&QueueFile {
                policy: Policy {
                    max_attempts: 4,
                    ..Policy::default()
                },
                tasks: vec![t],
            })
            .unwrap();
        store.reap_dead_slots().unwrap();
        let after = &store.load_queue().unwrap().tasks[0];
        assert_eq!(after.status, "blocked_on_decision");
        assert!(after.decision_prompt.as_deref().unwrap().contains("4/4"));
        let _ = fs::remove_dir_all(&dir);
    }
}

fn feed_tail(mut events: Vec<FeedEvent>, tail: usize) -> Vec<FeedEvent> {
    if tail > 0 && events.len() > tail {
        return events.split_off(events.len() - tail);
    }
    events
}

fn clip_detail(s: &str, max: usize) -> String {
    let one_line = s.trim().replace('\r', "").replace('\n', " ");
    if one_line.chars().count() <= max {
        one_line
    } else {
        let p: String = one_line.chars().take(max.saturating_sub(3)).collect();
        format!("{p}...")
    }
}

fn is_point_step(step: &str) -> bool {
    step == "merged"
}

/// Keep model changes scoped to the open step, even in compact snapshots without prose.
pub fn cycles_from_feed(events: &[FeedEvent], include_detail: bool) -> TaskCycles {
    let mut c = TaskCycles::default();
    let mut verify_fails: Vec<String> = Vec::new();

    for ev in events {
        let k = ev.kind.as_str();
        let m = ev.msg.as_str();

        if k == "model" {
            if let Some(step) = c.steps.last_mut()
                && step.duration_s.is_none()
            {
                step.model_info = ev.model_info.clone();
            }
            continue;
        }

        if let Some(step) = ev.step.as_deref() {
            if k == "phase_end" {
                if let Some(last) = c.steps.last_mut()
                    && last.kind == step
                    && last.duration_s.is_none()
                {
                    last.duration_s = ev.duration_s.or_else(|| Some(ev.ts.saturating_sub(last.ts)));
                }
                continue;
            }
            // Close any previous still-open active step before opening the next structured step
            // (covers crashed runs that never emitted `phase_end`).
            if let Some(prev) = c.steps.last_mut()
                && prev.duration_s.is_none()
            {
                prev.duration_s = Some(ev.ts.saturating_sub(prev.ts));
            }

            // Avoid duplicate adjacent identical point/wait markers.
            if (is_point_step(step) || matches!(step, "verify_wait" | "merge_verify_wait"))
                && c.trail.last().map(String::as_str) == Some(step)
            {
                continue;
            }

            let mut detail_text = m.to_string();
            match step {
                "impl" => {
                    c.attempts += 1;
                    verify_fails.clear();
                }
                "verify" => {
                    c.verifies += 1;
                    verify_fails.clear();
                    detail_text = "Running checks".into();
                }
                "fix" => {
                    c.fixes += 1;
                    if !verify_fails.is_empty() {
                        detail_text = format!("{m} — fixing: {}", verify_fails.join(", "));
                    }
                    verify_fails.clear();
                }
                "review" => {
                    c.reviews += 1;
                }
                "review_fix" => {
                    c.review_fixes += 1;
                }
                "merge" => {
                    c.merges += 1;
                    verify_fails.clear();
                }
                _ => {}
            }

            c.trail.push(step.into());
            c.steps.push(CycleStep {
                kind: step.into(),
                ts: ev.ts,
                duration_s: if is_point_step(step) { Some(0) } else { None },
                detail: include_detail.then(|| clip_detail(&detail_text, 220)),
                model_info: ModelInfo::default(),
            });
            continue;
        }

        if include_detail
            && let Some(last) = c.steps.last_mut()
        {
            if k == "error" && m.starts_with("FAIL ") {
                let suite = m
                    .trim_start_matches("FAIL ")
                    .split_whitespace()
                    .next()
                    .unwrap_or(m)
                    .to_string();
                if !verify_fails.contains(&suite) && verify_fails.len() < 6 {
                    verify_fails.push(suite);
                }
                if matches!(last.kind.as_str(), "verify" | "merge" | "merge_verify") {
                    last.detail = Some(clip_detail(&format!("FAILED: {}", verify_fails.join(", ")), 220));
                }
            } else if k == "warn"
                && m.starts_with("VERIFY failed")
                && last.kind == "verify"
                && verify_fails.is_empty()
            {
                last.detail = Some(clip_detail(m, 220));
            } else if k == "check" && m.starts_with("VERIFY passed") && last.kind == "verify" {
                last.detail = Some("PASSED".into());
            } else if k == "check" && m == "REVIEW approved" && last.kind == "review" {
                last.detail = Some("Approved".into());
            } else if k == "info"
                && matches!(last.kind.as_str(), "impl" | "fix" | "review_fix")
                && !m.starts_with("Review backlog")
                && !m.starts_with("Synced branch")
            {
                last.detail = Some(clip_detail(m, 220));
            }
        }
    }
    c
}

/// Extract `<N>` from `wc-dev verify`'s header line (`..., <N> eligible, ...`).
pub fn parse_verify_eligible(line: &str) -> Option<u32> {
    let idx = line.find(" eligible")?;
    let head = line[..idx].trim_end();
    let token = head.rsplit(|c: char| !c.is_ascii_digit()).next()?;
    if token.is_empty() {
        None
    } else {
        token.parse().ok()
    }
}
