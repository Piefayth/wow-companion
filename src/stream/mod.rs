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
    sync::{Condvar, Mutex, MutexGuard},
    thread,
    time::{Duration, Instant},
};
pub use wire::Tool;
pub(crate) use wire::{CONVERSATIONS, Helper, Status, Step, View};
pub(crate) use crate::wire::{ACTIVE, DETAIL, LABEL, PREVIEW, STEPS, THOUGHT};
#[cfg(test)]
pub(crate) use wire::PANEL_CHUNK;

pub(crate) fn conversation(slot: &str) -> Option<u8> {
    wow_companion_voice::Slot::conversation(slot).map(wow_companion_voice::Slot::index)
}
use wire::Batch;

// Two confirmations, their gap and six frames at 60 Hz. Measure on the trial client.
const SPACING: Duration = Duration::from_millis(650);
// A missed check, two 150 ms confirmations, the idle gaps, and frame delays at 8 FPS.
const COOLDOWN: Duration = Duration::from_millis(1250);

#[derive(Default)]
struct Cell {
    conv: u8,
    latest: View,
    activity: bool,
    chat: Option<usize>,
    panel: Panel,
    next_panel: Option<Panel>,
    repeat_panel: bool,
    repeat_chat: bool,
    chunk: Option<usize>,
    retired: (u64, u32),
}

impl Cell {
    fn dirty(&self) -> bool {
        self.activity || self.chat.is_some() || self.chunk.is_some()
    }

    fn snapshot(&mut self) {
        self.activity = self.latest.revision > 0;
        if self.chat.is_some_and(|at| at > 0) { self.repeat_chat = true; }
        else if self.activity { self.chat = Some(0); }
        if self.chunk.is_some_and(|at| at > 0) { self.repeat_panel = true; }
        else if self.panel.rev > 0 { self.chunk = Some(0); }
    }

    fn accept(&mut self, v: &View) -> bool {
        let key = (v.lead_job, v.attempt);
        let old = (self.latest.lead_job, self.latest.attempt);
        if key <= self.retired || key < old { return false }
        if key > old {
            self.latest = View { conv: v.conv, lead_job: v.lead_job, attempt: v.attempt, ..View::default() };
            self.activity = false;
            self.chat = None;
            self.repeat_chat = false;
        }
        true
    }

    fn offer(&mut self, v: View) {
        if !self.accept(&v) { return }
        let old = &self.latest;
        if (v.round, v.revision) <= (old.round, old.revision) { return }
        let offset = self.chat.unwrap_or(old.preview.len());
        if old.round != v.round || (self.chat.is_some() && v.preview.len() == offset && offset > 0)
            || !v.preview.starts_with(&old.preview[..offset])
            || (v.omitted != old.omitted && v.preview.len() == offset) {
            self.chat = Some(0);
            self.repeat_chat = false;
        } else if v.preview.len() != offset {
            self.chat = Some(offset);
        }
        self.activity |= old.revision == 0 || old.round != v.round || !old.same_activity(&v);
        self.latest = v;
    }

