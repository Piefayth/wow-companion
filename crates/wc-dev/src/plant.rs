//! `wc-dev plant <patch> -- <test>`: prove a test catches a fault. The patch is applied to an
//! overlay of this checkout, the test runs there, and the checkout's source (every file Git
//! tracks or would track) is hashed before and after: the checkout is never written.
//!
//! `target/plant/source` holds copies of the checkout's source and of its current Cargo
//! artifacts that the patch leaves untouched. The overlay for a patch, `target/plant/<patch
//! hash>`, hard-links those copies, holds the patched files as its own, and has its own Git
//! directory (`<patch hash>.git`: the checkout's HEAD and index, the repository's objects).
//! Nothing under `target/plant` links into the checkout, so no write of a test can reach it,
//! and no folder link exists there for a recursive delete to follow. Each run rebuilds the
//! overlay's source and keeps what Git ignores in it (its builds, caches and bytecode), so a
//! second plant of the same patch reuses its Rust build. Patched files keep the original's
//! modification time, which is what lets Cargo and Python's bytecode see them unchanged
//! between plants of one patch.
//!
//! An artifact is reused when its dep-info (the `.d` file Cargo writes beside it) names no
//! patched file, no listed input is newer than it, and the patch changes no Cargo
//! configuration (which dep-info never lists). A reused artifact's folder's DLLs come with it,
//! as the loader finds them there. The Python harnesses take reused artifacts through the
//! variables in `suites::PREBUILT` instead of running Cargo; everything else the test builds,
//! it builds in the overlay.
use crate::{contain, source, suites};
use anyhow::{Context, Result, bail, ensure};
use rayon::prelude::*;
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    io::ErrorKind,
    os::windows::fs::OpenOptionsExt,
    path::{Path, PathBuf},
    process::Command,
    time::SystemTime,
};

#[derive(clap::Args)]
pub struct Plant {
    /// A patch `git apply` takes at the checkout root (`git diff` output).
    patch: PathBuf,
    #[arg(
        long,
        default_value_t = contain::DEFAULT_TIMEOUT,
        value_parser = clap::value_parser!(u32).range(1..),
        value_name = "SECONDS"
    )]
    timeout: u32,
    /// The test command, run at the overlay's root.
    #[arg(required = true, trailing_var_arg = true, allow_hyphen_values = true)]
    test: Vec<String>,
}

/// Files Cargo reads as configuration, never listed in dep-info.
const CARGO_CONFIG: [&str; 5] = ["Cargo.toml", "Cargo.lock", "rust-toolchain", "rust-toolchain.toml", "config.toml"];

type Hashes = BTreeMap<String, blake3::Hash>;

/// What the mirror holds for one path: the content it copied and the copy's own state, so a
/// write through an overlay's link (which changes the copy's length or time) is seen.
#[derive(serde::Serialize, serde::Deserialize, PartialEq)]
struct Copy {
    hash: String,
    len: u64,
    modified: SystemTime,
}

