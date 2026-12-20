//! A test keeps the tree where it ran. A skipped edit can renumber later
//! prototypes, so compare the recorded source directly with the new one.
use super::{Environment, Inputs, Repo, Scratch, evidence::{self, Binary, Digest, Input, Test},
    hash_suite_inputs, receipt::{self, Receipt, Suite}};
use crate::{coverage::bytecode, graph::Set, source, suites};
use anyhow::{Context, Result, ensure};
use serde::{Deserialize, Serialize};
use std::{collections::{BTreeMap, HashMap}, fs, path::{Path, PathBuf}};

#[derive(Serialize, Deserialize)]
struct Trace {
    tree: String,
    files: Vec<(String, Input, Vec<(u32, Digest)>)>,
}

impl Trace {
    fn from_tests(tree: &str, rows: Vec<Test>) -> Self {
        let mut files = Vec::new();
        for test in rows {
            let mut hits: HashMap<&str, Vec<_>> = HashMap::new();
            for (name, slot, hash) in &test.evidence.functions {
                hits.entry(name).or_default().push((*slot, *hash));
            }
            for (path, input) in test.evidence.files {
                if Path::new(&path).is_absolute() { continue }
                let calls = match &input {
                    Input::Lua(_, source) => hits.get(source.as_str()).cloned().unwrap_or_default(),
                    _ => Vec::new(),
                };
                files.push((path, input, calls));
            }
        }
        Self { tree: tree.into(), files }
    }

    fn read(dir: &Path, digest: Digest) -> Option<Self> {
        let bytes = fs::read(dir.join(blake3::Hash::from(digest).to_hex().as_str())).ok()?;
        if blake3::hash(&bytes).as_bytes() != &digest { return None }
        bincode::deserialize(&bytes).ok()
    }

    fn save(&self, dir: &Path) -> Result<Digest> {
        let bytes = bincode::serialize(self)?;
        let hash = blake3::hash(&bytes);
        Scratch::new(dir)?.publish(&dir.join(hash.to_hex().as_str()), &bytes)?;
        Ok(hash.into())
    }
}

// OP_CLOSURE refers to a child within its parent, not to a preorder slot.
fn unchanged(before: &[u8], after: &[u8]) -> Result<HashMap<u32, Digest>> {
    let a = bytecode::compile(before)?;
    let b = bytecode::compile(after)?;
    let children = |functions: &[bytecode::Function]| {
        let mut tree = vec![vec![]; functions.len()];
        for (i, f) in functions.iter().enumerate().skip(1) {
            tree[f.parent.unwrap() as usize].push(i);
        }
        tree
    };
    let (left, right) = (children(&a), children(&b));
    let mut same = HashMap::new();
    let mut pending = vec![(0, 0)];
    while let Some((i, j)) = pending.pop() {
        if a[i].hash == b[j].hash {
            same.insert(i as u32, a[i].hash);
        }
        pending.extend(left[i].iter().copied().zip(right[j].iter().copied()));
    }
    Ok(same)
}

struct Diff<'a> {
    root: &'a Path,
    changed: &'a Set,
    explicit: &'a Set,
    ancestors: Set,
    functions: HashMap<(String, Digest), HashMap<u32, Digest>>,
    listings: HashMap<String, Option<Digest>>,
}

impl<'a> Diff<'a> {
    fn new(root: &'a Path, changed: &'a Set, explicit: &'a Set) -> Self {
        let ancestors = changed.iter().flat_map(|p| Path::new(p).ancestors().map(source::slash)).collect();
        Self { root, changed, explicit, ancestors, functions: HashMap::new(), listings: HashMap::new() }
    }

    fn touches(&mut self, trace: &Trace, companion: bool, hasher: &super::FileHasher) -> bool {
        trace.files.iter().any(|(path, input, calls)| {
            if self.explicit.contains(path) { return true }
            if matches!(input, Input::Companion) { return companion }
            if !self.ancestors.contains(path) { return false }
            let path_on_disk = self.root.join(path);
            let file = path_on_disk.as_path();
            match input {
                Input::Directory(hash) => {
                    let current = self.listings.entry(path.clone()).or_insert_with(|| {
                        let names = fs::read_dir(file).ok()?.map(|e| e.ok().map(|e| e.file_name()))
                            .collect::<Option<Vec<_>>>()?;
                        Some(evidence::listing(names))
                    });
                    return *current != Some(*hash)
                }
                Input::Missing => return !matches!(file.try_exists(), Ok(false)),
                Input::Folder => return !file.is_dir(),
                Input::Error(_) => return true,
                _ if !self.changed.contains(path) => return false,
                _ => {}
            }
            let Some(current) = hasher.hash_opt(file) else { return true };
            match input {
                Input::Data(hash) | Input::Probe(hash) => current != Some(*hash),
                Input::Lua(hash, _) if current == Some(*hash) => false,
                Input::Lua(hash, _) => {
                    let same = self.functions.entry((path.clone(), *hash)).or_insert_with(|| {
                        let diff = || -> Result<_> {
                            let old = source::git_bytes_at(self.root, &["cat-file", "blob", &format!("{}:{path}", trace.tree)])?;
                            ensure!(blake3::hash(&old).as_bytes() == hash, "unmatched source");
                            unchanged(&old, &fs::read(file)?)
                        };
                        diff().unwrap_or_default()
                    });
                    !calls.iter().any(|(i, _)| *i == 0) || calls.iter().any(|(i, h)| same.get(i) != Some(h))
                }
                _ => true,
            }
        })
    }
}

