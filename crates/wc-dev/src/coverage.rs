//! On demand only. Never run by tests, verify (including changed), CI or release.
//! One private directory per test file, inherited by all its Python and native children.
pub(crate) mod bytecode;
pub(crate) mod diff;
mod observe;
mod probes;
mod report;
pub(crate) mod store;

use crate::{contain, graph, python, source, suites};
use anyhow::{Result, ensure};
use rayon::prelude::*;
use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    env, fs,
    num::NonZeroUsize,
    os::windows::fs::OpenOptionsExt,
    path::{Path, PathBuf},
    process::Command,
    sync::{
        Mutex,
        atomic::{AtomicBool, AtomicUsize, Ordering},
    },
    time::Instant,
};

#[derive(clap::Subcommand)]
pub enum Action {
    /// Record both reports and refresh the derived impact coverage cache.
    Run {
        /// Concurrent workers (WC_TEST_WORKERS, default 3).
        #[arg(long)]
        jobs: Option<NonZeroUsize>,
        tests: Vec<String>,
    },
    /// Record missing or stale per-suite coverage into target/wc-dev for `wc-dev impact`.
    Record {
        /// Concurrent workers (WC_TEST_WORKERS, default 3).
        #[arg(long)]
        jobs: Option<NonZeroUsize>,
        /// Re-record even when the cached entry is already fresh.
        #[arg(long)]
        strict: bool,
        tests: Vec<String>,
    },
    /// Rebuild both views from the last recording without running tests.
    Report,
}

fn worker_count(jobs: Option<NonZeroUsize>) -> Result<usize> {
    Ok(match jobs {
        Some(n) => n.get(),
        None => env::var("WC_TEST_WORKERS")
            .unwrap_or_else(|_| "3".into())
            .parse::<NonZeroUsize>()?
            .get(),
    })
}

fn player_addons() -> Result<PathBuf> {
    let base = if Path::new("player").is_dir() {
        PathBuf::from("player")
    } else {
        source::checkout()?.join("player")
    };
    Ok(base.join("addons"))
}

fn lua_set(tools: &python::Tools) -> graph::Set {
    let mut lua = tools.lua.clone();
    lua.insert("wowsim/native".into());
    lua
}

fn is_lua_suite(id: &str, tools: &python::Tools, lua_mods: &graph::Set) -> bool {
    id == "load_all.py" || !graph::closure(&tools.graph, id.trim_end_matches(".py")).is_disjoint(lua_mods)
}

fn is_available(id: &str, player: &Path) -> bool {
    !suites::PRIVATE
        .iter()
        .any(|&(test, file)| id == test && !player.join("WowCompanion_Preferences").join(file).is_file())
}

fn select_tests(requested: Vec<String>, player: &Path, tools: &python::Tools, include_all_suites: bool) -> Result<Vec<String>> {
    let mut files = suites::discover(Path::new("."))?;
    if !include_all_suites {
        files.push("load_all.py".into());
    }
    if !requested.is_empty() {
        let mut selected = Vec::new();
        for name in requested {
            let id = name.replace('\\', "/");
            let id = id.strip_prefix("tools/").unwrap_or(&id).to_owned();
            ensure!(
                files.contains(&id) && !selected.contains(&id),
                "unknown or repeated test: {id}"
            );
            selected.push(id);
        }
        return Ok(selected);
    }
    let lua_mods = lua_set(tools);
    files.retain(|id| {
        is_available(id, player) && (include_all_suites || is_lua_suite(id, tools, &lua_mods))
    });
    Ok(files)
}

const OBSERVER_FILES: &[&str] = &[
    "tools/cover.lua",
    "tools/cover_lua.py",
    "tools/inputs.py",
    "crates/wc-dev/examples/line_hook.rs",
    "crates/wc-dev/examples/work_clock.rs",
];

fn is_wowsim_core_input(rel: &str) -> bool {
    if matches!(
        rel,
        "crates/wowsim-core/Cargo.toml"
            | "crates/wowsim-core/Cargo.lock"
            | "crates/wowsim-core/build.rs"
    ) {
        return true;
    }
    rel.starts_with("crates/wowsim-core/src/")
        && (rel.ends_with(".rs") || rel.ends_with(".lua") || rel.ends_with(".h"))
}

fn wowsim_core_disk_files() -> Result<Vec<String>> {
    let mut files = Vec::new();
    for ext in ["rs", "lua", "h"] {
        for path in source::files("crates/wowsim-core/src", ext)? {
            files.push(source::slash(&path));
        }
    }
    for extra in [
        "crates/wowsim-core/Cargo.toml",
        "crates/wowsim-core/Cargo.lock",
        "crates/wowsim-core/build.rs",
    ] {
        if Path::new(extra).is_file() {
            files.push(extra.into());
        }
    }
    files.sort_unstable();
    files.dedup();
    Ok(files)
}

fn addon_toc_disk_files() -> Result<Vec<String>> {
    let mut files: Vec<String> = source::files("addon", "toc")?
        .into_iter()
        .map(|p| source::slash(&p))
        .collect();
    files.sort_unstable();
    files.dedup();
    Ok(files)
}