pub fn run(plant: Plant) -> Result<bool> {
    ensure!(Path::new(".git").exists(), "run wc-dev plant from the checkout's root");
    let root = std::path::absolute(".")?;
    let patch = std::path::absolute(&plant.patch)?;
    let bytes = fs::read(&patch).with_context(|| patch.display().to_string())?;
    let key = &blake3::hash(&bytes).to_hex()[..16];
    let base = root.join("target").join("plant");
    fs::create_dir_all(&base)?;
    let _lock = fs::File::options()
        .create(true)
        .write(true)
        .share_mode(0)
        .open(base.join("lock"))
        .context("another plant runs in this checkout")?;

    let before = hashes(&root)?;
    let patched = patched(&patch)?;
    let (artifacts, refused) = artifacts(&root, &patched)?;
    for line in &refused {
        println!("plant: built in the overlay, not reused: {line}");
    }
    let mut wanted: BTreeMap<String, Option<blake3::Hash>> =
        before.iter().map(|(p, h)| (p.clone(), Some(*h))).collect();
    wanted.extend(artifacts.iter().map(|p| (p.clone(), None)));
    let mirror = base.join("source");
    sync(&root, &mirror, &base.join("source.json"), &wanted)?;

    let tree = base.join(key);
    let git = base.join(format!("{key}.git"));
    let placed_list = base.join(format!("{key}.placed"));
    clear(&tree, &placed_list)?;
    let mut placed: BTreeSet<_> = wanted.keys().cloned().collect();
    placed.par_iter().try_for_each(|path| -> Result<()> {
        let to = tree.join(path);
        fs::create_dir_all(to.parent().unwrap())?;
        if let Err(e) = fs::remove_file(&to) {
            ensure!(e.kind() == ErrorKind::NotFound, "{}: {e}", to.display());
        }
        if patched.contains(path) {
            fs::copy(mirror.join(path), &to)?;
        } else {
            fs::hard_link(mirror.join(path), &to).with_context(|| to.display().to_string())?;
        }
        Ok(())
    })?;
    let list = |placed: &BTreeSet<String>| fs::write(&placed_list, placed.iter().cloned().collect::<Vec<_>>().join("\n"));
    list(&placed)?;
    gitdir(&root, &tree, &git)?;
    let applied = Command::new("git").arg("apply").arg(&patch).current_dir(&tree).status()?;
    ensure!(applied.success(), "git apply {} failed in the overlay", patch.display());
    let stamp = fs::metadata(&patch)?.modified()?;
    for path in &patched {
        let to = tree.join(path);
        if to.is_file() {
            let time = match fs::metadata(mirror.join(path)) {
                Ok(m) if before.contains_key(path) => m.modified()?,
                _ => stamp,
            };
            fs::File::options().write(true).open(&to)?.set_modified(time)?;
            placed.insert(path.clone());
        }
    }
    list(&placed)?;

    let mut test = Command::new(&plant.test[0]);
    test.args(&plant.test[1..]).current_dir(&tree);
    for prebuilt in suites::PREBUILT {
        if artifacts.contains(prebuilt.path) {
            test.env(prebuilt.var, tree.join(prebuilt.path));
        }
    }
    println!(
        "plant: {} patched, {} artifacts reused, overlay {}",
        patched.len(),
        artifacts.len(),
        tree.display()
    );
    let stats = contain::run(&mut test, plant.timeout)?;

    let after = hashes(&root)?;
    let changed: Vec<_> = before
        .keys()
        .chain(after.keys())
        .collect::<BTreeSet<_>>()
        .into_iter()
        .filter(|p| before.get(*p) != after.get(*p))
        .collect();
    if !changed.is_empty() {
        bail!(
            "the checkout's source changed during the plant (nothing under target/plant links into it):\n  {}",
            changed.into_iter().cloned().collect::<Vec<_>>().join("\n  ")
        );
    }
    println!(
        "plant: checkout unchanged, {} files hashed before and after ({})",
        after.len(),
        digest(&after)
    );
    Ok(match stats.exit_code {
        Some(0) => {
            println!("plant: NOT CAUGHT: the test passed with the fault planted");
            false
        }
        None => {
            println!("plant: inconclusive: the test ran past {} s", plant.timeout);
            false
        }
        Some(code) => {
            println!("plant: caught: the test failed (exit {code}) with the fault planted");
            true
        }
    })
}

/// The checkout's source: what Git tracks and what it would track, as it is on disk.
fn hashes(root: &Path) -> Result<Hashes> {
    let names = source::git_bytes_at(root, &["ls-files", "-z", "--cached", "--others", "--exclude-standard"])?;
    let names: BTreeSet<_> = names
        .split(|b| *b == 0)
        .filter(|n| !n.is_empty())
        .map(|n| String::from_utf8_lossy(n).into_owned())
        .collect();
    names
        .into_par_iter()
        .filter_map(|name| match fs::read(root.join(&name)) {
            Ok(bytes) => Some(Ok((name, blake3::hash(&bytes)))),
            Err(e) if matches!(e.kind(), ErrorKind::NotFound | ErrorKind::IsADirectory) => None,
            Err(e) => Some(Err(anyhow::Error::from(e).context(name))),
        })
        .collect()
}

fn digest(hashes: &Hashes) -> blake3::Hash {
    let mut all = blake3::Hasher::new();
    for (path, hash) in hashes {
        all.update(path.as_bytes()).update(&[0]).update(hash.as_bytes());
    }
    all.finalize()
}

/// Every path the patch reads or writes (`git apply --numstat -z`: a rename names both).
fn patched(patch: &Path) -> Result<BTreeSet<String>> {
    let out = source::git_bytes(&["apply", "--numstat", "-z", &patch.to_string_lossy()])?;
    parse_numstat(&String::from_utf8(out)?)
}

fn parse_numstat(out: &str) -> Result<BTreeSet<String>> {
    let mut fields = out.split('\0');
    let mut paths = BTreeSet::new();
    while let Some(record) = fields.next().filter(|r| !r.is_empty()) {
        let path = record.splitn(3, '\t').nth(2).context("malformed git apply --numstat")?;
        if path.is_empty() {
            paths.extend(fields.next().into_iter().chain(fields.next()).map(String::from));
        } else {
            paths.insert(path.into());
        }
    }
    Ok(paths)
}

