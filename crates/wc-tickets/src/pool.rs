//! Who holds tickets and who waits, kept by Windows as byte-range locks on one file, so no process
//! has to stay alive for the others: a process that ends, however it ends, loses its locks, and
//! whoever waits on them moves on by itself.
//!
//! - A ticket is a locked slot. A request takes as many as it wants of those free, once at least
//!   its minimum is.
//! - A waiter holds its place in the queue, ordered by priority (0 first), then arrival. Only the
//!   first is served: a waiter behind it never jumps ahead, so a request for many tickets is not
//!   starved by a stream of small ones. The cost is that free tickets wait while the first
//!   gathers its minimum.
//! - Slots and places are taken and counted under the turn, held for a moment by one process at a
//!   time. Waiting is done without it.
use crate::{Limits, read_limits, win};
use std::{
    io,
    path::{Path, PathBuf},
    sync::Mutex,
    time::{Duration, Instant},
};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Want {
    /// Tickets the holder cannot start without (at least 1).
    pub min: u32,
    /// Tickets the holder can use; it takes up to this many of those free.
    pub max: u32,
    /// 0 is served first.
    pub priority: u8,
}

// The locked ranges, far past the file's few bytes: a locked byte cannot be read by others.
const TURN: u64 = 1 << 61;
const SLOTS: u64 = 1 << 60;
const QUEUE: u64 = 1 << 59;
/// The places of one priority, in order of arrival.
const LANE: u64 = 1 << 40;

/// How old the limits a grant is measured against may be.
const LIMITS_EVERY: Duration = Duration::from_millis(500);

/// What the file itself holds, read and written under the turn.
struct Head {
    /// The requests made so far: each one's number is its place in its lane.
    arrivals: u64,
    /// The slots ever taken; the process that last took each follows, 4 bytes a slot.
    slots: u32,
}

impl Head {
    const LEN: u64 = 12;

    fn read(file: &win::LockFile) -> io::Result<Self> {
        let mut b = [0; Self::LEN as usize];
        file.read(0, &mut b)?;
        let (arrivals, slots) = b.split_at(8);
        Ok(Self { arrivals: u64::from_le_bytes(arrivals.try_into().unwrap()), slots: u32::from_le_bytes(slots.try_into().unwrap()) })
    }

    fn write(&self, file: &win::LockFile) -> io::Result<()> {
        file.write(0, &[&self.arrivals.to_le_bytes()[..], &self.slots.to_le_bytes()].concat())
    }

    fn holder(slot: u32) -> u64 {
        Self::LEN + 4 * u64::from(slot)
    }
}

fn slot(n: u32) -> win::Range {
    (SLOTS + u64::from(n), 1)
}

struct Turn<'a>(&'a win::LockFile);

impl<'a> Turn<'a> {
    fn take(file: &'a win::LockFile) -> io::Result<Self> {
        file.lock(TURN)?;
        Ok(Self(file))
    }
}

impl Drop for Turn<'_> {
    fn drop(&mut self) {
        self.0.unlock((TURN, 1));
    }
}

/// Tickets held until dropped (or until the process ends, however it ends).
pub struct Lease {
    pub tickets: u32,
    _slots: win::LockFile,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Status {
    pub held: u32,
    pub budget: u32,
    pub waiting: usize,
    /// False while memory is short and nothing new is granted.
    pub admit: bool,
    /// The tickets each holding process holds: (process id, tickets), by process id.
    pub holders: Vec<(u32, u32)>,
}

/// The tickets shared by every process that names the same folder.
pub struct Pool {
    path: PathBuf,
    read: Box<dyn Fn() -> Limits + Send + Sync>,
    limits: Mutex<Option<(Instant, Limits)>>,
}

impl Pool {
    pub fn new(dir: &Path) -> Self {
        let budget = dir.join("budget");
        Self::limited(dir, move || read_limits(&budget))
    }

    fn limited(dir: &Path, read: impl Fn() -> Limits + Send + Sync + 'static) -> Self {
        Self { path: dir.join("pool"), read: Box::new(read), limits: Mutex::new(None) }
    }

