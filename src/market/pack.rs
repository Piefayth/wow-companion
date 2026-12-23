//! Numbers and bytes as the index's records hold them: LEB128, no framing.

use std::io;

fn short() -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, "short market index record")
}

pub(super) fn put(out: &mut Vec<u8>, mut n: u64) {
    while n >= 0x80 {
        out.push(n as u8 | 0x80);
        n >>= 7;
    }
    out.push(n as u8);
}

pub(super) struct Bytes<'a>(pub(super) &'a [u8]);

impl<'a> Bytes<'a> {
    pub(super) fn number(&mut self) -> io::Result<u64> {
        let mut n = 0u64;
        for shift in (0..64).step_by(7) {
            let (&b, rest) = self.0.split_first().ok_or_else(short)?;
            self.0 = rest;
            n |= u64::from(b & 0x7f) << shift;
            if b < 0x80 {
                return Ok(n);
            }
        }
        Err(short())
    }

    pub(super) fn take(&mut self, n: u64) -> io::Result<&'a [u8]> {
        let (taken, rest) = self.0.split_at_checked(n as usize).ok_or_else(short)?;
        self.0 = rest;
        Ok(taken)
    }
}
