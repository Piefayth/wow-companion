//! Verification results for the orch driver and per-tree simulator test selection.
use serde::{Deserialize, Serialize};
use std::{collections::{BTreeMap, BTreeSet}, path::Path};

#[path = "../../../../.orch/shared/inventories.rs"]
mod inventories;
pub use inventories::directory;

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

impl Receipt {
    pub fn read(dir: &Path, tree: &str) -> Self {
        std::fs::read(dir.join(tree)).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
    }
}
