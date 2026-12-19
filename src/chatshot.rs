//! A chat texture has power-of-two storage. The markup names its visible rectangle.
use image::{RgbaImage, imageops};
use std::{fs, io, path::{Path, PathBuf}};
use wow_companion_settings as settings;

fn render(mut pixels: RgbaImage, rect: &[u32], limit: Option<u32>) -> io::Result<(RgbaImage, u32, u32)> {
    if let [x, y, end, bottom] = *rect {
        if end <= x || bottom <= y || end > pixels.width() || bottom > pixels.height() {
            return Err(io::Error::other("invalid crop rectangle"));
        }
        pixels = imageops::crop_imm(&pixels, x, y, end - x, bottom - y).to_image();
    } else if !rect.is_empty() {
        return Err(io::Error::other("expected x0 y0 x1 y1"));
    }
    let (mut w, mut h) = pixels.dimensions();
    if let Some(max) = limit
        && w > max
    {
        h = (h as f64 * max as f64 / w as f64).round_ties_even() as u32;
        w = max;
    }
    if w == 0 || h == 0 || w.max(h) > 2048 {
        return Err(io::Error::other(format!(
            "invalid texture size {w}x{h}, crop it or use --max"
        )));
    }
    if pixels.dimensions() != (w, h) {
        pixels = imageops::resize(&pixels, w, h, imageops::FilterType::Lanczos3);
    }
    let mut tex = RgbaImage::new(w.next_power_of_two(), h.next_power_of_two());
    imageops::replace(&mut tex, &pixels, 0, 0);
    Ok((tex, w, h))
}

pub(crate) fn command(args: &[String]) -> io::Result<()> {
    let [file, name, rest @ ..] = args else {
        return Err(io::Error::other("chatshot requires an image and name"));
    };
    if name.is_empty()
        || !name
            .bytes()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, b'_' | b'-'))
    {
        return Err(io::Error::other("invalid texture name"));
    }
    let (rect, max) = match rest {
        [rect @ .., key, n] if key == "--max" => (rect, Some(n.parse().map_err(io::Error::other)?)),
        _ => (rest, None),
    };
    let rect = rect
        .iter()
        .map(|s| s.parse())
        .collect::<Result<Vec<_>, _>>()
        .map_err(io::Error::other)?;
    let input = image::open(Path::new(file)).map_err(io::Error::other)?.into_rgba8();
    let (texture, w, h) = render(input, &rect, max)?;
    for root in std::iter::once(settings::home().join("addon")).chain(settings::Settings::load().get("addons").map(PathBuf::from)) {
        let addon = root.join(crate::context::AGENT);
        if !addon.is_dir() {
            continue;
        }
        let shots = addon.join("Shots");
        fs::create_dir_all(&shots)?;
        texture
            .save(shots.join(format!("{name}.tga")))
            .map_err(io::Error::other)?;
    }
    println!("![{name}](shot:{name}:{w}x{h})");
    Ok(())
}

#[test]
fn crop_then_scale_then_pad() {
    let src = RgbaImage::from_pixel(12, 10, image::Rgba([10, 20, 30, 255]));
    let (tex, w, h) = render(src, &[2, 1, 12, 7], Some(5)).unwrap();
    assert_eq!((w, h, tex.dimensions()), (5, 3, (8, 4)));
    assert_eq!(tex[(4, 2)].0, [10, 20, 30, 255]);
    assert_eq!(tex[(5, 2)].0, [0; 4]);
}