    // A revision no newer than one this cell holds is already on its way.
    fn set_panel(&mut self, edit: Panel) {
        let newest = self.next_panel.as_ref().map_or(self.panel.rev, |next| next.rev);
        if edit.rev <= newest { return }
        if self.chunk.is_some_and(|i| i > 0) {
            self.next_panel = Some(edit);
        } else {
            self.panel = edit;
            self.chunk = Some(0);
        }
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
                self.chat = if end < v.preview.len() { Some(end) }
                    else { std::mem::take(&mut self.repeat_chat).then_some(0) };
            }
            2 if let Some(i) = self.chunk => {
                let p = &self.panel;
                if !batch.push(&wire::panel_record(self.conv, p, i), slots) { return false }
                if (i+1)*wire::PANEL_CHUNK < p.bytes.len() {
                    self.chunk = Some(i+1);
                } else if let Some(next) = self.next_panel.take() {
                    self.panel = next;
                    self.repeat_panel = false;
                    self.chunk = Some(0);
                } else {
                    self.chunk = std::mem::take(&mut self.repeat_panel).then_some(0);
                }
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
        Self {
            cells: (0..CONVERSATIONS).map(|i| Cell { conv: i as u8, ..Cell::default() }).collect(),
            first: 0,
            session: None,
            earliest: None,
        }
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
                c.latest = View::default();
                c.activity = false;
                c.chat = None;
                c.repeat_chat = false;
                c.retired = c.retired.max(key);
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

/// The queue, whoever panicked holding it: its callers include the channel's
/// only writer (`panel`, a kept hold's step), which a poisoned lock must not
/// unwind.
fn queue() -> MutexGuard<'static, Option<Queue>> {
    QUEUE.lock().unwrap_or_else(|p| p.into_inner())
}

fn joined(session: u64) {
    if let Some(q) = queue().as_mut() {
        if q.session != Some(session) {
            q.session = Some(session);
            q.snapshot();
            MOVED.notify_one();
        }
    }
}

pub(crate) fn snapshot() {
    if let Some(q) = queue().as_mut() {
        q.snapshot();
        MOVED.notify_one();
    }
}

pub(crate) fn offer(view: View) {
    if view.valid() {
        if let Some(q) = queue().as_mut() {
            q.cells[view.conv as usize].offer(view);
            MOVED.notify_one();
        }
    }
}

/// Revision orders the queue. The bytes carry the whole value.
#[derive(Clone, Debug, Default, PartialEq)]
pub(crate) struct Panel {
    pub(crate) rev: u64,
    pub(crate) bytes: Vec<u8>,
}

/// Stream a panel revision: the panels carrier's, run by the sender once
/// inbox.json keeps its hold (src/turn/draft.rs `watch`).
pub(crate) fn panel(conv: u8, panel: Panel) {
    if let Some(q) = queue().as_mut() {
        q.cells[conv as usize].set_panel(panel);
        MOVED.notify_one();
    }
}

pub(crate) fn retire(conv: u8, lead: u64, attempt: u32) {
    if let Some(q) = queue().as_mut() {
        q.retire(conv, lead, attempt)
    }
}

pub(crate) fn maintain(addons: &Path) {
    if let Err(err) = bank::maintain(addons) {
        eprintln!("stream maintenance: {err}")
    }
}

pub(crate) fn start(addons: &Path) -> io::Result<()> {
    let mut worker = WORKER.lock().unwrap_or_else(|p| p.into_inner());
    if worker.is_some() {
        return Err(io::Error::other("stream writer already started"));
    }
    let mut bank = bank::Bank::open(addons)?;
    let cleanup = leftover(&bank)?;
    bank.check()?;
    inbox::advertise_stream(Some(bank.join()));
    *queue() = Some(Queue::default());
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
                *queue() = None;
                inbox::advertise_stream(None)
            })?,
    );
    Ok(())
}

struct Withdraw;
impl Drop for Withdraw {
    fn drop(&mut self) {
        *queue() = None;
        inbox::advertise_stream(None);
    }
}

pub(crate) fn close() {
    let mut worker = WORKER.lock().unwrap_or_else(|p| p.into_inner());
    *queue() = None;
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
        let mut guard = queue();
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
            // nothing due: what moves the queue (an offer, a panel) wakes it
            match next.into_iter().chain(due).min() {
                Some(wake) => drop(MOVED.wait_timeout(guard, wake.saturating_duration_since(now)).unwrap_or_else(|p| p.into_inner())),
                None => drop(MOVED.wait(guard).unwrap_or_else(|p| p.into_inner())),
            }
            continue;
        }
        let records = q.freeze(wire::FRAMES.min((wire::CAPACITY + 1 - bank.state.next_slot) as usize));
        drop(guard);
        let s = &bank.state;
        let frames = records.frames(s.generation, s.next_seq, s.next_slot)?;
        let at = publish(bank, &frames, bank::Bank::check, inbox::advertise_stream)?;
        if let Some(q) = queue().as_mut() { q.earliest = Some(at + SPACING); }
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

/// Headless FSB2 font pump for full-stack offline simulation (`tools/wowsim/rust_bridge.py`).
/// WoWSim's in-memory bank takes the same complete frames as the font writer.
pub(crate) fn sim_frames() -> io::Result<()> {
    #[derive(serde::Deserialize)]
    struct Request {
        slot: String, rev: u64, page: u64, job: u64, writer: u64, body: serde_json::Value,
        generation: u32, seq: u16, first: u16,
    }
    let r: Request = serde_json::from_reader(io::stdin().lock())?;
    let slot = wow_companion_voice::Slot::conversation(&r.slot).ok_or_else(|| io::Error::other("unknown conversation"))?;
    let (_, bytes) = crate::wire::panel(slot.key(), r.rev, r.page, r.job, r.writer, &r.body)?;
    let mut queue = Queue::default();
    queue.cells[slot.index() as usize].set_panel(Panel { rev: r.rev, bytes });
    let frames = queue.freeze(wire::FRAMES).frames(r.generation, r.seq, r.first)?;
    Ok(serde_json::to_writer(io::stdout().lock(), &frames)?)
}

