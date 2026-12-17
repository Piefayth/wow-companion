//! Observer trace reducer: owns every rule that classifies recorded file reads,
//! directory walks, out-of-repo paths, skipped observer/build paths, spawned programs,
//! and Job Object process accounting.
//! Changing any rule here changes what a recording means and must bump `store::RECORDING_VERSION`
//! (enforced by `observer_behaviour_contract_matches_recording_version`).
use super::store;
use crate::source;
use anyhow::Result;
use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    env, fs,
    path::{Path, PathBuf},
};

pub(crate) struct Observations {
    pub reject_reasons: BTreeSet<String>,
    pub read_files: BTreeMap<String, store::ObservedPath>,
    pub read_dirs: BTreeMap<String, store::Digest>,
    pub external_files: BTreeMap<String, store::ObservedPath>,
    pub external_dirs: BTreeMap<String, store::Digest>,
    pub uses_companion_exe: bool,
}

pub(crate) fn is_companion_exe(path: &Path) -> bool {
    path.file_name().and_then(|n| n.to_str()).is_some_and(|n| {
        n.eq_ignore_ascii_case("wow-companion.exe") || n.eq_ignore_ascii_case("wow-companion")
    })
}

pub(crate) fn is_wowsim_exe(path: &Path) -> bool {
    path.file_name()
        .and_then(|n| n.to_str())
        .is_some_and(|n| n.eq_ignore_ascii_case("wowsim.exe") || n.eq_ignore_ascii_case("wowsim"))
}

pub(crate) fn is_python_exe(spawned: &Path, python: &Path) -> bool {
    if let (Ok(a), Ok(b)) = (fs::canonicalize(spawned), fs::canonicalize(python)) {
        if a == b {
            return true;
        }
    }
    if spawned.to_string_lossy().eq_ignore_ascii_case(&python.to_string_lossy()) {
        return true;
    }
    let Some(name) = spawned.file_name().and_then(|n| n.to_str()) else {
        return false;
    };
    python
        .file_name()
        .and_then(|n| n.to_str())
        .is_some_and(|p| name.eq_ignore_ascii_case(p))
}

fn spawn_label(raw: &str) -> String {
    Path::new(raw)
        .file_name()
        .and_then(|n| n.to_str())
        .filter(|s| !s.is_empty())
        .unwrap_or(raw)
        .to_ascii_lowercase()
}

pub(crate) fn is_out_of_repo_rel(rel: &str) -> bool {
    rel == "docs/wow-ui-source"
        || rel.starts_with("docs/wow-ui-source/")
        || rel == "player"
        || rel.starts_with("player/")
}

fn is_skipped_repo_file(rel: &str, input_hashes: &BTreeMap<String, store::Digest>) -> bool {
    rel == "target"
        || rel.starts_with("target/")
        || rel == ".git"
        || rel.starts_with(".git/")
        || rel == "crates/wc-dev/target"
        || rel.starts_with("crates/wc-dev/target/")
        || rel == "crates/wowsim-core/target"
        || rel.starts_with("crates/wowsim-core/target/")
        || matches!(
            rel,
            "tools/cover_lua.py" | "tools/cover.lua" | "tools/inputs.py" | "tools/guard.py"
        )
        || input_hashes.contains_key(rel)
}

fn is_skipped_repo_dir(rel: &str) -> bool {
    rel == "target"
        || rel.starts_with("target/")
        || rel == ".git"
        || rel.starts_with(".git/")
        || rel == "crates/wc-dev/target"
        || rel.starts_with("crates/wc-dev/target/")
        || rel == "crates/wowsim-core/target"
        || rel.starts_with("crates/wowsim-core/target/")
}

