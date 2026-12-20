//! What a human defines: cards and policy (`queue.toml`).
//! The engine never writes a card's progress here; progress lives only in the card's journal.
use anyhow::{Result, bail};
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;

mod card_id;
pub use card_id::CardId;

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct QueueFile {
    pub policy: Policy,
    pub tasks: Vec<Task>,
}

/// Gates a revision must pass before effects run, ordered by fixed cost (`Checks < Review < Player`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Gate {
    Checks,
    Review,
    Player,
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
    /// The main checkout, which has `base_branch` and where merge/after-merge/apply effects run.
    pub repo: String,
    /// Where the reusable worktree slots live.
    pub pool: String,
    /// Builds a worktree's own tools before its agents and checks run, so a branch is always
    /// judged by the tools it carries.
    pub prepare: Vec<String>,
    /// Inside a worktree, where `prepare` puts the tools; first on the PATH of agents and checks.
    pub tool_dir: String,
    /// Ordered gates on the synchronized tree, with resolved {base} and {head} commits.
    pub checks: Vec<Vec<String>>,
    /// Commands run in order in the main checkout before Apply.
    #[serde(deserialize_with = "after_merge_commands")]
    pub after_merge: Vec<AfterMerge>,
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
            checks: vec![
                vec!["wc-dev".into(), "lint".into()],
                ["wc-dev", "verify", "--changed", "--base", "{base}", "--head", "{head}"].map(String::from).to_vec(),
            ],
            after_merge: vec![],
            new_cards: Roles::default(),
        }
    }
}

/// A command array runs on every landing. A conditional command needs at least one Git pathspec.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(untagged, deny_unknown_fields)]
pub enum AfterMerge {
    Always(Vec<String>),
    WhenChanged { run: Vec<String>, when_changed: Vec<String> },
}

fn after_merge_commands<'de, D: serde::Deserializer<'de>>(input: D) -> Result<Vec<AfterMerge>, D::Error> {
    let commands = Vec::<AfterMerge>::deserialize(input)?;
    for (index, command) in commands.iter().enumerate() {
        if let AfterMerge::WhenChanged { when_changed, .. } = command && when_changed.is_empty() {
            return Err(serde::de::Error::custom(format!("after_merge[{index}].when_changed needs at least one Git pathspec")));
        }
    }
    Ok(commands)
}

/// Record the conditions satisfied by the landing so a retry can use repaired commands.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Setup {
    #[serde(default, rename = "after_merge", skip_serializing_if = "std::ops::Not::not")]
    pub(crate) always: bool,
    #[serde(default, skip_serializing_if = "BTreeSet::is_empty")]
    pub(crate) matched: BTreeSet<Vec<String>>,
}

impl Setup {
    pub(crate) fn select(policy: &Policy, changed: impl Fn(&[String]) -> Result<bool>) -> Result<Self> {
        let mut setup = Self::default();
        for entry in &policy.after_merge {
            match entry {
                AfterMerge::Always(_) => setup.always = true,
                AfterMerge::WhenChanged { when_changed, .. } => {
                    if changed(when_changed)? {
                        setup.matched.insert(when_changed.clone());
                    }
                }
            }
        }
        Ok(setup)
    }

    pub fn is_empty(&self) -> bool {
        !self.always && self.matched.is_empty()
    }

