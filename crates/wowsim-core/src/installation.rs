use std::{
    collections::BTreeMap,
    env, fs, io,
    path::{Path, PathBuf},
};
type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;
pub fn addons() -> Result<PathBuf> {
    let settings = wow_companion_settings::Settings::read()?;
    Ok(PathBuf::from(
        settings
            .get("addons")
            .ok_or("choose the game folder in setup")?,
    ))
}

pub fn accounts() -> Result<PathBuf> {
    Ok(wow_companion_settings::client_dir(&addons()?)
        .ok_or("invalid AddOns directory")?
        .join("WTF/Account"))
}

pub fn files(dir: &Path) -> Result<Vec<PathBuf>> {
    let mut paths = fs::read_dir(dir)?
        .map(|e| e.map(|e| e.path()))
        .collect::<io::Result<Vec<_>>>()?;
    paths.sort();
    Ok(paths)
}

pub fn saves(root: &Path) -> Result<Vec<PathBuf>> {
    for account in files(&accounts()?)? {
        let dir = account.join("SavedVariables");
        if !dir.is_dir() {
            continue;
        }
        let saves: Vec<_> = files(&dir)?
            .into_iter()
            .filter(|p| {
                let Some(name) = p.file_stem() else {
                    return false;
                };
                p.extension().is_some_and(|x| x == "lua")
                    && root.join(name).join(name).with_extension("toc").is_file()
            })
            .collect();
        if !saves.is_empty() {
            return Ok(saves);
        }
    }
    Err("no matching addon saves in WTF/Account".into())
}

pub fn companion() -> Result<PathBuf> {
    if let Some(path) = env::var_os("WOW_COMPANION_EXE") {
        return Ok(path.into());
    }
    Ok(checkout()?.join("target/companion/wow-companion.exe"))
}

pub fn checkout() -> Result<PathBuf> {
    let out = std::process::Command::new("git")
        .args(["rev-parse", "--path-format=absolute", "--git-common-dir"])
        .output()?;
    if !out.status.success() {
        return Err("missing main checkout".into());
    }
    let git = PathBuf::from(String::from_utf8(out.stdout)?.trim());
    let alt = git.join("objects/info/alternates");
    let git = if alt.is_file() {
        PathBuf::from(
            fs::read_to_string(alt)?
                .lines()
                .next()
                .ok_or("empty alternates")?,
        )
        .parent()
        .ok_or("no checkout")?
        .to_owned()
    } else {
        git
    };
    Ok(git.parent().ok_or("no checkout")?.to_owned())
}

pub fn build() -> Result<wc_casc::Build> {
    let addons = addons()?;
    let root = wow_companion_settings::game_root(&addons).ok_or("invalid AddOns path")?;
    crate::record::file(&root.join(".build.info"));
    Ok(wc_casc::Build::read(root)?)
}

use crate::tree::Map;

pub fn gamedata(build: &str) -> Result<PathBuf> {
    Ok(wow_companion_settings::dir()
        .ok_or("missing settings directory")?
        .join("gamedata")
        .join(build))
}

pub fn table<T: serde::de::DeserializeOwned>(
    dir: &Path,
    name: &str,
) -> Result<impl Iterator<Item = csv::Result<T>> + use<T>> {
    let path = dir.join(format!("{name}.csv"));
    crate::record::file(&path);
    Ok(csv::Reader::from_path(path)?.into_deserialize())
}

#[derive(serde::Deserialize)]
#[allow(non_snake_case)]
struct Assignment {
    UiMapID: u32,
    MapID: i32,
    OrderIndex: i32,
    UiMin_0: f64,
    UiMin_1: f64,
    UiMax_0: f64,
    UiMax_1: f64,
    Region_0: f64,
    Region_1: f64,
    Region_3: f64,
    Region_4: f64,
}
impl Assignment {
    fn full(&self) -> bool {
        [self.UiMin_0, self.UiMin_1, self.UiMax_0, self.UiMax_1] == [0., 0., 1., 1.]
    }
}

