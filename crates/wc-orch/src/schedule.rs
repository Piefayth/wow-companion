//! Which jobs start now, and why every other card waits: one pure function, so the board's
//! reasons and the launches can never disagree.
use crate::{
    machine::{JobKind, TaskState},
    model::{Policy, Task, agents},
};
use std::collections::BTreeMap;

pub const MERGE_SLOT: &str = "merge";

pub struct Card<'a> {
    pub task: &'a Task,
    pub state: &'a TaskState,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Launch {
    pub kind: JobKind,
    /// One card, or the batch for a merge, highest priority first.
    pub tasks: Vec<String>,
    pub slot: String,
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Plan {
    pub launches: Vec<Launch>,
    /// Why each card that needs a job is not getting one now.
    pub waiting: BTreeMap<String, String>,
}

pub fn slot_names(policy: &Policy) -> Vec<String> {
    (1..=policy.max_wip.max(1)).map(|i| format!("slot-{i}")).collect()
}

/// Unlanded blockers holding `card` back; a card already holding its slot continues.
pub fn unmet_blockers<'a>(card: &'a Card<'a>, cards: &[Card<'a>]) -> Vec<&'a str> {
    if card.state.holds_slot() {
        return Vec::new();
    }
    card.task
        .depends_on
        .iter()
        .map(String::as_str)
        .filter(|d| !cards.iter().any(|o| o.task.id == *d && o.state.is_landed()))
        .collect()
}

