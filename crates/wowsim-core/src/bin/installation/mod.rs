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
