#[macro_use]
extern crate wc_tickets;

use std::path::PathBuf;
use wc_nav::passages;

fn checkout() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .parent()
        .unwrap()
        .to_path_buf()
}

#[test]
fn passages_synthetic_and_shipped() {
    let root = checkout();
    let n = passages::check_all(&root, false).expect("passages check failed");
    assert!(n > 0);
}
