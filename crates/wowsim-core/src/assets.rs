//! Cache keys are WoW texture paths, file IDs or atlas names. The caller supplies bytes.
use std::{collections::HashMap, io::Cursor};
use tiny_skia::{ColorU8, Pixmap};

pub fn blp(bytes: &[u8]) -> Result<(u32, u32, Vec<u8>), String> {
    if bytes.len() < 88 || !bytes.starts_with(b"BLP2") {
        return Err("expected BLP2".into());
    }
    let num = |i: usize| u32::from_le_bytes(bytes[i..i + 4].try_into().unwrap()) as usize;
    let (w, h) = (num(12), num(16));
    let data = bytes
        .get(num(20)..)
        .and_then(|v| v.get(..num(84)))
        .ok_or("truncated BLP")?;
    if bytes[8] == 3 && w.checked_mul(h).and_then(|n| n.checked_mul(4)) == Some(data.len()) {
        let mut rgba = data.to_vec();
        for pixel in rgba.chunks_exact_mut(4) {
            pixel.swap(0, 2);
        }
        return Ok((w as u32, h as u32, rgba));
    }
    if bytes[8] != 2 {
        return Err(format!("unsupported BLP encoding {}", bytes[8]));
    }
    let stride = if bytes[10] == 0 { 8 } else { 16 };
    let cols = w.div_ceil(4);
    if cols
        .checked_mul(h.div_ceil(4))
        .and_then(|n| n.checked_mul(stride))
        != Some(data.len())
    {
        return Err("invalid BLP size".into());
    }
    let mut rgba = vec![
        0;
        w.checked_mul(h)
            .and_then(|n| n.checked_mul(4))
            .ok_or("BLP dimensions")?
    ];
    let mut block = [0; 64];
    for (i, src) in data.chunks_exact(stride).enumerate() {
        match bytes[10] {
            0 => bcdec_rs::bc1(src, &mut block, 16),
            1 => bcdec_rs::bc2(src, &mut block, 16),
            7 => bcdec_rs::bc3(src, &mut block, 16),
            _ => return Err("unsupported BLP codec".into()),
        }
        let x = i % cols * 4;
        let y = i / cols * 4;
        let len = (w - x).min(4) * 4;
        for j in 0..(h - y).min(4) {
            let offset = ((y + j) * w + x) * 4;
            rgba[offset..offset + len].copy_from_slice(&block[j * 16..j * 16 + len])
        }
    }
    Ok((w as u32, h as u32, rgba))
}
#[cfg(feature = "lua")]
#[derive(Clone, Copy, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Atlas {
    pub file: u32,
    pub width: f32,
    pub height: f32,
    pub left_tex_coord: f32,
    pub right_tex_coord: f32,
    pub top_tex_coord: f32,
    pub bottom_tex_coord: f32,
    pub tiles_horizontally: bool,
    pub tiles_vertically: bool,
}

#[derive(Default, Clone)]
pub struct Assets {
    images: HashMap<String, std::rc::Rc<Image>>,
    #[cfg(feature = "lua")]
    atlases: std::rc::Rc<HashMap<String, Atlas>>,
}
struct Image {
    decoded: std::cell::OnceCell<Option<Pixmap>>,
    path: std::path::PathBuf,
}
impl Assets {
    #[cfg(feature = "lua")]
    pub fn load_atlases(&mut self, bytes: &[u8]) -> serde_json::Result<()> {
        self.atlases = std::rc::Rc::new(serde_json::from_slice(bytes)?);
        Ok(())
    }

    #[cfg(feature = "lua")]
    pub fn atlas(&self, name: &str) -> Option<Atlas> {
        self.atlases.get(&name.to_ascii_lowercase()).copied()
    }

