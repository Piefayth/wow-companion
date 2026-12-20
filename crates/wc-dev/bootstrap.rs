//! Builds wc-dev and installs it (with wc-tickets, its Cargo wrapper) at `crates/wc-dev/target/bin/` while copies of
//! those files are running. Cargo owns `target/release/` and relinks there whenever a build or
//! test needs it, so the installed tools never live there. Windows refuses to overwrite or delete
//! a running executable but lets it be renamed, so the finished binary is swapped in by renames:
//! the installed path is never missing for longer than two renames, and a failed build leaves it
//! untouched.
#[path = "src/job.rs"]
mod job;
#[path = "build-cache/src/lease.rs"]
mod lease;

use std::{fs, io, path::Path};

const BUILT: &str = "crates/wc-dev/target/release";
const LIVE: &str = "crates/wc-dev/target/bin";

fn main() -> io::Result<()> {
    job::join(Some(job::TOTAL))?;
    lease::pin(Path::new("."))?;
    let live = Path::new(LIVE);
    let installed_dev = live.join("wc-dev.exe");
    let installed_tickets = live.join("wc-tickets.exe");
    // Reuse the installed wc-dev when present so rebuilds get wc-tickets parallelism and the
    // shared sccache across pool slots; fall back to bare `cargo -j 2` only on a cold checkout.
    let status = if installed_dev.is_file() && installed_tickets.is_file() {
        std::process::Command::new(&installed_dev)
            .args([
                "cargo",
                "build",
                "--manifest-path",
                "crates/wc-dev/Cargo.toml",
                "--release",
                "--locked",
            ])
            .status()?
    } else {
        std::process::Command::new("cargo")
            .args([
                "build",
                "--manifest-path",
                "crates/wc-dev/Cargo.toml",
                "--release",
                "--locked",
                "-j",
                "2",
            ])
            .status()?
    };
    if !status.success() {
        std::process::exit(status.code().unwrap_or(1));
    }
    install()?;
    install_hooks()
}

fn install_hooks() -> io::Result<()> {
    // Only the main checkout installs repository-wide git hooks: linked worktrees (where `.git`
    // is a pointer file) share `<common-dir>/hooks/` and must not mutate it from unmerged branches.
    if !Path::new(".git").is_dir() {
        return Ok(());
    }
    let status = std::process::Command::new(Path::new(LIVE).join("wc-dev.exe"))
        .arg("install-hooks")
        .status()?;
    if !status.success() {
        std::process::exit(status.code().unwrap_or(1));
    }
    Ok(())
}

fn install() -> io::Result<()> {
    let built = Path::new(BUILT);
    let live = Path::new(LIVE);
    fs::create_dir_all(live)?;
    // `fresh::check` reads Cargo's dep-info beside the binary; it is never held open.
    fs::copy(built.join("wc-dev.d"), live.join("wc-dev.d"))?;
    // wc-tickets is Cargo's compiler wrapper beside wc-dev, so it runs as often as compiles do.
    for name in ["wc-dev", "wc-tickets"] {
        swap(&built, live, name)?;
    }
    Ok(())
}

fn swap(built: &Path, live: &Path, name: &str) -> io::Result<()> {
    // Binaries retired by earlier installs go once nothing runs them any more.
    for entry in fs::read_dir(live)? {
        let path = entry?.path();
        let file = path.file_name().and_then(|n| n.to_str()).unwrap_or_default();
        if file.starts_with(&format!("{name}.prev-")) && file.ends_with(".exe") {
            let _ = fs::remove_file(&path);
        }
    }
    let pid = std::process::id();
    // The new binary lands beside the live one first, so the swap below is two renames.
    let incoming = live.join(format!("{name}.next-{pid}.exe"));
    fs::copy(built.join(format!("{name}.exe")), &incoming)?;
    let exe = live.join(format!("{name}.exe"));
    if exe.exists() {
        fs::rename(&exe, live.join(format!("{name}.prev-{pid}.exe")))?;
    }
    fs::rename(&incoming, &exe)
}
