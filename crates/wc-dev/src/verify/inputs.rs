//! Reduce the timestamped Python audit stream, then hash files in parallel.
//! Missing records or inconsistent observations can never produce a reusable pass.
use anyhow::{Context, Result, bail, ensure};
use rayon::prelude::*;
use sha1::{Digest, Sha1};
use std::{
    collections::{BTreeMap, HashMap, HashSet},
    env,
    fs,
    path::Path,
    time::UNIX_EPOCH,
};
use windows_sys::Win32::System::Registry::{RRF_NOEXPAND, RRF_RT_ANY, RegGetValueW};

pub type Inputs = BTreeMap<String, String>;
pub type Environment = BTreeMap<String, String>;

/// Scheduling only, and different every run (CPU tickets, jobservers, a card's priority): a
/// result never depends on them, so they are kept out of what a cached result is keyed on, both
/// verify's environment and what a check is recorded reading.
fn scheduling(key: &str) -> bool {
    let key = key.to_uppercase();
    key.starts_with("WC_TICKETS_") || ["CARGO_MAKEFLAGS", "MAKEFLAGS", "MFLAGS"].contains(&key.as_str())
}

pub fn environment() -> Result<Environment> {
    // Skip Windows per-drive CWD pseudo-variables (`=C:`, `=S:`) which Python's os.environ omits.
    let mut vars: Environment = env::vars()
        .filter(|(k, _)| !k.starts_with('='))
        .map(|(k, v)| (k.to_uppercase(), v))
        .collect();
    for key in ["WOW_COMPANION_SOURCE_EXE", "WOW_COMPANION_WATCH_SOURCE", "WC_INPUTS"] {
        vars.remove(key);
    }
    vars.retain(|k, _| !scheduling(k));
    vars.insert("WC_TEST_WORKERS".into(), "1".into());
    // Every check runs the companion verify built for tests, never one the shell names.
    let companion = std::path::absolute(crate::suites::COMPANION.path)?;
    vars.insert(crate::suites::COMPANION.var.into(), companion.to_string_lossy().into_owned());
    // Python checks load the prepared library instead of each building it in an unrecorded process.
    let clock = crate::clock::library()?;
    vars.insert(crate::clock::VAR.into(), clock.to_string_lossy().into_owned());
    Ok(vars)
}

fn stat(path: &str) -> Result<String> {
    match fs::metadata(path) {
        Ok(meta) if meta.is_dir() => Ok("dir".into()),
        Ok(meta) => Ok(format!(
            "{} {}",
            meta.len(),
            meta.modified()?.duration_since(UNIX_EPOCH)?.as_nanos()
        )),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok("missing".into()),
        Err(e) => Err(e.into()),
    }
}

