//! On demand only. Never run by tests, verify (including changed), CI or release.
//! One private directory per test file, inherited by all its Python and native children.
pub(crate) mod bytecode;
pub(crate) mod diff;
mod probes;
mod report;
pub(crate) mod store;

use crate::{contain, graph, python, source, verify::suites};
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
    files.sort_by_key(|id| std::cmp::Reverse(suites::budget(id)));
    Ok(files)
}

const OBSERVER_FILES: &[&str] = &["tools/cover.lua", "tools/cover_lua.py", "tools/inputs.py"];

fn is_wowsim_core_input(rel: &str) -> bool {
    if matches!(
        rel,
        "crates/wowsim-core/Cargo.toml"
            | "crates/wowsim-core/Cargo.lock"
            | "crates/wowsim-core/build.rs"
            | "crates/wowsim-core/src/count.h"
    ) {
        return true;
    }
    rel.starts_with("crates/wowsim-core/src/") && (rel.ends_with(".rs") || rel.ends_with(".lua"))
}

fn wowsim_core_disk_files() -> Result<Vec<String>> {
    let mut files = Vec::new();
    for path in source::files("crates/wowsim-core/src", "rs")? {
        files.push(source::slash(&path));
    }
    for path in source::files("crates/wowsim-core/src", "lua")? {
        files.push(source::slash(&path));
    }
    for extra in [
        "crates/wowsim-core/Cargo.toml",
        "crates/wowsim-core/Cargo.lock",
        "crates/wowsim-core/build.rs",
        "crates/wowsim-core/src/count.h",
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
                let bytes = base_rev.and_then(|rev| {
                    source::git_bytes(&["--no-optional-locks", "show", &format!("{rev}:{path}")]).ok()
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

    fn raw_hash(&self, rel: &str) -> Option<store::Digest> {
        if self.changed.contains(rel) {
            self.base_raw
                .get(rel)
                .and_then(|o| o.as_ref())
                .map(|bytes| *blake3::hash(bytes).as_bytes())
        } else {
            store::hash_raw_file(Path::new(rel)).ok()
        }
    }

    fn lua_hash(&self, rel: &str) -> Option<store::Digest> {
        if self.changed.contains(rel) {
            self.base_raw.get(rel).and_then(|o| o.as_ref()).map(|bytes| {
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
            .filter(|f| prefix.is_empty() || f.starts_with(&prefix))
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
                    } else if entries.get(sub) == Some(&true) {
                        entries.remove(sub);
                    }
                }
            } else if self.base_raw.get(f.as_str()).is_some_and(Option::is_some) {
                entries.insert(rest.to_owned(), false);
            } else {
                entries.remove(rest);
            }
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

/// Load all version-matched suite recordings whose EVERY executed file, read file,
/// walked directory, out-of-repo input, and static input hash equals the base tree.
/// Any suite failing any check is dropped so `impact` falls back to static selection.
pub(crate) fn valid_recordings(
    tools: &python::Tools,
    suite_ids: &[String],
    base_rev: Option<&str>,
    changed_files: &graph::Set,
) -> BTreeMap<String, store::SuiteCoverage> {
    let loaded = store::load_all(suite_ids);
    if loaded.is_empty() {
        return loaded;
    }
    let base = BaseTree::load(base_rev, changed_files);
    let Ok(shared) = SharedInputs::compute_at_base(tools, &base) else {
        return BTreeMap::new();
    };
    validate_loaded(loaded, tools, &shared, &base)
}

fn validate_loaded(
    loaded: BTreeMap<String, store::SuiteCoverage>,
    tools: &python::Tools,
    shared: &SharedInputs,
    base: &BaseTree<'_>,
) -> BTreeMap<String, store::SuiteCoverage> {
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
    let read_file_hashes: HashMap<String, Option<store::Digest>> = read_file_paths
        .into_par_iter()
        .map(|p| {
            let h = base.raw_hash(&p);
            (p, h)
        })
        .collect();
    let read_dir_hashes: HashMap<String, Option<store::Digest>> = read_dir_paths
        .into_par_iter()
        .map(|d| {
            let h = base.dir_hash(&d);
            (d, h)
        })
        .collect();
    let ext_file_hashes: HashMap<String, Option<store::Digest>> = ext_file_paths
        .into_par_iter()
        .map(|p| {
            let h = store::hash_raw_file(Path::new(&p)).ok();
            (p, h)
        })
        .collect();
    let ext_dir_hashes: HashMap<String, Option<store::Digest>> = ext_dir_paths
        .into_par_iter()
        .map(|d| {
            let h = store::hash_dir(Path::new(&d)).ok();
            (d, h)
        })
        .collect();

    loaded
        .into_iter()
        .filter(|(id, rec)| {
            let Some(expected_inputs) = shared.for_suite(id, tools) else {
                return false;
            };
            if rec.input_hashes != expected_inputs {
                return false;
            }
            if !rec
                .executed
                .iter()
                .all(|(p, f)| exec_hashes.get(p).copied().flatten() == Some(f.hash))
            {
                return false;
            }
            if !rec
                .read_files
                .iter()
                .all(|(p, h)| read_file_hashes.get(p).copied().flatten() == Some(*h))
            {
                return false;
            }
            if !rec
                .read_dirs
                .iter()
                .all(|(d, h)| read_dir_hashes.get(d).copied().flatten() == Some(*h))
            {
                return false;
            }
            if !rec
                .external_files
                .iter()
                .all(|(p, h)| ext_file_hashes.get(p).copied().flatten() == Some(*h))
            {
                return false;
            }
            rec.external_dirs
                .iter()
                .all(|(d, h)| ext_dir_hashes.get(d).copied().flatten() == Some(*h))
        })
        .collect()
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

struct Observations {
    nondet_reasons: BTreeSet<String>,
    read_files: BTreeMap<String, store::Digest>,
    read_dirs: BTreeMap<String, store::Digest>,
    external_files: BTreeMap<String, store::Digest>,
    external_dirs: BTreeMap<String, store::Digest>,
    uses_companion_exe: bool,
}

fn is_companion_exe(path: &Path) -> bool {
    path.file_name()
        .and_then(|n| n.to_str())
        .is_some_and(|n| n.eq_ignore_ascii_case("wow-companion.exe") || n.eq_ignore_ascii_case("wow-companion"))
}

fn is_out_of_repo_rel(rel: &str) -> bool {
    rel == "docs/wow-ui-source"
        || rel.starts_with("docs/wow-ui-source/")
        || rel == "player"
        || rel.starts_with("player/")
}

#[allow(clippy::too_many_arguments)]
fn collect_observations(
    repo_root: &Path,
    work_root: &Path,
    trace_dir: &Path,
    inputs_dir: &Path,
    executed: &BTreeMap<String, store::ExecutedFile>,
    input_hashes: &BTreeMap<String, store::Digest>,
) -> Result<Observations> {
    let mut nondet_reasons = BTreeSet::<String>::new();
    let mut opaque_canon = HashSet::<PathBuf>::new();
    let mut opaque_rel_lower = HashSet::<String>::new();
    let mut native_files = BTreeSet::<PathBuf>::new();
    let mut native_dirs = BTreeSet::<PathBuf>::new();
    let mut uses_companion_exe = false;

    for entry in fs::read_dir(trace_dir)? {
        let path = entry?.path();
        match path.extension().and_then(|e| e.to_str()) {
            Some("nondet") => {
                for line in fs::read_to_string(&path)?.lines() {
                    let trimmed = line.trim();
                    if !trimmed.is_empty() {
                        nondet_reasons.insert(trimmed.to_owned());
                    }
                }
            }
            Some("spawns") => {
                for line in fs::read_to_string(&path)?.lines() {
                    let trimmed = line.trim();
                    if !trimmed.is_empty() && is_companion_exe(Path::new(trimmed)) {
                        uses_companion_exe = true;
                    }
                }
            }
            Some("opaque") => {
                for line in fs::read_to_string(&path)?.lines() {
                    let trimmed = line.trim();
                    if trimmed.is_empty() {
                        continue;
                    }
                    let p = Path::new(trimmed);
                    if p.is_absolute() {
                        if let Ok(c) = fs::canonicalize(p) {
                            opaque_canon.insert(c);
                        }
                    } else {
                        opaque_rel_lower.insert(trimmed.to_ascii_lowercase());
                    }
                }
            }
            Some("reads") => {
                for row in fs::read_to_string(&path)?.lines() {
                    let Some((kind, what)) = row.split_once('\t') else {
                        continue;
                    };
                    match kind {
                        "F" => {
                            native_files.insert(PathBuf::from(what));
                        }
                        "D" => {
                            native_dirs.insert(PathBuf::from(what));
                        }
                        _ => {}
                    }
                }
            }
            _ => {}
        }
    }

    let mut records = Vec::<(u64, char, String)>::new();
    if inputs_dir.is_dir() {
        for entry in fs::read_dir(inputs_dir)? {
            let path = entry?.path();
            if path.extension().and_then(|e| e.to_str()) != Some("txt") {
                continue;
            }
            for row in fs::read_to_string(&path)?.lines() {
                let mut fields = row.splitn(4, '\t');
                let Some(kind) = fields.next() else { continue };
                let Some(time) = fields.next().and_then(|s| s.parse::<u64>().ok()) else {
                    continue;
                };
                let Some(what) = fields.next() else { continue };
                match kind {
                    "V" => {
                        nondet_reasons.insert(format!("volatile:{what}"));
                    }
                    "W" => records.push((time, 'W', what.to_owned())),
                    "F" => records.push((time, 'F', what.to_owned())),
                    "D" => records.push((time, 'D', what.to_owned())),
                    "S" => {
                        if is_companion_exe(Path::new(what)) {
                            uses_companion_exe = true;
                        }
                    }
                    _ => {}
                }
            }
        }
    }
    records.sort_unstable();

    let mut written = HashMap::<String, u64>::new();
    let mut file_candidates = BTreeSet::<PathBuf>::new();
    let mut dir_candidates = BTreeSet::<PathBuf>::new();
    for (time, kind, what) in records {
        if kind == 'W' {
            written.entry(what).or_insert(time);
            continue;
        }
        let p = Path::new(&what);
        if p.ancestors()
            .any(|a| a.to_str().is_some_and(|s| written.get(s).is_some_and(|&t| t < time)))
        {
            continue;
        }
        match kind {
            'F' => {
                file_candidates.insert(p.to_path_buf());
            }
            'D' => {
                dir_candidates.insert(p.to_path_buf());
            }
            _ => {}
        }
    }
    file_candidates.extend(native_files);
    dir_candidates.extend(native_dirs);
    for op in &opaque_rel_lower {
        file_candidates.insert(repo_root.join(op));
    }
    for op in &opaque_canon {
        file_candidates.insert(op.clone());
    }

    let work_canon = fs::canonicalize(work_root).unwrap_or_else(|_| work_root.to_path_buf());
    let temp_canon = fs::canonicalize(env::temp_dir()).ok();
    let skip_observer_path = |canon: &Path| -> bool {
        canon.starts_with(&work_canon)
            || temp_canon.as_ref().is_some_and(|t| canon.starts_with(t))
    };

    let mut read_files = BTreeMap::new();
    let mut external_files = BTreeMap::new();
    for raw in file_candidates {
        let Ok(canon) = fs::canonicalize(&raw) else { continue };
        if !canon.is_file() || skip_observer_path(&canon) {
            continue;
        }
        if is_companion_exe(&canon) {
            uses_companion_exe = true;
            continue;
        }
        if let Ok(rel_path) = canon.strip_prefix(repo_root) {
            let rel = source::slash(rel_path);
            if !is_out_of_repo_rel(&rel) {
                if rel.starts_with("target/")
                    || rel.starts_with(".git/")
                    || rel.starts_with("crates/wc-dev/target/")
                    || rel.starts_with("crates/wowsim-core/target/")
                    || matches!(
                        rel.as_str(),
                        "tools/cover_lua.py" | "tools/cover.lua" | "tools/inputs.py" | "tools/guard.py"
                    )
                    || input_hashes.contains_key(&rel)
                {
                    continue;
                }
                if rel.starts_with("addon/") && rel.ends_with(".lua") {
                    let is_opaque = opaque_rel_lower.contains(&rel.to_ascii_lowercase())
                        || opaque_canon.contains(&canon);
                    if executed.contains_key(&rel) && !is_opaque {
                        continue;
                    }
                }
                if let Ok(digest) = store::hash_raw_file(&canon) {
                    read_files.insert(rel, digest);
                }
                continue;
            }
        }
        if let Ok(digest) = store::hash_raw_file(&canon) {
            external_files.insert(canon.to_string_lossy().into_owned(), digest);
        }
    }

    let mut read_dirs = BTreeMap::new();
    let mut external_dirs = BTreeMap::new();
    for raw in dir_candidates {
        let Ok(canon) = fs::canonicalize(&raw) else { continue };
        if !canon.is_dir() || skip_observer_path(&canon) {
            continue;
        }
        if let Ok(rel_path) = canon.strip_prefix(repo_root) {
            let rel = source::slash(rel_path);
            if !is_out_of_repo_rel(&rel) {
                if rel == "target"
                    || rel.starts_with("target/")
                    || rel == ".git"
                    || rel.starts_with(".git/")
                    || rel.starts_with("crates/wc-dev/target")
                    || rel.starts_with("crates/wowsim-core/target")
                {
                    continue;
                }
                if let Ok(digest) = store::hash_dir(&canon) {
                    read_dirs.insert(rel, digest);
                }
                continue;
            }
        }
        if let Ok(digest) = store::hash_dir(&canon) {
            external_dirs.insert(canon.to_string_lossy().into_owned(), digest);
        }
    }

    Ok(Observations {
        nondet_reasons,
        read_files,
        read_dirs,
        external_files,
        external_dirs,
        uses_companion_exe,
    })
}

fn prepare_lua_env(root: &Path, player: &Path, python: &Path, with_probes: bool) -> Result<(PathBuf, bytecode::Prepared)> {
    let mut build = contain::cargo(
        &"build --locked --release --manifest-path crates/wc-dev/Cargo.toml --example line_hook"
            .split_whitespace()
            .map(String::from)
            .collect::<Vec<_>>(),
    )?;
    ensure!(
        contain::run(&mut build, None)?.exit_code == Some(0),
        "line hook build failed"
    );
    let hook = std::path::absolute("crates/wc-dev/target/release/examples/line_hook.dll")?;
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
        contain::run(&mut fixtures, None)?.exit_code == Some(0),
        "forced yield fixture failed"
    );
    let prepared = bytecode::prepare(root, player, with_probes)?;
    Ok((hook, prepared))
}

#[allow(clippy::too_many_arguments)]
fn run_suite(
    id: &str,
    lua_driving: bool,
    with_probes: bool,
    traces: &Path,
    root: &Path,
    python: &Path,
    lua_env: Option<&(PathBuf, bytecode::Prepared)>,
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
        let (hook, prepared) = lua_env.expect("prepared Lua coverage env");
        cmd.args([
            "-I",
            "-c",
            "import os,sys; sys.path.insert(0,os.path.abspath('tools')); import inputs; inputs.record(os.environ['WC_INPUTS'], start=True); import cover_lua; cover_lua.start(); import guard; guard.run()",
        ])
        .env("WC_COVERAGE", &dir)
        .env("WC_COVERAGE_ROOT", root)
        .env("WC_COVERAGE_HOOK", hook)
        .env("WC_COVERAGE_SIZE", prepared.size.to_string())
        .env("WC_COVERAGE_PROBES", if with_probes { "1" } else { "0" });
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
        .env("WC_INPUTS", &inputs_dir)
        .env("WC_TEST_WORKERS", "1")
        .env("WC_TIMING", "report")
        .stdout(log.try_clone()?)
        .stderr(log);
    if id == "load_all.py" {
        cmd.args(["--repo", "--open"]);
    }
    let stats = contain::run(&mut cmd, Some(900))?;
    fs::write(dir.join("stats.json"), serde_json::to_vec(&stats)?)?;
    let ok = stats.exit_code == Some(0);
    let mut status_note = String::new();
    if ok && id != "load_all.py" {
        let executed = if lua_driving {
            parse_hits(&dir, &lua_env.unwrap().1)?
        } else {
            BTreeMap::new()
        };
        let obs = collect_observations(repo_root, root, &dir, &inputs_dir, &executed, &input_hashes)?;
        if !obs.nondet_reasons.is_empty() {
            store::remove_local(id);
            let reasons: Vec<_> = obs.nondet_reasons.into_iter().collect();
            status_note = format!(" [static: {}]", reasons.join(", "));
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
            store::save(&record)?;
        }
    }
    println!(
        "{} {id} {:.2}s ({} processes){status_note}",
        if ok { "ok" } else { "FAIL" },
        stats.wall_ms / 1000.,
        stats.processes
    );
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
    let need_lua = work.iter().any(|(_, lua, _)| *lua);
    let lua_env = if need_lua {
        Some(prepare_lua_env(&work_root, &player, &python, !record_only)?)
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
        assert!(validate_loaded(loaded, &tools, &shared, &base_c1).is_empty());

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
        assert!(validate_loaded(loaded2, &tools, &shared, &base_c0).contains_key("test_boot.py"));

        fs::remove_dir_all(&dir)?;
        Ok(())
    }
}
