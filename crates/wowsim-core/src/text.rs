use ab_glyph::{Font, FontArc, ScaleFont};
use std::{collections::HashMap, rc::Rc};

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "lua", derive(serde::Serialize))]
pub struct Text {
    pub value: String,
    pub face: String,
    pub size: f32,
    pub scale: f32,
    pub flags: String,
    pub wrap: bool,
    pub split: bool,
    pub max_lines: usize,
    pub spacing: f32,
}
impl Default for Text {
    fn default() -> Self {
        Self {
            value: String::new(),
            face: "Fonts\\FRIZQT__.TTF".into(),
            size: 12.,
            scale: 1.,
            flags: String::new(),
            wrap: true,
            split: false,
            max_lines: 0,
            spacing: 0.,
        }
    }
}
pub struct Glyph {
    pub left: f32,
    pub top: f32,
    pub width: usize,
    pub height: usize,
    pub advance: f32,
    pub face: usize,
    pub mask: Vec<u8>,
}
pub enum Ink {
    Glyph(char, Rc<Glyph>),
    Image(String, [f32; 2], Option<[[f32; 2]; 4]>),
}
pub struct Piece {
    pub ink: Ink,
    pub link: Option<Rc<str>>,
    pub color: Option<[f32; 4]>,
    pub width: f32,
    pub height: f32,
}
impl Piece {
    fn space(&self) -> bool {
        matches!(self.ink,Ink::Glyph(c,_) if c.is_whitespace())
    }
}
#[derive(Default)]
pub struct Line {
    pub pieces: Vec<Piece>,
    pub width: f32,
    pub height: f32,
}
impl Line {
    fn push(&mut self, p: Piece) {
        self.width += p.width;
        self.height = self.height.max(p.height);
        self.pieces.push(p)
    }
    fn trim(&mut self) {
        while self.pieces.last().is_some_and(Piece::space) {
            self.width -= self.pieces.pop().unwrap().width
        }
    }
}
#[derive(Default)]
pub struct Lines {
    pub rows: Vec<Line>,
    pub width: f32,
    pub unbounded: f32,
    pub height: f32,
    pub baseline: f32,
    pub limit: f32,
    pub scale: f32,
    pub truncated: bool,
}

