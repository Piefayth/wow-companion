use super::{BufWriter, Path, Result, V, fs, io, json, pack};
use ab_glyph::{Font, ScaleFont};

type Pixel = [u8; 3];
pub struct Image {
    pub w: usize,
    pub h: usize,
    pub pixels: Vec<Pixel>,
}
fn luma([r, g, b]: Pixel) -> f64 {
    0.299 * r as f64 + 0.587 * g as f64 + 0.114 * b as f64
}
impl Image {
    pub fn solid(w: usize, h: usize, color: Pixel) -> Self {
        Self {
            w,
            h,
            pixels: vec![color; w * h],
        }
    }
    pub fn read(path: &Path) -> Result<Self> {
        let mut reader = png::Decoder::new(io::Cursor::new(wowsim_core::record::read(path)?)).read_info()?;
        let mut bytes = vec![0; reader.output_buffer_size().ok_or("image too large")?];
        let frame = reader.next_frame(&mut bytes)?;
        let channels = frame.color_type.samples();
        if channels < 3 || frame.bit_depth != png::BitDepth::Eight {
            return Err("expected 8-bit RGB or RGBA".into());
        }
        let pixels = bytes.chunks_exact(channels).map(|p| [p[0], p[1], p[2]]).collect();
        Ok(Self {
            w: frame.width as usize,
            h: frame.height as usize,
            pixels,
        })
    }
    fn get(&self, x: usize, y: usize) -> Pixel {
        if x >= self.w || y >= self.h {
            [0; 3]
        } else {
            self.pixels[y * self.w + x]
        }
    }
    pub fn coverage(&self) -> (f64, f64) {
        let (w, h) = (self.w, self.h);
        let mut bg = [0.; 3];
        let mut sums = [0u64; 3];
        let mut squares = [0u64; 3];
        let count = self.pixels.len() as f64;
        for p in &self.pixels {
            for i in 0..3 {
                let v = p[i] as u64;
                sums[i] += v;
                squares[i] += v * v;
            }
        }
        let mut std = 0.;
        for c in 0..3 {
            let mut border: Vec<_> = (0..w)
                .flat_map(|x| [self.get(x, 0)[c], self.get(x, h - 1)[c]])
                .chain((0..h).flat_map(|y| [self.get(0, y)[c], self.get(w - 1, y)[c]]))
                .collect();
            border.sort_unstable();
            bg[c] = (border[w + h] as f64 + border[w + h - 1] as f64) / 2.;
            std += (squares[c] as f64 / count - (sums[c] as f64 / count).powi(2))
                .max(0.)
                .sqrt();
        }
        let visible = self
            .pixels
            .iter()
            .filter(|p| (0..3).any(|i| (p[i] as f64 - bg[i]).abs() > 10.))
            .count();
        (visible as f64 / count, std / 3.)
    }
    pub fn diff(&self, b: &Self) -> (V, Self) {
        let (w, h) = (self.w.max(b.w), self.h.max(b.h));
        let mut heat = Self::solid(w, h, [0; 3]);
        let (mut changed, mut max, mut sum, mut squares) = (0usize, 0u8, 0u64, 0u64);
        for y in 0..h {
            for x in 0..w {
                let (p, q) = (self.get(x, y), b.get(x, y));
                let mut peak = 0;
                for i in 0..3 {
                    let d = p[i].abs_diff(q[i]);
                    peak = peak.max(d);
                    sum += d as u64;
                    squares += (d as u64).pow(2);
                }
                max = max.max(peak);
                heat.pixels[y * w + x] = if peak > 0 {
                    changed += 1;
                    let r = peak.saturating_mul(4).max(64);
                    [r, (r as f64 * 0.38) as u8, 28]
                } else {
                    [(luma(q) * 0.30) as u8; 3]
                };
            }
        }
        let n = (w * h) as f64;
        let ssim = if changed == 0 { 1. } else { self.ssim(b, w, h) };
        (
            json!({"mae":sum as f64/(3.*n),"rmse":(squares as f64/(3.*n)).sqrt(),"max_abs_diff":max,
            "changed_pixels":changed,"total_pixels":w*h,"changed_ratio":changed as f64/n,"ssim":ssim,"size_changed":(self.w,self.h)!=(b.w,b.h)}),
            heat,
        )
    }
    // Move a 7x7 window over the two luminance planes, retaining one column sum per x.
    fn ssim(&self, b: &Self, w: usize, h: usize) -> f64 {
        let k = 7.min(w).min(h);
        let moments = |x, y| {
            let (a, b) = (luma(self.get(x, y)), luma(b.get(x, y)));
            [a, b, a * a, b * b, a * b]
        };
        let mut cols = vec![[0.; 5]; w];
        let mut total = 0.;
        for y in 0..h {
            let mut win = [0.; 5];
            for x in 0..w {
                let add = moments(x, y);
                let drop = if y >= k { moments(x, y - k) } else { [0.; 5] };
                for i in 0..5 {
                    cols[x][i] += add[i] - drop[i];
                    win[i] += cols[x][i];
                    if x >= k {
                        win[i] -= cols[x - k][i];
                    }
                }
                if x + 1 < k || y + 1 < k {
                    continue;
                }
                let [a, b, aa, bb, ab] = win.map(|v| v / (k * k) as f64);
                let variance = (aa - a * a).max(0.) + (bb - b * b).max(0.);
                total += (2. * a * b + 6.5025) * (2. * (ab - a * b) + 58.5225)
                    / ((a * a + b * b + 6.5025) * (variance + 58.5225));
            }
        }
        (total / ((w + 1 - k) * (h + 1 - k)) as f64).clamp(0., 1.)
    }
    pub fn from_rgba(p: &tiny_skia::Pixmap) -> Self {
        Self {
            w: p.width() as usize,
            h: p.height() as usize,
            pixels: p.data().chunks_exact(4).map(|v| [v[0], v[1], v[2]]).collect(),
        }
    }
    fn label(&mut self, font: &ab_glyph::FontArc, x: usize, y: usize, width: usize, label: &str) {
        let f = font.as_scaled(18.);
        let mut pen = ab_glyph::point(x as f32, y as f32 + f.ascent());
        for c in label.chars() {
            let id = f.glyph_id(c);
            if pen.x + f.h_advance(id) > (x + width) as f32 {
                break;
            }
            if let Some(outline) = font.outline_glyph(id.with_scale_and_position(18., pen)) {
                let bounds = outline.px_bounds();
                outline.draw(|dx, dy, a| {
                    let x = (bounds.min.x + dx as f32) as usize;
                    let y = (bounds.min.y + dy as f32) as usize;
                    if x < self.w && y < self.h {
                        self.pixels[y * self.w + x] = [(20. + 215. * a) as u8; 3];
                    }
                });
            }
            pen.x += f.h_advance(id);
        }
    }
}