/// Reads JSON line ops on stdin, takes the daemon's pass over real panel files from `LOCALAPPDATA` (`draft::sim_carry`), encodes
/// real `Queue`/`wire`/`ttf` frames into `dir/Bank/NNNNN.ttf`, and prints JSON emission lines.
/// `carry_panels`: the daemon's pass over the panel files, streaming only
/// (src/turn/draft.rs `sim_carry`).
pub(crate) fn sim_stream(dir: &Path, mut carry_panels: impl FnMut(&mut dyn FnMut(u8, Panel))) -> io::Result<()> {
    use std::io::{BufRead, Write};
    let bank_dir = dir.join("Bank");
    fs::create_dir_all(&bank_dir)?;
    fs::write(dir.join("Cal.ttf"), ttf::FONT.calibration())?;
    let mut queue = Queue::default();
    let generation: u32 = 1;
    let mut next_seq: u16 = 1;
    let mut next_slot: u16 = 1;
    let mut font = vec![0u8; ttf::BLANK.len()];
    let mut out = io::stdout().lock();
    writeln!(out, "{}", serde_json::json!({
        "ready": true,
        "join": { "v": 2, "generation": generation, "capacity": wire::CAPACITY, "next_slot": next_slot, "next_seq": next_seq }
    }))?;
    out.flush()?;

    let flush = |queue: &mut Queue, next_seq: &mut u16, next_slot: &mut u16, font: &mut Vec<u8>| -> io::Result<Vec<serde_json::Value>> {
        let mut emitted = Vec::new();
        while queue.cells.iter().any(Cell::dirty) && *next_slot <= wire::CAPACITY {
            let room = wire::FRAMES.min((wire::CAPACITY + 1 - *next_slot) as usize);
            let batch = queue.freeze(room);
            let frames = batch.frames(generation, *next_seq, *next_slot)?;
            let seq = *next_seq;
            let first = *next_slot;
            let b = bell(seq);
            let mut files = Vec::with_capacity(frames.len());
            for (i, frame) in frames.iter().enumerate() {
                let slot = first + i as u16;
                ttf::FONT.encode(frame, font)?;
                let path = bank_dir.join(format!("{slot:05}.ttf"));
                fs::write(&path, &*font)?;
                files.push(serde_json::json!({ "slot": slot, "file": path.display().to_string() }));
            }
            *next_slot += frames.len() as u16;
            *next_seq += 1;
            emitted.push(serde_json::json!({ "seq": seq, "bell": b, "first_slot": first, "frames": files }));
        }
        Ok(emitted)
    };

    for line in io::stdin().lock().lines() {
        let line = line?;
        if line.trim().is_empty() { continue }
        let req: serde_json::Value = serde_json::from_str(&line).map_err(io::Error::other)?;
        match req.get("op").and_then(|v| v.as_str()) {
            Some("poll") => {
                carry_panels(&mut |conv, panel| queue.cells[conv as usize].set_panel(panel));
                let emitted = flush(&mut queue, &mut next_seq, &mut next_slot, &mut font)?;
                writeln!(out, "{}", serde_json::json!({ "ok": true, "emitted": emitted, "next_seq": next_seq, "next_slot": next_slot }))?;
            }
            Some("view") => {
                let slot_name = req.get("slot").and_then(|v| v.as_str()).unwrap_or("");
                let conv = conversation(slot_name).ok_or_else(|| io::Error::other(format!("unknown slot {slot_name}")))?;
                let view = View {
                    conv,
                    lead_job: req.get("lead").and_then(|v| v.as_u64()).unwrap_or(1),
                    attempt: req.get("attempt").and_then(|v| v.as_u64()).unwrap_or(1) as u32,
                    round: req.get("round").and_then(|v| v.as_u64()).unwrap_or(0) as u32,
                    revision: req.get("revision").and_then(|v| v.as_u64()).unwrap_or(1) as u32,
                    phase: req.get("phase").and_then(|v| v.as_u64()).unwrap_or(1) as u8,
                    detail: req.get("detail").and_then(|v| v.as_str()).unwrap_or("").into(),
                    caption: req.get("caption").and_then(|v| v.as_str()).unwrap_or("").into(),
                    preview: req.get("preview").and_then(|v| v.as_str()).unwrap_or("").into(),
                    ..View::default()
                };
                if !view.valid() { return Err(io::Error::other("invalid stream view")); }
                queue.cells[conv as usize].offer(view);
                let emitted = flush(&mut queue, &mut next_seq, &mut next_slot, &mut font)?;
                writeln!(out, "{}", serde_json::json!({ "ok": true, "emitted": emitted, "next_seq": next_seq, "next_slot": next_slot }))?;
            }
            Some("snapshot") => {
                queue.snapshot();
                let emitted = flush(&mut queue, &mut next_seq, &mut next_slot, &mut font)?;
                writeln!(out, "{}", serde_json::json!({ "ok": true, "emitted": emitted, "next_seq": next_seq, "next_slot": next_slot }))?;
            }
            Some("quit") => break,
            other => return Err(io::Error::other(format!("unknown sim-stream op: {other:?}"))),
        }
        out.flush()?;
    }
    Ok(())
}

