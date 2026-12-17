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

    pub(crate) fn marked(&self, offset: usize) -> bool {
        self.cell(offset).ok() == Some(MAGIC_A) && self.cell(offset + 1).ok() == Some(MAGIC_B)
    }

    pub(crate) fn magic_shows(&self) -> bool { self.marked(FACT_CELLS) }
}

/// One eighth of the first row for the scoped fact (81 payload bytes).
pub(crate) const FACT_CELLS: usize = COLS / 8;

// Two markers, length and two checksums precede the RGB payload.
pub(crate) const HEADER: usize = 5;
pub(crate) const fn payload(cells: usize) -> usize { (cells - HEADER) * 3 }

/// The first two cells: a strip is up.
pub(crate) const MAGIC_A: [u8; 3] = [0xC0, 0xFF, 0xEE];
pub(crate) const MAGIC_B: [u8; 3] = [0x12, 0x34, 0x56];
