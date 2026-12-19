//! FSB2 carries contiguous pieces of a byte edit. Only a completed edit can be a base.
use flate2::{Compression, write::ZlibEncoder};
use std::io::{self, Write};

pub const CAPACITY: u16 = 8192;
pub const FRAMES: usize = 6;
const PLAIN: usize = 1024;
const WIRE: usize = 1020;
const HEADER: usize = 2 * size_of::<u32>() + 3 * size_of::<u16>();

// A range is literal, unchanged at the same position, or filled with one byte.
// Compute the minimum byte cost for each prefix. Literal starts minimize
// cost[start] - start. A copy or fill can start at the beginning of its run
// because truncating an edit never increases its cost.
fn edit(old: &[u8], new: &[u8]) -> Vec<u8> {
    let mut prefixes = Vec::with_capacity(new.len() + 1);
    prefixes.push((0, 0, 0));
    let (mut literal, mut same, mut run) = (0, 0, 0);
    for (i, &byte) in new.iter().enumerate() {
        if prefixes[i].0 < prefixes[literal].0 + i - literal { literal = i }
        if old.get(i) != Some(&byte) { same = i + 1 }
        if i > 0 && new[i-1] != byte { run = i }
        let mut best = (prefixes[literal].0 + 3 + i + 1 - literal, literal, 0);
        if same <= i { best = best.min((prefixes[same].0 + 3, same, 1)) }
        prefixes.push(best.min((prefixes[run].0 + 4, run, 2)));
    }
    let mut end = new.len();
    let mut out = vec![0; prefixes[end].0];
    while end > 0 {
        let (_, start, op) = prefixes[end];
        let at = prefixes[start].0;
        out[at] = op;
        out[at+1..at+3].copy_from_slice(&u16::try_from(end - start).unwrap().to_be_bytes());
        match op {
            0 => out[at+3..prefixes[end].0].copy_from_slice(&new[start..end]),
            2 => out[at+3] = new[start],
            _ => {}
        }
        end = start;
    }
    out
}

struct Parts {
    id: u32,
    base: u32,
    bytes: Vec<u8>,
    at: usize,
}

#[derive(Default)]
pub(super) struct Lane {
    last: (u32, Vec<u8>),
    pending: Option<Vec<u8>>,
    sending: Option<Parts>,
}

impl Lane {
    pub fn offer(&mut self, bytes: Vec<u8>) { self.pending = Some(bytes) }

    pub fn dirty(&self) -> bool { self.pending.is_some() || self.sending.is_some() }

    pub fn snapshot(&mut self) {
        let (id, bytes) = std::mem::take(&mut self.last);
        if id != 0 { self.pending.get_or_insert(bytes); }
    }

    pub fn retire(&mut self) {
        self.last = Default::default();
        self.pending = None;
    }

    // Finish every admitted edit, even across retire, replacement and repeated
    // joins. Its successor can only start after the reader has seen its end.
    pub fn emit(&mut self, batch: &mut Batch) -> bool {
        if !self.dirty() { return true }
        let Some((id, frame)) = batch.room() else { return false };
        let p = self.sending.get_or_insert_with(|| {
            let next = self.pending.take().unwrap();
            let (base, old) = std::mem::replace(&mut self.last, (id, next));
            Parts { id, base, bytes: edit(&old, &self.last.1), at: 0 }
        });
        let n = (WIRE - HEADER - frame.len()).min(p.bytes.len() - p.at);
        frame.extend(p.id.to_be_bytes());
        frame.extend(p.base.to_be_bytes());
        for value in [p.at, p.bytes.len(), n] {
            frame.extend(u16::try_from(value).unwrap().to_be_bytes());
        }
        frame.extend(&p.bytes[p.at..p.at+n]);
        p.at += n;
        if p.at == p.bytes.len() { self.sending = None }
        true
    }
}

pub(super) struct Batch {
    first: u16,
    slots: usize,
    bodies: Vec<Vec<u8>>,
}

impl Batch {
    pub fn new(first: u16, slots: usize) -> Self {
        Self { first, slots, bodies: Vec::new() }
    }

    // The journal already reserves every byte position once per generation.
    fn room(&mut self) -> Option<(u32, &mut Vec<u8>)> {
        if self.bodies.last().is_none_or(|b| b.len() + HEADER >= WIRE) {
            if self.bodies.len() == self.slots { return None }
            self.bodies.push(Vec::new());
        }
        let slot = self.first as usize + self.bodies.len() - 1;
        let frame = self.bodies.last_mut().unwrap();
        Some(((slot * PLAIN + frame.len()) as u32, frame))
    }

