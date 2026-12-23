//! Where the driver publishes verified simulator test inventories and `wc-dev verify` reads them.
use std::{env, path::{Path, PathBuf}};

/// The absolute path of the player's Git checkout. orch's own checkouts are disposable.
pub const PLAYER: &str = "WOW_COMPANION_CHECKOUT";

pub fn player() -> Option<PathBuf> {
    env::var_os(PLAYER).map(PathBuf::from).filter(|dir| dir.is_absolute() && dir.join(".git").exists())
}

/// One store for every checkout: the player's, or without one that of the main checkout `main`.
pub fn directory(main: &Path) -> PathBuf {
    player().as_deref().unwrap_or(main).join("target/verify/trees")
}