    fn limits(&self) -> Limits {
        let mut kept = self.limits.lock().unwrap();
        match *kept {
            Some((when, limits)) if when.elapsed() < LIMITS_EVERY => limits,
            _ => {
                let limits = (self.read)();
                *kept = Some((Instant::now(), limits));
                limits
            }
        }
    }

    fn open(&self) -> io::Result<win::LockFile> {
        std::fs::create_dir_all(self.path.parent().expect("a file in a folder"))?;
        win::LockFile::open(&self.path)
    }

    /// Wait for tickets.
    pub fn acquire(&self, want: Want) -> io::Result<Lease> {
        Ok(self.acquire_or_cancel(want, &win::event()?)?.expect("never cancelled"))
    }

    /// Wait for tickets; `None` once `cancel` is set.
    pub(crate) fn acquire_or_cancel(&self, want: Want, cancel: &win::Owned) -> io::Result<Option<Lease>> {
        // Everything this request holds is a lock of `file`: leaving in any way gives it back.
        let file = self.open()?;
        let changed = win::event()?;
        let place = {
            let _turn = Turn::take(&file)?;
            let mut head = Head::read(&file)?;
            head.arrivals += 1;
            let place = QUEUE + u64::from(want.priority) * LANE + head.arrivals;
            file.lock(place)?;
            head.write(&file)?;
            place
        };
        loop {
            let limits = self.limits();
            let turn = Turn::take(&file)?;
            let ahead = file.watch((QUEUE, place - QUEUE), &changed)?;
            let first = ahead.is_none();
            let mut waits: Vec<_> = ahead.into_iter().collect();
            if first {
                let head = Head::read(&file)?;
                let mut free = Vec::new();
                for n in 0..head.slots {
                    match file.watch(slot(n), &changed)? {
                        Some(held) => waits.push(held),
                        None => free.push(n),
                    }
                }
                let left = limits.budget.saturating_sub(waits.len() as u32);
                let min = want.min.clamp(1, limits.budget.max(1));
                if limits.admit && left >= min {
                    drop(waits);
                    let tickets = want.max.max(min).min(left);
                    for n in free.into_iter().chain(head.slots..).take(tickets as usize) {
                        file.lock(slot(n).0)?;
                        file.write(Head::holder(n), &std::process::id().to_le_bytes())?;
                        if n >= head.slots {
                            Head { slots: n + 1, ..head }.write(&file)?;
                        }
                    }
                    file.unlock((place, 1));
                    drop(turn);
                    return Ok(Some(Lease { tickets, _slots: file }));
                }
            }
            drop(turn);
            // Each request for a lock unset the event, perhaps after an earlier one had set it.
            win::reset(&changed);
            if !waits.iter().any(win::Watch::cleared) {
                // The first in the queue also follows the limits, which nothing announces.
                let ms = if first { LIMITS_EVERY.as_millis() as u32 } else { win::INFINITE };
                if win::wait_any_for(&[changed.0, cancel.0], ms) == Some(1) {
                    return Ok(None);
                }
            }
        }
    }

