//! Dynamic ticket-backed parallel execution for tests.
//!
//! A test thread already holds one ticket from `wc-tickets tests`. Rather than spawning a fixed
//! Rayon pool (which either oversubscribes when the machine is busy or stays single-threaded after
//! tickets free), each extra worker acquires a one-ticket lease from the broker while items remain
//! in the queue. Leases live in a shared bag rather than on individual threads, so whichever
//! thread goes idle first (including the calling thread waiting to join) returns an extra ticket
//! at once: held tickets always match actively computing threads.
use crate::{EXTRA_MAX_ENV, INHERITED_ENV, Lease, Want, acquire_cancelable, pipe_name, priority, win};
use std::sync::{
    Arc, Mutex,
    atomic::{AtomicBool, AtomicUsize, Ordering},
};

enum Mode {
    Sequential,
    Broker { pipe: String, extra_max: usize },
    Unbounded { extra_max: usize },
}

fn mode(cap: usize, items: usize) -> Mode {
    let want = cap.min(items);
    if want <= 1 {
        return Mode::Sequential;
    }
    if let Some(extra) = std::env::var(EXTRA_MAX_ENV).ok().and_then(|s| s.parse::<usize>().ok()) {
        let extra_max = extra.min(want - 1);
        if extra_max == 0 {
            return Mode::Sequential;
        }
        return Mode::Broker { pipe: pipe_name(), extra_max };
    }
    if std::env::var_os(INHERITED_ENV).is_some_and(|v| !v.is_empty()) {
        return Mode::Sequential;
    }
    let threads = std::env::var("RUST_TEST_THREADS")
        .ok()
        .and_then(|s| s.parse::<usize>().ok())
        .filter(|&n| n > 0)
        .unwrap_or_else(|| std::thread::available_parallelism().map(usize::from).unwrap_or(4));
    let extra_max = threads.min(want).saturating_sub(1);
    if extra_max == 0 {
        Mode::Sequential
    } else {
        Mode::Unbounded { extra_max }
    }
}

/// Shared accounting for extra tickets leased during one parallel block.
/// Invariant: while any worker computes, `leases.len() == running.saturating_sub(1)`.
struct ExtraTickets {
    state: Mutex<(usize, Vec<Lease>)>,
}

impl ExtraTickets {
    fn new() -> Self {
        // Calling thread is already running on its own implicit ticket.
        Self { state: Mutex::new((1, Vec::new())) }
    }

    fn add_worker(&self, lease: Lease) {
        let mut g = self.state.lock().unwrap_or_else(|e| e.into_inner());
        g.0 += 1;
        g.1.push(lease);
    }

    /// Call whenever any thread (calling thread or extra worker) finishes computing and goes idle.
    fn worker_idle(&self) {
        let dropped = {
            let mut g = self.state.lock().unwrap_or_else(|e| e.into_inner());
            g.0 = g.0.saturating_sub(1);
            let keep = g.0.saturating_sub(1);
            if g.1.len() > keep {
                g.1.pop()
            } else {
                None
            }
        };
        drop(dropped);
    }
}

struct WorkerGuard<'a> {
    stop: &'a AtomicBool,
    cancel: &'a win::Owned,
    tickets: Option<&'a ExtraTickets>,
}

impl Drop for WorkerGuard<'_> {
    fn drop(&mut self) {
        if std::thread::panicking() {
            self.stop.store(true, Ordering::Release);
            win::set(self.cancel);
        }
        if let Some(t) = self.tickets {
            t.worker_idle();
        }
    }
}

fn run_loop<T, S>(
    items: &[T],
    next: &AtomicUsize,
    stop: &AtomicBool,
    cancel: &win::Owned,
    tickets: Option<&ExtraTickets>,
    init: &(impl Fn() -> S + Sync),
    f: &(impl Fn(&mut S, usize, &T) + Sync),
) {
    let _guard = WorkerGuard { stop, cancel, tickets };
    let mut state: Option<S> = None;
    loop {
        if stop.load(Ordering::Acquire) {
            break;
        }
        let i = next.fetch_add(1, Ordering::AcqRel);
        if i >= items.len() {
            win::set(cancel);
            break;
        }
        if i + 1 >= items.len() {
            win::set(cancel);
        }
        let s = state.get_or_insert_with(init);
        f(s, i, &items[i]);
    }
}