fn aggregate_from_pairs(mut pairs: Vec<(String, store::Digest)>) -> store::Digest {
    pairs.sort_unstable_by(|a, b| a.0.cmp(&b.0));
    let mut hasher = blake3::Hasher::new();
    for (rel, digest) in pairs {
        hasher.update(rel.as_bytes());
        hasher.update(b"\0");
        hasher.update(&digest);
    }
    *hasher.finalize().as_bytes()
}

pub(crate) fn path_eq(a: &str, b: &str) -> bool {
    if cfg!(windows) {
        a.eq_ignore_ascii_case(b)
    } else {
        a == b
    }
}

pub(crate) fn path_under_dir(file: &str, dir: &str) -> bool {
    if dir.is_empty() {
        return !file.is_empty();
    }
    file.len() > dir.len() && file.as_bytes()[dir.len()] == b'/' && path_eq(&file[..dir.len()], dir)
}

/// Exact view of the base tree (base version for every path in `changed_files`, disk for
/// unchanged files) so recordings are accepted ONLY when every input matches the base tree.
struct BaseTree<'a> {
    base_rev: Option<&'a str>,
    changed: &'a graph::Set,
    base_raw: HashMap<String, Option<Vec<u8>>>,
}

impl<'a> BaseTree<'a> {
    fn load(base_rev: Option<&'a str>, changed: &'a graph::Set) -> Self {
        let base_raw = changed
            .par_iter()
            .map(|path| {
                // Use `--filters` so base bytes apply the repo's exact checkout filters
                // (e.g. `core.autocrlf`, `.gitattributes`), matching raw on-disk hashes
                // captured at recording time for both text and binary files.
                let bytes = base_rev.and_then(|rev| {
                    source::git_bytes(&["--no-optional-locks", "cat-file", "--filters", &format!("{rev}:{path}")]).ok()
                });
                (path.clone(), bytes)
            })
            .collect();
        Self {
            base_rev,
            changed,
            base_raw,
        }
    }

    fn changed_raw(&self, rel: &str) -> Option<&Option<Vec<u8>>> {
        if let Some(entry) = self.base_raw.get(rel) {
            return Some(entry);
        }
        if cfg!(windows) {
            self.base_raw
                .iter()
                .find(|(k, _)| path_eq(k, rel))
                .map(|(_, v)| v)
        } else {
            None
        }
    }

    fn raw_hash(&self, rel: &str) -> Option<store::Digest> {
        if let Some(entry) = self.changed_raw(rel) {
            entry.as_ref().map(|bytes| *blake3::hash(bytes).as_bytes())
        } else {
            store::hash_raw_file(Path::new(rel)).ok()
        }
    }

    fn observe_path(&self, rel: &str) -> Option<store::ObservedPath> {
        if rel.is_empty() {
            return Some(store::ObservedPath::Dir);
        }
        if let Some(entry) = self.changed_raw(rel) {
            return Some(match entry {
                Some(bytes) => store::ObservedPath::File(*blake3::hash(bytes).as_bytes()),
                None if self.tree_dir_exists(rel) => store::ObservedPath::Dir,
                None => store::ObservedPath::Absent,
            });
        }
        if self.changed.iter().any(|f| path_under_dir(f, rel)) {
            return Some(if self.tree_dir_exists(rel) {
                store::ObservedPath::Dir
            } else {
                store::ObservedPath::Absent
            });
        }
        store::observe_path(Path::new(rel)).ok()
    }

    fn lua_hash(&self, rel: &str) -> Option<store::Digest> {
        if let Some(entry) = self.changed_raw(rel) {
            entry.as_ref().map(|bytes| {
                let text = String::from_utf8(bytes.clone())
                    .unwrap_or_else(|e| String::from_utf8_lossy(e.as_bytes()).into_owned());
                bytecode::source_hash(&source::normalize(text))
            })
        } else {
            source::read(rel).ok().map(|text| bytecode::source_hash(&text))
        }
    }

    fn tree_dir_exists(&self, rel_dir: &str) -> bool {
        let Some(rev) = self.base_rev else {
            return false;
        };
        source::git(&["--no-optional-locks", "ls-tree", "-d", "--name-only", rev, "--", rel_dir])
            .is_ok_and(|out| !out.trim().is_empty())
    }

    fn dir_hash(&self, rel_dir: &str) -> Option<store::Digest> {
        let prefix = if rel_dir.is_empty() {
            String::new()
        } else {
            format!("{rel_dir}/")
        };
        let relevant: Vec<&String> = self
            .changed
            .iter()
            .filter(|f| path_under_dir(f, rel_dir))
            .collect();
        let disk_path = if rel_dir.is_empty() {
            Path::new(".")
        } else {
            Path::new(rel_dir)
        };
        if relevant.is_empty() {
            return store::hash_dir(disk_path).ok();
        }
        let mut entries: BTreeMap<String, bool> = store::read_dir_entries(disk_path)
            .ok()
            .flatten()
            .unwrap_or_default()
            .into_iter()
            .collect();
        let mut checked_subdirs = HashSet::<String>::new();
        for f in relevant {
            let rest = &f[prefix.len()..];
            if let Some((sub, _)) = rest.split_once('/') {
                if checked_subdirs.insert(sub.to_owned()) {
                    let sub_rel = format!("{prefix}{sub}");
                    if self.tree_dir_exists(&sub_rel) {
                        entries.insert(sub.to_owned(), true);
                    } else {
                        entries.retain(|k, is_dir| !(*is_dir && path_eq(k, sub)));
                    }
                }
            } else if self.base_raw.get(f.as_str()).is_some_and(Option::is_some) {
                entries.insert(rest.to_owned(), false);
            } else {
                entries.retain(|k, _| !path_eq(k, rest));
            }
        }
        if entries.is_empty()
            && !rel_dir.is_empty()
            && ((self.base_rev.is_some() && !self.tree_dir_exists(rel_dir))
                || (self.base_rev.is_none() && !disk_path.is_dir()))
        {
            return Some(store::missing_dir_digest());
        }
        let pairs: Vec<(String, bool)> = entries.into_iter().collect();
        Some(store::hash_dir_entries(&pairs))
    }

