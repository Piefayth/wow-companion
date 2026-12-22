//! The installer's atomic completion record, also read by the game.
use ring::digest;
use std::{fs, io, path::Path};

pub const LINK: &str = "WowCompanion_Link";
pub const BUILD_FILE: &str = "Build.lua";
pub const PREFIX: &str = "WowCompanion_Build = \"";
pub const INVENTORY: &str = "Install.json";

pub fn build_id(commit: &str, inventory: &[u8]) -> String {
    let mut hash = digest::Context::new(&digest::SHA256);
    hash.update(commit.as_bytes());
    hash.update(inventory);
    let hash = u64::from_be_bytes(hash.finish().as_ref()[..8].try_into().unwrap());
    format!("{commit}-{hash:016x}")
}

pub fn read(addons: &Path) -> io::Result<String> {
    let path = addons.join(LINK).join(BUILD_FILE);
    let lua = fs::read_to_string(&path)
        .map_err(|err| io::Error::new(err.kind(), format!("{}: {err}", path.display())))?;
    lua.trim_end().strip_prefix(PREFIX).and_then(|s| s.strip_suffix('"'))
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, format!("invalid {}", path.display())))
}

pub fn is_commit(id: &str) -> bool {
    matches!(id.len(), 40 | 64) && id.bytes().all(|c| c.is_ascii_hexdigit())
}

pub fn commit(build: &str) -> io::Result<&str> {
    build.split_once('-').filter(|(id, hash)| is_commit(id) && hash.len() == 16
        && hash.bytes().all(|c| c.is_ascii_hexdigit()))
        .map(|(id, _)| id)
        .ok_or_else(|| io::Error::other(format!("installed build {build} lacks a full Git commit")))
}
