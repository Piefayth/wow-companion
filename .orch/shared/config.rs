//! Read-only configuration shared by the standalone driver and the settings crate.
use std::{collections::BTreeMap, env, fs, io, path::{Path, PathBuf}};

pub const SETTINGS_FILE: &str = "settings.toml";

/// Environment override for the companion's data home (settings, `player/`, models, caches, logs).
pub const DATA_DIR: &str = "WOW_COMPANION_DATA";
/// Pointer file in `%LOCALAPPDATA%\wow-companion` naming an alternate data home (e.g. off C:).
pub const DATA_HOME_POINTER: &str = "data-home.txt";

/// How `resolve_dir` selected the companion's data home.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DataHomeSource {
    /// Selected by the `WOW_COMPANION_DATA` environment variable.
    Env,
    /// Selected by `%LOCALAPPDATA%\wow-companion\data-home.txt`.
    Configured,
    /// Default `%LOCALAPPDATA%\wow-companion`.
    Default,
}

/// The default companion data home, `%LOCALAPPDATA%\wow-companion` (also where
/// `data-home.txt` lives when configured to another drive/folder).
pub fn default_dir() -> Option<PathBuf> {
    Some(PathBuf::from(env::var_os("LOCALAPPDATA")?).join("wow-companion"))
}

/// Resolve the companion's data home and how it was selected:
/// 1. `WOW_COMPANION_DATA` (must be an absolute path)
/// 2. `%LOCALAPPDATA%\wow-companion\data-home.txt` (single absolute path line)
/// 3. `%LOCALAPPDATA%\wow-companion`
pub fn resolve_dir_with_source() -> io::Result<(PathBuf, DataHomeSource)> {
    if let Some(raw) = env::var_os(DATA_DIR).filter(|v| !v.is_empty()) {
        let path = PathBuf::from(raw);
        if !path.is_absolute() {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                format!("{DATA_DIR} must be an absolute path: {}", path.display()),
            ));
        }
        return Ok((path, DataHomeSource::Env));
    }
    let default = default_dir().ok_or_else(|| io::Error::other("LOCALAPPDATA is not set"))?;
    resolve_dir_from(&default)
}

/// Resolve the data home given the default `%LOCALAPPDATA%\wow-companion` root.
pub fn resolve_dir_from(default: &Path) -> io::Result<(PathBuf, DataHomeSource)> {
    let pointer = default.join(DATA_HOME_POINTER);
    match fs::read_to_string(&pointer) {
        Ok(text) => {
            let trimmed = text.trim_start_matches('\u{feff}').trim();
            if trimmed.is_empty() {
                return Ok((default.to_path_buf(), DataHomeSource::Default));
            }
            if trimmed.contains('\n') || trimmed.contains('\r') {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    format!("{}: expected a single path line", pointer.display()),
                ));
            }
            let path = PathBuf::from(trimmed);
            if !path.is_absolute() {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    format!("{}: data home must be an absolute path ({trimmed})", pointer.display()),
                ));
            }
            Ok((path, DataHomeSource::Configured))
        }
        Err(err) if err.kind() == io::ErrorKind::NotFound => Ok((default.to_path_buf(), DataHomeSource::Default)),
        Err(err) => Err(io::Error::new(err.kind(), format!("{}: {err}", pointer.display()))),
    }
}

/// Resolve the companion's data home, returning an error if unconfigured/invalid.
pub fn resolve_dir() -> io::Result<PathBuf> {
    resolve_dir_with_source().map(|(path, _)| path)
}

pub fn parse(text: &str) -> io::Result<BTreeMap<String, String>> {
    let mut entries: BTreeMap<String, String> = toml::from_str(text)
        .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "expected flat TOML with string values"))?;
    if entries.remove("schema_version").is_some_and(|v| v != "1") {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "unsupported configuration schema_version"));
    }
    Ok(entries)
}