/// The checkout's Cargo artifacts the overlay can take as built: each with the DLLs beside it.
/// Returns them, and why each other artifact is not taken.
fn artifacts(root: &Path, patched: &BTreeSet<String>) -> Result<(BTreeSet<String>, Vec<String>)> {
    let configured = patched.iter().find(|p| CARGO_CONFIG.iter().any(|c| p.rsplit('/').next() == Some(c)));
    let manifests = source::git_at(root, &["ls-files", "-z", "--", "Cargo.toml", "*/Cargo.toml"])?;
    let mut infos = Vec::new();
    for manifest in manifests.split('\0').filter(|m| !m.is_empty()) {
        let target = root.join(manifest).parent().unwrap().join("target");
        for profile in fs::read_dir(&target).into_iter().flatten() {
            let profile = profile?.path();
            for dir in [profile.clone(), profile.join("examples")] {
                for entry in fs::read_dir(&dir).into_iter().flatten() {
                    let path = entry?.path();
                    if path.extension().is_some_and(|e| e == "d") && path.is_file() {
                        infos.push(path);
                    }
                }
            }
        }
    }
    let mut taken = BTreeSet::new();
    let mut refused = Vec::new();
    let mut folders = BTreeSet::new();
    for info in infos {
        let (targets, inputs) = parse_dep_info(&fs::read_to_string(&info)?)?;
        for artifact in targets {
            let Some(rel) = relative(root, &artifact) else { continue };
            let Ok(built) = fs::metadata(&artifact).and_then(|m| m.modified()) else { continue };
            let mut why = configured.map(|c| format!("{rel}: the patch changes {c}"));
            for input in &inputs {
                if why.is_some() {
                    break;
                }
                let Some(input_rel) = relative(root, input) else { continue };
                if patched.contains(&input_rel) {
                    why = Some(format!("{rel}: the patch changes {input_rel}"));
                } else if fs::metadata(input).and_then(|m| m.modified()).map_or(true, |t| t > built) {
                    why = Some(format!("{rel}: older than {input_rel}"));
                }
            }
            match why {
                Some(why) => refused.push(why),
                None => {
                    folders.insert(artifact.parent().unwrap().to_owned());
                    taken.insert(rel);
                }
            }
        }
    }
    for folder in folders {
        for entry in fs::read_dir(&folder)? {
            let path = entry?.path();
            if path.extension().is_some_and(|e| e.eq_ignore_ascii_case("dll")) {
                let rel = relative(root, &path).unwrap();
                if !refused.iter().any(|r| r.starts_with(&format!("{rel}:"))) {
                    taken.insert(rel);
                }
            }
        }
    }
    Ok((taken, refused))
}

/// A Makefile rule as Cargo writes dep-info: `targets: inputs`, spaces in paths escaped.
fn parse_dep_info(text: &str) -> Result<(Vec<PathBuf>, Vec<PathBuf>)> {
    let line = text.lines().next().unwrap_or_default();
    let split = line.find(": ").context("malformed dep-info")?;
    let words = |s: &str| -> Vec<PathBuf> {
        let mut out = Vec::new();
        let mut word = String::new();
        let mut chars = s.chars().peekable();
        while let Some(c) = chars.next() {
            match c {
                '\\' if chars.peek() == Some(&' ') => word.push(chars.next().unwrap()),
                ' ' => out.extend((!word.is_empty()).then(|| PathBuf::from(std::mem::take(&mut word)))),
                _ => word.push(c),
            }
        }
        out.extend((!word.is_empty()).then(|| PathBuf::from(word)));
        out
    };
    Ok((words(&line[..split]), words(&line[split + 2..])))
}

/// `path` under `root`, slash-separated, or None outside it.
fn relative(root: &Path, path: &Path) -> Option<String> {
    let (path, root) = (path.to_string_lossy().replace('/', "\\"), root.to_string_lossy());
    let tail = path.get(root.len()..)?.strip_prefix('\\')?;
    path[..root.len()].eq_ignore_ascii_case(&root).then(|| tail.replace('\\', "/"))
}

/// Make the mirror hold `wanted` (with the content hash the checkout had, or None for an
/// artifact, hashed as copied) and nothing else.
fn sync(root: &Path, mirror: &Path, list: &Path, wanted: &BTreeMap<String, Option<blake3::Hash>>) -> Result<()> {
    let mut copies: BTreeMap<String, Copy> = fs::read(list)
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .unwrap_or_default();
    for gone in copies.keys().filter(|p| !wanted.contains_key(*p)).cloned().collect::<Vec<_>>() {
        remove(mirror, &gone)?;
        copies.remove(&gone);
    }
    let fresh: Vec<(String, Copy)> = wanted
        .par_iter()
        .filter_map(|(path, hash)| {
            let to = mirror.join(path);
            let current = |hash: &str| copies.get(path).is_some_and(|c| c.hash == hash && state(&to, hash).ok().as_ref() == Some(c));
            match hash {
                Some(h) if current(&h.to_hex()) => None,
                None if copies.get(path).is_some_and(|c| {
                    fs::read(root.join(path)).is_ok_and(|b| blake3::hash(&b).to_hex().as_str() == c.hash)
                        && state(&to, &c.hash).ok().as_ref() == Some(c)
                }) =>
                {
                    None
                }
                _ => Some(copy(root, mirror, path, *hash).map(|c| (path.clone(), c))),
            }
        })
        .collect::<Result<_>>()?;
    copies.extend(fresh);
    fs::write(list, serde_json::to_vec(&copies)?)?;
    Ok(())
}

