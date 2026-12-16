//! FSB2 envelope, version 4 records. Each record fits without compression.

use flate2::{Compression, write::ZlibEncoder};
use std::io::{self, Write};

// The destination byte is independent of the six-frame publication budget.
// 0..=5 retain their original IDs, 6..=254 are c1..=c249, 255 is dictation.
pub const CONVERSATIONS: usize = wow_companion_voice::Slot::COUNT;
pub const CAPACITY: u16 = 8192;
const PLAIN: usize = 1024;
pub const WIRE: usize = 1020;
pub(crate) const DETAIL: usize = 160;
pub(crate) const PREVIEW: usize = 16 * 1024;
const HEADER: usize = 22;
pub const CHUNK: usize = WIRE - 1 - HEADER - 7;
// a panel record's tail before its data (`panel_record`)
const PANEL_TAIL: usize = 3 + 8 + 2;
pub const PANEL_CHUNK: usize = WIRE - 1 - HEADER - PANEL_TAIL;
pub const PANEL: usize = 6 * PANEL_CHUNK;
const CAPTION: usize = 112;
pub(crate) const THOUGHT: usize = 140;
pub(crate) const LABEL: usize = 64;
pub(crate) const STEPS: usize = 8;
pub(crate) const ACTIVE: u16 = 256;
const _: () = assert!(1 + HEADER + 13 + DETAIL + CAPTION + THOUGHT + STEPS * (5 + LABEL) <= WIRE);

#[derive(Clone, Copy, Debug, PartialEq)]
#[repr(u8)]
pub enum Tool { Read = 1, Search, Web, Command, Edit, Helper, Other }

#[derive(Clone, Copy, Debug, PartialEq)]
#[repr(u8)]
pub enum Status { Running = 1, Done, Failed }

#[derive(Clone, Debug, PartialEq)]
pub struct Helper {
    pub id: u32,
    pub child: String,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Step {
    pub tool: Tool,
    pub status: Status,
    pub secs: u16,
    pub label: String,
    pub helper: Option<Helper>,
}

impl Step {
    // A printable subrecord inside the existing 64-byte label. Older readers
    // display it verbatim. Only the round-local ordinal leaves the reducer.
    fn wire_label(&self) -> std::borrow::Cow<'_, str> {
        let Some(helper) = &self.helper else { return self.label.as_str().into() };
        let prefix = format!("#{} ", helper.id);
        let room = LABEL - prefix.len();
        let role = self.label.replace('·', "-");
        if helper.child.is_empty() {
            return format!("{prefix}{}", clip(&role, room, false).0).into();
        }
        let role = clip(&role, room / 2, false).0;
        let child = clip(&helper.child, room - role.len() - " · ".len(), false).0;
        format!("{prefix}{role} · {child}").into()
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct View {
    pub conv: u8,
    pub phase: u8,
    pub tool: u8,
    pub tool_event: u8,
    pub omitted: bool,
    pub active_tools: u16,
    pub active_helpers: u16,
    pub total_steps: u16,
    pub steps: Vec<Step>,
    pub thought: String,
    pub lead_job: u64,
    pub attempt: u32,
    pub round: u32,
    pub revision: u32,
    pub detail: String,
    pub preview: String,
    pub caption: String,
}

pub(crate) fn clip(s: &str, limit: usize, tail: bool) -> (String, bool) {
    let mut out = String::with_capacity(limit.min(s.len()));
    let mut chars = s.chars();
    let mut clipped = false;
    while let Some(mut c) = if tail {
        chars.next_back()
    } else {
        chars.next()
    } {
        if tail && c == '\n' && chars.as_str().ends_with('\r') {
            chars.next_back();
        } else if !tail && c == '\r' && chars.as_str().starts_with('\n') {
            chars.next();
            c = '\n';
        } else if c.is_control() && c != '\n' {
            c = ' ';
        }
        if out.len() + c.len_utf8() > limit {
            clipped = true;
            break;
        }
        out.push(c);
    }
    (
        if tail {
            out.chars().rev().collect()
        } else {
            out
        },
        clipped,
    )
}

impl View {
    pub fn valid(&self) -> bool {
        let line = |s: &str, max| s.len() <= max && !s.chars().any(char::is_control);
        let running = (self.active_tools as usize).min(STEPS);
        let helpers = self.steps.iter().take(running).filter(|s| s.tool == Tool::Helper).count() as u16;
        let event = match self.tool_event {
            0 => self.tool == 0,
            1 => self.tool != 0 && self.active_tools > 0,
            2 | 3 => self.tool != 0 && self.total_steps > self.active_tools,
            _ => false,
        };
        (self.conv as usize) < CONVERSATIONS && self.phase <= 8 && self.tool <= 7
            && event && (self.tool == 0 || (1..=LABEL).contains(&self.detail.len()))
            && self.active_tools <= ACTIVE.min(self.total_steps)
            && (helpers..=helpers + self.active_tools - running as u16).contains(&self.active_helpers)
            && self.steps.len() == (self.total_steps as usize).min(STEPS)
            && self.steps.iter().enumerate().all(|(i, s)| (s.status == Status::Running) == (i < running)
                && !s.label.is_empty() && line(&s.label, LABEL)
                && (s.tool == Tool::Helper) == s.helper.is_some()
                && s.helper.as_ref().is_none_or(|h| h.id > 0 && line(&h.child, LABEL)))
            && (1..1 << 53).contains(&self.lead_job) && self.attempt > 0 && self.revision > 0
            && line(&self.detail, DETAIL) && line(&self.caption, CAPTION) && line(&self.thought, THOUGHT)
            && self.preview.len() <= PREVIEW
    }

