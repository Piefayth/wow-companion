#[path = "src/job.rs"]
mod job;

fn main() -> std::io::Result<()> {
    job::join()?;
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
            "crates/wc-dev/target",
        ])
        .status()?;
    std::process::exit(status.code().unwrap_or(1))
}
