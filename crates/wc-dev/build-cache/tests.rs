//! The dev_unit harness exercises the shared build-cache crate directly.
use std::{fs, io, path::Path};
use wc_build_cache::{Checkout, Scope, build};

fn linked(repo: &Path) -> io::Result<(std::path::PathBuf, Checkout)> {
    let slot = repo.join("pool").join("slot-1");
    let admin = repo.join(".git").join("worktrees").join("slot-1");
    fs::create_dir_all(&slot)?;
    fs::create_dir_all(&admin)?;
    fs::write(slot.join(".git"), format!("gitdir: {}", admin.display()))?;
    fs::write(admin.join("gitdir"), slot.join(".git").to_string_lossy().as_bytes())?;
    assert!(Checkout::linked(repo, repo).is_none());
    assert!(Checkout::linked(&slot, &slot).is_none());
    let checkout = Checkout::linked(repo, &slot).unwrap();
    Ok((slot, checkout))
}

fn cargo(workspace: &Path) -> io::Result<()> {
    let debug = workspace.join("target/debug");
    fs::create_dir_all(debug.join("incremental"))?;
    fs::write(workspace.join("Cargo.toml"), "[workspace]")?;
    for name in [".cargo-lock", ".cargo-build-lock", ".cargo-artifact-lock", "dependency"] {
        fs::write(debug.join(name), "")?;
    }
    fs::write(debug.join("incremental/object"), "old")
}

#[test]
fn shared_builds_exclude_retirement_and_recovery_only_deletes_old_data() -> io::Result<()> {
    let repo = tempfile::tempdir()?;
    let (slot, checkout) = linked(repo.path())?;
    cargo(&slot)?;
    let mut batches = Vec::new();
    let first = build(&slot)?;
    let second = build(&slot)?;
    drop(first);
    assert!(checkout.release(Scope::Debug, &mut batches).is_err());
    drop(second);
    let debug = slot.join("target/debug");
    let inc = debug.join("incremental");
    checkout.release(Scope::Incremental, &mut batches)?;
    assert_eq!(batches.len(), 1);
    drop(batches);
    assert!(!inc.exists());
    assert!(debug.join("dependency").exists());
    fs::create_dir(&inc)?;
    fs::write(inc.join("object"), "new")?;
    let restarted = Checkout::linked(repo.path(), &slot).unwrap();
    let pending = restarted.pending();
    assert_eq!(pending.len(), 1);
    for batch in pending {
        assert!(batch.remove().is_ok());
    }
    assert!(restarted.pending().is_empty());
    assert_eq!(fs::read(inc.join("object"))?, b"new");
    Ok(())
}

#[test]
fn pressure_retires_one_verified_debug_build_at_a_time() -> io::Result<()> {
    let repo = tempfile::tempdir()?;
    let (slot, checkout) = linked(repo.path())?;
    let nested = slot.join("crates/wc-dev");
    cargo(&slot)?;
    cargo(&nested)?;
    fs::create_dir_all(slot.join("target/release"))?;
    let marker = slot.join("target/debug/.cargo-lock");
    fs::remove_file(&marker)?;
    let mut batches = Vec::new();
    checkout.release(Scope::Debug, &mut batches)?;
    assert_eq!(batches.len(), 1);
    assert!(slot.join("target/debug").exists());
    assert!(!nested.join("target/debug").exists());
    fs::write(marker, "")?;
    cargo(&nested)?;
    checkout.release(Scope::Debug, &mut batches)?;
    assert_eq!(batches.len(), 2);
    assert!(nested.join("target/debug").exists());
    assert!(slot.join("target/release").exists());
    Ok(())
}

#[test]
fn junctions_never_lead_cleanup_out_of_the_checkout() -> io::Result<()> {
    let repo = tempfile::tempdir()?;
    let (slot, checkout) = linked(repo.path())?;
    cargo(&slot)?;
    let inc = slot.join("target").join("debug").join("incremental");
    let outside = repo.path().join("outside");
    fs::rename(&inc, &outside)?;
    junction::create(&outside, &inc)?;
    let mut batches = Vec::new();
    checkout.release(Scope::Incremental, &mut batches)?;
    assert!(batches.is_empty());
    checkout.release(Scope::Debug, &mut batches)?;
    assert_eq!(batches.len(), 1);
    for batch in batches {
        assert!(batch.remove().is_ok());
    }
    assert_eq!(fs::read(outside.join("object"))?, b"old");
    Ok(())
}
