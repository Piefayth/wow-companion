//! `wc-dev plant <patch>... -- <test>`: prove a test catches faults. Every patch must apply;
//! the test then runs on an overlay of this checkout without any fault (a test that already
//! fails proves nothing), and once with each patch applied, each run on clean source.
//!
//! A patch is `git diff` output. Lines before its first `diff --git` are notes, which `git
//! apply` skips; each note line `Expect: <text>` is text the failing test must print, so a
//! patch counts as caught only when the test fails for the reason it names.
//!
//! The source is a Git snapshot taken at the start: every working file Git does not ignore,
//! tracked or not, added byte for byte (no line-ending conversion, no attributes) into a
//! temporary index begun from the last plant's (`source.index`), its blobs in the plant's own
//! object folder (`objects`, pruned to that index's), so another process editing the checkout
//! meanwhile changes nothing the plant runs on, and the repository gains no object. `target/plant/source` holds that
//! snapshot's files (written by `git checkout-index` the same way, each checked against its
//! blob) and copies of the checkout's Cargo artifacts no patch touches, as they were when the
//! plant began: one built again meanwhile stops the plant. The overlay for a set of patches,
//! `target/plant/<hash of the patches>`, hard-links those files and holds every patched path as
//! its own copy. Nothing under `target/plant` links into the checkout, and no folder link exists
//! there for a recursive delete to follow. Before every run the source is made clean again: a
//! source file a test wrote (its length or time changed) is written again from its blob, an
//! overlay path that is no longer the source's file is linked again, and a file a test made
//! that Git would track is removed. What Git ignores in the overlay (its builds, caches and
//! bytecode) is kept, so the next plant of the same patches reuses its Rust build. An overlay
//! lives as long as its patches (`<hash>.patches`): one whose patches are gone or changed is
//! removed by the next plant.
//!
//! The overlay is its own repository (`<hash>.git`): the checkout's HEAD, index and config
//! over a copy of the repository's refs, borrowing its objects (`objects/info/alternates`,
//! which the tools follow to the main checkout, as a worktree's `commondir`). A commit, ref,
//! config or worktree made in the overlay stays there.
//!
//! Every write of a patched path (the clean copy, a patch, its undoing) stamps the files with a
//! time past the previous write's by a second or more: Cargo rebuilds what changed since its
//! last build, and Python's bytecode, which records a source's time in whole seconds, is never
//! taken for a different text.
//!
//! An artifact is reused when its dep-info (the `.d` file Cargo writes beside it) names no
//! patched file and no input newer than it, no patch changes Cargo configuration (which
//! dep-info never lists), no patched path is under what its profile's build scripts watch
//! (`rerun-if-changed`), and every variable its profile's crates read at compile time
//! (`env!`/`option_env!`, rustc's `env-dep`) has the value it has here. In the root workspace only
//! the tests profile's artifacts are reused (contain.rs): its others are built for running,
//! the player's companion among them. A reused artifact's folder's DLLs come with it, as the
//! loader finds them there. The test takes reused artifacts through the variables in
//! `suites::PREBUILT`; everything else the test builds, it builds in the overlay.
//!
//! The checkout's snapshot and the repository's refs, config and worktree list are compared
//! after the run. A change there is reported, never taken for the plant's: the plant writes
//! neither, and another process may have.
use crate::{contain, source, suites};
use anyhow::{Context, Result, ensure};
use rayon::prelude::*;
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    io::{ErrorKind, Read, Write},
    os::windows::{fs::OpenOptionsExt, io::AsRawHandle},
    path::{Path, PathBuf},
    process::{Command, Stdio},
    time::{Duration, Instant, SystemTime},
};

#[derive(clap::Args)]
pub struct Plant {
    /// Patches `git apply` takes at the checkout root, each planted alone; a folder means its `.patch` files.
    #[arg(required = true)]
    patches: Vec<PathBuf>,
    /// Each run's limit.
    #[arg(
        long,
        default_value_t = contain::DEFAULT_TIMEOUT,
        value_parser = clap::value_parser!(u32).range(1..),
        value_name = "SECONDS"
    )]
    timeout: u32,
    /// The test command, run at the overlay's root.
    #[arg(last = true, required = true)]
    test: Vec<String>,
}

/// Files Cargo reads as configuration, never listed in dep-info.
const CARGO_CONFIG: [&str; 5] = ["Cargo.toml", "Cargo.lock", "rust-toolchain", "rust-toolchain.toml", "config.toml"];

/// A patch's note line naming text the test must print when it fails.
const EXPECT: &str = "Expect: ";

/// What the source folder holds for one path: where it came from (a blob, or a checkout
/// artifact's length and time) and the copy's own length and time, so a write through an
/// overlay's link is seen.
#[derive(Clone, serde::Serialize, serde::Deserialize, PartialEq)]
struct Copy {
    from: String,
    len: u64,
    modified: SystemTime,
}

