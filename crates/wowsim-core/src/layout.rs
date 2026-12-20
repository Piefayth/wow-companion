use crate::tree::{Kind, NodeId, Rect, Solved, Tree};
use std::rc::Rc;

#[derive(Default)]
struct Axis([Option<f32>; 3]);
impl Axis {
    fn stretched(&self) -> bool {
        self.0[0].is_some() && self.0[2].is_some()
    }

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
        let mut stack: Vec<_> = self.nodes.keys().map(|id| (id, false)).collect();
        stack.reverse();
        self.resolve(stack);
        self.complete = self.epoch;
        true
    }
    pub fn geometry(&mut self, id: NodeId) -> Solved {
        if self[id].epoch != self.epoch {
            self.resolve(vec![(id, false)]);
        }
        self[id].solved
    }
    fn resolve(&mut self, mut stack: Vec<(NodeId, bool)>) {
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
    fn place(&mut self, id: NodeId) -> Solved {
        let w = &self.nodes[id];
        let n = &w.spec;
        let local = if n.scale == 0. { 1. } else { n.scale as f32 };
        if id == self.root {
            let rect = Rect {
                l: 0.,
                b: 0.,
                r: n.size[0],
                t: n.size[1],
            };
            let scale = local * self.pixel_ratio;
            return Solved {
                ui_size: n.size.map(|v| v / scale),
                rect,
                clip: rect,
                scale,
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
        let scale = if w.parent.is_some() && !n.ignore_parent_scale {
            local * p.scale
        } else {
            local * self.pixel_ratio
        };
        let mut s = Solved {
            ui_size: n.size,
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
            if width <= 0. {
                width = p.rect.width();
                s.ui_size[0] = width / scale;
            }
            if height <= 0. {
                height = p.rect.height();
                s.ui_size[1] = height / scale;
            }
            s.rect = Rect { l, t, r: l + width, b: t - height };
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
            match (host.vertical, host.reverse_fill) {
                (true, false) => s.rect.t = s.rect.b + p.rect.height() * f,
                (true, true) => s.rect.b = s.rect.t - p.rect.height() * f,
                (false, false) => s.rect.r = s.rect.l + p.rect.width() * f,
                (false, true) => s.rect.l = s.rect.r - p.rect.width() * f,
            }
            s.ui_size = [s.rect.width() / scale, s.rect.height() / scale];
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
            x.0[i] = Some(rx + a.offset[0] as f32 * scale);
            y.0[j] = Some(ry + a.offset[1] as f32 * scale);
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
            let constrained = width > 0. || x.stretched();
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
        // Only inferred dimensions need a conversion back from pixels.
        if x.stretched() || s.ui_size[0] <= 0. {
            s.ui_size[0] = (r - l) / scale;
        }
        if y.stretched() || s.ui_size[1] <= 0. {
            s.ui_size[1] = (t - b) / scale;
        }
        if self[id].kind == Kind::ScrollFrame || self[id].spec.clip {
            s.clip = s.clip.intersect(s.rect)
        }
        s
    }
    pub fn hit(&mut self, x: f32, y: f32) -> Option<NodeId> {
        self.solve();
        self.widgets()
            .filter(|(_, w)| {
                let s = w.solved;
                let [l, r, t, b] = w.hit_insets.map(|a| a * s.scale);
                w.mouse
                    && s.visible
                    && s.clip.contains(x, y)
                    && x >= s.rect.l + l
                    && x < s.rect.r - r
                    && y >= s.rect.b + b
                    && y < s.rect.t - t
            })
            .max_by_key(|(id, w)| (w.solved.strata, w.solved.level, *id))
            .map(|(id, _)| id)
    }
}