    pub fn decode(&mut self, name: &str, bytes: &[u8]) -> Result<(), String> {
        let decoded = Self::parse(bytes)?;
        self.images.insert(
            name.to_ascii_lowercase(),
            std::rc::Rc::new(Image {
                decoded: Some(decoded).into(),
                path: Default::default(),
            }),
        );
        Ok(())
    }
    pub fn file(&mut self, name: &str, path: std::path::PathBuf) {
        self.images.insert(
            name.to_ascii_lowercase(),
            std::rc::Rc::new(Image {
                decoded: Default::default(),
                path,
            }),
        );
    }
    pub fn alias(&mut self, alias: &str, source: &str) {
        if let Some(asset) = self.images.get(source) {
            self.images.insert(alias.to_ascii_lowercase(), asset.clone());
        }
    }
    fn parse(bytes: &[u8]) -> Result<Pixmap, String> {
        let (w, h, rgba) = if bytes.starts_with(b"BLP2") {
            blp(bytes)?
        } else if bytes.starts_with(b"\x89PNG") {
            let mut decoder = png::Decoder::new(Cursor::new(bytes));
            decoder.set_transformations(
                png::Transformations::normalize_to_color8() | png::Transformations::ALPHA,
            );
            let mut reader = decoder.read_info().map_err(|e| e.to_string())?;
            let mut raw = vec![0; reader.output_buffer_size().ok_or("PNG size")?];
            let info = reader.next_frame(&mut raw).map_err(|e| e.to_string())?;
            let rgba = match info.color_type {
                png::ColorType::Rgba => raw,
                png::ColorType::Rgb => raw
                    .chunks_exact(3)
                    .flat_map(|c| [c[0], c[1], c[2], 255])
                    .collect(),
                png::ColorType::GrayscaleAlpha => raw
                    .chunks_exact(2)
                    .flat_map(|c| [c[0], c[0], c[0], c[1]])
                    .collect(),
                png::ColorType::Grayscale => raw.into_iter().flat_map(|c| [c, c, c, 255]).collect(),
                _ => return Err("indexed PNG".into()),
            };
            (info.width, info.height, rgba)
        } else {
            if bytes.len() < 18
                || bytes[1] != 0
                || !matches!(bytes[2], 2 | 10)
                || !matches!(bytes[16], 24 | 32)
            {
                return Err("expected true-color TGA or PNG".into());
            }
            let w = u16::from_le_bytes([bytes[12], bytes[13]]) as usize;
            let h = u16::from_le_bytes([bytes[14], bytes[15]]) as usize;
            let stride = bytes[16] as usize / 8;
            let start = 18 + bytes[0] as usize;
            let n = w
                .checked_mul(h)
                .and_then(|n| n.checked_mul(stride))
                .ok_or("TGA size")?;
            let mut data = bytes.get(start..).ok_or("TGA header")?;
            let mut pixels = Vec::new();
            let src = if bytes[2] == 10 {
                while pixels.len() < n {
                    let (&tag, body) = data.split_first().ok_or("missing TGA packet")?;
                    let count = (tag as usize & 127) + 1;
                    let size = if tag & 128 == 0 {
                        stride * count
                    } else {
                        stride
                    };
                    let (chunk, rest) =
                        body.split_at_checked(size).ok_or("truncated TGA packet")?;
                    for _ in 0..stride * count / size {
                        pixels.extend_from_slice(chunk)
                    }
                    data = rest;
                }
                if pixels.len() != n {
                    return Err("invalid TGA packet length".into());
                }
                &pixels[..]
            } else {
                data.get(..n).ok_or("truncated TGA")?
            };
            let mut rgba = Vec::new();
            for y in 0..h {
                for x in 0..w {
                    let row = if bytes[17] & 32 == 0 { h - 1 - y } else { y };
                    let col = if bytes[17] & 16 == 0 { x } else { w - 1 - x };
                    let p = &src[(row * w + col) * stride..];
                    rgba.extend([p[2], p[1], p[0], if stride == 4 { p[3] } else { 255 }]);
                }
            }
            (w as u32, h as u32, rgba)
        };
        let mut image = Pixmap::new(w, h).ok_or("invalid dimensions")?;
        for (dst, p) in image.pixels_mut().iter_mut().zip(rgba.chunks_exact(4)) {
            *dst = ColorU8::from_rgba(p[0], p[1], p[2], p[3]).premultiply()
        }
        Ok(image)
    }
    pub fn get(&self, name: &str) -> Option<&Pixmap> {
        let asset = self.images.get(&name.to_ascii_lowercase())?;
        asset
            .decoded
            .get_or_init(|| {
                crate::record::file(&asset.path);
                Self::parse(&std::fs::read(&asset.path).ok()?).ok()
            })
            .as_ref()
    }
}
