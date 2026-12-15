use crate::tree::{Kind, NodeId, Pair, Tree};
use std::rc::Rc;

#[derive(Debug, Copy, Clone, PartialEq, Eq)]
pub enum Point {
    BottomLeft,
    Bottom,
    BottomRight,
    Left,
    Center,
    Right,
    TopLeft,
    Top,
    TopRight,
}
impl Point {
    pub const ALL: [Self; 9] = [
        Self::BottomLeft,
        Self::Bottom,
        Self::BottomRight,
        Self::Left,
        Self::Center,
        Self::Right,
        Self::TopLeft,
        Self::Top,
        Self::TopRight,
    ];
    pub fn name(self) -> &'static str {
        [
            "BOTTOMLEFT",
            "BOTTOM",
            "BOTTOMRIGHT",
            "LEFT",
            "CENTER",
            "RIGHT",
            "TOPLEFT",
            "TOP",
            "TOPRIGHT",
        ][self as usize]
    }
    fn axes(self) -> [usize; 2] {
        [self as usize % 3, self as usize / 3]
    }
}
#[derive(Debug, Copy, Clone, PartialEq)]
pub struct Anchor {
    pub point: Point,
    pub target: Option<NodeId>,
    pub relative: Point,
    pub offset: Pair,
}
impl Anchor {
    pub fn new(point: Point, target: Option<NodeId>, relative: Point, x: f32, y: f32) -> Self {
        Self {
            point,
            target,
            relative,
            offset: [x, y],
        }
    }
}
#[derive(Default, Debug, Copy, Clone, PartialEq)]
pub struct Rect {
    pub l: f32,
    pub b: f32,
    pub r: f32,
    pub t: f32,
}
impl Rect {
    pub fn width(self) -> f32 {
        self.r - self.l
    }
    pub fn height(self) -> f32 {
        self.t - self.b
    }
    pub fn at(self, p: Point) -> Pair {
        let [x, y] = p.axes();
        [
            self.l + self.width() * x as f32 * 0.5,
            self.b + self.height() * y as f32 * 0.5,
        ]
    }
    pub fn intersect(self, o: Self) -> Self {
        let l = self.l.max(o.l);
        let b = self.b.max(o.b);
        Self {
            l,
            b,
            r: self.r.min(o.r).max(l),
            t: self.t.min(o.t).max(b),
        }
    }
    pub fn contains(self, x: f32, y: f32) -> bool {
        x >= self.l && x < self.r && y >= self.b && y < self.t
    }
}
#[derive(Default, Debug, Copy, Clone, PartialEq)]
pub struct Solved {
    pub rect: Rect,
    pub clip: Rect,
    pub scale: f32,
    pub alpha: f32,
    pub visible: bool,
    pub level: i32,
    pub strata: usize,
}

