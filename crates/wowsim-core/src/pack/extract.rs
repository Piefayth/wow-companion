//! Extract the Forever UI tables and fonts from the same installed build.
use super::fixtures;
use crate::{assets::Atlas, installation};
use anyhow::{Context, Result, ensure};
use serde_json::json;
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    path::Path,
};
use wc_casc::{Build, Storage};

pub(super) const FONTS: [(u32, &str); 4] = [
    (615960, "FRIZQT__.TTF"),
    (615958, "ARIALN.TTF"),
    (615962, "MORPHEUS.TTF"),
    (615961, "skurri.ttf"),
];

fn word(data: &[u8], offset: usize) -> u32 {
    u32::from_le_bytes(data[offset..offset + 4].try_into().unwrap())
}

fn globals(storage: &Storage) -> Result<BTreeMap<String, String>> {
    let mut strings = BTreeMap::new();
    storage.table(1394440, 0xbf0bc27a, 0xd40f6d96, 12, |row| {
        let flags = row
            .values
            .get(2)
            .and_then(wc_casc::wdc5::WdcVal::as_u32)
            .context("invalid GlobalStrings flags")?;
        if flags & 1 != 0 {
            let key = row.string(0)?;
            if !key.is_empty() {
                strings.insert(key.to_owned(), row.string(4)?.to_owned());
            }
        }
        Ok(())
    })?;
    ensure!(!strings.is_empty(), "empty GlobalStrings");
    Ok(strings)
}

fn manifest(storage: &Storage) -> Result<BTreeMap<String, u32>> {
    let mut paths = BTreeMap::new();
    storage.table(1375801, 0xfebba57c, 0x618ad009, 8, |row| {
        let path = format!("{}{}", row.string(0)?, row.string(4)?)
            .replace('/', "\\")
            .to_ascii_lowercase();
        paths.insert(path, row.id.context("missing ManifestInterfaceData ID")?);
        Ok(())
    })?;
    Ok(paths)
}

fn sheet_size(name: &str, width: u16, height: u16) -> Result<(f32, f32)> {
    ensure!(
        width > 0 && height > 0,
        "invalid sheet size {width}x{height} for atlas {name}"
    );
    Ok((width.into(), height.into()))
}

#[test]
fn zero_sheet_dimensions_identify_the_atlas() {
    for (w, h) in [(0, 64), (64, 0), (0, 0)] {
        let error = sheet_size("Broken-Atlas", w, h).unwrap_err();
        assert!(error.to_string().contains("Broken-Atlas"));
    }
}

fn member_dimension(override_size: u16, size: u16, start: u16, end: u16) -> Option<f32> {
    [override_size, size, end.saturating_sub(start)]
        .into_iter()
        .find(|&n| n > 0)
        .map(f32::from)
}

#[test]
fn member_size_uses_overrides_then_dimensions_then_positive_spans() {
    assert_eq!(member_dimension(24, 32, 10, 74), Some(24.));
    assert_eq!(member_dimension(0, 32, 10, 74), Some(32.));
    assert_eq!(member_dimension(0, 0, 10, 74), Some(64.));
    assert_eq!(member_dimension(0, 0, 10, 10), None);
    assert_eq!(member_dimension(0, 0, 10, 9), None);
}

fn atlases(storage: &Storage) -> Result<BTreeMap<String, Atlas>> {
    let mut sheets = BTreeMap::new();
    storage.table(897470, 0x894d3b63, 0x91378408, 20, |r| {
        sheets.insert(
            word(r.bytes, 0),
            (word(r.bytes, 4), r.short(12), r.short(14)),
        );
        Ok(())
    })?;
    let mut names = BTreeMap::new();
    storage.table(897532, 0xb5307a56, 0x75e12f73, 32, |r| {
        let name = r.string(0)?;
        let Some(&(file, w, h)) = sheets.get(&u32::from(r.short(8))) else {
            return Ok(());
        };
        if name.is_empty() {
            return Ok(());
        }
        let (w, h) = sheet_size(name, w, h)?;
        let [left, right, top, bottom] = [14, 16, 18, 20].map(|offset| r.short(offset));
        let (Some(width), Some(height)) = (
            member_dimension(r.short(24), r.short(10), left, right),
            member_dimension(r.short(26), r.short(12), top, bottom),
        ) else {
            return Ok(());
        };
        names.insert(
            name.to_ascii_lowercase(),
            Atlas {
                file,
                width,
                height,
                left_tex_coord: f32::from(left) / w,
                right_tex_coord: f32::from(right) / w,
                top_tex_coord: f32::from(top) / h,
                bottom_tex_coord: f32::from(bottom) / h,
                tiles_horizontally: r.bytes[28] & 1 != 0,
                tiles_vertically: r.bytes[28] & 2 != 0,
            },
        );
        Ok(())
    })?;
    Ok(names)
}

