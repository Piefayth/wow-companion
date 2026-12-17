//! Per-suite derived coverage cache under `target/wc-dev/coverage-suites/`.
//! Each entry is bound by an explicit semantic `RECORDING_VERSION` (enforced by the
//! observer behaviour contract test in `observe.rs`), the suite ID, and its seeds.
//! Linked worktrees may read the main checkout's cache read-only; writes stay local.
use super::bytecode;
use crate::{source, suites};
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
const SCHEMA_TAG: &[u8] = b"wc-dev-coverage-suite\0";
const MISSING_DIR_TAG: &[u8] = b"wc-dev-missing-dir\0";

const LINE_HOOK_SOURCE: &str = include_str!("../../examples/line_hook.rs");

/// Explicit semantic version of the recording format and observer rules.
/// Bump this whenever serialization, bytecode line tagging, or `observe.rs`
/// classification/spawn rules change (enforced by `observe::tests::observer_behaviour_contract_matches_recording_version`).
/// `line_hook.rs` is hashed directly into `VERSION_KEY` so any change to hit recording
/// automatically invalidates cached recordings.
pub(crate) const RECORDING_VERSION: u32 = 4;

static VERSION_KEY: LazyLock<Digest> = LazyLock::new(|| {
    let mut hasher = blake3::Hasher::new();
    hasher.update(SCHEMA_TAG);
    hasher.update(&RECORDING_VERSION.to_le_bytes());
    hasher.update(source::normalize(LINE_HOOK_SOURCE.to_owned()).as_bytes());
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

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum ObservedPath {
    /// Existing file -> BLAKE3 of its raw bytes.
    File(Digest),
    /// Existing directory (existence/type observed via stat; listing only via `read_dirs`).
    Dir,
    /// Path did not exist at recording time (observed via stat or failed open).
    Absent,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub(crate) struct SuiteCoverage {
    /// Suite ID relative to `tools/` (e.g. `test_agent_panel.py`).
    pub id: String,
    /// Executed addon Lua files (`addon/*/*.lua`) -> recording hash + executed `(proto, line)` pairs.
    pub executed: BTreeMap<String, ExecutedFile>,
    /// Repo-relative paths opened or stat'd outside pure covered Lua execution
    /// (existing files, stat'd directories, and absent paths).
    pub read_files: BTreeMap<String, ObservedPath>,
    /// Repo-relative directories listed/walked (`os.listdir`, `os.scandir`, `wowsim-core` `read_dir`)
    /// -> BLAKE3 digest of sorted `(entry_name, is_dir)` pairs (or `missing_dir_digest()` when absent).
    pub read_dirs: BTreeMap<String, Digest>,
    /// Out-of-repo paths opened or stat'd (e.g. `docs/wow-ui-source`, `player/`, offline UI cache,
    /// system fonts, or absent external probes) keyed by resolved path.
    pub external_files: BTreeMap<String, ObservedPath>,
    /// Out-of-repo directories listed/walked keyed by resolved path -> listing BLAKE3.
    pub external_dirs: BTreeMap<String, Digest>,
    /// Static suite inputs hashed for staleness detection (transitive Python imports,
    /// observer scripts, simulator sources/TOCs when applicable) -> raw bytes BLAKE3.
    pub input_hashes: BTreeMap<String, Digest>,
    /// True if the suite launched or probed `wow-companion.exe` (routed via the Rust crate graph).
    pub uses_companion_exe: bool,
    /// Recorded wall-clock time in ms (for reporting only; never used for selection).
    pub wall_ms: f64,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub(crate) enum StoredSuite {
    Recorded(SuiteCoverage),
    StaticOnly {
        id: String,
        reasons: Vec<String>,
        input_hashes: BTreeMap<String, Digest>,
    },
}

impl StoredSuite {
    pub(crate) fn id(&self) -> &str {
        match self {
            Self::Recorded(rec) => &rec.id,
            Self::StaticOnly { id, .. } => id,
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub(crate) enum LoadStatus {
    Loaded(StoredSuite),
    Missing,
    VersionMismatch,
    Corrupt,
}

fn entry_name(id: &str) -> String {
    blake3::hash(id.as_bytes()).to_hex().to_string()
}

fn entry_key(version: &Digest, id: &str) -> Digest {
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

pub(crate) fn read_at(dir: &Path, version: &Digest, id: &str) -> LoadStatus {
    let bytes = match fs::read(dir.join(entry_name(id))) {
        Ok(b) => b,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return LoadStatus::Missing,
        Err(_) => return LoadStatus::Corrupt,
    };
    let Some((file_ver, rest)) = bytes.split_at_checked(32) else {
        return LoadStatus::Corrupt;
    };
    if file_ver != version.as_slice() {
        return LoadStatus::VersionMismatch;
    }
    let Some((checksum, body)) = rest.split_at_checked(32) else {
        return LoadStatus::Corrupt;
    };
    let key = entry_key(version, id);
    if checksum != entry_checksum(&key, body) {
        return LoadStatus::Corrupt;
    }
    let Ok(entry) = bincode::deserialize::<StoredSuite>(body) else {
        return LoadStatus::Corrupt;
    };
    if entry.id() == id {
        LoadStatus::Loaded(entry)
    } else {
        LoadStatus::Corrupt
    }
}

pub(crate) fn write_at(dir: &Path, version: &Digest, entry: &StoredSuite) -> Result<()> {
    static SEQ: AtomicUsize = AtomicUsize::new(0);
    let body = bincode::serialize(entry)?;
    let key = entry_key(version, entry.id());
    let checksum = entry_checksum(&key, &body);
    fs::create_dir_all(dir)?;
    let name = entry_name(entry.id());
    let tmp = dir.join(format!(
        "{name}.{}.{}.tmp",
        std::process::id(),
        SEQ.fetch_add(1, Ordering::Relaxed)
    ));
    let mut payload = Vec::with_capacity(64 + body.len());
    payload.extend_from_slice(version);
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

pub(crate) fn load_local(id: &str) -> Option<StoredSuite> {
    let version = version_key();
    match read_at(Path::new(SUBDIR), &version, id) {
        LoadStatus::Loaded(entry) => Some(entry),
        _ => None,
    }
}

pub(crate) fn save(entry: &StoredSuite) -> Result<()> {
    let version = version_key();
    write_at(Path::new(SUBDIR), &version, entry)
}

pub(crate) fn load_all(suite_ids: &[String]) -> BTreeMap<String, LoadStatus> {
    let version = version_key();
    let dirs = search_dirs();
    suite_ids
        .par_iter()
        .map(|id| {
            let mut fallback = LoadStatus::Missing;
            for dir in &dirs {
                match read_at(dir, &version, id) {
                    LoadStatus::Loaded(entry) => return (id.clone(), LoadStatus::Loaded(entry)),
                    LoadStatus::Missing => {}
                    other => {
                        if fallback == LoadStatus::Missing {
                            fallback = other;
                        }
                    }
                }
            }
            (id.clone(), fallback)
        })
        .collect()
}

pub(crate) fn hash_raw_file(path: &Path) -> Result<Digest> {
    let mut hasher = blake3::Hasher::new();
    hasher.update_reader(fs::File::open(path)?)?;
    Ok(*hasher.finalize().as_bytes())
}

pub(crate) fn observe_path(path: &Path) -> Result<ObservedPath> {
    match fs::metadata(path) {
        Ok(meta) if meta.is_dir() => Ok(ObservedPath::Dir),
        Ok(_) => Ok(ObservedPath::File(hash_raw_file(path)?)),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(ObservedPath::Absent),
        Err(e) => Err(e.into()),
    }
}

pub(crate) fn missing_dir_digest() -> Digest {
    *blake3::hash(MISSING_DIR_TAG).as_bytes()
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
        None => Ok(missing_dir_digest()),
    }
}

/// True iff every static input, executed Lua file, observed path, listed directory, and
/// out-of-repo input matches what is on disk right now.
pub(crate) fn is_fresh(entry: &StoredSuite, current_inputs: &BTreeMap<String, Digest>) -> bool {
    match entry {
        StoredSuite::StaticOnly { input_hashes, .. } => input_hashes == current_inputs,
        StoredSuite::Recorded(record) => {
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
                .all(|(path, state)| {
                    let p = if path.is_empty() { Path::new(".") } else { Path::new(path) };
                    observe_path(p).is_ok_and(|now| now == *state)
                });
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
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn version_key_roundtrip_distinguishes_missing_mismatch_and_corruption() -> Result<()> {
        let dir = std::env::temp_dir().join(format!("wc-dev-cov-store-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let ver_a: Digest = *blake3::hash(b"observer-v1").as_bytes();
        let ver_b: Digest = *blake3::hash(b"observer-v2").as_bytes();
        let entry = StoredSuite::Recorded(SuiteCoverage {
            id: "test_sample.py".into(),
            executed: BTreeMap::from([(
                "addon/A/X.lua".into(),
                ExecutedFile {
                    hash: [7u8; 32],
                    hits: vec![(0, 1), (1, 5)],
                },
            )]),
            read_files: BTreeMap::from([
                ("docs/guide.md".into(), ObservedPath::File([3u8; 32])),
                ("docs/absent.md".into(), ObservedPath::Absent),
                ("docs".into(), ObservedPath::Dir),
            ]),
            read_dirs: BTreeMap::from([("tools/channel_traces".into(), [4u8; 32])]),
            external_files: BTreeMap::from([(r"C:\ext\file.lua".into(), ObservedPath::File([5u8; 32]))]),
            external_dirs: BTreeMap::from([(r"C:\ext".into(), [6u8; 32])]),
            input_hashes: BTreeMap::from([("tools/test_sample.py".into(), [9u8; 32])]),
            uses_companion_exe: false,
            wall_ms: 123.5,
        });
        write_at(&dir, &ver_a, &entry)?;
        assert_eq!(read_at(&dir, &ver_a, "test_sample.py"), LoadStatus::Loaded(entry.clone()));
        assert_eq!(read_at(&dir, &ver_b, "test_sample.py"), LoadStatus::VersionMismatch);
        assert_eq!(read_at(&dir, &ver_a, "test_other.py"), LoadStatus::Missing);

        // Corrupt a single payload byte: integrity checksum must report Corrupt.
        let file = dir.join(entry_name("test_sample.py"));
        let mut bytes = fs::read(&file)?;
        *bytes.last_mut().unwrap() ^= 1;
        fs::write(&file, bytes)?;
        assert_eq!(read_at(&dir, &ver_a, "test_sample.py"), LoadStatus::Corrupt);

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
        let absent_path = dir.join("absent.flag");
        let ext_file = ext_dir.join("outside.lua");
        fs::write(&lua_path, "local x = 1\n")?;
        fs::write(&data_path, "v1")?;
        fs::write(walked.join("a.json"), "{}")?;
        fs::write(&ext_file, "return 1\n")?;

        let lua_key = lua_path.to_string_lossy().into_owned();
        let data_key = data_path.to_string_lossy().into_owned();
        let absent_key = absent_path.to_string_lossy().into_owned();
        let walked_key = walked.to_string_lossy().into_owned();
        let ext_file_key = ext_file.to_string_lossy().into_owned();
        let ext_dir_key = ext_dir.to_string_lossy().into_owned();
        let inputs = BTreeMap::from([("tools/test_a.py".into(), [1u8; 32])]);
        let entry = StoredSuite::Recorded(SuiteCoverage {
            id: "test_a.py".into(),
            executed: BTreeMap::from([(
                lua_key.clone(),
                ExecutedFile {
                    hash: bytecode::source_hash("local x = 1\n"),
                    hits: vec![(0, 1)],
                },
            )]),
            read_files: BTreeMap::from([
                (data_key.clone(), observe_path(&data_path)?),
                (absent_key.clone(), observe_path(&absent_path)?),
                (walked_key.clone(), observe_path(&walked)?),
            ]),
            read_dirs: BTreeMap::from([(walked_key.clone(), hash_dir(&walked)?)]),
            external_files: BTreeMap::from([(ext_file_key.clone(), observe_path(&ext_file)?)]),
            external_dirs: BTreeMap::from([(ext_dir_key.clone(), hash_dir(&ext_dir)?)]),
            input_hashes: inputs.clone(),
            uses_companion_exe: false,
            wall_ms: 10.0,
        });
        assert!(is_fresh(&entry, &inputs));

        let inputs2 = BTreeMap::from([("tools/test_a.py".into(), [2u8; 32])]);
        assert!(!is_fresh(&entry, &inputs2));

        fs::write(&absent_path, "now present")?;
        assert!(!is_fresh(&entry, &inputs));
        fs::remove_file(&absent_path)?;
        assert!(is_fresh(&entry, &inputs));

        fs::write(&data_path, "v2")?;
        assert!(!is_fresh(&entry, &inputs));
        fs::write(&data_path, "v1")?;
        assert!(is_fresh(&entry, &inputs));

        fs::write(walked.join("b.json"), "{}")?;
        assert!(!is_fresh(&entry, &inputs));
        fs::remove_file(walked.join("b.json"))?;
        assert!(is_fresh(&entry, &inputs));

        fs::write(&ext_file, "return 2\n")?;
        assert!(!is_fresh(&entry, &inputs));
        fs::write(&ext_file, "return 1\n")?;
        assert!(is_fresh(&entry, &inputs));

        fs::write(&lua_path, "local x = 2\n")?;
        assert!(!is_fresh(&entry, &inputs));

        // StaticOnly entry freshness tracks input_hashes.
        let static_entry = StoredSuite::StaticOnly {
            id: "test_a.py".into(),
            reasons: vec!["uninstrumented_spawn:git.exe".into()],
            input_hashes: inputs.clone(),
        };
        assert!(is_fresh(&static_entry, &inputs));
        assert!(!is_fresh(&static_entry, &inputs2));

        fs::remove_dir_all(&dir)?;
        Ok(())
    }
}
