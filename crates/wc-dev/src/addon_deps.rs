//! Content-keyed loaded-addon manifests for WoWSim test targets (like compiler `.d` files)
//! and shared source-collection / blake3 hashing reused by `verify`.
use crate::{contain, graph::Set, rust, source};
use anyhow::Result;
use rayon::prelude::*;
use std::{
    collections::HashMap,
    fs,
    path::{Path, PathBuf},
    process,
    sync::{
        Mutex,
        atomic::{AtomicUsize, Ordering},
    },
};

pub const LOCAL_CACHE: &str = "target/verify";
pub const ENV_PATH: &str = "WC_ADDON_DEPS";
pub const ENV_ROOT: &str = "WC_ADDON_DEPS_ROOT";
const DEPS_VERSION: &str = "addon-deps-v1";
const WOWSIM_MANIFEST: &str = "crates/wowsim-core/Cargo.toml";

pub fn cache_dir() -> PathBuf {
    contain::shared_cache_dir("wc-verify-cache").unwrap_or_else(|| PathBuf::from(LOCAL_CACHE))
}

pub struct Scratch(pub PathBuf);
impl Scratch {
    pub fn new(dir: &Path) -> Result<Self> {
        static NEXT: AtomicUsize = AtomicUsize::new(0);
        fs::create_dir_all(dir)?;
        loop {
            let path = dir.join(format!(
                "run-{}-{}",
                process::id(),
                NEXT.fetch_add(1, Ordering::Relaxed)
            ));
            match fs::create_dir(&path) {
                Ok(()) => return Ok(Self(path)),
                Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
                Err(e) => return Err(e.into()),
            }
        }
    }
    pub fn publish(&self, path: &Path, bytes: &[u8]) -> Result<()> {
        let tmp = self.0.join(path.file_name().unwrap());
        fs::write(&tmp, bytes)?;
        // Content-addressed entries may already exist from another worktree.
        match fs::rename(&tmp, path) {
            Ok(()) => Ok(()),
            Err(_) if path.is_file() => {
                let _ = fs::remove_file(&tmp);
                Ok(())
            }
            Err(e) => Err(e.into()),
        }
    }
}
impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

/// In-memory blake3 cache for files hashed during one command run, so overlapping suites never
/// re-read the same file from disk.
#[derive(Default)]
pub struct FileHasher {
    files: Mutex<HashMap<PathBuf, Option<[u8; 32]>>>,
    dirs: Mutex<HashMap<(PathBuf, String), Vec<PathBuf>>>,
}

impl FileHasher {
    pub fn list(&self, dir: impl AsRef<Path>, ext: &str) -> Result<Vec<PathBuf>> {
        let key = (dir.as_ref().to_path_buf(), ext.to_owned());
        if let Some(cached) = self.dirs.lock().unwrap().get(&key) {
            return Ok(cached.clone());
        }
        let found = source::files(&key.0, &key.1)?;
        self.dirs.lock().unwrap().insert(key, found.clone());
        Ok(found)
    }

    pub fn hash_many(&self, paths: &[PathBuf]) -> Option<Vec<(PathBuf, [u8; 32])>> {
        let missing: Vec<PathBuf> = {
            let guard = self.files.lock().unwrap();
            paths
                .iter()
                .filter(|p| !guard.contains_key(*p))
                .cloned()
                .collect()
        };
        if !missing.is_empty() {
            let computed: Vec<(PathBuf, Option<[u8; 32]>)> = missing
                .into_par_iter()
                .map(|p| {
                    let h = fs::read(&p).ok().map(|b| *blake3::hash(&b).as_bytes());
                    (p, h)
                })
                .collect();
            let mut guard = self.files.lock().unwrap();
            for (p, h) in computed {
                guard.entry(p).or_insert(h);
            }
        }
        let guard = self.files.lock().unwrap();
        let mut out = Vec::with_capacity(paths.len());
        for p in paths {
            let h = (*guard.get(p)?)?;
            out.push((p.clone(), h));
        }
        Some(out)
    }

    pub fn hash_opt(&self, path: &Path) -> Option<Option<[u8; 32]>> {
        match path.try_exists() {
            Ok(false) => Some(None),
            Ok(true) => {
                let one = self.hash_many(&[path.to_path_buf()])?;
                Some(Some(one[0].1))
            }
            Err(_) => None,
        }
    }
}

