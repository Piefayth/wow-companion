//! What a human defines: cards and policy (`queue.toml`).
//! The engine never writes a card's progress here; progress lives only in the card's journal.
use anyhow::{Result, bail};
use serde::{Deserialize, Deserializer, Serialize, Serializer, de::Error as _};
use std::collections::{BTreeMap, BTreeSet};

#[derive(Debug, Clone, Default, Serialize)]
pub struct QueueFile {
    pub policy: Policy,
    pub tasks: Vec<Task>,
}

/// What the player wants back from a card.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize, clap::ValueEnum)]
#[serde(rename_all = "snake_case")]
pub enum Deliverable {
    /// A code change committed on a branch, checked, reviewed and merged onto base.
    Change,
    /// Files for the player to view on the board (`$WC_ORCH_OUTPUTS`).
    Outputs,
    /// An executable `apply.ps1` plan + plain-language description, run by the engine after player OK.
    Action,
}

/// Gates a revision must pass before effects run, ordered by fixed cost (`Checks < Review < Player`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Gate {
    Checks,
    Review,
    Player,
}

impl Gate {
    pub fn is_machine(self) -> bool {
        matches!(self, Self::Checks | Self::Review)
    }
}

/// A validated, non-empty set of deliverables plus whether the card waits for the player's OK.
/// Invariants (enforced on every construction and deserialization):
/// - `items` is non-empty;
/// - `Deliverable::Action` always requires `player == true`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Deliverables {
    items: BTreeSet<Deliverable>,
    player: bool,
}

impl Default for Deliverables {
    fn default() -> Self {
        Self { items: BTreeSet::from([Deliverable::Change]), player: false }
    }
}

impl Deliverables {
    pub fn new(items: impl IntoIterator<Item = Deliverable>, player: bool) -> Result<Self> {
        let items: BTreeSet<Deliverable> = items.into_iter().collect();
        Self::validate(items, player)
    }

    pub fn from_unique(items: &[Deliverable], player: bool) -> Result<Self> {
        let mut set = BTreeSet::new();
        for &item in items {
            if !set.insert(item) {
                bail!("duplicate deliverable {item:?}");
            }
        }
        Self::validate(set, player)
    }

    /// Single resolver for optional deliverables / player inputs against a policy default.
    pub fn resolve(items: Option<&[Deliverable]>, player: Option<bool>, default: &Self) -> Result<Self> {
        if items.is_none() && player.is_none() {
            return Ok(default.clone());
        }
        let player = player.unwrap_or(default.player);
        match items {
            Some(list) => Self::from_unique(list, player),
            None => Self::validate(default.items.clone(), player),
        }
    }

    fn validate(items: BTreeSet<Deliverable>, player: bool) -> Result<Self> {
        if items.is_empty() {
            bail!("deliverables cannot be empty; choose at least one of change, outputs, action");
        }
        if items.contains(&Deliverable::Action) && !player {
            bail!("action deliverable always requires player approval (player = true)");
        }
        Ok(Self { items, player })
    }

    pub fn items(&self) -> &BTreeSet<Deliverable> {
        &self.items
    }

    pub fn has(&self, d: Deliverable) -> bool {
        self.items.contains(&d)
    }

    pub fn player(&self) -> bool {
        self.player
    }
}

#[derive(Serialize, Deserialize)]
struct DeliverablesWire {
    deliverables: Vec<Deliverable>,
    #[serde(default)]
    player: bool,
}

impl Serialize for Deliverables {
    fn serialize<S: Serializer>(&self, serializer: S) -> std::result::Result<S::Ok, S::Error> {
        DeliverablesWire { deliverables: self.items.iter().copied().collect(), player: self.player }.serialize(serializer)
    }
}

