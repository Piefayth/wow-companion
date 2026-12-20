//! Copy the executable and its DLLs into a private folder so Windows
//! locks only the running copy, including during overlapping handovers.

use std::{fs, io, path::{Path, PathBuf}};

pub(crate) fn copy_aside(source: &Path, name: &str) -> io::Result<PathBuf> {
    let folder = wow_companion_settings::made_dir()?.join("bin").join(name);
    fs::create_dir_all(&folder)?;
    let exe = folder.join(format!("{name}.exe"));
    fs::copy(source, &exe)?;
    if let Some(beside) = source.parent() {
        for entry in fs::read_dir(beside)?.flatten() {
            let path = entry.path();
            if path.extension().is_some_and(|ext| ext.eq_ignore_ascii_case("dll")) {
                fs::copy(&path, folder.join(entry.file_name()))?;
            }
        }
    }
    Ok(exe)
}
