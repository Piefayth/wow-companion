//! Disposable progress snapshots. Producers never own a file or wait on the sender.
mod bank;
mod ttf;
mod wire;

use crate::{
    bells::{self, STREAM_BELLS},
    inbox::{self, Join},
};
use std::{
    fs, io,
    path::Path,
    sync::{Condvar, Mutex},
    thread,
    time::{Duration, Instant},
};
pub(crate) use wire::View;
use wire::{CONVERSATIONS, Record};

const TEXT: Duration = Duration::from_millis(300);
const SPACING: Duration = Duration::from_millis(200);
// A missed check, two 150 ms confirmations, the idle gaps, and frame delays at 8 FPS.
const COOLDOWN: Duration = Duration::from_millis(1250);

#[derive(Default)]
struct Cell {
    latest: Option<Record>,
    due: Option<Instant>,
    retired: Option<(u64, u32)>,
}

#[derive(Default)]
struct Queue {
    cells: [Cell; CONVERSATIONS],
    first: usize,
    session: Option<u64>,
    earliest: Option<Instant>,
}

impl Queue {
    fn offer(&mut self, r: Record, now: Instant) {
        let v = &r.0;
        let c = &mut self.cells[v.conv as usize];
        let key = (v.lead_job, v.attempt);
        if c.retired.is_some_and(|k| key <= k) {
            return;
        }
        let mut immediate = true;
        if let Some(old) = &mut c.latest {
            let o = &mut old.0;
            if (key, v.round, v.revision) <= ((o.lead_job, o.attempt), o.round, o.revision) {
                return;
            }
            o.revision = v.revision;
            if o == v {
                return;
            }
            immediate = (
                o.lead_job,
                o.attempt,
                o.round,
                o.phase,
                o.tool,
                o.tool_event,
                o.active_tools,
                o.active_helpers,
            ) != (
                v.lead_job,
                v.attempt,
                v.round,
                v.phase,
                v.tool,
                v.tool_event,
                v.active_tools,
                v.active_helpers,
            );
        }
        c.latest = Some(r);
        if immediate {
            c.due = Some(now)
        } else {
            c.due.get_or_insert(now + TEXT);
        }
    }

    // A reloaded UI can only catch up from a fresh snapshot.
    fn joined(&mut self, session: u64, now: Instant) {
        if self.session == Some(session) {
            return;
        }
        self.session = Some(session);
        for c in &mut self.cells {
            if c.latest.is_some() {
                c.due = Some(now);
            }
        }
    }

    fn retire(&mut self, conv: u8, lead: u64, attempt: u32) {
        if let Some(c) = self.cells.get_mut(conv as usize) {
            let key = (lead, attempt);
            c.retired = c.retired.max(Some(key));
            if c.latest
                .as_ref()
                .is_some_and(|r| (r.0.lead_job, r.0.attempt) <= key)
            {
                c.latest = None;
                c.due = None;
            }
        }
    }

    fn due(&self) -> Option<Instant> {
        self.cells
            .iter()
            .filter_map(|c| c.due)
            .min()
            .map(|d| self.earliest.map_or(d, |t| t.max(d)))
    }

    fn freeze(&mut self, now: Instant) -> Vec<Record> {
        let mut out = Vec::new();
        for i in 0..CONVERSATIONS {
            let c = &mut self.cells[(self.first + i) % CONVERSATIONS];
            if c.due.take().is_some() {
                out.push(c.latest.clone().unwrap())
            }
        }
        self.first = (self.first + 1) % CONVERSATIONS;
        self.earliest = Some(now + SPACING);
        out
    }
}

static QUEUE: Mutex<Option<Queue>> = Mutex::new(None);
static MOVED: Condvar = Condvar::new();
static WORKER: Mutex<Option<thread::JoinHandle<()>>> = Mutex::new(None);

