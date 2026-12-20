//! A card's lifecycle: a pure fold over its journal, and the one job it needs next.
//!
//! One unified model derived from what each run produced:
//! - **Revisions** are immutable Work outcomes identified by their job id; each Work job produces
//!   commits (`ahead > 0`), player-facing files in `$WC_ORCH_OUTPUTS`, and/or an `apply.ps1` plan
//!   (an empty run or incomplete `apply.ps1` spends a try back to Work).
//! - **Gates** follow the requirements recorded by Work. A new revision starts without votes.
//!   An action always requires the player's OK.
//! - **Effects** (`merge` when `ahead > 0`, after-merge commands when owed, then `apply` when
//!   `plan` is present), run once every gate has passed, finishing in `Done`.
//!
//! With fixed rules and no human input, each resolved job spends a try, advances the stage,
//! shrinks a merge batch or stops at `Done`, `Gate(Player)`, `BaseBroken` or `Decide`, except
//! for `Released`. A release clears the running job and preserves the retry state. Other writers
//! can keep moving base and repeat `Launched(Merge) → Released` indefinitely. Termination assumes
//! jobs are scheduled and resolved and that releases eventually cease. Launches have no fixed bound.
use crate::model::{Gate, Setup};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};

pub type JobId = String;

/// Filename inside `$WC_ORCH_OUTPUTS` holding an action plan's executable script.
pub const APPLY_SCRIPT: &str = "apply.ps1";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum JobKind {
    /// The worker agent produces a revision (commits, outputs, and/or action plan).
    Work,
    /// Check synchronizes a detached revision with a resolved base commit.
    Check,
    /// A reviewer inspects the checked commit and casts a vote.
    Review,
    /// The card is merged with others onto base, checked, and landed.
    Merge,
    /// The policy's after-merge commands run in the main checkout after a merge.
    AfterMerge,
    /// The engine runs the player-approved revision's `apply.ps1` in the main checkout.
    Apply,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EffectKind {
    Merge,
    AfterMerge,
    Apply,
}

/// An agent session: the worker whose CLI holds it, and its id there. Only that worker can
/// resume it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Session {
    pub worker: String,
    pub id: String,
}

/// The exact reviewer selected for this revision.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Reviewer {
    pub agent: String,
    pub model: Option<String>,
    pub effort: Option<String>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Requirements {
    pub reviewer: Option<Reviewer>,
    pub player: bool,
}

impl From<&crate::model::Task> for Requirements {
    fn from(task: &crate::model::Task) -> Self {
        let roles = &task.roles;
        Self {
            player: task.player,
            reviewer: roles.reviewer.as_ref().map(|agent| Reviewer {
                agent: agent.clone(), model: roles.review_model.clone(), effort: roles.review_effort.clone(),
            }),
        }
    }
}

/// Published relative paths and their SHA-256 content identifiers.
pub type Outputs = BTreeMap<String, String>;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ActionPlan {
    pub description: String,
}

/// The `(base, head)` commits a gate actually judged.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Judged {
    pub base: String,
    pub head: String,
}

/// Result of running an approved revision's `apply.ps1` in the main checkout.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ApplyResult {
    pub revision: JobId,
    /// Required checkout commit, including when verification stopped the action.
    pub at: String,
    pub ok: bool,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub output: String,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub log: String,
}

/// One machine gate's verdict on a revision.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "verdict", rename_all = "snake_case")]
pub enum Verdict {
    Pass {
        judged: Judged,
        #[serde(default, skip_serializing_if = "String::is_empty")]
        summary: String,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        backlog: Vec<String>,
    },
    Fail {
        /// Present for review verdicts (which always judge a checked tree); absent for check
        /// failures (e.g. a merge conflict judged no tree).
        #[serde(default, skip_serializing_if = "Option::is_none")]
        judged: Option<Judged>,
        #[serde(default, skip_serializing_if = "String::is_empty")]
        summary: String,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        items: Vec<String>,
        #[serde(default, skip_serializing_if = "String::is_empty")]
        report: String,
        #[serde(default, skip_serializing_if = "String::is_empty")]
        log: String,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        backlog: Vec<String>,
    },
}

impl Verdict {
    pub fn is_pass(&self) -> bool {
        matches!(self, Self::Pass { .. })
    }

    pub fn judged(&self) -> Option<&Judged> {
        match self {
            Self::Pass { judged, .. } => Some(judged),
            Self::Fail { judged, .. } => judged.as_ref(),
        }
    }

    pub fn fail_items(&self) -> &[String] {
        match self {
            Self::Fail { items, .. } => items,
            Self::Pass { .. } => &[],
        }
    }
}

/// One vote stored on a revision: either a machine gate verdict or the player's OK.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(tag = "vote", rename_all = "snake_case")]
pub enum GateVote {
    Machine(Verdict),
    PlayerApproved,
}

impl GateVote {
    pub fn is_pass(&self) -> bool {
        match self {
            Self::Machine(v) => v.is_pass(),
            Self::PlayerApproved => true,
        }
    }

    pub fn judged(&self) -> Option<&Judged> {
        match self {
            Self::Machine(v) => v.judged(),
            Self::PlayerApproved => None,
        }
    }

    pub fn fail_items(&self) -> &[String] {
        match self {
            Self::Machine(v) => v.fail_items(),
            Self::PlayerApproved => &[],
        }
    }
}

/// File-change summary against a base tree: changed file count and line insertions/deletions.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct DiffStat {
    pub files: u32,
    pub added: u64,
    pub removed: u64,
}

impl DiffStat {
    pub fn is_empty(&self) -> bool {
        self.files == 0 && self.added == 0 && self.removed == 0
    }
}

/// Live code-change snapshot of a running Work job's worktree against `base_branch`,
/// covering committed branch changes and uncommitted working-tree edits (including untracked files).
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct WorktreeChanges {
    /// Commits on `HEAD` ahead of `base_branch` right now.
    #[serde(default)]
    pub commits: u32,
    /// Net diff from `merge-base(base_branch, HEAD)` to the working tree (committed + uncommitted).
    #[serde(default)]
    pub total: DiffStat,
    /// Uncommitted edits relative to `HEAD` (staged, unstaged, and untracked non-ignored files).
    #[serde(default)]
    pub uncommitted: DiffStat,
}

impl WorktreeChanges {
    pub fn is_empty(&self) -> bool {
        self.commits == 0 && self.total.is_empty() && self.uncommitted.is_empty()
    }
}

/// An immutable snapshot produced by one completed Work job, identified by that job's id.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Revision {
    pub branch: String,
    pub base: String,
    pub requirements: Requirements,
    pub spec_hash: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub session: Option<Session>,
    pub head: String,
    /// Commits ahead of base when the Work job ended (`git rev-list --count <base>..HEAD`).
    pub ahead: u32,
    /// Committed file-change summary against base when the Work job ended.
    #[serde(default, skip_serializing_if = "DiffStat::is_empty")]
    pub diff: DiffStat,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub summary: String,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub attachments: Vec<String>,
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub outputs: Outputs,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub plan: Option<ActionPlan>,
}

/// What a revision produced, derived once from the revision so the engine, panel, and board share
/// one owner.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize)]
pub struct Produced {
    pub change: bool,
    pub outputs: bool,
    pub action: bool,
}

impl Produced {
    pub fn any(self) -> bool {
        self.change || self.outputs || self.action
    }

    fn gates(self, requirements: &Requirements) -> BTreeSet<Gate> {
        let mut out = BTreeSet::new();
        if self.change {
            out.insert(Gate::Checks);
            if requirements.reviewer.is_some() {
                out.insert(Gate::Review);
            }
        }
        if self.action || requirements.player {
            out.insert(Gate::Player);
        }
        out
    }
}

impl Revision {
    /// Derive what this revision produced (the single owner used by the engine, panel, and board).
    pub fn produced(&self) -> Produced {
        Produced {
            change: self.ahead > 0,
            outputs: self.outputs.keys().any(|f| f != APPLY_SCRIPT),
            action: self.plan.is_some(),
        }
    }
}

/// Completed (and pending) effects for a revision.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct EffectsState {
    /// This card's merge commit. The shared landing tip is the checkout for effects.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub contribution: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub landed: Option<String>,
    /// Conditions selected for the whole landing. A nonempty selection requires setup before Apply.
    #[serde(skip_serializing_if = "Setup::is_empty")]
    pub setup: Setup,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub after_merge_ok: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub applied: Option<ApplyResult>,
}

/// Votes, pending review feedback and effects belong to one immutable revision.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct RevisionState {
    pub id: JobId,
    #[serde(flatten)]
    pub revision: Revision,
    pub votes: BTreeMap<Gate, GateVote>,
    #[serde(skip)]
    review_rejection: Option<(Session, String)>,
    pub effects: EffectsState,
}

impl EffectsState {
    fn setup_pending(&self) -> bool {
        !self.setup.is_empty() && self.after_merge_ok != Some(true)
    }
}

impl RevisionState {
    pub fn new(id: JobId, revision: Revision) -> Self {
        Self { id, revision, votes: BTreeMap::new(), review_rejection: None, effects: EffectsState::default() }
    }

    pub fn vote(&self, gate: Gate) -> Option<&GateVote> {
        self.votes.get(&gate)
    }

    pub fn has_pass(&self, gate: Gate) -> bool {
        self.votes.get(&gate).is_some_and(GateVote::is_pass)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "outcome", rename_all = "snake_case")]
