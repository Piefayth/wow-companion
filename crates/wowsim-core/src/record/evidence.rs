//! Local test evidence shared with the offline replay reader.
use serde::{Deserialize, Serialize};
use std::collections::HashSet;

pub const DIRECTORY: &str = "WC_TEST_RECORDS";
pub type Digest = [u8; 32];

#[derive(Clone, Debug, Serialize, Deserialize, Hash, Eq, PartialEq)]
pub enum Input {
    Data(Digest),
    Lua(Digest, String),
    Directory(Digest),
    Probe(Digest),
    Missing,
    Error(String),
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Evidence {
    pub files: HashSet<(String, Input)>,
    pub functions: HashSet<(String, u32, Digest)>,
}

#[derive(Clone, Copy, Serialize, Deserialize)]
pub enum Binary {
    Harness(Digest),
    Simulator(Digest),
}

#[derive(Serialize, Deserialize)]
pub struct Test {
    pub name: String,
    pub binary: Binary,
    pub cpu_ns: u64,
    pub evidence: Evidence,
}