fn joined(session: u64) {
    if let Some(q) = QUEUE.lock().unwrap().as_mut() {
        q.joined(session, Instant::now());
        MOVED.notify_one();
    }
}

pub(crate) fn is_active() -> bool {
    QUEUE.lock().unwrap().is_some()
}

pub(crate) fn offer(view: View) {
    if let Some(r) = Record::new(view) {
        if let Some(q) = QUEUE.lock().unwrap().as_mut() {
            q.offer(r, Instant::now());
            MOVED.notify_one();
        }
    }
}

pub(crate) fn retire(conv: u8, lead: u64, attempt: u32) {
    if let Some(q) = QUEUE.lock().unwrap().as_mut() {
        q.retire(conv, lead, attempt)
    }
}

pub(crate) fn maintain(addons: &Path) {
    if let Err(err) = bank::maintain(addons) {
        eprintln!("stream maintenance: {err}")
    }
}

pub(crate) fn start(addons: &Path) -> io::Result<()> {
    let mut worker = WORKER.lock().unwrap();
    if worker.is_some() {
        return Err(io::Error::other("stream writer already started"));
    }
    let mut bank = bank::Bank::open(addons)?;
    let cleanup = leftover(&bank)?;
    bank.check()?;
    inbox::advertise_stream(Some(bank.join()));
    *QUEUE.lock().unwrap() = Some(Queue::default());
    *worker = Some(
        thread::Builder::new()
            .name("stream".into())
            .spawn(move || {
                let _withdraw = Withdraw;
                if let Err(err) = run(&mut bank, cleanup) {
                    eprintln!("stream stopped: {err}")
                }
            })
            .inspect_err(|_| {
                *QUEUE.lock().unwrap() = None;
                inbox::advertise_stream(None)
            })?,
    );
    Ok(())
}

struct Withdraw;
impl Drop for Withdraw {
    fn drop(&mut self) {
        *QUEUE.lock().unwrap() = None;
        inbox::advertise_stream(None);
    }
}

pub(crate) fn close() {
    let mut worker = WORKER.lock().unwrap();
    *QUEUE.lock().unwrap() = None;
    MOVED.notify_one();
    if let Some(w) = worker.take() {
        if w.join().is_err() {
            eprintln!("stream worker panicked")
        }
    }
}

fn bell(seq: u16) -> u16 {
    1 + (seq - 1) % STREAM_BELLS
}

type Cleanup = [Option<Instant>; STREAM_BELLS as usize];

fn leftover(bank: &bank::Bank) -> io::Result<Cleanup> {
    let mut times = [None; STREAM_BELLS as usize];
    for j in 1..=STREAM_BELLS {
        if fs::metadata(bank.bell(j)?)?.len() != 0 {
            times[j as usize - 1] = Some(Instant::now() + COOLDOWN);
        }
    }
    Ok(times)
}

fn clean(bank: &mut bank::Bank, times: &mut Cleanup, now: Instant) -> io::Result<()> {
    for (i, due) in times.iter_mut().enumerate() {
        if due.is_some_and(|d| d <= now) {
            let result = bank.bell(i as u16 + 1).and_then(|path| {
                bells::empty(&path)?;
                bank::idle(&path)
            });
            if let Err(err) = result {
                bank.disable()?;
                return Err(err);
            }
            *due = None;
        }
    }
    Ok(())
}

