//! On-demand `WC_COVERAGE` input observer for native `wowsim-core` filesystem reads,
//! directory walks, non-substituted Lua loads, and non-deterministic clock calls.
//! Inactive (one `OnceLock` check) when `WC_COVERAGE` is unset.
use std::{
    collections::HashSet,
    env,
    fs::{self, File},
    io::Write,
    path::{Path, PathBuf},
    process,
    sync::{Mutex, OnceLock},
};

struct State {
    dir: PathBuf,
    reads: File,
    reads_seen: HashSet<(char, PathBuf)>,
    opaque_seen: HashSet<PathBuf>,
    nondet_seen: HashSet<String>,
}

static STATE: OnceLock<Option<Mutex<State>>> = OnceLock::new();

fn state() -> Option<&'static Mutex<State>> {
    STATE
        .get_or_init(|| {
            let dir = PathBuf::from(env::var_os("WC_COVERAGE")?);
            let reads = File::options()
                .create(true)
                .append(true)
                .open(dir.join(format!("{}.reads", process::id())))
                .ok()?;
            Some(Mutex::new(State {
                dir,
                reads,
                reads_seen: HashSet::new(),
                opaque_seen: HashSet::new(),
                nondet_seen: HashSet::new(),
            }))
        })
        .as_ref()
}

fn abs_path(path: &Path) -> PathBuf {
    fs::canonicalize(path)
        .or_else(|_| std::path::absolute(path))
        .unwrap_or_else(|_| path.to_path_buf())
}

fn log_path(kind: char, path: &Path) {
    if path.as_os_str().is_empty() {
        return;
    }
    let Some(lock) = state() else { return };
    let abs = abs_path(path);
    let Ok(mut s) = lock.lock() else { return };
    if s.reads_seen.insert((kind, abs.clone())) {
        let _ = writeln!(s.reads, "{kind}\t{}", abs.display());
    }
}

pub fn init() {
    let _ = state();
}

pub fn file(path: &Path) {
    log_path('F', path);
}

pub fn dir(path: &Path) {
    log_path('D', path);
}

pub fn opaque(path: &Path) {
    if path.as_os_str().is_empty() {
        return;
    }
    let Some(lock) = state() else { return };
    let abs = abs_path(path);
    let Ok(mut s) = lock.lock() else { return };
    if s.opaque_seen.insert(abs.clone()) {
        if let Ok(mut f) = File::options()
            .create(true)
            .append(true)
            .open(s.dir.join(format!("{}.opaque", process::id())))
        {
            let _ = writeln!(f, "{}", abs.display());
        }
    }
}

pub fn nondet(reason: &str) {
    let Some(lock) = state() else { return };
    let Ok(mut s) = lock.lock() else { return };
    if s.nondet_seen.insert(reason.to_owned()) {
        if let Ok(mut f) = File::options()
            .create(true)
            .append(true)
            .open(s.dir.join(format!("{}.nondet", process::id())))
        {
            let _ = writeln!(f, "{reason}");
        }
    }
}
