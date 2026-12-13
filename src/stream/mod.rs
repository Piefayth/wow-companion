//! Latest per-launch state. Only the stream worker reserves or publishes fonts.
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
pub(crate) use wire::{ACTIVE, DETAIL, Helper, LABEL, PANEL, PREVIEW, STEPS, THOUGHT, Status, Step, View, clip};

pub(crate) fn conversation(slot: &str) -> Option<u8> {
    wow_companion_voice::Slot::conversation(slot).map(wow_companion_voice::Slot::index)
}
use wire::{Batch, CONVERSATIONS};

// Two confirmations, their gap and six frames at 60 Hz. Measure on the trial client.
const SPACING: Duration = Duration::from_millis(650);
// A missed check, two 150 ms confirmations, the idle gaps, and frame delays at 8 FPS.
const COOLDOWN: Duration = Duration::from_millis(1250);

#[derive(Default)]
struct Cell {
    latest: View,
    activity: bool,
    chat: Option<usize>,
    panel: Vec<u8>,
    panel_rev: u32,
    chunk: Option<usize>,
    retired: (u64, u32),
}

impl Cell {
    fn dirty(&self) -> bool {
        self.activity || self.chat.is_some() || self.chunk.is_some()
    }

    fn snapshot(&mut self) {
        self.activity = self.latest.revision > 0;
        self.chat = self.activity.then_some(0);
        self.chunk = (self.panel_rev > 0).then_some(0);
    }

    fn accept(&mut self, v: &View) -> bool {
        let key = (v.lead_job, v.attempt);
        let old = (self.latest.lead_job, self.latest.attempt);
        if key <= self.retired || key < old { return false }
        if key > old {
            *self = Self::default();
            self.latest = View { conv: v.conv, lead_job: v.lead_job, attempt: v.attempt, ..View::default() };
        }
        true
    }

    fn offer(&mut self, v: View) {
        if !self.accept(&v) { return }
        let old = &self.latest;
        if (v.round, v.revision) <= (old.round, old.revision) { return }
        let offset = self.chat.unwrap_or(old.preview.len());
        if old.round != v.round || !v.preview.starts_with(&old.preview[..offset])
            || (v.omitted != old.omitted && v.preview.len() == offset) {
            self.chat = Some(0);
        } else if v.preview.len() != offset {
            self.chat = Some(offset);
        }
        self.activity |= old.revision == 0 || old.round != v.round || !old.same_activity(&v);
        self.latest = v;
    }

    fn panel(&mut self, v: &View, bytes: Vec<u8>) {
        if bytes.len() > PANEL || !self.accept(v) || v.round < self.latest.round { return }
        if self.panel_rev > 0 && self.panel == bytes { return }
        self.panel = bytes;
        self.panel_rev += 1;
        self.chunk = Some(0);
    }

    fn emit(&mut self, lane: usize, batch: &mut Batch, slots: usize) -> bool {
        let v = &self.latest;
        match lane {
            0 if self.activity => {
                if !batch.push(&v.activity(), slots) { return false }
                self.activity = false;
            }
            1 if let Some(at) = self.chat => {
                let (record, end) = v.chat(at);
                if !batch.push(&record, slots) { return false }
                self.chat = (end < v.preview.len()).then_some(end);
            }
            2 if let Some(i) = self.chunk => {
                if !batch.push(&v.panel(self.panel_rev, &self.panel, i), slots) { return false }
                self.chunk = ((i+1)*wire::CHUNK < self.panel.len()).then_some(i+1);
            }
            _ => {}
        }
        true
    }
}

struct Queue {
    cells: Vec<Cell>,
    first: usize,
    session: Option<u64>,
    earliest: Option<Instant>,
}

impl Default for Queue {
    fn default() -> Self {
        Self { cells: (0..CONVERSATIONS).map(|_| Cell::default()).collect(), first: 0, session: None, earliest: None }
    }
}

impl Queue {
    fn snapshot(&mut self) {
        for c in &mut self.cells { c.snapshot() }
    }

    fn retire(&mut self, conv: u8, lead: u64, attempt: u32) {
        if let Some(c) = self.cells.get_mut(conv as usize) {
            let key = (lead, attempt);
            if (c.latest.lead_job, c.latest.attempt) <= key {
                *c = Cell { retired: c.retired.max(key), ..Cell::default() };
            }
        }
    }

    // Round robin over all producers, including partially sent snapshots.
    fn freeze(&mut self, slots: usize) -> Batch {
        let mut batch = Batch::default();
        let lanes = self.cells.len() * 3;
        while self.cells.iter().any(Cell::dirty) {
            for _ in 0..lanes {
                let c = &mut self.cells[self.first / 3];
                if !c.emit(self.first % 3, &mut batch, slots) { return batch }
                self.first = (self.first + 1) % lanes;
            }
        }
        batch
    }
}

static QUEUE: Mutex<Option<Queue>> = Mutex::new(None);
static MOVED: Condvar = Condvar::new();
static WORKER: Mutex<Option<thread::JoinHandle<()>>> = Mutex::new(None);

fn joined(session: u64) {
    if let Some(q) = QUEUE.lock().unwrap().as_mut() {
        if q.session != Some(session) {
            q.session = Some(session);
            q.snapshot();
            MOVED.notify_one();
        }
    }
}

pub(crate) fn snapshot() {
    if let Some(q) = QUEUE.lock().unwrap().as_mut() {
        q.snapshot();
        MOVED.notify_one();
    }
}