struct Fault {
    patch: PathBuf,
    name: String,
    expect: Vec<String>,
    paths: BTreeSet<String>,
}

/// The checkout's source at one moment, byte for byte: a tree, the temporary index that holds
/// it, each path's blob, and the empty tree whose attributes (none) it is read and written by.
struct Snapshot {
    tree: String,
    index: PathBuf,
    blobs: BTreeMap<String, String>,
    bare: String,
    store: Store,
}

/// Where a snapshot's objects go: the plant's own folder (`target/plant/objects`), reading the
/// repository's (alternates). The checkout's bytes are blobs the repository never holds (its
/// text is stored with LF), and none of them may pile up there unreachable.
#[derive(Clone)]
struct Store {
    objects: PathBuf,
    repository: PathBuf,
}

impl Store {
    fn new(root: &Path, base: &Path) -> Result<Self> {
        let common = PathBuf::from(source::git_at(root, &["rev-parse", "--path-format=absolute", "--git-common-dir"])?.trim());
        Ok(Self { objects: base.join("objects"), repository: common.join("objects") })
    }

    /// Keep only the blobs `index` holds (the last snapshot's, which the next one begins
    /// from); the rest are earlier versions of the checkout's files.
    fn prune(&self, root: &Path, index: &Path) -> Result<()> {
        if !index.exists() || !self.objects.is_dir() {
            return Ok(());
        }
        let listing = git_with_index(root, index, self, &["ls-files", "-s", "-z"], None)?;
        let kept: BTreeSet<String> = listing
            .split(|b| *b == 0)
            .filter_map(|e| String::from_utf8_lossy(e).split(' ').nth(1).map(String::from))
            .collect();
        for folder in fs::read_dir(&self.objects)? {
            let folder = folder?.path();
            let Some(prefix) = folder.file_name().and_then(|n| n.to_str()).filter(|n| n.len() == 2).map(String::from) else { continue };
            for object in fs::read_dir(&folder)? {
                let object = object?.path();
                let name = object.file_name().and_then(|n| n.to_str()).unwrap_or_default();
                if !kept.contains(&format!("{prefix}{name}")) {
                    remove(&self.objects, &format!("{prefix}/{name}"))?;
                }
            }
        }
        Ok(())
    }
}

/// Times for successive writes of patched paths, each a second or more past the last.
struct Stamp(SystemTime);

impl Stamp {
    fn write(&mut self, files: impl IntoIterator<Item = PathBuf>) -> Result<()> {
        self.0 = SystemTime::now().max(self.0 + Duration::from_secs(1));
        for file in files {
            if file.is_file() {
                fs::File::options().write(true).open(&file)?.set_modified(self.0)?;
            }
        }
        Ok(())
    }
}

/// The overlay and what it is made from.
struct Overlay {
    root: PathBuf,
    tree: PathBuf,
    mirror: PathBuf,
    manifest: PathBuf,
    placed: PathBuf,
    snapshot: Snapshot,
    artifacts: BTreeSet<String>,
    /// Each reused artifact's length and time when the plant began: taken once, never again.
    stamps: BTreeMap<String, String>,
    patched: BTreeSet<String>,
}

pub fn run(plant: Plant) -> Result<bool> {
    ensure!(Path::new(".git").exists(), "run wc-dev plant from the checkout's root");
    let root = std::path::absolute(".")?;
    let mut all = blake3::Hasher::new();
    let mut faults = Vec::new();
    let mut patches = Vec::new();
    for path in &plant.patches {
        match path.is_dir() {
            true => patches.extend(source::files(path, "patch")?),
            false => patches.push(path.clone()),
        }
    }
    let mut set = String::new();
    for patch in patches {
        let patch = std::path::absolute(patch)?;
        let bytes = fs::read(&patch).with_context(|| patch.display().to_string())?;
        all.update(blake3::hash(&bytes).as_bytes());
        set.push_str(&format!("{}\t{}\n", blake3::hash(&bytes).to_hex(), patch.display()));
        let text = String::from_utf8_lossy(&bytes);
        let expect = text
            .lines()
            .take_while(|l| !l.starts_with("diff --git"))
            .filter_map(|l| l.strip_prefix(EXPECT).map(String::from))
            .collect();
        let name = patch.file_stem().unwrap().to_string_lossy().into_owned();
        faults.push(Fault { paths: patched(&patch)?, patch, name, expect });
    }
    let key = &all.finalize().to_hex()[..16];
    let base = root.join("target").join("plant");
    fs::create_dir_all(&base)?;
    let _lock = fs::File::options()
        .create(true)
        .write(true)
        .share_mode(0)
        .open(base.join("lock"))
        .context("another plant runs in this checkout")?;
    retire(&base, key)?;
    fs::write(base.join(format!("{key}.patches")), set)?;

    let start = Instant::now();
    let kept = base.join("source.index");
    let store = Store::new(&root, &base)?;
    store.prune(&root, &kept)?;
    let before = snapshot(&root, &base.join("before.index"), &kept, &store)?;
    fs::copy(&before.index, &kept)?;
    let refs = repository(&root)?;
    let outcome = planted(&plant, &faults, &root, &base, key, before);
    // The checkout and the repository are compared whatever happened in between.
    let after = snapshot(&root, &base.join("after.index"), &base.join("before.index"), &store)?;
    let changed = String::from_utf8(raw(&root, &after, &["diff-tree", "-r", "--name-only", &outcome.0, &after.tree], None)?)?;
    if !changed.trim().is_empty() {
        println!(
            "plant: the checkout changed during the plant (by another process, or a test that wrote it by its own path; the plant ran on the snapshot taken at the start):\n  {}",
            changed.trim().replace('\n', "\n  ")
        );
    }
    if repository(&root)? != refs {
        println!("plant: the repository's refs, config or worktrees changed during the plant (the overlay's repository holds its own)");
    }
    let (lines, caught) = outcome.1?;
    for line in &lines {
        println!("plant: {line}");
    }
    println!(
        "plant: {caught}/{} caught in {:.1} min{}",
        faults.len(),
        start.elapsed().as_secs_f64() / 60.,
        if changed.trim().is_empty() { format!("; checkout unchanged (tree {})", after.tree) } else { String::new() }
    );
    Ok(caught == faults.len())
}

