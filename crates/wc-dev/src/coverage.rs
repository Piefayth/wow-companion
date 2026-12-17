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

fn is_available(id: &str, player: &Path) -> bool {
    !suites::PRIVATE
        .iter()
        .any(|&(test, file)| id == test && !player.join("WowCompanion_Preferences").join(file).is_file())
}

fn lua_set(tools: &python::Tools) -> graph::Set {
    let mut lua = tools.lua.clone();
    lua.insert("wowsim/native".into());
    lua
}

fn is_lua_suite(id: &str, tools: &python::Tools, lua_mods: &graph::Set) -> bool {
    id == "load_all.py" || !graph::closure(&tools.graph, id.trim_end_matches(".py")).is_disjoint(lua_mods)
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

/// Hash a sorted list of files into one aggregate digest for static input staleness.
fn aggregate_hash(paths: &[PathBuf]) -> Result<store::Digest> {
    let per_file: Vec<_> = paths
        .par_iter()
        .map(|p| Ok((source::slash(p), store::hash_raw_file(p)?)))
        .collect::<Result<_>>()?;
    let mut hasher = blake3::Hasher::new();
    for (rel, digest) in per_file {
        hasher.update(rel.as_bytes());
        hasher.update(b"\0");
        hasher.update(&digest);
    }
    Ok(*hasher.finalize().as_bytes())
}

struct SharedInputs {
    py_hashes: HashMap<String, store::Digest>,
    observer: Vec<(String, store::Digest)>,
    wowsim_core: store::Digest,
    addon_tocs: store::Digest,
    lua_mods: graph::Set,
}

impl SharedInputs {
    fn compute(tools: &python::Tools) -> Result<Self> {
        let py_files = source::files("tools", "py")?;
        let py_hashes: HashMap<String, store::Digest> = py_files
            .par_iter()
            .map(|p| Ok((source::slash(p), store::hash_raw_file(p)?)))
            .collect::<Result<_>>()?;
        let observer = vec![
            ("tools/cover.lua".into(), store::hash_raw_file(Path::new("tools/cover.lua"))?),
            (
                "tools/cover_lua.py".into(),
                store::hash_raw_file(Path::new("tools/cover_lua.py"))?,
            ),
        ];
        let mut sim_files = source::files("crates/wowsim-core/src", "rs")?;
        sim_files.extend(source::files("crates/wowsim-core/src", "lua")?);
        let sim_toml = PathBuf::from("crates/wowsim-core/Cargo.toml");
        if sim_toml.is_file() {
            sim_files.push(sim_toml);
        }
        sim_files.sort_unstable();
        let wowsim_core = aggregate_hash(&sim_files)?;
        let addon_tocs = aggregate_hash(&source::files("addon", "toc")?)?;
        Ok(Self {
            py_hashes,
            observer,
            wowsim_core,
            addon_tocs,
            lua_mods: lua_set(tools),
        })
    }

    fn for_suite(&self, id: &str, tools: &python::Tools) -> BTreeMap<String, store::Digest> {
        let mut out = BTreeMap::new();
        let cl = graph::closure(&tools.graph, id.trim_end_matches(".py"));
        for m in &cl {
            let rel = format!("tools/{m}.py");
            if let Some(&h) = self.py_hashes.get(&rel) {
                out.insert(rel, h);
            }
        }
        let lua_driving = !cl.is_disjoint(&self.lua_mods);
        if lua_driving {
            for (k, h) in &self.observer {
                out.insert(k.clone(), *h);
            }
        }
        if cl.contains("wowsim/native") || cl.contains("wowsim/boot") || cl.contains("wowsim/client") {
            out.insert("<wowsim-core>".into(), self.wowsim_core);
            out.insert("<addon-tocs>".into(), self.addon_tocs);
        }
        out
    }
}

/// Load all binary-authenticated suite recordings whose static harness/simulator/TOC inputs
/// still match the current tree (ignoring keys for files directly listed in `changed_files`,
/// since those files already route through the tool/TOC graphs).
pub(crate) fn valid_recordings(
    tools: &python::Tools,
    suite_ids: &[String],
    changed_files: &graph::Set,
) -> BTreeMap<String, store::SuiteCoverage> {
    let loaded = store::load_all(suite_ids);
    if loaded.is_empty() {
        return loaded;
    }
    let Ok(shared) = SharedInputs::compute(tools) else {
        return BTreeMap::new();
    };
    let sim_changed = changed_files.iter().any(|f| f.starts_with("crates/wowsim-core/"));
    let toc_changed = changed_files
        .iter()
        .any(|f| f.starts_with("addon/") && f.ends_with(".toc"));
    loaded
        .into_iter()
        .filter(|(id, rec)| {
            let current = shared.for_suite(id, tools);
            if rec.input_hashes.len() != current.len() {
                return false;
            }
            rec.input_hashes.iter().all(|(k, v)| {
                let Some(now) = current.get(k) else {
                    return false;
                };
                if v == now {
                    return true;
                }
                // If this input is itself in `changed_files`, its selection is already handled
                // by the tool/simulator/TOC graph.
                (k == "<wowsim-core>" && sim_changed)
                    || (k == "<addon-tocs>" && toc_changed)
                    || changed_files.contains(k)
            })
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

fn collect_read_files(
    repo_root: &Path,
    hits_dir: Option<&Path>,
    inputs_dir: &Path,
    executed: &BTreeMap<String, store::ExecutedFile>,
    input_hashes: &BTreeMap<String, store::Digest>,
) -> Result<BTreeMap<String, store::Digest>> {
    let mut opaque_lower = HashSet::<String>::new();
    if let Some(dir) = hits_dir {
        for entry in fs::read_dir(dir)? {
            let path = entry?.path();
            if path.extension().and_then(|e| e.to_str()) == Some("opaque") {
                for line in fs::read_to_string(&path)?.lines() {
                    let trimmed = line.trim();
                    if !trimmed.is_empty() {
                        opaque_lower.insert(trimmed.to_ascii_lowercase());
                    }
                }
            }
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
                    "W" => records.push((time, 'W', what.to_owned())),
                    "F" => records.push((time, 'F', what.to_owned())),
                    _ => {}
                }
            }
        }
    }
    records.sort_unstable();

    let mut written = HashMap::<String, u64>::new();
    let mut candidates = BTreeSet::<PathBuf>::new();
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
        candidates.insert(p.to_path_buf());
    }
    for op in &opaque_lower {
        candidates.insert(repo_root.join(op));
    }

    let mut read_files = BTreeMap::new();
    for raw in candidates {
        let Ok(canon) = fs::canonicalize(&raw) else { continue };
        if !canon.is_file() {
            continue;
        }
        let Ok(rel_path) = canon.strip_prefix(repo_root) else {
            continue;
        };
        let rel = source::slash(rel_path);
        if rel.starts_with("target/")
            || rel.starts_with(".git/")
            || rel.starts_with("crates/wc-dev/target/")
            || matches!(
                rel.as_str(),
                "tools/cover_lua.py" | "tools/cover.lua" | "tools/inputs.py" | "tools/guard.py"
            )
            || input_hashes.contains_key(&rel)
        {
            continue;
        }
        if rel.starts_with("addon/") && rel.ends_with(".lua") {
            let is_opaque = opaque_lower.contains(&rel.to_ascii_lowercase());
            if executed.contains_key(&rel) && !is_opaque {
                continue;
            }
        }
        if let Ok(digest) = store::hash_raw_file(&canon) {
            read_files.insert(rel, digest);
        }
    }
    Ok(read_files)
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
            "import os,sys; sys.path.insert(0,os.path.abspath('tools')); import inputs; inputs.record(os.environ['WC_INPUTS'], start=True); import guard; guard.run()",
        ]);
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
    if ok && id != "load_all.py" {
        let executed = if lua_driving {
            parse_hits(&dir, &lua_env.unwrap().1)?
        } else {
            BTreeMap::new()
        };
        let read_files = collect_read_files(
            repo_root,
            lua_driving.then_some(dir.as_path()),
            &inputs_dir,
            &executed,
            &input_hashes,
        )?;
        let record = store::SuiteCoverage {
            id: id.to_owned(),
            executed,
            read_files,
            input_hashes,
            wall_ms: stats.wall_ms,
        };
        store::save(&record)?;
    }
    println!(
        "{} {id} {:.2}s ({} processes)",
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
        let inputs = shared.for_suite(id, &tools);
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