    fn base_file_set(&self, disk_files: Vec<String>, pred: impl Fn(&str) -> bool) -> Vec<String> {
        let mut set: BTreeSet<String> = disk_files.into_iter().collect();
        for f in self.changed {
            if !pred(f) {
                continue;
            }
            if self.base_raw.get(f).is_some_and(Option::is_some) {
                set.insert(f.clone());
            } else {
                set.remove(f);
            }
        }
        set.into_iter().collect()
    }
}

struct SharedInputs {
    py_hashes: HashMap<String, store::Digest>,
    observer: Vec<(String, store::Digest)>,
    wowsim_core: Option<store::Digest>,
    addon_tocs: Option<store::Digest>,
    lua_mods: graph::Set,
}

impl SharedInputs {
    fn compute(tools: &python::Tools) -> Result<Self> {
        let py_files = source::files("tools", "py")?;
        let py_hashes: HashMap<String, store::Digest> = py_files
            .par_iter()
            .map(|p| Ok((source::slash(p), store::hash_raw_file(p)?)))
            .collect::<Result<_>>()?;
        let observer = OBSERVER_FILES
            .iter()
            .map(|&p| Ok((p.to_owned(), store::hash_raw_file(Path::new(p))?)))
            .collect::<Result<Vec<_>>>()?;
        let sim_pairs: Vec<_> = wowsim_core_disk_files()?
            .par_iter()
            .map(|p| Ok((p.clone(), store::hash_raw_file(Path::new(p))?)))
            .collect::<Result<_>>()?;
        let toc_pairs: Vec<_> = addon_toc_disk_files()?
            .par_iter()
            .map(|p| Ok((p.clone(), store::hash_raw_file(Path::new(p))?)))
            .collect::<Result<_>>()?;
        Ok(Self {
            py_hashes,
            observer,
            wowsim_core: Some(aggregate_from_pairs(sim_pairs)),
            addon_tocs: Some(aggregate_from_pairs(toc_pairs)),
            lua_mods: lua_set(tools),
        })
    }

    fn compute_at_base(tools: &python::Tools, base: &BaseTree<'_>) -> Result<Self> {
        let disk_py: Vec<String> = source::files("tools", "py")?
            .into_iter()
            .map(|p| source::slash(&p))
            .collect();
        let py_files = base.base_file_set(disk_py, |f| f.starts_with("tools/") && f.ends_with(".py"));
        let py_hashes: HashMap<String, store::Digest> = py_files
            .par_iter()
            .filter_map(|rel| Some((rel.clone(), base.raw_hash(rel)?)))
            .collect();
        let observer: Vec<(String, store::Digest)> = OBSERVER_FILES
            .iter()
            .filter_map(|&p| Some((p.to_owned(), base.raw_hash(p)?)))
            .collect();
        let sim_files = base.base_file_set(wowsim_core_disk_files()?, is_wowsim_core_input);
        let sim_pairs: Option<Vec<_>> = sim_files
            .par_iter()
            .map(|p| Some((p.clone(), base.raw_hash(p)?)))
            .collect();
        let toc_files = base.base_file_set(addon_toc_disk_files()?, |f| {
            f.starts_with("addon/") && f.ends_with(".toc")
        });
        let toc_pairs: Option<Vec<_>> = toc_files
            .par_iter()
            .map(|p| Some((p.clone(), base.raw_hash(p)?)))
            .collect();
        Ok(Self {
            py_hashes,
            observer,
            wowsim_core: sim_pairs.map(aggregate_from_pairs),
            addon_tocs: toc_pairs.map(aggregate_from_pairs),
            lua_mods: lua_set(tools),
        })
    }

    fn for_suite(&self, id: &str, tools: &python::Tools) -> Option<BTreeMap<String, store::Digest>> {
        let mut out = BTreeMap::new();
        let cl = graph::closure(&tools.graph, id.trim_end_matches(".py"));
        for m in &cl {
            let rel = format!("tools/{m}.py");
            let &h = self.py_hashes.get(&rel)?;
            out.insert(rel, h);
        }
        let lua_driving = !cl.is_disjoint(&self.lua_mods);
        if lua_driving {
            if self.observer.len() != OBSERVER_FILES.len() {
                return None;
            }
            for (k, h) in &self.observer {
                out.insert(k.clone(), *h);
            }
        } else {
            let inputs_py = self.observer.iter().find(|(k, _)| k == "tools/inputs.py")?;
            out.insert(inputs_py.0.clone(), inputs_py.1);
            let cover_py = self.observer.iter().find(|(k, _)| k == "tools/cover_lua.py")?;
            out.insert(cover_py.0.clone(), cover_py.1);
        }
        if cl.contains("wowsim/native") || cl.contains("wowsim/boot") || cl.contains("wowsim/client") {
            out.insert("<wowsim-core>".into(), self.wowsim_core?);
            out.insert("<addon-tocs>".into(), self.addon_tocs?);
        }
        Some(out)
    }
}

