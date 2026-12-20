//! Navigation integration tests. Each module can be selected by name.

#[macro_use]
extern crate wc_tickets;

use std::path::{Path, PathBuf};

mod approach;
mod fieldlap;
mod itineraries;
mod navigation;
mod passages;
mod service;
mod terrain;
mod travel;
mod walk;
mod walkmaps;

fn checkout() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).parent().unwrap().parent().unwrap().to_owned()
}