pub(super) fn assets(build: &Build, data: &Path, census: &Path, dir: &Path) -> super::Result<()> {
    let mut ids = BTreeSet::from_iter(fixtures::TEXTURES.iter().copied());
    let maps = installation::load_maps(data)?;
    let art = fixtures::maps(data, &mut ids)?;
    let items = fixtures::items(census, &build.version, &mut ids)?;
    let storage = build.open()?;
    let fonts = dir.join("fonts");
    fs::create_dir(&fonts)?;
    for (id, name) in FONTS {
        fs::write(fonts.join(name), storage.require(id)?)?;
    }
    fs::write(
        dir.join("global_strings.json"),
        serde_json::to_vec(&globals(&storage)?)?,
    )?;
    let atlas = atlases(&storage)?;
    fs::write(dir.join("atlases.json"), serde_json::to_vec(&atlas)?)?;
    let manifest = manifest(&storage)?;
    for path in fixtures::PATHS {
        let name = format!("{path}.blp").to_ascii_lowercase();
        ids.insert(
            *manifest
                .get(&name)
                .with_context(|| format!("missing texture {name}"))?,
        );
    }
    let aliases: BTreeMap<_, _> = manifest
        .iter()
        .filter(|(_, file)| ids.contains(file))
        .map(|(path, id)| (path.trim_end_matches(".blp"), id))
        .collect();
    let native = json!({"maps":maps,"items":items,"art":art,"aliases":aliases,"manifest_entries":manifest.len()});
    fs::write(dir.join("native.json"), serde_json::to_vec(&native)?)?;
    images(&storage, dir, ids, &atlas)?;
    Ok(())
}

fn png(path: &Path, w: u32, h: u32, pixels: &[u8]) -> Result<()> {
    let mut encoder = png::Encoder::new(std::io::BufWriter::new(fs::File::create(path)?), w, h);
    encoder.set_color(png::ColorType::Rgba);
    encoder.set_depth(png::BitDepth::Eight);
    encoder.set_compression(png::Compression::Fast);
    let mut writer = encoder.write_header()?;
    writer.write_image_data(pixels)?;
    writer.finish()?;
    Ok(())
}

fn images(
    storage: &Storage,
    dir: &Path,
    textures: BTreeSet<u32>,
    atlas: &BTreeMap<String, Atlas>,
) -> Result<()> {
    let mut sheets = BTreeMap::new();
    for name in fixtures::ATLASES.split_whitespace() {
        let a = atlas
            .get(name)
            .with_context(|| format!("unknown atlas {name}"))?;
        sheets
            .entry(a.file)
            .or_insert_with(Vec::new)
            .push((name, a));
    }
    fs::create_dir_all(dir.join("atlases"))?;
    fs::create_dir_all(dir.join("textures"))?;
    let decode = |id| {
        crate::assets::blp(&storage.require(id)?)
            .map_err(anyhow::Error::msg)
            .with_context(|| format!("texture {id}"))
    };
    for id in textures {
        let (w, h, bytes) = decode(id)?;
        png(&dir.join(format!("textures/{id}.png")), w, h, &bytes)?;
    }
    for (id, members) in sheets {
        let (w, h, bytes) = decode(id)?;
        for (name, a) in members {
            let x = |u: f32| (u * w as f32).round() as u32;
            let y = |v: f32| (v * h as f32).round() as u32;
            let (l, r, t, b) = (
                x(a.left_tex_coord),
                x(a.right_tex_coord),
                y(a.top_tex_coord),
                y(a.bottom_tex_coord),
            );
            ensure!(
                l < r && r <= w && t < b && b <= h,
                "invalid atlas bounds for {name}"
            );
            let mut crop = Vec::new();
            for row in t..b {
                crop.extend_from_slice(
                    &bytes[((row * w + l) * 4) as usize..((row * w + r) * 4) as usize],
                );
            }
            png(
                &dir.join(format!("atlases/{name}.png")),
                r - l,
                b - t,
                &crop,
            )?;
        }
    }
    Ok(())
}
