use crate::{assets::Assets, text::Fonts, tree::Tree, vm::Simulator};
use serde_json::Value;
use std::{
    collections::BTreeMap,
    fs,
    path::{Path, PathBuf},
};
type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;

pub const FONTS: [(u32, &str); 4] = [
    (615960, "FRIZQT__.TTF"),
    (615958, "ARIALN.TTF"),
    (615962, "MORPHEUS.TTF"),
    (615961, "skurri.ttf"),
];

fn add_art(art: &mut Assets, dir: &Path) -> Result<()> {
    let Some(addon) = dir.file_name().map(|n| n.to_string_lossy()) else {
        return Ok(());
    };
    let path = dir.join("Art");
    if !path.is_dir() {
        return Ok(());
    }
    crate::record::dir(&path);
    for item in fs::read_dir(path)? {
        let path = item?.path();
        if path.extension().is_some_and(|e| e == "tga") {
            let name = path.file_stem().unwrap().to_string_lossy();
            art.file(&format!(r"Interface\AddOns\{addon}\Art\{name}"), path);
        }
    }
    Ok(())
}

fn assets(root: &Path, extra: &[PathBuf], cache: &Path) -> Result<(Fonts, Assets)> {
    let font = |name: &str| -> Result<_> {
        let path = cache.join("fonts").join(name);
        crate::record::file(&path);
        Ok(ab_glyph::FontArc::try_from_vec(fs::read(path)?)?)
    };
    let mut fonts = Fonts::new(font(FONTS[0].1)?);
    for &(_, name) in &FONTS[1..] {
        fonts.add(&format!("Fonts\\{name}"), font(name)?)
    }

    let symbols = Path::new(r"C:\Windows\Fonts\seguisym.ttf");
    if symbols.is_file() {
        crate::record::file(symbols);
        fonts.add(
            "Segoe UI Symbol",
            ab_glyph::FontArc::try_from_vec(fs::read(symbols)?)?,
        )
    }
    let mut art = Assets::default();
    let atlases = cache.join("atlases.json");
    crate::record::file(&atlases);
    art.load_atlases(&fs::read(atlases)?)?;
    for dir in ["textures", "atlases"] {
        let dir_path = cache.join(dir);
        crate::record::dir(&dir_path);
        for e in fs::read_dir(&dir_path)? {
            let path = e?.path();
            if path.extension().is_some_and(|x| x == "png") {
                art.file(path.file_stem().unwrap().to_str().unwrap(), path.clone());
            }
        }
    }
    crate::record::dir(root);
    for e in fs::read_dir(root)? {
        add_art(&mut art, &e?.path())?;
    }
    for dir in extra {
        add_art(&mut art, dir)?;
    }
    Ok((fonts, art))
}
pub fn load_headless(maps: BTreeMap<u32, crate::tree::Map>) -> Result<Simulator> {
    let mut tree = Tree::new(0, 0, Fonts::default());
    tree.world.maps = maps;
    let mut sim = Simulator::new(tree, Assets::default(), &[])?;
    sim.exec_host("function print(...) end", "@print")?;
    Ok(sim)
}

pub fn load(root: &Path, extra: &[PathBuf], cache: &Path) -> Result<Simulator> {
    let (fonts, mut art) = assets(root, extra, cache)?;
    let native_json = cache.join("native.json");
    crate::record::file(&native_json);
    let data: Value = serde_json::from_slice(&fs::read(native_json)?)?;
    for (name, id) in data["aliases"].as_object().ok_or("invalid asset pack")? {
        art.alias(name, &id.to_string());
    }
    let mut tree = Tree::new(1280, 800, fonts);
    let maps_tsv = cache.join("maps.tsv");
    crate::record::file(&maps_tsv);
    for row in fs::read_to_string(maps_tsv)?.lines() {
        let cols: Vec<_> = row.split('\t').collect();
        let bounds = match &cols[4..] {
            [] => None,
            [inst, l, r, b, t] => Some((
                inst.parse()?,
                [l.parse()?, r.parse()?, b.parse()?, t.parse()?],
            )),
            _ => return Err("bad map bounds".into()),
        };
        tree.world.maps.insert(
            cols[0].parse()?,
            crate::tree::Map {
                name: cols[1].into(),
                kind: cols[2].parse()?,
                parent: cols[3].parse()?,
                bounds,
            },
        );
    }
    let mut sim = assemble(
        tree,
        art,
        data["items"].as_array().ok_or("missing item data")?,
        &data["art"],
    )?;
    sim.exec_host(data["fonts"].as_str().ok_or("missing font globals")?, "@Blizzard_Fonts_Shared")?;
    Ok(sim)
}

/// The simulator a `wowsim` session runs: the host, the art pack's map answers, a silent print.
pub fn assemble(tree: Tree, art: Assets, items: &[Value], art_data: &Value) -> Result<Simulator> {
    let mut sim = Simulator::new(tree, art, items)?;
    sim.call_host_chunk_json(include_str!("art.lua"), "@art.lua", art_data)?;
    sim.exec_host("function print(...) end", "@print")?;
    Ok(sim)
}
