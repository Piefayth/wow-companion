//! A card's lifecycle: a pure fold over its journal, and the one job it needs next.
//!
//! Termination is structural. Every move that hands the card back to an agent, and every job
//! that dies, spends one try from the card's budget; a move that needs a try when none is left
//! lands in `Decide` for a human. All other moves strictly advance the card (see
//! `tests::every_machine_move_terminates_or_strictly_decreases`), so without a human the card
//! reaches `Landed`, `Delivered`, or `Decide` after a bounded number of jobs.
use crate::model::Deliver;
use serde::{Deserialize, Serialize};

pub type JobId = String;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum JobKind {
    /// The worker agent writes or fixes the branch.
    Work,
    /// The branch is synced with base and must pass the policy's checks.
    Check,
    /// A reviewer agent reads the branch and returns a verdict.
    Review,
    /// The card is merged with others onto base, checked, and landed.
    Merge,
}

/// An agent session: the worker whose CLI holds it, and its id there. Only that worker can
/// resume it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Session {
    pub worker: String,
    pub id: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "outcome", rename_all = "snake_case")]
pub enum Outcome {
    /// The worker ended its turn; everything it wrote is committed at `head`, `summary` keeps its
    /// closing message, `attachments` lists the attachment filenames given to that turn, and
    /// `outputs` lists the relative file paths written to `$WC_ORCH_OUTPUTS`.
    Worked {
        session: Option<Session>,
        head: String,
        #[serde(default, skip_serializing_if = "String::is_empty")]
        summary: String,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        attachments: Vec<String>,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        outputs: Vec<String>,
    },
    /// The agent exited badly (a crash, a refusal for quota, a bad flag).
    AgentFailed { session: Option<Session>, reason: String },
    Passed { base: String, head: String },
    /// A check failed, or the branch conflicts with base. `log` holds the full output.
    Failed { report: String, log: String },
    /// A check failed, and on base at `base` the same check (choosing its work from the card's
    /// change) fails too, or base cannot build its tools: `report` is base's failure.
    BaseBroken { base: String, report: String, log: String },
    Approved {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        session: Option<Session>,
        #[serde(default, skip_serializing_if = "String::is_empty")]
        summary: String,
        #[serde(default)]
        backlog: Vec<String>,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        attachments: Vec<String>,
    },
    MustFix {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        session: Option<Session>,
        #[serde(default, skip_serializing_if = "String::is_empty")]
        summary: String,
        items: Vec<String>,
        #[serde(default)]
        backlog: Vec<String>,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        attachments: Vec<String>,
    },
    /// The reviewer ended without a readable verdict.
    NoVerdict {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        session: Option<Session>,
        text: String,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        attachments: Vec<String>,
    },
    Landed { commit: String },
    /// The merge of a batch of `size` cards failed to merge, check or land.
    MergeFailed { size: usize, report: String, log: String },
}

impl Outcome {
    fn fits(&self, kind: JobKind) -> bool {
        match self {
            Self::Worked { .. } => kind == JobKind::Work,
            Self::AgentFailed { .. } => matches!(kind, JobKind::Work | JobKind::Review),
            Self::Passed { .. } | Self::Failed { .. } | Self::BaseBroken { .. } => kind == JobKind::Check,
            Self::Approved { .. } | Self::MustFix { .. } | Self::NoVerdict { .. } => kind == JobKind::Review,
            Self::Landed { .. } | Self::MergeFailed { .. } => kind == JobKind::Merge,
        }
    }
}

fn is_zero(n: &u64) -> bool {
    *n == 0
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "event", rename_all = "snake_case")]
pub enum Event {
    /// A human opens the card again with a fresh budget, optionally telling the worker something.
    Granted { answer: Option<String> },
    /// A human stops the card; the running job is killed and its result ignored.
    Stopped,
    /// A human archives the card; hidden off the board and auto-deleted after `archive_days`.
    Archived,
    Launched { job: JobId, kind: JobKind, slot: String },
    /// Ignored unless `job` names the running job, so a late or duplicate result changes nothing.
    Finished {
        job: JobId,
        outcome: Outcome,
        #[serde(default, skip_serializing_if = "is_zero")]
        tokens: u64,
    },
    /// The running job's process is gone without a result.
    Lost { job: JobId },
    /// The player stopped another card of this card's merge batch, which killed the job: the card
    /// waits for its next merge with nothing spent.
    Released { job: JobId },
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(tag = "stage", rename_all = "snake_case")]
pub enum Stage {
    Work,
    Check,
    Review,
    Ready,
    Landed { commit: String },
    /// Player-delivered card whose latest Work job wrote outputs in `$WC_ORCH_OUTPUTS`; holds no
    /// slot, and accepts `Granted` (revise) or `Archived` (dismiss).
    Delivered,
    Decide { reason: String },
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

/// Counts of everything the card has done, for the board.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct Tally {
    pub work: u32,
    pub checks: u32,
    pub failed_checks: u32,
    pub reviews: u32,
    pub merges: u32,
    pub lost: u32,
    pub grants: u32,
    pub tokens: u64,
}

/// One agent role's session memory on a card (shared by worker and reviewer): which session lives
/// in which slot, how many player answers it has heard, and which attachments it has seen.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct SessionMemory {
    pub session: Option<(Session, String)>,
    pub told: usize,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub seen_attachments: Vec<String>,
}

impl SessionMemory {
    fn remember(&mut self, session: &Option<Session>, slot: &Option<String>) {
        if let (Some(s), Some(slot)) = (session, slot) {
            if self.session.as_ref().is_some_and(|(old, _)| old != s) {
                self.seen_attachments.clear();
            }
            self.session = Some((s.clone(), slot.clone()));
        }
    }

