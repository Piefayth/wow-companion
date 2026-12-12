//! The immutable, shared format-4 cmap is the only data carrier.
//! A change to its sum occurs twice, in the table and in the directory.

use std::{io, sync::LazyLock};

pub const BLANK: &[u8] = include_bytes!("blank.ttf");
pub const CELLS: usize = 1043;
pub static FONT: LazyLock<Template> = LazyLock::new(Template::load);

pub struct Template {
    data: usize,
    checksum: usize,
    adjustment: usize,
}

fn word(b: &[u8], i: usize) -> u32 {
    u32::from_be_bytes(b[i..i + 4].try_into().unwrap())
}

fn sum(b: &[u8]) -> u32 {
    b.chunks(4).fold(0u32, |s, chunk| {
        let mut w = [0; 4];
        w[..chunk.len()].copy_from_slice(chunk);
        s.wrapping_add(u32::from_be_bytes(w))
    })
}

impl Template {
    fn load() -> Self {
        let u16_at = |i| u16::from_be_bytes([BLANK[i], BLANK[i + 1]]);
        assert_eq!(word(BLANK, 0), 0x10000);
        assert_eq!(sum(BLANK), 0xb1b0afba);
        let entries = (12..12 + 16 * usize::from(u16_at(4))).step_by(16);
        let table = |name| {
            entries
                .clone()
                .find(|&i| word(BLANK, i) == u32::from_be_bytes(name))
                .unwrap()
        };
        let offset = |name| word(BLANK, table(name) + 8) as usize;
        let adjustment = offset(*b"head") + 8;
        for i in entries.clone() {
            let p = word(BLANK, i + 8) as usize;
            let n = word(BLANK, i + 12) as usize;
            assert_eq!(p % 4, 0);
            let mut s = sum(&BLANK[p..p + n]);
            if p + 8 == adjustment {
                s = s.wrapping_sub(word(BLANK, adjustment));
            }
            assert_eq!(s, word(BLANK, i + 4));
        }
        assert_eq!(u16_at(adjustment + 10), 1024);
        assert_eq!(u16_at(offset(*b"maxp") + 4), 257);
        assert_eq!(u16_at(offset(*b"hhea") + 34), 257);
        let metrics = offset(*b"hmtx");
        for v in 0..256 {
            assert_eq!(u16_at(metrics + 4 * (1 + v)), 1024 + 64 * v as u16);
        }
        let cmap = offset(*b"cmap");
        assert_eq!(word(BLANK, table(*b"cmap") + 12), 2144);
        assert_eq!(word(BLANK, cmap), 2);
        assert_eq!(word(BLANK, cmap + 4), 3);
        assert_eq!(word(BLANK, cmap + 12), 0x30001);
        for at in [8, 16] {
            assert_eq!(word(BLANK, cmap + at), 20);
        }
        let sub = cmap + 20;
        for (i, v) in [
            4, 2124, 0, 4, 4, 1, 0, 0xe415, 0xffff, 0, 0xe000, 0xffff, 0, 1, 4, 0, 1, 256, 17,
        ]
        .into_iter()
        .enumerate()
        {
            assert_eq!(u16_at(sub + 2 * i), v);
        }
        let data = sub + 38;
        assert!((0..CELLS).all(|i| u16_at(data + 2 * i) == 1));
        Self {
            data,
            checksum: table(*b"cmap") + 4,
            adjustment,
        }
    }

    pub fn encode(&self, frame: &[u8], dst: &mut [u8]) -> io::Result<()> {
        if frame.len() > CELLS || dst.len() != BLANK.len() {
            return Err(io::ErrorKind::InvalidInput.into());
        }
        dst.copy_from_slice(BLANK);
        let mut delta = 0u32;
        for (i, &b) in frame.iter().enumerate() {
            let at = self.data + 2 * i;
            dst[at..at + 2].copy_from_slice(&(u16::from(b) + 1).to_be_bytes());
            delta = delta.wrapping_add(u32::from(b) << if at % 4 == 0 { 16 } else { 0 });
        }
        for (p, v) in [
            (self.checksum, delta),
            (self.adjustment, 0u32.wrapping_sub(delta.wrapping_mul(2))),
        ] {
            dst[p..p + 4].copy_from_slice(&word(BLANK, p).wrapping_add(v).to_be_bytes());
        }
        Ok(())
    }

    pub fn calibration(&self) -> Vec<u8> {
        let mut ramp: Vec<u8> = (0..=255).collect();
        ramp.extend_from_slice(&crc32fast::hash(&ramp).to_be_bytes());
        let mut font = vec![0; BLANK.len()];
        self.encode(&ramp, &mut font).unwrap();
        font
    }

    pub fn extract(&self, font: &[u8]) -> io::Result<Vec<u8>> {
        let bad = || io::Error::other("invalid stream font");
        let mut frame = Vec::with_capacity(CELLS);
        for w in font
            .get(self.data..self.data + 2 * CELLS)
            .ok_or_else(bad)?
            .chunks_exact(2)
        {
            frame.push(
                u8::try_from(u16::from_be_bytes([w[0], w[1]]).wrapping_sub(1))
                    .map_err(|_| bad())?,
            );
        }
        let mut check = vec![0; BLANK.len()];
        self.encode(&frame, &mut check)?;
        if font != check {
            return Err(bad());
        }
        Ok(frame)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn fixed_layout_and_independent_checksums() {
        let mut dst = FONT.calibration();
        assert_eq!(
            &FONT.extract(&dst).unwrap()[256..260],
            &[0x29, 5, 0x8c, 0x73]
        );
        let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/stream-tests");
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("Cal.ttf"), &dst).unwrap();
        for n in [CELLS, 37, 0] {
            let bytes = (0..n).map(|i| i as u8).collect::<Vec<_>>();
            FONT.encode(&bytes, &mut dst).unwrap();
            assert_eq!(sum(&dst), 0xb1b0afba);
            assert_eq!(
                word(&dst, FONT.checksum),
                sum(&dst[FONT.data - 58..FONT.data + 2 * CELLS])
            );
            let frame = FONT.extract(&dst).unwrap();
            assert_eq!(frame[..n], bytes);
            assert!(frame[n..].iter().all(|&v| v == 0));
            std::fs::write(dir.join(format!("{n}.ttf")), &dst).unwrap();
        }
        assert_eq!(dst, BLANK);
        assert!(FONT.encode(&[0; CELLS + 1], &mut dst).is_err());
    }
}
