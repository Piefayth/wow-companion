mod api;
mod game;
mod guard;
mod inputs;
mod luagame;
#[path = "../python/mod.rs"]
mod python;
mod requirements;
use pyo3::prelude::*;
use python::{path, root, tools};
use std::{fs, path::Path, process::Command};

fn interpreter() -> Command {
    let mut cmd = Command::new("python");
    cmd.arg("-I").env_remove("WOW_COMPANION_SLOT").env_remove("WC_INPUTS");
    cmd
}
fn write(path: &Path, data: impl AsRef<[u8]>) {
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, data).unwrap();
}

fn rewrite(path: &Path, data: &str) -> std::io::Result<()> {
    let stamp = path.metadata()?.modified()?;
    fs::write(path, data)?;
    fs::OpenOptions::new().write(true).open(path)?.set_modified(stamp)
}