    fn record_turn(&mut self, session: &Option<Session>, slot: &Option<String>, told: usize, attachments: &[String]) {
        self.told = told;
        self.remember(session, slot);
        for name in attachments {
            if !self.seen_attachments.contains(name) {
                self.seen_attachments.push(name.clone());
            }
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
    /// The slot whose worktree the card is using while in Work, Check or Review; any free slot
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
    /// Base and head of the last passing check.
    pub passed: Option<(String, String)>,
    /// Head the reviewer last approved.
    pub approved: Option<String>,
    /// Head the reviewer last reviewed (approved or must_fix), so follow-up reviews inspect only
    /// what changed since then.
    pub reviewed_head: Option<String>,
    /// `must_fix` items from the most recent `MustFix` review (cleared once approved).
    pub last_must_fix: Vec<String>,
    /// Why the card is in (or last entered) `Stage::Work`.
    pub work_reason: WorkReason,
    /// The latest completed Work job, used to seed the next Work job's `$WC_ORCH_OUTPUTS`.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_work_job: Option<JobId>,
    /// Most cards this card may be merged with; halves on each failed batch.
    pub batch_limit: usize,
    pub backlog: Vec<String>,
    pub tally: Tally,
}

/// Fixed for a card while its journal is folded.
#[derive(Debug, Clone, Copy)]
pub struct Rules {
    pub tries: u32,
    pub max_batch: usize,
    pub review: bool,
    pub deliver: Deliver,
}

impl TaskState {
    /// A card with no journal: waiting for its first work job, which costs its first try.
    pub fn new(rules: Rules) -> Self {
        Self {
            stage: Stage::Work,
            remaining: rules.tries.max(1) - 1,
            running: None,
            slot: None,
            worker_session: SessionMemory::default(),
            review_session: SessionMemory::default(),
            feedback: Vec::new(),
            answers: Vec::new(),
            passed: None,
            approved: None,
            reviewed_head: None,
            last_must_fix: Vec::new(),
            work_reason: WorkReason::Implement,
            last_work_job: None,
            batch_limit: rules.max_batch.max(1),
            backlog: Vec::new(),
            tally: Tally::default(),
        }
    }

    pub fn fold<'a>(rules: Rules, events: impl IntoIterator<Item = &'a Event>) -> Self {
        let mut s = Self::new(rules);
        for e in events {
            s.apply(rules, e);
        }
        s
    }

    /// The job this card needs next, if it needs one and none is running.
    pub fn next_job(&self) -> Option<JobKind> {
        if self.running.is_some() {
            return None;
        }
        match self.stage {
            Stage::Work => Some(JobKind::Work),
            Stage::Check => Some(JobKind::Check),
            Stage::Review => Some(JobKind::Review),
            Stage::Ready => Some(JobKind::Merge),
            Stage::Landed { .. }
            | Stage::Delivered
            | Stage::Decide { .. }
            | Stage::BaseBroken { .. }
            | Stage::Parked
            | Stage::Archived => None,
        }
    }

    /// True while the card owns its slot's worktree.
    pub fn holds_slot(&self) -> bool {
        self.slot.is_some() && matches!(self.stage, Stage::Work | Stage::Check | Stage::Review)
    }

    pub fn is_landed(&self) -> bool {
        matches!(self.stage, Stage::Landed { .. })
    }

    /// True when `Event::Granted` reopens the card with a fresh budget.
    pub fn can_grant(&self) -> bool {
        matches!(
            self.stage,
            Stage::Decide { .. } | Stage::BaseBroken { .. } | Stage::Parked | Stage::Archived | Stage::Delivered
        )
    }

    pub fn apply(&mut self, rules: Rules, event: &Event) {
        match event {
            Event::Granted { answer } => {
                if !self.can_grant() {
                    return;
                }
                self.tally.grants += 1;
                self.remaining = rules.tries.max(1) - 1;
                self.batch_limit = rules.max_batch.max(1);
                let answered = answer.as_deref().map(str::trim).filter(|a| !a.is_empty());
                self.answers.extend(answered.map(String::from));
                if answered.is_some() {
                    self.work_reason = WorkReason::Answer;
                }
                // A base break was never the worker's fault: the card goes straight back to its
                // checks, unless the player told the worker something.
                let recheck = matches!(self.stage, Stage::BaseBroken { .. }) && answered.is_none();
                self.stage = if recheck { Stage::Check } else { Stage::Work };
            }
            Event::Stopped => {
                if self.is_landed() {
                    return;
                }
                self.running = None;
                self.slot = None;
                self.stage = Stage::Parked;
            }
            Event::Archived => {
                if self.is_landed() {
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
                if *kind != JobKind::Merge {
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
                }
            }
            Event::Lost { job } => {
                let Some(kind) = self.take_running(job) else {
                    return;
                };
                self.tally.lost += 1;
                let stage = self.stage.clone();
                self.spend(stage, format!("The {kind:?} job died without a result."));
                if kind == JobKind::Work {
                    self.work_reason = WorkReason::Retry;
                    self.feedback.push("Your previous run was lost before it finished; continue the task.".into());
                }
            }
            Event::Released { job } => {
                self.take_running(job);
            }
            Event::Finished { job, outcome, tokens } => {
                let Some(kind) = self.take_running(job) else {
                    return;
                };
                if !outcome.fits(kind) {
                    self.tally.lost += 1;
                    let stage = self.stage.clone();
                    self.spend(stage, format!("The {kind:?} job reported an outcome for another kind of job."));
                    return;
                }
                self.tally.tokens = self.tally.tokens.saturating_add(*tokens);
                self.finish(rules, job, outcome);
            }
        }
    }

    fn take_running(&mut self, job: &str) -> Option<JobKind> {
        if self.running.as_ref().is_none_or(|r| r.job != job) {
            return None;
        }
        self.running.take().map(|r| r.kind)
    }

    fn finish(&mut self, rules: Rules, job: &str, outcome: &Outcome) {
        match outcome {
            Outcome::Worked { session, attachments, outputs, .. } => {
                // Only a turn that ended surely read its prompt; a lost or failed one hears the
                // answers and sees the attachments again.
                self.worker_session.record_turn(session, &self.slot, self.answers.len(), attachments);
                self.last_work_job = Some(job.to_string());
                match rules.deliver {
                    Deliver::Base => self.stage = Stage::Check,
                    Deliver::Player if outputs.is_empty() => {
                        self.work_reason = WorkReason::Retry;
                        self.feedback.push("You delivered nothing in $WC_ORCH_OUTPUTS.".into());
                        self.spend(Stage::Work, "You delivered nothing in $WC_ORCH_OUTPUTS and no tries are left.".into());
                    }
                    Deliver::Player => {
                        self.slot = None;
                        self.stage = Stage::Delivered;
                    }
                }
            }
            Outcome::AgentFailed { session, reason } => {
                let stage = self.stage.clone();
                if stage == Stage::Work {
                    self.worker_session.remember(session, &self.slot);
                    self.work_reason = WorkReason::Retry;
                    self.feedback.push(format!("Your previous run ended early: {reason}"));
                } else if stage == Stage::Review {
                    self.review_session.remember(session, &self.slot);
                }
                self.spend(stage, format!("The agent run ended early: {reason}"));
            }
            Outcome::Passed { base, head } => {
                self.passed = Some((base.clone(), head.clone()));
                // Reaching review is progress, so it is free; only a review that sends the card
                // back (or gives no verdict) spends a try.
                if rules.review && self.approved.as_deref() != Some(head.as_str()) {
                    self.stage = Stage::Review;
                } else {
                    self.ready(rules);
                }
            }
            Outcome::Failed { report, log } => {
                self.tally.failed_checks += 1;
                self.work_reason = WorkReason::FixChecks;
                self.feedback.push(format!("The checks failed (full output: {log}):\n{report}"));
                self.spend(Stage::Work, format!("Checks failed and no tries are left:\n{report}"));
            }
            Outcome::BaseBroken { base, report, log } => {
                self.tally.failed_checks += 1;
                self.slot = None;
                self.stage = Stage::BaseBroken { base: base.clone(), report: format!("{report}\n(full output: {log})") };
            }
            Outcome::Approved { session, backlog, attachments, .. } => {
                self.review_session.record_turn(session, &self.slot, self.answers.len(), attachments);
                let head = self.passed.as_ref().map(|(_, head)| head.clone());
                self.approved = head.clone();
                self.reviewed_head = head;
                self.last_must_fix.clear();
                self.backlog.extend(backlog.iter().cloned());
                self.ready(rules);
            }
            Outcome::MustFix { session, items, backlog, attachments, .. } => {
                self.review_session.record_turn(session, &self.slot, self.answers.len(), attachments);
                self.reviewed_head = self.passed.as_ref().map(|(_, head)| head.clone());
                self.last_must_fix = items.clone();
                self.backlog.extend(backlog.iter().cloned());
                self.work_reason = WorkReason::FixReview;
                let list = items.iter().map(|i| format!("- {i}")).collect::<Vec<_>>().join("\n");
                self.feedback.push(format!("The reviewer requires these fixes:\n{list}"));
                self.spend(Stage::Work, format!("The reviewer requires fixes and no tries are left:\n{list}"));
            }
            Outcome::NoVerdict { session, attachments, .. } => {
                self.review_session.record_turn(session, &self.slot, self.answers.len(), attachments);
                self.spend(Stage::Review, "The reviewer gave no verdict and no tries are left.".into());
            }
            Outcome::Landed { commit } => {
                self.slot = None;
                self.stage = Stage::Landed { commit: commit.clone() };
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
        }
    }

    fn ready(&mut self, rules: Rules) {
        self.slot = None;
        self.batch_limit = rules.max_batch.max(1);
        self.stage = Stage::Ready;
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

    /// The reviewer session `reviewer` can resume and the slot it lives in.
    pub fn review_resumable(&self, reviewer: &str) -> Option<(&str, &str)> {
        self.review_session.resumable(reviewer)
    }

    /// Move to `stage` at the cost of one try, or to `Decide` with `reason` when none is left.
    fn spend(&mut self, stage: Stage, reason: String) {
        if self.remaining == 0 {
            self.slot = None;
            self.stage = Stage::Decide { reason };
            return;
        }
        self.remaining -= 1;
        if stage == Stage::Ready {
            self.slot = None;
        }
        self.stage = stage;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const RULES: Rules = Rules { tries: 3, max_batch: 4, review: true, deliver: Deliver::Base };
    const PLAYER_RULES: Rules = Rules { tries: 3, max_batch: 4, review: true, deliver: Deliver::Player };

    fn rank(s: &TaskState) -> Option<(u32, u8, usize, u8)> {
        let stage = match s.stage {
            Stage::Work => 4,
            Stage::Check => 3,
            Stage::Review => 2,
            Stage::Ready => 1,
            Stage::Landed { .. }
            | Stage::Delivered
            | Stage::Decide { .. }
            | Stage::BaseBroken { .. }
            | Stage::Parked
            | Stage::Archived => return None,
        };
        Some((s.remaining, stage, s.batch_limit, u8::from(s.running.is_none())))
    }

    fn outcomes(kind: JobKind) -> Vec<Outcome> {
        let s = || Some(Session { worker: "codex".into(), id: "sess".into() });
        match kind {
            JobKind::Work => vec![
                Outcome::Worked { session: s(), head: "h1".into(), summary: String::new(), attachments: vec![], outputs: vec![] },
                Outcome::Worked {
                    session: s(),
                    head: "h1".into(),
                    summary: String::new(),
                    attachments: vec![],
                    outputs: vec!["report.md".into()],
                },
                Outcome::AgentFailed { session: s(), reason: "quota".into() },
            ],
            JobKind::Check => vec![
                Outcome::Passed { base: "b".into(), head: "h1".into() },
                Outcome::Failed { report: "x".into(), log: "l".into() },
                Outcome::BaseBroken { base: "b".into(), report: "x".into(), log: "l".into() },
            ],
            JobKind::Review => vec![
                Outcome::Approved { session: s(), summary: String::new(), backlog: vec![], attachments: vec![] },
                Outcome::MustFix { session: s(), summary: String::new(), items: vec!["fix".into()], backlog: vec![], attachments: vec![] },
                Outcome::NoVerdict { session: s(), text: "?".into(), attachments: vec![] },
                Outcome::AgentFailed { session: None, reason: "crash".into() },
            ],
            JobKind::Merge => {
                let mut v = vec![Outcome::Landed { commit: "c".into() }];
                for size in 1..=4 {
                    v.push(Outcome::MergeFailed { size, report: "x".into(), log: "l".into() });
                }
                v
            }
        }
    }

    /// Every state a card can be in without a human: each stage, budget, batch limit, running or
    /// not, with or without an approval of the head under check.
    fn all_states() -> Vec<TaskState> {
        let mut out = Vec::new();
        for stage in [Stage::Work, Stage::Check, Stage::Review, Stage::Ready] {
            for remaining in 0..RULES.tries {
                for batch_limit in 1..=RULES.max_batch {
                    for running in [false, true] {
                        for approved in [None, Some("h1".to_string())] {
                            let mut s = TaskState::new(RULES);
                            s.stage = stage.clone();
                            s.remaining = remaining;
                            s.batch_limit = batch_limit;
                            s.approved = approved;
                            s.slot = Some("slot-1".into());
                            if running {
                                let kind = s.next_job().unwrap();
                                s.running = Some(Running { job: "j".into(), kind, slot: "slot-1".into() });
                            }
                            out.push(s);
                        }
                    }
                }
            }
        }
        out
    }

    /// Every event the engine itself can produce for a state (humans excluded).
    fn machine_events(s: &TaskState) -> Vec<Event> {
        match &s.running {
            None => vec![Event::Launched { job: "j".into(), kind: s.next_job().unwrap(), slot: "slot-1".into() }],
            Some(r) => {
                let mut v = vec![Event::Lost { job: "j".into() }];
                for kind in [JobKind::Work, JobKind::Check, JobKind::Review, JobKind::Merge] {
                    for outcome in outcomes(kind) {
                        let _ = r;
                        v.push(Event::Finished { job: "j".into(), outcome, tokens: 0 });
                    }
                }
                v
            }
        }
    }

    #[test]
    fn every_machine_move_terminates_or_strictly_decreases() {
        let mut moves = 0;
        for rules in [RULES, PLAYER_RULES] {
            for s in all_states() {
                let before = rank(&s).unwrap();
                for e in machine_events(&s) {
                    let mut t = s.clone();
                    t.apply(rules, &e);
                    moves += 1;
                    if let Some(after) = rank(&t) {
                        assert!(
                            after < before,
                            "{rules:?} {e:?} took {:?} {before:?} to {:?} {after:?}",
                            s.stage,
                            t.stage
                        );
                    }
                }
            }
        }
        assert!(moves > 2000);
    }

    #[test]
    fn results_for_other_jobs_change_nothing() {
        for s in all_states() {
            for e in [
                Event::Finished { job: "other".into(), outcome: Outcome::Landed { commit: "c".into() }, tokens: 0 },
                Event::Lost { job: "other".into() },
            ] {
                let mut t = s.clone();
                t.apply(RULES, &e);
                assert_eq!(t, s);
            }
        }
    }

    #[test]
    fn a_job_is_launched_only_for_what_the_card_needs() {
        for s in all_states().into_iter().filter(|s| s.running.is_none()) {
            for kind in [JobKind::Work, JobKind::Check, JobKind::Review, JobKind::Merge] {
                let mut t = s.clone();
                t.apply(RULES, &Event::Launched { job: "j".into(), kind, slot: "slot-1".into() });
                assert_eq!(t.running.is_some(), s.next_job() == Some(kind));
            }
        }
    }

    /// Walk every outcome sequence from a fresh card and count jobs: the bound below is reached
    /// only if each try is followed by a check, a review and a full batch bisection.
    #[test]
    fn a_card_runs_a_bounded_number_of_jobs_on_every_path() {
        type Key = (u8, u32, usize, bool);
        fn key(s: &TaskState) -> Key {
            (rank(s).map_or(0, |r| r.1), s.remaining, s.batch_limit, s.approved.is_some())
        }
        /// Most jobs any path from `s` runs before the card leaves the machine's hands.
        fn walk(rules: Rules, s: &TaskState, memo: &mut std::collections::HashMap<Key, u32>) -> u32 {
            let Some(kind) = s.next_job() else {
                return 0;
            };
            if let Some(&w) = memo.get(&key(s)) {
                return w;
            }
            let mut launched = s.clone();
            launched.apply(rules, &Event::Launched { job: "j".into(), kind, slot: "slot-1".into() });
            let mut ends: Vec<Event> = outcomes(kind)
                .into_iter()
                .map(|outcome| Event::Finished { job: "j".into(), outcome, tokens: 0 })
                .collect();
            ends.push(Event::Lost { job: "j".into() });
            let mut worst = 0;
            for e in ends {
                let mut t = launched.clone();
                t.apply(rules, &e);
                worst = worst.max(1 + walk(rules, &t, memo));
            }
            memo.insert(key(s), worst);
            worst
        }
        let worst = walk(RULES, &TaskState::new(RULES), &mut std::collections::HashMap::new());
        let per_try = 3 + RULES.max_batch.ilog2() + 1;
        assert!(worst <= RULES.tries * per_try, "worst path ran {worst} jobs");
        assert!(worst >= RULES.tries);

        let player_worst = walk(PLAYER_RULES, &TaskState::new(PLAYER_RULES), &mut std::collections::HashMap::new());
        assert_eq!(player_worst, PLAYER_RULES.tries, "player cards only ever run Work jobs");
    }

    #[test]
    fn the_happy_path_lands_with_one_try() {
        let r = Rules { tries: 1, max_batch: 4, review: true, deliver: Deliver::Base };
        let ev = [
            Event::Launched { job: "1".into(), kind: JobKind::Work, slot: "slot-2".into() },
            Event::Finished { job: "1".into(), outcome: Outcome::Worked { session: Some(Session { worker: "agy".into(), id: "s".into() }), head: "h".into(), summary: String::new(), attachments: vec![], outputs: vec![] }, tokens: 0 },
            Event::Launched { job: "2".into(), kind: JobKind::Check, slot: "slot-2".into() },
            Event::Finished { job: "2".into(), outcome: Outcome::Passed { base: "b".into(), head: "h".into() }, tokens: 0 },
        ];
        let mut s = TaskState::fold(r, &ev);
        assert_eq!(s.stage, Stage::Review, "a green card reaches review even on its last try");
        assert_eq!(s.remaining, 0);
        assert_eq!(s.resumable("agy"), Some(("s", "slot-2")));
        assert_eq!(s.resumable("codex"), None, "a session is its own worker's");
        for e in [
            Event::Launched { job: "3".into(), kind: JobKind::Review, slot: "slot-2".into() },
            Event::Finished { job: "3".into(), outcome: Outcome::Approved { session: None, summary: String::new(), backlog: vec!["later".into()], attachments: vec![] }, tokens: 0 },
            Event::Launched { job: "4".into(), kind: JobKind::Merge, slot: "merge".into() },
            Event::Finished { job: "4".into(), outcome: Outcome::Landed { commit: "c".into() }, tokens: 0 },
        ] {
            s.apply(r, &e);
        }
        assert_eq!(s.stage, Stage::Landed { commit: "c".into() });
        assert_eq!(s.backlog, vec!["later".to_string()]);
        assert!(!s.holds_slot());
    }

    #[test]
    fn failures_reach_the_worker_once_and_the_answer_reopens_the_card() {
        let r = Rules { tries: 2, max_batch: 4, review: false, deliver: Deliver::Base };
        let mut s = TaskState::new(r);
        for e in [
            Event::Launched { job: "1".into(), kind: JobKind::Work, slot: "slot-1".into() },
            Event::Finished { job: "1".into(), outcome: Outcome::Worked { session: None, head: "h".into(), summary: String::new(), attachments: vec![], outputs: vec![] }, tokens: 0 },
            Event::Launched { job: "2".into(), kind: JobKind::Check, slot: "slot-1".into() },
            Event::Finished { job: "2".into(), outcome: Outcome::Failed { report: "boom".into(), log: "L".into() }, tokens: 0 },
        ] {
            s.apply(r, &e);
        }
        assert_eq!(s.stage, Stage::Work);
        assert!(s.feedback[0].contains("boom"));
        s.apply(r, &Event::Launched { job: "3".into(), kind: JobKind::Work, slot: "slot-1".into() });
        assert!(s.feedback.is_empty());
        s.apply(r, &Event::Lost { job: "3".into() });
        assert!(matches!(s.stage, Stage::Decide { .. }));
        assert!(!s.holds_slot());

        s.apply(r, &Event::Granted { answer: Some("use the cache".into()) });
        assert_eq!(s.stage, Stage::Work);
        assert_eq!(s.remaining, 1);
        assert_eq!(s.feedback.len(), 1);
        assert_eq!(s.answers_for(true), ["use the cache"]);

        s.apply(r, &Event::Granted { answer: Some("ignored while working".into()) });
        s.apply(r, &Event::Launched { job: "4".into(), kind: JobKind::Work, slot: "slot-1".into() });
        assert_eq!(s.answers_for(true), ["use the cache"], "until a turn ends, the answer is still unheard");
        s.apply(r, &Event::Finished { job: "4".into(), outcome: Outcome::Worked { session: None, head: "h".into(), summary: String::new(), attachments: vec![], outputs: vec![] }, tokens: 0 });
        assert!(s.answers_for(true).is_empty(), "a resumed worker hears an answer once");
        assert_eq!(s.answers_for(false), ["use the cache"], "a new session hears every answer");
    }

    #[test]
    fn a_base_break_frees_the_slot_and_a_grant_rechecks_or_hands_the_answer_to_the_worker() {
        let r = Rules { tries: 3, max_batch: 4, review: false, deliver: Deliver::Base };
        let mut s = TaskState::new(r);
        for e in [
            Event::Launched { job: "1".into(), kind: JobKind::Work, slot: "slot-1".into() },
            Event::Finished { job: "1".into(), outcome: Outcome::Worked { session: None, head: "h".into(), summary: String::new(), attachments: vec![], outputs: vec![] }, tokens: 0 },
            Event::Launched { job: "2".into(), kind: JobKind::Check, slot: "slot-1".into() },
            Event::Finished { job: "2".into(), outcome: Outcome::BaseBroken { base: "b".into(), report: "x".into(), log: "l".into() }, tokens: 0 },
        ] {
            s.apply(r, &e);
        }
        assert_eq!(s.slot, None, "another card may use the worktree while base is broken");
        let mut recheck = s.clone();
        recheck.apply(r, &Event::Granted { answer: None });
        assert_eq!((recheck.stage, recheck.slot), (Stage::Check, None));
        s.apply(r, &Event::Granted { answer: Some("drop the shim".into()) });
        assert_eq!(s.stage, Stage::Work, "the worker must hear the answer");
        s.apply(r, &Event::Launched { job: "3".into(), kind: JobKind::Check, slot: "slot-2".into() });
        assert_eq!(s.running, None);
    }

    #[test]
    fn a_released_merge_spends_nothing() {
        let mut s = TaskState::new(RULES);
        s.stage = Stage::Ready;
        s.apply(RULES, &Event::Launched { job: "m".into(), kind: JobKind::Merge, slot: "merge".into() });
        let before = (s.remaining, s.tally.lost);
        s.apply(RULES, &Event::Released { job: "m".into() });
        assert_eq!((s.stage.clone(), s.running.clone(), (s.remaining, s.tally.lost)), (Stage::Ready, None, before));
    }

    #[test]
    fn a_failed_batch_shrinks_until_the_card_merges_alone() {
        let r = Rules { tries: 2, max_batch: 4, review: false, deliver: Deliver::Base };
        let mut s = TaskState::new(r);
        s.stage = Stage::Ready;
        let mut sizes = Vec::new();
        for n in 0..3 {
            let job = format!("m{n}");
            s.apply(r, &Event::Launched { job: job.clone(), kind: JobKind::Merge, slot: "merge".into() });
            let size = s.batch_limit;
            sizes.push(size);
            s.apply(r, &Event::Finished { job, outcome: Outcome::MergeFailed { size, report: "r".into(), log: "l".into() }, tokens: 0 });
        }
        assert_eq!(sizes, vec![4, 2, 1]);
        assert_eq!(s.stage, Stage::Work);
    }

    #[test]
    fn stop_parks_from_anywhere_but_landed_and_ignores_the_late_result() {
        let mut s = TaskState::new(RULES);
        s.apply(RULES, &Event::Launched { job: "1".into(), kind: JobKind::Work, slot: "slot-1".into() });
        s.apply(RULES, &Event::Stopped);
        assert_eq!(s.stage, Stage::Parked);
        let parked = s.clone();
        s.apply(RULES, &Event::Finished { job: "1".into(), outcome: Outcome::Worked { session: None, head: "h".into(), summary: String::new(), attachments: vec![], outputs: vec![] }, tokens: 0 });
        assert_eq!(s, parked);
        s.apply(RULES, &Event::Granted { answer: None });
        assert_eq!(s.stage, Stage::Work);
    }

    #[test]
    fn older_journal_outcomes_without_summary_still_deserialize() {
        let worked: Outcome = serde_json::from_str(r#"{"outcome":"worked","session":null,"head":"abc"}"#).unwrap();
        assert_eq!(worked, Outcome::Worked { session: None, head: "abc".into(), summary: String::new(), attachments: vec![], outputs: vec![] });
        let approved: Outcome = serde_json::from_str(r#"{"outcome":"approved","backlog":[]}"#).unwrap();
        assert_eq!(approved, Outcome::Approved { session: None, summary: String::new(), backlog: vec![], attachments: vec![] });
        let must_fix: Outcome = serde_json::from_str(r#"{"outcome":"must_fix","items":["x"]}"#).unwrap();
        assert_eq!(must_fix, Outcome::MustFix { session: None, summary: String::new(), items: vec!["x".into()], backlog: vec![], attachments: vec![] });
    }

    #[test]
    fn attachments_reach_a_session_once_and_reset_when_the_session_changes() {
        let r = Rules { tries: 3, max_batch: 4, review: false, deliver: Deliver::Base };
        let mut s = TaskState::new(r);
        let first = vec!["01-a.png".to_string()];
        assert_eq!(s.attachments_for(&first, false), vec!["01-a.png"]);
        s.apply(r, &Event::Launched { job: "1".into(), kind: JobKind::Work, slot: "slot-1".into() });
        s.apply(
            r,
            &Event::Finished {
                job: "1".into(),
                outcome: Outcome::Worked {
                    session: Some(Session { worker: "codex".into(), id: "s1".into() }),
                    head: "h1".into(),
                    summary: String::new(),
                    attachments: first.clone(),
                    outputs: vec![],
                },
                tokens: 0,
            },
        );
        assert!(s.attachments_for(&first, true).is_empty(), "resumed session does not re-send seen images");
        let two = vec!["01-a.png".to_string(), "02-b.png".to_string()];
        assert_eq!(s.attachments_for(&two, true), vec!["02-b.png"], "resumed session sees newly added images");
        assert_eq!(s.attachments_for(&two, false), vec!["01-a.png", "02-b.png"], "a fresh session sees all images");
        // Switching to a new session that fails mid-turn clears the old session's seen list.
        s.apply(r, &Event::Launched { job: "2".into(), kind: JobKind::Check, slot: "slot-1".into() });
        s.apply(r, &Event::Finished { job: "2".into(), outcome: Outcome::Failed { report: "x".into(), log: "l".into() }, tokens: 0 });
        s.apply(r, &Event::Launched { job: "3".into(), kind: JobKind::Work, slot: "slot-1".into() });
        s.apply(
            r,
            &Event::Finished {
                job: "3".into(),
                outcome: Outcome::AgentFailed {
                    session: Some(Session { worker: "claude".into(), id: "s2".into() }),
                    reason: "interrupted".into(),
                },
                tokens: 0,
            },
        );
        assert_eq!(s.attachments_for(&two, true), vec!["01-a.png", "02-b.png"]);
    }

    #[test]
    fn work_reason_tracks_every_transition_into_work() {
        let r = Rules { tries: 6, max_batch: 1, review: true, deliver: Deliver::Base };
        let mut s = TaskState::new(r);
        assert_eq!(s.work_reason, WorkReason::Implement);

        // Lost work -> Retry
        s.apply(r, &Event::Launched { job: "w1".into(), kind: JobKind::Work, slot: "slot-1".into() });
        s.apply(r, &Event::Lost { job: "w1".into() });
        assert_eq!(s.work_reason, WorkReason::Retry);

        // Failed check -> FixChecks
        s.apply(r, &Event::Launched { job: "w2".into(), kind: JobKind::Work, slot: "slot-1".into() });
        s.apply(r, &Event::Finished { job: "w2".into(), outcome: Outcome::Worked { session: None, head: "h1".into(), summary: String::new(), attachments: vec![], outputs: vec![] }, tokens: 0 });
        s.apply(r, &Event::Launched { job: "c1".into(), kind: JobKind::Check, slot: "slot-1".into() });
        s.apply(r, &Event::Finished { job: "c1".into(), outcome: Outcome::Failed { report: "fail".into(), log: "l".into() }, tokens: 0 });
        assert_eq!(s.work_reason, WorkReason::FixChecks);

        // MustFix review -> FixReview
        s.apply(r, &Event::Launched { job: "w3".into(), kind: JobKind::Work, slot: "slot-1".into() });
        s.apply(r, &Event::Finished { job: "w3".into(), outcome: Outcome::Worked { session: None, head: "h2".into(), summary: String::new(), attachments: vec![], outputs: vec![] }, tokens: 0 });
        s.apply(r, &Event::Launched { job: "c2".into(), kind: JobKind::Check, slot: "slot-1".into() });
        s.apply(r, &Event::Finished { job: "c2".into(), outcome: Outcome::Passed { base: "b".into(), head: "h2".into() }, tokens: 0 });
        s.apply(r, &Event::Launched { job: "r1".into(), kind: JobKind::Review, slot: "slot-1".into() });
        s.apply(r, &Event::Finished { job: "r1".into(), outcome: Outcome::MustFix { session: None, summary: String::new(), items: vec!["fix".into()], backlog: vec![], attachments: vec![] }, tokens: 0 });
        assert_eq!(s.work_reason, WorkReason::FixReview);

        // Plain grant after stop preserves prior reason; answered grant sets Answer.
        s.apply(r, &Event::Stopped);
        s.apply(r, &Event::Granted { answer: None });
        assert_eq!(s.work_reason, WorkReason::FixReview);
        s.apply(r, &Event::Stopped);
        s.apply(r, &Event::Granted { answer: Some("do x".into()) });
        assert_eq!(s.work_reason, WorkReason::Answer);

        // Solo merge failure -> FixMerge
        s.stage = Stage::Ready;
        s.apply(r, &Event::Launched { job: "m1".into(), kind: JobKind::Merge, slot: "merge".into() });
        s.apply(r, &Event::Finished { job: "m1".into(), outcome: Outcome::MergeFailed { size: 1, report: "conflict".into(), log: "l".into() }, tokens: 0 });
        assert_eq!(s.work_reason, WorkReason::FixMerge);
    }

    #[test]
    fn tally_tokens_sums_finished_agent_runs_and_skips_zero_in_json() {
        let old: Event = serde_json::from_str(r#"{"event":"finished","job":"1","outcome":{"outcome":"landed","commit":"abc"}}"#).unwrap();
        assert_eq!(old, Event::Finished { job: "1".into(), outcome: Outcome::Landed { commit: "abc".into() }, tokens: 0 });
        assert!(!serde_json::to_string(&old).unwrap().contains("tokens"));

        let with_tok = Event::Finished { job: "1".into(), outcome: Outcome::AgentFailed { session: None, reason: "quota".into() }, tokens: 12_500 };
        assert!(serde_json::to_string(&with_tok).unwrap().contains(r#""tokens":12500"#));

        let r = Rules { tries: 4, max_batch: 1, review: true, deliver: Deliver::Base };
        let ev = [
            Event::Launched { job: "w1".into(), kind: JobKind::Work, slot: "slot-1".into() },
            Event::Finished { job: "w1".into(), outcome: Outcome::AgentFailed { session: None, reason: "quota".into() }, tokens: 12_500 },
            // Stale duplicate for w1 must not double-count.
            Event::Finished { job: "w1".into(), outcome: Outcome::AgentFailed { session: None, reason: "quota".into() }, tokens: 12_500 },
            Event::Launched { job: "w2".into(), kind: JobKind::Work, slot: "slot-1".into() },
            Event::Finished { job: "w2".into(), outcome: Outcome::Worked { session: None, head: "h".into(), summary: String::new(), attachments: vec![], outputs: vec![] }, tokens: 800_000 },
            Event::Launched { job: "c1".into(), kind: JobKind::Check, slot: "slot-1".into() },
            Event::Finished { job: "c1".into(), outcome: Outcome::Passed { base: "b".into(), head: "h".into() }, tokens: 0 },
            Event::Launched { job: "r1".into(), kind: JobKind::Review, slot: "slot-1".into() },
            Event::Finished { job: "r1".into(), outcome: Outcome::Approved { session: None, summary: String::new(), backlog: vec![], attachments: vec![] }, tokens: 55_000 },
            Event::Launched { job: "m1".into(), kind: JobKind::Merge, slot: "merge".into() },
            Event::Finished { job: "m1".into(), outcome: Outcome::Landed { commit: "abc".into() }, tokens: 0 },
        ];
        let s = TaskState::fold(r, &ev);
        assert_eq!(s.tally.tokens, 867_500);
    }

    #[test]
    fn player_delivery_reaches_delivered_and_supports_revise_and_archive() {
        let r = Rules { tries: 2, max_batch: 4, review: true, deliver: Deliver::Player };
        let mut s = TaskState::new(r);
        let sess = Some(Session { worker: "agy".into(), id: "s1".into() });
        s.apply(r, &Event::Launched { job: "j1".into(), kind: JobKind::Work, slot: "slot-2".into() });
        s.apply(
            r,
            &Event::Finished {
                job: "j1".into(),
                outcome: Outcome::Worked {
                    session: sess.clone(),
                    head: "h1".into(),
                    summary: "Wrote report".into(),
                    attachments: vec![],
                    outputs: vec!["report.md".into()],
                },
                tokens: 0,
            },
        );
        assert_eq!(s.stage, Stage::Delivered);
        assert!(!s.holds_slot(), "Delivered holds no slot");
        assert_eq!(s.next_job(), None);
        assert_eq!(s.last_work_job.as_deref(), Some("j1"));
        assert_eq!(s.resumable("agy"), Some(("s1", "slot-2")));
        assert!(s.can_grant());

        // Revise is a Granted event with an answer: fresh budget, Work stage, same session.
        s.apply(r, &Event::Granted { answer: Some("expand section 2".into()) });
        assert_eq!(s.stage, Stage::Work);
        assert_eq!(s.remaining, 1);
        assert_eq!(s.work_reason, WorkReason::Answer);
        assert_eq!(s.answers_for(true), ["expand section 2"]);
        assert_eq!(s.resumable("agy"), Some(("s1", "slot-2")));

        // Deliver again, then dismiss via Archived.
        s.apply(r, &Event::Launched { job: "j2".into(), kind: JobKind::Work, slot: "slot-2".into() });
        s.apply(
            r,
            &Event::Finished {
                job: "j2".into(),
                outcome: Outcome::Worked {
                    session: sess,
                    head: "h1".into(),
                    summary: "Updated report".into(),
                    attachments: vec![],
                    outputs: vec!["report.md".into()],
                },
                tokens: 0,
            },
        );
        assert_eq!(s.stage, Stage::Delivered);
        assert_eq!(s.last_work_job.as_deref(), Some("j2"));
        s.apply(r, &Event::Archived);
        assert_eq!(s.stage, Stage::Archived);
    }

    #[test]
    fn player_delivery_spends_on_empty_outputs_until_decide() {
        let r = Rules { tries: 2, max_batch: 4, review: false, deliver: Deliver::Player };
        let mut s = TaskState::new(r);
        assert_eq!(s.remaining, 1);

        // First empty turn spends a try and feeds back the $WC_ORCH_OUTPUTS message.
        s.apply(r, &Event::Launched { job: "j1".into(), kind: JobKind::Work, slot: "slot-1".into() });
        s.apply(
            r,
            &Event::Finished {
                job: "j1".into(),
                outcome: Outcome::Worked {
                    session: Some(Session { worker: "codex".into(), id: "s1".into() }),
                    head: "h1".into(),
                    summary: "forgot to write files".into(),
                    attachments: vec![],
                    outputs: vec![],
                },
                tokens: 0,
            },
        );
        assert_eq!(s.stage, Stage::Work);
        assert_eq!(s.remaining, 0);
        assert_eq!(s.work_reason, WorkReason::Retry);
        assert!(s.feedback[0].to_lowercase().contains("you delivered nothing in $wc_orch_outputs"), "{:?}", s.feedback);

        // Second empty turn exhausts budget and lands in Decide.
        s.apply(r, &Event::Launched { job: "j2".into(), kind: JobKind::Work, slot: "slot-1".into() });
        s.apply(
            r,
            &Event::Finished {
                job: "j2".into(),
                outcome: Outcome::Worked { session: None, head: "h1".into(), summary: String::new(), attachments: vec![], outputs: vec![] },
                tokens: 0,
            },
        );
        assert!(matches!(&s.stage, Stage::Decide { reason } if reason.contains("$WC_ORCH_OUTPUTS")), "{:?}", s.stage);
        assert!(!s.holds_slot());
    }
}