pub fn collect_crate_dir(
    base: &Path,
    is_root: bool,
    hasher: &FileHasher,
    out: &mut Vec<PathBuf>,
) -> Option<()> {
    if is_root {
        // The repo root also holds non-crate trees (addon/, docs/, tools/, crates/);
        // collect only its own source/test trees, manifests, and build.rs inputs.
        for sub in ["src", "tests", "examples"] {
            let dir = base.join(sub);
            if dir.is_dir() {
                out.extend(hasher.list(&dir, "").ok()?);
            }
        }
        for top in ["Cargo.toml", "Cargo.lock", "build.rs", "addon/Harvest/Model.lua"] {
            let f = base.join(top);
            if f.is_file() {
                out.push(f);
            }
        }
        return Some(());
    }
    // Every non-target file inside a crate directory (Rust, C/C++ native sources in src/, cpp/,
    // recast/, fixtures, manifests, build.rs) is an input to that crate.
    for entry in fs::read_dir(base).ok()? {
        let entry = entry.ok()?;
        let name = entry.file_name();
        let name = name.to_string_lossy();
        if name.starts_with('.') || name == "target" {
            continue;
        }
        let path = entry.path();
        let kind = entry.file_type().ok()?;
        if kind.is_dir() {
            out.extend(hasher.list(&path, "").ok()?);
        } else if kind.is_file() {
            out.push(path);
        }
    }
    Some(())
}

pub fn collect_crate_sources(
    manifest: &Path,
    include_dev: bool,
    hasher: &FileHasher,
) -> Option<Vec<PathBuf>> {
    let roots = rust::crate_roots_with_dev(manifest, include_dev).ok()?;
    let included = rust::crate_included_files(&roots).ok()?;
    let mut files = Vec::new();
    for root in &roots {
        let base = if root.is_empty() {
            PathBuf::new()
        } else {
            PathBuf::from(root)
        };
        collect_crate_dir(&base, root.is_empty(), hasher, &mut files)?;
    }
    for inc in included {
        let p = PathBuf::from(inc);
        if p.is_file() {
            files.push(p);
        }
    }
    Some(files)
}

pub fn collect_dir_files(
    dir: &Path,
    exts: &[&str],
    hasher: &FileHasher,
    out: &mut Vec<PathBuf>,
) -> Option<()> {
    if !dir.is_dir() {
        return Some(());
    }
    if exts.is_empty() {
        out.extend(hasher.list(dir, "").ok()?);
    } else {
        for ext in exts {
            out.extend(hasher.list(dir, ext).ok()?);
        }
    }
    Some(())
}

#[derive(serde::Serialize, serde::Deserialize)]
struct Manifest {
    key: [u8; 32],
    files: Set,
}

/// All inputs that determine which addon files a WoWSim test target loads:
/// the crate's own sources (test code + host) and all addon `.toc` manifests, never addon bodies.
pub fn wowsim_input_files(hasher: &FileHasher) -> Option<Vec<PathBuf>> {
    wowsim_input_files_in(Path::new(""), hasher)
}

pub fn wowsim_input_files_in(root: &Path, hasher: &FileHasher) -> Option<Vec<PathBuf>> {
    let manifest = root.join(WOWSIM_MANIFEST);
    let mut files = collect_crate_sources(&manifest, true, hasher)?;
    collect_dir_files(&root.join("addon"), &["toc"], hasher, &mut files)?;
    files.sort();
    files.dedup();
    Some(files)
}

pub fn wowsim_base_digest(hasher: &FileHasher) -> Option<[u8; 32]> {
    let files = wowsim_input_files(hasher)?;
    let hashed = hasher.hash_many(&files)?;
    let mut h = blake3::Hasher::new();
    h.update(DEPS_VERSION.as_bytes());
    h.update(&[0]);
    for (p, digest) in hashed {
        h.update(source::slash(&p).as_bytes());
        h.update(&[0]);
        h.update(&digest);
    }
    Some(h.finalize().into())
}

pub fn suite_key(base_digest: &[u8; 32], suite: &str) -> [u8; 32] {
    let mut h = blake3::Hasher::new();
    h.update(DEPS_VERSION.as_bytes());
    h.update(&[0]);
    h.update(base_digest);
    h.update(&[0]);
    h.update(suite.as_bytes());
    h.finalize().into()
}

pub fn keys(suites: &[&'static str], hasher: &FileHasher) -> HashMap<&'static str, [u8; 32]> {
    let Some(base) = wowsim_base_digest(hasher) else {
        return HashMap::new();
    };
    suites
        .iter()
        .copied()
        .map(|suite| (suite, suite_key(&base, suite)))
        .collect()
}

pub fn path(dir: &Path, key: &[u8; 32]) -> PathBuf {
    dir.join(format!("deps-{}.json", blake3::Hash::from(*key).to_hex()))
}

pub fn load(dir: &Path, key: &[u8; 32]) -> Option<Set> {
    let bytes = fs::read(path(dir, key)).ok()?;
    let manifest: Manifest = serde_json::from_slice(&bytes).ok()?;
    (manifest.key == *key).then_some(manifest.files)
}

pub fn save(dir: &Path, key: [u8; 32], files: Set) -> Result<()> {
    let scratch = Scratch::new(dir)?;
    let bytes = serde_json::to_vec(&Manifest { key, files })?;
    scratch.publish(&path(dir, &key), &bytes)
}

pub fn read_log(log: &Path) -> Set {
    fs::read_to_string(log)
        .unwrap_or_default()
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .map(String::from)
        .collect()
}