/// Resolve an existing or absent path to its canonical form by canonicalizing the deepest
/// existing ancestor and re-attaching any absent trailing components.
fn resolve_path(path: &Path) -> Option<PathBuf> {
    if let Ok(c) = fs::canonicalize(path) {
        return Some(c);
    }
    let abs = std::path::absolute(path).ok()?;
    let mut missing_tail = Vec::new();
    let mut cur = abs.as_path();
    while fs::symlink_metadata(cur).is_err() {
        let Some(name) = cur.file_name() else {
            return Some(abs);
        };
        missing_tail.push(name.to_os_string());
        let Some(parent) = cur.parent() else {
            return Some(abs);
        };
        cur = parent;
    }
    let mut resolved = fs::canonicalize(cur).ok()?;
    for comp in missing_tail.into_iter().rev() {
        resolved.push(comp);
    }
    Some(resolved)
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn collect(
    repo_root: &Path,
    work_root: &Path,
    trace_dir: &Path,
    inputs_dir: &Path,
    python_exe: &Path,
    total_processes: u32,
    executed: &BTreeMap<String, store::ExecutedFile>,
    input_hashes: &BTreeMap<String, store::Digest>,
) -> Result<Observations> {
    let mut reject_reasons = BTreeSet::<String>::new();
    let mut opaque_canon = HashSet::<PathBuf>::new();
    let mut opaque_rel_lower = HashSet::<String>::new();
    let mut native_files = BTreeSet::<PathBuf>::new();
    let mut native_dirs = BTreeSet::<PathBuf>::new();
    let mut wowsim_pids = HashSet::<String>::new();
    let mut companion_spawns = 0usize;
    let mut uses_companion_exe = false;

    for entry in fs::read_dir(trace_dir)? {
        let path = entry?.path();
        match path.extension().and_then(|e| e.to_str()) {
            Some("nondet") => {
                for line in fs::read_to_string(&path)?.lines() {
                    let trimmed = line.trim();
                    if !trimmed.is_empty() {
                        reject_reasons.insert(format!("nondet:{trimmed}"));
                    }
                }
            }
            Some("spawns") => {
                for line in fs::read_to_string(&path)?.lines() {
                    let trimmed = line.trim();
                    if trimmed.is_empty() {
                        continue;
                    }
                    let spawned = Path::new(trimmed);
                    if is_companion_exe(spawned) {
                        uses_companion_exe = true;
                        companion_spawns += 1;
                    } else if is_wowsim_exe(spawned) || is_python_exe(spawned, python_exe) {
                        // Accounted by `<pid>.reads` (wowsim) or `inputs/<pid>.txt` `P start` (Python).
                    } else {
                        reject_reasons.insert(format!("uninstrumented_spawn:{}", spawn_label(trimmed)));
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
                if let Some(stem) = path.file_stem().and_then(|s| s.to_str()) {
                    wowsim_pids.insert(stem.to_owned());
                }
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

    let mut recorded_py_pids = HashSet::<u32>::new();
    let mut records = Vec::<(u64, char, String)>::new();
    if inputs_dir.is_dir() {
        for entry in fs::read_dir(inputs_dir)? {
            let path = entry?.path();
            if path.extension().and_then(|e| e.to_str()) != Some("txt") {
                continue;
            }
            let file_pid = path.file_stem().and_then(|s| s.to_str()).and_then(|s| s.parse::<u32>().ok());
            for row in fs::read_to_string(&path)?.lines() {
                let mut fields = row.splitn(4, '\t');
                let Some(kind) = fields.next() else { continue };
                let Some(time) = fields.next().and_then(|s| s.parse::<u64>().ok()) else {
                    continue;
                };
                let Some(what) = fields.next() else { continue };
                let value = fields.next().unwrap_or_default();
                match kind {
                    "P" => {
                        let parsed = what
                            .split_once(' ')
                            .and_then(|(id, _)| id.parse::<u32>().ok());
                        if value == "start" && parsed.is_some() && parsed == file_pid {
                            recorded_py_pids.insert(parsed.unwrap());
                        } else {
                            reject_reasons.insert("unrecorded_python_process".into());
                        }
                    }
                    "V" => {
                        reject_reasons.insert(format!("volatile:{what}"));
                    }
                    "W" => records.push((time, 'W', what.to_owned())),
                    "F" => records.push((time, 'F', what.to_owned())),
                    "D" => records.push((time, 'D', what.to_owned())),
                    "S" => records.push((time, 'S', what.to_owned())),
                    _ => {}
                }
            }
        }
    }

    let accounted = recorded_py_pids.len() + wowsim_pids.len() + companion_spawns;
    if total_processes as usize > accounted {
        reject_reasons.insert(format!("unaccounted_processes:{total_processes}>{accounted}"));
    }

    records.sort_unstable();

    let mut written = HashMap::<String, u64>::new();
    let mut file_candidates = BTreeSet::<PathBuf>::new();
    let mut stat_candidates = BTreeSet::<PathBuf>::new();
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
            'S' => {
                stat_candidates.insert(p.to_path_buf());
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
    for (raw, is_stat) in file_candidates
        .into_iter()
        .map(|p| (p, false))
        .chain(stat_candidates.into_iter().map(|p| (p, true)))
    {
        let Some(resolved) = resolve_path(&raw) else { continue };
        if skip_observer_path(&resolved) {
            continue;
        }
        if is_companion_exe(&resolved) {
            uses_companion_exe = true;
            continue;
        }
        if let Ok(rel_path) = resolved.strip_prefix(repo_root) {
            let rel = source::slash(rel_path);
            if !is_out_of_repo_rel(&rel) {
                if is_skipped_repo_file(&rel, input_hashes) {
                    continue;
                }
                if !is_stat && rel.starts_with("addon/") && rel.ends_with(".lua") {
                    let is_opaque = opaque_rel_lower.contains(&rel.to_ascii_lowercase())
                        || opaque_canon.contains(&resolved);
                    if executed.contains_key(&rel) && !is_opaque {
                        continue;
                    }
                }
                if let Ok(state) = store::observe_path(&resolved) {
                    read_files.insert(rel, state);
                }
                continue;
            }
        }
        if let Ok(state) = store::observe_path(&resolved) {
            external_files.insert(resolved.to_string_lossy().into_owned(), state);
        }
    }

    let mut read_dirs = BTreeMap::new();
    let mut external_dirs = BTreeMap::new();
    for raw in dir_candidates {
        let Some(resolved) = resolve_path(&raw) else { continue };
        if skip_observer_path(&resolved) || (resolved.exists() && !resolved.is_dir()) {
            continue;
        }
        if let Ok(rel_path) = resolved.strip_prefix(repo_root) {
            let rel = source::slash(rel_path);
            if !is_out_of_repo_rel(&rel) {
                if is_skipped_repo_dir(&rel) {
                    continue;
                }
                if let Ok(digest) = store::hash_dir(&resolved) {
                    read_dirs.insert(rel, digest);
                }
                continue;
            }
        }
        if let Ok(digest) = store::hash_dir(&resolved) {
            external_dirs.insert(resolved.to_string_lossy().into_owned(), digest);
        }
    }

    Ok(Observations {
        reject_reasons,
        read_files,
        read_dirs,
        external_files,
        external_dirs,
        uses_companion_exe,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::coverage::{
        bytecode,
        store::{ExecutedFile, RECORDING_VERSION, StoredSuite, SuiteCoverage},
    };

    /// Pinned semantic contract digest for `RECORDING_VERSION`.
    /// Covers every rule that defines what is recorded: `version_key()` (including `line_hook.rs`),
    /// `OBSERVER_FILES`, `F`/`D`/`S` (existing + absent + written-before-read + companion exe),
    /// `is_python_exe`, `hash_dir`, `skip_observer_path` (`work_root` + `env::temp_dir()`),
    /// `parse_hits`, bytecode tagging, and `StoredSuite` serialization.
    const OBSERVER_CONTRACT_DIGEST: &str = "e519d025c4020a49eca857daf2fcd83a615e8d169fdd093fa0eec179e5319304";

    #[test]
    fn observer_behaviour_contract_matches_recording_version() -> Result<()> {
        // Place fixture outside env::temp_dir() so skip_observer_path only hides work_root and tmp_probe.
        let base = std::path::absolute(format!("target/wc-dev-observe-contract-{}", std::process::id()))?;
        let _ = fs::remove_dir_all(&base);
        let tmp_probe = env::temp_dir().join(format!("wc-dev-observe-tmp-{}", std::process::id()));
        let _ = fs::remove_dir_all(&tmp_probe);
        let repo = base.join("repo");
        let work = base.join("work");
        let work_scratch = work.join("scratch");
        let trace = work.join("trace");
        let inputs = trace.join("inputs");
        let ext = base.join("ext");
        let pybin = base.join("pybin");
        for dir in [
            repo.join("addon/A"),
            repo.join("docs/wow-ui-source"),
            repo.join("player/addons"),
            repo.join("target"),
            repo.join(".git"),
            repo.join("tools"),
            repo.join("data/sub"),
            work_scratch.clone(),
            trace.clone(),
            inputs.clone(),
            ext.clone(),
            pybin.clone(),
            tmp_probe.clone(),
        ] {
            fs::create_dir_all(dir)?;
        }

        fs::write(repo.join("addon/A/Exec.lua"), "local x = 1\n")?;
        fs::write(repo.join("addon/A/Opaque.lua"), "local y = 2\n")?;
        fs::write(repo.join("data/guide.md"), "guide\n")?;
        fs::write(repo.join("data/stat_only.txt"), "st\n")?;
        fs::write(repo.join("data/sub/nested.txt"), "sub\n")?;
        fs::write(repo.join("data/written_first.txt"), "w1\n")?;
        fs::write(repo.join("data/read_first.txt"), "r1\n")?;
        fs::write(repo.join("docs/wow-ui-source/api.lua"), "ui\n")?;
        fs::write(repo.join("player/addons/priv.lua"), "priv\n")?;
        fs::write(repo.join("target/build.tmp"), "skip\n")?;
        fs::write(repo.join(".git/HEAD"), "ref: refs/heads/main\n")?;
        fs::write(repo.join("tools/cover_lua.py"), "# observer\n")?;
        fs::write(repo.join("tools/test_contract.py"), "# suite\n")?;
        fs::write(ext.join("outside.dat"), "ext\n")?;
        fs::write(tmp_probe.join("ephemeral.txt"), "tmp\n")?;
        fs::write(work_scratch.join("inner.txt"), "work\n")?;
        let py_real = pybin.join("python.exe");
        fs::write(&py_real, "py")?;

        let repo_canon = fs::canonicalize(&repo)?;
        let ext_canon = fs::canonicalize(&ext)?;
        let python = Path::new(r"C:\Python\python.exe");

        let executed = BTreeMap::from([
            (
                "addon/A/Exec.lua".into(),
                ExecutedFile {
                    hash: bytecode::source_hash("local x = 1\n"),
                    hits: vec![(0, 1)],
                },
            ),
            (
                "addon/A/Opaque.lua".into(),
                ExecutedFile {
                    hash: bytecode::source_hash("local y = 2\n"),
                    hits: vec![(0, 1)],
                },
            ),
        ]);
        let input_hashes = BTreeMap::from([(
            "tools/test_contract.py".into(),
            store::hash_raw_file(&repo.join("tools/test_contract.py"))?,
        )]);

        // Scenario 1: Clean instrumented run covering F/D/S (existing + absent + skipped + temp/work).
        fs::write(trace.join("100.opaque"), "addon/A/Opaque.lua\n")?;
        fs::write(
            trace.join("200.reads"),
            format!(
                "F\t{}\nD\t{}\nD\t{}\n",
                repo.join("data/guide.md").display(),
                repo.join("data").display(),
                repo.join("docs/zz_absent_dir").display(),
            ),
        )?;
        fs::write(
            trace.join("100.spawns"),
            format!(
                "{}\n{}\n{}\n",
                python.display(),
                r"S:\repo\crates\wowsim-core\target\release\wowsim.exe",
                r"S:\repo\target\debug\wow-companion.exe",
            ),
        )?;
        fs::write(
            inputs.join("100.txt"),
            format!(
                "P\t1\t100 1\tstart\n\
                 W\t2\t{}\t\n\
                 F\t3\t{}\t1\n\
                 S\t3\t{}\t1\n\
                 F\t4\t{}\t1\n\
                 W\t5\t{}\t\n\
                 F\t6\t{}\t1\n\
                 F\t7\t{}\t1\n\
                 F\t8\t{}\t1\n\
                 F\t9\t{}\t1\n\
                 F\t10\t{}\t1\n\
                 F\t11\t{}\t1\n\
                 F\t12\t{}\t1\n\
                 F\t13\t{}\t1\n\
                 F\t14\t{}\t1\n\
                 D\t15\t{}\t1\n\
                 D\t16\t{}\t1\n\
                 D\t17\t{}\t1\n\
                 S\t18\t{}\tmissing\n\
                 F\t19\t{}\tmissing\n\
                 S\t20\t{}\t1\n\
                 S\t21\t{}\tdir\n\
                 S\t22\t{}\tmissing\n\
                 S\t23\t{}\tdir\n\
                 S\t24\t{}\tdir\n\
                 F\t25\t{}\t1\n\
                 S\t26\t{}\tmissing\n\
                 D\t27\t{}\t1\n\
                 F\t28\t{}\t1\n\
                 S\t29\t{}\tmissing\n\
                 D\t30\t{}\t1\n",
                repo.join("data/written_first.txt").display(),
                repo.join("data/written_first.txt").display(),
                repo.join("data/written_first.txt").display(),
                repo.join("data/read_first.txt").display(),
                repo.join("data/read_first.txt").display(),
                repo.join("addon/A/Exec.lua").display(),
                repo.join("addon/A/Opaque.lua").display(),
                repo.join("docs/wow-ui-source/api.lua").display(),
                repo.join("player/addons/priv.lua").display(),
                repo.join("target/build.tmp").display(),
                repo.join(".git/HEAD").display(),
                repo.join("tools/cover_lua.py").display(),
                repo.join("tools/test_contract.py").display(),
                ext.join("outside.dat").display(),
                repo.join("target").display(),
                repo.join("docs/wow-ui-source").display(),
                ext.display(),
                repo.join("docs/zz_absent_stat.md").display(),
                repo.join("docs/zz_absent_open.md").display(),
                repo.join("data/stat_only.txt").display(),
                repo.join("data").display(),
                ext.join("missing_ext.dat").display(),
                repo.join(".git").display(),
                repo.join("target").display(),
                tmp_probe.join("ephemeral.txt").display(),
                tmp_probe.join("missing.txt").display(),
                tmp_probe.display(),
                work_scratch.join("inner.txt").display(),
                work_scratch.join("missing.txt").display(),
                work_scratch.display(),
            ),
        )?;

        let clean = collect(&repo_canon, &work, &trace, &inputs, python, 3, &executed, &input_hashes)?;
        assert!(clean.reject_reasons.is_empty(), "{:?}", clean.reject_reasons);
        assert!(clean.uses_companion_exe);
        assert_eq!(
            clean.read_files.keys().cloned().collect::<Vec<_>>(),
            vec![
                "addon/A/Opaque.lua",
                "data",
                "data/guide.md",
                "data/read_first.txt",
                "data/stat_only.txt",
                "docs/zz_absent_open.md",
                "docs/zz_absent_stat.md",
            ]
        );
        assert_eq!(clean.read_files.get("data"), Some(&store::ObservedPath::Dir));
        assert_eq!(clean.read_files.get("docs/zz_absent_stat.md"), Some(&store::ObservedPath::Absent));
        assert_eq!(clean.read_files.get("docs/zz_absent_open.md"), Some(&store::ObservedPath::Absent));
        assert_eq!(
            clean.read_dirs.keys().cloned().collect::<Vec<_>>(),
            vec!["data", "docs/zz_absent_dir"]
        );
        assert_eq!(clean.read_dirs.get("docs/zz_absent_dir"), Some(&store::missing_dir_digest()));
        assert_eq!(clean.external_files.len(), 4);
        assert_eq!(clean.external_dirs.len(), 2);

        // Scenario 2: Uninstrumented spawn (git.exe), extra unaccounted process, nondet, volatile.
        fs::write(trace.join("100.spawns"), "git.exe\n")?;
        fs::write(trace.join("100.nondet"), "os.clock\n")?;
        let dirty = collect(&repo_canon, &work, &trace, &inputs, python, 4, &executed, &input_hashes)?;
        assert_eq!(
            dirty.reject_reasons,
            BTreeSet::from([
                "nondet:os.clock".to_owned(),
                "unaccounted_processes:4>2".to_owned(),
                "uninstrumented_spawn:git.exe".to_owned(),
            ])
        );

        // Scenario 3: Companion exe detected solely via S (stat) without spawning it.
        let s_only_trace = work.join("trace_s");
        let s_only_inputs = s_only_trace.join("inputs");
        fs::create_dir_all(&s_only_inputs)?;
        fs::write(
            s_only_inputs.join("100.txt"),
            "P\t1\t100 1\tstart\nS\t2\tS:\\repo\\target\\debug\\wow-companion.exe\tmissing\n",
        )?;
        let s_comp = collect(&repo_canon, &work, &s_only_trace, &s_only_inputs, python, 1, &executed, &input_hashes)?;
        assert!(s_comp.reject_reasons.is_empty());
        assert!(s_comp.uses_companion_exe);
        assert!(s_comp.read_files.is_empty() && s_comp.external_files.is_empty());

        // Exercise `is_python_exe` across canonicalization, case folding, basename match, and negatives.
        let py_cases = [
            is_python_exe(&py_real, &py_real),
            is_python_exe(&base.join("pybin/../pybin/python.exe"), &py_real),
            is_python_exe(Path::new(r"c:\python\PYTHON.EXE"), python),
            is_python_exe(Path::new(r"D:\venv\Scripts\python.exe"), python),
            is_python_exe(Path::new(r"C:\Python\pythonw.exe"), python),
            is_python_exe(Path::new("git.exe"), python),
            is_python_exe(Path::new(""), python),
        ];
        assert_eq!(py_cases, [true, true, true, true, false, false, false]);

        // Exercise `parse_hits` (dedup, sort, player-only skip, and error guards).
        let hits_dir = work.join("hits_ok");
        fs::create_dir_all(&hits_dir)?;
        let mut raw_hits = Vec::new();
        for id in [2u32, 1, 2, 3] {
            raw_hits.extend_from_slice(&id.to_le_bytes());
        }
        fs::write(hits_dir.join("100.hits"), &raw_hits)?;
        let prepared = bytecode::Prepared {
            size: 3,
            hashes: BTreeMap::from([("addon/A/Exec.lua".into(), bytecode::source_hash("local x = 1\n"))]),
            line_map: vec![
                (String::new(), 0, 0),
                ("addon/A/Exec.lua".into(), 0, 1),
                ("addon/A/Exec.lua".into(), 1, 5),
                (String::new(), 0, 1),
            ],
        };
        let parsed_hits = super::super::parse_hits(&hits_dir, &prepared)?;
        assert_eq!(parsed_hits["addon/A/Exec.lua"].hits, vec![(0, 1), (1, 5)]);
        let mut parse_errs = Vec::new();
        for (name, bytes) in [
            ("trunc", vec![1u8, 2, 3]),
            ("zero", 0u32.to_le_bytes().to_vec()),
            ("oob", 4u32.to_le_bytes().to_vec()),
        ] {
            let err_dir = work.join(format!("hits_{name}"));
            fs::create_dir_all(&err_dir)?;
            fs::write(err_dir.join("100.hits"), bytes)?;
            let is_err = super::super::parse_hits(&err_dir, &prepared).is_err();
            assert!(is_err, "parse_hits should reject {name}");
            parse_errs.push(u8::from(is_err));
        }

        // Build deterministic semantic contract fingerprint (path-independent).
        let mut h = blake3::Hasher::new();
        h.update(&RECORDING_VERSION.to_le_bytes());
        h.update(&store::version_key());
        for f in super::super::OBSERVER_FILES {
            h.update(b"OF");
            h.update(f.as_bytes());
        }
        let hash_obs = |h: &mut blake3::Hasher, obs: store::ObservedPath| match obs {
            store::ObservedPath::File(d) => {
                h.update(b"F");
                h.update(&d);
            }
            store::ObservedPath::Dir => {
                h.update(b"D");
            }
            store::ObservedPath::Absent => {
                h.update(b"A");
            }
        };
        for (k, v) in &clean.read_files {
            h.update(b"RF");
            h.update(k.as_bytes());
            hash_obs(&mut h, *v);
        }
        for (k, v) in &clean.read_dirs {
            h.update(b"RD");
            h.update(k.as_bytes());
            h.update(v);
        }
        h.update(&store::hash_dir_entries(&[
            ("b.txt".into(), false),
            ("sub".into(), true),
            ("b.txt".into(), false),
        ]));
        let mut ext_files_norm: Vec<(String, store::ObservedPath)> = clean
            .external_files
            .iter()
            .map(|(k, v)| {
                let rel = k
                    .strip_prefix(repo_canon.to_string_lossy().as_ref())
                    .map(|s| format!("repo{}", s.replace('\\', "/")))
                    .or_else(|| {
                        k.strip_prefix(ext_canon.to_string_lossy().as_ref())
                            .map(|s| format!("ext{}", s.replace('\\', "/")))
                    })
                    .unwrap_or_else(|| k.replace('\\', "/"));
                (rel, *v)
            })
            .collect();
        ext_files_norm.sort_unstable_by(|a, b| a.0.cmp(&b.0));
        for (rel, v) in ext_files_norm {
            h.update(b"EF");
            h.update(rel.as_bytes());
            hash_obs(&mut h, v);
        }
        let mut ext_dirs_norm: Vec<(String, store::Digest)> = clean
            .external_dirs
            .iter()
            .map(|(k, v)| {
                let rel = k
                    .strip_prefix(repo_canon.to_string_lossy().as_ref())
                    .map(|s| format!("repo{}", s.replace('\\', "/")))
                    .or_else(|| {
                        k.strip_prefix(ext_canon.to_string_lossy().as_ref())
                            .map(|s| format!("ext{}", s.replace('\\', "/")))
                    })
                    .unwrap_or_else(|| k.replace('\\', "/"));
                (rel, *v)
            })
            .collect();
        ext_dirs_norm.sort_unstable();
        for (rel, v) in ext_dirs_norm {
            h.update(b"ED");
            h.update(rel.as_bytes());
            h.update(&v);
        }
        h.update(&[u8::from(clean.uses_companion_exe), u8::from(s_comp.uses_companion_exe)]);
        h.update(&py_cases.map(u8::from));
        h.update(&bincode::serialize(&parsed_hits)?);
        h.update(&parse_errs);
        for r in &dirty.reject_reasons {
            h.update(b"RJ");
            h.update(r.as_bytes());
        }
        // Bytecode normalization and prototype/line-tagging contract.
        assert_eq!(
            bytecode::source_hash("\u{feff}local x = 1\n"),
            bytecode::source_hash("local x = 1\n")
        );
        h.update(&bytecode::source_hash("\u{feff}local x = 1\n"));
        let protos = bytecode::prototypes(
            "-- header\nlocal a, b = function() return 1 end, function() return 2 end\nreturn b()\n",
        )?;
        h.update(&bincode::serialize(&protos)?);
        // StoredSuite wire serialization contract.
        let canonical_recorded = StoredSuite::Recorded(SuiteCoverage {
            id: "test_contract.py".into(),
            executed,
            read_files: clean.read_files,
            read_dirs: clean.read_dirs,
            external_files: BTreeMap::from([("<ext>".into(), store::ObservedPath::File([1u8; 32]))]),
            external_dirs: BTreeMap::from([("<extdir>".into(), [2u8; 32])]),
            input_hashes: input_hashes.clone(),
            uses_companion_exe: true,
            wall_ms: 42.0,
        });
        let canonical_static = StoredSuite::StaticOnly {
            id: "test_static.py".into(),
            reasons: dirty.reject_reasons.into_iter().collect(),
            input_hashes,
        };
        h.update(&bincode::serialize(&canonical_recorded)?);
        h.update(&bincode::serialize(&canonical_static)?);
        let digest = h.finalize().to_hex().to_string();

        let _ = fs::remove_dir_all(&base);
        let _ = fs::remove_dir_all(&tmp_probe);
        assert_eq!(
            digest, OBSERVER_CONTRACT_DIGEST,
            "Observer behaviour or recording format changed! Bump store::RECORDING_VERSION and update OBSERVER_CONTRACT_DIGEST to {digest}"
        );
        Ok(())
    }
}