fn state(path: &Path, hash: &str) -> Result<Copy> {
    let meta = fs::metadata(path)?;
    Ok(Copy {
        hash: hash.into(),
        len: meta.len(),
        modified: meta.modified()?,
    })
}

/// Copy one file into the mirror under a fresh name, so overlays' links keep the old copy.
fn copy(root: &Path, mirror: &Path, path: &str, expected: Option<blake3::Hash>) -> Result<Copy> {
    let to = mirror.join(path);
    fs::create_dir_all(to.parent().unwrap())?;
    let stage = to.with_file_name(format!("{}.plant-copy", to.file_name().unwrap().to_string_lossy()));
    fs::copy(root.join(path), &stage).with_context(|| path.to_owned())?;
    let hash = blake3::hash(&fs::read(&stage)?);
    if expected.is_some_and(|e| e != hash) {
        fs::remove_file(&stage)?;
        bail!("{path} changed while the plant read it");
    }
    fs::rename(&stage, &to)?;
    state(&to, &hash.to_hex())
}

/// Remove one file below `dir` and the folders it leaves empty. Never recursive.
fn remove(dir: &Path, path: &str) -> Result<()> {
    let file = dir.join(path);
    match fs::remove_file(&file) {
        Err(e) if e.kind() != ErrorKind::NotFound => return Err(e.into()),
        _ => {}
    }
    for parent in file.ancestors().skip(1).take_while(|p| *p != dir) {
        if fs::remove_dir(parent).is_err() {
            break;
        }
    }
    Ok(())
}

/// Remove the overlay's source from its last run (the files it placed and any file a test
/// made that Git would track), keeping what Git ignores.
fn clear(tree: &Path, placed_list: &Path) -> Result<()> {
    let mut stale: BTreeSet<String> = fs::read_to_string(placed_list)
        .unwrap_or_default()
        .lines()
        .map(String::from)
        .collect();
    if tree.join(".git").is_file() {
        let made = source::git_bytes_at(tree, &["ls-files", "-z", "--others", "--exclude-standard"])?;
        stale.extend(
            made.split(|b| *b == 0)
                .filter(|n| !n.is_empty())
                .map(|n| String::from_utf8_lossy(n).into_owned()),
        );
    }
    stale.par_iter().try_for_each(|path| remove(tree, path))?;
    fs::create_dir_all(tree)?;
    Ok(())
}

/// The overlay's own Git directory: the checkout's HEAD and index over the repository's
/// objects and refs, not registered as a worktree.
fn gitdir(root: &Path, tree: &Path, git: &Path) -> Result<()> {
    let own = PathBuf::from(source::git_at(root, &["rev-parse", "--absolute-git-dir"])?.trim());
    let common = source::git_at(root, &["rev-parse", "--path-format=absolute", "--git-common-dir"])?;
    fs::create_dir_all(git)?;
    fs::write(git.join("commondir"), common.trim())?;
    for file in ["HEAD", "index"] {
        fs::copy(own.join(file), git.join(file))?;
    }
    fs::write(tree.join(".git"), format!("gitdir: {}\n", source::slash(git)))?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn numstat_names_both_sides_of_a_rename() {
        let paths = parse_numstat("1\t2\ta/b.lua\0-\t-\tart.tga\00\t0\t\0old.py\0new.py\0").unwrap();
        assert_eq!(paths, ["a/b.lua", "art.tga", "new.py", "old.py"].map(String::from).into());
    }

    #[test]
    fn dep_info_keeps_escaped_spaces() {
        let (targets, inputs) =
            parse_dep_info("S:\\a\\ b\\x.exe: S:\\a\\src/m.rs C:\\Users\\x\\.cargo\\r\\lib.rs S:\\a\\b\\ c.lua\n\n").unwrap();
        assert_eq!(targets, [PathBuf::from("S:\\a b\\x.exe")]);
        assert_eq!(relative(Path::new("s:\\A"), &inputs[0]).as_deref(), Some("src/m.rs"));
        assert_eq!(relative(Path::new("S:\\a"), Path::new("S:\\ab\\x")), None);
        assert_eq!(
            inputs,
            ["S:\\a\\src/m.rs", "C:\\Users\\x\\.cargo\\r\\lib.rs", "S:\\a\\b c.lua"].map(PathBuf::from)
        );
    }
}