pub enum Outcome {
    /// The worker ended its turn and produced an immutable revision (identified by the job id).
    Revision(Revision),
    /// The agent exited badly (a crash, a refusal for quota, a bad flag).
    AgentFailed { session: Option<Session>, reason: String },
    /// A machine gate (Check or Review) cast its vote on `revision`.
    Vote {
        gate: Gate,
        revision: JobId,
        verdict: Verdict,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        session: Option<Session>,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        attachments: Vec<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        spec_hash: Option<String>,
    },
    /// Every failing test also failed on base, or the failing policy step broke there.
    BaseBroken { base: String, report: String, log: String },
    /// The rejected reply and the diagnostic to return to its reviewer.
    NoVerdict {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        session: Option<Session>,
        text: String,
        reason: String,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        attachments: Vec<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        spec_hash: Option<String>,
    },
    /// The member's merge commit and the shared checkout for setup and Apply.
    Merged {
        commit: String,
        contribution: String,
        #[serde(flatten)]
        setup: Setup,
    },
    /// The merge of a batch of `size` cards failed to merge, check or land.
    MergeFailed { size: usize, report: String, log: String },
    /// The landing's setup commands ran in the main checkout.
    AfterMerged {
        ok: bool,
        #[serde(default, skip_serializing_if = "String::is_empty")]
        output: String,
        #[serde(default, skip_serializing_if = "String::is_empty")]
        log: String,
    },
    /// The apply effect ran `apply.ps1` in the main checkout.
    Applied(ApplyResult),
}

impl Outcome {
    fn fits(&self, kind: JobKind) -> bool {
        match self {
            Self::Revision(_) => kind == JobKind::Work,
            Self::AgentFailed { .. } => matches!(kind, JobKind::Work | JobKind::Review),
            Self::Vote { gate: Gate::Checks, .. } | Self::BaseBroken { .. } => kind == JobKind::Check,
            Self::Vote { gate: Gate::Review, .. } | Self::NoVerdict { .. } => kind == JobKind::Review,
            Self::Vote { gate: Gate::Player, .. } => false,
            Self::Merged { .. } | Self::MergeFailed { .. } => kind == JobKind::Merge,
            Self::AfterMerged { .. } => kind == JobKind::AfterMerge,
            Self::Applied(_) => kind == JobKind::Apply,
        }
    }
}

fn is_zero(n: &u64) -> bool {
    *n == 0
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "event", rename_all = "snake_case")]
pub enum Event {
    /// Start the initial budget or grant another one with optional feedback.
    Granted { tries: u32, answer: Option<String> },
    /// Explicitly adopt a different reviewer for this pending revision.
    ReviewChanged { revision: JobId, reviewer: Option<Reviewer> },
    /// A human OKs the revision waiting at `Gate::Player`. Ignored unless it names the current revision.
    Approved { revision: JobId },
    /// A player stops this job. Interrupted checkout effects require inspection.
    Stopped {
        #[serde(default, skip_serializing_if = "is_zero")]
        tokens: u64,
    },
    /// A human archives the card; hidden off the board and auto-deleted after `archive_days`.
    Archived,
    Launched { job: JobId, kind: JobKind, slot: String },
    /// State transitions apply only when `job` names the running job, so a late or duplicate
    /// result never moves the card; `Spent` still counts its `tokens`.
    Finished {
        job: JobId,
        outcome: Outcome,
        #[serde(default, skip_serializing_if = "is_zero")]
        tokens: u64,
    },
    /// The running job's process is gone without a result.
    Lost {
        job: JobId,
        #[serde(default, skip_serializing_if = "is_zero")]
        tokens: u64,
    },
    /// The merge batch was released without spending a try (another card in the batch was stopped,
    /// or base moved while the batch was being checked); the card waits for its next merge.
    Released { job: JobId },
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(tag = "stage", rename_all = "snake_case")]
pub enum Stage {
    Work,
    Gate { gate: Gate },
    Effect { effect: EffectKind },
    Done {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        landed: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        applied: Option<ApplyResult>,
    },
    Decide { reason: String },
    /// Only a prefix of the journal could be read. Its resource claims stand until recovery.
    Broken { reason: String },
    /// Base fails the card's checks without it. Nothing an agent does helps; once base is fixed,
    /// a grant checks the card again (or hands it to its worker, when the grant says something).
    BaseBroken { base: String, report: String },
    Parked,
    Archived,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Running {
    pub job: JobId,
    pub kind: JobKind,
    pub slot: String,
}

fn interrupted(kind: JobKind) -> Stage {
    let effect = if kind == JobKind::Apply { "action" } else { "post-merge setup" };
    Stage::Decide { reason: format!("The {effect} may have run partially. Inspect the checkout and log before retrying.") }
}

impl Running {
    pub(crate) fn cancel(&self, requested: bool, tokens: u64) -> Event {
        if self.kind == JobKind::Merge && !requested {
            Event::Released { job: self.job.clone() }
        } else {
            Event::Stopped { tokens }
        }
    }
}

/// Why a card is in (or next enters) `Stage::Work`: derived strictly from the journal event that
/// sent it there, so the API, CLI and board distinguish initial work from check/review/merge fixes.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum WorkReason {
    #[default]
    Implement,
    FixChecks,
    FixReview,
    FixMerge,
    Retry,
    Answer,
}

impl WorkReason {
    pub fn label(self) -> &'static str {
        match self {
            Self::Implement => "implementing",
            Self::FixChecks => "fixing checks",
            Self::FixReview => "fixing review",
            Self::FixMerge => "fixing merge",
            Self::Retry => "retrying",
            Self::Answer => "applying answer",
        }
    }
}

/// Job run counts per step plus lost jobs.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct Tally {
    pub work: u32,
    pub checks: u32,
    pub reviews: u32,
    pub merges: u32,
    pub after_merges: u32,
    pub applies: u32,
    pub lost: u32,
}

/// One agent role's session memory on a card (shared by worker and reviewer): which session lives
/// in which slot, how many player answers it has heard, which attachments it has seen, and the
/// digest of the last brief it saw.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct SessionMemory {
    pub session: Option<(Session, String)>,
    pub told: usize,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub seen_attachments: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub seen_spec: Option<String>,
}

impl SessionMemory {
    fn remember(&mut self, session: &Option<Session>, slot: &Option<String>) {
        if let (Some(s), Some(slot)) = (session, slot) {
            if self.session.as_ref().is_some_and(|(old, _)| old != s) {
                self.seen_attachments.clear();
                self.seen_spec = None;
            }
            self.session = Some((s.clone(), slot.clone()));
        }
    }

    fn record_turn(
        &mut self,
        session: &Option<Session>,
        slot: &Option<String>,
        told: usize,
        attachments: &[String],
        spec_hash: Option<&str>,
    ) {
        self.told = told;
        self.remember(session, slot);
        for name in attachments {
            if !self.seen_attachments.contains(name) {
                self.seen_attachments.push(name.clone());
            }
        }
        if let Some(h) = spec_hash {
            self.seen_spec = Some(h.to_string());
        }
    }