#[derive(Default, Clone)]
pub struct Fonts {
    faces: Vec<FontArc>,
    names: HashMap<String, usize>,
    glyphs: HashMap<(usize, u32, char, bool), Rc<Glyph>>,
}
impl Fonts {
    pub fn new(default: FontArc) -> Self {
        Self {
            faces: vec![default],
            names: HashMap::new(),
            glyphs: HashMap::new(),
        }
    }
    pub fn add(&mut self, path: &str, font: FontArc) {
        self.names
            .insert(path.to_ascii_lowercase(), self.faces.len());
        self.faces.push(font)
    }
    fn glyph(&mut self, id: usize, px: f32, c: char, mono: bool, color: Option<[f32; 4]>) -> Piece {
        let has = |i: usize| self.faces[i].glyph_id(c).0 != 0;
        let id = if has(id) {
            id
        } else {
            (0..self.faces.len()).find(|i| has(*i)).unwrap_or(id)
        };
        let g = self
            .glyphs
            .entry((id, px.to_bits(), c, mono))
            .or_insert_with(|| {
                let face = &self.faces[id];
                let scale = px * face.height_unscaled() / face.units_per_em().unwrap();
                let gid = face.glyph_id(c);
                let mut glyph = Glyph {
                    left: 0.,
                    top: 0.,
                    width: 0,
                    height: 0,
                    mask: vec![],
                    face: id,
                    advance: face.as_scaled(scale).h_advance(gid),
                };
                if let Some(outline) = face.outline_glyph(gid.with_scale(scale)) {
                    let bounds = outline.px_bounds();
                    glyph.left = bounds.min.x;
                    glyph.top = bounds.min.y;
                    glyph.width = bounds.width() as usize;
                    glyph.height = bounds.height() as usize;
                    glyph.mask.resize(glyph.width * glyph.height, 0);
                    outline.draw(|x, y, a| {
                        glyph.mask[y as usize * glyph.width + x as usize] = if mono {
                            if a >= 0.5 { 255 } else { 0 }
                        } else {
                            (a * 255.).round() as u8
                        };
                    });
                }
                Rc::new(glyph)
            });
        Piece {
            link: None,
            width: g.advance,
            height: px,
            color,
            ink: Ink::Glyph(c, g.clone()),
        }
    }
    pub fn shape(&mut self, t: &Text, scale: f32, limit: f32) -> Lines {
        let id = *self.names.get(&t.face.to_ascii_lowercase()).unwrap_or(&0);
        let mono = t.flags.contains("MONOCHROME");
        let px = t.size * t.scale * scale;
        if !(px > 0. && px.is_finite()) || self.faces.is_empty() {
            return Lines {
                scale,
                limit,
                ..Lines::default()
            };
        }
        let face = &self.faces[id];
        let baseline = px * face.ascent_unscaled() / face.height_unscaled();
        let mut link = None;
        let mut out = Lines {
            baseline,
            scale,
            limit,
            ..Lines::default()
        };
        let mut colors: Vec<[f32; 4]> = vec![];
        let mut s = t.value.as_str();
        let mut paragraphs = vec![Vec::new()];
        while !s.is_empty() {
            let color = colors.last().copied();
            let mut c = s.chars().next().unwrap();
            s = &s[c.len_utf8()..];
            if c == '|' {
                match s.as_bytes().first() {
                    Some(b'|') => s = &s[1..],
                    Some(b'n') => {
                        s = &s[1..];
                        c = '\n'
                    }
                    Some(b'r') => {
                        colors.pop();
                        s = &s[1..];
                        continue;
                    }
                    Some(b'c') if s.starts_with("cn") && s.contains(':') => {
                        let (name, rest) = s[2..].split_once(':').unwrap();
                        colors.push(match name {
                            "GREEN_FONT_COLOR" => [0.1, 1., 0.1, 1.],
                            "RED_FONT_COLOR" => [1., 0.1, 0.1, 1.],
                            "NORMAL_FONT_COLOR" => [1., 0.82, 0., 1.],
                            _ => color.unwrap_or([1.; 4]),
                        });
                        s = rest;
                        continue;
                    }
                    Some(b'c') => {
                        if let Some(v) = s.get(1..9).and_then(|v| u32::from_str_radix(v, 16).ok()) {
                            let [a, r, g, b] = v.to_be_bytes();
                            let col =
                                [r, g, b, if a == 0 { 255 } else { a }].map(|x| x as f32 / 255.);
                            colors.push(col);
                            s = &s[9..];
                            continue;
                        }
                    }
                    Some(b'H') => {
                        if let Some((target, rest)) = s[1..].split_once("|h") {
                            link = Some(Rc::<str>::from(target));
                            s = rest;
                            continue;
                        }
                    }
                    Some(b'h') => {
                        link = None;
                        s = &s[1..];
                        continue;
                    }
                    Some(b'T' | b'A') => {
                        let end = if s.starts_with('T') { "|t" } else { "|a" };
                        if let Some((body, rest)) = s[1..].split_once(end) {
                            let mut fields = body.trim_start_matches(':').split(':');
                            let path = fields.next().unwrap().to_owned();
                            let values: Vec<_> = fields.map(|v| v.parse::<f32>().ok()).collect();
                            let num = |i: usize, default: f32| {
                                values.get(i).copied().flatten().unwrap_or(default)
                            };
                            let dim = |i, default| {
                                let v = num(i, 0.);
                                if v > 0. { v * px / 12. } else { default }
                            };
                            let h = dim(0, px);
                            let w = dim(1, h);
                            let dx = num(2, 0.) * px / 12.;
                            let dy = num(3, 0.) * px / 12.;
                            let tw = num(4, 0.);
                            let th = num(5, 0.);
                            let uv = (values.len() >= 10 && tw > 0. && th > 0.).then(|| {
                                let l = num(6, 0.) / tw;
                                let r = num(7, tw) / tw;
                                let t = num(8, 0.) / th;
                                let b = num(9, th) / th;
                                [[l, t], [l, b], [r, t], [r, b]]
                            });
                            let mut tint = [1., 1., 1., color.map_or(1., |c| c[3])];
                            if values.len() >= 13 {
                                for (i, v) in tint[..3].iter_mut().enumerate() {
                                    *v = num(i + 10, 255.).clamp(0., 255.) / 255.;
                                }
                            }
                            paragraphs.last_mut().unwrap().push(Piece {
                                link: link.clone(),
                                width: (w + dx).max(0.),
                                height: h,
                                color: Some(tint),
                                ink: Ink::Image(path, [dx, dy], uv),
                            });
                            s = rest;
                            continue;
                        }
                    }
                    _ => {}
                }
            }
            if c == '\n' {
                paragraphs.push(vec![])
            } else if c != '\r' {
                let mut piece = self.glyph(id, px, c, mono, color);
                piece.link = link.clone();
                paragraphs.last_mut().unwrap().push(piece)
            }
        }
        let new_line = || Line {
            height: px,
            ..Line::default()
        };
        for para in paragraphs {
            out.unbounded = out.unbounded.max(para.iter().map(|p| p.width).sum());
            let mut row = new_line();
            let mut pieces = para.into_iter().peekable();
            while let Some(p) = pieces.next() {
                let mut word = vec![p];
                if matches!(word[0].ink, Ink::Glyph(..)) {
                    while pieces.peek().is_some_and(|v| {
                        matches!(v.ink, Ink::Glyph(..))
                            && v.space() == word[0].space()
                            && v.color == word[0].color
                    }) {
                        word.push(pieces.next().unwrap())
                    }
                }
                let width = word.iter().map(|v| v.width).sum::<f32>();
                let wrap = limit > 0. && t.wrap;
                if wrap && row.width > 0. && row.width + width > limit {
                    if word[0].space() {
                        continue;
                    }
                    row.trim();
                    out.rows.push(row);
                    row = new_line();
                }
                for v in word {
                    if wrap && t.split && row.width > 0. && row.width + v.width > limit {
                        out.rows.push(row);
                        row = new_line();
                    }
                    row.push(v)
                }
            }
            row.trim();
            out.rows.push(row);
        }
        if t.max_lines > 0 && out.rows.len() > t.max_lines {
            out.rows.truncate(t.max_lines);
            out.truncated = true
        }
        let count = out.rows.len();
        let cut = out.truncated;
        for (i, row) in out.rows.iter_mut().enumerate() {
            if limit > 0. && (!t.wrap && row.width > limit || cut && i + 1 == count) {
                let color = row.pieces.last().and_then(|p| p.color);
                let dots = self.glyph(id, px, '.', mono, color).width * 3.;
                while row.width + dots > limit && !row.pieces.is_empty() {
                    row.width -= row.pieces.pop().unwrap().width
                }
                if dots <= limit {
                    for _ in 0..3 {
                        row.push(self.glyph(id, px, '.', mono, color))
                    }
                }
                out.truncated = true;
            }
            out.width = out.width.max(row.width);
            out.height += row.height;
        }
        out.height += count.saturating_sub(1) as f32 * t.spacing.max(0.) * scale;
        out
    }
}
