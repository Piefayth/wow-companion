//! Extract the Forever UI tables and fonts from the same installed build.
use anyhow::{Context, Result, ensure};
use std::{
    collections::BTreeMap,
    ffi::CStr,
    fs,
    path::{Path, PathBuf},
};
use wc_casc::{Build, Storage};
use wowsim_core::assets::Atlas;

fn word(data: &[u8], offset: usize) -> u32 {
    u32::from_le_bytes(data[offset..offset + 4].try_into().unwrap())
}

struct Row<'a> {
    bytes: &'a [u8],
    strings: &'a [u8],
    distance: usize,
    id: Option<u32>,
}

impl<'a> Row<'a> {
    fn string(&self, field: usize) -> Result<&'a str> {
        let relative = word(self.bytes, field) as usize;
        if relative == 0 {
            return Ok("");
        }
        let start = (field + relative)
            .checked_sub(self.distance)
            .context("invalid WDC5 string offset")?;
        let tail = self.strings.get(start..).context("WDC5 string out of bounds")?;
        Ok(CStr::from_bytes_until_nul(tail)?.to_str()?)
    }

    fn short(&self, field: usize) -> u16 {
        u16::from_le_bytes(self.bytes[field..field + 2].try_into().unwrap())
    }
}

// WDC5 string offsets address the logical concatenation of all records followed
// by all string tables. Locked sections still occupy space in both.
fn rows(
    data: &[u8],
    hash: u32,
    layout: u32,
    stride: usize,
    mut visit: impl FnMut(Row, &[u8]) -> Result<()>,
) -> Result<()> {
    ensure!(
        data.len() >= 204
            && &data[..4] == b"WDC5"
            && word(data, 152) == hash
            && word(data, 156) == layout
            && word(data, 144) as usize == stride,
        "unexpected WDC5 table or layout for {hash:#x}"
    );
    let n = |offset| word(data, offset) as usize;
    let end = 204 + n(200) * 40;
    let sections = data.get(204..end).context("missing WDC5 sections")?;
    let palette = end + n(176) * 4 + n(188);
    let palette = data
        .get(palette..palette + n(196))
        .context("missing WDC5 palette")?;
    let mut strings = Vec::new();
    let mut records = Vec::new();
    let mut distance = n(136) * stride;
    for section in sections.chunks_exact(40) {
        let start = word(section, 8) as usize;
        let size = word(section, 12) as usize * stride;
        let table = start + size;
        let ids = table + word(section, 16) as usize;
        let end = ids + word(section, 24) as usize;
        ensure!(end <= data.len(), "truncated WDC5 section");
        if section[..8] == [0; 8] {
            strings.extend_from_slice(&data[table..ids]);
            records.push((&data[start..table], &data[ids..end], distance));
        } else {
            strings.resize(strings.len() + ids - table, 0);
        }
        distance = distance.checked_sub(size).context("too many WDC5 records")?;
    }
    ensure!(
        distance == 0 && !records.is_empty() && strings.len() == n(148),
        "incomplete WDC5 table"
    );
    for (bytes, ids, distance) in records {
        ensure!(
            ids.is_empty() || ids.len() == bytes.len() / stride * 4,
            "invalid WDC5 ID list"
        );
        for (i, bytes) in bytes.chunks_exact(stride).enumerate() {
            let id = (!ids.is_empty()).then(|| word(ids, 4 * i));
            visit(
                Row {
                    bytes,
                    strings: &strings,
                    distance: distance - i * stride,
                    id,
                },
                palette,
            )?;
        }
    }
    Ok(())
}

fn globals(storage: &Storage) -> Result<BTreeMap<String, String>> {
    let mut strings = BTreeMap::new();
    rows(
        &storage.sections(1394440)?,
        0xbf0bc27a,
        0xd40f6d96,
        12,
        |row, palette| {
            let flags = (row.bytes[8] & 7) as usize * 4;
            ensure!(flags + 4 <= palette.len(), "invalid GlobalStrings flags");
            if word(palette, flags) & 1 != 0 {
                let key = row.string(0)?;
                if !key.is_empty() {
                    strings.insert(key.to_owned(), row.string(4)?.to_owned());
                }
            }
            Ok(())
        },
    )?;
    ensure!(!strings.is_empty(), "empty GlobalStrings");
    Ok(strings)
}

fn manifest(storage: &Storage) -> Result<BTreeMap<String, u32>> {
    let mut paths = BTreeMap::new();
    rows(&storage.require(1375801)?, 0xfebba57c, 0x618ad009, 8, |row, _| {
        let path = format!("{}{}", row.string(0)?, row.string(4)?)
            .replace('/', "\\")
            .to_ascii_lowercase();
        paths.insert(path, row.id.context("missing ManifestInterfaceData ID")?);
        Ok(())
    })?;
    Ok(paths)
}

