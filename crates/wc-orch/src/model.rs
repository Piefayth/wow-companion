//! What a human defines: cards and policy (`queue.toml`).
//! The engine never writes a card's progress here; progress lives only in the card's journal.
use anyhow::{Result, bail};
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
    /// Days an archived card stays before the runner deletes it and its branch (0 disables).
    pub archive_days: u32,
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
    /// Commands a branch must pass, in order. `{base}` is replaced by the base branch and `{head}`
    /// by the commit under judgment, so a check judges that change and nothing else. A failing
    /// card is checked again on base with the same `{head}`, which tells its fault from base's.
    pub checks: Vec<Vec<String>>,
    /// Run in the main checkout after each landing (by the merge job, once it has recorded the
    /// landing), with the checkout's tools first on PATH, one landing at a time.
    pub after_land: Vec<Vec<String>>,
    /// Who works and reviews a card the player adds (`enqueue`).
    pub new_cards: Roles,
}

impl Default for Policy {
    fn default() -> Self {
        Self {
            max_wip: 4,
            base_branch: "probe-windows-findings".into(),
            tries: 6,
            max_batch: 4,
            archive_days: 14,
            push: true,
            repo: r"S:\github\wow-companion".into(),
            pool: r"S:\wc-pool".into(),
            prepare: ps1("crates/wc-dev/bootstrap.ps1"),
            tool_dir: "crates/wc-dev/target/bin".into(),
            after_land: vec![
                ps1("crates/wc-dev/bootstrap.ps1"),
                vec!["wc-dev".into(), "coverage".into(), "record".into()],
            ],
            checks: vec![
                vec!["wc-dev".into(), "lint".into()],
                ["wc-dev", "verify", "--changed", "--base", "{base}", "--head", "{head}"].map(String::from).to_vec(),
                vec![
                    "wc-dev".into(),
                    "cargo".into(),
                    "test".into(),
                    "--bin".into(),
                    "wow-companion".into(),
                    "data::tests".into(),
                ],
            ],
            new_cards: Roles::default(),
        }
    }
}

/// Where a card delivers its result: merged onto `base_branch` or handed to the player in
/// `$WC_ORCH_OUTPUTS`.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize, clap::ValueEnum)]
#[serde(rename_all = "snake_case")]
pub enum Deliver {
    #[default]
    Base,
    Player,
}

impl Deliver {
    pub fn is_base(&self) -> bool {
        *self == Self::Base
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct Task {
    pub id: String,
    pub title: String,
    #[serde(default = "default_priority")]
    pub priority: String,
    #[serde(default, skip_serializing_if = "Deliver::is_base")]
    pub deliver: Deliver,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub depends_on: Vec<String>,
    #[serde(flatten)]
    pub roles: Roles,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub branch: Option<String>,
    /// Cards sharing a lane never hold slots at the same time.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub lane: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub design_ref: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub deletes: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub proof: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub notes: Option<String>,
}

/// Who works a card and who reviews it: each an agent (an engine of `agent_catalog`) and its model.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Roles {
    /// `codex`, `claude` or `agy` (Antigravity); `DEFAULT_WORKER` when unset.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub worker: Option<String>,
    /// The worker's model, one its catalog offers or another the CLI takes; the CLI's own default
    /// when unset.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model: Option<String>,
    /// The agent that reviews the branch after it passes its checks; no review when unset.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub reviewer: Option<String>,
    /// The reviewer's model; the CLI's own default when unset.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub review_model: Option<String>,
}

impl Roles {
    /// Sets every field `change` names, an empty one to unset; a change naming an unknown agent
    /// changes nothing.
    pub fn apply(&mut self, change: &Roles) -> Result<()> {
        let set = |s: &String| Some(s.trim()).filter(|s| !s.is_empty()).map(String::from);
        for agent in [&change.worker, &change.reviewer].into_iter().flatten().filter_map(set) {
            if agent_catalog::find(&agent).is_none() {
                bail!("{agent:?} is not an agent; agents are {:?}", agents());
            }
        }
        for (field, new) in [
            (&mut self.worker, &change.worker),
            (&mut self.model, &change.model),
            (&mut self.reviewer, &change.reviewer),
            (&mut self.review_model, &change.review_model),
        ] {
            if let Some(v) = new {
                *field = set(v);
            }
        }
        Ok(())
    }
}

fn ps1(script: &str) -> Vec<String> {
    ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script].map(String::from).to_vec()
}

fn default_priority() -> String {
    "P1".into()
}

impl Task {
    pub fn rank(&self) -> u8 {
        PRIORITIES.iter().position(|&p| p == self.priority).unwrap_or(PRIORITIES.len()) as u8
    }

    pub fn branch_name(&self) -> String {
        self.branch.clone().unwrap_or_else(|| format!("orch/{}", self.id))
    }

    pub fn worker(&self) -> &str {
        self.roles.worker.as_deref().unwrap_or(DEFAULT_WORKER)
    }
}

pub const PRIORITIES: &[&str] = &["P0-PRE", "P0", "P1", "P2", "P3", "P4"];

/// The agent working a card that names none.
pub const DEFAULT_WORKER: &str = "codex";

/// The agents a card's roles may name: the engines of `agent_catalog`.
pub fn agents() -> Vec<&'static str> {
    agent_catalog::catalogs().map(|c| c.cli).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn task_rank_follows_priorities_order_and_sorts_unknown_last() {
        for (i, &p) in PRIORITIES.iter().enumerate() {
            let t = Task { priority: p.into(), ..Default::default() };
            assert_eq!(t.rank(), i as u8, "{p}");
        }
        let unknown = Task { priority: "P9".into(), ..Default::default() };
        assert_eq!(unknown.rank(), PRIORITIES.len() as u8);
    }
}
