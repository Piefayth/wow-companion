//! What the player can do to cards, from the CLI or the board, and what they can see.
use crate::{
    agent::kill_tree,
    git,
    machine::{Event, JobKind, Stage, TaskState},
    model::{PRIORITIES, Task, WORKERS},
    runner::View,
    store::{FeedLine, SlotLive, Store},
};
use anyhow::{Result, bail};
use serde::Serialize;

/// Reopen a card that waits on the player (decide or parked) with a fresh budget.
pub fn grant(store: &Store, id: &str, answer: Option<String>) -> Result<()> {
    let (_, state) = card_of(store, id)?;
    if column(&state) != Column::You {
        bail!("{id} is not waiting on you");
    }
    store.record(id, Event::Granted { answer })
}

/// Park a card. Its running job's whole process tree dies first, and a worker's uncommitted
/// edits are committed to the branch, so the slot is free and nothing is lost when it is reused.
/// The other cards of a killed merge batch are released to their next merge.
/// Under the lock, so the job can neither claim itself nor record a result meanwhile.
pub fn stop(store: &Store, id: &str) -> Result<()> {
    let (task, _) = card_of(store, id)?;
    let queue = store.queue()?;
    let policy = &queue.policy;
    store.locked(|| {
        if let Some(r) = store.state(&task, policy)?.running {
            if let Some(pid) = store.claimed_pid(&r.job) {
                kill_tree(pid);
            }
            for other in queue.tasks.iter().filter(|t| t.id != id) {
                if store.state(other, policy)?.running.is_some_and(|o| o.job == r.job) {
                    store.record_holding_lock(&other.id, Event::Released { job: r.job.clone() })?;
                }
            }
            let dir = std::path::Path::new(&policy.pool).join(&r.slot);
            if r.kind == JobKind::Work
                && git::git(&dir, &["symbolic-ref", "-q", "--short", "HEAD"]).is_ok_and(|b| b == task.branch_name())
            {
                git::commit_all(&dir, &format!("WIP: {id} (stopped by the player)"))?;
            }
        }
        store.record_holding_lock(id, Event::Stopped)
    })
}

pub fn enqueue(store: &Store, title: &str, priority: &str, notes: Option<String>) -> Result<String> {
    check_priority(priority)?;
    let mut id = String::new();
    store.edit_queue(|q| {
        let stem: String = title
            .to_lowercase()
            .chars()
            .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
            .collect::<String>()
            .split('-')
            .filter(|w| !w.is_empty())
            .take(6)
            .collect::<Vec<_>>()
            .join("-");
        id = (1..).map(|n| if n == 1 { stem.clone() } else { format!("{stem}-{n}") }).find(|c| q.tasks.iter().all(|t| &t.id != c)).unwrap_or_default();
        q.tasks.push(Task { id: id.clone(), title: title.into(), priority: priority.into(), notes, ..Default::default() });
        Ok(())
    })?;
    Ok(id)
}

pub fn set_priority(store: &Store, id: &str, priority: &str) -> Result<()> {
    check_priority(priority)?;
    store.edit_queue(|q| match q.tasks.iter_mut().find(|t| t.id == id) {
        Some(t) => {
            t.priority = priority.into();
            Ok(())
        }
        None => bail!("no card {id}"),
    })
}

/// Who works a card and who reviews it. `None` keeps a field; an empty model is the CLI's own
/// default, and an empty reviewer means no review. It holds from the card's next job; a new worker
/// starts a fresh session, since only the worker holding a session can resume it.
pub fn assign(store: &Store, id: &str, worker: Option<&str>, model: Option<&str>, reviewer: Option<&str>) -> Result<()> {
    if let Some(w) = worker
        && !WORKERS.contains(&w)
    {
        bail!("worker must be one of {WORKERS:?}");
    }
    let set = |s: &str| Some(s.trim()).filter(|s| !s.is_empty()).map(String::from);
    store.edit_queue(|q| match q.tasks.iter_mut().find(|t| t.id == id) {
        Some(t) => {
            if let Some(w) = worker {
                t.worker = Some(w.into());
            }
            if let Some(m) = model {
                t.model = set(m);
            }
            if let Some(r) = reviewer {
                t.reviewer = set(r);
            }
            Ok(())
        }
        None => bail!("no card {id}"),
    })
}