    pub fn frames(self, generation: u32, seq: u16) -> io::Result<Vec<Vec<u8>>> {
        let first = self.first;
        if !(1..=FRAMES).contains(&self.bodies.len()) || generation == 0 || seq == 0
            || first < seq || first > CAPACITY || first + self.bodies.len() as u16 > CAPACITY + 1 {
            return Err(io::ErrorKind::InvalidInput.into());
        }
        let end = first + self.bodies.len() as u16 - 1;
        self.bodies.iter().enumerate().map(|(i, raw)| {
            let body = Body::pack(raw)?.ok_or(io::ErrorKind::InvalidData)?;
            Ok(body.frame(generation, seq, first + i as u16, end))
        }).collect()
    }
}

struct Body {
    plain: usize,
    bytes: Vec<u8>,
}

impl Body {
    fn pack(raw: &[u8]) -> io::Result<Option<Self>> {
        if !(1..=PLAIN).contains(&raw.len()) {
            return Ok(None);
        }
        let mut z = ZlibEncoder::new(Vec::new(), Compression::fast());
        z.write_all(raw)?;
        let compressed = z.finish()?;
        let bytes = if compressed.len() < raw.len() {
            compressed
        } else {
            raw.to_vec()
        };
        Ok((bytes.len() <= WIRE).then_some(Self {
            plain: raw.len(),
            bytes,
        }))
    }

    fn frame(self, generation: u32, seq: u16, slot: u16, end: u16) -> Vec<u8> {
        let mut dst = Vec::with_capacity(23 + self.bytes.len());
        dst.extend(b"FSB2");
        dst.push((self.bytes.len() < self.plain) as u8 | ((slot < end) as u8) << 1);
        dst.extend(generation.to_be_bytes());
        for n in [seq, slot, end, self.plain as u16, self.bytes.len() as u16] {
            dst.extend(n.to_be_bytes());
        }
        dst.extend(self.bytes);
        dst.extend(crc32fast::hash(&dst).to_be_bytes());
        dst
    }
}

/// Only complete, previously reserved frames may be skipped after a crash.
pub fn valid(frame: &[u8], generation: u32, seq: u16, slot: u16, end: u16) -> bool {
    if frame.len() < 23 {
        return false;
    }
    let get = |i| u16::from_be_bytes([frame[i], frame[i + 1]]);
    let (plain, n) = (get(15) as usize, get(17) as usize);
    &frame[..4] == b"FSB2"
        && frame[5..9] == generation.to_be_bytes()
        && (get(9), get(11), get(13)) == (seq, slot, end)
        && (1..=PLAIN).contains(&plain)
        && (1..=WIRE).contains(&n)
        && n <= plain
        && frame[4] == (n < plain) as u8 | ((slot < end) as u8) << 1
        && frame.len() >= 23 + n
        && frame[19 + n..23 + n] == crc32fast::hash(&frame[..19 + n]).to_be_bytes()
        && frame[23 + n..].iter().all(|&b| b == 0)
}

#[cfg(test)]
use super::View;
#[cfg(test)]
pub fn example(conv: u8) -> View {
    View {
        conv,
        phase: 4,
        lead_job: 42,
        attempt: 1,
        revision: 1,
        caption: "Hi".into(),
        ..View::default()
    }
}

#[cfg(test)]
pub(super) mod tests {
    use super::*;
    use crate::wire::{CAPTION, DETAIL, LABEL, PREVIEW, STEPS, THOUGHT, preview::{Helper, Status, Step, Tool}};

    #[test]
    fn short_ranges_pay_their_actual_cost() {
        assert_eq!(edit(b"abcdef", b"abcdeg"), [1,0,5,0,0,1,b'g']);
        assert_eq!(edit(b"abcdef", b"aXcYeZ"), b"\0\0\x06aXcYeZ");
        assert_eq!(edit(&[], b"aaaaa"), [2,0,5,b'a']);
    }