    fn header(&self, kind: u8, round: u32, revision: u32) -> Vec<u8> {
        let mut dst = vec![kind, self.conv];
        dst.extend(self.lead_job.to_be_bytes());
        for n in [self.attempt, round, revision] {
            dst.extend(n.to_be_bytes());
        }
        dst
    }

    pub fn same_activity(&self, other: &Self) -> bool {
        self.phase == other.phase && self.tool == other.tool && self.tool_event == other.tool_event
            && self.active_tools == other.active_tools && self.active_helpers == other.active_helpers
            && self.total_steps == other.total_steps && self.steps == other.steps && self.thought == other.thought
            && self.detail == other.detail && self.caption == other.caption
    }

    pub fn activity(&self) -> Vec<u8> {
        let mut dst = self.header(0, self.round, self.revision);
        dst.extend([self.phase, self.tool, self.tool_event]);
        dst.extend(self.active_tools.to_be_bytes());
        dst.extend(self.active_helpers.to_be_bytes());
        dst.extend(self.total_steps.to_be_bytes());
        dst.extend([self.detail.len() as u8, self.caption.len() as u8, self.thought.len() as u8, self.steps.len() as u8]);
        dst.extend(self.detail.as_bytes());
        dst.extend(self.caption.as_bytes());
        dst.extend(self.thought.as_bytes());
        for step in &self.steps {
            dst.extend([step.tool as u8, step.status as u8]);
            dst.extend(step.secs.to_be_bytes());
            let label = step.wire_label();
            dst.push(label.len() as u8);
            dst.extend(label.as_bytes());
        }
        dst
    }

