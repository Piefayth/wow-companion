use super::*;
pub const ORDER: [(&str, &str); 20] = [
    ("compendium:home", "populated"),
    ("compendium:item", "cold"),
    ("compendium:item", "populated"),
    ("compendium:npc", "populated"),
    ("compendium:recipe", "populated"),
    ("compendium:zone", "populated"),
    ("compendium:quest", "populated"),
    ("counter:front", "empty"),
    ("counter:front", "populated"),
    ("counter:sell", "empty"),
    ("counter:sell", "loading"),
    ("counter:sell", "populated"),
    ("counter:posts", "empty"),
    ("counter:posts", "populated"),
    ("mailbox:inbox", "empty"),
    ("mailbox:inbox", "populated"),
    ("errands:front", "empty"),
    ("errands:front", "active"),
    ("agent:chat", "transcript"),
    ("agent:panel", "live_v2"),
];
pub const FILMS: [&str; 2] = ["sell_items_async", "agent_panel_stream"];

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
        let mut reader = png::Decoder::new(io::BufReader::new(fs::File::open(path)?)).read_info()?;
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
    #[cfg(test)]
    pub fn coverage(&self) -> (f64, f64) {
        let (w, h) = (self.w, self.h);
        let mut bg = [0.; 3];
        let mut std = 0.;
        let count = self.pixels.len() as f64;
        for c in 0..3 {
            let mut border: Vec<_> = (0..w)
                .flat_map(|x| [self.get(x, 0)[c], self.get(x, h - 1)[c]])
                .chain((0..h).flat_map(|y| [self.get(0, y)[c], self.get(w - 1, y)[c]]))
                .collect();
            border.sort_unstable();
            bg[c] = (border[w + h] as f64 + border[w + h - 1] as f64) / 2.;
            let (sum, sq) = self.pixels.iter().fold((0., 0.), |(s, q), p| {
                let v = p[c] as f64;
                (s + v, q + v * v)
            });
            std += (sq / count - (sum / count).powi(2)).max(0.).sqrt();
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
            "changed_pixels":changed,"changed_ratio":changed as f64/n,"ssim":ssim,"size_changed":(self.w,self.h)!=(b.w,b.h)}),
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
}
pub fn sheet(path: &Path, images: &[Image]) -> Result<()> {
    let (tw, th, cols) = (320, 240, 4);
    let mut image = Image::solid(tw * cols, th * images.len().div_ceil(cols), [20, 20, 20]);
    for (i, src) in images.iter().enumerate() {
        let scale = ((tw - 8) as f64 / src.w as f64).min((th - 8) as f64 / src.h as f64);
        let (w, h) = ((src.w as f64 * scale) as usize, (src.h as f64 * scale) as usize);
        for y in 0..h {
            let row = (i / cols * th + (th - h) / 2 + y) * image.w + i % cols * tw + (tw - w) / 2;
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

pub fn command(cmd: &str, args: Vec<String>) -> Result<V> {
    let dir = |k: &str| {
        args.windows(2)
            .find(|a| a[0] == k)
            .map(|a| PathBuf::from(&a[1]))
            .ok_or_else(|| format!("missing {k}"))
    };
    if args.iter().any(|a| a == "--list") {
        return match cmd {
            "storyboard" => Ok(json!({"storyboard":ORDER})),
            "filmstrip" => Ok(json!({"filmstrips":FILMS})),
            _ => Err("unknown list".into()),
        };
    }
    if cmd != "diff" {
        return Err("expected --list".into());
    }
    let (a, b, out) = (dir("--before")?, dir("--after")?, dir("--out")?);
    let manifest = |p: &Path| -> Result<V> { Ok(serde_json::from_slice(&fs::read(p.join("storyboard.json"))?)?) };
    let (before, after) = (manifest(&a)?, manifest(&b)?);
    let mut heat = vec![];
    let mut entries = vec![];
    let (mut identical, mut changed, mut regressed) = (0, 0, 0);
    let new = after["entries"].as_array().ok_or("missing entries")?;
    for prev in before["entries"].as_array().ok_or("missing entries")? {
        let next = new
            .iter()
            .find(|e| e["screen"] == prev["screen"] && e["state"] == prev["state"])
            .ok_or("missing screen")?;
        let load = |p: &Path, e: &V| Image::read(&p.join(e["png_path"].as_str().ok_or("missing frame")?));
        let (mut metrics, img) = load(&a, prev)?.diff(&load(&b, next)?);
        heat.push(img);
        let status = if next["status"] == "FAIL" && prev["status"] != "FAIL" {
            regressed += 1;
            "regressed"
        } else if metrics["changed_pixels"] != 0 {
            changed += 1;
            "changed"
        } else {
            identical += 1;
            "identical"
        };
        for k in ["screen", "state"] {
            metrics[k] = prev[k].clone();
        }
        metrics["status"] = json!(status);
        entries.push(metrics);
    }
    if entries.is_empty() || entries.len() != new.len() {
        return Err("incompatible storyboards".into());
    }
    fs::create_dir_all(&out)?;
    sheet(&out.join("diff_sheet.png"), &heat)?;
    let data = json!({"ok":regressed==0,"entries":entries,"total":entries.len(),"identical":identical,"changed":changed,"regressed":regressed});
    fs::write(out.join("diff.json"), serde_json::to_vec(&data)?)?;
    Ok(data)
}
