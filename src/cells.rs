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

    /// The load named in the corner (Strip.lua `Name`): the last seven cells of
    /// the bottom row, two marks, the session's number and the load's name (two
    /// cells of 18 bits each), and their check; every channel 6 bits. None
    /// unless the marks show and the check holds.
    pub(crate) fn named(&self) -> Option<Named> {
        let at = |i: usize| self.cell(COLS - 7 + i).ok();
        if at(0)? != NAME_A || at(1)? != NAME_B { return None }
        let bits = |i: usize| at(i)?.iter().try_fold(0u64, |v, &b| (b < 64).then_some(v << 6 | b as u64));
        let parts = [bits(2)?, bits(3)?, bits(4)?, bits(5)?];
        let check = (parts[0] + 3 * parts[1] + 5 * parts[2] + 7 * parts[3]) % (1 << 18);
        (bits(6)? == check).then_some(Named { session: parts[0] << 18 | parts[1], name: parts[2] << 18 | parts[3] })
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
/// A load of the game as the corner names it: its UI session's number and its
/// own name (Link.lua: its GetTime at the load, in ms).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct Named {
    pub(crate) session: u64,
    pub(crate) name: u64,
}

/// The marks of a load's name in the corner (Strip.lua `Name`).
pub(crate) const NAME_A: [u8; 3] = [0x21, 0x0A, 0x33];
pub(crate) const NAME_B: [u8; 3] = [0x0D, 0x2E, 0x17];

#[cfg(test)]
#[test]
fn the_corner_names_the_load_as_strip_lua_draws_it() {
    // Strip.lua `Name`: marks, session and name in 18-bit halves, then the check
    let drawn = Named { session: 70_000, name: 0xA_BCDE_F123 % (1 << 36) };
    let halves = [drawn.session >> 18, drawn.session & 0x3FFFF, drawn.name >> 18, drawn.name & 0x3FFFF];
    let check = (halves[0] + 3 * halves[1] + 5 * halves[2] + 7 * halves[3]) % (1 << 18);
    let six = |v: u64| [(v >> 12) as u8, (v >> 6 & 63) as u8, (v & 63) as u8];
    let mut shot = Shot { width: COLS * CELL, height: CELL, pixels: vec![0; COLS * CELL * CELL * 4] };
    let cells = [NAME_A, NAME_B, six(halves[0]), six(halves[1]), six(halves[2]), six(halves[3]), six(check)];
    let paint = |shot: &mut Shot, i: usize, [r, g, b]: [u8; 3]| {
        for y in 0..CELL {
            for x in (COLS - 7 + i) * CELL..(COLS - 6 + i) * CELL {
                let at = (y * shot.width + x) * 4;
                shot.pixels[at..at + 3].copy_from_slice(&[b, g, r]);
            }
        }
    };
    for (i, cell) in cells.into_iter().enumerate() {
        paint(&mut shot, i, cell);
    }
    assert_eq!(shot.named(), Some(drawn));
    assert!(!shot.magic_shows(), "a name is not a strip");
    // a dark overlay over any cell after the marks changes it: the check fails
    for i in 2..7 {
        let mut covered = Shot { width: shot.width, height: shot.height, pixels: shot.pixels.clone() };
        paint(&mut covered, i, [32, 32, 32]);
        assert_eq!(covered.named(), None, "cell {i} covered");
    }
}
