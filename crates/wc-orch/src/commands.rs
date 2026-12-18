//! What the player can do to cards, from the CLI or the board, and what they can see.
use crate::{
    agent::kill_tree,
    git,
    machine::{Event, JobKind, TaskState},
    model::{PRIORITIES, Task},
    runner::View,
    store::{FeedLine, SlotLive, Store},
};
use anyhow::{Result, bail};
use serde::Serialize;

/// Reopen a card that waits on the player (decide or parked) with a fresh budget.
pub fn grant(store: &Store, id: &str, answer: Option<String>) -> Result<()> {
    let (_, state) = card(store, id)?;
    if !matches!(state.stage, crate::machine::Stage::Decide { .. } | crate::machine::Stage::Parked) {
        bail!("{id} is not waiting on you");
    }
    store.record(id, Event::Granted { answer })
}

/// Park a card. Its running job's whole process tree dies first, and a worker's uncommitted
/// edits are committed to the branch, so the slot is free and nothing is lost when it is reused.
/// Under the lock, so the job can neither claim itself nor record a result meanwhile.
pub fn stop(store: &Store, id: &str) -> Result<()> {
    let (task, _) = card(store, id)?;
    let policy = store.queue()?.policy;
    store.locked(|| {
        if let Some(r) = store.state(&task, &policy)?.running {
            if let Some(pid) = store.claimed_pid(&r.job) {
                kill_tree(pid);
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

fn check_priority(p: &str) -> Result<()> {
    if !PRIORITIES.contains(&p) {
        bail!("priority must be one of {PRIORITIES:?}");
    }
    Ok(())
}

fn card(store: &Store, id: &str) -> Result<(Task, TaskState)> {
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
    pub hold: Option<String>,
    pub cards: Vec<CardStatus>,
}

#[derive(Serialize)]
pub struct CardStatus {
    pub task: Task,
    pub state: TaskState,
    /// Why the card is not getting the job it needs.
    pub waiting: Option<String>,
    pub live: Option<SlotLive>,
    pub feed: Vec<FeedLine>,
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
            waiting: plan.waiting.remove(&task.id),
            live: state.running.as_ref().and_then(|r| store.slot_live(&r.slot).filter(|l| l.job == r.job)),
            feed: store.feed_tail(&task.id, feed),
            task,
            state,
        })
        .collect();
    Ok(Status { base_branch: view.queue.policy.base_branch, paused, hold, cards })
}
