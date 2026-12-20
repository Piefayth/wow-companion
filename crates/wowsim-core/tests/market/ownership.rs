//! The sources inspected by tools::source_ownership and hashed by wc-dev.
use std::{fs::DirEntry, fs::FileType, io, path::{Path, PathBuf}};

pub fn files<I: Iterator<Item = io::Result<DirEntry>>>(
    root: &Path,
    list: impl Fn(PathBuf) -> io::Result<I>,
    is_dir: impl Fn(PathBuf) -> bool,
) -> io::Result<Vec<PathBuf>> {
    let mut pending: Vec<_> = ["addon", "src", "tools", "crates"].map(PathBuf::from).into();
    let mut files = Vec::new();
    while let Some(dir) = pending.pop() {
        for entry in list(root.join(&dir))? {
            let entry = entry?;
            let path = dir.join(entry.file_name());
            let kind = entry.file_type()?;
            if FileType::is_dir(&kind) || FileType::is_symlink(&kind) && is_dir(entry.path()) {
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