    /// What is held and waited for now.
    pub fn status(&self) -> io::Result<Status> {
        let limits = self.limits();
        let file = self.open()?;
        let _turn = Turn::take(&file)?;
        let mut holders = std::collections::BTreeMap::<u32, u32>::new();
        for n in 0..Head::read(&file)?.slots {
            if file.held(slot(n))? {
                let mut pid = [0; 4];
                file.read(Head::holder(n), &mut pid)?;
                *holders.entry(u32::from_le_bytes(pid)).or_default() += 1;
            }
        }
        Ok(Status {
            held: holders.values().sum(),
            budget: limits.budget,
            waiting: count(&file, (QUEUE, LANE << 8))?,
            admit: limits.admit,
            holders: holders.into_iter().collect(),
        })
    }
}

/// The locked bytes in `range`, each of them one waiter's place.
fn count(file: &win::LockFile, range: win::Range) -> io::Result<usize> {
    if !file.held(range)? {
        return Ok(0);
    }
    let (at, len) = range;
    if len == 1 {
        return Ok(1);
    }
    let half = len / 2;
    Ok(count(file, (at, half))? + count(file, (at + half, len - half))?)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{
        Arc,
        atomic::{AtomicBool, AtomicU32, Ordering::SeqCst},
        mpsc::{Receiver, channel},
    };

    struct Shared {
        dir: PathBuf,
        pool: Arc<Pool>,
        budget: Arc<AtomicU32>,
        admit: Arc<AtomicBool>,
    }

    impl Drop for Shared {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.dir);
        }
    }

    /// A request on its own thread, and its tickets once it has them.
    struct Asked {
        cancel: Arc<win::Owned>,
        got: Receiver<Option<Lease>>,
    }

    impl Asked {
        fn lease(&self) -> Lease {
            self.got.recv_timeout(Duration::from_secs(20)).expect("served in time").expect("not cancelled")
        }
    }

    fn pool(test: &str, budget: u32) -> Shared {
        let dir = std::env::temp_dir().join(format!("wc-pool-{test}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let (budget, admit) = (Arc::new(AtomicU32::new(budget)), Arc::new(AtomicBool::new(true)));
        let (b, a) = (budget.clone(), admit.clone());
        let pool = Pool::limited(&dir, move || Limits { budget: b.load(SeqCst), admit: a.load(SeqCst) });
        Shared { dir, pool: Arc::new(pool), budget, admit }
    }

    impl Shared {
        /// Ask, and return once the request is served or in the queue.
        fn ask(&self, min: u32, max: u32, priority: u8) -> Asked {
            let before = self.requests();
            let cancel = Arc::new(win::event().unwrap());
            let (tx, got) = channel();
            let (pool, stop) = (self.pool.clone(), cancel.clone());
            std::thread::spawn(move || tx.send(pool.acquire_or_cancel(Want { min, max, priority }, &stop).unwrap()));
            while self.requests() == before {
                std::thread::yield_now();
            }
            Asked { cancel, got }
        }

        fn requests(&self) -> u64 {
            let file = self.pool.open().unwrap();
            let _turn = Turn::take(&file).unwrap();
            Head::read(&file).unwrap().arrivals
        }

        fn until(&self, what: &str, ok: impl Fn(&Status) -> bool) {
            let deadline = Instant::now() + Duration::from_secs(20);
            loop {
                let now = self.pool.status().unwrap();
                if ok(&now) {
                    return;
                }
                assert!(Instant::now() < deadline, "waited too long for: {what} (last: {now:?})");
                std::thread::sleep(Duration::from_millis(5));
            }
        }
    }

    #[test]
    fn the_first_takes_what_is_free_up_to_its_max() {
        let p = pool("max", 10);
        let a = p.ask(1, 4, 1).lease();
        let b = p.ask(1, 24, 1).lease();
        assert_eq!((a.tickets, b.tickets), (4, 6));
        let c = p.ask(1, 1, 1);
        p.until("ten held, one waiting", |s| (s.held, s.waiting) == (10, 1));
        assert_eq!(p.pool.status().unwrap().holders, [(std::process::id(), 10)]);
        drop(a);
        assert_eq!(c.lease().tickets, 1);
    }

    #[test]
    fn priority_goes_first_and_arrival_breaks_ties() {
        let p = pool("order", 1);
        let mut held = p.ask(1, 1, 0).lease();
        let asked = [2, 1, 1, 0].map(|priority| p.ask(1, 1, priority));
        for (served, next) in [3, 1, 2, 0].into_iter().enumerate() {
            p.until("the rest wait", |s| (s.held, s.waiting) == (1, 4 - served));
            drop(held);
            held = asked[next].lease();
        }
        drop(held);
        p.until("every ticket back", |s| (s.held, s.waiting) == (0, 0));
    }

    #[test]
    fn a_big_request_is_not_starved_by_small_ones_behind_it() {
        let p = pool("big", 8);
        let small = p.ask(1, 6, 1).lease();
        let big = p.ask(8, 8, 1);
        let behind = p.ask(1, 1, 1);
        p.until("two are free, the big one needs eight and nobody jumps it", |s| (s.held, s.waiting) == (6, 2));
        drop(small);
        let big = big.lease();
        assert_eq!(big.tickets, 8);
        assert!(behind.got.try_recv().is_err());
        drop(big);
        assert_eq!(behind.lease().tickets, 1);
    }

    #[test]
    fn a_minimum_above_the_budget_is_served_with_the_whole_budget() {
        assert_eq!(pool("whole", 4).ask(16, 16, 1).lease().tickets, 4);
    }

    #[test]
    fn a_cancelled_first_unblocks_the_queue_and_budget_changes_apply_on_release() {
        let p = pool("cancel", 4);
        let hog = p.ask(1, 4, 1).lease();
        let big = p.ask(4, 4, 1);
        let one = p.ask(1, 1, 1);
        win::set(&big.cancel);
        assert!(big.got.recv_timeout(Duration::from_secs(20)).unwrap().is_none());
        p.budget.store(2, SeqCst);
        p.until("the smaller budget, nothing taken away", |s| (s.budget, s.held, s.waiting) == (2, 4, 1));
        drop(hog);
        let one = one.lease();
        assert_eq!(one.tickets, 1);
        p.budget.store(6, SeqCst);
        p.until("the larger budget", |s| s.budget == 6);
        assert_eq!(p.ask(1, 9, 1).lease().tickets, 5);
    }

    /// Short of memory, nothing new starts; holders keep their tickets; once memory is back, the
    /// queue moves on its own.
    #[test]
    fn low_memory_holds_new_grants_until_it_clears() {
        let p = pool("memory", 4);
        let first = p.ask(1, 1, 2).lease();
        p.admit.store(false, SeqCst);
        p.until("low memory is seen", |s| !s.admit);
        let second = p.ask(1, 1, 2);
        p.until("the second waits though tickets are free", |s| (s.held, s.waiting) == (1, 1));
        p.admit.store(true, SeqCst);
        assert_eq!(second.lease().tickets, 1);
        drop(first);
    }

    /// Threads asking, holding and cancelling at once, first on one budget, then on one that
    /// changes: no more tickets are out than the largest budget allows, and every one comes back.
    #[test]
    fn tickets_are_conserved_under_any_sequence() {
        for (most, varies) in [(5, false), (12, true)] {
            let p = pool(&format!("conserve-{most}"), most);
            let out = AtomicU32::new(0);
            std::thread::scope(|scope| {
                for thread in 1..=8u64 {
                    let (p, out) = (&p, &out);
                    scope.spawn(move || {
                        let mut seed = thread.wrapping_mul(0x9e37_79b9_7f4a_7c15);
                        let mut rand = |n: u32| {
                            seed ^= seed << 13;
                            seed ^= seed >> 7;
                            seed ^= seed << 17;
                            (seed % u64::from(n)) as u32
                        };
                        for _ in 0..100 {
                            let min = 1 + rand(4);
                            let want = Want { min, max: min + rand(8), priority: rand(3) as u8 };
                            let cancel = win::event().unwrap();
                            if rand(4) == 0 {
                                win::set(&cancel);
                            }
                            if varies && rand(8) == 0 {
                                p.budget.store(1 + rand(most), SeqCst);
                            }
                            let Some(lease) = p.pool.acquire_or_cancel(want, &cancel).unwrap() else { continue };
                            assert!(out.fetch_add(lease.tickets, SeqCst) + lease.tickets <= most, "granted past the budget");
                            std::thread::yield_now();
                            out.fetch_sub(lease.tickets, SeqCst);
                            drop(lease);
                        }
                    });
                }
            });
            p.until("every ticket back", |s| (s.held, s.waiting) == (0, 0));
        }
    }
}