pub(crate) fn offer(view: View, panel: Option<Vec<u8>>) {
    if view.valid() {
        if let Some(q) = QUEUE.lock().unwrap().as_mut() {
            let cell = &mut q.cells[view.conv as usize];
            if let Some(bytes) = panel { cell.panel(&view, bytes) }
            cell.offer(view);
            MOVED.notify_one();
        }
    }
}

pub(crate) fn panel(view: &View, bytes: Vec<u8>) {
    if let Some(q) = QUEUE.lock().unwrap().as_mut() {
        if let Some(cell) = q.cells.get_mut(view.conv as usize) {
            cell.panel(view, bytes);
        }
        MOVED.notify_one();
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
        let due = q.cells.iter().any(Cell::dirty).then_some(q.earliest.unwrap_or(now))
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
        let records = q.freeze(6.min((wire::CAPACITY + 1 - bank.state.next_slot) as usize));
        drop(guard);
        let s = &bank.state;
        let frames = records.frames(s.generation, s.next_seq, s.next_slot)?;
        let at = publish(bank, &frames, bank::Bank::check, inbox::advertise_stream)?;
        if let Some(q) = QUEUE.lock().unwrap().as_mut() { q.earliest = Some(at + SPACING); }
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
pub(crate) fn fixtures() -> std::path::PathBuf {
    std::env::temp_dir().join("wc-stream-tests")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn growing_replaced_and_joined() {
        let mut q = Queue::default();
        let mut v = wire::example(0);
        v.preview = "a".repeat(PREVIEW - 4);
        q.cells[0].offer(v.clone());
        assert_eq!(q.freeze(6).frames(1,1,1).unwrap().len(), 6);
        assert_eq!(q.cells[0].chat, Some(wire::CHUNK * 5));
        q.snapshot();
        assert_eq!(q.cells[0].chat, Some(0));
        for _ in 0..3 { q.freeze(6); }
        assert!(!q.cells[0].dirty());
        v.preview.push('🚀');
        v.revision += 1;
        q.cells[0].offer(v.clone());
        assert_eq!(q.cells[0].chat, Some(PREVIEW-4));
        assert!(!q.cells[0].activity);
        q.freeze(6);
        v.preview = "reset".into();
        v.revision += 1;
        q.cells[0].offer(v.clone());
        assert_eq!(q.cells[0].chat, Some(0));
        q.retire(0,42,1);
        q.cells[0].offer(v.clone());
        assert!(!q.cells[0].dirty());
        v.attempt += 1;
        q.cells[0].offer(v);
        assert!(q.cells[0].dirty());
        assert_eq!((bell(16), bell(17)), (16,1));
    }

    #[test]
    fn eighteen_conversations_share_the_cursor_across_six_frame_batches() {
        let mut q = Queue::default();
        for (i, cell) in q.cells.iter_mut().take(18).enumerate() {
            let mut v = wire::example(i as u8);
            v.preview = "x".repeat(PREVIEW);
            cell.offer(v.clone());
            cell.panel(&v, vec![1; PANEL]);
        }
        for i in 0..9 {
            assert_eq!(q.freeze(6).frames(1, 1+i, 1+6*i).unwrap().len(), 6);
        }
        for cell in &q.cells[..18] {
            assert!(!cell.activity);
            assert_eq!(cell.chat, Some(wire::CHUNK));
            assert_eq!(cell.chunk, Some(1));
        }
    }

    #[test]
    fn progressive_panels() {
        use serde_json::json;
        let mut q = Queue::default();
        let v = wire::example(0);
        let mut sections = Vec::new();
        let mut frames = Vec::new();
        for revision in 1..=3 {
            sections.push(json!({"kind":"list","entries":[{"to":format!("item:{revision}"),"label":"x".repeat(500)}]}));
            let bytes = crate::agent::panel::draft(&json!({"title":"Growing","sections":sections})).unwrap();
            q.cells[0].panel(&v, bytes);
            frames.extend(q.freeze(6).frames(1, revision, frames.len() as u16 + 1).unwrap());
        }
        q.snapshot();
        frames.extend(q.freeze(6).frames(1, 4, frames.len() as u16 + 1).unwrap());
        q.cells[0].panel(&v, vec![]);
        frames.extend(q.freeze(6).frames(1, 5, frames.len() as u16 + 1).unwrap());
        fs::create_dir_all(fixtures()).unwrap();
        fs::write(fixtures().join("panels.bin"), frames.concat()).unwrap();
    }

    #[test]
    fn concurrent_drafts() {
        let mut q = Queue::default();
        let mut v = wire::example(0);
        v.preview = "Growing 🚀\n".repeat(180);
        let panel = crate::agent::panel::draft(&serde_json::json!({"title":"Live","sections":[
            {"kind":"facts","rows":[{"kind":"count","label":"Found","n":42}]},
            {"kind":"list","entries":[{"to":"item:8170","label":"a".repeat(1500)}]}
        ]})).unwrap();
        q.cells[0].offer(v.clone());
        q.cells[0].panel(&v, panel);
        let frames = q.freeze(6).frames(1,1,1).unwrap();
        assert!(!q.cells[0].dirty());
        assert!((2..=6).contains(&frames.len()));
        fs::create_dir_all(fixtures()).unwrap();
        fs::write(fixtures().join("drafts.bin"), frames.concat()).unwrap();
        q.snapshot();
        assert_eq!(q.cells[0].chunk, Some(0));
        q.cells[0].panel(&v, vec![]);
        assert_eq!(q.cells[0].panel_rev, 2);
        assert_eq!(v.panel(2, &[], 0)[22],1);
    }
}