/// How many worktree slots cards may work in at once (`policy.max_wip`).
pub fn set_slots(store: &Store, slots: usize) -> Result<()> {
    if slots == 0 {
        bail!("slots must be at least 1");
    }
    store.edit_queue(|q| {
        q.policy.max_wip = slots;
        Ok(())
    })
}

fn check_priority(p: &str) -> Result<()> {
    if !PRIORITIES.contains(&p) {
        bail!("priority must be one of {PRIORITIES:?}");
    }
    Ok(())
}

fn card_of(store: &Store, id: &str) -> Result<(Task, TaskState)> {
    let q = store.queue()?;
    let Some(task) = q.tasks.iter().find(|t| t.id == id) else {
        bail!("no card {id}");
    };
    Ok((task.clone(), store.state(task, &q.policy)?))
}

#[derive(Serialize)]
pub struct Status {
    pub base_branch: String,
    pub paused: bool,
    /// Worktree slots cards may work in at once (`set_slots`).
    pub slots: usize,
    /// The workers a card may name.
    pub workers: [&'static str; 3],
    pub hold: Option<String>,
    /// The machine's CPU tickets now; none while no broker runs (nothing is computing).
    pub tickets: Option<Tickets>,
    pub cards: Vec<CardStatus>,
}

#[derive(Serialize)]
pub struct Tickets {
    pub held: u32,
    pub budget: u32,
    pub waiting: usize,
    /// False while memory is short and nothing new starts.
    pub admit: bool,
}

#[derive(Serialize)]
pub struct CardStatus {
    pub task: Task,
    pub state: TaskState,
    /// Where the card belongs on a board: the one rule every view uses.
    pub column: Column,
    /// When its last lifecycle event happened (0 if it has none).
    pub since: u64,
    /// Why the card is not getting the job it needs.
    pub waiting: Option<String>,
    pub live: Option<SlotLive>,
    pub feed: Vec<FeedLine>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Column {
    /// Waiting on the player: decide or parked.
    You,
    /// Never launched (or not since the player reopened it) and not running.
    Queued,
    InFlight,
    Landed,
}

pub fn column(state: &TaskState) -> Column {
    match state.stage {
        Stage::Decide { .. } | Stage::BaseBroken { .. } | Stage::Parked => Column::You,
        Stage::Landed { .. } => Column::Landed,
        Stage::Work if state.slot.is_none() && state.running.is_none() => Column::Queued,
        Stage::Work | Stage::Check | Stage::Review | Stage::Ready => Column::InFlight,
    }
}

pub fn status(store: &Store, hold: Option<String>, feed: usize) -> Result<Status> {
    let view = View::read(store)?;
    let paused = store.paused();
    let mut plan = view.plan(paused, hold.as_deref());
    let cards = view
        .queue
        .tasks
        .into_iter()
        .zip(view.states)
        .map(|(task, state)| CardStatus {
            column: column(&state),
            since: store.journal(&task.id).ok().and_then(|j| j.last().map(|e| e.ts)).unwrap_or(0),
            waiting: plan.waiting.remove(&task.id),
            live: state.running.as_ref().and_then(|r| store.slot_live(&r.slot).filter(|l| l.job == r.job)),
            feed: store.feed_tail(&task.id, feed),
            task,
            state,
        })
        .collect();
    let tickets = wc_tickets::status(&wc_tickets::pipe_name())
        .ok()
        .map(|t| Tickets { held: t.held, budget: t.budget, waiting: t.waiting, admit: t.admit });
    Ok(Status { workers: WORKERS, slots: view.queue.policy.max_wip, base_branch: view.queue.policy.base_branch, paused, hold, tickets, cards })
}

/// Everything about one card, for the board's card view.
#[derive(Serialize)]
pub struct CardDetail {
    pub task: Task,
    /// The written spec, or the one built from the card's fields.
    pub spec: String,
    pub state: TaskState,
    /// Every lifecycle event, oldest first.
    pub journal: Vec<crate::store::Entry>,
    pub feed: Vec<FeedLine>,
}

pub fn card(store: &Store, id: &str) -> Result<CardDetail> {
    let (task, state) = card_of(store, id)?;
    Ok(CardDetail {
        spec: store.spec(&task),
        journal: store.journal(id)?,
        feed: store.feed_tail(id, 200),
        task,
        state,
    })
}

