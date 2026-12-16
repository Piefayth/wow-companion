//! The data strip's cells as drawn (addon/WowCompanion_Link/Strip.lua): their size, how many to
//! a row, the corner a read takes, and a capture of it read cell by cell. Shared by the
//! capture (duplication.rs) and the reader (strip.rs).

pub(crate) const CELL: usize = 4;

pub(crate) const COLS: usize = 256;

/// How tall a full read is: 64 rows of cells, about 49 KB.
pub(crate) const FULL_HEIGHT: usize = 256;

/// A capture of the screen's bottom-right corner: BGRA, rows top-down.
pub(crate) struct Shot {
    pub width: usize,
    pub height: usize,
    pub pixels: Vec<u8>,
}

impl Shot {
    /// The (r, g, b) at pixel (x, y), y counted from the top.
    pub(crate) fn rgb(&self, x: usize, y: usize) -> [u8; 3] {
        let at = (y * self.width + x) * 4;
        [self.pixels[at + 2], self.pixels[at + 1], self.pixels[at]]
    }

    /// Cell `i`'s colour, read at its centre.
    pub(crate) fn cell(&self, i: usize) -> Result<[u8; 3], String> {
        let (col, row) = (i % COLS, i / COLS);
        let x = col * CELL + CELL / 2;
        let from_bottom = row * CELL + CELL / 2;
        if from_bottom >= self.height || x >= self.width {
            return Err("strip taller than the capture".into());
        }
        Ok(self.rgb(x, self.height - 1 - from_bottom))
    }

    /// The first cell shows the magic: a strip is (or is starting to be) up.
    pub(crate) fn magic_shows(&self) -> bool {
        self.cell(0).is_ok_and(|cell| cell == MAGIC_A)
    }

    /// The load named in the corner (Strip.lua `Name`): the last four cells of
    /// the bottom row, two marks, then 36 bits in 6-bit channels (dark cells).
    pub(crate) fn name(&self) -> Option<u64> {
        let at = |i: usize| self.cell(COLS - 4 + i).ok();
        if at(0)? != NAME_A || at(1)? != NAME_B { return None }
        let (hi, lo) = (at(2)?, at(3)?);
        let bits = |c: [u8; 3]| c.iter().try_fold(0u64, |v, &b| (b < 64).then_some(v << 6 | b as u64));
        Some(bits(hi)? << 18 | bits(lo)?)
    }

    /// The pixel row through the bottom row of cells, to tell a new strip from
    /// the one already read.
    pub(crate) fn bottom_row(&self) -> &[u8] {
        let y = self.height - 1 - CELL / 2;
        &self.pixels[y * self.width * 4..(y + 1) * self.width * 4]
    }
}

/// The first two cells: a strip is up.
pub(crate) const MAGIC_A: [u8; 3] = [0xC0, 0xFF, 0xEE];
pub(crate) const MAGIC_B: [u8; 3] = [0x12, 0x34, 0x56];
/// The marks of a load's name in the corner (Strip.lua `Name`).
pub(crate) const NAME_A: [u8; 3] = [0x21, 0x0A, 0x33];
pub(crate) const NAME_B: [u8; 3] = [0x0D, 0x2E, 0x17];

#[cfg(test)]
#[test]
fn the_corner_names_the_load_as_strip_lua_draws_it() {
    // Strip.lua `Name`: marks, then the name's high and low 18 bits, 6 to a channel
    let name: u64 = 0xA_BCDE_F123 % (1 << 36);
    let (hi, lo) = (name >> 18, name & 0x3FFFF);
    let six = |v: u64| [(v >> 12) as u8, (v >> 6 & 63) as u8, (v & 63) as u8];
    let mut shot = Shot { width: COLS * CELL, height: CELL, pixels: vec![0; COLS * CELL * CELL * 4] };
    for (i, [r, g, b]) in [NAME_A, NAME_B, six(hi), six(lo)].into_iter().enumerate() {
        for y in 0..CELL {
            for x in (COLS - 4 + i) * CELL..(COLS - 3 + i) * CELL {
                let at = (y * shot.width + x) * 4;
                shot.pixels[at..at + 3].copy_from_slice(&[b, g, r]);
            }
        }
    }
    assert_eq!(shot.name(), Some(name));
    assert!(!shot.magic_shows(), "a name is not a strip");
    shot.pixels[((CELL - 1 - CELL / 2) * shot.width + (COLS - 1) * CELL + CELL / 2) * 4] = 64;
    assert_eq!(shot.name(), None, "a bright cell is no name");
}
