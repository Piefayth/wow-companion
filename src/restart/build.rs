//! Copy the executable and its DLLs into a private folder so Windows
//! locks only the running copy, including during overlapping handovers.
//! A restart request asks each running copy for a build newer than its own. The
//! request stays where it is: every copy keeps the last one it answered beside its
//! exe, so the companion and the watcher both see the same request.

use std::{fs, io, path::{Path, PathBuf}};

const ANSWERED: &str = "answered.request";

pub(crate) fn restart_request() -> io::Result<PathBuf> {
    Ok(wow_companion_settings::made_dir()?.join("restart.request"))
}

/// Where the copy running as `exe` keeps the last request it answered.
pub(crate) fn answered(exe: &Path) -> PathBuf {
    exe.with_file_name(ANSWERED)
}

/// A request's text, empty when there is none.
pub(crate) fn read_request(path: &Path) -> io::Result<String> {
    match fs::read_to_string(path) {
        Err(err) if err.kind() == io::ErrorKind::NotFound => Ok(String::new()),
        result => result,
    }
}

/// Held while a copy is made and started, and while old ones are cleared: a copy
/// not running yet looks like one that is done.
pub(crate) fn lock_bin() -> io::Result<fs::File> {
    wow_companion_settings::lock_file(&wow_companion_settings::made_dir()?.join("bin.lock"))
}

/// Copy `source` aside as `name` and `start` the copy. It answers the request made
/// before it. One made while it is copied may be for a newer build, so the request
/// is read first.
pub(crate) fn start_copy<T>(source: &Path, name: &str, start: impl FnOnce(&Path) -> io::Result<T>) -> io::Result<T> {
    let _bin = lock_bin()?;
    let folder = wow_companion_settings::made_dir()?.join("bin").join(name);
    fs::create_dir_all(&folder)?;
    let exe = folder.join(format!("{name}.exe"));
    fs::write(answered(&exe), read_request(&restart_request()?)?)?;
    copy_with_dlls(source, &exe)?;
    start(&exe)
}

pub(crate) fn copy_with_dlls(source: &Path, exe: &Path) -> io::Result<()> {
    fs::copy(source, exe)?;
    if let Some(beside) = source.parent() {
        for entry in fs::read_dir(beside)?.flatten() {
            let path = entry.path();
            if path.extension().is_some_and(|ext| ext.eq_ignore_ascii_case("dll")) {
                fs::copy(&path, exe.with_file_name(entry.file_name()))?;
            }
        }
    }
    Ok(())
}