/// `cards` in queue order. `hold` names a resource shortage that stops every new launch.
pub fn plan(cards: &[Card], policy: &Policy, paused: bool, hold: Option<&str>) -> Plan {
    let mut out = Plan::default();
    let mut order: Vec<usize> = (0..cards.len()).collect();
    order.sort_by_key(|&i| (cards[i].task.rank(), i));

    let pending: Vec<usize> = order.iter().copied().filter(|&i| cards[i].state.next_job().is_some()).collect();
    let stop = if paused { Some("paused") } else { hold };
    if let Some(why) = stop {
        for &i in &pending {
            out.waiting.insert(cards[i].task.id.clone(), why.to_string());
        }
        return out;
    }

    let mut free_slots: Vec<String> = slot_names(policy);
    let mut lanes: BTreeMap<&str, &str> = BTreeMap::new();
    let mut merging = false;
    for c in cards {
        if c.state.holds_slot() {
            free_slots.retain(|s| Some(s) != c.state.slot.as_ref());
            if let Some(l) = c.task.lane.as_deref() {
                lanes.insert(l, &c.task.id);
            }
        }
        merging |= c.state.running.as_ref().is_some_and(|r| r.kind == JobKind::Merge);
    }

    // Compute is not rationed here: every compile, test and check takes CPU tickets while it
    // runs (wc-tickets), so a card in its slot starts its next job at once.
    let mut ready: Vec<usize> = Vec::new();
    for &i in &pending {
        let c = &cards[i];
        let id = c.task.id.clone();
        let one = |kind, slot: &str| Launch { kind, tasks: vec![id.clone()], slot: slot.to_string() };
        let next = c.state.next_job().expect("pending");
        let agent = match next {
            JobKind::Work => Some(c.task.worker()),
            JobKind::Review => c.task.roles.reviewer.as_deref(),
            JobKind::Check | JobKind::Merge => None,
        };
        if let Some(a) = agent
            && agent_catalog::find(a).is_none()
        {
            out.waiting.insert(id, format!("unknown agent {a:?}; agents are {:?}", agents()));
            continue;
        }
        let missing = unmet_blockers(c, cards);
        match next {
            _ if c.state.holds_slot() => out.launches.push(one(next, c.state.slot.as_deref().unwrap_or_default())),
            _ if !missing.is_empty() => {
                out.waiting.insert(id, format!("waiting on {}", missing.join(", ")));
            }
            JobKind::Merge => ready.push(i),
            // A card without a worktree (new, reopened, or rechecked after a base break) takes a free one.
            _ => {
                let lane = c.task.lane.as_deref();
                let why = if let Some(holder) = lane.and_then(|l| lanes.get(l)) {
                    Some(format!("lane {} is used by {holder}", lane.unwrap_or_default()))
                } else if free_slots.is_empty() {
                    Some("all slots busy".to_string())
                } else {
                    None
                };
                if let Some(why) = why {
                    out.waiting.insert(id, why);
                    continue;
                }
                let at = c
                    .state
                    .resumable(c.task.worker())
                    .and_then(|(_, s)| free_slots.iter().position(|f| f == s))
                    .unwrap_or(0);
                let slot = free_slots.remove(at);
                if let Some(l) = lane {
                    lanes.insert(l, &c.task.id);
                }
                out.launches.push(one(next, &slot));
            }
        }
    }

    // One merge at a time: it owns the merge worktree and is the only writer of base.
    if merging {
        for &i in &ready {
            out.waiting.insert(cards[i].task.id.clone(), "next merge".into());
        }
    } else if !ready.is_empty() {
        let mut cap = policy.max_batch.max(1);
        let mut batch = Vec::new();
        for &i in &ready {
            let limit = cap.min(cards[i].state.batch_limit);
            if batch.len() < limit {
                cap = limit;
                batch.push(i);
            }
        }
        for &i in &ready {
            if !batch.contains(&i) {
                out.waiting.insert(cards[i].task.id.clone(), "next merge".into());
            }
        }
        let tasks = batch.iter().map(|&i| cards[i].task.id.clone()).collect();
        out.launches.push(Launch { kind: JobKind::Merge, tasks, slot: MERGE_SLOT.into() });
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::machine::{Rules, Running, Stage};

    const R: Rules = Rules { tries: 4, max_batch: 4, review: false, deliver: crate::model::Deliver::Base };

    fn task(id: &str, prio: &str) -> Task {
        Task { id: id.into(), title: id.into(), priority: prio.into(), ..Default::default() }
    }

    fn at(stage: Stage, slot: Option<&str>) -> TaskState {
        let mut s = TaskState::new(R);
        s.stage = stage;
        s.slot = slot.map(String::from);
        s
    }

    fn policy(max_wip: usize) -> Policy {
        Policy { max_wip, ..Policy::default() }
    }

    fn run(tasks: &[Task], states: &[TaskState], p: &Policy) -> Plan {
        let cards: Vec<Card> = tasks.iter().zip(states).map(|(task, state)| Card { task, state }).collect();
        plan(&cards, p, false, None)
    }

    fn launched(plan: &Plan) -> Vec<(JobKind, String, String)> {
        plan.launches.iter().map(|l| (l.kind, l.tasks.join("+"), l.slot.clone())).collect()
    }

    #[test]
    fn higher_priority_cards_claim_slots_first_and_lower_fill_the_rest() {
        let tasks = [task("p4", "P4"), task("p2", "P2"), task("p3", "P3"), task("p1", "P1"), task("a", "P0"), task("pre", "P0-PRE")];
        let states = vec![TaskState::new(R); tasks.len()];
        let plan = run(&tasks, &states, &policy(5));
        assert_eq!(
            launched(&plan),
            vec![
                (JobKind::Work, "pre".into(), "slot-1".into()),
                (JobKind::Work, "a".into(), "slot-2".into()),
                (JobKind::Work, "p1".into(), "slot-3".into()),
                (JobKind::Work, "p2".into(), "slot-4".into()),
                (JobKind::Work, "p3".into(), "slot-5".into()),
            ]
        );
        assert_eq!(plan.waiting["p4"], "all slots busy");
    }

    #[test]
    fn deps_hold_a_card_without_blocking_other_slots() {
        let mut blocked = task("a", "P0");
        blocked.depends_on = vec!["zzz".into()];
        let tasks = [task("p1", "P1"), blocked];
        let states = [TaskState::new(R), TaskState::new(R)];
        let plan = run(&tasks, &states, &policy(4));
        assert_eq!(launched(&plan), vec![(JobKind::Work, "p1".into(), "slot-1".into())]);
        assert_eq!(plan.waiting["a"], "waiting on zzz");
    }

    #[test]
    fn a_ready_card_waits_for_an_unlanded_blocker_before_merging() {
        let mut blocked = task("a", "P0");
        blocked.depends_on = vec!["b".into()];
        let tasks = [blocked, task("b", "P1")];
        let plan = run(&tasks, &[at(Stage::Ready, None), TaskState::new(R)], &policy(4));
        assert_eq!(launched(&plan), vec![(JobKind::Work, "b".into(), "slot-1".into())]);
        assert_eq!(plan.waiting["a"], "waiting on b");

        let landed_b = at(Stage::Landed { commit: "abc".into() }, None);
        let plan = run(&tasks, &[at(Stage::Ready, None), landed_b], &policy(4));
        assert_eq!(launched(&plan), vec![(JobKind::Merge, "a".into(), MERGE_SLOT.into())]);
        assert!(plan.waiting.is_empty());
    }

    #[test]
    fn lanes_and_slots_bound_new_work() {
        let mut a = task("a", "P1");
        a.lane = Some("x".into());
        let mut b = task("b", "P1");
        b.lane = Some("x".into());
        let tasks = [a, b, task("c", "P1"), task("d", "P1")];
        let states = [TaskState::new(R), TaskState::new(R), TaskState::new(R), TaskState::new(R)];
        let plan = run(&tasks, &states, &policy(2));
        assert_eq!(launched(&plan).len(), 2);
        assert_eq!(plan.waiting["b"], "lane x is used by a");
        assert_eq!(plan.waiting["d"], "all slots busy");
    }

    #[test]
    fn a_card_returns_to_the_slot_holding_its_agent_session() {
        let mut s = TaskState::new(R);
        s.worker_session.session = Some((crate::machine::Session { worker: "codex".into(), id: "sess".into() }, "slot-3".into()));
        let plan = run(&[task("a", "P1")], &[s], &policy(4));
        assert_eq!(launched(&plan), vec![(JobKind::Work, "a".into(), "slot-3".into())]);
    }

    #[test]
    fn every_card_in_its_slot_starts_its_next_job_at_once() {
        // Compute is bounded by CPU tickets, not here: four checks and a review start together.
        let tasks = [task("low", "P2"), task("hi", "P0"), task("mid", "P1"), task("rev", "P1"), task("more", "P1")];
        let states = [
            at(Stage::Check, Some("slot-1")),
            at(Stage::Check, Some("slot-2")),
            at(Stage::Check, Some("slot-3")),
            at(Stage::Review, Some("slot-4")),
            at(Stage::Check, Some("slot-5")),
        ];
        let plan = run(&tasks, &states, &policy(5));
        assert_eq!(plan.launches.len(), 5);
        assert!(plan.waiting.is_empty());
    }

    #[test]
    fn a_recheck_without_a_worktree_takes_a_free_slot_never_a_busy_one() {
        let tasks = [task("busy", "P1"), task("granted", "P1")];
        let mut busy = at(Stage::Work, Some("slot-1"));
        busy.running = Some(Running { job: "j".into(), kind: JobKind::Work, slot: "slot-1".into() });
        let states = [busy, at(Stage::Check, None)];
        let plan = run(&tasks, &states, &policy(1));
        assert!(plan.launches.is_empty());
        assert_eq!(plan.waiting["granted"], "all slots busy");
        assert_eq!(launched(&run(&tasks, &states, &policy(2))), vec![(JobKind::Check, "granted".into(), "slot-2".into())]);
    }

    #[test]
    fn a_card_naming_an_unknown_agent_waits_and_says_why() {
        let mut neon = task("n", "P1");
        neon.roles.worker = Some("agy".into());
        neon.roles.model = Some("gemini-4-neon-high".into());
        let mut typo = task("t", "P1");
        typo.roles.worker = Some("gemini".into());
        // Its review is next and its reviewer names a model, not an agent.
        let mut review = task("r", "P1");
        review.roles.reviewer = Some("opus".into());
        let tasks = [neon, typo, review];
        let plan = run(&tasks, &[TaskState::new(R), TaskState::new(R), at(Stage::Review, Some("slot-2"))], &policy(4));
        assert_eq!(launched(&plan), vec![(JobKind::Work, "n".into(), "slot-1".into())]);
        assert!(plan.waiting["t"].starts_with("unknown agent \"gemini\""));
        assert!(plan.waiting["r"].starts_with("unknown agent \"opus\""));
    }

    #[test]
    fn a_merge_batch_respects_every_member_limit_and_one_merge_runs_at_a_time() {
        let tasks = [task("a", "P1"), task("b", "P0"), task("c", "P1"), task("d", "P1")];
        let mut c = at(Stage::Ready, None);
        c.batch_limit = 2;
        let states = [at(Stage::Ready, None), at(Stage::Ready, None), c, at(Stage::Ready, None)];
        let plan = run(&tasks, &states, &policy(4));
        assert_eq!(launched(&plan), vec![(JobKind::Merge, "b+a+d".into(), MERGE_SLOT.into())]);
        assert_eq!(plan.waiting["c"], "next merge");

        let mut m = at(Stage::Ready, None);
        m.running = Some(Running { job: "m".into(), kind: JobKind::Merge, slot: MERGE_SLOT.into() });
        let plan = run(&tasks[..2], &[m, at(Stage::Ready, None)], &policy(4));
        assert!(plan.launches.is_empty());
        assert_eq!(plan.waiting["b"], "next merge");
    }

    #[test]
    fn slot_holders_continue_and_pause_or_hold_stop_everything_new() {
        let tasks = [task("a", "P1"), task("b", "P1")];
        let states = [at(Stage::Work, Some("slot-1")), at(Stage::Review, Some("slot-2"))];
        let plan = run(&tasks, &states, &policy(2));
        assert_eq!(
            launched(&plan),
            vec![(JobKind::Work, "a".into(), "slot-1".into()), (JobKind::Review, "b".into(), "slot-2".into())]
        );
        let cards: Vec<Card> = tasks.iter().zip(&states).map(|(task, state)| Card { task, state }).collect();
        let held = plan_held(&cards);
        assert!(held.launches.is_empty());
        assert_eq!(held.waiting["a"], "low RAM");
    }

    fn plan_held(cards: &[Card]) -> Plan {
        plan(cards, &policy(2), false, Some("low RAM"))
    }
}
