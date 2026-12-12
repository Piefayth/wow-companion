//! FSB2 independent snapshots. The only strings retained by the writer are bounded here.

use flate2::{Compression, write::ZlibEncoder};
use std::io::{self, Write};

pub const CONVERSATIONS: usize = 6;
pub const CAPACITY: u16 = 8192;
const PLAIN: usize = 1024;
const WIRE: usize = 1020;
pub(crate) const DETAIL: usize = 160;
pub(crate) const PREVIEW: usize = 696;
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
    let mut out = String::with_capacity(limit);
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

#[derive(Clone)]
pub struct Record(pub View);

impl Record {
    pub fn new(mut v: View) -> Option<Self> {
        if v.conv as usize >= CONVERSATIONS
            || v.phase > 8
            || v.tool > 7
            || v.tool_event > 3
            || (v.tool == 0) != (v.tool_event == 0)
            || v.active_helpers > v.active_tools
            || !(1..1 << 53).contains(&v.lead_job)
            || v.attempt == 0
            || v.revision == 0
        {
            return None;
        }
        v.detail = clip(&v.detail, DETAIL, true).0;
        let (preview, clipped) = clip(&v.preview, PREVIEW, true);
        v.preview = preview;
        v.omitted |= clipped;
        v.caption = clip(&v.caption, CAPTION, false).0;
        Some(Self(v))
    }

    fn write(&self, dst: &mut Vec<u8>) {
        let v = &self.0;
        dst.extend([
            v.conv,
            v.phase,
            v.tool,
            v.tool_event | (v.omitted as u8) << 2,
        ]);
        dst.extend(v.active_tools.to_be_bytes());
        dst.extend(v.active_helpers.to_be_bytes());
        dst.extend(v.lead_job.to_be_bytes());
        for n in [v.attempt, v.round, v.revision] {
            dst.extend(n.to_be_bytes());
        }
        let strings = [&v.detail, &v.preview, &v.caption];
        for s in strings {
            dst.extend((s.len() as u16).to_be_bytes());
        }
        for s in strings {
            dst.extend(s.as_bytes());
        }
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

/// The caller freezes one dirty record per conversation in rotation order.
pub fn batch(
    records: &[Record],
    generation: u32,
    seq: u16,
    first: u16,
) -> io::Result<Vec<Vec<u8>>> {
    let mut seen = [false; CONVERSATIONS];
    if records.is_empty()
        || records
            .iter()
            .any(|r| std::mem::replace(&mut seen[r.0.conv as usize], true))
        || generation == 0
        || seq == 0
        || first < seq
        || first > CAPACITY
    {
        return Err(io::ErrorKind::InvalidInput.into());
    }
    let mut bodies = Vec::new();
    let mut rest = records;
    while !rest.is_empty() && first + bodies.len() as u16 <= CAPACITY {
        let mut raw = vec![0];
        let mut ends = Vec::new();
        for r in rest {
            r.write(&mut raw);
            if raw.len() > PLAIN {
                break;
            }
            ends.push(raw.len());
        }
        loop {
            raw[0] = ends.len() as u8;
            let n = ends
                .pop()
                .ok_or_else(|| io::Error::other("oversized stream record"))?;
            if let Some(body) = Body::pack(&raw[..n])? {
                bodies.push(body);
                rest = &rest[raw[0] as usize..];
                break;
            }
        }
    }
    let end = first + bodies.len() as u16 - 1;
    Ok(bodies
        .into_iter()
        .enumerate()
        .map(|(i, b)| b.frame(generation, seq, first + i as u16, end))
        .collect())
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
        preview: "Hi".into(),
        ..View::default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn golden_raw() {
        let mut bytes = vec![1];
        Record::new(example(0)).unwrap().write(&mut bytes);
        let frame = Body {
            plain: bytes.len(),
            bytes,
        }
        .frame(1, 1, 1, 1);
        assert_eq!(frame, b"FSB2\x00\x00\x00\x00\x01\x00\x01\x00\x01\x00\x01\x00%\x00%\x01\x00\x04\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00*\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x01\x00\x00\x00\x02\x00\x00Hi\xc6\x03\x5b\xf9");
        assert!(valid(&frame, 1, 1, 1, 1));
    }

    #[test]
    fn limits_and_unicode() {
        let full = Record::new(View {
            detail: "a".repeat(200), preview: "b".repeat(700), caption: "c".repeat(120), ..example(0)
        }).unwrap();
        let mut raw = vec![1];
        full.write(&mut raw);
        assert_eq!(raw.len(), 1 + 34 + 160 + 696 + 112);
        assert!(raw.len() <= WIRE && raw.len() <= PLAIN);
        let mut v = example(0);
        v.preview = format!("a😀{}", "x".repeat(695));
        v.detail = "ab\r\nc\t\0|".into();
        let r = Record::new(v).unwrap().0;
        assert_eq!(r.detail, "ab\nc  |");
        assert!(r.omitted && r.preview == "x".repeat(695));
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
        assert!(
            Record::new(View {
                lead_job: 1 << 53,
                ..example(0)
            })
            .is_none()
        );
        let records = (0..6)
            .map(|i| Record::new(example(i)).unwrap())
            .collect::<Vec<_>>();
        assert!(batch(&[records[0].clone(), records[0].clone()], 1, 1, 1).is_err());
        let frames = batch(&records, 1, 1, 1).unwrap();
        assert_eq!(frames.len(), 1);
        assert_eq!(frames[0][4], 1);
        let mut font = vec![0; super::super::ttf::BLANK.len()];
        super::super::ttf::FONT
            .encode(&frames[0], &mut font)
            .unwrap();
        let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/stream-tests");
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("Batch.ttf"), font).unwrap();
    }
}
