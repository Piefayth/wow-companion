//! Which jobs start now, and why every other card waits: one pure function, so the board's
//! reasons and the launches can never disagree.
use crate::{
    machine::{JobKind, Stage, TaskState},
    model::{Policy, Task, agents},
};
use std::collections::BTreeMap;

pub const MERGE_SLOT: &str = "merge";
pub const AFTER_MERGE_SLOT: &str = "after-merge";
pub const APPLY_SLOT: &str = "apply";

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

/// Unfinished blockers holding `card` back; a card already holding its slot, done, or archived is not blocked.
pub fn unmet_blockers<'a>(card: &'a Card<'a>, cards: &[Card<'a>]) -> Vec<&'a str> {
    if card.state.holds_slot() || card.state.is_done() || card.state.stage == Stage::Archived {
        return Vec::new();
    }
    card.task
        .depends_on
        .iter()
        .map(String::as_str)
        .filter(|d| !cards.iter().any(|o| o.task.id == *d && o.state.is_done()))
        .collect()
}

/// Open cards currently held back by `card` (exact inverse of `unmet_blockers` for cards in the queue).
pub fn blocking<'a>(card: &Card<'a>, cards: &'a [Card<'a>]) -> Vec<&'a str> {
    if card.state.is_done() || card.state.stage == Stage::Archived {
        return Vec::new();
    }
    cards
        .iter()
        .filter(|o| o.task.id != card.task.id && unmet_blockers(o, cards).contains(&card.task.id.as_str()))
        .map(|o| o.task.id.as_str())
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

    // One owner per slot. Two cards' journals can both claim one slot (a card kept its slot
    // through a merge after another card had been given it); the card with a job running in the
    // slot keeps it, else the first in queue order, and the other takes a free slot like a new card.
    let running_in = |i: usize, s: &str| cards[i].state.running.as_ref().is_some_and(|r| r.slot == s);
    let mut owner: BTreeMap<&str, usize> = BTreeMap::new();
    for &i in &order {
        let Some(s) = cards[i].state.slot.as_deref().filter(|_| cards[i].state.holds_slot()) else { continue };
        match owner.get(s) {
            Some(&o) if running_in(o, s) || !running_in(i, s) => {}
            _ => {
                owner.insert(s, i);
            }
        }
    }
    let holds = |i: usize| cards[i].state.slot.as_deref().is_some_and(|s| owner.get(s) == Some(&i));
    let mut free_slots: Vec<String> = slot_names(policy);
    let mut lanes: BTreeMap<&str, &str> = BTreeMap::new();
    let mut main_busy = false;
    for (i, c) in cards.iter().enumerate() {
        if holds(i) {
            free_slots.retain(|s| Some(s) != c.state.slot.as_ref());
            if let Some(l) = c.task.lane.as_deref() {
                lanes.insert(l, &c.task.id);
            }
        }
        main_busy |= c
            .state
            .running
            .as_ref()
            .is_some_and(|r| matches!(r.kind, JobKind::Merge | JobKind::AfterMerge | JobKind::Apply));
    }

    // Compute is not rationed here: every compile, test and check takes CPU tickets while it
    // runs (wc-tickets), so a card in its slot starts its next job at once.
    let mut ready_merge: Vec<usize> = Vec::new();
    let mut ready_after_merge: Vec<usize> = Vec::new();
    let mut ready_apply: Vec<usize> = Vec::new();
    for &i in &pending {
        let c = &cards[i];
        let id = c.task.id.clone();
        let one = |kind, slot: &str| Launch { kind, tasks: vec![id.clone()], slot: slot.to_string() };
        let next = c.state.next_job().expect("pending");
        let agent = match next {
            JobKind::Work => Some(c.task.worker()),
            JobKind::Review => c.task.roles.reviewer.as_deref(),
            JobKind::Check | JobKind::Merge | JobKind::AfterMerge | JobKind::Apply => None,
        };
        if let Some(a) = agent
            && agent_catalog::find(a).is_none()
        {
            out.waiting.insert(id, format!("unknown agent {a:?}; agents are {:?}", agents()));
            continue;
        }
        let missing = unmet_blockers(c, cards);
        match next {
            _ if !missing.is_empty() => {
                out.waiting.insert(id, format!("waiting on {}", missing.join(", ")));
            }
            JobKind::Merge => ready_merge.push(i),
            JobKind::AfterMerge => ready_after_merge.push(i),
            JobKind::Apply => ready_apply.push(i),
            _ if holds(i) => out.launches.push(one(next, c.state.slot.as_deref().unwrap_or_default())),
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

    // One main-checkout effect at a time: AfterMerge (batched) → Apply → Merge, so after-merge
    // commands always finish on the landed commit before any Apply runs or a new Merge starts.
    if main_busy {
        for &i in &ready_after_merge {
            out.waiting.insert(cards[i].task.id.clone(), "waiting for main checkout".into());
        }
        for &i in &ready_apply {
            out.waiting.insert(cards[i].task.id.clone(), "waiting for main checkout".into());
        }
        for &i in &ready_merge {
            out.waiting.insert(cards[i].task.id.clone(), "next merge".into());
        }
    } else if !ready_after_merge.is_empty() {
        let tasks = ready_after_merge.iter().map(|&i| cards[i].task.id.clone()).collect();
        out.launches.push(Launch { kind: JobKind::AfterMerge, tasks, slot: AFTER_MERGE_SLOT.into() });
        for &i in &ready_apply {
            out.waiting.insert(cards[i].task.id.clone(), "waiting for post-land setup".into());
        }
        for &i in &ready_merge {
            out.waiting.insert(cards[i].task.id.clone(), "waiting for post-land setup".into());
        }
    } else if !ready_apply.is_empty() {
        let first = ready_apply[0];
        out.launches.push(Launch {
            kind: JobKind::Apply,
            tasks: vec![cards[first].task.id.clone()],
            slot: APPLY_SLOT.into(),
        });
        for &i in &ready_apply[1..] {
            out.waiting.insert(cards[i].task.id.clone(), "next apply".into());
        }
        for &i in &ready_merge {
            out.waiting.insert(cards[i].task.id.clone(), "waiting for apply".into());
        }
    } else if !ready_merge.is_empty() {
        let mut cap = policy.max_batch.max(1);
        let mut batch = Vec::new();
        for &i in &ready_merge {
            let limit = cap.min(cards[i].state.batch_limit);
            if batch.len() < limit {
                cap = limit;
                batch.push(i);
            }
        }
        for &i in &ready_merge {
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
    use crate::{
        machine::{EffectKind, Rules, Running, Stage},
        model::Gate,
    };

    fn default_rules() -> Rules {
        Rules { tries: 4, max_batch: 4, has_reviewer: false, player: false }
    }

    fn task(id: &str, prio: &str) -> Task {
        Task { id: id.into(), title: id.into(), priority: prio.into(), ..Default::default() }
    }

    fn at(stage: Stage, slot: Option<&str>) -> TaskState {
        let mut s = TaskState::new(&default_rules());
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
    fn a_slot_two_cards_claim_stays_with_the_one_running_in_it() {
        // 2026-12-19: battle-masters kept slot-3 through a failed merge after prove-snapshot had
        // been given it, then was launched into slot-3 while prove-snapshot's checks ran there.
        let tasks = [task("checking", "P1"), task("back-to-work", "P1")];
        let mut checking = at(Stage::Gate { gate: Gate::Checks }, Some("slot-1"));
        checking.running = Some(Running { job: "j1".into(), kind: JobKind::Check, slot: "slot-1".into() });
        let back = at(Stage::Work, Some("slot-1"));
        let plan = run(&tasks, &[checking, back], &policy(2));
        assert_eq!(launched(&plan), vec![(JobKind::Work, "back-to-work".into(), "slot-2".into())]);
        // With no free slot it waits rather than share.
        let mut checking = at(Stage::Gate { gate: Gate::Checks }, Some("slot-1"));
        checking.running = Some(Running { job: "j1".into(), kind: JobKind::Check, slot: "slot-1".into() });
        let plan = run(&tasks, &[checking, at(Stage::Work, Some("slot-1"))], &policy(1));
        assert!(launched(&plan).is_empty());
        assert_eq!(plan.waiting["back-to-work"], "all slots busy");
    }

    #[test]
    fn higher_priority_cards_claim_slots_first_and_lower_fill_the_rest() {
        let r = default_rules();
        let tasks = [task("p4", "P4"), task("p2", "P2"), task("p3", "P3"), task("p1", "P1"), task("a", "P0"), task("pre", "P0-PRE")];
        let states = vec![TaskState::new(&r); tasks.len()];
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
        let r = default_rules();
        let mut blocked = task("a", "P0");
        blocked.depends_on = vec!["zzz".into()];
        let tasks = [task("p1", "P1"), blocked];
        let states = [TaskState::new(&r), TaskState::new(&r)];
        let plan = run(&tasks, &states, &policy(4));
        assert_eq!(launched(&plan), vec![(JobKind::Work, "p1".into(), "slot-1".into())]);
        assert_eq!(plan.waiting["a"], "waiting on zzz");
    }

    #[test]
    fn a_ready_card_waits_for_an_unfinished_blocker_before_merging() {
        let r = default_rules();
        let mut blocked = task("a", "P0");
        blocked.depends_on = vec!["b".into()];
        let tasks = [blocked, task("b", "P1")];
        let merge_stage = Stage::Effect { effect: EffectKind::Merge };
        let plan = run(&tasks, &[at(merge_stage.clone(), None), TaskState::new(&r)], &policy(4));
        assert_eq!(launched(&plan), vec![(JobKind::Work, "b".into(), "slot-1".into())]);
        assert_eq!(plan.waiting["a"], "waiting on b");

        let done_b = at(Stage::Done { landed: Some("abc".into()), applied: None }, None);
        let plan = run(&tasks, &[at(merge_stage, None), done_b], &policy(4));
        assert_eq!(launched(&plan), vec![(JobKind::Merge, "a".into(), MERGE_SLOT.into())]);
        assert!(plan.waiting.is_empty());
    }

    #[test]
    fn lanes_and_slots_bound_new_work() {
        let r = default_rules();
        let mut a = task("a", "P1");
        a.lane = Some("x".into());
        let mut b = task("b", "P1");
        b.lane = Some("x".into());
        let tasks = [a, b, task("c", "P1"), task("d", "P1")];
        let states = [TaskState::new(&r), TaskState::new(&r), TaskState::new(&r), TaskState::new(&r)];
        let plan = run(&tasks, &states, &policy(2));
        assert_eq!(launched(&plan).len(), 2);
        assert_eq!(plan.waiting["b"], "lane x is used by a");
        assert_eq!(plan.waiting["d"], "all slots busy");
    }

    #[test]
    fn a_card_returns_to_the_slot_holding_its_agent_session() {
        let mut s = TaskState::new(&default_rules());
        s.worker_session.session = Some((crate::machine::Session { worker: "codex".into(), id: "sess".into() }, "slot-3".into()));
        let plan = run(&[task("a", "P1")], &[s], &policy(4));
        assert_eq!(launched(&plan), vec![(JobKind::Work, "a".into(), "slot-3".into())]);
    }

    #[test]
    fn every_card_in_its_slot_starts_its_next_job_at_once() {
        let tasks = [task("low", "P2"), task("hi", "P0"), task("mid", "P1"), task("rev", "P1"), task("more", "P1")];
        let states = [
            at(Stage::Gate { gate: Gate::Checks }, Some("slot-1")),
            at(Stage::Gate { gate: Gate::Checks }, Some("slot-2")),
            at(Stage::Gate { gate: Gate::Checks }, Some("slot-3")),
            at(Stage::Gate { gate: Gate::Review }, Some("slot-4")),
            at(Stage::Gate { gate: Gate::Checks }, Some("slot-5")),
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
        let states = [busy, at(Stage::Gate { gate: Gate::Checks }, None)];
        let plan = run(&tasks, &states, &policy(1));
        assert!(plan.launches.is_empty());
        assert_eq!(plan.waiting["granted"], "all slots busy");
        assert_eq!(launched(&run(&tasks, &states, &policy(2))), vec![(JobKind::Check, "granted".into(), "slot-2".into())]);
    }

    #[test]
    fn a_card_naming_an_unknown_agent_waits_and_says_why() {
        let r = default_rules();
        let mut neon = task("n", "P1");
        neon.roles.worker = Some("agy".into());
        neon.roles.model = Some("gemini-4-neon-high".into());
        let mut typo = task("t", "P1");
        typo.roles.worker = Some("gemini".into());
        let mut review = task("r", "P1");
        review.roles.reviewer = Some("opus".into());
        let tasks = [neon, typo, review];
        let plan = run(&tasks, &[TaskState::new(&r), TaskState::new(&r), at(Stage::Gate { gate: Gate::Review }, Some("slot-2"))], &policy(4));
        assert_eq!(launched(&plan), vec![(JobKind::Work, "n".into(), "slot-1".into())]);
        assert!(plan.waiting["t"].starts_with("unknown agent \"gemini\""));
        assert!(plan.waiting["r"].starts_with("unknown agent \"opus\""));
    }

    #[test]
    fn a_merge_batch_respects_every_member_limit_and_effects_serialize_on_main() {
        let m = || at(Stage::Effect { effect: EffectKind::Merge }, None);
        let am = || at(Stage::Effect { effect: EffectKind::AfterMerge }, None);
        let a = || at(Stage::Effect { effect: EffectKind::Apply }, None);
        let tasks = [task("a", "P1"), task("b", "P0"), task("c", "P1"), task("d", "P1")];
        let mut c = m();
        c.batch_limit = 2;
        let states = [m(), m(), c, m()];
        let plan = run(&tasks, &states, &policy(4));
        assert_eq!(launched(&plan), vec![(JobKind::Merge, "b+a+d".into(), MERGE_SLOT.into())]);
        assert_eq!(plan.waiting["c"], "next merge");

        // AfterMerge batches all pending cards and runs before Apply and new Merges.
        let plan = run(&tasks, &[m(), am(), a(), am()], &policy(4));
        assert_eq!(launched(&plan), vec![(JobKind::AfterMerge, "b+d".into(), AFTER_MERGE_SLOT.into())]);
        assert_eq!(plan.waiting["a"], "waiting for post-land setup");
        assert_eq!(plan.waiting["c"], "waiting for post-land setup");

        // Apply takes priority over starting a new Merge and runs one at a time.
        let plan = run(&tasks[..2], &[m(), a()], &policy(4));
        assert_eq!(launched(&plan), vec![(JobKind::Apply, "b".into(), APPLY_SLOT.into())]);
        assert_eq!(plan.waiting["a"], "waiting for apply");

        let mut running_m = m();
        running_m.running = Some(Running { job: "m".into(), kind: JobKind::Merge, slot: MERGE_SLOT.into() });
        let plan = run(&tasks[..2], &[running_m, a()], &policy(4));
        assert!(plan.launches.is_empty());
        assert_eq!(plan.waiting["b"], "waiting for main checkout");
    }

    #[test]
    fn slot_holders_continue_and_pause_or_hold_stop_everything_new() {
        let tasks = [task("a", "P1"), task("b", "P1")];
        let states = [at(Stage::Work, Some("slot-1")), at(Stage::Gate { gate: Gate::Review }, Some("slot-2"))];
        let plan = run(&tasks, &states, &policy(2));
        assert_eq!(
            launched(&plan),
            vec![(JobKind::Work, "a".into(), "slot-1".into()), (JobKind::Review, "b".into(), "slot-2".into())]
        );
        let cards: Vec<Card> = tasks.iter().zip(&states).map(|(task, state)| Card { task, state }).collect();
        let held = super::plan(&cards, &policy(2), false, Some("low RAM"));
        assert!(held.launches.is_empty());
        assert_eq!(held.waiting["a"], "low RAM");
    }

    #[test]
    fn a_merging_card_keeps_its_slot_until_done_so_lower_priority_work_cannot_jump_dependents() {
        let r = default_rules();
        let blocker = task("a", "P0");
        let mut dependent = task("b", "P0");
        dependent.depends_on = vec!["a".into()];
        let low = task("c", "P3");
        let tasks = [blocker, dependent, low];

        // While `a` is merging, it still holds `slot-1`: it runs on MERGE_SLOT, `b` waits on `a`,
        // and `c` does NOT steal `slot-1`.
        let merging_a = at(Stage::Effect { effect: EffectKind::Merge }, Some("slot-1"));
        let plan = run(&tasks, &[merging_a, TaskState::new(&r), TaskState::new(&r)], &policy(1));
        assert_eq!(launched(&plan), vec![(JobKind::Merge, "a".into(), MERGE_SLOT.into())]);
        assert_eq!(plan.waiting["b"], "waiting on a");
        assert_eq!(plan.waiting["c"], "all slots busy");

        // The tick `a` finishes and releases `slot-1`, `b` unblocks and wins `slot-1` ahead of `c`.
        let done_a = at(Stage::Done { landed: Some("abc".into()), applied: None }, None);
        let plan = run(&tasks, &[done_a, TaskState::new(&r), TaskState::new(&r)], &policy(1));
        assert_eq!(launched(&plan), vec![(JobKind::Work, "b".into(), "slot-1".into())]);
        assert_eq!(plan.waiting["c"], "all slots busy");
    }

    #[test]
    fn unmet_blockers_and_blocking_are_exact_inverses_for_open_cards() {
        let r = default_rules();
        let a = task("a", "P1");
        let mut b = task("b", "P1");
        b.depends_on = vec!["a".into()];
        let mut c = task("c", "P1");
        c.depends_on = vec!["b".into(), "done".into()];
        let mut in_slot = task("in-slot", "P1");
        in_slot.depends_on = vec!["a".into()];
        let mut archived = task("archived", "P2");
        archived.depends_on = vec!["a".into()];
        let done = task("done", "P1");

        let tasks = [a, b, c, in_slot, archived, done];
        let states = [
            TaskState::new(&r),
            TaskState::new(&r),
            TaskState::new(&r),
            at(Stage::Work, Some("slot-1")),
            at(Stage::Archived, None),
            at(Stage::Done { landed: Some("abc".into()), applied: None }, None),
        ];
        let cards: Vec<Card> = tasks.iter().zip(&states).map(|(task, state)| Card { task, state }).collect();

        assert_eq!(unmet_blockers(&cards[0], &cards), Vec::<&str>::new());
        assert_eq!(blocking(&cards[0], &cards), vec!["b"]);
        assert_eq!(unmet_blockers(&cards[1], &cards), vec!["a"]);
        assert_eq!(blocking(&cards[1], &cards), vec!["c"]);
        assert_eq!(unmet_blockers(&cards[2], &cards), vec!["b"]);
        assert_eq!(blocking(&cards[2], &cards), Vec::<&str>::new());
        // Slot-holding, archived, and done cards are never reported as blocked or blocking.
        assert!(unmet_blockers(&cards[3], &cards).is_empty());
        assert!(unmet_blockers(&cards[4], &cards).is_empty());
        assert!(blocking(&cards[5], &cards).is_empty());

        for x in &cards {
            for y in &cards {
                assert_eq!(
                    unmet_blockers(y, &cards).contains(&x.task.id.as_str()),
                    blocking(x, &cards).contains(&y.task.id.as_str()),
                    "{} vs {}",
                    x.task.id,
                    y.task.id
                );
            }
        }
    }
}