pub struct Region {
    pub c: i32,
    pub north: f64,
    pub west: f64,
    pub width: f64,
    pub height: f64,
}

/// A recorded map point has a world position only on a single, full-map assignment.
pub fn regions(dir: &Path) -> Result<BTreeMap<u64, Region>> {
    let mut unique = BTreeMap::new();
    for row in table::<Assignment>(dir, "UiMapAssignment")? {
        let a = row?;
        unique
            .entry(u64::from(a.UiMapID))
            .and_modify(|v| *v = None)
            .or_insert(Some(a));
    }
    Ok(unique
        .into_iter()
        .filter_map(|(id, a)| {
            let a = a?;
            let width = a.Region_4 - a.Region_1;
            let height = a.Region_3 - a.Region_0;
            (a.full() && width > 0. && height > 0.).then_some((
                id,
                Region {
                    c: a.MapID,
                    north: a.Region_3,
                    west: a.Region_4,
                    width,
                    height,
                },
            ))
        })
        .collect())
}

pub fn art(dir: &Path) -> Result<BTreeMap<u64, u64>> {
    #[derive(serde::Deserialize)]
    #[allow(non_snake_case)]
    struct Art {
        UiMapID: u64,
        UiMapArtID: u64,
        PhaseID: u32,
    }
    let mut out = BTreeMap::new();
    for row in table::<Art>(dir, "UiMapXMapArt")? {
        let a = row?;
        if a.PhaseID == 0 {
            out.insert(a.UiMapID, a.UiMapArtID);
        }
    }
    Ok(out)
}

pub fn load_maps(dir: &Path) -> Result<BTreeMap<u32, Map>> {
    #[derive(serde::Deserialize)]
    #[allow(non_snake_case)]
    struct UiMap {
        ID: u32,
        Name_lang: String,
        Type: u32,
        ParentUiMapID: u32,
    }
    let mut maps = BTreeMap::new();
    for row in table::<UiMap>(dir, "UiMap")? {
        let m = row?;
        maps.insert(
            m.ID,
            Map {
                name: m.Name_lang,
                kind: m.Type,
                parent: m.ParentUiMapID,
                bounds: None,
            },
        );
    }
    let mut order = BTreeMap::new();
    for row in table::<Assignment>(dir, "UiMapAssignment")? {
        let a = row?;
        if !a.full()
            || order
                .get(&a.UiMapID)
                .is_some_and(|&prev| prev <= a.OrderIndex)
        {
            continue;
        }
        if let Some(map) = maps.get_mut(&a.UiMapID) {
            order.insert(a.UiMapID, a.OrderIndex);
            map.bounds = Some((
                a.MapID,
                [a.Region_4, a.Region_1, a.Region_0, a.Region_3].map(|n| n as f32),
            ));
        }
    }
    Ok(maps)
}

#[test]
fn map_bounds_and_unambiguous_world_points() -> Result<()> {
    let dir = env::temp_dir().join(format!("wowsim-maps-{}", std::process::id()));
    fs::create_dir(&dir)?;
    fs::write(
        dir.join("UiMap.csv"),
        "\u{feff}ID,Name_lang,Type,ParentUiMapID\n1,\"One, Two\",3,0\n2,B,3,1\n",
    )?;
    fs::write(
        dir.join("UiMapAssignment.csv"),
        "UiMapID,MapID,OrderIndex,UiMin_0,UiMin_1,UiMax_0,UiMax_1,Region_0,Region_1,Region_3,Region_4\n1,0,1,0,0,1,1,2,3,4,5\n1,1,0,0,0,1,1,6,7,8,9\n2,1,0,0,0,1,1,1,2,3,4\n",
    )?;
    let maps = load_maps(&dir)?;
    assert_eq!(maps[&1].name, "One, Two");
    assert_eq!(maps[&1].bounds, Some((1, [9., 7., 6., 8.])));
    let known = regions(&dir)?;
    assert_eq!(known.len(), 1);
    assert_eq!(known[&2].north, 3.);
    fs::remove_dir_all(dir)?;
    Ok(())
}