#[derive(Default)]
pub(crate) struct ValidatedRecordings {
    pub valid: BTreeMap<String, store::SuiteCoverage>,
    /// Suite ID (`test_foo.py`) -> exact reason why its recording was not usable.
    pub rejected: BTreeMap<String, String>,
}

/// Load all suite recordings and verify that every executed file, read file,
/// walked directory, out-of-repo input, and static input hash equals the base tree.
/// Every suite that is missing, static-only, version-mismatched, corrupt, or stale
/// is reported in `rejected` with its exact reason so `impact` over-selects it and reports why.
pub(crate) fn valid_recordings(
    tools: &python::Tools,
    suite_ids: &[String],
    base_rev: Option<&str>,
    changed_files: &graph::Set,
) -> ValidatedRecordings {
    let statuses = store::load_all(suite_ids);
    let mut loaded = BTreeMap::new();
    let mut rejected = BTreeMap::new();
    for (id, status) in statuses {
        match status {
            store::LoadStatus::Loaded(store::StoredSuite::Recorded(rec)) => {
                loaded.insert(id, rec);
            }
            store::LoadStatus::Loaded(store::StoredSuite::StaticOnly { reasons, .. }) => {
                rejected.insert(id, format!("static_only: {}", reasons.join(", ")));
            }
            store::LoadStatus::Missing => {
                rejected.insert(id, "missing".into());
            }
            store::LoadStatus::VersionMismatch => {
                rejected.insert(id, "version_mismatch".into());
            }
            store::LoadStatus::Corrupt => {
                rejected.insert(id, "corrupt".into());
            }
        }
    }
    if loaded.is_empty() {
        return ValidatedRecordings {
            valid: BTreeMap::new(),
            rejected,
        };
    }
    let base = BaseTree::load(base_rev, changed_files);
    let Ok(shared) = SharedInputs::compute_at_base(tools, &base) else {
        for id in loaded.into_keys() {
            rejected.insert(id, "base_inputs_unavailable".into());
        }
        return ValidatedRecordings {
            valid: BTreeMap::new(),
            rejected,
        };
    };
    let mut out = validate_loaded(loaded, tools, &shared, &base);
    out.rejected.extend(rejected);
    out
}

fn diff_input_maps(
    recorded: &BTreeMap<String, store::Digest>,
    expected: &BTreeMap<String, store::Digest>,
) -> Option<String> {
    for (k, v) in expected {
        if recorded.get(k) != Some(v) {
            return Some(k.clone());
        }
    }
    for k in recorded.keys() {
        if !expected.contains_key(k) {
            return Some(k.clone());
        }
    }
    None
}

fn validate_loaded(
    loaded: BTreeMap<String, store::SuiteCoverage>,
    tools: &python::Tools,
    shared: &SharedInputs,
    base: &BaseTree<'_>,
) -> ValidatedRecordings {
    // Deduplicate paths across all loaded suites so each file/dir is hashed once.
    let mut exec_paths = BTreeSet::<String>::new();
    let mut read_file_paths = BTreeSet::<String>::new();
    let mut read_dir_paths = BTreeSet::<String>::new();
    let mut ext_file_paths = BTreeSet::<String>::new();
    let mut ext_dir_paths = BTreeSet::<String>::new();
    for rec in loaded.values() {
        exec_paths.extend(rec.executed.keys().cloned());
        read_file_paths.extend(rec.read_files.keys().cloned());
        read_dir_paths.extend(rec.read_dirs.keys().cloned());
        ext_file_paths.extend(rec.external_files.keys().cloned());
        ext_dir_paths.extend(rec.external_dirs.keys().cloned());
    }

    let exec_hashes: HashMap<String, Option<store::Digest>> = exec_paths
        .into_par_iter()
        .map(|p| {
            let h = base.lua_hash(&p);
            (p, h)
        })
        .collect();
    let read_file_states: HashMap<String, Option<store::ObservedPath>> = read_file_paths
        .into_par_iter()
        .map(|p| {
            let s = base.observe_path(&p);
            (p, s)
        })
        .collect();
    let read_dir_hashes: HashMap<String, Option<store::Digest>> = read_dir_paths
        .into_par_iter()
        .map(|d| {
            let h = base.dir_hash(&d);
            (d, h)
        })
        .collect();
    let ext_file_states: HashMap<String, Option<store::ObservedPath>> = ext_file_paths
        .into_par_iter()
        .map(|p| {
            let s = store::observe_path(Path::new(&p)).ok();
            (p, s)
        })
        .collect();
    let ext_dir_hashes: HashMap<String, Option<store::Digest>> = ext_dir_paths
        .into_par_iter()
        .map(|d| {
            let h = store::hash_dir(Path::new(&d)).ok();
            (d, h)
        })
        .collect();

    let mut valid = BTreeMap::new();
    let mut rejected = BTreeMap::new();
    for (id, rec) in loaded {
        let Some(expected_inputs) = shared.for_suite(&id, tools) else {
            rejected.insert(id, "base_inputs_unavailable".into());
            continue;
        };
        if let Some(key) = diff_input_maps(&rec.input_hashes, &expected_inputs) {
            rejected.insert(id, format!("input_changed: {key}"));
            continue;
        }
        if let Some((p, _)) = rec
            .executed
            .iter()
            .find(|(p, f)| exec_hashes.get(*p).copied().flatten() != Some(f.hash))
        {
            rejected.insert(id, format!("executed_changed: {p}"));
            continue;
        }
        if let Some((p, _)) = rec
            .read_files
            .iter()
            .find(|(p, state)| read_file_states.get(*p).copied().flatten() != Some(**state))
        {
            rejected.insert(id, format!("read_file_changed: {p}"));
            continue;
        }
        if let Some((d, _)) = rec
            .read_dirs
            .iter()
            .find(|(d, h)| read_dir_hashes.get(*d).copied().flatten() != Some(**h))
        {
            rejected.insert(id, format!("read_dir_changed: {d}"));
            continue;
        }
        if let Some((p, _)) = rec
            .external_files
            .iter()
            .find(|(p, state)| ext_file_states.get(*p).copied().flatten() != Some(**state))
        {
            rejected.insert(id, format!("external_file_changed: {p}"));
            continue;
        }
        if let Some((d, _)) = rec
            .external_dirs
            .iter()
            .find(|(d, h)| ext_dir_hashes.get(*d).copied().flatten() != Some(**h))
        {
            rejected.insert(id, format!("external_dir_changed: {d}"));
            continue;
        }
        valid.insert(id, rec);
    }
    ValidatedRecordings { valid, rejected }
}