    pub(crate) fn commands<'a>(&'a self, policy: &'a Policy) -> impl Iterator<Item = &'a Vec<String>> {
        policy.after_merge.iter().filter_map(|entry| match entry {
            AfterMerge::Always(run) if self.always => Some(run),
            AfterMerge::WhenChanged { run, when_changed } if self.matched.contains(when_changed) => Some(run),
            _ => None,
        })
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Task {
    pub id: CardId,
    pub title: String,
    #[serde(default = "default_priority")]
    pub priority: String,
    /// Wait for the player's OK before running effects or finishing.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub player: bool,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub depends_on: Vec<CardId>,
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

/// Who works a card and who reviews it: each an agent (an engine of `agent_catalog`), its model
/// and its effort.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Roles {
    /// `codex`, `claude` or `agy` (Antigravity); `DEFAULT_WORKER` when unset.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub worker: Option<String>,
    /// The worker's model, one its catalog offers or another the CLI takes; the catalog's default
    /// (`Catalog::resolve`: Neon for agy, the CLI's own for the others) when unset.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model: Option<String>,
    /// The worker's effort, one its catalog takes; the catalog's default when unset.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub effort: Option<String>,
    /// The agent that reviews the branch after it passes its checks; no review when unset.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub reviewer: Option<String>,
    /// The reviewer's model; the catalog's default (as `model`) when unset.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub review_model: Option<String>,
    /// The reviewer's effort; the catalog's default when unset.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub review_effort: Option<String>,
}

impl Roles {
    /// Sets every field `change` names, an empty one to unset. A card without a reviewer has no
    /// review model or effort (removing the reviewer clears them). A change naming an unknown
    /// agent, an effort its model does not take, or a review model or effort without a reviewer
    /// changes nothing.
    pub fn apply(&mut self, change: &Roles) -> Result<()> {
        let set = |s: &String| Some(s.trim()).filter(|s| !s.is_empty()).map(String::from);
        let mut next = self.clone();
        for (field, new) in [
            (&mut next.worker, &change.worker),
            (&mut next.model, &change.model),
            (&mut next.effort, &change.effort),
            (&mut next.reviewer, &change.reviewer),
            (&mut next.review_model, &change.review_model),
            (&mut next.review_effort, &change.review_effort),
        ] {
            if let Some(v) = new {
                *field = set(v);
            }
        }
        if next.reviewer.is_none() {
            if [&change.review_model, &change.review_effort].into_iter().flatten().any(|v| set(v).is_some()) {
                bail!("a review model or effort needs a reviewer");
            }
            (next.review_model, next.review_effort) = (None, None);
        }
        let worker = next.worker.as_deref().unwrap_or(DEFAULT_WORKER);
        for (agent, model, effort) in [
            (Some(worker), &next.model, &next.effort),
            (next.reviewer.as_deref(), &next.review_model, &next.review_effort),
        ] {
            let Some(agent) = agent else { continue };
            let Some(catalog) = agent_catalog::find(agent) else {
                bail!("{agent:?} is not an agent; agents are {:?}", agents());
            };
            catalog.check(model.as_deref(), effort.as_deref()).map_err(anyhow::Error::msg)?;
        }
        *self = next;
        Ok(())
    }
}

pub(crate) fn ps1(script: &str) -> Vec<String> {
    ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script].map(String::from).to_vec()
}

fn default_priority() -> String {
    "P1".into()
}

impl Task {
    pub fn new(id: CardId, title: impl Into<String>) -> Self {
        Self {
            id, title: title.into(), priority: default_priority(), player: false,
            depends_on: Vec::new(), roles: Roles::default(), branch: None, lane: None,
            design_ref: None, deletes: None, proof: None, notes: None,
        }
    }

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
    fn queue_rejects_empty_after_merge_filters() {
        let parse = |paths: &str| toml::from_str::<QueueFile>(&format!(
            r#"policy.after_merge = [["prepare"], {{ run = ["publish"], when_changed = {paths} }}]"#
        ));
        let error = parse("[]").unwrap_err();
        assert!(error.message().contains("after_merge[1].when_changed"), "{error}");
        assert_eq!(parse(r#"["assets/"]"#).unwrap().policy.after_merge.len(), 2);
    }

    #[test]
    fn roles_keep_only_efforts_their_models_take_and_review_choices_need_a_reviewer() {
        let change = |f: &dyn Fn(&mut Roles)| {
            let mut r = Roles::default();
            f(&mut r);
            r
        };
        let s = |v: &str| Some(v.to_string());
        let mut roles = Roles::default();
        roles.apply(&change(&|r| (r.worker, r.effort, r.reviewer, r.review_effort) = (s("agy"), s("low"), s("claude"), s("high")))).unwrap();
        assert_eq!((roles.effort.as_deref(), roles.review_effort.as_deref()), (Some("low"), Some("high")));
        let before = roles.clone();
        for bad in [
            change(&|r| r.effort = s("medium")),
            change(&|r| r.model = s("custom-think")),
            change(&|r| r.review_effort = s("max")),
            change(&|r| (r.reviewer, r.review_effort) = (s(""), s("high"))),
        ] {
            assert!(roles.apply(&bad).is_err(), "{bad:?}");
            assert_eq!(roles, before);
        }
        roles.apply(&change(&|r| (r.model, r.effort) = (s("custom-think"), s("")))).unwrap();
        roles.apply(&change(&|r| r.reviewer = s(""))).unwrap();
        assert_eq!((roles.reviewer.as_deref(), roles.review_model.as_deref(), roles.review_effort.as_deref()), (None, None, None));
        assert!(roles.apply(&change(&|r| r.review_effort = s("high"))).is_err());
    }

    #[test]
    fn task_rank_follows_priorities_order_and_sorts_unknown_last() {
        let mut t = Task::new("a".parse().unwrap(), "A");
        for (i, &p) in PRIORITIES.iter().enumerate() {
            t.priority = p.into();
            assert_eq!(t.rank(), i as u8, "{p}");
        }
        t.priority = "P9".into();
        assert_eq!(t.rank(), PRIORITIES.len() as u8);
    }

    #[test]
    fn queue_file_defaults_priority_and_player_flag() {
        let q: QueueFile = toml::from_str(
            "[[tasks]]\nid = 'a'\ntitle = 'A'\n[[tasks]]\nid = 'b'\ntitle = 'B'\nplayer = true\n",
        )
        .unwrap();
        assert_eq!(q.tasks[0].priority, "P1");
        assert!(!q.tasks[0].player);
        assert!(q.tasks[1].player);
    }
}