impl<'de> Deserialize<'de> for Deliverables {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> std::result::Result<Self, D::Error> {
        let wire = DeliverablesWire::deserialize(deserializer)?;
        Self::from_unique(&wire.deliverables, wire.player).map_err(D::Error::custom)
    }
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
    /// Commands a branch must pass, in order. `{base}` is replaced by the base branch and `{head}`
    /// by the commit under judgment, so a check judges that change and nothing else. A failing
    /// card is checked again on base with the same `{head}`, which tells its fault from base's.
    pub checks: Vec<Vec<String>>,
    /// Single source of truth for the deliverables of cards that do not name them (`{change}`, no player OK).
    pub default_deliverables: Deliverables,
    /// Machine gates each deliverable requires, applied in fixed cost order (`checks` before
    /// `review`). The player gate is appended when the card's `player` flag is set.
    pub gates: BTreeMap<Deliverable, Vec<Gate>>,
    /// Commands run in the main checkout as the after-merge effect after every merge (before any
    /// `action` apply runs).
    pub after_merge: Vec<Vec<String>>,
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
                vec![
                    "wc-dev".into(),
                    "cargo".into(),
                    "test".into(),
                    "--bin".into(),
                    "wow-companion".into(),
                    "data::tests".into(),
                ],
            ],
            default_deliverables: Deliverables::default(),
            gates: BTreeMap::from([
                (Deliverable::Change, vec![Gate::Checks, Gate::Review]),
                (Deliverable::Outputs, vec![]),
                (Deliverable::Action, vec![]),
            ]),
            after_merge: vec![
                ps1("crates/wc-dev/bootstrap.ps1"),
                vec!["wc-dev".into(), "coverage".into(), "record".into()],
            ],
            new_cards: Roles::default(),
        }
    }
}

impl Policy {
    /// Gates required for a card's deliverables (in fixed cost order): the policy's machine gates
    /// for each deliverable (omitting `Review` when no reviewer is assigned), followed by
    /// `Gate::Player` when `deliverables.player()` is set.
    pub fn gates_for(&self, deliverables: &Deliverables, has_reviewer: bool) -> BTreeSet<Gate> {
        let mut out = BTreeSet::new();
        for d in deliverables.items() {
            if let Some(gs) = self.gates.get(d) {
                for &g in gs {
                    if g == Gate::Review && !has_reviewer {
                        continue;
                    }
                    if g.is_machine() {
                        out.insert(g);
                    }
                }
            }
        }
        if deliverables.player() {
            out.insert(Gate::Player);
        }
        out
    }
}

#[derive(Debug, Clone, Default, Serialize)]
pub struct Task {
    pub id: String,
    pub title: String,
    pub priority: String,
    #[serde(flatten)]
    pub deliverables: Deliverables,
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

#[derive(Deserialize)]
struct RawTask {
    id: String,
    title: String,
    #[serde(default = "default_priority")]
    priority: String,
    #[serde(default)]
    deliverables: Option<Vec<Deliverable>>,
    #[serde(default)]
    player: Option<bool>,
    #[serde(default)]
    depends_on: Vec<String>,
    #[serde(flatten)]
    roles: Roles,
    #[serde(default)]
    branch: Option<String>,
    #[serde(default)]
    lane: Option<String>,
    #[serde(default)]
    design_ref: Option<String>,
    #[serde(default)]
    deletes: Option<String>,
    #[serde(default)]
    proof: Option<String>,
    #[serde(default)]
    notes: Option<String>,
}

impl RawTask {
    fn into_task(self, default: &Deliverables) -> Result<Task> {
        let deliverables = Deliverables::resolve(self.deliverables.as_deref(), self.player, default)?;
        Ok(Task {
            id: self.id,
            title: self.title,
            priority: self.priority,
            deliverables,
            depends_on: self.depends_on,
            roles: self.roles,
            branch: self.branch,
            lane: self.lane,
            design_ref: self.design_ref,
            deletes: self.deletes,
            proof: self.proof,
            notes: self.notes,
        })
    }
}

#[derive(Deserialize)]
struct RawQueueFile {
    #[serde(default)]
    policy: Policy,
    #[serde(default)]
    tasks: Vec<RawTask>,
}

impl<'de> Deserialize<'de> for QueueFile {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> std::result::Result<Self, D::Error> {
        let raw = RawQueueFile::deserialize(deserializer)?;
        let tasks = raw
            .tasks
            .into_iter()
            .map(|t| t.into_task(&raw.policy.default_deliverables).map_err(D::Error::custom))
            .collect::<std::result::Result<Vec<_>, _>>()?;
        Ok(Self { policy: raw.policy, tasks })
    }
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