fn parse_hits(dir: &Path, prepared: &bytecode::Prepared) -> Result<BTreeMap<String, store::ExecutedFile>> {
    let mut by_file = BTreeMap::<String, BTreeSet<(u32, u32)>>::new();
    for entry in fs::read_dir(dir)? {
        let path = entry?.path();
        if path.extension().and_then(|e| e.to_str()) != Some("hits") {
            continue;
        }
        let data = fs::read(&path)?;
        ensure!(data.len() % 4 == 0, "truncated hits in {}", path.display());
        for word in data.chunks_exact(4) {
            let id = u32::from_le_bytes(word.try_into()?) as usize;
            ensure!(
                id > 0 && id < prepared.line_map.len(),
                "unknown line ID {id} in {}",
                path.display()
            );
            let (repo_path, proto, line) = &prepared.line_map[id];
            if !repo_path.is_empty() {
                by_file.entry(repo_path.clone()).or_default().insert((*proto, *line));
            }
        }
    }
    let mut executed = BTreeMap::new();
    for (repo_path, set) in by_file {
        let hash = prepared.hashes[&repo_path];
        executed.insert(
            repo_path,
            store::ExecutedFile {
                hash,
                hits: set.into_iter().collect(),
            },
        );
    }
    Ok(executed)
}

struct LuaEnv {
    hook: PathBuf,
    work_clock: PathBuf,
    wowsim: Option<PathBuf>,
    prepared: bytecode::Prepared,
}

fn prepare_lua_env(
    root: &Path,
    player: &Path,
    python: &Path,
    with_probes: bool,
    need_wowsim: bool,
) -> Result<LuaEnv> {
    let mut build = contain::test_cargo(
        &"build --locked --release --manifest-path crates/wc-dev/Cargo.toml --example line_hook --example work_clock"
            .split_whitespace()
            .map(String::from)
            .collect::<Vec<_>>(),
        None,
    )?;
    ensure!(
        contain::run(&mut build, contain::DEFAULT_TIMEOUT)?.exit_code == Some(0),
        "line_hook / work_clock build failed"
    );
    let hook = std::path::absolute("crates/wc-dev/target/release/examples/line_hook.dll")?;
    let work_clock = std::path::absolute(suites::WORK_CLOCK.path)?;
    let wowsim = if need_wowsim {
        let mut sim_build = contain::test_cargo(
            &"build --locked --release --manifest-path crates/wowsim-core/Cargo.toml --bin wowsim"
                .split_whitespace()
                .map(String::from)
                .collect::<Vec<_>>(),
            None,
        )?;
        ensure!(
            contain::run(&mut sim_build, contain::DEFAULT_TIMEOUT)?.exit_code == Some(0),
            "wowsim build failed"
        );
        Some(std::path::absolute(suites::WOWSIM.path)?)
    } else {
        None
    };
    let mut fixtures = Command::new(python);
    fixtures
        .args([
            "-I",
            "-c",
            "import sys,os; sys.path.insert(0,os.path.abspath('tools')); import guard; guard.run()",
            "tools/cover_lua.py",
        ])
        .arg(root.join("forced.json"));
    ensure!(
        contain::run(&mut fixtures, contain::DEFAULT_TIMEOUT)?.exit_code == Some(0),
        "forced yield fixture failed"
    );
    let prepared = bytecode::prepare(root, player, with_probes)?;
    Ok(LuaEnv {
        hook,
        work_clock,
        wowsim,
        prepared,
    })
}