/// Remove every other overlay whose patches are gone or changed: an overlay lives as long as
/// the patches it was made for (`<key>.patches`, each one's hash and path), so a fault plant
/// leaves nothing behind once its patch is deleted, and standing plants keep their builds.
fn retire(base: &Path, key: &str) -> Result<()> {
    for entry in fs::read_dir(base)? {
        let path = entry?.path();
        let Some(other) = path.file_name().and_then(|n| n.to_str()).and_then(|n| n.strip_suffix(".patches")) else { continue };
        if other == key {
            continue;
        }
        let live = fs::read_to_string(&path)?.lines().all(|line| {
            line.split_once('\t').is_some_and(|(hash, patch)| {
                fs::read(patch).is_ok_and(|bytes| blake3::hash(&bytes).to_hex().as_str() == hash)
            })
        });
        if !live {
            for dir in [base.join(other), base.join(format!("{other}.git"))] {
                if dir.exists() {
                    unlink_tree(&dir)?;
                }
            }
            for file in ["placed", "patches"] {
                let _ = fs::remove_file(base.join(format!("{other}.{file}")));
            }
        }
    }
    Ok(())
}

/// Build the overlay and run the test in it: the snapshot's tree, and each patch's verdict or
/// why there is none.
fn planted(
    plant: &Plant,
    faults: &[Fault],
    root: &Path,
    base: &Path,
    key: &str,
    snapshot: Snapshot,
) -> (String, Result<(Vec<String>, usize)>) {
    let tree = snapshot.tree.clone();
    let run = || -> Result<(Vec<String>, usize)> {
        let patched: BTreeSet<String> = faults.iter().flat_map(|f| f.paths.iter().cloned()).collect();
        let (artifacts, refused) = artifacts(root, &patched)?;
        for line in &refused {
            println!("plant: built in the overlay, not reused: {line}");
        }
        let stamps = artifacts.iter().map(|p| Ok((p.clone(), stamp(&root.join(p))?))).collect::<Result<_>>()?;
        let overlay = Overlay {
            stamps,
            root: root.to_owned(),
            tree: base.join(key),
            mirror: base.join("source"),
            manifest: base.join("source.json"),
            placed: base.join(format!("{key}.placed")),
            snapshot,
            artifacts,
            patched,
        };
        overlay.build(&base.join(format!("{key}.git")))?;
        println!(
            "plant: {} patches over {} paths, {} artifacts reused, overlay {}",
            faults.len(),
            overlay.patched.len(),
            overlay.artifacts.len(),
            overlay.tree.display()
        );
        overlay.verdicts(plant, faults)
    };
    (tree, run())
}

impl Overlay {
    fn build(&self, git: &Path) -> Result<()> {
        fs::create_dir_all(&self.tree)?;
        gitdir(&self.root, &self.tree, git)?;
        let mut stale: BTreeSet<String> =
            fs::read_to_string(&self.placed).unwrap_or_default().lines().map(String::from).collect();
        stale.retain(|p| !self.wanted(p));
        stale.par_iter().try_for_each(|path| remove(&self.tree, path))?;
        let placed: BTreeSet<_> = self.snapshot.blobs.keys().chain(&self.artifacts).chain(&self.patched).cloned().collect();
        fs::write(&self.placed, placed.into_iter().collect::<Vec<_>>().join("\n"))?;
        Ok(())
    }