    fn answers_for<'a>(&self, answers: &'a [String], resumed: bool) -> &'a [String] {
        &answers[if resumed { self.told } else { 0 }..]
    }

    fn attachments_for<'a>(&self, current: &'a [String], resumed: bool) -> Vec<&'a str> {
        current
            .iter()
            .filter(|name| !resumed || !self.seen_attachments.contains(name))
            .map(String::as_str)
            .collect()
    }

    fn spec_changed(&self, current_hash: &str, resumed: bool) -> bool {
        resumed && self.seen_spec.as_deref() != Some(current_hash)
    }

    fn resumable(&self, agent: &str) -> Option<(&str, &str)> {
        self.session.as_ref().filter(|(s, _)| s.worker == agent).map(|(s, slot)| (s.id.as_str(), slot.as_str()))
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct TaskState {
    #[serde(flatten)]
    pub stage: Stage,
    /// Tries left in this grant.
    pub remaining: u32,
    pub running: Option<Running>,
    /// The slot whose worktree the card is using while in Work, Checks, or Review; any free slot
    /// serves when it is none.
    pub slot: Option<String>,
    /// The worker's session memory (flattened to preserve the JSON shape).
    #[serde(flatten)]
    pub worker_session: SessionMemory,
    /// The reviewer's session memory, so follow-up reviews resume the same reviewer session.
    pub review_session: SessionMemory,
    /// What the next work job must tell the worker, oldest first.
    pub feedback: Vec<String>,
    /// Every answer the player gave this card, oldest first: binding on its worker and reviewer.
    pub answers: Vec<String>,
    /// Revisions produced in the current cycle, oldest first; the last entry is the current
    /// revision with its votes and effects. Cleared when reopening `Done`.
    pub revisions: Vec<RevisionState>,
    /// Why the card is in (or last entered) `Stage::Work`.
    pub work_reason: WorkReason,
    /// The latest completed Work job across cycles, used to seed the next Work job's `$WC_ORCH_OUTPUTS`.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_work_job: Option<JobId>,
    /// Retry ceiling after a failed merge. The scheduler applies the current policy cap.
    pub batch_limit: usize,
    pub backlog: Vec<String>,
    pub tally: Tally,
}

impl TaskState {
    #[cfg(test)]
    pub fn granted(tries: u32) -> Self {
        Self::fold([&Event::Granted { tries, answer: None }])
    }

    pub fn fold<'a>(events: impl IntoIterator<Item = &'a Event>) -> Self {
        let mut s = Self {
            stage: Stage::Parked,
            remaining: 0,
            running: None,
            slot: None,
            worker_session: SessionMemory::default(),
            review_session: SessionMemory::default(),
            feedback: Vec::new(),
            answers: Vec::new(),
            revisions: Vec::new(),
            work_reason: WorkReason::Implement,
            last_work_job: None,
            batch_limit: usize::MAX,
            backlog: Vec::new(),
            tally: Tally::default(),
        };
        for e in events {
            s.apply(e);
        }
        s
    }

    /// The current revision in this cycle, if a Work job has completed since start / reopen.
    pub fn current_revision(&self) -> Option<&RevisionState> {
        self.revisions.last()
    }

    /// What the current revision produced (all false before any revision completes).
    pub fn produced(&self) -> Produced {
        self.current_revision().map_or(Produced::default(), |r| r.revision.produced())
    }

    pub fn gates(&self) -> Vec<Gate> {
        let Some(r) = self.current_revision() else { return Vec::new() };
        r.revision.produced().gates(&r.revision.requirements).into_iter().collect()
    }

    pub fn reviewer(&self) -> Option<&Reviewer> {
        self.current_revision()?.revision.requirements.reviewer.as_ref()
    }

    pub fn landing(&self) -> Option<&str> {
        self.current_revision()?.effects.landed.as_deref()
    }

    /// The `(base, head)` pair judged by the current revision's passing checks vote.
    pub fn checks_judged(&self) -> Option<&Judged> {
        self.current_revision()
            .and_then(|r| r.vote(Gate::Checks))
            .filter(|v| v.is_pass())
            .and_then(GateVote::judged)
    }

    /// The reviewer's most recent vote in the current cycle (for incremental diff and prior items).
    pub fn last_review_vote(&self) -> Option<&GateVote> {
        self.revisions.iter().rev().find_map(|r| r.vote(Gate::Review))
    }

    pub fn review_rejection(&self) -> Option<&str> {
        let (author, reason) = self.current_revision()?.review_rejection.as_ref()?;
        let (session, _) = self.review_session.session.as_ref()?;
        (author == session).then_some(reason)
    }

    /// A launch in a broken journal still reserves resources, but cannot be resolved.
    pub fn active_job(&self) -> Option<&Running> {
        self.running.as_ref().filter(|_| !matches!(self.stage, Stage::Broken { .. }))
    }

    /// The job this card needs next, if it needs one and none is running.
    pub fn next_job(&self) -> Option<JobKind> {
        if self.running.is_some() {
            return None;
        }
        match self.stage {
            Stage::Work => Some(JobKind::Work),
            Stage::Gate { gate: Gate::Checks } => Some(JobKind::Check),
            Stage::Gate { gate: Gate::Review } => Some(JobKind::Review),
            Stage::Gate { gate: Gate::Player } => None,
            Stage::Effect { effect: EffectKind::Merge } => Some(JobKind::Merge),
            Stage::Effect { effect: EffectKind::AfterMerge } => Some(JobKind::AfterMerge),
            Stage::Effect { effect: EffectKind::Apply } => Some(JobKind::Apply),
            Stage::Done { .. } | Stage::Decide { .. } | Stage::BaseBroken { .. } | Stage::Broken { .. } | Stage::Parked | Stage::Archived => None,
        }
    }

    /// True while the card owns its slot's worktree (including while landing its effects).
    pub fn holds_slot(&self) -> bool {
        self.slot.is_some()
            && matches!(self.stage, Stage::Work | Stage::Gate { gate: Gate::Checks | Gate::Review } | Stage::Effect { .. } | Stage::Broken { .. })
    }

    pub fn is_done(&self) -> bool {
        matches!(self.stage, Stage::Done { .. })
    }

    /// Ok when `Event::Approved { revision }` is accepted right now.
    pub fn can_approve(&self, revision: &str) -> Result<(), &'static str> {
        if self.stage != (Stage::Gate { gate: Gate::Player }) {
            return Err("is not waiting for your OK");
        }
        let Some(cur) = self.current_revision() else {
            return Err("has no revision to approve");
        };
        if cur.id != revision {
            return Err("has moved on to a newer revision; refresh and review the latest one");
        }
        Ok(())
    }

    /// Validate a request to reopen or revise.
    pub fn can_grant(&self, answer: Option<&str>) -> Result<(), &'static str> {
        let openable = matches!(
            self.stage,
            Stage::Decide { .. }
                | Stage::BaseBroken { .. }
                | Stage::Parked
                | Stage::Archived
                | Stage::Gate { gate: Gate::Player }
                | Stage::Done { .. }
        );
        if !openable {
            return Err("is not waiting on you");
        }
        let blank = answer.map(str::trim).is_none_or(str::is_empty);
        if self.is_done() && blank {
            return Err("is done; provide feedback to reopen it");
        }
        if self.stage == (Stage::Gate { gate: Gate::Player }) && blank {
            return Err("is waiting for your OK; provide feedback to ask for changes");
        }
        Ok(())
    }

    pub fn can_change_review(&self, revision: &str) -> bool {
        self.running.is_none()
            && matches!(self.stage, Stage::Gate { gate: Gate::Checks | Gate::Review })
            && self.current_revision().is_some_and(|r| r.id == revision)
    }

    fn apply(&mut self, event: &Event) {
        match event {
            Event::Approved { revision } => {
                if self.can_approve(revision).is_err() {
                    return;
                }
                if let Some(cur) = self.revisions.last_mut() {
                    cur.votes.insert(Gate::Player, GateVote::PlayerApproved);
                }
                self.advance();
            }
            Event::ReviewChanged { revision, reviewer } => {
                if self.can_change_review(revision) {
                    self.revisions.last_mut().expect("pending revision").revision.requirements.reviewer.clone_from(reviewer);
                    self.advance();
                }
            }
            Event::Granted { tries, answer } => {
                if self.can_grant(answer.as_deref()).is_err() {
                    return;
                }
                let answered = answer.as_deref().map(str::trim).filter(|a| !a.is_empty());
                let pending_after_merge = self.current_revision().is_some_and(|r| r.effects.setup_pending());
                let retry_after_merge = matches!(self.stage, Stage::Decide { .. }) && answered.is_none() && pending_after_merge;
                match &self.stage {
                    Stage::Done { landed, applied } => {
                        let landed = landed.clone();
                        let had_applied = applied.is_some();
                        self.revisions.clear();
                        if let Some(commit) = landed {
                            self.feedback.push(format!(
                                "This card previously landed at {commit}; the player reopened it. Address their feedback above on this new branch from base."
                            ));
                        } else if had_applied {
                            self.feedback.push(
                                "This card's previous action already ran; the player reopened it. Address their feedback above."
                                    .into(),
                            );
                        }
                    }
                    Stage::Decide { reason }
                        if self.current_revision().and_then(|r| r.effects.applied.as_ref()).is_some_and(|a| !a.ok) =>
                    {
                        self.feedback.push(format!(
                            "The previous apply failed and was not retried automatically:\n{reason}"
                        ));
                    }
                    Stage::Decide { reason } if answered.is_some() && pending_after_merge => {
                        let landed = self.current_revision().and_then(|r| r.effects.landed.clone());
                        let reason = reason.clone();
                        self.revisions.clear();
                        if let Some(commit) = landed {
                            self.feedback.push(format!(
                                "This card landed at {commit}, then post-land setup failed:\n{reason}\nAddress the player's feedback above on this new branch from base."
                            ));
                        }
                    }
                    _ => {}
                }
                self.remaining = tries.saturating_sub(1);
                self.answers.extend(answered.map(String::from));
                if answered.is_some() {
                    self.work_reason = WorkReason::Answer;
                }
                if retry_after_merge {
                    if let Some(cur) = self.revisions.last_mut() {
                        cur.effects.after_merge_ok = None;
                    }
                    self.advance();
                    return;
                }
                // A base break was never the worker's fault: the card goes straight back to its
                // checks, unless the player told the worker something.
                let recheck = matches!(self.stage, Stage::BaseBroken { .. }) && answered.is_none();
                self.stage = if recheck { Stage::Gate { gate: Gate::Checks } } else { Stage::Work };
            }
            Event::Stopped { .. } => {
                if self.is_done() {
                    return;
                }
                self.slot = None;
                self.stage = match self.running.take().map(|r| r.kind) {
                    Some(kind @ (JobKind::AfterMerge | JobKind::Apply)) => interrupted(kind),
                    _ => Stage::Parked,
                };
            }
            Event::Archived => {
                if self.is_done() {
                    return;
                }
                self.running = None;
                self.slot = None;
                self.stage = Stage::Archived;
            }
            Event::Launched { job, kind, slot } => {
                if self.next_job() != Some(*kind) {
                    return;
                }
                self.running = Some(Running { job: job.clone(), kind: *kind, slot: slot.clone() });
                if !matches!(kind, JobKind::Merge | JobKind::AfterMerge | JobKind::Apply) {
                    self.slot = Some(slot.clone());
                }
                match kind {
                    JobKind::Work => {
                        self.tally.work += 1;
                        self.feedback.clear();
                    }
                    JobKind::Check => self.tally.checks += 1,
                    JobKind::Review => self.tally.reviews += 1,
                    JobKind::Merge => self.tally.merges += 1,
                    JobKind::AfterMerge => self.tally.after_merges += 1,
                    JobKind::Apply => self.tally.applies += 1,
                }
            }
            Event::Lost { job, .. } => {
                let Some(kind) = self.take_running(job) else {
                    return;
                };
                self.tally.lost += 1;
                // A lost post-merge or Apply effect may have partially run; never retry unseen.
                if matches!(kind, JobKind::AfterMerge | JobKind::Apply) {
                    self.slot = None;
                    self.stage = interrupted(kind);
                    return;
                }
                let stage = self.stage.clone();
                self.spend(stage, format!("The {kind:?} job died without a result."));
                if kind == JobKind::Work {
                    self.work_reason = WorkReason::Retry;
                    self.feedback.push("Your previous run was lost before it finished; continue the task.".into());
                }
            }
            Event::Released { job } => {
                if self.running.as_ref().is_some_and(|r| r.kind == JobKind::Merge) {
                    self.take_running(job);
                }
            }
            Event::Finished { job, outcome, .. } => {
                let Some(kind) = self.take_running(job) else {
                    return;
                };
                if !outcome.fits(kind) {
                    self.tally.lost += 1;
                    if matches!(kind, JobKind::AfterMerge | JobKind::Apply) {
                        self.slot = None;
                        self.stage = Stage::Decide {
                            reason: format!("The {kind:?} job reported an outcome for another kind of job."),
                        };
                        return;
                    }
                    let stage = self.stage.clone();
                    self.spend(stage, format!("The {kind:?} job reported an outcome for another kind of job."));
                    return;
                }
                self.finish(job, outcome);
            }
        }
    }

    fn take_running(&mut self, job: &str) -> Option<JobKind> {
        if self.running.as_ref().is_none_or(|r| r.job != job) {
            return None;
        }
        self.running.take().map(|r| r.kind)
    }

    fn finish(&mut self, job: &str, outcome: &Outcome) {
        match outcome {
            Outcome::Revision(rev) => {
                self.worker_session.record_turn(&rev.session, &self.slot, self.answers.len(), &rev.attachments, rev.spec_hash.as_deref());
                self.last_work_job = Some(job.to_string());
                let produced = rev.produced();
                let incomplete_action = rev.outputs.contains_key(APPLY_SCRIPT) && !produced.action;
                let missing = if incomplete_action {
                    Some("You wrote `apply.ps1` in $WC_ORCH_OUTPUTS, but either the script is empty or your closing message had no plain-language description of what it will do.")
                } else if !produced.any() {
                    Some("You produced nothing: no commits beyond base, no files in $WC_ORCH_OUTPUTS, and no `apply.ps1` plan.")
                } else {
                    None
                };
                self.revisions.push(RevisionState::new(job.into(), rev.clone()));
                if let Some(msg) = missing {
                    self.work_reason = WorkReason::Retry;
                    self.feedback.push(msg.into());
                    self.spend(Stage::Work, format!("{msg}\nNo tries are left."));
                    return;
                }
                self.advance();
            }
            Outcome::AgentFailed { session, reason } => {
                let stage = self.stage.clone();
                if stage == Stage::Work {
                    self.worker_session.remember(session, &self.slot);
                    self.work_reason = WorkReason::Retry;
                    self.feedback.push(format!("Your previous run ended early: {reason}"));
                } else if stage == (Stage::Gate { gate: Gate::Review }) {
                    self.review_session.remember(session, &self.slot);
                }
                self.spend(stage, format!("The agent run ended early: {reason}"));
            }
            Outcome::Vote { gate, revision, verdict, session, attachments, spec_hash } => {
                if *gate == Gate::Review {
                    self.review_session.record_turn(session, &self.slot, self.answers.len(), attachments, spec_hash.as_deref());
                }
                let matches_current = self.current_revision().is_some_and(|r| r.id == *revision)
                    && (*gate != Gate::Review || verdict.judged() == self.checks_judged());
                if !matches_current {
                    let stage = self.stage.clone();
                    self.spend(stage, format!("A {gate:?} vote arrived for stale revision {revision}."));
                    return;
                }
                if let Some(cur) = self.revisions.last_mut() {
                    if *gate == Gate::Review {
                        cur.review_rejection = None;
                    }
                    cur.votes.insert(*gate, GateVote::Machine(verdict.clone()));
                }
                match verdict {
                    Verdict::Pass { backlog, .. } => {
                        self.backlog.extend(backlog.iter().cloned());
                        self.advance();
                    }
                    Verdict::Fail { items, report, log, backlog, .. } => {
                        self.backlog.extend(backlog.iter().cloned());
                        match gate {
                            Gate::Checks => {
                                self.work_reason = WorkReason::FixChecks;
                                self.feedback.push(format!("The checks failed (full output: {log}):\n{report}"));
                                self.spend(Stage::Work, format!("Checks failed and no tries are left:\n{report}"));
                            }
                            Gate::Review => {
                                self.work_reason = WorkReason::FixReview;
                                let list = items.iter().map(|i| format!("- {i}")).collect::<Vec<_>>().join("\n");
                                self.feedback.push(format!("The reviewer requires these fixes:\n{list}"));
                                self.spend(Stage::Work, format!("The reviewer requires fixes and no tries are left:\n{list}"));
                            }
                            Gate::Player => {}
                        }
                    }
                }
            }
            Outcome::BaseBroken { base, report, log } => {
                self.slot = None;
                self.stage = Stage::BaseBroken { base: base.clone(), report: format!("{report}\n(full output: {log})") };
            }
            Outcome::NoVerdict { session, reason, attachments, spec_hash, .. } => {
                self.review_session.record_turn(session, &self.slot, self.answers.len(), attachments, spec_hash.as_deref());
                if let Some(cur) = self.revisions.last_mut() {
                    cur.review_rejection = session.clone().map(|author| (author, reason.clone()));
                }
                self.spend(Stage::Gate { gate: Gate::Review }, "The reviewer gave no verdict and no tries are left.".into());
            }
            Outcome::Merged { commit, contribution, setup } => {
                if let Some(cur) = self.revisions.last_mut() {
                    cur.effects.landed = Some(commit.clone());
                    cur.effects.contribution = Some(contribution.clone());
                    cur.effects.setup = setup.clone();
                }
                self.advance();
            }
            Outcome::MergeFailed { size, report, log } => {
                if *size > 1 && self.batch_limit > 1 {
                    self.batch_limit = (size / 2).clamp(1, self.batch_limit - 1);
                    return;
                }
                self.work_reason = WorkReason::FixMerge;
                self.feedback.push(format!(
                    "Merging your branch onto base failed (full output: {log}); merge the latest base into your branch and fix:\n{report}"
                ));
                self.spend(Stage::Work, format!("Merging onto base failed and no tries are left:\n{report}"));
            }
            Outcome::AfterMerged { ok, output, log } => {
                if let Some(cur) = self.revisions.last_mut() {
                    cur.effects.after_merge_ok = Some(*ok);
                }
                if *ok {
                    self.advance();
                } else {
                    // Base has already moved; stop in Decide so the player inspects before any
                    // subsequent Apply runs or before retrying after-merge.
                    self.slot = None;
                    self.stage = Stage::Decide {
                        reason: format!("After-merge commands failed (full output: {log}):\n{output}"),
                    };
                }
            }
            Outcome::Applied(result) => {
                let matches_current = self.current_revision().is_some_and(|r| {
                    r.id == result.revision && r.effects.landed.as_ref().is_none_or(|commit| commit == &result.at)
                });
                if !matches_current {
                    self.slot = None;
                    self.stage = Stage::Decide {
                        reason: format!("Unexpected Apply result for revision {} at {}.", result.revision, result.at),
                    };
                    return;
                }
                if let Some(cur) = self.revisions.last_mut() {
                    cur.effects.applied = Some(result.clone());
                }
                if result.ok {
                    self.advance();
                } else {
                    // A failed apply goes to Decide, never back to the worker: a side effect may
                    // have half-happened and must not be retried unseen.
                    self.slot = None;
                    self.stage = Stage::Decide {
                        reason: format!(
                            "Applying the approved plan failed (full output: {}):\n{}",
                            result.log, result.output
                        ),
                    };
                }
            }
        }
    }

    /// Advance the current revision to the next unsatisfied gate, the next unrun effect, or `Done`.
    fn advance(&mut self) {
        let Some(rev) = self.revisions.last() else {
            self.stage = Stage::Work;
            return;
        };
        let produced = rev.revision.produced();
        for gate in self.gates() {
            if !rev.has_pass(gate) {
                if gate == Gate::Player {
                    self.slot = None;
                }
                self.stage = Stage::Gate { gate };
                return;
            }
        }
        if produced.change && rev.effects.landed.is_none() {
            self.batch_limit = usize::MAX;
            self.stage = Stage::Effect { effect: EffectKind::Merge };
            return;
        }
        if rev.effects.setup_pending() {
            self.stage = Stage::Effect { effect: EffectKind::AfterMerge };
            return;
        }
        if produced.action && rev.effects.applied.is_none() {
            self.stage = Stage::Effect { effect: EffectKind::Apply };
            return;
        }
        self.slot = None;
        self.stage = Stage::Done {
            landed: rev.effects.landed.clone(),
            applied: rev.effects.applied.clone(),
        };
    }

    /// The answers a work job tells its worker: all of them in a new session, the ones it has
    /// not heard in a resumed one.
    pub fn answers_for(&self, resumed: bool) -> &[String] {
        self.worker_session.answers_for(&self.answers, resumed)
    }

    /// The attachments a work job gives its worker: all of them in a new session, only the ones
    /// it has not seen yet in a resumed one.
    pub fn attachments_for<'a>(&self, current: &'a [String], resumed: bool) -> Vec<&'a str> {
        self.worker_session.attachments_for(current, resumed)
    }

    /// Whether the brief changed since the resumed worker session last saw it.
    pub fn spec_changed(&self, current_hash: &str, resumed: bool) -> bool {
        self.worker_session.spec_changed(current_hash, resumed)
    }

    /// The session `worker` can resume and the slot it lives in. A card handed to another
    /// worker starts that worker fresh.
    pub fn resumable(&self, worker: &str) -> Option<(&str, &str)> {
        self.worker_session.resumable(worker)
    }

    /// The answers a review job tells its reviewer: all in a new session, unheard ones in a resumed one.
    pub fn review_answers_for(&self, resumed: bool) -> &[String] {
        self.review_session.answers_for(&self.answers, resumed)
    }

    /// The attachments a review job gives its reviewer: all in a new session, unseen ones in a resumed one.
    pub fn review_attachments_for<'a>(&self, current: &'a [String], resumed: bool) -> Vec<&'a str> {
        self.review_session.attachments_for(current, resumed)
    }

    /// Whether the brief changed since the resumed reviewer session last saw it.
    pub fn review_spec_changed(&self, current_hash: &str, resumed: bool) -> bool {
        self.review_session.spec_changed(current_hash, resumed)
    }

    /// The reviewer session `reviewer` can resume and the slot it lives in.
    pub fn review_resumable(&self, reviewer: &str) -> Option<(&str, &str)> {
        self.review_session.resumable(reviewer)
    }

    /// Spend one try on a machine retry, or stop at `Decide` when none is left.
    fn spend(&mut self, stage: Stage, reason: String) {
        if self.remaining == 0 {
            self.slot = None;
            self.stage = Stage::Decide { reason };
            return;
        }
        self.remaining -= 1;
        self.stage = stage;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rules_for(player: bool, review: bool) -> Requirements {
        Requirements {
            player,
            reviewer: review.then(|| Reviewer { agent: "claude".into(), model: None, effort: None }),
        }
    }

    fn all_rules() -> [Requirements; 4] {
        [rules_for(false, false), rules_for(false, true), rules_for(true, false), rules_for(true, true)]
    }

    /// Every non-empty combination of `(has_change, has_outputs, has_action)` a Work run can produce.
    const PRODUCED_COMBOS: &[(bool, bool, bool)] = &[
        (true, false, false),
        (false, true, false),
        (false, false, true),
        (true, true, false),
        (true, false, true),
        (false, true, true),
        (true, true, true),
    ];

    fn produced_outcome(r: &Requirements, change: bool, outputs: bool, action: bool) -> Outcome {
        let mut files = Vec::new();
        if outputs {
            files.push("report.md".into());
        }
        if action {
            files.push(APPLY_SCRIPT.into());
        }
        rev_outcome(r, u32::from(change), files, action.then(sample_plan))
    }

    /// Machine progress between releases, ordered by tries, stage, batch limit and idleness.
    /// A human or terminal stage ends the sequence.
    fn rank(s: &TaskState) -> Option<(u32, u8, usize, u8)> {
        let pos = match s.stage {
            Stage::Work => 6,
            Stage::Gate { gate: Gate::Checks } => 5,
            Stage::Gate { gate: Gate::Review } => 4,
            Stage::Effect { effect: EffectKind::Merge } => 3,
            Stage::Effect { effect: EffectKind::AfterMerge } => 2,
            Stage::Effect { effect: EffectKind::Apply } => 1,
            Stage::Gate { gate: Gate::Player }
            | Stage::Done { .. }
            | Stage::Decide { .. }
            | Stage::BaseBroken { .. }
            | Stage::Parked
            | Stage::Broken { .. }
            | Stage::Archived => return None,
        };
        Some((s.remaining, pos, s.batch_limit, u8::from(s.running.is_none())))
    }

    fn sample_plan() -> ActionPlan {
        ActionPlan { description: "Run migration".into() }
    }

    fn rev_outcome(r: &Requirements, ahead: u32, outputs: Vec<String>, plan: Option<ActionPlan>) -> Outcome {
        Outcome::Revision(Revision {
            branch: "orch/test".into(),
            base: "b".into(),
            requirements: r.clone(),
            session: Some(Session { worker: "codex".into(), id: "sess".into() }),
            head: "h1".into(),
            ahead,
            diff: DiffStat::default(),
            summary: "did work".into(),
            attachments: vec![],
            outputs: outputs.into_iter().map(|f| (f, "digest".into())).collect(),
            plan,
            spec_hash: None,
        })
    }

    fn outcomes(rules: &Requirements, kind: JobKind, rev_id: &str) -> Vec<Outcome> {
        let s = || Some(Session { worker: "codex".into(), id: "sess".into() });
        let judged = || Judged { base: "b".into(), head: "h1".into() };
        match kind {
            JobKind::Work => {
                let mut work = vec![
                    rev_outcome(rules, 0, vec![], None),
                    rev_outcome(rules, 0, vec![APPLY_SCRIPT.into()], None),
                    Outcome::AgentFailed { session: s(), reason: "quota".into() },
                ];
                work.extend(PRODUCED_COMBOS.iter().map(|&(c, o, a)| produced_outcome(rules, c, o, a)));
                work
            }
            JobKind::Check => vec![
                Outcome::Vote {
                    gate: Gate::Checks,
                    revision: rev_id.into(),
                    verdict: Verdict::Pass { judged: judged(), summary: String::new(), backlog: vec![] },
                    session: None,
                    attachments: vec![],
                    spec_hash: None,
                },
                Outcome::Vote {
                    gate: Gate::Checks,
                    revision: rev_id.into(),
                    verdict: Verdict::Fail {
                        judged: None,
                        summary: String::new(),
                        items: vec![],
                        report: "x".into(),
                        log: "l".into(),
                        backlog: vec![],
                    },
                    session: None,
                    attachments: vec![],
                    spec_hash: None,
                },
                Outcome::BaseBroken { base: "b".into(), report: "x".into(), log: "l".into() },
            ],
            JobKind::Review => vec![
                Outcome::Vote {
                    gate: Gate::Review,
                    revision: rev_id.into(),
                    verdict: Verdict::Pass { judged: judged(), summary: "ok".into(), backlog: vec![] },
                    session: s(),
                    attachments: vec![],
                    spec_hash: None,
                },
                Outcome::Vote {
                    gate: Gate::Review,
                    revision: rev_id.into(),
                    verdict: Verdict::Fail {
                        judged: Some(judged()),
                        summary: "fix".into(),
                        items: vec!["fix it".into()],
                        report: String::new(),
                        log: String::new(),
                        backlog: vec![],
                    },
                    session: s(),
                    attachments: vec![],
                    spec_hash: None,
                },
                Outcome::NoVerdict { session: s(), text: "?".into(), reason: "expected value".into(), attachments: vec![], spec_hash: None },
                Outcome::AgentFailed { session: None, reason: "crash".into() },
            ],
            JobKind::Merge => {
                let mut v = Vec::new();
                for always in [false, true] {
                    for matched in [BTreeSet::new(), BTreeSet::from([vec!["data/".into()]])] {
                        v.push(Outcome::Merged { commit: "c".into(), contribution: "c".into(), setup: Setup { always, matched } });
                    }
                }
                for size in 1..=4 {
                    v.push(Outcome::MergeFailed { size, report: "x".into(), log: "l".into() });
                }
                v
            }
            JobKind::AfterMerge => vec![
                Outcome::AfterMerged { ok: true, output: "ok".into(), log: "l".into() },
                Outcome::AfterMerged { ok: false, output: "boom".into(), log: "l".into() },
            ],
            JobKind::Apply => vec![
                Outcome::Applied(ApplyResult { revision: rev_id.into(), at: "c".into(), ok: true, output: "ok".into(), log: "l".into() }),
                Outcome::Applied(ApplyResult { revision: rev_id.into(), at: "c".into(), ok: false, output: "boom".into(), log: "l".into() }),
            ],
        }
    }

    fn seed_revision_for_stage(rules: &Requirements, stage: &Stage) -> Option<RevisionState> {
        if *stage == Stage::Work {
            return None;
        }
        let mut r = RevisionState::new("rev-1".into(), Revision {
            branch: "orch/test".into(),
            base: "b".into(),
            spec_hash: None,
            requirements: rules.clone(),
            session: None,
            head: "h1".into(),
            ahead: 1,
            diff: DiffStat::default(),
            summary: "ok".into(),
            attachments: vec![],
            outputs: ["report.md", APPLY_SCRIPT].map(|f| (f.into(), "digest".into())).into(),
            plan: Some(sample_plan()),
        });
        let gates = r.revision.produced().gates(rules);
        let pass = || GateVote::Machine(Verdict::Pass { judged: Judged { base: "b".into(), head: "h1".into() }, summary: String::new(), backlog: vec![] });
        match stage {
            Stage::Gate { gate: Gate::Checks } => {}
            Stage::Gate { gate: Gate::Review } => {
                if gates.contains(&Gate::Checks) {
                    r.votes.insert(Gate::Checks, pass());
                }
            }
            Stage::Effect { effect: EffectKind::Merge } => {
                for &g in &gates {
                    r.votes.insert(g, if g == Gate::Player { GateVote::PlayerApproved } else { pass() });
                }
            }
            Stage::Effect { effect: EffectKind::AfterMerge } => {
                for &g in &gates {
                    r.votes.insert(g, if g == Gate::Player { GateVote::PlayerApproved } else { pass() });
                }
                r.effects.landed = Some("c".into());
                r.effects.setup.always = true;
            }
            Stage::Effect { effect: EffectKind::Apply } => {
                for &g in &gates {
                    r.votes.insert(g, if g == Gate::Player { GateVote::PlayerApproved } else { pass() });
                }
                r.effects.landed = Some("c".into());
            }
            _ => {}
        }
        Some(r)
    }

    fn all_states(rules: &Requirements) -> Vec<TaskState> {
        let mut stages = vec![
            Stage::Work,
            Stage::Gate { gate: Gate::Checks },
            Stage::Effect { effect: EffectKind::Merge },
            Stage::Effect { effect: EffectKind::AfterMerge },
            Stage::Effect { effect: EffectKind::Apply },
        ];
        if rules.reviewer.is_some() {
            stages.push(Stage::Gate { gate: Gate::Review });
        }
        let mut out = Vec::new();
        for stage in stages {
            for remaining in 0..3 {
                for batch_limit in 1..=4 {
                    for running in [false, true] {
                        let mut s = TaskState::granted(3);
                        s.stage = stage.clone();
                        s.remaining = remaining;
                        s.batch_limit = batch_limit;
                        if let Some(r) = seed_revision_for_stage(rules, &stage) {
                            s.revisions.push(r);
                        }
                        if matches!(stage, Stage::Work | Stage::Gate { gate: Gate::Checks | Gate::Review }) {
                            s.slot = Some("slot-1".into());
                        }
                        if running {
                            let kind = s.next_job().unwrap();
                            s.running = Some(Running { job: "j".into(), kind, slot: "slot-1".into() });
                        }
                        out.push(s);
                    }
                }
            }
        }
        out
    }

    fn machine_events(rules: &Requirements, s: &TaskState) -> Vec<Event> {
        let Some(running) = &s.running else {
            return vec![Event::Launched { job: "j".into(), kind: s.next_job().unwrap(), slot: "slot-1".into() }];
        };
        let job = &running.job;
        let mut events = vec![Event::Lost { job: job.clone(), tokens: 0 }];
        if running.kind == JobKind::Merge {
            events.push(Event::Released { job: job.clone() });
        }
        // Include mismatched outcomes too. The fold must make progress even on a bad result.
        let rev_id = s.current_revision().map_or("rev-1", |r| r.id.as_str());
        for kind in [JobKind::Work, JobKind::Check, JobKind::Review, JobKind::Merge, JobKind::AfterMerge, JobKind::Apply] {
            for outcome in outcomes(rules, kind, rev_id) {
                events.push(Event::Finished { job: job.clone(), outcome, tokens: 0 });
            }
        }
        events
    }

    #[test]
    fn machine_moves_make_progress_or_release_the_merge_for_retry() {
        for rules in all_rules() {
            let mut covered = BTreeSet::new();
            for s in all_states(&rules) {
                let before = rank(&s).unwrap();
                for event in machine_events(&rules, &s) {
                    let mut t = s.clone();
                    t.apply(&event);
                    if matches!(event, Event::Released { .. }) {
                        assert_eq!(t, TaskState { running: None, ..s.clone() });
                        assert_eq!(t.next_job(), Some(JobKind::Merge));
                        covered.insert("release");
                        continue;
                    }
                    let after = rank(&t);
                    assert!(after < Some(before), "{rules:?} {event:?} took {:?} {before:?} to {:?} {after:?}", s.stage, t.stage);
                    covered.insert(match event {
                        Event::Launched { .. } => "launch",
                        Event::Lost { .. } => "loss",
                        Event::Finished { .. } if after.is_none() => "stop",
                        Event::Finished { .. } if t.remaining < s.remaining => "spend try",
                        Event::Finished { .. } if t.stage == s.stage => "shrink batch",
                        Event::Finished { .. } => "advance",
                        _ => unreachable!(),
                    });
                }
            }
            assert_eq!(covered, BTreeSet::from(["launch", "loss", "stop", "spend try", "shrink batch", "advance", "release"]), "{rules:?}");
        }
    }

    #[test]
    fn results_for_other_jobs_change_nothing() {
        let rules = rules_for(true, true);
        for s in all_states(&rules) {
            for e in [
                Event::Finished { job: "other".into(), outcome: Outcome::Merged { commit: "c".into(), contribution: "c".into(), setup: Default::default() }, tokens: 0 },
                Event::Lost { job: "other".into(), tokens: 0 },
                Event::Released { job: "other".into() },
            ] {
                let mut t = s.clone();
                t.apply(&e);
                assert_eq!(t, s);
            }
        }
    }

    #[test]
    fn a_job_is_launched_only_for_what_the_card_needs() {
        let rules = rules_for(true, true);
        for s in all_states(&rules).into_iter().filter(|s| s.running.is_none()) {
            for kind in [JobKind::Work, JobKind::Check, JobKind::Review, JobKind::Merge, JobKind::AfterMerge, JobKind::Apply] {
                let mut t = s.clone();
                t.apply(&Event::Launched { job: "j".into(), kind, slot: "slot-1".into() });
                assert_eq!(t.running.is_some(), s.next_job() == Some(kind));
            }
        }
    }

    #[test]
    fn every_produced_combination_reaches_done_on_its_happy_path() {
        for rules in all_rules() {
            for &(change, outputs, action) in PRODUCED_COMBOS {
                use Gate::*;
                let expected: &[Gate] = match (change, rules.reviewer.is_some(), action || rules.player) {
                    (false, _, false) => &[],
                    (false, _, true) => &[Player],
                    (true, false, false) => &[Checks],
                    (true, false, true) => &[Checks, Player],
                    (true, true, false) => &[Checks, Review],
                    (true, true, true) => &[Checks, Review, Player],
                };
                for always in [false, true] {
                    let mut s = TaskState::granted(3);
                    let mut seq = 0u32;
                    let mut visited = Vec::new();
                    loop {
                        if let Stage::Gate { gate } = s.stage {
                            visited.push(gate);
                        }
                        match s.stage.clone() {
                            Stage::Done { landed, applied } => {
                                assert_eq!(landed.is_some(), change, "{rules:?} ({change},{outputs},{action})");
                                assert_eq!(applied.is_some(), action, "{rules:?} ({change},{outputs},{action})");
                                assert_eq!(visited, expected, "{rules:?} ({change},{outputs},{action})");
                                assert!(!s.holds_slot());
                                break;
                            }
                            Stage::Gate { gate: Gate::Player } => {
                                assert!(!s.holds_slot(), "player gate releases worktree slot");
                                let rev = s.current_revision().unwrap().id.clone();
                                s.apply(&Event::Approved { revision: rev });
                            }
                            _ => {
                                if matches!(s.stage, Stage::Effect { .. }) {
                                    assert_eq!(s.holds_slot(), !visited.contains(&Player));
                                }
                                seq += 1;
                                let job = format!("j{seq}");
                                let kind = s.next_job().expect("expected job");
                                s.apply(&Event::Launched { job: job.clone(), kind, slot: "slot-1".into() });
                                let rev_id = s.current_revision().map_or(job.as_str(), |r| r.id.as_str()).to_string();
                                let outcome = match kind {
                                    JobKind::Work => produced_outcome(&rules, change, outputs, action),
                                    JobKind::Check => Outcome::Vote {
                                        gate: Gate::Checks,
                                        revision: rev_id,
                                        verdict: Verdict::Pass { judged: Judged { base: "b0".into(), head: "h1".into() }, summary: String::new(), backlog: vec![] },
                                        session: None,
                                        attachments: vec![],
                                        spec_hash: None,
                                    },
                                    JobKind::Review => Outcome::Vote {
                                        gate: Gate::Review,
                                        revision: rev_id,
                                        verdict: Verdict::Pass { judged: Judged { base: "b0".into(), head: "h1".into() }, summary: "good".into(), backlog: vec![] },
                                        session: None,
                                        attachments: vec![],
                                        spec_hash: None,
                                    },
                                    JobKind::Merge => Outcome::Merged { commit: "m1".into(), contribution: "m1".into(), setup: Setup { always, ..Default::default() } },
                                    JobKind::AfterMerge => Outcome::AfterMerged { ok: true, output: "ok".into(), log: "l".into() },
                                    JobKind::Apply => Outcome::Applied(ApplyResult { revision: rev_id, at: if change { "m1" } else { "b" }.into(), ok: true, output: "applied".into(), log: "l".into() }),
                                };
                                s.apply(&Event::Finished { job, outcome, tokens: 0 });
                                if kind == JobKind::Work {
                                    assert_eq!(s.gates(), expected, "{rules:?} ({change},{outputs},{action})");
                                }
                            }
                        }
                        assert!(seq < 10, "looped on {rules:?}");
                    }
                }
            }
        }
    }

    #[test]
    fn empty_revision_and_incomplete_action_plan_spend_a_try() {
        let r = rules_for(false, false);

        // Producing nothing spends a try and returns to Work.
        let mut s = TaskState::granted(3);
        let before = s.remaining;
        s.apply(&Event::Launched { job: "j1".into(), kind: JobKind::Work, slot: "slot-1".into() });
        s.apply(&Event::Finished { job: "j1".into(), outcome: rev_outcome(&r, 0, vec![], None), tokens: 0 });
        assert_eq!(s.stage, Stage::Work);
        assert_eq!(s.remaining, before - 1);
        assert!(s.feedback[0].contains("produced nothing"), "{:?}", s.feedback);

        // Writing apply.ps1 without a valid plan (empty script or missing description) spends a try.
        let mut s2 = TaskState::granted(3);
        s2.apply(&Event::Launched { job: "j1".into(), kind: JobKind::Work, slot: "slot-1".into() });
        s2.apply(&Event::Finished { job: "j1".into(), outcome: rev_outcome(&r, 0, vec![APPLY_SCRIPT.into()], None), tokens: 0 });
        assert_eq!(s2.stage, Stage::Work);
        assert_eq!(s2.remaining, before - 1);
        assert!(s2.feedback[0].contains("apply.ps1"), "{:?}", s2.feedback);
    }

    #[test]
    fn rejection_follows_the_current_revision_until_a_vote() {
        let rules = rules_for(false, true);
        let mut s = TaskState::granted(5);
        s.stage = Stage::Gate { gate: Gate::Review };
        s.revisions.push(seed_revision_for_stage(&rules, &s.stage).unwrap());
        for reason in ["expected value", "missing field `verdict`"] {
            let outcome = Outcome::NoVerdict {
                session: Some(Session { worker: "claude".into(), id: "r".into() }),
                text: "?".into(), reason: reason.into(), attachments: vec![], spec_hash: None,
            };
            s.apply(&Event::Launched { job: "r".into(), kind: JobKind::Review, slot: "slot".into() });
            s.apply(&Event::Finished { job: "r".into(), outcome, tokens: 0 });
            assert_eq!(s.next_job(), Some(JobKind::Review));
            assert_eq!(s.review_resumable("claude"), Some(("r", "slot")));
            assert_eq!(s.review_rejection(), Some(reason));
            assert_eq!(s.last_review_vote(), None);
        }
        let mut replaced = s.clone();
        replaced.apply(&Event::Launched { job: "other".into(), kind: JobKind::Review, slot: "new-slot".into() });
        let session = Some(Session { worker: "claude".into(), id: "other".into() });
        let outcome = Outcome::AgentFailed { session, reason: "interrupted".into() };
        replaced.apply(&Event::Finished { job: "other".into(), outcome, tokens: 0 });
        assert_eq!(replaced.review_resumable("claude"), Some(("other", "new-slot")));
        assert_eq!(replaced.review_rejection(), None);
        let fix = outcomes(&rules, JobKind::Review, "rev-1").into_iter()
            .find(|o| matches!(o, Outcome::Vote { verdict: Verdict::Fail { .. }, .. })).unwrap();
        s.apply(&Event::Launched { job: "fix".into(), kind: JobKind::Review, slot: "slot".into() });
        s.apply(&Event::Finished { job: "fix".into(), outcome: fix, tokens: 0 });
        assert_eq!(s.review_rejection(), None);
        assert_eq!(s.next_job(), Some(JobKind::Work));
        s.apply(&Event::Launched { job: "rev-2".into(), kind: JobKind::Work, slot: "slot".into() });
        s.apply(&Event::Finished { job: "rev-2".into(), outcome: rev_outcome(&rules, 2, vec![], None), tokens: 0 });
        assert_eq!(s.review_rejection(), None);
        assert_eq!(s.last_review_vote().unwrap().fail_items(), ["fix it"]);
    }

    #[test]
    fn stale_player_ok_is_ignored_and_new_revision_clears_votes() {
        let r = rules_for(true, true);
        let mut s = TaskState::granted(3);
        s.apply(&Event::Launched { job: "rev1".into(), kind: JobKind::Work, slot: "slot-1".into() });
        s.apply(&Event::Finished { job: "rev1".into(), outcome: rev_outcome(&r, 1, vec![], None), tokens: 0 });
        s.apply(&Event::Launched { job: "c1".into(), kind: JobKind::Check, slot: "slot-1".into() });
        s.apply(&Event::Finished {
            job: "c1".into(),
            outcome: Outcome::Vote {
                gate: Gate::Checks,
                revision: "rev1".into(),
                verdict: Verdict::Pass { judged: Judged { base: "b0".into(), head: "h1".into() }, summary: String::new(), backlog: vec![] },
                session: None,
                attachments: vec![],
                spec_hash: None,
            },
            tokens: 0,
        });
        assert_eq!(s.checks_judged(), Some(&Judged { base: "b0".into(), head: "h1".into() }));

        s.apply(&Event::Launched { job: "r1".into(), kind: JobKind::Review, slot: "slot-1".into() });
        s.apply(&Event::Finished {
            job: "r1".into(),
            outcome: Outcome::Vote {
                gate: Gate::Review,
                revision: "rev1".into(),
                verdict: Verdict::Pass { judged: Judged { base: "b0".into(), head: "h1".into() }, summary: "ok".into(), backlog: vec![] },
                session: None,
                attachments: vec![],
                spec_hash: None,
            },
            tokens: 0,
        });
        assert_eq!(s.stage, Stage::Gate { gate: Gate::Player });

        // Stale approval naming another revision is ignored.
        let before = s.clone();
        s.apply(&Event::Approved { revision: "rev0".into() });
        assert_eq!(s, before);

        // Revise with feedback -> new revision has NO votes by construction!
        s.apply(&Event::Granted { tries: 3, answer: Some("tweak copy".into()) });
        assert_eq!(s.stage, Stage::Work);
        s.apply(&Event::Launched { job: "rev2".into(), kind: JobKind::Work, slot: "slot-1".into() });
        s.apply(&Event::Finished { job: "rev2".into(), outcome: rev_outcome(&r, 2, vec![], None), tokens: 0 });
        assert!(s.current_revision().unwrap().votes.is_empty(), "new revision starts with no votes");
        assert_eq!(s.checks_judged(), None);
        assert_eq!(s.stage, Stage::Gate { gate: Gate::Checks });

        // Even after rev2 reaches Player gate, an OK naming rev1 is still ignored; rev2 advances.
        s.apply(&Event::Launched { job: "c2".into(), kind: JobKind::Check, slot: "slot-1".into() });
        s.apply(&Event::Finished {
            job: "c2".into(),
            outcome: Outcome::Vote {
                gate: Gate::Checks,
                revision: "rev2".into(),
                verdict: Verdict::Pass { judged: Judged { base: "b0".into(), head: "h2".into() }, summary: String::new(), backlog: vec![] },
                session: None,
                attachments: vec![],
                spec_hash: None,
            },
            tokens: 0,
        });
        s.apply(&Event::Launched { job: "r2".into(), kind: JobKind::Review, slot: "slot-1".into() });
        s.apply(&Event::Finished {
            job: "r2".into(),
            outcome: Outcome::Vote {
                gate: Gate::Review,
                revision: "rev2".into(),
                verdict: Verdict::Pass { judged: Judged { base: "b0".into(), head: "h2".into() }, summary: "ok2".into(), backlog: vec![] },
                session: None,
                attachments: vec![],
                spec_hash: None,
            },
            tokens: 0,
        });
        s.apply(&Event::Approved { revision: "rev1".into() });
        assert_eq!(s.stage, Stage::Gate { gate: Gate::Player });
        s.apply(&Event::Approved { revision: "rev2".into() });
        assert_eq!(s.stage, Stage::Effect { effect: EffectKind::Merge });
    }

    #[test]
    fn failed_or_lost_apply_goes_to_decide_never_back_to_worker() {
        let r = rules_for(false, false);
        let mut s = TaskState::granted(3);
        s.apply(&Event::Launched { job: "rev1".into(), kind: JobKind::Work, slot: "slot-1".into() });
        s.apply(&Event::Finished { job: "rev1".into(), outcome: rev_outcome(&r, 0, vec![APPLY_SCRIPT.into()], Some(sample_plan())), tokens: 0 });
        s.apply(&Event::Approved { revision: "rev1".into() });
        assert_eq!(s.stage, Stage::Effect { effect: EffectKind::Apply });
        assert_eq!(s.remaining, 2, "plenty of tries left");

        // Failed apply goes directly to Decide even with tries remaining.
        let mut failed = s.clone();
        failed.apply(&Event::Launched { job: "a1".into(), kind: JobKind::Apply, slot: "apply".into() });
        failed.apply(&Event::Finished {
            job: "a1".into(),
            outcome: Outcome::Applied(ApplyResult { revision: "rev1".into(), at: "b".into(), ok: false, output: "SQL error".into(), log: "a1.log".into() }),
            tokens: 0,
        });
        assert!(matches!(&failed.stage, Stage::Decide { reason } if reason.contains("SQL error")), "{:?}", failed.stage);
        assert_eq!(failed.remaining, 2, "no automatic retry");

        let mut stopped = s.clone();
        stopped.apply(&Event::Launched { job: "a1".into(), kind: JobKind::Apply, slot: "apply".into() });
        stopped.apply(&Event::Stopped { tokens: 0 });
        assert!(matches!(&stopped.stage, Stage::Decide { reason } if reason.contains("Inspect")));
        assert_eq!(stopped.next_job(), None);

        let mut lost = s.clone();
        lost.apply(&Event::Launched { job: "a1".into(), kind: JobKind::Apply, slot: "apply".into() });
        lost.apply(&Event::Lost { job: "a1".into(), tokens: 0 });
        assert!(matches!(lost.stage, Stage::Decide { .. }));
    }

    #[test]
    fn after_merge_effect_runs_between_merge_and_apply_and_failure_goes_to_decide() {
        let r = rules_for(false, false);
        let mut s = TaskState::granted(3);
        s.apply(&Event::Launched { job: "rev1".into(), kind: JobKind::Work, slot: "slot-1".into() });
        s.apply(&Event::Finished { job: "rev1".into(), outcome: rev_outcome(&r, 1, vec![APPLY_SCRIPT.into()], Some(sample_plan())), tokens: 0 });
        s.apply(&Event::Launched { job: "c1".into(), kind: JobKind::Check, slot: "slot-1".into() });
        s.apply(&Event::Finished {
            job: "c1".into(),
            outcome: Outcome::Vote {
                gate: Gate::Checks,
                revision: "rev1".into(),
                verdict: Verdict::Pass { judged: Judged { base: "b0".into(), head: "h1".into() }, summary: String::new(), backlog: vec![] },
                session: None,
                attachments: vec![],
                spec_hash: None,
            },
            tokens: 0,
        });
        s.apply(&Event::Approved { revision: "rev1".into() });
        assert_eq!(s.stage, Stage::Effect { effect: EffectKind::Merge });

        let merged = |setup| {
            let mut state = s.clone();
            state.apply(&Event::Launched { job: "m1".into(), kind: JobKind::Merge, slot: "merge".into() });
            let outcome = Outcome::Merged { commit: "m1".into(), contribution: "m1".into(), setup };
            state.apply(&Event::Finished { job: "m1".into(), outcome, tokens: 0 });
            state
        };
        assert_eq!(merged(Setup::default()).stage, Stage::Effect { effect: EffectKind::Apply });
        assert_eq!(merged(Setup { always: true, ..Default::default() }).stage, Stage::Effect { effect: EffectKind::AfterMerge });
        let setup = Setup { always: false, matched: BTreeSet::from([vec!["data/".into()]]) };
        let mut failed = merged(setup.clone());
        assert_eq!(failed.stage, Stage::Effect { effect: EffectKind::AfterMerge });
        failed.apply(&Event::Launched { job: "am1".into(), kind: JobKind::AfterMerge, slot: "after-merge".into() });
        failed.apply(&Event::Finished { job: "am1".into(), outcome: Outcome::AfterMerged { ok: false, output: "bootstrap failed".into(), log: "am1.log".into() }, tokens: 0 });
        assert!(matches!(&failed.stage, Stage::Decide { reason } if reason.contains("bootstrap failed")));
        assert_eq!(failed.current_revision().unwrap().effects.after_merge_ok, Some(false));

        // Grant without answer retries AfterMerge; succeeding advances to Apply.
        failed.apply(&Event::Granted { tries: 3, answer: None });
        assert_eq!(failed.stage, Stage::Effect { effect: EffectKind::AfterMerge });
        assert_eq!(failed.current_revision().unwrap().effects.setup, setup);
        failed.apply(&Event::Launched { job: "am2".into(), kind: JobKind::AfterMerge, slot: "after-merge".into() });
        failed.apply(&Event::Finished { job: "am2".into(), outcome: Outcome::AfterMerged { ok: true, output: "ok".into(), log: "am2.log".into() }, tokens: 0 });
        assert_eq!(failed.stage, Stage::Effect { effect: EffectKind::Apply });
    }

    #[test]
    fn reopening_done_requires_answer_and_clears_prior_cycle() {
        let r = rules_for(false, true);
        let w_sess = Some(Session { worker: "codex".into(), id: "w1".into() });
        let r_sess = Some(Session { worker: "claude".into(), id: "r1".into() });
        let mut s = TaskState::fold(
            &[
                Event::Granted { tries: 3, answer: None },
                Event::Launched { job: "j1".into(), kind: JobKind::Work, slot: "slot-2".into() },
                Event::Finished {
                    job: "j1".into(),
                    outcome: Outcome::Revision(crate::machine::Revision { branch: "orch/test".into(), base: "b".into(), requirements: r, session: w_sess, head: "h1".into(), ahead: 1, diff: DiffStat::default(), summary: "v1".into(), attachments: vec![], outputs: Default::default(), plan: None, spec_hash: None }),
                    tokens: 0,
                },
                Event::Launched { job: "j2".into(), kind: JobKind::Check, slot: "slot-2".into() },
                Event::Finished {
                    job: "j2".into(),
                    outcome: Outcome::Vote {
                        gate: Gate::Checks,
                        revision: "j1".into(),
                        verdict: Verdict::Pass { judged: Judged { base: "b0".into(), head: "h1".into() }, summary: String::new(), backlog: vec![] },
                        session: None,
                        attachments: vec![],
                        spec_hash: None,
                    },
                    tokens: 0,
                },
                Event::Launched { job: "j3".into(), kind: JobKind::Review, slot: "slot-2".into() },
                Event::Finished {
                    job: "j3".into(),
                    outcome: Outcome::Vote {
                        gate: Gate::Review,
                        revision: "j1".into(),
                        verdict: Verdict::Pass { judged: Judged { base: "b0".into(), head: "h1".into() }, summary: "good".into(), backlog: vec!["later".into()] },
                        session: r_sess,
                        attachments: vec![],
                        spec_hash: None,
                    },
                    tokens: 0,
                },
                Event::Launched { job: "j4".into(), kind: JobKind::Merge, slot: "merge".into() },
                Event::Finished { job: "j4".into(), outcome: Outcome::Merged { commit: "m1".into(), contribution: "m1".into(), setup: Default::default() }, tokens: 0 },
            ],
        );
        assert_eq!(s.stage, Stage::Done { landed: Some("m1".into()), applied: None });
        assert!(s.can_grant(None).is_err());
        assert!(s.can_grant(Some("   ")).is_err());
        assert!(s.can_grant(Some("fix empty input")).is_ok());

        let before = s.clone();
        s.apply(&Event::Granted { tries: 3, answer: None });
        s.apply(&Event::Granted { tries: 3, answer: Some(" \t\n ".into()) });
        assert_eq!(s, before);

        s.apply(&Event::Granted { tries: 3, answer: Some("fix empty input".into()) });
        assert_eq!(s.stage, Stage::Work);
        assert_eq!(s.remaining, 2);
        assert_eq!(s.work_reason, WorkReason::Answer);
        assert!(s.revisions.is_empty(), "prior cycle revisions and votes are cleared");
        assert_eq!(s.checks_judged(), None);
        assert_eq!(s.last_review_vote(), None);
        assert!(s.feedback.iter().any(|f| f.contains("m1") && f.contains("reopened")), "{:?}", s.feedback);
        assert_eq!(s.resumable("codex"), Some(("w1", "slot-2")));
        assert_eq!(s.review_resumable("claude"), Some(("r1", "slot-2")));
        assert_eq!(s.last_work_job.as_deref(), Some("j1"));
    }

    #[test]
    fn a_base_break_frees_the_slot_and_a_grant_rechecks_or_hands_the_answer_to_the_worker() {
        let r = rules_for(false, false);
        let mut s = TaskState::granted(3);
        for e in [
            Event::Launched { job: "1".into(), kind: JobKind::Work, slot: "slot-1".into() },
            Event::Finished { job: "1".into(), outcome: rev_outcome(&r, 1, vec![], None), tokens: 0 },
            Event::Launched { job: "2".into(), kind: JobKind::Check, slot: "slot-1".into() },
            Event::Finished { job: "2".into(), outcome: Outcome::BaseBroken { base: "b".into(), report: "x".into(), log: "l".into() }, tokens: 0 },
        ] {
            s.apply(&e);
        }
        assert_eq!(s.slot, None);
        let mut recheck = s.clone();
        recheck.apply(&Event::Granted { tries: 3, answer: None });
        assert_eq!((recheck.stage, recheck.slot), (Stage::Gate { gate: Gate::Checks }, None));
        s.apply(&Event::Granted { tries: 3, answer: Some("drop the shim".into()) });
        assert_eq!(s.stage, Stage::Work);
    }

    #[test]
    fn a_failed_batch_shrinks_until_the_card_merges_alone_and_release_spends_nothing() {
        let mut s = TaskState::granted(3);
        s.slot = Some("slot-1".into());
        s.stage = Stage::Effect { effect: EffectKind::Merge };
        s.apply(&Event::Launched { job: "m".into(), kind: JobKind::Merge, slot: "merge".into() });
        let before = (s.remaining, s.tally.lost);
        s.apply(&Event::Released { job: "m".into() });
        assert_eq!((s.stage.clone(), s.running.clone(), (s.remaining, s.tally.lost)), (Stage::Effect { effect: EffectKind::Merge }, None, before));
        assert_eq!(s.slot.as_deref(), Some("slot-1"));

        let mut sizes = Vec::new();
        for n in 0..3 {
            let job = format!("m{n}");
            s.apply(&Event::Launched { job: job.clone(), kind: JobKind::Merge, slot: "merge".into() });
            let size = s.batch_limit.min(4);
            sizes.push(size);
            s.apply(&Event::Finished { job, outcome: Outcome::MergeFailed { size, report: "r".into(), log: "l".into() }, tokens: 0 });
        }
        assert_eq!(sizes, vec![4, 2, 1]);
        assert_eq!(s.stage, Stage::Work);
        assert_eq!(s.slot.as_deref(), Some("slot-1"));
        assert!(s.holds_slot());
    }

    #[test]
    fn stop_parks_from_anywhere_but_done_and_ignores_late_results() {
        let r = rules_for(false, false);
        let mut s = TaskState::granted(3);
        s.apply(&Event::Launched { job: "1".into(), kind: JobKind::Work, slot: "slot-1".into() });
        s.apply(&Event::Stopped { tokens: 0 });
        assert_eq!(s.stage, Stage::Parked);
        let parked = s.clone();
        s.apply(&Event::Finished { job: "1".into(), outcome: rev_outcome(&r, 1, vec![], None), tokens: 0 });
        assert_eq!(s, parked);

        let mut done = TaskState::granted(3);
        done.stage = Stage::Done { landed: Some("c".into()), applied: None };
        done.apply(&Event::Stopped { tokens: 0 });
        assert!(done.is_done());
        done.apply(&Event::Archived);
        assert!(done.is_done(), "done cards cannot be archived to bypass reopen");
    }

    #[test]
    fn event_tokens_round_trip_and_older_entries_default_to_zero() {
        let old_fin: Event = serde_json::from_str(r#"{"event":"finished","job":"1","outcome":{"outcome":"merged","commit":"abc","contribution":"abc"}}"#).unwrap();
        assert_eq!(old_fin, Event::Finished { job: "1".into(), outcome: Outcome::Merged { commit: "abc".into(), contribution: "abc".into(), setup: Default::default() }, tokens: 0 });
        assert!(!serde_json::to_string(&old_fin).unwrap().contains("tokens"));
        assert!(!serde_json::to_string(&old_fin).unwrap().contains("after_merge"));
        let unconditional: Outcome = serde_json::from_str(r#"{"outcome":"merged","commit":"abc","contribution":"abc","after_merge":true}"#).unwrap();
        assert!(matches!(unconditional, Outcome::Merged { setup, .. } if setup.always && setup.matched.is_empty()));

        let old_lost: Event = serde_json::from_str(r#"{"event":"lost","job":"1"}"#).unwrap();
        assert_eq!(old_lost, Event::Lost { job: "1".into(), tokens: 0 });
        assert!(!serde_json::to_string(&old_lost).unwrap().contains("tokens"));

        let old_stop: Event = serde_json::from_str(r#"{"event":"stopped"}"#).unwrap();
        assert_eq!(old_stop, Event::Stopped { tokens: 0 });
        assert!(!serde_json::to_string(&old_stop).unwrap().contains("tokens"));

        let fin = Event::Finished { job: "1".into(), outcome: Outcome::AgentFailed { session: None, reason: "quota".into() }, tokens: 12_500 };
        assert!(serde_json::to_string(&fin).unwrap().contains(r#""tokens":12500"#));
        let lost = Event::Lost { job: "2".into(), tokens: 34_000 };
        assert!(serde_json::to_string(&lost).unwrap().contains(r#""tokens":34000"#));
        let stop = Event::Stopped { tokens: 56_000 };
        assert!(serde_json::to_string(&stop).unwrap().contains(r#""tokens":56000"#));
    }
}