#[allow(clippy::too_many_arguments)]
fn run_suite(
    id: &str,
    lua_driving: bool,
    with_probes: bool,
    traces: &Path,
    root: &Path,
    python: &Path,
    lua_env: Option<&LuaEnv>,
    repo_root: &Path,
    input_hashes: BTreeMap<String, store::Digest>,
) -> Result<bool> {
    let dir = traces.join(id);
    if dir.exists() {
        fs::remove_dir_all(&dir)?;
    }
    fs::create_dir_all(&dir)?;
    let inputs_dir = dir.join("inputs");
    fs::create_dir(&inputs_dir)?;
    let log = fs::File::create(dir.join("output.txt"))?;
    let mut cmd = Command::new(python);
    if lua_driving {
        let env = lua_env.expect("prepared Lua coverage env");
        cmd.args([
            "-I",
            "-c",
            "import os,sys; sys.path.insert(0,os.path.abspath('tools')); import inputs; inputs.record(os.environ['WC_INPUTS'], start=True); import cover_lua; cover_lua.start(); import guard; guard.run()",
        ])
        .env("WC_COVERAGE", &dir)
        .env("WC_COVERAGE_ROOT", root)
        .env("WC_COVERAGE_SOURCE", repo_root)
        .env("WC_COVERAGE_HOOK", &env.hook)
        .env("WC_COVERAGE_SIZE", env.prepared.size.to_string())
        .env("WC_COVERAGE_PROBES", if with_probes { "1" } else { "0" })
        .env(suites::WORK_CLOCK.var, &env.work_clock);
        if let Some(sim) = &env.wowsim {
            cmd.env(suites::WOWSIM.var, sim);
        }
    } else {
        cmd.args([
            "-I",
            "-c",
            "import os,sys; sys.path.insert(0,os.path.abspath('tools')); import inputs; inputs.record(os.environ['WC_INPUTS'], start=True); import cover_lua; cover_lua.start_non_lua(); import guard; guard.run()",
        ])
        .env("WC_COVERAGE", &dir);
    }
    cmd.arg(Path::new("tools").join(id))
        .args(suites::seeds(id))
        .env(suites::COMPANION.var, std::path::absolute(suites::COMPANION.path)?)
        .env("WC_INPUTS", &inputs_dir)
        .env("WC_TEST_WORKERS", "1")
        .stdout(log.try_clone()?)
        .stderr(log);
    if id == "load_all.py" {
        cmd.args(["--repo", "--open"]);
    }
    let stats = contain::run(&mut cmd, contain::DEFAULT_TIMEOUT)?;
    fs::write(dir.join("stats.json"), serde_json::to_vec(&stats)?)?;
    let ok = stats.exit_code == Some(0);
    let mut status_note = String::new();
    if ok && id != "load_all.py" {
        let executed = if lua_driving {
            parse_hits(&dir, &lua_env.unwrap().prepared)?
        } else {
            BTreeMap::new()
        };
        let obs = observe::collect(
            repo_root,
            root,
            &dir,
            &inputs_dir,
            python,
            stats.processes,
            &executed,
            &input_hashes,
        )?;
        if !obs.reject_reasons.is_empty() {
            let reasons: Vec<_> = obs.reject_reasons.into_iter().collect();
            status_note = format!(" [static: {}]", reasons.join(", "));
            store::save(&store::StoredSuite::StaticOnly {
                id: id.to_owned(),
                reasons,
                input_hashes,
            })?;
        } else {
            let record = store::SuiteCoverage {
                id: id.to_owned(),
                executed,
                read_files: obs.read_files,
                read_dirs: obs.read_dirs,
                external_files: obs.external_files,
                external_dirs: obs.external_dirs,
                input_hashes,
                uses_companion_exe: obs.uses_companion_exe,
                wall_ms: stats.wall_ms,
            };
            store::save(&store::StoredSuite::Recorded(record))?;
        }
    }
    println!(
        "{} {id} {:.2}s ({} processes){status_note}",
        if ok { "ok" } else { "FAIL" },
        stats.wall_ms / 1000.,
        stats.processes
    );
    if !ok {
        let out = fs::read(dir.join("output.txt")).unwrap_or_default();
        let text = String::from_utf8_lossy(&out);
        let trimmed = text.trim_end();
        if !trimmed.is_empty() {
            println!("{trimmed}");
        }
    }
    Ok(ok)
}