    // Offset zero replaces the draft, including a zero-length reset.
    pub fn chat(&self, offset: usize) -> (Vec<u8>, usize) {
        let offset = if offset >= self.preview.len() { 0 } else { offset };
        let end = self.preview.floor_char_boundary((offset + CHUNK).min(self.preview.len()));
        let mut dst = self.header(1, self.round, self.revision);
        dst.push(self.omitted as u8);
        for n in [offset, self.preview.len(), end - offset] {
            dst.extend((n as u16).to_be_bytes());
        }
        dst.extend(&self.preview.as_bytes()[offset..end]);
        (dst, end)
    }
}

/// Slot-owned panel stream record (`kind = 2`). Panels belong to a conversation
/// slot rather than a running job: the header carries the panel's revision (8
/// bytes), the job whose page it is (8, 0 for none) and how many revisions back
/// its page began (4; src/turn/draft.rs `Snapshot`); its tail, the closed flag,
/// the chunk, the chunks, the job that wrote this revision (8, 0 for none) and
/// the chunk's length.
pub(crate) fn panel_record(conv: u8, panel: &super::Panel, index: usize) -> Vec<u8> {
    let bytes = &panel.bytes;
    let mut dst = Vec::with_capacity(HEADER + PANEL_TAIL + PANEL_CHUNK.min(bytes.len()));
    dst.extend([2, conv]);
    dst.extend(panel.rev.to_be_bytes());
    dst.extend(panel.job.to_be_bytes());
    dst.extend(u32::try_from(panel.rev - panel.page).unwrap_or(u32::MAX).to_be_bytes());
    let end = ((index + 1) * PANEL_CHUNK).min(bytes.len());
    let data = &bytes[index * PANEL_CHUNK..end];
    dst.extend([bytes.is_empty() as u8, index as u8, bytes.len().div_ceil(PANEL_CHUNK).max(1) as u8]);
    dst.extend(panel.writer.to_be_bytes());
    dst.extend((data.len() as u16).to_be_bytes());
    dst.extend(data);
    dst
}

#[derive(Default)]
pub struct Batch(Vec<Vec<u8>>);

impl Batch {
    pub fn push(&mut self, record: &[u8], slots: usize) -> bool {
        if self.0.last().is_none_or(|b| b[0] == 0x80 + 18 || b.len() + record.len() > WIRE) {
            if self.0.len() == slots { return false }
            self.0.push(vec![0x80]);
        }
        let body = self.0.last_mut().unwrap();
        body[0] += 1;
        body.extend(record);
        true
    }

    pub fn frames(self, generation: u32, seq: u16, first: u16) -> io::Result<Vec<Vec<u8>>> {
        if !(1..=6).contains(&self.0.len()) || generation == 0 || seq == 0
            || first < seq || first > CAPACITY || first + self.0.len() as u16 > CAPACITY + 1 {
            return Err(io::ErrorKind::InvalidInput.into());
        }
        let end = first + self.0.len() as u16 - 1;
        self.0.iter().enumerate().map(|(i, raw)| {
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

    #[test]
    fn short_records_split_at_the_decoder_limit_even_when_bytes_remain() {
        let mut batch = Batch::default();
        for i in 0..108 {
            assert!(batch.push(&example(i).activity(), 6));
        }
        assert!(!batch.push(&example(108).activity(), 6));
        assert!(batch.0.iter().all(|b| b[0] == 0x80 + 18 && b.len() <= WIRE));
        assert_eq!(batch.frames(1, 1, 1).unwrap().len(), 6);
        assert!(example(254).valid());
        assert!(!example(255).valid());
    }

    #[test]
    fn golden_raw() {
        let mut bytes = vec![0x81];
        bytes.extend(example(0).activity());
        let frame = Body {
            plain: bytes.len(),
            bytes,
        }
        .frame(1, 1, 1, 1);
        assert_eq!(frame, b"\x46\x53\x42\x32\x00\x00\x00\x00\x01\x00\x01\x00\x01\x00\x01\x00\x26\x00\x26\x81\x00\x00\x00\x00\x00\x00\x00\x00\x00\x2a\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x01\x04\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x00\x48\x69\xc0\xc1\xbf\x38");
        assert!(valid(&frame, 1, 1, 1, 1));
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
        let mut batch = Batch::default();
        assert!(batch.push(&v.activity(), 1));
        let raw = &batch.0[0];
        assert_eq!(raw.len(), 1000);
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
        let mut at = 0;
        while at < PREVIEW {
            let (chunk, end) = v.chat(at);
            assert!(chunk.len() < WIRE && v.preview.is_char_boundary(end));
            assert_eq!(&chunk[29..], &v.preview.as_bytes()[at..end]);
            at = end;
        }
        v.preview.push('x');
        assert!(!v.valid());
        assert_eq!(clip("ab\r\nc\t\0|", DETAIL, true).0, "ab\nc  |");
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
        let mut batch = Batch::default();
        for i in 0..6 { assert!(batch.push(&example(i).activity(), 6)); }
        let frames = batch.frames(1, 1, 1).unwrap();
        assert_eq!(frames.len(), 1);
        assert_eq!(frames[0][4], 1);
        let mut font = vec![0; super::super::ttf::BLANK.len()];
        super::super::ttf::FONT
            .encode(&frames[0], &mut font)
            .unwrap();
        std::fs::write(dir.join("Batch.ttf"), font).unwrap();
    }
}