    #[test]
    fn deliverables_reject_empty_duplicates_and_unapproved_action_and_inherit_policy_default() {
        assert!(Deliverables::new([], false).is_err());
        assert!(Deliverables::new([], true).is_err());
        assert!(Deliverables::new([Deliverable::Action], false).is_err());
        assert!(Deliverables::new([Deliverable::Change, Deliverable::Action], false).is_err());
        assert!(Deliverables::new([Deliverable::Outputs, Deliverable::Action], false).is_err());
        assert!(Deliverables::from_unique(&[Deliverable::Change, Deliverable::Change], false).is_err());

        let act = Deliverables::new([Deliverable::Action], true).unwrap();
        assert!(act.has(Deliverable::Action) && act.player());

        // QueueFile deserialization enforces invariants and resolves omitted fields from policy.default_deliverables.
        assert!(toml::from_str::<QueueFile>("[[tasks]]\nid = 'a'\ntitle = 'A'\ndeliverables = []\n").is_err());
        assert!(toml::from_str::<QueueFile>("[[tasks]]\nid = 'a'\ntitle = 'A'\ndeliverables = ['action']\n").is_err());
        assert!(toml::from_str::<QueueFile>("[[tasks]]\nid = 'a'\ntitle = 'A'\ndeliverables = ['action']\nplayer = false\n").is_err());
        assert!(toml::from_str::<QueueFile>("[[tasks]]\nid = 'a'\ntitle = 'A'\ndeliverables = ['change', 'change']\n").is_err());

        let default_q: QueueFile = toml::from_str("[[tasks]]\nid = 'a'\ntitle = 'A'\n").unwrap();
        assert_eq!(default_q.tasks[0].deliverables, Deliverables::default());

        let custom_q: QueueFile = toml::from_str(
            "[policy.default_deliverables]\ndeliverables = ['change', 'outputs']\nplayer = true\n[[tasks]]\nid = 'a'\ntitle = 'A'\n",
        )
        .unwrap();
        assert_eq!(
            custom_q.tasks[0].deliverables,
            Deliverables::new([Deliverable::Change, Deliverable::Outputs], true).unwrap(),
            "tasks omitting deliverables inherit policy.default_deliverables"
        );
    }

    #[test]
    fn policy_maps_deliverables_to_gates_in_cost_order() {
        let p = Policy::default();
        let chg = Deliverables::new([Deliverable::Change], false).unwrap();
        assert_eq!(p.gates_for(&chg, true).into_iter().collect::<Vec<_>>(), vec![Gate::Checks, Gate::Review]);
        assert_eq!(p.gates_for(&chg, false).into_iter().collect::<Vec<_>>(), vec![Gate::Checks]);

        let out = Deliverables::new([Deliverable::Outputs], false).unwrap();
        assert!(p.gates_for(&out, true).is_empty());

        let out_ok = Deliverables::new([Deliverable::Outputs], true).unwrap();
        assert_eq!(p.gates_for(&out_ok, true).into_iter().collect::<Vec<_>>(), vec![Gate::Player]);

        let all = Deliverables::new([Deliverable::Change, Deliverable::Outputs, Deliverable::Action], true).unwrap();
        assert_eq!(
            p.gates_for(&all, true).into_iter().collect::<Vec<_>>(),
            vec![Gate::Checks, Gate::Review, Gate::Player]
        );
    }
}
