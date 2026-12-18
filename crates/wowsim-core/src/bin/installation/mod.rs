use super::*;

pub fn addons() -> Result<PathBuf> {
    let settings = wow_companion_settings::Settings::read()?;
    Ok(PathBuf::from(
        settings
            .get("addons")
            .ok_or("choose the game folder in setup")?,
    ))
}

pub fn accounts() -> Result<PathBuf> {
    Ok(addons()?
        .ancestors()
        .nth(2)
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
    let out = std::process::Command::new("git")
        .args(["rev-parse", "--path-format=absolute", "--git-common-dir"])
        .output()?;
    if !out.status.success() {
        return Err("set WOW_COMPANION_EXE outside a checkout".into());
    }
    Ok(Path::new(String::from_utf8(out.stdout)?.trim())
        .parent()
        .ok_or("no checkout")?
        .join("target/companion/wow-companion.exe"))
}

pub fn build() -> Result<String> {
    let info = std::process::Command::new(companion()?)
        .args(["items", "build"])
        .output()?;
    if !info.status.success() {
        return Err(String::from_utf8_lossy(&info.stderr).into_owned().into());
    }
    Ok(String::from_utf8(info.stdout)?
        .split_whitespace()
        .next()
        .ok_or("missing build")?
        .to_owned())
}

use wowsim_core::tree::Map;
fn csv_rows(text: &str) -> Vec<Vec<String>> {
    let mut rows = Vec::new();
    for line in text.trim_start_matches('\u{feff}').lines() {
        let line = line.trim_end_matches('\r');
        if line.is_empty() {
            continue;
        }
        let mut fields = Vec::new();
        let mut chars = line.chars().peekable();
        loop {
            let mut field = String::new();
            if chars.peek() == Some(&'"') {
                chars.next();
                while let Some(c) = chars.next() {
                    if c == '"' {
                        if chars.peek() == Some(&'"') {
                            chars.next();
                            field.push('"');
                        } else {
                            break;
                        }
                    } else {
                        field.push(c);
                    }
                }
            } else {
                while let Some(&c) = chars.peek() {
                    if c == ',' {
                        break;
                    }
                    field.push(c);
                    chars.next();
                }
            }
            fields.push(field);
            if chars.peek() == Some(&',') {
                chars.next();
            } else {
                break;
            }
        }
        rows.push(fields);
    }
    rows
}

pub fn load_maps(dir: &Path) -> Result<BTreeMap<u32, Map>> {
    let col = |header: &[String], name: &str| -> Result<usize> {
        header
            .iter()
            .position(|h| h == name)
            .ok_or_else(|| format!("missing CSV column {name}").into())
    };
    let uimap_path = dir.join("UiMap.csv");
    wowsim_core::record::file(&uimap_path);
    let uimap_rows = csv_rows(&fs::read_to_string(uimap_path)?);
    let header = uimap_rows.first().ok_or("empty UiMap.csv")?;
    let (i_id, i_name, i_type, i_parent) = (
        col(header, "ID")?,
        col(header, "Name_lang")?,
        col(header, "Type")?,
        col(header, "ParentUiMapID")?,
    );
    let mut maps = BTreeMap::new();
    for row in &uimap_rows[1..] {
        maps.insert(
            row[i_id].parse()?,
            Map {
                name: row[i_name].clone(),
                kind: row[i_type].parse()?,
                parent: row[i_parent].parse()?,
                bounds: None,
            },
        );
    }
    let assign_path = dir.join("UiMapAssignment.csv");
    wowsim_core::record::file(&assign_path);
    let assign_rows = csv_rows(&fs::read_to_string(assign_path)?);
    let header = assign_rows.first().ok_or("empty UiMapAssignment.csv")?;
    let (i_min0, i_min1, i_max0, i_max1) = (
        col(header, "UiMin_0")?,
        col(header, "UiMin_1")?,
        col(header, "UiMax_0")?,
        col(header, "UiMax_1")?,
    );
    let (i_r0, i_r1, i_r3, i_r4) = (
        col(header, "Region_0")?,
        col(header, "Region_1")?,
        col(header, "Region_3")?,
        col(header, "Region_4")?,
    );
    let (i_mid, i_ord, i_inst) = (
        col(header, "UiMapID")?,
        col(header, "OrderIndex")?,
        col(header, "MapID")?,
    );
    let mut best: BTreeMap<u32, (i32, i32, [f32; 4])> = BTreeMap::new();
    for row in &assign_rows[1..] {
        let span = (
            row[i_min0].parse::<f64>()?,
            row[i_min1].parse::<f64>()?,
            row[i_max0].parse::<f64>()?,
            row[i_max1].parse::<f64>()?,
        );
        if span != (0.0, 0.0, 1.0, 1.0) {
            continue;
        }
        let mid: u32 = row[i_mid].parse()?;
        let ord: i32 = row[i_ord].parse()?;
        if best.get(&mid).is_some_and(|&(prev, _, _)| ord >= prev) {
            continue;
        }
        best.insert(
            mid,
            (
                ord,
                row[i_inst].parse()?,
                [
                    row[i_r4].parse()?,
                    row[i_r1].parse()?,
                    row[i_r0].parse()?,
                    row[i_r3].parse()?,
                ],
            ),
        );
    }
    for (mid, (_, inst, bounds)) in best {
        if let Some(map) = maps.get_mut(&mid) {
            map.bounds = Some((inst, bounds));
        }
    }
    Ok(maps)
}
