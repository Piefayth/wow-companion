//! Per-suite derived coverage cache under `target/wc-dev/coverage-suites/`.
//! Each entry is bound by a BLAKE3 version key and integrity checksum covering only the
//! recording format and observer definitions (not the whole `wc-dev` binary), the suite ID,
//! and its deterministic seeds. No timestamps participate.
//! Linked worktrees may read the main checkout's cache read-only; writes stay local.
use super::bytecode;
use crate::{source, verify::suites};
use anyhow::Result;
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    fs,
    path::{Path, PathBuf},
    sync::{
        LazyLock,
        atomic::{AtomicUsize, Ordering},
    },
};

pub(crate) type Digest = [u8; 32];

const SUBDIR: &str = "target/wc-dev/coverage-suites";
const SCHEMA_TAG: &[u8] = b"wc-dev-coverage-suite-v2\0";
const MISSING_DIR_TAG: &[u8] = b"wc-dev-missing-dir\0";

/// Version key covering only what defines the recording format and C/Rust observer,
/// so rebuilding `wc-dev` for unrelated changes does not discard recordings.
static VERSION_KEY: LazyLock<Digest> = LazyLock::new(|| {
    let mut hasher = blake3::Hasher::new();
    hasher.update(SCHEMA_TAG);
    for (name, bytes) in [
        ("store.rs", include_bytes!("store.rs").as_slice()),
        ("bytecode.rs", include_bytes!("bytecode.rs").as_slice()),
        ("line_hook.rs", include_bytes!("../../examples/line_hook.rs").as_slice()),
    ] {
        hasher.update(name.as_bytes());
        hasher.update(b"\0");
        hasher.update(&(bytes.len() as u64).to_le_bytes());
        hasher.update(bytes);
    }
    *hasher.finalize().as_bytes()
});