#[derive(Default)]
struct Axis([Option<f32>; 3]);
impl Axis {
    // An edge suppresses the implicit midpoint contributed by the other axis.
    fn span(&self, start: f32, size: f32) -> (f32, f32) {
        let size = size.max(0.);
        match self.0 {
            [Some(l), _, Some(r)] => (l, l.max(r)),
            [Some(l), _, _] => (l, l + size),
            [_, _, Some(r)] => (r - size, r),
            [_, Some(m), _] => (m - size * 0.5, m + size * 0.5),
            _ => (start, start + size),
        }
    }
}
impl Tree {
    pub fn solve(&mut self) -> bool {
        if self.complete == self.epoch {
            return false;
        }
        let ids: Vec<_> = self.nodes.keys().collect();
        for id in ids {
            self.geometry(id);
        }
        self.complete = self.epoch;
        true
    }
    pub fn geometry(&mut self, id: NodeId) -> Solved {
        if self[id].epoch != self.epoch {
            let mut stack = vec![(id, false)];
            while let Some((i, finish)) = stack.pop() {
                if self[i].epoch == self.epoch {
                    continue;
                }
                if finish {
                    let result = self.place(i);
                    let n = &mut self.nodes[i];
                    n.solved = result;
                    n.epoch = self.epoch;
                    n.visiting = false;
                } else if !self[i].visiting {
                    self.nodes[i].visiting = true;
                    stack.push((i, true));
                    if i != self.root {
                        for a in self[i].spec.anchors.iter().rev() {
                            if let Some(t) = a.target {
                                stack.push((t, false))
                            }
                        }
                        stack.push((self[i].parent.unwrap_or(self.root), false));
                    }
                }
            }
        }
        self[id].solved
    }
    fn place(&mut self, id: NodeId) -> Solved {
        let w = &self.nodes[id];
        let n = &w.spec;
        let local = if n.scale == 0. { 1. } else { n.scale };
        if id == self.root {
            let rect = Rect {
                l: 0.,
                b: 0.,
                r: n.size[0],
                t: n.size[1],
            };
            return Solved {
                rect,
                clip: rect,
                scale: local,
                visible: true,
                ..w.solved
            };
        }
        let parent = &self.nodes[w.parent.unwrap_or(self.root)];
        let p = if parent.epoch == self.epoch {
            parent.solved
        } else {
            self.nodes[self.root].solved
        };
        let scale = if w.parent.is_some() {
            local * p.scale
        } else {
            local
        };
        let mut s = Solved {
            scale,
            rect: p.rect,
            clip: p.clip,
            visible: n.shown && p.visible,
            ..w.solved
        };
        let [mut width, mut height] = n.size.map(|v| v * scale);
        let host = &parent.spec;
        if host.scroll_child == Some(id) {
            let l = p.rect.l - host.scroll[0] * p.scale;
            let t = p.rect.t + host.scroll[1] * p.scale;
            s.rect = Rect {
                l,
                t,
                r: l + if width > 0. { width } else { p.rect.width() },
                b: t - if height > 0. { height } else { p.rect.height() },
            };
            s.clip = p.clip.intersect(p.rect);
            return s;
        }
        if host.fill == Some(id) {
            let [lo, hi, v] = host.range;
            let f = if hi > lo {
                ((v - lo) / (hi - lo)).clamp(0., 1.)
            } else {
                0.
            };
            if host.vertical {
                s.rect.t = s.rect.b + p.rect.height() * f
            } else {
                s.rect.r = s.rect.l + p.rect.width() * f
            }
            s.visible &= f > 0.;
            return s;
        }
        if n.anchors.is_empty() && matches!(w.kind, Kind::Texture | Kind::FontString) {
            s.visible = false
        }
        let mut x = Axis::default();
        let mut y = Axis::default();
        for a in &n.anchors {
            let r = a
                .target
                .map(|k| &self.nodes[k])
                .filter(|t| t.epoch == self.epoch)
                .map_or(p.rect, |t| t.solved.rect);
            let [rx, ry] = r.at(a.relative);
            let [i, j] = a.point.axes();
            x.0[i] = Some(rx + a.offset[0] * scale);
            y.0[j] = Some(ry + a.offset[1] * scale);
        }
        if w.kind == Kind::Texture {
            if width <= 0. {
                width = n.atlas_size[0] * scale
            }
            if height <= 0. {
                height = n.atlas_size[1] * scale
            }
        }
        let (mut l, mut r) = x.span(p.rect.l, width);
        if matches!(w.kind, Kind::FontString | Kind::EditBox) {
            let constrained = width > 0. || x.0[0].is_some() && x.0[2].is_some();
            let limit = if constrained { r - l } else { 0. };
            let lines = match &w.lines {
                Some(lines) if lines.limit == limit && lines.scale == scale => lines.clone(),
                _ => Rc::new(self.fonts.shape(&n.text, scale, limit)),
            };
            if w.kind == Kind::FontString {
                if !constrained && s.visible {
                    (l, r) = x.span(p.rect.l, lines.width)
                }
                if height <= 0. {
                    height = if s.visible && !n.text.value.is_empty() {
                        lines.height
                    } else {
                        n.text.size * scale
                    }
                }
            }
            self.nodes[id].lines = Some(lines);
        }
        let (b, t) = y.span(p.rect.b, height);
        s.rect = Rect { l, b, r, t };
        if self[id].kind == Kind::ScrollFrame || self[id].spec.clip {
            s.clip = s.clip.intersect(s.rect)
        }
        s
    }
}
