use anyhow::Result;
use std::{
    fs,
    path::{Path, PathBuf},
};

const COMPONENT_LIMIT: usize = 255;
const TEMP_PREFIX: &str = "tmp";
const PID_DIGITS: usize = u32::MAX.ilog10() as usize + 1;

/// The stem and replacement extension must fit in one Windows filename.
pub const MAX_STEM_LEN: usize = COMPONENT_LIMIT - 1 - TEMP_PREFIX.len() - PID_DIGITS;

fn temp_path_for(path: &Path, pid: u32) -> PathBuf {
    path.with_extension(format!("{TEMP_PREFIX}{pid}"))
}

pub fn temp_path(path: &Path) -> PathBuf {
    temp_path_for(path, std::process::id())
}

pub fn write_atomic(path: &Path, bytes: &[u8]) -> Result<()> {
    let tmp = temp_path(path);
    fs::write(&tmp, bytes)?;
    fs::rename(&tmp, path)?;
    Ok(())
}

#[test]
fn longest_stem_fits_the_largest_pid() {
    let path = PathBuf::from("a".repeat(MAX_STEM_LEN)).with_extension("md");
    assert_eq!(temp_path_for(&path, u32::MAX).file_name().unwrap().len(), COMPONENT_LIMIT);
}