fn atlases(storage: &Storage) -> Result<BTreeMap<String, Atlas>> {
    let mut sheets = BTreeMap::new();
    rows(&storage.require(897470)?, 0x894d3b63, 0x91378408, 20, |r, _| {
        sheets.insert(word(r.bytes, 0), (word(r.bytes, 4), r.short(12), r.short(14)));
        Ok(())
    })?;
    let mut names = BTreeMap::new();
    rows(&storage.require(897532)?, 0xb5307a56, 0x75e12f73, 32, |r, _| {
        let name = r.string(0)?.to_ascii_lowercase();
        let Some(&(file, w, h)) = sheets.get(&u32::from(r.short(8))) else {
            return Ok(());
        };
        if name.is_empty() {
            return Ok(());
        }
        let dimension = |base, over, start, end| {
            [
                r.short(over),
                r.short(base),
                r.short(end).saturating_sub(r.short(start)),
            ]
            .into_iter()
            .find(|&n| n != 0)
            .unwrap_or(0) as f32
        };
        let uv = |field, size| {
            if size == 0 {
                0.
            } else {
                r.short(field) as f32 / size as f32
            }
        };
        names.insert(
            name,
            Atlas {
                file,
                width: dimension(10, 24, 14, 16),
                height: dimension(12, 26, 18, 20),
                left_tex_coord: uv(14, w),
                right_tex_coord: uv(16, w),
                top_tex_coord: uv(18, h),
                bottom_tex_coord: uv(20, h),
                tiles_horizontally: r.bytes[28] & 1 != 0,
                tiles_vertically: r.bytes[28] & 2 != 0,
            },
        );
        Ok(())
    })?;
    // Exact names win, then the logical size of the high-resolution member.
    for (suffix, scale) in [("_2x", 0.5), ("_1x", 1.)] {
        let aliases: Vec<_> = names
            .iter()
            .filter_map(|(name, a)| {
                Some((
                    name.strip_suffix(suffix)?.to_owned(),
                    Atlas {
                        width: a.width * scale,
                        height: a.height * scale,
                        ..*a
                    },
                ))
            })
            .collect();
        for (name, atlas) in aliases {
            names.entry(name).or_insert(atlas);
        }
    }
    Ok(names)
}

fn extract(storage: &Storage, dir: &Path) -> Result<()> {
    let fonts = dir.join("fonts");
    fs::create_dir_all(&fonts)?;
    for (id, name) in wowsim_core::pack::FONTS {
        fs::write(fonts.join(name), storage.require(id)?)?;
    }
    fs::write(
        dir.join("global_strings.json"),
        serde_json::to_vec(&globals(storage)?)?,
    )?;
    fs::write(dir.join("atlases.json"), serde_json::to_vec(&atlases(storage)?)?)?;
    fs::write(
        dir.join("manifest.json"),
        serde_json::to_vec(&manifest(storage)?)?,
    )?;
    Ok(())
}

pub fn run(mut args: impl Iterator<Item = String>) -> Result<()> {
    let root = PathBuf::from(args.next().context("missing game root")?);
    let cache = PathBuf::from(args.next().context("missing cache directory")?);
    wowsim_core::record::file(&root.join(".build.info"));
    let build = Build::read(&root)?;
    let dir = cache.join(&build.key);
    let version = build.version.clone();
    if !dir.is_dir() {
        let storage = build.open(&cache)?;
        let tmp = dir.with_extension(format!("part.{}", std::process::id()));
        let result = extract(&storage, &tmp).and_then(|()| {
            if let Err(err) = fs::rename(&tmp, &dir) {
                if !dir.is_dir() {
                    return Err(err.into());
                }
            }
            Ok(())
        });
        if tmp.exists() {
            fs::remove_dir_all(&tmp)?;
        }
        result?;
    }
    println!("{}", serde_json::to_string(&(dir, version))?);
    Ok(())
}

fn png(path: &Path, w: u32, h: u32, pixels: &[u8]) -> Result<()> {
    let mut bytes = Vec::new();
    let mut encoder = png::Encoder::new(&mut bytes, w, h);
    encoder.set_color(png::ColorType::Rgba);
    encoder.set_depth(png::BitDepth::Eight);
    encoder.set_compression(png::Compression::Fast);
    encoder.write_header()?.write_image_data(pixels)?;
    let tmp = path.with_extension(format!("part.{}", std::process::id()));
    fs::write(&tmp, bytes)?;
    fs::rename(tmp, path)?;
    Ok(())
}

pub fn images(mut args: impl Iterator<Item = String>) -> Result<()> {
    let root = PathBuf::from(args.next().context("missing game root")?);
    let dir = PathBuf::from(args.next().context("missing pack directory")?);
    let build = Build::read(&root)?;
    ensure!(
        dir.ends_with(&build.key),
        "client updated during WoWSim extraction"
    );
    let storage = build.open(dir.parent().context("missing cache directory")?)?;
    let (textures, names): (Vec<u32>, Vec<String>) = serde_json::from_reader(std::io::stdin().lock())?;
    let mut sheets = BTreeMap::new();
    let mut art = wowsim_core::assets::Assets::default();
    art.load_atlases(&fs::read(dir.join("atlases.json"))?)?;
    for name in names {
        ensure!(
            name.bytes()
                .all(|b| b.is_ascii_alphanumeric() || b"-_.".contains(&b)),
            "invalid atlas name"
        );
        let atlas = art
            .atlas(&name)
            .with_context(|| format!("unknown atlas {name}"))?;
        sheets
            .entry(atlas.file)
            .or_insert_with(Vec::new)
            .push((name, atlas));
    }
    fs::create_dir_all(dir.join("atlases"))?;
    fs::create_dir_all(dir.join("textures"))?;
    let decode = |id| {
        wowsim_core::assets::blp(&storage.require(id)?)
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
                crop.extend_from_slice(&bytes[((row * w + l) * 4) as usize..((row * w + r) * 4) as usize]);
            }
            png(&dir.join(format!("atlases/{name}.png")), r - l, b - t, &crop)?;
        }
    }
    Ok(())
}
