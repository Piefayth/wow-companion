//! Who gets tickets, as pure bookkeeping.
//!
//! Waiters queue by priority (0 first), then arrival. Only the head of the queue is served: it
//! gets as many tickets as it wants up to what is free, once at least its minimum is free. A
//! waiter behind it never jumps ahead, so a request for many tickets is not starved by a stream
//! of small ones; the cost is that free tickets wait while the head gathers its minimum.

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Want {
    /// Tickets the holder cannot start without (at least 1).
    pub min: u32,
    /// Tickets the holder can use; it takes up to this many of those free.
    pub max: u32,
    /// 0 is served first.
    pub priority: u8,
}

use std::collections::BTreeMap;

pub type Id = u64;

#[derive(Debug)]
pub struct Pool {
    budget: u32,
    /// What each granted request holds until it is released.
    held: BTreeMap<Id, u32>,
    queue: Vec<(u8, Id, Want)>,
    next: Id,
}

impl Pool {
    pub fn new(budget: u32) -> Self {
        Self { budget: budget.max(1), held: BTreeMap::new(), queue: Vec::new(), next: 0 }
    }

    pub fn budget(&self) -> u32 {
        self.budget
    }

    pub fn held(&self) -> u32 {
        self.held.values().sum()
    }

    /// Each granted request still held, with its tickets.
    pub fn holding(&self) -> impl Iterator<Item = (Id, u32)> + '_ {
        self.held.iter().map(|(&id, &n)| (id, n))
    }

    pub fn waiting(&self) -> usize {
        self.queue.len()
    }

    /// Queue a request. Its minimum is capped at the budget, so it can always be served.
    pub fn ask(&mut self, want: Want) -> Id {
        let id = self.next;
        self.next += 1;
        let at = self.queue.partition_point(|(p, _, _)| *p <= want.priority);
        self.queue.insert(at, (want.priority, id, want));
        id
    }

    /// Serve the head of the queue for as long as it can be served.
    pub fn grant(&mut self) -> Vec<(Id, u32)> {
        let mut out = Vec::new();
        while let Some(&(_, id, want)) = self.queue.first() {
            let free = self.budget.saturating_sub(self.held());
            let min = want.min.clamp(1, self.budget);
            if free < min {
                break;
            }
            let n = want.max.max(min).min(free);
            self.held.insert(id, n);
            self.queue.remove(0);
            out.push((id, n));
        }
        out
    }

    /// A waiter gave up before it was served.
    pub fn cancel(&mut self, id: Id) {
        self.queue.retain(|(_, i, _)| *i != id);
    }

    /// A granted request gave its tickets back.
    pub fn release(&mut self, id: Id) {
        self.held.remove(&id);
    }

    /// A smaller budget takes effect as holders release; nothing held is taken away.
    pub fn set_budget(&mut self, budget: u32) {
        self.budget = budget.max(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn want(min: u32, max: u32, priority: u8) -> Want {
        Want { min, max, priority }
    }

    #[test]
    fn the_head_takes_what_is_free_up_to_its_max() {
        let mut p = Pool::new(10);
        let a = p.ask(want(1, 4, 1));
        let b = p.ask(want(1, 24, 1));
        assert_eq!(p.grant(), vec![(a, 4), (b, 6)]);
        assert_eq!(p.held(), 10);
        let c = p.ask(want(1, 1, 1));
        assert!(p.grant().is_empty());
        assert_eq!(p.holding().collect::<Vec<_>>(), vec![(a, 4), (b, 6)]);
        p.release(a);
        assert_eq!(p.grant(), vec![(c, 1)]);
    }

    #[test]
    fn priority_goes_first_and_arrival_breaks_ties() {
        let mut p = Pool::new(1);
        let first = p.ask(want(1, 1, 0));
        p.grant();
        let late_p1 = p.ask(want(1, 1, 2));
        let p0_a = p.ask(want(1, 1, 1));
        let p0_b = p.ask(want(1, 1, 1));
        let mut order = Vec::new();
        let mut holder = first;
        for _ in 0..3 {
            p.release(holder);
            let next = p.grant();
            holder = next[0].0;
            order.extend(next.into_iter().map(|(id, _)| id));
        }
        assert_eq!(order, vec![p0_a, p0_b, late_p1]);
    }

    #[test]
    fn a_big_request_is_not_starved_by_small_ones_behind_it() {
        let mut p = Pool::new(8);
        let small = p.ask(want(1, 6, 1));
        p.grant();
        let big = p.ask(want(8, 8, 1));
        let behind = p.ask(want(1, 1, 1));
        assert!(p.grant().is_empty(), "2 free, the big one needs 8 and nobody jumps it");
        p.release(small);
        assert_eq!(p.grant(), vec![(big, 8)]);
        p.release(big);
        assert_eq!(p.grant(), vec![(behind, 1)]);
    }

    #[test]
    fn a_minimum_above_the_budget_is_served_with_the_whole_budget() {
        let mut p = Pool::new(4);
        let id = p.ask(want(16, 16, 1));
        assert_eq!(p.grant(), vec![(id, 4)]);
    }

    #[test]
    fn a_cancelled_head_unblocks_the_queue_and_budget_changes_apply_on_release() {
        let mut p = Pool::new(4);
        let hog = p.ask(want(1, 4, 1));
        p.grant();
        let big = p.ask(want(4, 4, 1));
        let one = p.ask(want(1, 1, 1));
        p.cancel(big);
        p.set_budget(2);
        p.release(hog);
        assert_eq!(p.grant(), vec![(one, 1)]);
        assert_eq!(p.held(), 1);
        p.set_budget(6);
        let more = p.ask(want(1, 9, 1));
        assert_eq!(p.grant(), vec![(more, 5)]);
    }

    /// Random asks, releases, cancels and budget changes: held never exceeds the budget it was
    /// granted under, and every granted ticket comes back.
    #[test]
    fn tickets_are_conserved_under_any_sequence() {
        let mut seed = 0x9e37_79b9_7f4a_7c15u64;
        let mut rand = |n: u64| {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            seed % n
        };
        for _ in 0..200 {
            let mut p = Pool::new(1 + rand(12) as u32);
            let mut holding: Vec<(Id, u32)> = Vec::new();
            let mut asked: Vec<Id> = Vec::new();
            for _ in 0..300 {
                match rand(4) {
                    0 => {
                        let min = 1 + rand(4) as u32;
                        asked.push(p.ask(want(min, min + rand(8) as u32, rand(3) as u8)));
                    }
                    1 if !holding.is_empty() => {
                        p.release(holding.swap_remove(rand(holding.len() as u64) as usize).0);
                    }
                    2 if !asked.is_empty() => p.cancel(asked.swap_remove(rand(asked.len() as u64) as usize)),
                    3 => p.set_budget(1 + rand(12) as u32),
                    _ => {}
                }
                let budget = p.budget();
                let before = p.held();
                for (id, n) in p.grant() {
                    asked.retain(|a| *a != id);
                    holding.push((id, n));
                }
                if p.held() > before {
                    assert!(p.held() <= budget, "granted past the budget");
                }
                holding.sort();
                assert_eq!(p.holding().collect::<Vec<_>>(), holding);
            }
        }
    }
}