pub fn sheet(path: &Path, cols: usize, cells: &[(String, Option<&Image>)]) -> Result<()> {
    let font = pack::ui_font()?;
    let (tw, th) = (420, 316);
    let cols = cols.min(cells.len());
    let mut image = Image::solid(tw * cols, th * cells.len().div_ceil(cols), [20, 20, 20]);
    for (i, (label, src)) in cells.iter().enumerate() {
        let left = i % cols * tw;
        let top = i / cols * th;
        image.label(&font, left + 8, top + 5, tw - 16, label);
        let Some(src) = src else { continue };
        let scale = ((tw - 12) as f64 / src.w as f64).min((th - 32) as f64 / src.h as f64);
        let (w, h) = ((src.w as f64 * scale) as usize, (src.h as f64 * scale) as usize);
        for y in 0..h {
            let row = (top + (th + 24 - h) / 2 + y) * image.w + left + (tw - w) / 2;
            for x in 0..w {
                image.pixels[row + x] = src.get(x * src.w / w, y * src.h / h);
            }
        }
    }
    let mut enc = png::Encoder::new(BufWriter::new(fs::File::create(path)?), image.w as u32, image.h as u32);
    enc.set_color(png::ColorType::Rgb);
    enc.set_compression(png::Compression::Fast);
    let mut out = enc.write_header()?;
    out.write_image_data(image.pixels.as_flattened())?;
    Ok(out.finish()?)
}