#[cfg(test)]
pub(crate) struct Fixtures(pub std::path::PathBuf);

#[cfg(test)]
impl Drop for Fixtures {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[cfg(test)]
pub(crate) fn fixtures() -> Fixtures {
    use std::sync::atomic::{AtomicUsize, Ordering};
    static NEXT: AtomicUsize = AtomicUsize::new(0);
    loop {
        let name = format!(
            "wc-stream-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        );
        let path = std::env::temp_dir().join(name);
        match fs::create_dir(&path) {
            Ok(()) => return Fixtures(path),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => panic!("creating {}: {e}", path.display()),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::wire::PANEL;

    #[test]
    fn rust_frames_decode_in_lua() {
        let dir = &fixtures().0;
        ttf::tests::fixed_layout_and_independent_checksums(dir);
        wire::tests::maximum_activity_roundtrip(dir);
        wire::tests::limits_and_unicode(dir);
        exact_prefix_edit_replaces_an_unfinished_draft(dir);
        progressive_panels(dir);
        concurrent_drafts(dir);
        let decoded = std::process::Command::new("python")
            .args([
                "-I",
                "tools/guard.py",
                "tools/test_stream_channel.py",
                "--fixtures",
            ])
            .arg(dir)
            .output()
            .unwrap();
        assert!(
            decoded.status.success(),
            "{}{}",
            String::from_utf8_lossy(&decoded.stdout),
            String::from_utf8_lossy(&decoded.stderr)
        );
    }

    fn exact_prefix_edit_replaces_an_unfinished_draft(dir: &std::path::Path) {
        for (name, unit) in [("ascii", "a"), ("utf8", "界")] {
            let mut q = Queue::default();
            let mut v = wire::example(0);
            v.preview = unit.repeat(6000 / unit.len());
            q.cells[0].offer(v.clone());
            let mut frames = q.freeze(6).frames(1,1,1).unwrap();
            assert_eq!(q.cells[0].chat, Some(4950));
            v.preview.truncate(4950);
            v.revision += 1;
            q.cells[0].offer(v);
            assert_eq!(q.cells[0].chat, Some(0));
            frames.extend(q.freeze(6).frames(1,2,7).unwrap());
            fs::write(dir.join(format!("prefix-{name}.bin")), frames.concat()).unwrap();
        }
    }

    fn panel(rev: u64, bytes: Vec<u8>) -> Panel {
        Panel { rev, bytes }
    }

    #[test]
    fn a_panel_no_newer_than_one_held_is_already_on_its_way() {
        let mut q = Queue::default();
        q.cells[0].set_panel(panel(5, vec![5]));
        q.cells[0].set_panel(panel(4, vec![4]));
        q.cells[0].set_panel(panel(5, vec![6]));
        assert_eq!(q.cells[0].panel, panel(5, vec![5]));
        q.freeze(6);
        q.cells[0].set_panel(panel(9, vec![9; PANEL]));
        q.freeze(1);
        q.cells[0].set_panel(panel(12, vec![12]));
        q.cells[0].set_panel(panel(11, vec![11]));
        assert_eq!(q.cells[0].next_panel, Some(panel(12, vec![12])));
    }

    #[test]
    fn repeated_resync_and_replacement_finish_the_admitted_panel() {
        let mut q = Queue::default();
        for rev in 1..=6 {
            q.cells[0].set_panel(panel(rev, vec![rev as u8; PANEL]));
            q.snapshot();
            q.snapshot();
            q.freeze(1);
            if rev < 6 {
                assert_eq!(q.cells[0].panel.rev, 1);
                assert_eq!(q.cells[0].chunk, Some(rev as usize));
            }
        }
        assert_eq!(q.cells[0].panel.rev, 6);
        assert_eq!(q.cells[0].chunk, Some(0));
        q.freeze(6);
        assert!(!q.cells[0].dirty());
    }

    #[test]
    fn growing_replaced_and_joined() {
        let mut q = Queue::default();
        let mut v = wire::example(0);
        v.preview = "a".repeat(PREVIEW - 4);
        q.cells[0].offer(v.clone());
        assert_eq!(q.freeze(6).frames(1,1,1).unwrap().len(), 6);
        assert_eq!(q.cells[0].chat, Some(wire::CHUNK * 5));
        q.snapshot();
        assert_eq!(q.cells[0].chat, Some(wire::CHUNK * 5));
        for _ in 0..6 { q.freeze(6); }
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
            cell.set_panel(panel(1, vec![1; PANEL]));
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

    fn encoded(rev: u64, body: serde_json::Value) -> Panel {
        panel(rev, crate::wire::panel("", rev, 1, 7, 7, &body).unwrap().1)
    }

    fn progressive_panels(dir: &std::path::Path) {
        use serde_json::json;
        let mut q = Queue::default();
        let mut sections = Vec::new();
        let mut frames = Vec::new();
        for revision in 1..=3 {
            sections.push(json!({"kind":"list","entries":[{"to":format!("item:{revision}"),"label":"x".repeat(500)}]}));
            q.cells[0].set_panel(encoded(revision.into(), json!({"title":"Growing","sections":sections})));
            frames.extend(q.freeze(6).frames(1, revision, frames.len() as u16 + 1).unwrap());
        }
        q.snapshot();
        frames.extend(q.freeze(6).frames(1, 4, frames.len() as u16 + 1).unwrap());
        q.cells[0].set_panel(encoded(4, serde_json::Value::Null));
        frames.extend(q.freeze(6).frames(1, 5, frames.len() as u16 + 1).unwrap());
        fs::write(dir.join("panels.bin"), frames.concat()).unwrap();
        let (_, bytes) = crate::wire::panel("", 42, 40, 1, 3, &json!(null)).unwrap();
        q.cells[0].set_panel(panel(42, bytes));
        fs::write(dir.join("close.bin"), q.freeze(1).frames(1, 2, 2).unwrap().concat()).unwrap();
    }

    fn concurrent_drafts(dir: &std::path::Path) {
        let mut q = Queue::default();
        let mut v = wire::example(0);
        v.preview = "Growing 🚀\n".repeat(180);
        let panel = encoded(1, serde_json::json!({"title":"Live","sections":[
            {"kind":"facts","rows":[{"kind":"count","label":"Found","n":42}]},
            {"kind":"list","entries":[{"to":"item:8170","label":"a".repeat(1500)}]}
        ]}));
        q.cells[0].offer(v.clone());
        q.cells[0].set_panel(panel);
        let frames = q.freeze(6).frames(1,1,1).unwrap();
        assert!(!q.cells[0].dirty());
        assert!((2..=6).contains(&frames.len()));
        fs::write(dir.join("drafts.bin"), frames.concat()).unwrap();
        q.snapshot();
        assert_eq!(q.cells[0].chunk, Some(0));
        q.cells[0].set_panel(encoded(2, serde_json::Value::Null));
        assert_eq!(q.cells[0].panel.rev, 2);
        assert_eq!(q.cells[0].panel, encoded(2, serde_json::Value::Null));
        // Retiring a finished job preserves the slot's live panel.
        q.retire(0, 42, 1);
        assert_eq!(q.cells[0].panel.rev, 2);
    }
}
