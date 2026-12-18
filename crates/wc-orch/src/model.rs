//! What a human defines: cards, policy and binding decisions (`queue.toml`, `decisions.toml`).
//! The engine never writes a card's progress here; progress lives only in the card's journal.
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct QueueFile {
    #[serde(default)]
    pub policy: Policy,
    #[serde(default)]
    pub tasks: Vec<Task>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct Policy {
    /// Worktree slots, so also the most cards in their work loop at once.
    pub max_wip: usize,
    pub base_branch: String,
    /// Agent runs a card may spend per human grant; every agent run and every lost job costs one.
    pub tries: u32,
    /// Most cards merged and checked together.
    pub max_batch: usize,
    /// D007: while a P0 card is in flight or runnable, no other card claims a slot.
    pub p0_lock: bool,
    /// While the P0 lock holds, a P1 card whose lane no P0 card uses may still claim a slot.
    pub p0_backfill_disjoint: bool,
    pub push: bool,
    /// The main checkout, which has `base_branch` and which a landing fast-forwards.
    pub repo: String,
    /// Where the reusable worktree slots live.
    pub pool: String,
    /// Builds a worktree's own tools before its agents and checks run, so a branch is always
    /// judged by the tools it carries.
    pub prepare: Vec<String>,
    /// Inside a worktree, where `prepare` puts the tools; first on the PATH of agents and checks.
    pub tool_dir: String,
    /// Commands a branch must pass, in order.
    pub checks: Vec<Vec<String>>,
    /// Run in the main checkout after each landing, without waiting.
    pub after_land: Vec<Vec<String>>,
    /// Seconds an agent run may take before it is stopped and counted as failed.
    pub agent_timeout_s: u64,
}

impl Default for Policy {
    fn default() -> Self {
        Self {
            max_wip: 4,
            base_branch: "probe-windows-findings".into(),
            tries: 6,
            max_batch: 4,
            p0_lock: true,
            p0_backfill_disjoint: false,
            push: true,
            repo: r"S:\github\wow-companion".into(),
            pool: r"S:\wc-pool".into(),
            prepare: ps1("crates/wc-dev/bootstrap.ps1"),
            tool_dir: "crates/wc-dev/target/release".into(),
            after_land: vec![
                ps1("crates/wc-dev/bootstrap.ps1"),
                vec!["wc-dev".into(), "coverage".into(), "record".into()],
            ],
            checks: vec![
                vec!["wc-dev".into(), "lint".into()],
                vec!["wc-dev".into(), "verify".into(), "--changed".into()],
                vec![
                    "wc-dev".into(),
                    "cargo".into(),
                    "test".into(),
                    "--bin".into(),
                    "wow-companion".into(),
                    "data::tests".into(),
                ],
            ],
            agent_timeout_s: 2700,
        }
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct Task {
    pub id: String,
    pub title: String,
    #[serde(default = "default_priority")]
    pub priority: String,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub depends_on: Vec<String>,
    /// `astra` (Codex, the default), `claude` or `agy` (Antigravity).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub worker: Option<String>,
    /// The worker's model, e.g. `gemini-4-neon-high` for agy; the CLI's own default when unset.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model: Option<String>,
    /// Claude model that reviews the branch after it passes its checks; no review when unset.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub reviewer: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub branch: Option<String>,
    /// Cards sharing a lane never hold slots at the same time.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub lane: Option<String>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub tags: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub design_ref: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub deletes: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub proof: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub notes: Option<String>,
}

fn ps1(script: &str) -> Vec<String> {
    ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script].map(String::from).to_vec()
}

fn default_priority() -> String {
    "P1".into()
}

impl Task {
    pub fn rank(&self) -> u8 {
        match self.priority.as_str() {
            "P0-PRE" => 0,
            "P0" => 1,
            "P1" => 2,
            "P2" => 3,
            _ => 4,
        }
    }

    pub fn is_p0(&self) -> bool {
        self.rank() <= 1
    }

    pub fn branch_name(&self) -> String {
        self.branch.clone().unwrap_or_else(|| format!("orch/{}", self.id))
    }

    pub fn worker(&self) -> &str {
        self.worker.as_deref().unwrap_or("astra")
    }
}

pub const PRIORITIES: [&str; 4] = ["P0-PRE", "P0", "P1", "P2"];

/// The workers a card may name.
pub const WORKERS: [&str; 3] = ["astra", "claude", "agy"];

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct DecisionsFile {
    #[serde(default)]
    pub decision: Vec<Decision>,
}

/// A rule the player stated, binding on every card whose tags it shares.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Decision {
    pub id: String,
    pub date: String,
    #[serde(default)]
    pub tags: Vec<String>,
    pub quote: String,
    pub rule: String,
}

impl DecisionsFile {
    /// Decisions whose tags meet the card's tags. A decision with no tags binds every card.
    pub fn for_task<'a>(&'a self, task: &Task) -> Vec<&'a Decision> {
        self.decision
            .iter()
            .filter(|d| {
                d.tags.is_empty()
                    || d.tags.iter().any(|t| task.tags.iter().any(|w| w.eq_ignore_ascii_case(t)))
            })
            .collect()
    }
}
