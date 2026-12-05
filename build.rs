//! A build inside a checkout is that checkout's: the companion finds its files
//! (agent/, addon/, player/) in the nearest folder holding its exe (home() in the
//! settings crate), so a worktree's build put in another checkout's target/ would run one
//! checkout's code on the other's files, and be the build `restart` and the watcher
//! pick there (2026-12-05: a worktree sharing target/ ran the player's companion until
//! the worktree was deleted, and every request then failed). A target outside every
//! checkout (the release workflow's) is a build nothing picks until it is packaged.

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    let checkout = std::path::PathBuf::from(std::env::var_os("CARGO_MANIFEST_DIR").unwrap());
    let out = std::path::PathBuf::from(std::env::var_os("OUT_DIR").unwrap());
    if let Some(other) = out.ancestors().find(|dir| dir.join(".git").exists()).filter(|dir| *dir != checkout) {
        panic!(
            "{} builds into {}, another checkout's: build in this checkout's own target/ (unset CARGO_TARGET_DIR)",
            checkout.display(),
            other.display()
        );
    }
}
