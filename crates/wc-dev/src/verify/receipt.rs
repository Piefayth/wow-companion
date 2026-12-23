//! The checks executor supplies a private destination and publishes only verified trees.
use serde::{Deserialize, Serialize};
use std::{collections::{BTreeMap, BTreeSet}, path::{Path, PathBuf}};

pub const OUTPUT: &str = "WC_ORCH_VERIFY";
pub type Digest = [u8; 32];

#[derive(Default, Serialize, Deserialize)]
pub struct Suite {
    pub build: Option<Digest>,
    pub passed: BTreeMap<String, Option<Digest>>,
}

#[derive(Default, Serialize, Deserialize)]
pub struct Receipt {
    pub suites: BTreeMap<String, Suite>,
    pub failed: BTreeMap<String, BTreeSet<String>>,
    /// Those of `failed` that had no simulator pack, under why none could be built.
    pub refused: BTreeMap<String, BTreeMap<String, BTreeSet<String>>>,
    /// Checks without a failing test name and the suites that selected them. Lint runs alone.
    pub checks: BTreeMap<String, Vec<String>>,
}

pub fn directory(repo: &Path) -> PathBuf {
    repo.join("target/verify/trees")
}

impl Receipt {
    pub fn read(dir: &Path, tree: &str) -> Self {
        std::fs::read(dir.join(tree)).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
    }
}