    /// Clean source for the next run: the source folder as the snapshot, every unpatched path
    /// its file, every patched path the snapshot's own copy, newly stamped.
    fn reset(&self, stamp: &mut Stamp) -> Result<()> {
        self.mirror()?;
        self.link()?;
        self.patched.par_iter().try_for_each(|p| self.clean(p))?;
        stamp.write(self.patched.iter().map(|p| self.tree.join(p)))
    }

    fn wanted(&self, path: &str) -> bool {
        self.snapshot.blobs.contains_key(path) || self.artifacts.contains(path)
    }

    /// Make the source folder hold the snapshot and the reused artifacts, and nothing else.
    /// Run before every test run too: it writes again a file a test wrote through its link.
    fn mirror(&self) -> Result<()> {
        let mut copies: BTreeMap<String, Copy> =
            fs::read(&self.manifest).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default();
        for gone in copies.keys().filter(|p| !self.wanted(p)).cloned().collect::<Vec<_>>() {
            remove(&self.mirror, &gone)?;
            copies.remove(&gone);
        }
        let current = |path: &String, from: &str| {
            copies.get(path).is_some_and(|c| c.from == from && state(&self.mirror.join(path), from).ok().as_ref() == Some(c))
        };
        // A blob's file is named by how it was written too: an earlier source folder wrote some
        // converted (line endings), and the bytes are what the overlay must match.
        let raw_blob = |p: &String| format!("raw {}", self.snapshot.blobs[p]);
        let blobs: Vec<&String> = self.snapshot.blobs.keys().filter(|p| !current(p, &raw_blob(p))).collect();
        if !blobs.is_empty() {
            let mut prefix = source::slash(&self.mirror);
            prefix.push('/');
            let mut names = Vec::new();
            for path in &blobs {
                names.extend_from_slice(path.as_bytes());
                names.push(0);
            }
            raw(&self.root, &self.snapshot, &["checkout-index", "-f", "-z", "--stdin", &format!("--prefix={prefix}")], Some(&names))?;
            // Every file written is the checkout's bytes: no conversion came between.
            let paths: String = blobs.iter().map(|p| format!("{}\n", self.mirror.join(p).display())).collect();
            let hashed = raw(&self.root, &self.snapshot, &["hash-object", "--no-filters", "--stdin-paths"], Some(paths.as_bytes()))?;
            for (path, id) in blobs.iter().zip(String::from_utf8(hashed)?.lines()) {
                ensure!(self.snapshot.blobs[*path] == id, "{path} in the source folder is not the checkout's bytes");
            }
        }
        let mut fresh = blobs
            .into_par_iter()
            .map(|p| Ok((p.clone(), state(&self.mirror.join(p), &raw_blob(p))?)))
            .collect::<Result<Vec<_>>>()?;
        for path in &self.artifacts {
            let from = &self.stamps[path];
            ensure!(
                stamp(&self.root.join(path))? == *from,
                "{path} was built again during the plant: a plant runs on the artifacts it began with"
            );
            if !current(path, from) {
                let to = self.mirror.join(path);
                fs::create_dir_all(to.parent().unwrap())?;
                let stage = to.with_file_name(format!("{}.plant-copy", to.file_name().unwrap().to_string_lossy()));
                fs::copy(self.root.join(path), &stage).with_context(|| path.to_owned())?;
                fs::rename(&stage, &to)?;
                fresh.push((path.clone(), state(&to, from)?));
            }
        }
        copies.extend(fresh);
        fs::write(&self.manifest, serde_json::to_vec(&copies)?)?;
        Ok(())
    }

    /// Every unpatched path of the overlay is the source folder's file; a file a test made
    /// that Git would track is gone.
    fn link(&self) -> Result<()> {
        self.made()?.par_iter().filter(|p| !self.wanted(p)).try_for_each(|p| remove(&self.tree, p))?;
        self.snapshot
            .blobs
            .keys()
            .chain(&self.artifacts)
            .filter(|p| !self.patched.contains(*p))
            .collect::<Vec<_>>()
            .into_par_iter()
            .try_for_each(|path| -> Result<()> {
                let (from, to) = (self.mirror.join(path), self.tree.join(path));
                if file_id(&to).ok().is_some_and(|id| file_id(&from).ok() == Some(id)) {
                    return Ok(());
                }
                if let Err(e) = fs::remove_file(&to) {
                    ensure!(e.kind() == ErrorKind::NotFound, "{path}: {e}");
                }
                fs::create_dir_all(to.parent().unwrap())?;
                fs::hard_link(&from, &to).with_context(|| to.display().to_string())
            })
    }

    /// Put a patched path as the snapshot has it: the overlay's own copy, or absent when only
    /// a patch makes it.
    fn clean(&self, path: &String) -> Result<()> {
        if !self.wanted(path) {
            // The file alone, never the folders it leaves: links are made beside it meanwhile.
            if let Err(e) = fs::remove_file(self.tree.join(path)) {
                ensure!(e.kind() == ErrorKind::NotFound, "{path}: {e}");
            }
            return Ok(());
        }
        let to = self.tree.join(path);
        if let Err(e) = fs::remove_file(&to) {
            ensure!(e.kind() == ErrorKind::NotFound, "{path}: {e}");
        }
        fs::create_dir_all(to.parent().unwrap())?;
        fs::copy(self.mirror.join(path), &to)?;
        Ok(())
    }

