//! Reuse derived data only for the same executable and exact input bytes.
//! A partial or concurrent write is a miss. No timestamps participate.
use anyhow::Result;
use rayon::prelude::*;
use serde::{Serialize, de::DeserializeOwned};
use std::{
    fs,
    path::{Path, PathBuf},
    sync::LazyLock,
};

type Digest = [u8; 32];

static BINARY: LazyLock<Option<Digest>> = LazyLock::new(|| {
    let exe = fs::read(std::env::current_exe().ok()?).ok()?;
    Some(blake3::hash(&exe).into())
});

pub fn load<T: DeserializeOwned>(label: &str, key: &Digest) -> Option<T> {
    let bytes = fs::read(Path::new("target/wc-dev").join(label)).ok()?;
    let (tag, body) = bytes.split_at_checked(32)?;
    if tag != blake3::keyed_hash(key, body).as_bytes() {
        return None;
    }
    bincode::deserialize(body).ok()
}

pub fn save<T: Serialize>(label: &str, key: &Digest, value: &T) {
    let dir = Path::new("target/wc-dev");
    let Ok(body) = bincode::serialize(value) else { return };
    let tag = blake3::keyed_hash(key, &body);
    let tmp = dir.join(format!("{label}.{}", std::process::id()));
    if fs::create_dir_all(dir)
        .and_then(|_| fs::write(&tmp, [tag.as_bytes().as_slice(), &body].concat()))
        .and_then(|_| fs::rename(&tmp, dir.join(label)))
        .is_err()
    {
        let _ = fs::remove_file(tmp);
    }
}

pub fn batch<T: Serialize + DeserializeOwned>(
    label: &str,
    paths: Vec<PathBuf>,
    build: impl FnOnce(&[(PathBuf, String)]) -> Result<T>,
) -> Result<T> {
    let sources: Vec<_> = paths
        .into_par_iter()
        .map(|p| {
            let text = crate::source::read(&p)?;
            Ok((p, text))
        })
        .collect::<Result<_>>()?;
    let Some(binary) = *BINARY else { return build(&sources) };
    let hashes: Vec<_> = sources
        .par_iter()
        .map(|(p, text)| {
            let mut hash = blake3::Hasher::new();
            hash.update(p.as_os_str().as_encoded_bytes())
                .update(&[0])
                .update(text.as_bytes());
            hash.finalize()
        })
        .collect();
    let mut hash = blake3::Hasher::new_keyed(&binary);
    for h in hashes {
        hash.update(h.as_bytes());
    }
    let key = hash.finalize();
    if let Some(hit) = load(label, key.as_bytes()) {
        return Ok(hit);
    }
    let result = build(&sources)?;
    save(label, key.as_bytes(), &result);
    Ok(result)
}

pub fn binary() -> Option<Digest> {
    *BINARY
}
