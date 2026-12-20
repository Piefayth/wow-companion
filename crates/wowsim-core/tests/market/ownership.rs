//! The sources inspected by tools::source_ownership and hashed by wc-dev.
use std::{fs, io, path::{Path, PathBuf}};

pub fn files(root: &Path) -> io::Result<Vec<PathBuf>> {
    let mut pending: Vec<_> = ["addon", "src", "tools", "crates"].map(PathBuf::from).into();
    let mut files = Vec::new();
    while let Some(dir) = pending.pop() {
        for entry in fs::read_dir(root.join(&dir))? {
            let entry = entry?;
            let path = dir.join(entry.file_name());
            let kind = entry.file_type()?;
            if kind.is_dir() || kind.is_symlink() && entry.path().is_dir() {
                if !matches!(entry.file_name().to_str(), Some("target" | "__pycache__")) {
                    pending.push(path);
                }
            } else if matches!(path.extension().and_then(|s| s.to_str()), Some("py" | "rs" | "lua")) {
                files.push(path);
            }
        }
    }
    Ok(files)
}
