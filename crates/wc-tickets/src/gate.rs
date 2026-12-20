//! A test process's CPU tickets. Under `wc-tickets tests`, every test (`#[test]`, which every test
//! crate takes from `wc_tickets::test`) and every extra thread of a parallel block (`parallel`)
//! holds one ticket while it runs and returns it the moment it ends. A test binary therefore holds
//! exactly one ticket per running thread, in one process that keeps its shared setup, and takes
//! more as tickets free up while tests wait.
//!
//! The runner holds one ticket for the program it starts until the process takes its first ticket
//! here and says so (`GATE_ENV`); then the runner returns its own, and each ticket here is stopped
//! past its own hold limit. Outside the runner (a bare `cargo test`) nothing is taken.
use crate::{INHERITED_ENV, Lease, OVERTIME_EXIT, TESTS_MAX_ENV, Want, acquire_cancelable, hold_limit, overtime, pipe_name, priority, win};
use std::{
    sync::{Condvar, Mutex, OnceLock},
    time::Instant,
};

/// The named event a test process sets once it takes its own tickets: the runner then returns its own.
pub const GATE_ENV: &str = "WC_TICKETS_GATE";
/// The ancestor's allotment (a jobserver semaphore) tickets come from, when not the broker.
pub const GATE_FROM_ENV: &str = "WC_TICKETS_GATE_FROM";

enum Source {
    Broker(String),
    Allotment(win::Owned),
}

struct Gate {
    source: Source,
    /// The children's jobserver (`INHERITED_ENV`): one token per ticket held here.
    export: win::Owned,
    /// At most `TESTS_MAX_ENV` tickets at once, tests and parallel threads together.
    cap: Option<win::Owned>,
    /// One request at a time goes to the source, so the process waits in its queue once.
    asking: win::Owned,
    /// When each ticket held now was granted, by ticket number.
    held: Mutex<Vec<(u64, Instant)>>,
    changed: Condvar,
}

static GATE: OnceLock<Option<Gate>> = OnceLock::new();

fn gate() -> Option<&'static Gate> {
    GATE.get_or_init(open).as_ref()
}

/// Whether this process takes a ticket per running thread.
pub(crate) fn active() -> bool {
    gate().is_some()
}

fn open() -> Option<Gate> {
    let signal = std::env::var(GATE_ENV).ok().filter(|n| !n.is_empty())?;
    let fail = |what: &str, e: std::io::Error| -> ! { panic!("wc-tickets: {what}: {e}") };
    let jobserver = std::env::var(INHERITED_ENV).unwrap_or_else(|_| panic!("wc-tickets: {GATE_ENV} without {INHERITED_ENV}"));
    let export = win::open_semaphore(&jobserver).unwrap_or_else(|e| fail("the runner's jobserver", e));
    // The runner's ticket's token: from now on this process exports one token per ticket it holds.
    win::take(&export, true);
    let source = match std::env::var(GATE_FROM_ENV).ok().filter(|n| !n.is_empty()) {
        Some(parent) => Source::Allotment(win::open_semaphore(&parent).unwrap_or_else(|e| fail("the ancestor's allotment", e))),
        None => Source::Broker(pipe_name()),
    };
    let cap = std::env::var(TESTS_MAX_ENV).ok().and_then(|n| n.parse::<u32>().ok()).map(|n| {
        win::semaphore(None, n.max(1), n.max(1)).unwrap_or_else(|e| fail("the ticket cap", e))
    });
    let asking = win::semaphore(None, 1, 1).unwrap_or_else(|e| fail("the request slot", e));
    win::set(&win::named_event(&signal).unwrap_or_else(|e| fail("the runner's signal", e)));
    // SAFETY: runs once, inside the first test's first statement, while every other test thread
    // waits on this initialisation and before any test can start a child that would inherit them.
    unsafe {
        std::env::remove_var(GATE_ENV);
        std::env::remove_var(GATE_FROM_ENV);
    }
    std::thread::spawn(watch);
    Some(Gate { source, export, cap, asking, held: Mutex::new(Vec::new()), changed: Condvar::new() })
}

/// Stop the process, and with it everything it started, once any ticket is held past its limit.
fn watch() {
    let g = gate().expect("watched only once open");
    let mut held = g.held.lock().unwrap();
    loop {
        held = match held.iter().map(|&(_, since)| since).min() {
            None => g.changed.wait(held).unwrap(),
            Some(since) => {
                let due = since + hold_limit();
                let now = Instant::now();
                if now >= due {
                    let exe = std::env::current_exe().unwrap_or_default();
                    eprintln!("{}", overtime(exe.file_name().unwrap_or_default()));
                    std::process::exit(OVERTIME_EXIT);
                }
                g.changed.wait_timeout(held, due - now).unwrap().0
            }
        };
    }
}

/// One ticket held by this process, returned when dropped.
pub struct Ticket {
    id: u64,
    lease: Option<Lease>,
}

/// The ticket a test holds while it runs (`wc_tickets::test`); `None` outside the runner.
#[doc(hidden)]
pub fn test() -> Option<Ticket> {
    let never = win::event().expect("an event");
    take(&never)
}

/// Wait for one ticket; `None` outside the runner or once `cancel` is set.
pub(crate) fn take(cancel: &win::Owned) -> Option<Ticket> {
    let g = gate()?;
    if let Some(cap) = &g.cap
        && win::wait_any(&[cap.0, cancel.0]) == 1
    {
        return None;
    }
    let lease = if win::wait_any(&[g.asking.0, cancel.0]) == 1 {
        None
    } else {
        let got = match &g.source {
            Source::Broker(pipe) => {
                let want = Want { min: 1, max: 1, priority: priority() };
                acquire_cancelable(pipe, want, cancel)
                    .unwrap_or_else(|e| panic!("wc-tickets: asking the broker for a ticket: {e}"))
                    .map(Some)
            }
            Source::Allotment(sem) => win::take_or_cancel(sem, cancel).then_some(None),
        };
        win::give(&g.asking, 1);
        got
    };
    let Some(lease) = lease else {
        if let Some(cap) = &g.cap {
            win::give(cap, 1);
        }
        return None;
    };
    static NEXT: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
    let id = NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    g.held.lock().unwrap().push((id, Instant::now()));
    g.changed.notify_all();
    win::give(&g.export, 1);
    Some(Ticket { id, lease })
}

impl Drop for Ticket {
    fn drop(&mut self) {
        let g = gate().expect("a ticket comes from an open gate");
        // Its token back from the children's jobserver (a child still holding one finishes first).
        win::take(&g.export, true);
        match (self.lease.take(), &g.source) {
            (Some(lease), _) => drop(lease),
            (None, Source::Allotment(sem)) => win::give(sem, 1),
            (None, Source::Broker(_)) => unreachable!("a broker ticket is a lease"),
        }
        g.held.lock().unwrap().retain(|&(id, _)| id != self.id);
        g.changed.notify_all();
        if let Some(cap) = &g.cap {
            win::give(cap, 1);
        }
    }
}