fn run(bank: &mut bank::Bank, mut cleanup: Cleanup) -> io::Result<()> {
    loop {
        let mut guard = QUEUE.lock().unwrap();
        let Some(q) = guard.as_mut() else {
            return Ok(());
        };
        let now = Instant::now();
        let next = cleanup.iter().copied().flatten().min();
        if next.is_some_and(|d| d <= now) {
            drop(guard);
            bank.check()?;
            clean(bank, &mut cleanup, now)?;
            continue;
        }
        if bank.state.next_slot > wire::CAPACITY && next.is_none() {
            return Ok(());
        }
        let j = bell(bank.state.next_seq);
        let due = q
            .due()
            .filter(|_| bank.state.next_slot <= wire::CAPACITY)
            .map(|d| cleanup[j as usize - 1].map_or(d, |t| t.max(d)));
        if !due.is_some_and(|d| d <= now) {
            if let Some(t) = next.into_iter().chain(due).min() {
                drop(
                    MOVED
                        .wait_timeout(guard, t.saturating_duration_since(now))
                        .unwrap(),
                );
            } else {
                drop(MOVED.wait(guard).unwrap());
            }
            continue;
        }
        let records = q.freeze(now);
        drop(guard);
        let s = &bank.state;
        let frames = wire::batch(&records, s.generation, s.next_seq, s.next_slot)?;
        let at = publish(bank, &frames, bank::Bank::check, inbox::advertise_stream)?;
        cleanup[j as usize - 1] = Some(at + COOLDOWN);
    }
}

fn publish(
    bank: &mut bank::Bank,
    frames: &[Vec<u8>],
    mut check: impl FnMut(&bank::Bank) -> io::Result<()>,
    advertise: impl FnOnce(Option<Join>),
) -> io::Result<Instant> {
    let first = bank.state.next_slot;
    let path = bank.bell(bell(bank.state.next_seq))?;
    check(bank)?;
    bank::idle(&path)?;
    bank.reserve(frames.len() as u16)?;
    advertise(Some(bank.join()));
    for (i, frame) in frames.iter().enumerate().rev() {
        check(bank)?;
        bank.swap(first + i as u16, frame)?;
    }
    check(bank)?;
    bank::idle(&path)?;
    bells::ring(&path)?;
    let at = Instant::now();
    bank.finish()?;
    Ok(at)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn offers_replace_unreserved_values_until_close() {
        assert!(!is_active());
        *QUEUE.lock().unwrap() = Some(Queue::default());
        for conv in 0..6 {
            for revision in 1..50 {
                offer(View {
                    revision,
                    preview: revision.to_string(),
                    ..wire::example(conv)
                });
            }
        }
        retire(4, 42, 1);
        offer(wire::example(4));
        let frozen = QUEUE
            .lock()
            .unwrap()
            .as_mut()
            .unwrap()
            .freeze(Instant::now());
        assert_eq!(frozen.len(), 5);
        assert!(frozen.iter().all(|r| r.0.revision == 49 && r.0.conv != 4));
        close();
        offer(wire::example(0));
        assert!(!is_active());
    }

    #[test]
    fn latest_only_rotation_deadlines_and_retirement() {
        let mut q = Queue::default();
        let now = Instant::now();
        let mut v = wire::example(0);
        q.offer(Record::new(v.clone()).unwrap(), now);
        assert_eq!(q.due(), Some(now));
        q.freeze(now);
        for n in 2..=100 {
            v.revision = n;
            v.preview = n.to_string();
            q.offer(Record::new(v.clone()).unwrap(), now);
        }
        assert_eq!(q.due(), Some(now + TEXT));
        q.offer(Record::new(wire::example(1)).unwrap(), now);
        assert_eq!(q.due(), Some(now + SPACING));
        let batch = q.freeze(now + SPACING);
        assert_eq!((batch[0].0.conv, batch[1].0.revision), (1, 100));
        q.retire(0, 42, 1);
        q.offer(Record::new(v.clone()).unwrap(), now);
        assert!(q.due().is_none());
        v.attempt = 2;
        q.offer(Record::new(v).unwrap(), now);
        q.retire(0, 42, 1);
        assert!(q.due().is_some());
        q.freeze(now);
        q.joined(5, now);
        assert_eq!(q.freeze(now).len(), 2);
        q.joined(5, now);
        assert_eq!(q.due(), None);
        q.joined(6, now);
        assert_eq!(q.freeze(now).len(), 2);
        assert_eq!((bell(16), bell(17)), (16, 1));
    }
}
