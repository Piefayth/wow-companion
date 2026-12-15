#[path = "src/job.rs"]
mod job;

fn main() -> std::io::Result<()> {
    job::join()?;
    let status = std::process::Command::new("cargo")
        .env("CARGO_BUILD_JOBS", "2")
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