    /// Files a test made in the overlay that Git would track.
    fn made(&self) -> Result<Vec<String>> {
        let out = source::git_bytes_at(&self.tree, &["ls-files", "-z", "--others", "--exclude-standard"])?;
        Ok(out.split(|b| *b == 0).filter(|n| !n.is_empty()).map(|n| String::from_utf8_lossy(n).into_owned()).collect())
    }

    fn test(&self, plant: &Plant, label: &str) -> Result<(Option<i32>, String, f64)> {
        println!("plant: {label}");
        let start = Instant::now();
        let mut cmd = Command::new(&plant.test[0]);
        cmd.args(&plant.test[1..]).current_dir(&self.tree);
        for prebuilt in suites::PREBUILT {
            if self.artifacts.contains(prebuilt.path) {
                cmd.env(prebuilt.var, self.tree.join(prebuilt.path));
            }
        }
        let (code, output) = teed(cmd, plant.timeout)?;
        Ok((code, output, start.elapsed().as_secs_f64()))
    }

    fn verdicts(&self, plant: &Plant, faults: &[Fault]) -> Result<(Vec<String>, usize)> {
        let mut stamp = Stamp(SystemTime::UNIX_EPOCH);
        self.reset(&mut stamp)?;
        let refused: Vec<String> = faults
            .iter()
            .filter_map(|fault| {
                let out = Command::new("git").args(["apply", "--check"]).arg(&fault.patch).current_dir(&self.tree).output();
                match out {
                    Ok(out) if out.status.success() => None,
                    Ok(out) => Some(format!("{} does not apply: {}", fault.name, String::from_utf8_lossy(&out.stderr).trim())),
                    Err(e) => Some(format!("{}: {e}", fault.name)),
                }
            })
            .collect();
        if !refused.is_empty() {
            return Ok((refused, 0));
        }
        let (code, _, secs) = self.test(plant, "the test without a fault")?;
        if code != Some(0) {
            return Ok((
                vec![match code {
                    Some(code) => format!("test fails without the plant (exit {code}, {secs:.1} s): it proves nothing"),
                    None => format!("test runs past {} s without the plant", plant.timeout),
                }],
                0,
            ));
        }
        let mut lines = Vec::new();
        let mut caught = 0;
        for fault in faults {
            self.reset(&mut stamp)?;
            let applied = Command::new("git").arg("apply").arg(&fault.patch).current_dir(&self.tree).status()?;
            ensure!(applied.success(), "git apply {} failed in the overlay", fault.patch.display());
            stamp.write(fault.paths.iter().map(|p| self.tree.join(p)))?;
            let (code, output, secs) = self.test(plant, &format!("the test with {}", fault.name))?;
            let missing: Vec<_> = fault.expect.iter().filter(|e| !output.contains(e.as_str())).collect();
            let name = &fault.name;
            lines.push(match code {
                Some(0) => format!("NOT CAUGHT {name}: the test passed ({secs:.1} s)"),
                None => format!("inconclusive {name}: the test ran past {} s", plant.timeout),
                Some(code) if !missing.is_empty() => {
                    format!("NOT CAUGHT {name}: the test failed (exit {code}, {secs:.1} s) without printing {missing:?}")
                }
                Some(code) => {
                    caught += 1;
                    format!("caught {name}: the test failed (exit {code}, {secs:.1} s)")
                }
            });
        }
        Ok((lines, caught))
    }
}

/// The volume and file index: the same for every hard link of one file.
fn file_id(path: &Path) -> std::io::Result<(u32, u64)> {
    use windows_sys::Win32::Storage::FileSystem::{BY_HANDLE_FILE_INFORMATION, GetFileInformationByHandle};
    let file = fs::File::open(path)?;
    let mut info: BY_HANDLE_FILE_INFORMATION = unsafe { std::mem::zeroed() };
    // SAFETY: the handle is open for the call; `info` is the structure the call fills.
    if unsafe { GetFileInformationByHandle(file.as_raw_handle(), &mut info) } == 0 {
        return Err(std::io::Error::last_os_error());
    }
    Ok((info.dwVolumeSerialNumber, (u64::from(info.nFileIndexHigh) << 32) | u64::from(info.nFileIndexLow)))
}

