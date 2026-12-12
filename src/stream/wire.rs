//! FSB2 envelope, version 3 record body. Each chunk fits even without compression.

use flate2::{Compression, write::ZlibEncoder};
use std::io::{self, Write};

pub const CONVERSATIONS: usize = 6;
pub const CAPACITY: u16 = 8192;
const PLAIN: usize = 1024;
pub const WIRE: usize = 1020;
pub(crate) const DETAIL: usize = 160;
pub(crate) const PREVIEW: usize = 16 * 1024;
const HEADER: usize = 22;
pub const CHUNK: usize = WIRE - 1 - HEADER - 7;
pub const PANEL: usize = 6 * CHUNK;
pub(crate) const CAPTION: usize = 112;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct View {
    pub conv: u8,
    pub phase: u8,
    pub tool: u8,
    pub tool_event: u8,
    pub omitted: bool,
    pub active_tools: u16,
    pub active_helpers: u16,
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
        (self.conv as usize) < CONVERSATIONS && self.phase <= 8 && self.tool <= 7
            && self.tool_event <= 3 && (self.tool == 0) == (self.tool_event == 0)
            && self.active_helpers <= self.active_tools && (1..1 << 53).contains(&self.lead_job)
            && self.attempt > 0 && self.revision > 0 && self.detail.len() <= DETAIL
            && self.caption.len() <= CAPTION && self.preview.len() <= PREVIEW
    }

    fn header(&self, kind: u8, revision: u32) -> Vec<u8> {
        let mut dst = vec![kind, self.conv];
        dst.extend(self.lead_job.to_be_bytes());
        for n in [self.attempt, self.round, revision] {
            dst.extend(n.to_be_bytes());
        }
        dst
    }

    pub fn same_activity(&self, other: &Self) -> bool {
        self.phase == other.phase && self.tool == other.tool && self.tool_event == other.tool_event
            && self.active_tools == other.active_tools && self.active_helpers == other.active_helpers
            && self.detail == other.detail && self.caption == other.caption
    }

    pub fn activity(&self) -> Vec<u8> {
        let mut dst = self.header(0, self.revision);
        dst.extend([self.phase, self.tool, self.tool_event]);
        dst.extend(self.active_tools.to_be_bytes());
        dst.extend(self.active_helpers.to_be_bytes());
        dst.extend([self.detail.len() as u8, self.caption.len() as u8]);
        dst.extend(self.detail.as_bytes());
        dst.extend(self.caption.as_bytes());
        dst
    }

    // Offset zero replaces the draft, including a zero-length reset.
    pub fn chat(&self, offset: usize) -> (Vec<u8>, usize) {
        let end = self.preview.floor_char_boundary((offset + CHUNK).min(self.preview.len()));
        let mut dst = self.header(1, self.revision);
        dst.push(self.omitted as u8);
        for n in [offset, self.preview.len(), end - offset] {
            dst.extend((n as u16).to_be_bytes());
        }
        dst.extend(&self.preview.as_bytes()[offset..end]);
        (dst, end)
    }

    pub fn panel(&self, revision: u32, bytes: &[u8], index: usize) -> Vec<u8> {
        let mut dst = self.header(2, revision);
        let end = ((index + 1) * CHUNK).min(bytes.len());
        let data = &bytes[index * CHUNK..end];
        dst.extend([bytes.is_empty() as u8, index as u8, bytes.len().div_ceil(CHUNK).max(1) as u8]);
        dst.extend((data.len() as u16).to_be_bytes());
        dst.extend(data);
        dst
    }
}

#[derive(Default)]
pub struct Batch(Vec<Vec<u8>>);

impl Batch {
    pub fn push(&mut self, record: &[u8], slots: usize) -> bool {
        if self.0.last().is_none_or(|b| b.len() + record.len() > WIRE) {
            if self.0.len() == slots { return false }
            self.0.push(vec![0x60]); // version 3 in the high three bits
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
mod tests {
    use super::*;

    #[test]
    fn golden_raw() {
        let mut bytes = vec![0x61];
        bytes.extend(example(0).activity());
        let frame = Body {
            plain: bytes.len(),
            bytes,
        }
        .frame(1, 1, 1, 1);
        assert_eq!(frame, b"\x46\x53\x42\x32\x00\x00\x00\x00\x01\x00\x01\x00\x01\x00\x01\x00\x22\x00\x22\x61\x00\x00\x00\x00\x00\x00\x00\x00\x00\x2a\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x01\x04\x00\x00\x00\x00\x00\x00\x00\x02\x48\x69\xe2\x10\xbd\xbd");
        assert!(valid(&frame, 1, 1, 1, 1));
    }

    #[test]
    fn limits_and_unicode() {
        let mut v = example(0);
        v.preview = "🚀".repeat(PREVIEW/4);
        v.detail = "x".repeat(DETAIL);
        v.caption = "c".repeat(CAPTION);
        assert!(v.valid());
        assert_eq!(v.activity().len(), 31 + DETAIL + CAPTION);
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
        let dir = super::super::fixtures();
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("Batch.ttf"), font).unwrap();
    }
}