pub(crate) fn version_key() -> Digest {
    *VERSION_KEY
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Eq)]
pub(crate) struct ExecutedFile {
    /// BLAKE3 of normalized (LF, BOM-stripped) Lua source at recording time.
    pub hash: Digest,
    /// Sorted, deduplicated `(proto_index, line)` pairs executed by this suite.
    pub hits: Vec<(u32, u32)>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub(crate) struct SuiteCoverage {
    /// Suite ID relative to `tools/` (e.g. `test_agent_panel.py`, `nav/test_terrain.py`).
    pub id: String,
    /// Executed addon Lua files (`addon/*/*.lua`) -> recording hash + executed `(proto, line)` pairs.
    pub executed: BTreeMap<String, ExecutedFile>,
    /// Repo-relative tracked/in-repo files opened for reading outside pure covered Lua execution
    /// (data files, docs, textures, fonts, raw-text or mutated addon `.lua` reads) -> raw bytes BLAKE3.
    pub read_files: BTreeMap<String, Digest>,
    /// Repo-relative directories listed/walked (`os.listdir`, `os.scandir`, `wowsim-core` `read_dir`)
    /// -> BLAKE3 digest of sorted `(entry_name, is_dir)` pairs.
    pub read_dirs: BTreeMap<String, Digest>,
    /// Out-of-repo files read (e.g. `docs/wow-ui-source`, `player/`, offline UI cache, system fonts)
    /// keyed by canonical path -> raw bytes BLAKE3.
    pub external_files: BTreeMap<String, Digest>,
    /// Out-of-repo directories listed/walked keyed by canonical path -> listing BLAKE3.
    pub external_dirs: BTreeMap<String, Digest>,
    /// Static suite inputs hashed for staleness detection (transitive Python imports,
    /// observer scripts, simulator sources/TOCs when applicable) -> raw bytes BLAKE3.
    pub input_hashes: BTreeMap<String, Digest>,
    /// True if the suite launched or probed `wow-companion.exe` (routed via the Rust crate graph).
    pub uses_companion_exe: bool,
    /// Recorded wall-clock time in ms (for reporting only; never used for selection).
    pub wall_ms: f64,
}

fn entry_name(id: &str) -> String {
    blake3::hash(id.as_bytes()).to_hex().to_string()
}

fn entry_version_key(version: &Digest, id: &str) -> Digest {
    let mut hasher = blake3::Hasher::new();
    hasher.update(SCHEMA_TAG);
    hasher.update(version);
    hasher.update(id.as_bytes());
    for seed in suites::seeds(id) {
        hasher.update(b"\0");
        hasher.update(seed.as_bytes());
    }
    *hasher.finalize().as_bytes()
}

fn entry_checksum(key: &Digest, body: &[u8]) -> Digest {
    let mut hasher = blake3::Hasher::new();
    hasher.update(key);
    hasher.update(body);
    *hasher.finalize().as_bytes()
}

fn read_at(dir: &Path, version: &Digest, id: &str) -> Option<SuiteCoverage> {
    let bytes = fs::read(dir.join(entry_name(id))).ok()?;
    let (checksum, body) = bytes.split_at_checked(32)?;
    let key = entry_version_key(version, id);
    if checksum != entry_checksum(&key, body) {
        return None;
    }
    let record: SuiteCoverage = bincode::deserialize(body).ok()?;
    (record.id == id).then_some(record)
}

fn write_at(dir: &Path, version: &Digest, record: &SuiteCoverage) -> Result<()> {
    static SEQ: AtomicUsize = AtomicUsize::new(0);
    let body = bincode::serialize(record)?;
    let key = entry_version_key(version, &record.id);
    let checksum = entry_checksum(&key, &body);
    fs::create_dir_all(dir)?;
    let name = entry_name(&record.id);
    let tmp = dir.join(format!(
        "{name}.{}.{}.tmp",
        std::process::id(),
        SEQ.fetch_add(1, Ordering::Relaxed)
    ));
    let mut payload = Vec::with_capacity(32 + body.len());
    payload.extend_from_slice(&checksum);
    payload.extend_from_slice(&body);
    if let Err(e) = fs::write(&tmp, &payload).and_then(|_| fs::rename(&tmp, dir.join(&name))) {
        let _ = fs::remove_file(&tmp);
        return Err(e.into());
    }
    Ok(())
}

/// Search order: local checkout's `target/wc-dev/coverage-suites`, then (read-only) the
/// main checkout's cache when running from a linked git worktree.
fn search_dirs() -> Vec<PathBuf> {
    let mut dirs = vec![PathBuf::from(SUBDIR)];
    if let Ok(main_root) = source::checkout() {
        if !main_root.as_os_str().is_empty() {
            let main_dir = main_root.join(SUBDIR);
            if main_dir.is_dir() {
                dirs.push(main_dir);
            }
        }
    }
    dirs
}

pub(crate) fn load_local(id: &str) -> Option<SuiteCoverage> {
    let version = version_key();
    read_at(Path::new(SUBDIR), &version, id)
}

pub(crate) fn save(record: &SuiteCoverage) -> Result<()> {
    let version = version_key();
    write_at(Path::new(SUBDIR), &version, record)
}

pub(crate) fn remove_local(id: &str) {
    let _ = fs::remove_file(Path::new(SUBDIR).join(entry_name(id)));
}

pub(crate) fn load_all(suite_ids: &[String]) -> BTreeMap<String, SuiteCoverage> {
    let version = version_key();
    let dirs = search_dirs();
    suite_ids
        .par_iter()
        .filter_map(|id| {
            let rec = dirs.iter().find_map(|dir| read_at(dir, &version, id))?;
            Some((id.clone(), rec))
        })
        .collect()
}

pub(crate) fn hash_raw_file(path: &Path) -> Result<Digest> {
    let mut hasher = blake3::Hasher::new();
    hasher.update_reader(fs::File::open(path)?)?;
    Ok(*hasher.finalize().as_bytes())
}

pub(crate) fn hash_dir_entries(entries: &[(String, bool)]) -> Digest {
    let mut sorted = entries.to_vec();
    sorted.sort_unstable();
    sorted.dedup();
    let mut hasher = blake3::Hasher::new();
    for (name, is_dir) in sorted {
        hasher.update(name.as_bytes());
        hasher.update(&[0, u8::from(is_dir)]);
    }
    *hasher.finalize().as_bytes()
}

pub(crate) fn read_dir_entries(path: &Path) -> Result<Option<Vec<(String, bool)>>> {
    let read = match fs::read_dir(path) {
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        other => other?,
    };
    let mut entries = Vec::new();
    for item in read {
        let item = item?;
        let name = item.file_name().to_string_lossy().into_owned();
        let ty = item.file_type()?;
        let is_dir = ty.is_dir() || (ty.is_symlink() && item.path().is_dir());
        entries.push((name, is_dir));
    }
    Ok(Some(entries))
}

pub(crate) fn hash_dir(path: &Path) -> Result<Digest> {
    match read_dir_entries(path)? {
        Some(entries) => Ok(hash_dir_entries(&entries)),
        None => Ok(*blake3::hash(MISSING_DIR_TAG).as_bytes()),
    }
}

/// True iff every static input, executed Lua file, read file, listed directory, and
/// out-of-repo input matches what is on disk right now.
pub(crate) fn is_fresh(record: &SuiteCoverage, current_inputs: &BTreeMap<String, Digest>) -> bool {
    if record.input_hashes != *current_inputs {
        return false;
    }
    let exec_ok = record.executed.par_iter().all(|(path, file)| {
        source::read(path).is_ok_and(|text| bytecode::source_hash(&text) == file.hash)
    });
    if !exec_ok {
        return false;
    }
    let files_ok = record
        .read_files
        .par_iter()
        .chain(record.external_files.par_iter())
        .all(|(path, hash)| hash_raw_file(Path::new(path)).is_ok_and(|now| now == *hash));
    if !files_ok {
        return false;
    }
    record
        .read_dirs
        .par_iter()
        .chain(record.external_dirs.par_iter())
        .all(|(path, hash)| {
            let p = if path.is_empty() { Path::new(".") } else { Path::new(path) };
            hash_dir(p).is_ok_and(|now| now == *hash)
        })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn version_key_roundtrip_and_corruption_rejection() -> Result<()> {
        let dir = std::env::temp_dir().join(format!("wc-dev-cov-store-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let ver_a: Digest = *blake3::hash(b"observer-v1").as_bytes();
        let ver_b: Digest = *blake3::hash(b"observer-v2").as_bytes();
        let rec = SuiteCoverage {
            id: "test_sample.py".into(),
            executed: BTreeMap::from([(
                "addon/A/X.lua".into(),
                ExecutedFile {
                    hash: [7u8; 32],
                    hits: vec![(0, 1), (1, 5)],
                },
            )]),
            read_files: BTreeMap::from([("docs/guide.md".into(), [3u8; 32])]),
            read_dirs: BTreeMap::from([("tools/channel_traces".into(), [4u8; 32])]),
            external_files: BTreeMap::from([(r"C:\ext\file.lua".into(), [5u8; 32])]),
            external_dirs: BTreeMap::from([(r"C:\ext".into(), [6u8; 32])]),
            input_hashes: BTreeMap::from([("tools/test_sample.py".into(), [9u8; 32])]),
            uses_companion_exe: false,
            wall_ms: 123.5,
        };
        write_at(&dir, &ver_a, &rec)?;
        assert_eq!(read_at(&dir, &ver_a, "test_sample.py"), Some(rec.clone()));
        assert_eq!(read_at(&dir, &ver_b, "test_sample.py"), None);
        assert_eq!(read_at(&dir, &ver_a, "test_other.py"), None);

        // Corrupt a single payload byte: integrity checksum must reject it.
        let file = dir.join(entry_name("test_sample.py"));
        let mut bytes = fs::read(&file)?;
        *bytes.last_mut().unwrap() ^= 1;
        fs::write(&file, bytes)?;
        assert_eq!(read_at(&dir, &ver_a, "test_sample.py"), None);

        fs::remove_dir_all(&dir)?;
        Ok(())
    }

    #[test]
    fn freshness_detects_executed_read_dir_external_and_input_changes() -> Result<()> {
        let dir = std::env::temp_dir().join(format!("wc-dev-cov-fresh-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let walked = dir.join("walked");
        let ext_dir = dir.join("ext");
        fs::create_dir_all(&walked)?;
        fs::create_dir_all(&ext_dir)?;
        let lua_path = dir.join("X.lua");
        let data_path = dir.join("data.txt");
        let ext_file = ext_dir.join("outside.lua");
        fs::write(&lua_path, "local x = 1\n")?;
        fs::write(&data_path, "v1")?;
        fs::write(walked.join("a.json"), "{}")?;
        fs::write(&ext_file, "return 1\n")?;

        let lua_key = lua_path.to_string_lossy().into_owned();
        let data_key = data_path.to_string_lossy().into_owned();
        let walked_key = walked.to_string_lossy().into_owned();
        let ext_file_key = ext_file.to_string_lossy().into_owned();
        let ext_dir_key = ext_dir.to_string_lossy().into_owned();
        let inputs = BTreeMap::from([("tools/test_a.py".into(), [1u8; 32])]);
        let rec = SuiteCoverage {
            id: "test_a.py".into(),
            executed: BTreeMap::from([(
                lua_key.clone(),
                ExecutedFile {
                    hash: bytecode::source_hash("local x = 1\n"),
                    hits: vec![(0, 1)],
                },
            )]),
            read_files: BTreeMap::from([(data_key.clone(), hash_raw_file(&data_path)?)]),
            read_dirs: BTreeMap::from([(walked_key.clone(), hash_dir(&walked)?)]),
            external_files: BTreeMap::from([(ext_file_key.clone(), hash_raw_file(&ext_file)?)]),
            external_dirs: BTreeMap::from([(ext_dir_key.clone(), hash_dir(&ext_dir)?)]),
            input_hashes: inputs.clone(),
            uses_companion_exe: false,
            wall_ms: 10.0,
        };
        assert!(is_fresh(&rec, &inputs));

        // Changing static input hashes invalidates.
        let inputs2 = BTreeMap::from([("tools/test_a.py".into(), [2u8; 32])]);
        assert!(!is_fresh(&rec, &inputs2));

        // Changing a read data file invalidates.
        fs::write(&data_path, "v2")?;
        assert!(!is_fresh(&rec, &inputs));
        fs::write(&data_path, "v1")?;
        assert!(is_fresh(&rec, &inputs));

        // Adding a new file to a walked directory invalidates.
        fs::write(walked.join("b.json"), "{}")?;
        assert!(!is_fresh(&rec, &inputs));
        fs::remove_file(walked.join("b.json"))?;
        assert!(is_fresh(&rec, &inputs));

        // Changing an out-of-repo file invalidates.
        fs::write(&ext_file, "return 2\n")?;
        assert!(!is_fresh(&rec, &inputs));
        fs::write(&ext_file, "return 1\n")?;
        assert!(is_fresh(&rec, &inputs));

        // Changing an executed Lua file invalidates.
        fs::write(&lua_path, "local x = 2\n")?;
        assert!(!is_fresh(&rec, &inputs));

        fs::remove_dir_all(&dir)?;
        Ok(())
    }
}