/// Run `cmd` contained, its output shown as it comes and returned.
fn teed(mut cmd: Command, timeout: u32) -> Result<(Option<i32>, String)> {
    let (mut reader, writer) = std::io::pipe()?;
    cmd.stdout(writer.try_clone()?).stderr(writer);
    let echo = std::thread::spawn(move || {
        let (mut all, mut buf) = (Vec::new(), [0; 8192]);
        while let Ok(n @ 1..) = reader.read(&mut buf) {
            let _ = std::io::stdout().write_all(&buf[..n]);
            all.extend_from_slice(&buf[..n]);
        }
        String::from_utf8_lossy(&all).into_owned()
    });
    let stats = contain::run(&mut cmd, timeout);
    drop(cmd);
    let output = echo.join().map_err(|_| anyhow::anyhow!("output reader failed"))?;
    Ok((stats?.exit_code, output))
}

fn git_with_index(root: &Path, index: &Path, store: &Store, args: &[&str], input: Option<&[u8]>) -> Result<Vec<u8>> {
    fs::create_dir_all(&store.objects)?;
    let mut child = Command::new("git")
        .args(args)
        .current_dir(root)
        .env("GIT_INDEX_FILE", index)
        .env("GIT_OBJECT_DIRECTORY", &store.objects)
        .env("GIT_ALTERNATE_OBJECT_DIRECTORIES", &store.repository)
        .stdin(if input.is_some() { Stdio::piped() } else { Stdio::null() })
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()?;
    // Fed from its own thread: git answers line by line, and a full output pipe would stop it
    // reading the rest.
    let out = std::thread::scope(|scope| {
        if let Some(input) = input {
            let mut stdin = child.stdin.take().unwrap();
            scope.spawn(move || stdin.write_all(input));
        }
        child.wait_with_output()
    })?;
    ensure!(out.status.success(), "git {}: {}", args.join(" "), String::from_utf8_lossy(&out.stderr));
    Ok(out.stdout)
}

/// An artifact's length and time, which Cargo changes whenever it writes it.
fn stamp(path: &Path) -> Result<String> {
    let meta = fs::metadata(path)?;
    Ok(format!("artifact {} {:?}", meta.len(), meta.modified()?))
}

/// Git on a snapshot's index with no conversion: no line-ending change (core.autocrlf off) and
/// no attributes (read from the empty tree), so blobs and files are the checkout's bytes.
fn raw(root: &Path, snapshot: &Snapshot, args: &[&str], input: Option<&[u8]>) -> Result<Vec<u8>> {
    let attr = format!("--attr-source={}", snapshot.bare);
    let all: Vec<&str> = [attr.as_str(), "-c", "core.autocrlf=false"].into_iter().chain(args.iter().copied()).collect();
    git_with_index(root, &snapshot.index, &snapshot.store, &all, input)
}

/// The checkout's source now, byte for byte: every working file Git does not ignore, added
/// without conversion into a temporary index begun from `seed` (an index of the same kind, so
/// `git add` hashes again only files whose stat data changed; none, a fresh one).
fn snapshot(root: &Path, index: &Path, seed: &Path, store: &Store) -> Result<Snapshot> {
    match fs::copy(seed, index) {
        Err(e) if e.kind() == ErrorKind::NotFound => {
            if let Err(e) = fs::remove_file(index) {
                ensure!(e.kind() == ErrorKind::NotFound, "{}: {e}", index.display());
            }
        }
        other => {
            other?;
        }
    }
    let bare = String::from_utf8(git_with_index(root, index, store, &["mktree"], Some(b""))?)?.trim().to_owned();
    let mut snapshot = Snapshot { tree: String::new(), index: index.to_owned(), blobs: BTreeMap::new(), bare, store: store.clone() };
    raw(root, &snapshot, &["add", "-A"], None)?;
    snapshot.tree = String::from_utf8(raw(root, &snapshot, &["write-tree"], None)?)?.trim().to_owned();
    let listing = raw(root, &snapshot, &["ls-files", "-s", "-z"], None)?;
    for entry in listing.split(|b| *b == 0).filter(|e| !e.is_empty()) {
        let entry = String::from_utf8_lossy(entry);
        let (meta, path) = entry.split_once('\t').context("malformed git ls-files -s")?;
        let mut fields = meta.split(' ');
        let (mode, blob) = (fields.next().unwrap_or_default(), fields.next().unwrap_or_default());
        ensure!(mode == "100644" || mode == "100755", "plant overlays regular files only: {path} is mode {mode}");
        snapshot.blobs.insert(path.to_owned(), blob.to_owned());
    }
    Ok(snapshot)
}

