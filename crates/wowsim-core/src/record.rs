//! On-demand observers for native `wowsim-core` filesystem reads:
//! - `WC_COVERAGE`: logs reads, directory walks, non-substituted Lua loads, and nondet calls.
//! - `WC_ADDON_DEPS`: records every checkout `addon/` file read through `read_addon`.
//! Both are inactive (one `OnceLock` check) when their env var is unset.
use std::{
    collections::HashSet,
    env,
    fs::{self, File},
    io::{self, Write},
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

struct AddonDeps {
    roots: Vec<PathBuf>,
    file: File,
    raw_seen: HashSet<PathBuf>,
    rel_seen: HashSet<String>,
}

static STATE: OnceLock<Option<Mutex<State>>> = OnceLock::new();
static ADDON_DEPS: OnceLock<Option<Mutex<AddonDeps>>> = OnceLock::new();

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

fn addon_deps_state() -> Option<&'static Mutex<AddonDeps>> {
    ADDON_DEPS
        .get_or_init(|| {
            let out_path = PathBuf::from(env::var_os("WC_ADDON_DEPS")?);
            let mut roots = Vec::new();
            if let Some(explicit) = env::var_os("WC_ADDON_DEPS_ROOT") {
                let p = PathBuf::from(explicit);
                let canon = fs::canonicalize(&p)
                    .unwrap_or_else(|e| panic!("WC_ADDON_DEPS_ROOT {}: {e}", p.display()));
                roots.push(canon);
            } else if let Ok(cwd) = env::current_dir()
                && let Ok(c) = fs::canonicalize(cwd.join("addon"))
            {
                roots.push(c);
            }
            if let Ok(c) = fs::canonicalize(PathBuf::from(concat!(
                env!("CARGO_MANIFEST_DIR"),
                "/../../addon"
            ))) && !roots.contains(&c)
            {
                roots.push(c);
            }
            assert!(
                !roots.is_empty(),
                "WC_ADDON_DEPS set but no addon root directory exists"
            );
            let file = File::options()
                .create(true)
                .append(true)
                .open(&out_path)
                .unwrap_or_else(|e| panic!("open WC_ADDON_DEPS {}: {e}", out_path.display()));
            Some(Mutex::new(AddonDeps {
                roots,
                file,
                raw_seen: HashSet::new(),
                rel_seen: HashSet::new(),
            }))
        })
        .as_ref()
}

fn record_addon_into(lock: &Mutex<AddonDeps>, path: &Path) {
    let roots = {
        let Ok(mut s) = lock.lock() else { return };
        if !s.raw_seen.insert(path.to_path_buf()) {
            return;
        }
        s.roots.clone()
    };
    let Ok(canon) = fs::canonicalize(path) else {
        return;
    };
    let Some(rel) = roots.iter().find_map(|root| canon.strip_prefix(root).ok()) else {
        return;
    };
    let rel = format!("addon/{}", rel.to_string_lossy().replace('\\', "/"));
    let Ok(mut s) = lock.lock() else { return };
    if s.rel_seen.insert(rel.clone()) {
        writeln!(s.file, "{rel}").unwrap_or_else(|e| panic!("write WC_ADDON_DEPS: {e}"));
    }
}

/// The single reader for addon sources executed by WoWSim: logs coverage reads (`WC_COVERAGE`)
/// and records checkout `addon/` paths (`WC_ADDON_DEPS`) before returning the file's bytes.
pub fn read_addon(path: &Path) -> io::Result<Vec<u8>> {
    file(path);
    if let Some(lock) = addon_deps_state() {
        record_addon_into(lock, path);
    }
    fs::read(path)
}

/// Read an addon UTF-8 source file through `read_addon`.
pub fn read_addon_string(path: &Path) -> io::Result<String> {
    let bytes = read_addon(path)?;
    String::from_utf8(bytes).map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn addon_deps_records_only_checkout_addon_paths_once() {
        let base = env::temp_dir().join(format!("wowsim-addon-deps-{}", process::id()));
        let _ = fs::remove_dir_all(&base);
        let addon_dir = base.join("addon/SimpleController_Spin");
        let other_dir = base.join("docs");
        fs::create_dir_all(&addon_dir).unwrap();
        fs::create_dir_all(&other_dir).unwrap();
        let spin = addon_dir.join("Spin.lua");
        let doc = other_dir.join("notes.md");
        fs::write(&spin, "-- spin\n").unwrap();
        fs::write(&doc, "# notes\n").unwrap();
        let log = base.join("deps.txt");
        let state = Mutex::new(AddonDeps {
            roots: vec![fs::canonicalize(base.join("addon")).unwrap()],
            file: File::options().create(true).append(true).open(&log).unwrap(),
            raw_seen: HashSet::new(),
            rel_seen: HashSet::new(),
        });

        record_addon_into(&state, &spin);
        record_addon_into(&state, &spin);
        record_addon_into(&state, &base.join("addon/SimpleController_Spin/../SimpleController_Spin/Spin.lua"));
        record_addon_into(&state, &doc);
        record_addon_into(&state, &addon_dir.join("Missing.lua"));
        drop(state);

        assert_eq!(
            fs::read_to_string(&log).unwrap(),
            "addon/SimpleController_Spin/Spin.lua\n"
        );
        let _ = fs::remove_dir_all(&base);
    }
}