#[derive(Default)]
pub(super) struct Selection {
    pub exact: HashMap<&'static str, Set>,
    pub companion: Set,
    pub receipt: Receipt,
    pub tree: String,
    dir: PathBuf,
}

// Seal the complete libtest inventory with the compiler inputs. A missing
// entry in the index must invalidate the target, never silently drop a test.
fn build(name: &str, inputs: &Inputs, env: &Environment, repo: &Repo, suite: &Suite) -> Option<Digest> {
    let inventory = blake3::hash(&bincode::serialize(&suite.passed).ok()?);
    hash_suite_inputs(name, inputs.compiled().into_iter().map(PathBuf::from).collect(), inventory.as_bytes(), Some(env), repo.hasher())
}

impl Selection {
    pub fn changed(repo: &mut Repo, base: &str, changed: &Set, explicit: &Set, env: &Environment, checks: &mut Vec<&'static str>) -> Result<Self> {
        let dir = receipt::directory(&source::checkout()?);
        let tree = source::git(&["rev-parse", &format!("{base}^{{tree}}")])?;
        let mut result = Self { receipt: Receipt::read(&dir, tree.trim()), dir, ..Self::default() };
        if changed.is_empty() { return Ok(result) }
        let mut diff = Diff::new(Path::new("."), changed, explicit);
        for name in suites::WOWSIM_ALL {
            let label = suites::label(name);
            let Some(prior) = result.receipt.suites.get(&label).filter(|s| !s.passed.is_empty() && s.build.is_some()) else {
                checks.push(name);
                continue
            };
            let inputs = repo.inputs(name)?;
            if !inputs.compiled().is_disjoint(explicit) || prior.build != build(name, &inputs, env, repo, prior) {
                checks.push(name);
                continue
            }
            let companion = super::needs_binary(name) && !repo.inputs(suites::BINARY)?.compiled().is_disjoint(changed);
            let mut names = Set::new();
            for (test, digest) in &prior.passed {
                let trace = digest.and_then(|d| Trace::read(&result.dir, d));
                if trace.as_ref().is_none_or(|t| diff.touches(t, companion, repo.hasher())) {
                    names.insert(test.clone());
                    if trace.is_none_or(|t| t.files.iter().any(|(_, input, _)| matches!(input, Input::Companion))) {
                        result.companion.insert(name.into());
                    }
                }
            }
            if !names.is_empty() {
                checks.push(name);
                result.exact.insert(name, names);
            }
        }
        Ok(result)
    }

    pub fn record(&self, name: &str, repo: &Repo, inputs: &Inputs, passed: Set, records: &Path, log: &Path) -> Result<Suite> {
        let mut binaries = HashMap::new();
        for message in super::inputs::artifacts(&fs::read(log)?) {
            let Some(path) = message["executable"].as_str() else { continue };
            let target = message["target"]["name"].as_str().context("missing target name")?;
            let harness = message["profile"]["test"] == true;
            binaries.insert((target.to_owned(), harness), *blake3::hash(&fs::read(path)?).as_bytes());
        }
        let mut tests: BTreeMap<String, Vec<Test>> = BTreeMap::new();
        for row in super::test_records(records)? {
            let (_, test) = row.name.split_once("::").context("missing target")?;
            tests.entry(test.into()).or_default().push(row);
        }
        let mut suite = Suite::default();
        ensure!(!passed.is_empty(), "no test results for {name}");
        if self.exact.contains_key(name) {
            suite.passed = self.receipt.suites[&suites::label(name)].passed.clone();
        }
        ensure!(tests.keys().all(|n| passed.contains(n)), "unexpected test evidence for {name}");
        for test in passed {
            let rows = tests.remove(&test).unwrap_or_default();
            let valid = rows.iter().all(|row| match row.binary {
                Binary::Harness(hash) => binaries.get(&(row.name.split_once("::").unwrap().0.into(), true)) == Some(&hash),
                Binary::Simulator(hash) => binaries.get(&("wowsim".into(), false)) == Some(&hash),
            });
            let digest = if valid && rows.iter().filter(|r| matches!(r.binary, Binary::Harness(_))).count() == 1 {
                Some(Trace::from_tests(&self.tree, rows).save(&self.dir)?)
            } else { None };
            suite.passed.insert(test, digest);
        }
        suite.build = build(name, inputs, &super::environment(), repo, &suite);
        Ok(suite)
    }
}