/// The repository's refs, config and worktree list: what an overlay's Git could have written.
fn repository(root: &Path) -> Result<blake3::Hash> {
    let common = PathBuf::from(source::git_at(root, &["rev-parse", "--path-format=absolute", "--git-common-dir"])?.trim());
    let mut all = blake3::Hasher::new();
    all.update(&source::git_bytes_at(root, &["for-each-ref", "--format=%(objectname) %(refname)"])?);
    all.update(&fs::read(common.join("config"))?);
    all.update(&source::git_bytes_at(root, &["worktree", "list", "--porcelain"])?);
    Ok(all.finalize())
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

/// Why no artifact of one profile folder may be reused, or None: a patched path its build
/// scripts watch, or a compile-time variable whose value here differs from its build's.
fn profile_refusal(root: &Path, workspace: &Path, packages: &[PathBuf], profile: &Path, patched: &BTreeSet<String>) -> Result<Option<String>> {
    let name = profile.file_name().unwrap().to_string_lossy();
    // Variables build scripts set for their crates (`rustc-env`): not the environment's.
    let mut scripted = BTreeSet::new();
    for script in fs::read_dir(profile.join("build")).into_iter().flatten() {
        let Ok(text) = fs::read_to_string(script?.path().join("output")) else { continue };
        scripted.extend(
            text.lines()
                .filter_map(|l| l.strip_prefix("cargo:rustc-env=").or_else(|| l.strip_prefix("cargo::rustc-env=")))
                .filter_map(|kv| kv.split_once('=').map(|(k, _)| k.to_owned())),
        );
        for watched in text.lines().filter_map(|l| l.strip_prefix("cargo:rerun-if-changed=").or_else(|| l.strip_prefix("cargo::rerun-if-changed="))) {
            let watched = Path::new(watched);
            let inputs: Vec<String> = if watched.is_absolute() {
                relative(root, watched).into_iter().collect()
            } else {
                packages.iter().filter_map(|p| relative(root, &p.join(watched))).collect()
            };
            if let Some(p) = patched.iter().find(|p| inputs.iter().any(|i| *p == i || p.starts_with(&format!("{i}/")))) {
                return Ok(Some(format!("{}: a build script watches {p}", relative(root, workspace).unwrap_or_default())));
            }
        }
    }
    for dir in [profile.join("deps"), profile.join("examples")] {
        for info in fs::read_dir(&dir).into_iter().flatten() {
            let info = info?.path();
            if info.extension().is_none_or(|e| e != "d") {
                continue;
            }
            for dep in fs::read_to_string(&info)?.lines().filter_map(|l| l.strip_prefix("# env-dep:")) {
                let (var, value) = dep.split_once('=').map_or((dep, None), |(k, v)| (k, Some(unescape(v))));
                let value = value.as_deref();
                // Cargo sets these for each crate, build scripts the scripted; the rest come
                // from the environment.
                if var.starts_with("CARGO") || var == "OUT_DIR" || scripted.contains(var) {
                    continue;
                }
                if std::env::var(var).ok().as_deref() != value {
                    return Ok(Some(format!("{name}: built with {var} = {value:?}, here {:?}", std::env::var(var).ok())));
                }
            }
        }
    }
    Ok(None)
}

/// An `env-dep` value as rustc writes it: a backslash and a newline escaped by a backslash.
fn unescape(value: &str) -> String {
    let mut out = String::new();
    let mut chars = value.chars();
    while let Some(c) = chars.next() {
        match (c, c == '\\') {
            (_, true) => match chars.next() {
                Some('n') => out.push('\n'),
                Some(other) => out.push(other),
                None => out.push('\\'),
            },
            (c, false) => out.push(c),
        }
    }
    out
}

/// The checkout's Cargo artifacts the overlay can take as built: each with the DLLs beside it.
/// Returns them, and why each other artifact is not taken.
fn artifacts(root: &Path, patched: &BTreeSet<String>) -> Result<(BTreeSet<String>, Vec<String>)> {
    let configured = patched.iter().find(|p| CARGO_CONFIG.iter().any(|c| p.rsplit('/').next() == Some(c)));
    let manifests = source::git_at(root, &["ls-files", "-z", "--", "Cargo.toml", "*/Cargo.toml"])?;
    let packages: Vec<PathBuf> =
        manifests.split('\0').filter(|m| !m.is_empty()).map(|m| root.join(m).parent().unwrap().to_owned()).collect();
    let mut taken = BTreeSet::new();
    let mut refused = Vec::new();
    let mut folders = BTreeSet::new();
    for workspace in packages.iter().filter(|p| p.join("target").is_dir()) {
        let members: Vec<PathBuf> = packages.iter().filter(|p| p.starts_with(workspace)).cloned().collect();
        for profile in fs::read_dir(workspace.join("target"))? {
            let profile = profile?.path();
            if workspace == root && profile.file_name().is_none_or(|n| n != contain::TESTS_PROFILE) {
                continue;
            }
            let mut infos = Vec::new();
            for dir in [profile.clone(), profile.join("examples")] {
                for entry in fs::read_dir(&dir).into_iter().flatten() {
                    let path = entry?.path();
                    if path.extension().is_some_and(|e| e == "d") && path.is_file() {
                        infos.push(path);
                    }
                }
            }
            if infos.is_empty() {
                continue;
            }
            let shared = match configured {
                Some(c) => Some(format!("the patch changes {c}")),
                None => profile_refusal(root, workspace, &members, &profile, patched)?,
            };
            for info in infos {
                let (targets, inputs) = parse_dep_info(&fs::read_to_string(&info)?)?;
                // An example's dep-info names itself among its targets.
                for artifact in targets.into_iter().filter(|t| t.extension().is_none_or(|e| e != "d")) {
                    let Some(rel) = relative(root, &artifact) else { continue };
                    let Ok(built) = fs::metadata(&artifact).and_then(|m| m.modified()) else { continue };
                    let mut why = shared.clone().map(|s| format!("{rel}: {s}"));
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

fn state(path: &Path, from: &str) -> Result<Copy> {
    let meta = fs::metadata(path)?;
    Ok(Copy {
        from: from.into(),
        len: meta.len(),
        modified: meta.modified()?,
    })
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

/// The overlay's own repository: the checkout's HEAD, index and config over a copy of the
/// repository's refs, its objects borrowed (`objects/info/alternates`). Refs, config and
/// worktrees written there stay there; each build starts it again from the repository.
fn gitdir(root: &Path, tree: &Path, git: &Path) -> Result<()> {
    let own = PathBuf::from(source::git_at(root, &["rev-parse", "--absolute-git-dir"])?.trim());
    let common = PathBuf::from(source::git_at(root, &["rev-parse", "--path-format=absolute", "--git-common-dir"])?.trim());
    if git.exists() {
        unlink_tree(git)?;
    }
    for dir in ["refs/heads", "refs/tags", "objects/info"] {
        fs::create_dir_all(git.join(dir))?;
    }
    fs::write(git.join("objects/info/alternates"), format!("{}\n", source::slash(&common.join("objects"))))?;
    fs::copy(own.join("HEAD"), git.join("HEAD"))?;
    fs::copy(own.join("index"), git.join("index"))?;
    fs::copy(common.join("config"), git.join("config"))?;
    let refs = source::git_at(root, &["for-each-ref", "--format=%(objectname) %(refname)"])?;
    fs::write(git.join("packed-refs"), format!("# pack-refs with: sorted\n{refs}"))?;
    fs::write(tree.join(".git"), format!("gitdir: {}\n", source::slash(git)))?;
    Ok(())
}

/// Delete a folder of ours: every link in it (a symlink or junction) is removed as a link,
/// never followed.
fn unlink_tree(dir: &Path) -> Result<()> {
    for entry in fs::read_dir(dir)? {
        let path = entry?.path();
        let kind = fs::symlink_metadata(&path)?.file_type();
        if kind.is_symlink() {
            fs::remove_dir(&path).or_else(|_| fs::remove_file(&path))?;
        } else if kind.is_dir() {
            unlink_tree(&path)?;
        } else {
            fs::remove_file(&path)?;
        }
    }
    fs::remove_dir(dir)?;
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
        assert_eq!(unescape(r"\\lib.rs\nx"), "\\lib.rs\nx");
        assert_eq!(
            inputs,
            ["S:\\a\\src/m.rs", "C:\\Users\\x\\.cargo\\r\\lib.rs", "S:\\a\\b c.lua"].map(PathBuf::from)
        );
    }

    #[test]
    fn a_profile_is_refused_for_a_watched_path_or_a_changed_variable() -> Result<()> {
        let root = std::env::temp_dir().join(format!("wc-dev-plant-profile-{}", std::process::id()));
        let workspace = root.join("crates/nav");
        let profile = workspace.join("target/release");
        fs::create_dir_all(profile.join("build/nav-1"))?;
        fs::create_dir_all(profile.join("deps"))?;
        let source = workspace.join("recast/Source");
        fs::write(profile.join("build/nav-1/output"), format!("cargo:rerun-if-changed={}\ncargo:rerun-if-changed=build.rs\n", source.display()))?;
        let check = |paths: &[&str]| {
            profile_refusal(&root, &workspace, std::slice::from_ref(&workspace), &profile, &paths.iter().map(|p| p.to_string()).collect())
        };
        assert!(check(&["crates/nav/recast/Source/New.cpp"])?.is_some(), "a file added under a watched folder");
        assert!(check(&["crates/nav/build.rs"])?.is_some(), "a watched path relative to its package");
        assert_eq!(check(&["crates/nav/src/lib.rs", "crates/nav/recast/SourceX/a.cpp"])?, None);
        fs::write(profile.join("deps/nav-2.d"), "x.rlib: src/lib.rs\n\n# env-dep:WC_PLANT_UNSET_VARIABLE=1.0\n# env-dep:CARGO_PKG_NAME=nav\n")?;
        assert!(check(&[])?.is_some_and(|w| w.contains("WC_PLANT_UNSET_VARIABLE")));
        fs::write(profile.join("deps/nav-2.d"), "x.rlib: src/lib.rs\n\n# env-dep:WC_PLANT_UNSET_VARIABLE\n")?;
        assert_eq!(check(&[])?, None, "unset at its build and here");
        unlink_tree(&root)?;
        Ok(())
    }
}
