//! Only Cargo debug output in registered linked checkouts can be retired.
//! A deletion owns its batch, never a path a new build can reuse.
mod lease;
pub use lease::{build, pin};

use std::{
    fs::{self, File},
    io::{self, ErrorKind},
    os::windows::fs::MetadataExt,
    path::{Component, Path, PathBuf},
};

const WORKSPACES: &[&str] = &[
    "", "crates/setup", "crates/wc-dev", "crates/wc-nav", "crates/wc-orch",
    "crates/wc-tickets", "crates/wowsim-core",
];

fn plain(path: &Path) -> Option<fs::Metadata> {
    const REPARSE_POINT: u32 = 0x400;
    fs::symlink_metadata(path).ok().filter(|m| m.file_attributes() & REPARSE_POINT == 0)
}

/// Inspect parents before looking up a child. Even a canonical path could have
/// reached its destination through a junction.
fn directory(path: &Path) -> bool {
    path.is_absolute() && !path.components().any(|c| c == Component::ParentDir)
        && path.ancestors().collect::<Vec<_>>().into_iter().rev()
            .all(|p| plain(p).is_some_and(|m| m.is_dir()))
}

fn read(path: &Path) -> Option<String> {
    if !plain(path)?.is_file() {
        return None;
    }
    fs::read_to_string(path).ok()
}

fn ensure_directory(path: &Path) -> io::Result<()> {
    match fs::create_dir(path) {
        Ok(()) => Ok(()),
        Err(e) if e.kind() == ErrorKind::AlreadyExists && directory(path) => Ok(()),
        Err(e) => Err(e),
    }
}

pub struct Checkout(PathBuf);

impl Checkout {
    pub fn pool(repo: &Path, pool: &Path, slot: impl Fn(&str) -> bool) -> Vec<(String, Self)> {
        if !directory(pool) {
            return vec![];
        }
        fs::read_dir(pool).into_iter().flatten().flatten().filter_map(|e| {
            let name = e.file_name().into_string().ok()?;
            if !slot(&name) {
                return None;
            }
            Some((name, Self::linked(repo, &e.path())?))
        }).collect()
    }

    pub fn linked(repo: &Path, root: &Path) -> Option<Self> {
        if !directory(root) {
            return None;
        }
        let git = root.join(".git");
        let pointer = read(&git)?;
        let admin = Path::new(pointer.trim().strip_prefix("gitdir: ")?);
        if admin.parent()? != repo.join(".git/worktrees") || !directory(admin)
            || Path::new(read(&admin.join("gitdir"))?.trim()) != git
        {
            return None;
        }
        Some(Self(root.to_owned()))
    }

    fn trash(&self) -> PathBuf {
        self.0.join("target/wc-retired")
    }

    pub fn pending(&self) -> Vec<Retired> {
        let trash = self.trash();
        if !directory(&trash) {
            return vec![];
        }
        fs::read_dir(trash).into_iter().flatten().flatten()
            .filter(|e| e.file_name().to_string_lossy().parse::<u64>().is_ok())
            .map(|e| Retired(e.path())).filter(Retired::owned).collect()
    }

    /// A new batch per rename allows immediate reuse even with a previous deletion stuck.
    fn retire(&self, source: &Path) -> io::Result<Retired> {
        let trash = self.trash();
        ensure_directory(&self.0.join("target"))?;
        ensure_directory(&trash)?;
        for n in 0u64.. {
            let batch = trash.join(n.to_string());
            match fs::create_dir(&batch) {
                Err(e) if e.kind() == ErrorKind::AlreadyExists => continue,
                result => result?,
            }
            let marker = batch.join("owned");
            if let Err(e) = File::create_new(&marker).and_then(|_| fs::rename(source, batch.join("data"))) {
                let _ = fs::remove_file(marker);
                let _ = fs::remove_dir(batch);
                return Err(e);
            }
            return Ok(Retired(batch));
        }
        unreachable!()
    }

    /// Under pressure return after one workspace so the caller can measure actual recovery.
    pub fn release(&self, scope: Scope) -> Vec<Retired> {
        let mut batches = Vec::new();
        const EXCLUSIVE_NOWAIT: u32 = 2 | 1;
        let Ok(_exclusive) = lease::lock(&self.0, EXCLUSIVE_NOWAIT) else { return batches };
        for workspace in WORKSPACES {
            let dir = self.0.join(workspace);
            let debug = dir.join("target/debug");
            let source = match scope {
                Scope::Incremental => debug.join("incremental"),
                Scope::Debug => debug.clone(),
            };
            if directory(&source) && plain(&dir.join("Cargo.toml")).is_some_and(|m| m.is_file())
                && [".cargo-lock", ".cargo-build-lock", ".cargo-artifact-lock"].iter()
                    .all(|file| plain(&debug.join(file)).is_some_and(|m| m.is_file()))
                && let Ok(batch) = self.retire(&source)
            {
                batches.push(batch);
                if matches!(scope, Scope::Debug) {
                    break;
                }
            }
        }
        batches
    }
}

pub enum Scope {
    Incremental,
    Debug,
}

pub struct Retired(PathBuf);

impl Retired {
    fn owned(&self) -> bool {
        directory(&self.0) && plain(&self.0.join("owned")).is_some_and(|m| m.is_file())
    }

    pub fn remove(self) -> io::Result<()> {
        if !self.owned() {
            return Ok(());
        }
        let data = self.0.join("data");
        if directory(&data) {
            fs::remove_dir_all(data)?;
        } else {
            match fs::symlink_metadata(data) {
                Err(e) if e.kind() == ErrorKind::NotFound => {}
                Err(e) => return Err(e),
                Ok(_) => return Err(io::Error::other("unsafe retired build")),
            }
        }
        fs::remove_file(self.0.join("owned"))?;
        fs::remove_dir(self.0)
    }
}