#[test]
fn only_executed_prototypes_and_raw_readers_follow_an_edit() -> Result<()> {
    let tmp = tempfile::tempdir()?;
    let root = tmp.path();
    let path = "addon.lua";
    let file = root.join(path);
    let before = b"function f() return 1 end function g() return 2 end";
    fs::write(&file, before)?;
    for args in [["init", "-q"], ["add", path]] { source::git_at(root, &args)?; }
    let tree = source::git_at(root, &["write-tree"])?;
    let functions = bytecode::compile(before)?;
    let hash = blake3::hash(before).into();
    let caller = |slot: usize| Trace::from_tests(tree.trim(), vec![Test {
        name: "lua::test".into(), binary: Binary::Harness([1; 32]), cpu_ns: 0,
        evidence: evidence::Evidence {
            files: [(path.into(), Input::Lua(hash, "@chunk".into()))].into(),
            functions: [0, slot].map(|i| ("@chunk".into(), i as u32, functions[i].hash)).into(),
        },
    }]);
    let read = |input| Trace { tree: tree.clone(), files: vec![(path.into(), input, vec![])] };
    let (f, g) = (caller(1), caller(2));
    let key = g.save(root)?;
    let raw = read(Input::Data(hash));
    for (source, expected) in [
        (std::str::from_utf8(before)?, [false, false, false]),
        ("function f() return 3 end function g() return 2 end", [true, false, true]),
        ("function f() return function() end end function g() return 2 end", [true, false, true]),
        ("function f() return function() end end function g() return 3 end", [true, true, true]),
        ("\nfunction f() return 1 end function g() return 2 end", [true, true, true]),
        ("invalid !", [true, true, true]),
    ] {
        fs::write(&file, source)?;
        let changed = [path.to_owned()].into();
        let hasher = super::FileHasher::default();
        let explicit = Set::new();
        let mut diff = Diff::new(root, &changed, &explicit);
        let g = Trace::read(root, key).unwrap();
        assert_eq!([&f, &g, &raw].map(|t| diff.touches(t, false, &hasher)), expected, "{source}");
        assert!(diff.touches(&read(Input::Missing), false, &hasher));
        assert!(diff.touches(&read(Input::Probe([0; 32])), false, &hasher));
    }
    fs::write(root.join(blake3::Hash::from(key).to_hex().as_str()), "corrupt")?;
    assert!(Trace::read(root, key).is_none());
    Ok(())
}

#[test]
fn a_partial_pass_refreshes_only_its_own_evidence() -> Result<()> {
    let tmp = tempfile::tempdir()?;
    let dir = tmp.path();
    let records = dir.join("records");
    fs::create_dir(&records)?;
    let repo = super::tests::checkout()?;
    let inputs = Inputs::default();
    let mut selection = Selection { dir: dir.into(), tree: "source".into(), ..Selection::default() };
    let exe = std::env::current_exe()?;
    let hash = blake3::hash(&fs::read(&exe)?).into();
    let log = dir.join("artifacts");
    let artifact = |name: &str, test| serde_json::json!({
        "reason":"compiler-artifact", "target":{"name":name}, "profile":{"test":test}, "executable":exe,
    });
    fs::write(&log, format!("{}\n{}", artifact("agent", true), artifact("wowsim", false)))?;
    let write = |file: &str, test: &str, binary, input| -> Result<()> {
        let row = Test {
            name: format!("agent::{test}"), binary, cpu_ns: 0,
            evidence: evidence::Evidence {
                files: [("input".into(), input)].into(), ..Default::default()
            },
        };
        Ok(fs::write(records.join(file), bincode::serialize(&row)?)?)
    };
    write("caller", "caller", Binary::Harness(hash), Input::Missing)?;
    write("child", "caller", Binary::Simulator(hash), Input::Companion)?;
    write("kept", "kept", Binary::Harness(hash), Input::Missing)?;
    write("stale", "stale", Binary::Harness([0; 32]), Input::Missing)?;
    let passed = ["caller", "stale", "missing", "kept"].map(String::from).into();
    let suite = selection.record(suites::AGENT, &repo, &inputs, passed, &records, &log)?;
    let saved = suite.passed["caller"].unwrap();
    assert_eq!(Trace::read(dir, saved).unwrap().files.len(), 2);
    assert!(suite.passed["stale"].is_none() && suite.passed["missing"].is_none());
    let kept = suite.passed["kept"].unwrap();
    assert!(suite.build.is_some());
    selection.receipt.suites.insert(suites::label(suites::AGENT), suite);
    let exact = Set::from(["caller".into()]);
    selection.exact.insert(suites::AGENT, exact.clone());
    fs::remove_file(records.join("stale"))?;
    fs::remove_file(records.join("kept"))?;
    write("child", "caller", Binary::Simulator([0; 32]), Input::Companion)?;
    let refreshed = selection.record(suites::AGENT, &repo, &inputs, exact, &records, &log)?;
    assert_eq!(refreshed.passed.len(), 4);
    assert_eq!(refreshed.passed["kept"], Some(kept));
    assert!(refreshed.passed["caller"].is_none());
    Ok(())
}