fn dispatch<T, S>(
    items: &[T],
    cap: usize,
    init: impl Fn() -> S + Sync,
    f: impl Fn(&mut S, usize, &T) + Sync,
    stop: &AtomicBool,
    cancel: &Arc<win::Owned>,
) where
    T: Sync,
{
    match mode(cap, items.len()) {
        Mode::Sequential => {
            let mut state = init();
            for (i, item) in items.iter().enumerate() {
                if stop.load(Ordering::Acquire) {
                    break;
                }
                f(&mut state, i, item);
            }
        }
        Mode::Unbounded { extra_max } => {
            let next = AtomicUsize::new(0);
            std::thread::scope(|scope| {
                for _ in 0..extra_max {
                    scope.spawn(|| run_loop(items, &next, stop, cancel, None, &init, &f));
                }
                run_loop(items, &next, stop, cancel, None, &init, &f);
            });
        }
        Mode::Broker { pipe, extra_max } => {
            let next = AtomicUsize::new(0);
            let tickets = ExtraTickets::new();
            let prio = priority();
            let want = Want { min: 1, max: 1, priority: prio };
            let (next_ref, tickets_ref, init_ref, f_ref) = (&next, &tickets, &init, &f);
            let cancel_ref = cancel.as_ref();
            std::thread::scope(|scope| {
                // Acquires optional extra 1-ticket leases while work remains, stopping at once
                // when the last item is claimed or any worker stops/panics.
                scope.spawn(move || {
                    for _ in 0..extra_max {
                        if stop.load(Ordering::Acquire) || next_ref.load(Ordering::Acquire) >= items.len() {
                            break;
                        }
                        let lease = match acquire_cancelable(&pipe, want, cancel_ref) {
                            Ok(Some(l)) => l,
                            _ => break,
                        };
                        if stop.load(Ordering::Acquire) || next_ref.load(Ordering::Acquire) >= items.len() {
                            drop(lease);
                            break;
                        }
                        tickets_ref.add_worker(lease);
                        scope.spawn(move || {
                            run_loop(items, next_ref, stop, cancel_ref, Some(tickets_ref), init_ref, f_ref);
                        });
                    }
                });
                // Calling thread already holds one ticket and runs immediately, so this can never
                // deadlock even when the broker has zero free tickets.
                run_loop(items, next_ref, stop, cancel_ref, Some(tickets_ref), init_ref, f_ref);
            });
        }
    }
}

/// Map `items` in parallel with per-worker state from `init`, preserving input order.
/// Uses at most `cap` total threads (this thread's ticket plus dynamic extra tickets).
pub fn par_map_init<T, S, R>(
    items: &[T],
    cap: usize,
    init: impl Fn() -> S + Sync,
    f: impl Fn(&mut S, usize, &T) -> R + Sync,
) -> Vec<R>
where
    T: Sync,
    R: Send,
{
    if items.is_empty() {
        return Vec::new();
    }
    let slots: Vec<Mutex<Option<R>>> = (0..items.len()).map(|_| Mutex::new(None)).collect();
    let stop = AtomicBool::new(false);
    let cancel = Arc::new(win::event().expect("cancel event"));
    dispatch(
        items,
        cap,
        init,
        |state, i, item| {
            let val = f(state, i, item);
            *slots[i].lock().unwrap() = Some(val);
        },
        &stop,
        &cancel,
    );
    slots.into_iter().map(|s| s.into_inner().unwrap().unwrap()).collect()
}

/// Run `f` over every item in `items` in parallel with per-worker state from `init`.
pub fn par_for_each_init<T, S>(
    items: &[T],
    cap: usize,
    init: impl Fn() -> S + Sync,
    f: impl Fn(&mut S, usize, &T) + Sync,
) where
    T: Sync,
{
    if items.is_empty() {
        return;
    }
    let stop = AtomicBool::new(false);
    let cancel = Arc::new(win::event().expect("cancel event"));
    dispatch(items, cap, init, f, &stop, &cancel);
}

/// Run `f` over every item in `items` in parallel.
pub fn par_for_each<T>(items: &[T], cap: usize, f: impl Fn(&T) + Sync)
where
    T: Sync,
{
    par_for_each_init(items, cap, || (), |_, _, item| f(item));
}

/// Run fallible `f` over every item in `items` in parallel, stopping on the first error.
pub fn par_try_for_each<T, E>(items: &[T], cap: usize, f: impl Fn(&T) -> Result<(), E> + Sync) -> Result<(), E>
where
    T: Sync,
    E: Send,
{
    if items.is_empty() {
        return Ok(());
    }
    let stop = AtomicBool::new(false);
    let cancel = Arc::new(win::event().expect("cancel event"));
    let first_err: Mutex<Option<E>> = Mutex::new(None);
    dispatch(
        items,
        cap,
        || (),
        |_, _, item| {
            if let Err(e) = f(item) {
                let mut slot = first_err.lock().unwrap();
                if slot.is_none() {
                    *slot = Some(e);
                }
                stop.store(true, Ordering::Release);
                win::set(&cancel);
            }
        },
        &stop,
        &cancel,
    );
    match first_err.into_inner().unwrap() {
        Some(e) => Err(e),
        None => Ok(()),
    }
}
