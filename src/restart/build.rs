//! Copy the executable and its DLLs into a private folder so Windows
//! locks only the running copy, including during overlapping handovers.
//! A restart request asks for a copy newer than the one running.

use std::{fs, io, path::{Path, PathBuf}};

pub(crate) fn restart_request() -> io::Result<PathBuf> {
    Ok(wow_companion_settings::made_dir()?.join("restart.request"))
}

/// The copy a companion starts from when none runs. It answers any request made
/// before it, so that one goes first; one made while it starts may be for a newer
/// build, so it stays for the companion to claim.
pub(crate) fn companion_copy(source: &Path) -> io::Result<PathBuf> {
    match fs::remove_file(restart_request()?) {
        Err(err) if err.kind() != io::ErrorKind::NotFound => eprintln!("the old restart request stays: {err}"),
        _ => {}
    }
    copy_aside(source, &format!("companion-{}", std::process::id()))
}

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