fn hash(path: &str) -> Result<String> {
    let mut hasher = blake3::Hasher::new();
    match fs::File::open(path) {
        Ok(file) => Ok(hasher.update_reader(file)?.finalize().to_string()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok("missing".into()),
        Err(e) => Err(e.into()),
    }
}

fn digest(bytes: impl AsRef<[u8]>) -> String {
    use std::fmt::Write;
    let mut out = String::with_capacity(40);
    for byte in Sha1::digest(bytes) {
        write!(out, "{byte:02x}").unwrap();
    }
    out
}

fn registry(key: &str) -> Result<String> {
    let mut fields = key.splitn(3, '|');
    let root: isize = fields.next().unwrap().parse()?;
    let wide = |s: &str| s.encode_utf16().chain([0]).collect::<Vec<_>>();
    let path = wide(fields.next().context("registry path")?);
    let name = wide(fields.next().context("registry name")?);
    let mut kind = 0u32;
    let mut bytes = 0;
    let mut data = Vec::<u8>::new();
    for _ in 0..2 {
        // SAFETY: the strings are NUL-terminated. First ask for the buffer size,
        // then supply that many bytes. A concurrent resize invalidates the entry.
        let status = unsafe {
            RegGetValueW(
                root as _,
                path.as_ptr(),
                name.as_ptr(),
                RRF_RT_ANY | RRF_NOEXPAND,
                &mut kind,
                if data.is_empty() {
                    std::ptr::null_mut()
                } else {
                    data[4..].as_mut_ptr().cast()
                },
                &mut bytes,
            )
        };
        if status == 2 {
            return Ok("missing".into());
        }
        ensure!(status == 0, "registry error {status}");
        data.resize(4 + bytes as usize, 0);
    }
    data[..4].copy_from_slice(&kind.to_le_bytes());
    Ok(digest(data))
}

fn listing(dir: &str, name: Option<&str>) -> Result<String> {
    let mut entries = Vec::new();
    let read = match fs::read_dir(dir) {
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok("missing".into()),
        other => other?,
    };
    for item in read {
        let item = item?;
        let entry = item
            .file_name()
            .into_string()
            .map_err(|_| anyhow::anyhow!("non-Unicode path"))?;
        if name.is_none_or(|n| entry == n || entry.strip_prefix(n).is_some_and(|s| s.starts_with('.'))) {
            let ty = item.file_type()?;
            let dir = ty.is_dir() || (ty.is_symlink() && item.path().is_dir());
            entries.push(format!("{entry}\0{}", u8::from(dir)));
        }
    }
    entries.sort_unstable();
    Ok(digest(entries.concat()))
}

fn current(key: &str, env: &Environment) -> Result<String> {
    let (kind, what) = key.split_once(' ').context("invalid input")?;
    match kind {
        "F" => hash(what),
        "S" => stat(what),
        "D" => listing(what, None),
        "I" => {
            let (dir, name) = what.split_once('|').context("invalid lookup")?;
            listing(dir, Some(name))
        }
        "R" => registry(what),
        "E" => Ok(env.get(what).map_or_else(|| "missing".to_owned(), digest)),
        "E*" => Ok(digest(env.iter().map(|(k, v)| format!("{k}\0{v}\0")).collect::<String>())),
        _ => bail!("unknown input {key}"),
    }
}

pub fn unchanged(inputs: &Inputs, env: &Environment) -> bool {
    !inputs.is_empty()
        && inputs
            .par_iter()
            .all(|(key, value)| current(key, env).is_ok_and(|v| v == *value))
}

/// The inputs a check was recorded reading. `env` is the environment verify gave it (scheduling
/// variables aside, added on top), so its whole-environment digest is taken from that.
pub fn fingerprints(dir: &Path, processes: u32, env: &Environment) -> Result<Inputs> {
    let mut records = Vec::new();
    let mut parents = HashMap::new();
    for file in fs::read_dir(dir)? {
        let path = file?.path();
        let pid: u32 = path.file_stem().unwrap().to_str().context("pid")?.parse()?;
        for row in fs::read_to_string(path)?.lines() {
            let mut fields = row.splitn(4, '\t');
            let kind = fields.next().context("kind")?;
            let time: u64 = fields.next().context("time")?.parse()?;
            let what = fields.next().context("path")?;
            let value = fields.next().unwrap_or_default();
            match kind {
                "P" => {
                    let (id, parent) = what.split_once(' ').context("process")?;
                    ensure!(
                        value == "start"
                            && id.parse::<u32>()? == pid
                            && parents.insert(pid, parent.parse::<u32>()?).is_none(),
                        "unrecorded process {pid}"
                    );
                }
                "V" => bail!("{what}"),
                _ => records.push((time, kind.to_owned(), what.to_owned(), value.to_owned(), pid)),
            }
        }
    }
    ensure!(
        parents.len() == processes as usize,
        "unrecorded process ({} recorded of {processes})",
        parents.len()
    );
    records.sort_unstable();
    let mut written = HashMap::new();
    let mut set = HashMap::new();
    let mut out = Inputs::new();
    for (time, kind, what, value, pid) in records {
        match kind.as_str() {
            "W" => {
                written.entry(what).or_insert(time);
                continue;
            }
            "X" => {
                set.entry((pid, what)).or_insert(time);
                continue;
            }
            "F" | "S" | "D" | "I" => {
                let path = Path::new(what.split('|').next().unwrap());
                if path
                    .ancestors()
                    .any(|p| written.get(p.to_str().unwrap()).is_some_and(|t| *t < time))
                {
                    continue;
                }
            }
            "E" if scheduling(&what) => continue,
            "E" => {
                let mut p = pid;
                let mut lineage = HashSet::new();
                while let Some(&parent) = parents.get(&p) {
                    ensure!(lineage.insert(p), "cyclic process lineage");
                    p = parent;
                }
                if lineage
                    .into_iter()
                    .any(|id| set.get(&(id, what.clone())).is_some_and(|t| *t < time))
                {
                    continue;
                }
            }
            "E*" | "R" => (),
            _ => bail!("unknown record {kind}"),
        }
        let key = format!("{kind} {what}");
        let value = if kind == "E*" { current(&key, env)? } else { value.clone() };
        ensure!(
            out.insert(key, value.clone()).is_none_or(|old| old == value),
            "{what} changed while running"
        );
    }
    out.par_iter_mut().try_for_each(|(key, value)| -> Result<()> {
        if let Some(path) = key.strip_prefix("F ") {
            ensure!(stat(path)? == *value, "{path} changed while running");
            *value = hash(path)?;
        }
        Ok(())
    })?;
    ensure!(!out.is_empty(), "no recorded inputs");
    Ok(out)
}
