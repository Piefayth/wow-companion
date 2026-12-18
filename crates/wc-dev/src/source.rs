use anyhow::{Context, Result};
use rayon::prelude::*;
use std::{
    fs,
    path::{Path, PathBuf},
    process::Command,
};

pub fn files(dir: impl AsRef<Path>, ext: &str) -> Result<Vec<PathBuf>> {
    fn walk(dir: &Path, ext: &str) -> Result<Vec<PathBuf>> {
        let mut files = Vec::new();
        let mut dirs = Vec::new();
        for entry in fs::read_dir(dir)? {
            let entry = entry?;
            let kind = entry.file_type()?;
            let path = entry.path();
            if entry.file_name().to_string_lossy().starts_with('.') {
                continue;
            }
            if kind.is_dir() {
                dirs.push(path);
            } else if kind.is_file() && (ext.is_empty() || path.extension().is_some_and(|e| e == ext)) {
                files.push(path);
            }
        }
        for child in dirs.par_iter().map(|p| walk(p, ext)).collect::<Result<Vec<_>>>()? {
            files.extend(child);
        }
        Ok(files)
    }
    if !dir.as_ref().is_dir() {
        return Ok(Vec::new());
    }
    let mut files = walk(dir.as_ref(), ext)?;
    files.sort_unstable_by(|a, b| a.as_os_str().cmp(b.as_os_str()));
    Ok(files)
}

pub fn read(path: impl AsRef<Path>) -> Result<String> {
    let p = path.as_ref();
    let data = fs::read(p).with_context(|| p.display().to_string())?;
    let text = String::from_utf8(data).unwrap_or_else(|e| String::from_utf8_lossy(e.as_bytes()).into_owned());
    Ok(normalize(text))
}

pub fn normalize(text: String) -> String {
    if memchr::memchr(b'\r', text.as_bytes()).is_some() {
        text.replace("\r\n", "\n").replace('\r', "\n")
    } else {
        text
    }
}

pub fn slash(path: &Path) -> String {
    path.to_string_lossy().replace('\\', "/")
}

pub fn git(args: &[&str]) -> Result<String> {
    git_at(Path::new("."), args)
}

pub fn git_at(dir: &Path, args: &[&str]) -> Result<String> {
    Ok(String::from_utf8(git_bytes_at(dir, args)?)?)
}

pub fn git_bytes(args: &[&str]) -> Result<Vec<u8>> {
    git_bytes_at(Path::new("."), args)
}

pub fn git_bytes_at(dir: &Path, args: &[&str]) -> Result<Vec<u8>> {
    let output = Command::new("git").args(args).current_dir(dir).output()?;
    anyhow::ensure!(output.status.success(), "{}", String::from_utf8_lossy(&output.stderr));
    Ok(output.stdout)
}

pub fn git_dir() -> Result<PathBuf> {
    if let Some(path) = std::env::var_os("GIT_DIR") {
        return Ok(path.into());
    }
    if !Path::new(".git").is_file() {
        return Ok(".git".into());
    }
    let pointer = read(".git")?;
    Ok(pointer
        .trim()
        .strip_prefix("gitdir:")
        .context("invalid gitdir")?
        .trim()
        .into())
}

pub fn checkout() -> Result<PathBuf> {
    match Path::new(".git").is_file() {
        true => checkout_of(&std::path::absolute(".")?).context("invalid git directory"),
        false => Ok(PathBuf::new()),
    }
}

/// The main checkout of the checkout at `root`: itself, the one a worktree was made from
/// (its git folder's `commondir`), or for a repository borrowing another's objects (wc-dev
/// plant's overlay, `objects/info/alternates`) that one's.
pub fn checkout_of(root: &Path) -> Option<PathBuf> {
    let dot_git = root.join(".git");
    if !dot_git.is_file() {
        return Some(root.to_path_buf());
    }
    let pointer = fs::read_to_string(&dot_git).ok()?;
    let gitdir = root.join(pointer.trim().strip_prefix("gitdir:")?.trim());
    let common = gitdir.join("commondir");
    let alternates = gitdir.join("objects/info/alternates");
    let git = if common.is_file() {
        gitdir.join(fs::read_to_string(common).ok()?.trim())
    } else if alternates.is_file() {
        PathBuf::from(fs::read_to_string(alternates).ok()?.lines().next()?).parent()?.to_path_buf()
    } else {
        gitdir
    };
    Some(std::path::absolute(git).ok()?.parent()?.to_path_buf())
}

pub fn relative(p: &Path) -> Result<PathBuf> {
    let abs = std::path::absolute(p)?;
    Ok(abs.strip_prefix(std::env::current_dir()?).unwrap_or(&abs).to_owned())
}

#[test]
fn game_data_checkout() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let main = temp.path();
    assert_eq!(checkout_of(main).as_deref(), Some(main));
    let git = main.join(".git/worktrees/w");
    fs::create_dir_all(&git)?;
    fs::write(git.join("commondir"), "../..\n")?;
    let wt = main.join("worktrees/w");
    fs::create_dir_all(&wt)?;
    fs::write(wt.join(".git"), "gitdir: ../../.git/worktrees/w\n")?;
    assert_eq!(
        checkout_of(&wt).unwrap().canonicalize()?,
        main.canonicalize()?
    );
    let cwd = std::env::current_dir()?;
    let inside = Path::new("addon").join("x.lua");
    assert_eq!(relative(&cwd.join(&inside))?, inside);
    #[cfg(windows)]
    {
        let other = if cwd.starts_with(r"Q:\") { r"R:\player" } else { r"Q:\player" };
        assert_eq!(relative(Path::new(other))?, Path::new(other));
    }
    fs::write(wt.join(".git"), "damaged")?;
    assert!(checkout_of(&wt).is_none());
    Ok(())
}
