//! Per-suite derived coverage cache under `target/wc-dev/coverage-suites/`.
//! Every entry is authenticated with a BLAKE3 keyed MAC bound to `wc-dev`'s own binary
//! digest, the suite ID, and its deterministic seeds. No timestamps participate.
//! Linked worktrees may read the main checkout's cache read-only; writes stay local.
use super::bytecode;
use crate::{memo, source, verify::suites};
use anyhow::Result;
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    fs,
    path::{Path, PathBuf},
    sync::atomic::{AtomicUsize, Ordering},
};

pub(crate) type Digest = [u8; 32];

const SUBDIR: &str = "target/wc-dev/coverage-suites";
const SCHEMA_TAG: &[u8] = b"wc-dev-coverage-suite-v1\0";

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
    /// Executed addon Lua files (`addon/.../*.lua`) -> recording hash + executed `(proto, line)` pairs.
    pub executed: BTreeMap<String, ExecutedFile>,
    /// Repo-relative files opened for reading outside pure covered Lua execution
    /// (data files, docs, `.toc` manifests, raw-text or mutated addon `.lua` reads) -> raw bytes BLAKE3.
    pub read_files: BTreeMap<String, Digest>,
    /// Static suite inputs hashed for staleness detection (transitive Python imports,
    /// coverage observer files, simulator sources/TOCs when applicable) -> raw bytes BLAKE3.
    pub input_hashes: BTreeMap<String, Digest>,
    /// Recorded wall-clock time in ms (for reporting only; never used for selection).
    pub wall_ms: f64,
}

fn entry_name(id: &str) -> String {
    blake3::hash(id.as_bytes()).to_hex().to_string()
}

fn entry_key(binary: &Digest, id: &str) -> Digest {
    let mut hasher = blake3::Hasher::new_keyed(binary);
    hasher.update(SCHEMA_TAG);
    hasher.update(id.as_bytes());
    for seed in suites::seeds(id) {
        hasher.update(b"\0");
        hasher.update(seed.as_bytes());
    }
    *hasher.finalize().as_bytes()
}

fn read_at(dir: &Path, binary: &Digest, id: &str) -> Option<SuiteCoverage> {
    let bytes = fs::read(dir.join(entry_name(id))).ok()?;
    let (tag, body) = bytes.split_at_checked(32)?;
    let key = entry_key(binary, id);
    if tag != blake3::keyed_hash(&key, body).as_bytes() {
        return None;
    }
    let record: SuiteCoverage = bincode::deserialize(body).ok()?;
    (record.id == id).then_some(record)
}

fn write_at(dir: &Path, binary: &Digest, record: &SuiteCoverage) -> Result<()> {
    static SEQ: AtomicUsize = AtomicUsize::new(0);
    let body = bincode::serialize(record)?;
    let key = entry_key(binary, &record.id);
    let tag = blake3::keyed_hash(&key, &body);
    fs::create_dir_all(dir)?;
    let name = entry_name(&record.id);
    let tmp = dir.join(format!(
        "{name}.{}.{}.tmp",
        std::process::id(),
        SEQ.fetch_add(1, Ordering::Relaxed)
    ));
    let mut payload = Vec::with_capacity(32 + body.len());
    payload.extend_from_slice(tag.as_bytes());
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
    let binary = memo::binary()?;
    read_at(Path::new(SUBDIR), &binary, id)
}

pub(crate) fn save(record: &SuiteCoverage) -> Result<()> {
    let Some(binary) = memo::binary() else {
        return Ok(());
    };
    write_at(Path::new(SUBDIR), &binary, record)
}

pub(crate) fn load_all(suite_ids: &[String]) -> BTreeMap<String, SuiteCoverage> {
    let Some(binary) = memo::binary() else {
        return BTreeMap::new();
    };
    let dirs = search_dirs();
    suite_ids
        .par_iter()
        .filter_map(|id| {
            let rec = dirs.iter().find_map(|dir| read_at(dir, &binary, id))?;
            Some((id.clone(), rec))
        })
        .collect()
}

pub(crate) fn hash_raw_file(path: &Path) -> Result<Digest> {
    let mut hasher = blake3::Hasher::new();
    hasher.update_reader(fs::File::open(path)?)?;
    Ok(*hasher.finalize().as_bytes())
}

/// True iff every static input, every executed addon Lua file, and every read file matches
/// the exact content hash present on disk right now.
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
    record
        .read_files
        .par_iter()
        .all(|(path, hash)| hash_raw_file(Path::new(path)).is_ok_and(|now| now == *hash))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn authenticated_roundtrip_and_tamper_rejection() -> Result<()> {
        let dir = std::env::temp_dir().join(format!("wc-dev-cov-store-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let bin_a: Digest = *blake3::hash(b"binary-a").as_bytes();
        let bin_b: Digest = *blake3::hash(b"binary-b").as_bytes();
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
            input_hashes: BTreeMap::from([("tools/test_sample.py".into(), [9u8; 32])]),
            wall_ms: 123.5,
        };
        write_at(&dir, &bin_a, &rec)?;
        assert_eq!(read_at(&dir, &bin_a, "test_sample.py"), Some(rec.clone()));
        assert_eq!(read_at(&dir, &bin_b, "test_sample.py"), None);
        assert_eq!(read_at(&dir, &bin_a, "test_other.py"), None);

        // Corrupt a single payload byte: MAC verification must reject it.
        let file = dir.join(entry_name("test_sample.py"));
        let mut bytes = fs::read(&file)?;
        *bytes.last_mut().unwrap() ^= 1;
        fs::write(&file, bytes)?;
        assert_eq!(read_at(&dir, &bin_a, "test_sample.py"), None);

        fs::remove_dir_all(&dir)?;
        Ok(())
    }

    #[test]
    fn freshness_detects_executed_read_and_input_changes() -> Result<()> {
        let dir = std::env::temp_dir().join(format!("wc-dev-cov-fresh-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir)?;
        let lua_path = dir.join("X.lua");
        let data_path = dir.join("data.txt");
        fs::write(&lua_path, "local x = 1\n")?;
        fs::write(&data_path, "v1")?;

        let lua_key = lua_path.to_string_lossy().into_owned();
        let data_key = data_path.to_string_lossy().into_owned();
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
            input_hashes: inputs.clone(),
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

        // Changing an executed Lua file invalidates.
        fs::write(&lua_path, "local x = 2\n")?;
        assert!(!is_fresh(&rec, &inputs));

        fs::remove_dir_all(&dir)?;
        Ok(())
    }
}
