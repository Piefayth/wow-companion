//! Builds wc-dev and installs it at `crates/wc-dev/target/release/wc-dev.exe` while copies of
//! that file are running. Windows refuses to overwrite or delete a running executable but lets
//! it be renamed, so Cargo builds into its own target directory and the finished binary is
//! swapped in by renames: the live path is never missing for longer than two renames, and a
//! failed build leaves the live binary untouched.
#[path = "src/job.rs"]
mod job;

use std::{fs, io, path::Path};

const STAGE: &str = "crates/wc-dev/target/stage";
const LIVE: &str = "crates/wc-dev/target/release";

fn main() -> io::Result<()> {
    job::join(Some(job::TOTAL))?;
    let status = std::process::Command::new("cargo")
        .args([
            "build",
            "--manifest-path",
            "crates/wc-dev/Cargo.toml",
            "--release",
            "--locked",
            "-j",
            "2",
            "--target-dir",
            STAGE,
        ])
        .status()?;
    if !status.success() {
        std::process::exit(status.code().unwrap_or(1));
    }
    install()
}

fn install() -> io::Result<()> {
    let built = Path::new(STAGE).join("release");
    let live = Path::new(LIVE);
    fs::create_dir_all(live)?;
    // Binaries retired by earlier installs go once nothing runs them any more.
    for entry in fs::read_dir(live)? {
        let path = entry?.path();
        let name = path.file_name().and_then(|n| n.to_str()).unwrap_or_default();
        if name.starts_with("wc-dev.prev-") && name.ends_with(".exe") {
            let _ = fs::remove_file(&path);
        }
    }
    let pid = std::process::id();
    // The new binary lands beside the live one first, so the swap below is two renames.
    let incoming = live.join(format!("wc-dev.next-{pid}.exe"));
    fs::copy(built.join("wc-dev.exe"), &incoming)?;
    // `fresh::check` reads Cargo's dep-info beside the binary; it is never held open.
    fs::copy(built.join("wc-dev.d"), live.join("wc-dev.d"))?;
    let exe = live.join("wc-dev.exe");
    if exe.exists() {
        fs::rename(&exe, live.join(format!("wc-dev.prev-{pid}.exe")))?;
    }
    fs::rename(&incoming, &exe)
}