    pub(in crate::stream) fn maximum_activity_roundtrip(dir: &std::path::Path) {
        let mut v = example(0);
        v.detail = "x".repeat(DETAIL);
        v.caption = "c".repeat(CAPTION);
        v.thought = "🚀".repeat(THOUGHT / 4);
        v.total_steps = u16::MAX;
        v.active_tools = 1;
        v.active_helpers = 1;
        v.steps = vec![Step { tool: Tool::Read, status: Status::Done, secs: u16::MAX, label: "é".repeat(LABEL / 2), helper: None }; STEPS];
        v.steps[0].tool = Tool::Helper;
        v.steps[0].label = "Researcher".into();
        v.steps[0].helper = Some(Helper { id: 42, child: "é".repeat(LABEL / 2) });
        v.steps[0].status = Status::Running;
        v.steps[1].status = Status::Failed;
        assert!(v.valid());
        let mut batch = Batch::new(1, 1);
        let mut lane = Lane::default();
        lane.offer(v.activity_bytes());
        assert!(lane.emit(&mut batch) && !lane.dirty());
        let raw = &batch.bodies[0];
        let packed = Body::pack(raw).unwrap().unwrap();
        let mut decoded = Vec::new();
        std::io::copy(&mut flate2::read::ZlibDecoder::new(&packed.bytes[..]), &mut decoded).unwrap();
        assert_eq!(&decoded, raw);
        // The Lua oracle reads this uncompressed fixture with the production decoder.
        let frame = Body { plain: raw.len(), bytes: raw.clone() }.frame(1, 1, 1, 1);
        assert!(valid(&frame, 1, 1, 1, 1));
        std::fs::write(dir.join("activity.bin"), frame).unwrap();
        for change in [
            |v: &mut View| v.steps[0].secs -= 1,
            |v: &mut View| v.steps[0].helper.as_mut().unwrap().child.clear(),
            |v: &mut View| v.total_steps -= 1,
            |v: &mut View| v.thought.clear(),
        ] {
            let mut other = v.clone();
            change(&mut other);
            assert!(!v.same_activity(&other));
        }
    }

    #[test]
    fn rejects_invalid_activity() {
        let mut v = example(0);
        v.total_steps = 1;
        v.steps.push(Step { tool: Tool::Read, status: Status::Done, secs: 0, label: "a".into(), helper: None });
        assert!(v.valid());
        for corrupt in [
            |v: &mut View| v.thought = "x".repeat(THOUGHT + 1),
            |v: &mut View| v.detail.push('\n'),
            |v: &mut View| v.steps[0].label = "x".repeat(LABEL + 1),
            |v: &mut View| v.steps[0].label.clear(),
            |v: &mut View| v.steps[0].status = Status::Running,
            |v: &mut View| { v.tool = 1; v.tool_event = 1; v.detail = "a".into(); },
            |v: &mut View| v.total_steps = 0,
            |v: &mut View| v.steps = vec![v.steps[0].clone(); STEPS + 1],
        ] {
            let mut bad = v.clone();
            corrupt(&mut bad);
            assert!(!bad.valid());
        }
    }

    pub(in crate::stream) fn limits_and_unicode(dir: &std::path::Path) {
        let mut v = example(0);
        v.preview = "🚀".repeat(PREVIEW/4);
        assert!(v.valid());
        v.preview.push('x');
        assert!(!v.valid());
        assert_eq!(crate::message::clip("ab\r\nc\t\0|", DETAIL, true).0, "ab\nc  |");
        // Uniform symbols and unique adjacent pairs leave DEFLATE no matches.
        let noise: Vec<_> = (0u16..513)
            .flat_map(|i| [i as u8, (i + 2 * (i / 256)) as u8])
            .collect();
        assert_eq!(
            noise
                .windows(2)
                .collect::<std::collections::HashSet<_>>()
                .len(),
            noise.len() - 1
        );
        for n in 1020..=1025 {
            assert_eq!(Body::pack(&noise[..n]).unwrap().is_some(), n <= 1020);
            assert_eq!(Body::pack(&vec![0; n]).unwrap().is_some(), n <= 1024);
        }
        assert!(!View { lead_job: 1 << 53, ..example(0) }.valid());
        let mut batch = Batch::new(1, 1);
        for i in 0..6 {
            let mut lane = Lane::default();
            lane.offer(example(i).activity_bytes());
            assert!(lane.emit(&mut batch) && !lane.dirty());
        }
        let frames = batch.frames(1, 1).unwrap();
        assert_eq!(frames.len(), 1);
        assert_eq!(frames[0][4], 1);
        let mut font = vec![0; super::super::ttf::BLANK.len()];
        super::super::ttf::FONT
            .encode(&frames[0], &mut font)
            .unwrap();
        std::fs::write(dir.join("Batch.ttf"), font).unwrap();
    }
}