pub fn execute(action: Action) -> Result<bool> {
    let root = std::path::absolute("target/coverage")?;
    fs::create_dir_all(&root)?;
    let _lock = fs::File::options()
        .create(true)
        .write(true)
        .share_mode(0)
        .open(root.join("lock"))?;
    let (record_only, strict, jobs, requested) = match action {
        Action::Report => return report::write(&root),
        Action::Run { jobs, tests } => (false, true, worker_count(jobs)?, tests),
        Action::Record { jobs, strict, tests } => (true, strict, worker_count(jobs)?, tests),
    };

    let start = Instant::now();
    let player = player_addons()?;
    let tools = python::scan()?;
    let shared = SharedInputs::compute(&tools)?;
    let tests = select_tests(requested, &player, &tools, record_only)?;
    let repo_root = fs::canonicalize(".")?;

    let mut work: Vec<(String, bool, BTreeMap<String, store::Digest>)> = Vec::new();
    let mut skipped = 0usize;
    for id in &tests {
        let inputs = shared.for_suite(id, &tools).unwrap_or_default();
        if record_only && !strict {
            if let Some(existing) = store::load_local(id) {
                if store::is_fresh(&existing, &inputs) {
                    skipped += 1;
                    continue;
                }
            }
        }
        let lua_driving = is_lua_suite(id, &tools, &shared.lua_mods);
        work.push((id.clone(), lua_driving, inputs));
    }

    if record_only && work.is_empty() {
        println!(
            "coverage: {}/{} suites fresh (0 recorded in {:.2}s)",
            skipped,
            tests.len(),
            start.elapsed().as_secs_f64()
        );
        return Ok(true);
    }

    let work_root = if record_only {
        let dir = root.join("record");
        if dir.exists() {
            fs::remove_dir_all(&dir)?;
        }
        fs::create_dir_all(&dir)?;
        dir
    } else {
        for file in ["coverage.txt", "behaviour.tsv", "lines.tsv", "functions.txt"] {
            let path = root.join(file);
            if path.exists() {
                fs::remove_file(path)?;
            }
        }
        let traces = root.join("traces");
        if traces.exists() {
            fs::remove_dir_all(&traces)?;
        }
        fs::create_dir(&traces)?;
        fs::write(root.join("tests.json"), serde_json::to_vec(&tests)?)?;
        root.clone()
    };
    let traces = work_root.join("traces");
    fs::create_dir_all(&traces)?;

    let python = which::which("python")?;
    let need_companion = work
        .iter()
        .any(|(id, _, _)| suites::COMPANION_BINARY.contains(&id.as_str()));
    if need_companion {
        let mut build = contain::test_cargo(
            &"build --locked --bin wow-companion"
                .split_whitespace()
                .map(String::from)
                .collect::<Vec<_>>(),
            None,
        )?;
        ensure!(
            contain::run(&mut build, contain::DEFAULT_TIMEOUT)?.exit_code == Some(0),
            "wow-companion build failed"
        );
    }
    let need_lua = work.iter().any(|(_, lua, _)| *lua);
    let need_wowsim = work
        .iter()
        .any(|(id, _, _)| graph::closure(&tools.graph, id.trim_end_matches(".py")).contains("wowsim/native"));
    let lua_env = if need_lua {
        Some(prepare_lua_env(&work_root, &player, &python, !record_only, need_wowsim)?)
    } else {
        None
    };

    let next = AtomicUsize::new(0);
    let passed = AtomicBool::new(true);
    let error: Mutex<Option<anyhow::Error>> = Mutex::new(None);
    let workers = jobs.min(work.len()).max(1);
    std::thread::scope(|scope| {
        for _ in 0..workers {
            scope.spawn(|| {
                while let Some((id, lua_driving, inputs)) = work.get(next.fetch_add(1, Ordering::Relaxed)) {
                    match run_suite(
                        id,
                        *lua_driving,
                        !record_only,
                        &traces,
                        &work_root,
                        &python,
                        lua_env.as_ref(),
                        &repo_root,
                        inputs.clone(),
                    ) {
                        Ok(true) => {}
                        Ok(false) => {
                            passed.store(false, Ordering::Relaxed);
                        }
                        Err(e) => {
                            passed.store(false, Ordering::Relaxed);
                            eprintln!("FAIL {id}: {e:#}");
                            let mut slot = error.lock().unwrap();
                            if slot.is_none() {
                                *slot = Some(e);
                            }
                        }
                    }
                }
            });
        }
    });
    if record_only {
        let _ = fs::remove_dir_all(&work_root);
    }
    if let Some(err) = error.into_inner().unwrap() {
        return Err(err);
    }
    println!(
        "{} recorded ({} fresh) in {:.2}s",
        work.len(),
        skipped,
        start.elapsed().as_secs_f64()
    );
    Ok(passed.load(Ordering::Relaxed))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recording_is_rejected_when_any_executed_file_differs_from_base_tree() -> Result<()> {
        let dir = env::temp_dir().join(format!("wc-dev-base-tree-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir)?;

        let window_v0 = "local w = 1\n";
        let window_v1 = "local w = 1\nWC.EngineFoo()\n";
        let engine_v0 = "WC = {}\nfunction WC.EngineFoo() return 1 end\n";

        let window_path = dir.join("Window.lua");
        let engine_path = dir.join("Engine.lua");
        // Disk is at commit C1 (Window.lua changed to v1; Engine.lua is now edited against C1).
        fs::write(&window_path, window_v1)?;
        fs::write(&engine_path, "WC = {}\nfunction WC.EngineFoo() error('boom') end\n")?;

        let win_key = window_path.to_string_lossy().into_owned();
        let eng_key = engine_path.to_string_lossy().into_owned();

        let mut tools = python::Tools::default();
        tools.graph.insert("test_boot".into(), graph::Set::new());
        let shared = SharedInputs {
            py_hashes: HashMap::from([("tools/test_boot.py".into(), [1u8; 32])]),
            observer: vec![
                ("tools/cover.lua".into(), [2u8; 32]),
                ("tools/cover_lua.py".into(), [3u8; 32]),
                ("tools/inputs.py".into(), [4u8; 32]),
                ("crates/wc-dev/examples/line_hook.rs".into(), [8u8; 32]),
                ("crates/wc-dev/examples/work_clock.rs".into(), [7u8; 32]),
            ],
            wowsim_core: Some([5u8; 32]),
            addon_tocs: Some([6u8; 32]),
            lua_mods: graph::Set::new(),
        };
        let inputs = shared.for_suite("test_boot.py", &tools).unwrap();

        // Recording captured at C0 (Window.lua = v0, Engine.lua = v0).
        let rec_c0 = store::SuiteCoverage {
            id: "test_boot.py".into(),
            executed: BTreeMap::from([
                (
                    win_key.clone(),
                    store::ExecutedFile {
                        hash: bytecode::source_hash(window_v0),
                        hits: vec![(0, 1)],
                    },
                ),
                (
                    eng_key.clone(),
                    store::ExecutedFile {
                        hash: bytecode::source_hash(engine_v0),
                        hits: vec![(0, 1), (0, 2)],
                    },
                ),
            ]),
            read_files: BTreeMap::new(),
            read_dirs: BTreeMap::new(),
            external_files: BTreeMap::new(),
            external_dirs: BTreeMap::new(),
            input_hashes: inputs,
            uses_companion_exe: false,
            wall_ms: 10.0,
        };

        // Case 1: Only Engine.lua is in `changed_files` (base = C1 where Window.lua is v1 != v0).
        // Recording MUST be rejected so test_boot falls back to static selection.
        let changed_only_engine = graph::Set::from([eng_key.clone()]);
        let base_c1 = BaseTree {
            base_rev: None,
            changed: &changed_only_engine,
            base_raw: HashMap::from([(eng_key.clone(), Some(engine_v0.as_bytes().to_vec()))]),
        };
        let loaded = BTreeMap::from([("test_boot.py".into(), rec_c0.clone())]);
        let res1 = validate_loaded(loaded, &tools, &shared, &base_c1);
        assert!(res1.valid.is_empty());
        assert_eq!(
            res1.rejected.get("test_boot.py").map(String::as_str),
            Some(format!("executed_changed: {win_key}").as_str())
        );

        // Case 2: Both Window.lua and Engine.lua are in `changed_files` (base = C0 where both are v0).
        // Recording IS valid against C0 (and Window.lua's C0->working diff selects test_boot).
        let changed_both = graph::Set::from([win_key.clone(), eng_key.clone()]);
        let base_c0 = BaseTree {
            base_rev: None,
            changed: &changed_both,
            base_raw: HashMap::from([
                (win_key, Some(window_v0.as_bytes().to_vec())),
                (eng_key, Some(engine_v0.as_bytes().to_vec())),
            ]),
        };
        let loaded2 = BTreeMap::from([("test_boot.py".into(), rec_c0)]);
        let res2 = validate_loaded(loaded2, &tools, &shared, &base_c0);
        assert!(res2.valid.contains_key("test_boot.py"));
        assert!(res2.rejected.is_empty());

        // Case 3: Absent paths validated against the base tree.
        let flag_path = dir.join("zz_flag.md");
        let flag_key = flag_path.to_string_lossy().into_owned();
        let rec_absent = store::SuiteCoverage {
            id: "test_boot.py".into(),
            executed: BTreeMap::new(),
            read_files: BTreeMap::from([(flag_key.clone(), store::ObservedPath::Absent)]),
            read_dirs: BTreeMap::new(),
            external_files: BTreeMap::new(),
            external_dirs: BTreeMap::new(),
            input_hashes: shared.for_suite("test_boot.py", &tools).unwrap(),
            uses_companion_exe: false,
            wall_ms: 5.0,
        };
        // Flag created in working tree, absent in base -> recording is valid (and impact selects it).
        fs::write(&flag_path, "created\n")?;
        let changed_flag = graph::Set::from([flag_key.clone()]);
        let base_absent = BaseTree {
            base_rev: None,
            changed: &changed_flag,
            base_raw: HashMap::from([(flag_key.clone(), None)]),
        };
        let res3 = validate_loaded(
            BTreeMap::from([("test_boot.py".into(), rec_absent.clone())]),
            &tools,
            &shared,
            &base_absent,
        );
        assert!(res3.valid.contains_key("test_boot.py"), "{:?}", res3.rejected);
        // Flag existed in base (committed after recording) -> recording MUST be rejected!
        let base_present = BaseTree {
            base_rev: None,
            changed: &changed_flag,
            base_raw: HashMap::from([(flag_key.clone(), Some(b"present in base\n".to_vec()))]),
        };
        let res4 = validate_loaded(
            BTreeMap::from([("test_boot.py".into(), rec_absent)]),
            &tools,
            &shared,
            &base_present,
        );
        assert!(res4.valid.is_empty());
        assert_eq!(
            res4.rejected.get("test_boot.py").map(String::as_str),
            Some(format!("read_file_changed: {flag_key}").as_str())
        );

        fs::remove_dir_all(&dir)?;
        Ok(())
    }
}
