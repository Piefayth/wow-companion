//! A frame is repainted in full. Only sampled texture pixels and glyph masks persist.
use crate::{
    assets::Assets,
    text::{Glyph, Ink},
    tree::{Anchor, Color, Kind, NodeId, Paint, Pair, Rect, Tree, Widget},
};
use std::{
    collections::{BTreeSet, HashMap},
    io::Write,
};
use tiny_skia::{ColorU8, PathBuilder, Pixmap, Stroke, Transform};

#[derive(Clone, Copy)]
struct BoxPx {
    x: i32,
    y: i32,
    r: i32,
    b: i32,
}
impl BoxPx {
    fn screen(r: Rect, h: i32) -> Self {
        Self {
            x: r.l.round() as i32,
            y: h - r.t.round() as i32,
            r: r.r.round() as i32,
            b: h - r.b.round() as i32,
        }
    }
    fn intersect(self, c: Self) -> Self {
        Self {
            x: self.x.max(c.x),
            y: self.y.max(c.y),
            r: self.r.min(c.r),
            b: self.b.min(c.b),
        }
    }
    fn width(self) -> i32 {
        self.r - self.x
    }
    fn height(self) -> i32 {
        self.b - self.y
    }
    fn valid(self) -> bool {
        self.r > self.x && self.b > self.y
    }
}
fn multiply(a: Color, b: Color) -> Color {
    std::array::from_fn(|i| a[i] * b[i])
}
fn bytes(c: Color) -> [u8; 4] {
    c.map(|v| (v * 255.).round() as u8)
}
fn over(dst: &mut [u8], src: &[u8], add: bool) {
    let inv = 255 - src[3] as u32;
    for n in 0..3 {
        dst[n] = if add {
            dst[n].saturating_add(src[n])
        } else {
            src[n] + ((dst[n] as u32 * inv + 127) / 255) as u8
        }
    }
}
#[derive(PartialEq)]
struct Sample {
    name: String,
    size: [i32; 2],
    crop: [i32; 4],
    uv: Option<[Pair; 4]>,
    tile: [bool; 2],
    color: Color,
    offsets: [Pair; 4],
    gradient: Option<(bool, Color, Color)>,
}
struct Sprite {
    sample: Sample,
    image: Pixmap,
    opaque: bool,
}
fn corners([w, h]: [i32; 2], offsets: [Pair; 4]) -> [Pair; 4] {
    let corners = [
        [0., 0.],
        [0., h as f32],
        [w as f32, 0.],
        [w as f32, h as f32],
    ];
    std::array::from_fn(|i| [corners[i][0] + offsets[i][0], corners[i][1] - offsets[i][1]])
}
impl Sample {
    fn raster(self, src: Option<&Pixmap>) -> Option<Sprite> {
        let [w, h] = self.size;
        let [ox, oy, dw, dh] = self.crop;
        let mut image = Pixmap::new(dw.try_into().ok()?, dh.try_into().ok()?)?;
        let mut opaque = true;
        let xy = corners([w, h], self.offsets);
        let warped = self.offsets != [[0.; 2]; 4];
        for (y, row) in image.pixels_mut().chunks_exact_mut(dw as usize).enumerate() {
            for (x, dst) in row.iter_mut().enumerate() {
                let (x, y) = (x as f32 + ox as f32 + 0.5, y as f32 + oy as f32 + 0.5);
                let [u, v] = if warped {
                    let Some(p) =
                        triangle([x, y], xy, [0, 1, 2]).or_else(|| triangle([x, y], xy, [3, 2, 1]))
                    else {
                        opaque = false;
                        continue;
                    };
                    p
                } else {
                    [x / w as f32, y / h as f32]
                };
                let mut color = self.color;
                if let Some((vertical, a, b)) = self.gradient {
                    let f = if vertical { 1. - v } else { u };
                    color = multiply(color, std::array::from_fn(|i| a[i] + f * (b[i] - a[i])))
                }
                let [mut r, mut g, mut b, mut a] = bytes(color);
                if let Some(img) = src {
                    let coord = |i: usize, len: u32| {
                        let q = if let Some(corners) = self.uv {
                            let [tl, bl, tr, br] = corners.map(|p| p[i]);
                            ((tl * (1. - u) + tr * u) * (1. - v) + (bl * (1. - u) + br * u) * v)
                                * len as f32
                        } else {
                            [u, v][i]
                                * if self.tile[i] {
                                    self.size[i] as f32
                                } else {
                                    len as f32
                                }
                        } - 0.5;
                        let low = q.floor() as i32;
                        let index = |n: i32| {
                            if self.tile[i] {
                                n.rem_euclid(len as i32) as u32
                            } else {
                                n.clamp(0, len as i32 - 1) as u32
                            }
                        };
                        (index(low), index(low + 1), q - low as f32)
                    };
                    let (x0, x1, fx) = coord(0, img.width());
                    let (y0, y1, fy) = coord(1, img.height());
                    let px = [
                        img.pixel(x0, y0)?,
                        img.pixel(x1, y0)?,
                        img.pixel(x0, y1)?,
                        img.pixel(x1, y1)?,
                    ];
                    let sample = |value: fn(tiny_skia::PremultipliedColorU8) -> u8| {
                        let [tl, tr, bl, br] = px.map(|p| value(p) as f32);
                        (tl * (1. - fx) + tr * fx) * (1. - fy) + (bl * (1. - fx) + br * fx) * fy
                    };
                    use tiny_skia::PremultipliedColorU8 as P;
                    let opacity = sample(P::alpha);
                    if opacity == 0. {
                        opaque = false;
                        continue;
                    }
                    let mix = |c: u8, v: f32| (c as f32 * v / opacity).round() as u8;
                    r = mix(r, sample(P::red));
                    g = mix(g, sample(P::green));
                    b = mix(b, sample(P::blue));
                    a = (a as f32 * opacity / 255.).round() as u8;
                }
                opaque &= a == 255;
                *dst = ColorU8::from_rgba(r, g, b, a).premultiply();
            }
        }
        Some(Sprite {
            image,
            opaque,
            sample: self,
        })
    }
}
fn triangle(p: Pair, xy: [Pair; 4], indices: [usize; 3]) -> Option<Pair> {
    let [a, b, c] = indices.map(|i| xy[i]);
    let cross = |b: Pair, c: Pair| (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]);
    let d = cross(b, c);
    let u = cross(p, c) / d;
    let v = cross(b, p) / d;
    if u >= 0. && v >= 0. && u + v <= 1. {
        Some(if indices[0] == 0 {
            [v, u]
        } else {
            [1. - v, 1. - u]
        })
    } else {
        None
    }
}
#[derive(Clone, Copy, Eq, Hash, PartialEq, Ord, PartialOrd)]
enum Op {
    Background,
    Edge,
    Region,
}
pub struct Renderer<'a> {
    assets: &'a Assets,
    canvas: Pixmap,
    cache: HashMap<(NodeId, Op, usize), Sprite>,
    pub missing: BTreeSet<String>,
}
impl<'a> Renderer<'a> {
    pub fn new(assets: &'a Assets, width: u32, height: u32) -> Self {
        Self {
            assets,
            canvas: Pixmap::new(width.max(1), height.max(1)).expect("valid canvas dimensions"),
            cache: HashMap::new(),
            missing: BTreeSet::new(),
        }
    }
    pub fn rgba(&self) -> &[u8] {
        self.canvas.data()
    }
    pub fn png(&self, out: impl Write) -> Result<(), png::EncodingError> {
        let mut enc = png::Encoder::new(out, self.canvas.width(), self.canvas.height());
        enc.set_color(png::ColorType::Rgba);
        enc.set_depth(png::BitDepth::Eight);
        enc.set_compression(png::Compression::Fast);
        let mut writer = enc.write_header()?;
        writer.write_image_data(self.rgba())?;
        writer.finish()
    }
    pub fn render(&mut self, t: &Tree) -> &[u8] {
        assert_eq!(t.complete, t.epoch, "solve before painting");
        self.canvas
            .fill(tiny_skia::Color::from_rgba8(14, 15, 18, 255));
        self.missing.clear();
        let h = self.canvas.height() as i32;
        let mut ops = vec![];
        for (id, w) in t.widgets() {
            let s = w.solved;
            if !s.visible || s.alpha == 0. {
                continue;
            }
            if w.paint.backdrop.is_some() {
                ops.push((s.strata, s.level, 0, -9, id, id, Op::Background));
                ops.push((s.strata, s.level, 1, 0, id, id, Op::Edge));
            }
            if w.kind.region() || w.kind == Kind::EditBox {
                let parent = if w.kind.region() {
                    w.parent.unwrap_or(t.root)
                } else {
                    id
                };
                let f = &t[parent];
                let layer = if w.kind == Kind::EditBox {
                    3
                } else {
                    w.paint.layer
                };
                if layer == 4 && !f.paint.highlight && t.world.hover != Some(parent) {
                    continue;
                }
                ops.push((
                    f.solved.strata,
                    f.solved.level,
                    layer,
                    w.paint.sub,
                    parent,
                    id,
                    Op::Region,
                ));
            }
        }
        ops.sort_unstable();
        for (_, _, _, _, _, id, op) in ops {
            let w = &t[id];
            let s = w.solved;
            let clip = BoxPx::screen(s.clip, h).intersect(BoxPx {
                x: 0,
                y: 0,
                r: self.canvas.width() as i32,
                b: h,
            });
            let area = BoxPx::screen(s.rect, h);
            if !clip.valid() {
                continue;
            }
            match op {
                Op::Region => match w.kind {
                    Kind::Texture => {
                        self.image((id, op, 0), area, clip, &w.paint, s.alpha, s.scale)
                    }
                    Kind::Line => self.line(t, w, clip),
                    _ => self.text(w, id, area, clip),
                },
                _ => self.backdrop(id, w, area, clip, op),
            }
        }
        self.rgba()
    }
    fn image(
        &mut self,
        key: (NodeId, Op, usize),
        area: BoxPx,
        clip: BoxPx,
        p: &Paint,
        alpha: f32,
        scale: f32,
    ) {
        let name = p.texture.as_deref().unwrap_or("");
        let white = name.eq_ignore_ascii_case(r"Interface\Buttons\WHITE8X8");
        if name.is_empty() && p.solid.is_none() && p.gradient.is_none() {
            return;
        }
        let mut color = multiply(p.tint, p.solid.unwrap_or([1.; 4]));
        color[3] *= alpha;
        let offsets = p.offsets.map(|o| o.map(|v| v * scale));
        let xy = corners([area.width(), area.height()], offsets);
        let xs = xy.map(|p| p[0]);
        let ys = xy.map(|p| p[1]);
        let min = |a: [f32; 4]| a.into_iter().fold(f32::INFINITY, f32::min).floor() as i32;
        let max = |a: [f32; 4]| a.into_iter().fold(f32::NEG_INFINITY, f32::max).ceil() as i32;
        let bounds = BoxPx {
            x: area.x + min(xs),
            y: area.y + min(ys),
            r: area.x + max(xs),
            b: area.y + max(ys),
        };
        let clipped = bounds.intersect(clip);
        if !clipped.valid() {
            return;
        }
        if (white || name.is_empty()) && p.gradient.is_none() && offsets == [[0.; 2]; 4] {
            let mut paint = tiny_skia::Paint::default();
            let [r, g, b, a] = bytes(color);
            paint.set_color_rgba8(r, g, b, a);
            if p.add {
                paint.blend_mode = tiny_skia::BlendMode::Plus
            }
            let rect = tiny_skia::Rect::from_xywh(
                clipped.x as f32,
                clipped.y as f32,
                clipped.width() as f32,
                clipped.height() as f32,
            )
            .unwrap();
            self.canvas
                .fill_rect(rect, &paint, Transform::identity(), None);
            return;
        }
        let sample = Sample {
            name: name.into(),
            size: [area.width(), area.height()],
            crop: [
                clipped.x - area.x,
                clipped.y - area.y,
                clipped.width(),
                clipped.height(),
            ],
            uv: p.uv,
            tile: p.tile,
            color,
            offsets,
            gradient: p.gradient,
        };
        if !self.cache.get(&key).is_some_and(|s| s.sample == sample) {
            let src = if name.is_empty() || white {
                None
            } else if let Some(img) = self.assets.get(name) {
                Some(img)
            } else {
                self.missing.insert(name.into());
                return;
            };
            let Some(sprite) = sample.raster(src) else {
                return;
            };
            self.cache.insert(key, sprite);
        }
        let sprite = &self.cache[&key];
        let width = self.canvas.width() as i32;
        let count = clipped.width() as usize * 4;
        for y in clipped.y..clipped.b {
            let di = ((y * width + clipped.x) * 4) as usize;
            let si = (y - clipped.y) as usize * count;
            let dst = &mut self.canvas.data_mut()[di..di + count];
            let src = &sprite.image.data()[si..si + count];
            if sprite.opaque && !p.add {
                dst.copy_from_slice(src)
            } else {
                for (d, s) in dst.chunks_exact_mut(4).zip(src.chunks_exact(4)) {
                    over(d, s, p.add)
                }
            }
        }
    }
    fn backdrop(&mut self, id: NodeId, w: &Widget, area: BoxPx, clip: BoxPx, op: Op) {
        let bg = w.paint.backdrop.as_ref().unwrap();
        let s = w.solved;
        let mut p = Paint { ..Paint::default() };
        if op == Op::Background {
            let [l, r, t, b] = bg.insets.map(|v| (v * s.scale).round() as i32);
            p.texture = bg.bg.clone();
            p.tint = bg.color;
            self.image(
                (id, op, 0),
                BoxPx {
                    x: area.x + l,
                    y: area.y + t,
                    r: area.r - r,
                    b: area.b - b,
                },
                clip,
                &p,
                s.alpha,
                s.scale,
            );
        } else if let Some(edge) = &bg.edge {
            p.texture = Some(edge.clone());
            p.tint = bg.border;
            let k = ((bg.thickness * s.scale).round() as i32)
                .min(area.width() / 2)
                .min(area.height() / 2);
            let xs = [area.x, area.x + k, area.r - k, area.r];
            let ys = [area.y, area.y + k, area.b - k, area.b];
            for (idx, (x, y)) in [
                (0, 1),
                (2, 1),
                (1, 0),
                (1, 2),
                (0, 0),
                (2, 0),
                (0, 2),
                (2, 2),
            ]
            .into_iter()
            .enumerate()
            {
                let u = idx as f32 / 8.;
                let v = u + 0.125;
                p.uv = Some(if x == 1 {
                    [[u, 1.], [v, 1.], [u, 0.], [v, 0.]]
                } else {
                    [[u, 0.], [u, 1.], [v, 0.], [v, 1.]]
                });
                self.image(
                    (id, op, idx),
                    BoxPx {
                        x: xs[x],
                        y: ys[y],
                        r: xs[x + 1],
                        b: ys[y + 1],
                    },
                    clip,
                    &p,
                    s.alpha,
                    s.scale,
                );
            }
        }
    }
    fn line(&mut self, t: &Tree, w: &Widget, clip: BoxPx) {
        let [Some(a), Some(b)] = w.paint.ends else {
            return;
        };
        let at = |a: Anchor| {
            let [x, y] = t[a.target.or(w.parent).unwrap_or(t.root)]
                .solved
                .rect
                .at(a.relative);
            [
                x + a.offset[0] * w.solved.scale,
                self.canvas.height() as f32 - y - a.offset[1] * w.solved.scale,
            ]
        };
        let [x, y] = at(a);
        let [u, v] = at(b);
        let width = w.paint.thickness * w.solved.scale;
        if !(width > 0. && [x, y, u, v, width].into_iter().all(f32::is_finite)) {
            return;
        }
        let bounds = clip.intersect(BoxPx {
            x: (x.min(u) - width).floor() as i32,
            y: (y.min(v) - width).floor() as i32,
            r: (x.max(u) + width).ceil() as i32,
            b: (y.max(v) + width).ceil() as i32,
        });
        if !bounds.valid() {
            return;
        }
        let mut path = PathBuilder::new();
        path.move_to(x, y);
        path.line_to(u, v);
        let Some(path) = path.finish() else {
            return;
        };
        let Some(mut tile) = Pixmap::new(bounds.width() as u32, bounds.height() as u32) else {
            return;
        };
        let mut paint = tiny_skia::Paint::default();
        let [r, g, b, a] = multiply(w.paint.tint, w.paint.solid.unwrap_or([1.; 4]));
        let [r, g, b, a] = bytes([r, g, b, a * w.solved.alpha]);
        paint.set_color_rgba8(r, g, b, a);
        tile.stroke_path(
            &path,
            &paint,
            &Stroke {
                width,
                ..Default::default()
            },
            Transform::from_translate(-bounds.x as f32, -bounds.y as f32),
            None,
        );
        self.canvas.draw_pixmap(
            bounds.x,
            bounds.y,
            tile.as_ref(),
            &Default::default(),
            Transform::identity(),
            None,
        );
    }
    fn text(&mut self, w: &Widget, id: NodeId, area: BoxPx, clip: BoxPx) {
        let Some(lines) = &w.lines else { return };
        let p = &w.paint;
        let s = w.solved;
        let mut y = area.y as f32 + (area.height() as f32 - lines.height) * p.align[1];
        let mut index = 0;
        for row in &lines.rows {
            let mut x = area.x as f32 + (area.width() as f32 - row.width) * p.align[0];
            for piece in &row.pieces {
                let mut color = piece.color.map_or(p.tint, |mut c| {
                    c[3] *= p.tint[3];
                    c
                });
                color[3] *= s.alpha;
                match &piece.ink {
                    Ink::Glyph(_, g) => {
                        let m = g.metrics;
                        let left = x + m.xmin as f32;
                        let top = y + (row.height - piece.height) * 0.5 + lines.baseline
                            - m.ymin as f32
                            - m.height as f32;
                        if p.shadow[3] > 0. {
                            let mut shadow = p.shadow;
                            shadow[3] *= color[3];
                            self.glyph(
                                g,
                                left + p.shadow_offset[0] * s.scale,
                                top - p.shadow_offset[1] * s.scale,
                                clip,
                                shadow,
                            );
                        }
                        self.glyph(g, left, top, clip, color);
                    }
                    Ink::Image(name, [dx, dy], uv) => {
                        let l = (x + dx).round() as i32;
                        let top = (y + (row.height - piece.height) * 0.5 - dy).round() as i32;
                        let img = Paint {
                            texture: Some(name.clone()),
                            uv: *uv,
                            tint: color,
                            ..Paint::default()
                        };
                        self.image(
                            (id, Op::Region, index),
                            BoxPx {
                                x: l,
                                y: top,
                                r: l + (piece.width - dx).round().max(1.) as i32,
                                b: top + piece.height.round() as i32,
                            },
                            clip,
                            &img,
                            1.,
                            s.scale,
                        );
                        index += 1;
                    }
                }
                x += piece.width;
            }
            y += row.height + w.spec.text.spacing * s.scale;
        }
    }
    fn glyph(&mut self, g: &Glyph, x: f32, y: f32, clip: BoxPx, color: Color) {
        let (x, y) = (x.round() as i32, y.round() as i32);
        let width = self.canvas.width() as usize;
        let [r, gc, b, a] = bytes(color);
        let m = g.metrics;
        let span = clip.intersect(BoxPx {
            x,
            y,
            r: x + m.width as i32,
            b: y + m.height as i32,
        });
        if !span.valid() {
            return;
        }
        for row in span.y..span.b {
            let di = (row as usize * width + span.x as usize) * 4;
            let si = (row - y) as usize * m.width + (span.x - x) as usize;
            let len = span.width() as usize;
            for (d, &coverage) in self.canvas.data_mut()[di..di + len * 4]
                .chunks_exact_mut(4)
                .zip(&g.mask[si..si + len])
            {
                if coverage == 0 {
                    continue;
                }
                let a = (a as u32 * coverage as u32 + 127) / 255;
                let mix = |c: u8, d: u8| ((c as u32 * a + d as u32 * (255 - a) + 127) / 255) as u8;
                d[0] = mix(r, d[0]);
                d[1] = mix(gc, d[1]);
                d[2] = mix(b, d[2]);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample() -> Sample {
        Sample {
            name: String::new(),
            size: [2, 1],
            crop: [0, 0, 2, 1],
            color: [1.; 4],
            tile: [false; 2],
            uv: None,
            offsets: [[0.; 2]; 4],
            gradient: None,
        }
    }

    #[test]
    fn explicit_uv_flips_and_filters_in_premultiplied_space() {
        let mut source = Pixmap::new(2, 1).unwrap();
        source.data_mut()[..4].copy_from_slice(&[200, 0, 0, 255]);
        let flipped = Sample {
            uv: Some([[1., 0.], [1., 1.], [0., 0.], [0., 1.]]),
            ..sample()
        }
        .raster(Some(&source))
        .unwrap();
        assert!(!flipped.opaque);
        assert_eq!(flipped.image.data(), &[0, 0, 0, 0, 200, 0, 0, 255]);
        let blend = Sample {
            size: [1, 1],
            crop: [0, 0, 1, 1],
            ..sample()
        }
        .raster(Some(&source))
        .unwrap();
        assert_eq!(blend.image.data(), &[100, 0, 0, 128]);
    }

    #[test]
    fn offsets_can_move_the_quad_outside_its_original_bounds() {
        let moved = Sample {
            offsets: [[1., 0.]; 4],
            crop: [0, 0, 3, 1],
            ..sample()
        }
        .raster(None)
        .unwrap();
        assert_eq!(
            moved.image.data(),
            &[0, 0, 0, 0, 255, 255, 255, 255, 255, 255, 255, 255]
        );
    }
}
