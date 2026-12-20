mod cache;
mod extract;
mod fixtures;
pub mod ui;
use crate::{assets::Assets, text::Fonts, tree::Tree, vm::Simulator};
use extract::FONTS;
use serde_json::Value;
use std::{
    collections::BTreeMap,
    fs,
    path::{Path, PathBuf},
    rc::Rc,
};
type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;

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

pub use cache::cache_dir;

pub(crate) fn worktree() -> &'static Path {
    Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../.."))
}

pub fn simulator(tree: Tree, art: Assets, items: &[Value]) -> crate::lua_ffi::Result<Simulator> {
    Simulator::new(tree, art, items, ui::declaration)
}

fn font(cache: &Path, name: &str) -> Result<ab_glyph::FontArc> {
    let path = cache.join("fonts").join(name);
    Ok(ab_glyph::FontArc::try_from_vec(crate::record::read_addon(&path)?)?)
}

pub fn ui_font() -> Result<ab_glyph::FontArc> {
    font(cache_dir()?, FONTS[0].1)
}

fn assets(root: &Path, extra: &[PathBuf], cache: &Path) -> Result<(Fonts, Assets)> {
    let mut fonts = Fonts::new(font(cache, FONTS[0].1)?);
    for &(_, name) in &FONTS[1..] {
        fonts.add(&format!("Fonts\\{name}"), font(cache, name)?)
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
    let mut sim = simulator(tree, Assets::default(), &[])?;
    sim.exec_host("function print(...) end", "@print")?;
    Ok(sim)
}

/// Inputs shared by independent VMs running against the same checkout.
pub struct Pack {
    fixtures: PathBuf,
    fonts: Fonts,
    art: Assets,
    maps: BTreeMap<u32, crate::tree::Map>,
    data: Value,
    font_globals: String,
    addons: Rc<BTreeMap<String, crate::host::Addon>>,
}
impl Pack {
    pub fn load(root: &Path, extra: &[PathBuf]) -> Result<Self> {
        let addons = Rc::new(crate::boot::catalog(root, extra)?);
        let cache = cache_dir()?;
        let (fonts, mut art) = assets(root, extra, cache)?;
        let native_json = cache.join("native.json");
        crate::record::file(&native_json);
        let mut data: Value = serde_json::from_slice(&fs::read(native_json)?)?;
        for (name, id) in data["aliases"].as_object().ok_or("invalid asset pack")? {
            art.alias(name, &id.to_string());
        }
        let maps = serde_json::from_value(data["maps"].take())?;
        let path = cache.join("fonts.lua");
        crate::record::file(&path);
        Ok(Self {
            font_globals: fs::read_to_string(path)?,
            fixtures: root.join("../crates/wowsim-core/src/fixtures.lua"),
            fonts,
            art,
            maps,
            data,
            addons,
        })
    }
    pub fn fixtures(&self) -> &Path {
        &self.fixtures
    }
    pub fn simulator(&self) -> Result<Simulator> {
        let mut tree = Tree::new(1280, 800, self.fonts.clone());
        tree.world.maps = self.maps.clone();
        let mut sim = assemble(
            tree,
            self.art.clone(),
            self.data["items"].as_array().ok_or("missing item data")?,
            &self.data["art"],
        )?;
        sim.exec_host(&self.font_globals, "@Blizzard_Fonts_Shared")?;
        Ok(sim)
    }
    pub fn boot(
        &self,
        sim: &mut Simulator,
        frames: u32,
        fixture: Option<&str>,
    ) -> Result<Vec<String>> {
        Ok(sim.boot_catalog(self.addons.clone(), frames, fixture)?)
    }

    /// Boot the group's installed subset. Each save runs after its addon's files
    /// and before ADDON_LOADED. An empty file means a fresh install.
    pub fn boot_installed(
        &self,
        sim: &mut Simulator,
        installed: BTreeMap<String, Vec<u8>>,
    ) -> Result<Vec<String>> {
        let mut addons = BTreeMap::new();
        for (name, save) in installed {
            let mut addon = self
                .addons
                .get(&name)
                .ok_or_else(|| format!("unknown addon {name}"))?
                .clone();
            addon.saved = (!save.is_empty()).then_some(save);
            addons.insert(name, addon);
        }
        Ok(sim.boot_catalog(Rc::new(addons), 0, None)?)
    }
}

/// The simulator a `wowsim` session runs: the host, the art pack's map answers, a silent print.
pub fn assemble(tree: Tree, art: Assets, items: &[Value], art_data: &Value) -> Result<Simulator> {
    let mut sim = simulator(tree, art, items)?;
    sim.call_host_chunk_json(include_str!("art.lua"), "@art.lua", art_data)?;
    sim.exec_host("function print(...) end", "@print")?;
    Ok(sim)
}
