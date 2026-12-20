//! Offline only. Apply historical first-parent edits to a single measured simulator population.
use super::{Inputs, Repo, Scratch, evidence::{Binary, Digest, Evidence, Input, Test}, matches_filter, record_path};
use crate::{contain, coverage::bytecode, graph::Set, source, suites};
use anyhow::{Context, Result, ensure};
use std::{collections::{BTreeMap, HashMap}, fs, path::Path};

#[derive(Default)]
struct Change {
    paths: Set,
    listings: Set,
    bodies: HashMap<String, Bodies>,
}

struct Bodies {
    versions: [Digest; 2],
    roots: [Digest; 2],
    changed: [Vec<(u32, Digest, u32)>; 2],
}

fn bodies(before: &[u8], after: &[u8]) -> Result<Bodies> {
    let versions = [before, after].map(|s| blake3::hash(s).into());
    let a = bytecode::compile(before)?;
    let b = bytecode::compile(after)?;
    let mut changed = [Vec::new(), Vec::new()];
    // OP_CLOSURE uses a child index local to its parent. Inserting a grandchild
    // changes the preorder numbers of later siblings without changing their code.
    let children = |functions: &[bytecode::Function]| {
        let mut tree = vec![vec![]; functions.len()];
        for (i, f) in functions.iter().enumerate().skip(1) {
            tree[f.parent.unwrap() as usize].push(i);
        }
        tree
    };
    let (left, right) = (children(&a), children(&b));
    let mut pending = vec![(0, 0)];
    while let Some((i, j)) = pending.pop() {
        if a[i].hash != b[j].hash {
            changed[0].push((i as u32, a[i].hash, a[i].start));
            changed[1].push((j as u32, b[j].hash, b[j].start));
        }
        // Adding or removing a child changes the parent's closure instructions.
        pending.extend(left[i].iter().copied().zip(right[j].iter().copied()));
    }
    Ok(Bodies { versions, roots: [a[0].hash, b[0].hash], changed })
}

impl Change {
    fn reasons(&self, evidence: &Evidence) -> Set {
        let mut reasons = Set::new();
        for (path, input) in &evidence.files {
            if matches!(input, Input::Directory(_)) && self.listings.contains(path) {
                reasons.insert(format!("list {path}"));
            }
            if !self.paths.contains(path) { continue }
            if let Input::Lua(hash, name) = input && let Some(diff) = self.bodies.get(path) {
                if diff.changed[0].is_empty() { continue }
                let Some(side) = diff.versions.iter().position(|h| h == hash) else {
                    reasons.insert(format!("other revision {path}"));
                    continue;
                };
                if !evidence.functions.contains(&(name.clone(), 0, diff.roots[side])) {
                    reasons.insert(format!("unmatched chunk {path}"));
                    continue;
                }
                for &(slot, hash, line) in &diff.changed[side] {
                    if evidence.functions.contains(&(name.clone(), slot, hash)) {
                        reasons.insert(format!("{path}:{line}"));
                    }
                }
            } else {
                reasons.insert(format!("read {path}"));
            }
        }
        reasons
    }
}

fn history(base: &str, lua: &Set) -> Result<Vec<(String, Change)>> {
    let log = source::git(&["log", "--first-parent", "--merges", "--diff-merges=first-parent",
        "--raw", "-t", "-z", "--no-renames", "--format=!%H", "--no-abbrev", "-50", base, "--"])?;
    let mut fields = log.split_terminator('\0');
    let mut edits = Vec::new();
    while let Some(field) = fields.next() {
        let field = field.trim();
        if field.is_empty() { continue }
        if let Some(id) = field.strip_prefix('!') {
            edits.push((id.to_owned(), Change::default()));
            continue;
        }
        let (_, edit) = edits.last_mut().context("missing merge")?;
        let path = fields.next().context("missing diff path")?;
        let entries = field.split_whitespace().collect::<Vec<_>>();
        let [old, new, from, to, status] = entries[..] else { anyhow::bail!("invalid git record {field}") };
        if status != "M" {
            edit.listings.insert(source::slash(Path::new(path).parent().unwrap()));
        }
        if old == ":040000" || new == "040000" {
            if status != "M" { edit.paths.insert(path.into()); }
            continue;
        }
        if from == to { continue }
        edit.paths.insert(path.into());
        if status == "M" && lua.contains(path) {
            let a = source::git_bytes(&["cat-file", "blob", from])?;
            let b = source::git_bytes(&["cat-file", "blob", to])?;
            // Syntax failures invalidate every loader of the file.
            if let Ok(diff) = bodies(&a, &b) {
                edit.bodies.insert(path.into(), diff);
            }
        }
    }
    Ok(edits)
}

struct Suite {
    name: &'static str,
    inputs: Inputs,
    tests: Vec<Test>,
}

#[derive(Default, serde::Serialize)]
struct Cost {
    cpu_ns: u64,
    baseline: bool,
    reasons: Set,
}

fn measure<'a>(edit: &Change, checks: &[&str], population: &'a [Suite]) -> BTreeMap<&'a str, Cost> {
    let mut costs: BTreeMap<&str, Cost> = BTreeMap::new();
    for suite in population {
        let inputs = &suite.inputs;
        let compiled = inputs.compiled();
        let binary = compiled.intersection(&edit.paths).next();
        let companion = !inputs.companion().is_disjoint(&edit.paths);
        for test in &suite.tests {
            let part = inputs.subset().filter(|cmd| matches_filter(cmd, &test.name));
            let row = costs.entry(&test.name).or_default();
            row.cpu_ns += test.cpu_ns;
            row.baseline |= checks.contains(&suite.name) || part.is_some_and(|p| checks.contains(&p));
            row.reasons.extend(edit.reasons(&test.evidence));
            if let Some(path) = binary {
                row.reasons.insert(format!("build {path}"));
            } else if companion && (inputs.subset().is_none() || part.is_some()) {
                row.reasons.insert("companion".into());
            }
        }
    }
    costs
}

struct Build {
    harnesses: HashMap<String, Digest>,
    simulator: Digest,
}

impl Build {
    fn current() -> Result<Self> {
        let scratch = Scratch::new(Path::new(super::LOCAL_CACHE))?;
        let log = scratch.0.join("build");
        let targets = super::scoped_no_run(suites::WOWSIM_PREFIX, &suites::WOWSIM_ALL);
        let mut cmd = super::command(&targets, &super::environment())?;
        cmd.arg("--message-format=json-render-diagnostics").stdout(fs::File::create(&log)?);
        ensure!(contain::run(&mut cmd)?.exit_code == Some(0), "building simulator replay targets failed");
        let mut harnesses = HashMap::new();
        let mut simulator = None;
        for msg in super::inputs::artifacts(&fs::read(log)?) {
            let Some(exe) = msg["executable"].as_str() else { continue };
            let name = msg["target"]["name"].as_str().context("missing Cargo target name")?;
            let hash = *blake3::hash(&fs::read(exe).with_context(|| exe.to_owned())?).as_bytes();
            if msg["profile"]["test"] == true {
                ensure!(harnesses.insert(name.into(), hash).is_none(), "duplicate test target {name}");
            } else if name == "wowsim" {
                simulator = Some(hash);
            }
        }
        Ok(Self { harnesses, simulator: simulator.context("missing simulator executable")? })
    }

    fn validate(&self, tests: &[Test]) -> Result<()> {
        ensure!(!tests.is_empty(), "empty test recording");
        for test in tests {
            let (target, _) = test.name.split_once("::").context("missing test target")?;
            let matches = match test.binary {
                Binary::Harness(hash) => self.harnesses.get(target) == Some(&hash),
                Binary::Simulator(hash) => hash == self.simulator,
            };
            ensure!(matches, "stale executable for {}", test.name);
        }
        Ok(())
    }
}

pub fn run(base: &str) -> Result<()> {
    let build = Build::current()?;
    let mut repo = Repo::new(Path::new("."), super::pass_cache_dir(), &Set::new())?;
    let mut manifests = HashMap::new();
    let mut population = Vec::new();
    let mut lua = Set::new();
    for name in suites::WOWSIM_ALL {
        let label = suites::label(name);
        let bytes = fs::read(record_path(name)).with_context(|| format!("missing recording for {label}"))?;
        let tests: Vec<Test> = bincode::deserialize(&bytes).with_context(|| format!("invalid recording for {label}"))?;
        build.validate(&tests).with_context(|| format!("refresh {label} with wc-dev verify --suite {label} --strict"))?;
        for test in &tests {
            for (path, kind) in &test.evidence.files {
                if matches!(kind, Input::Lua(..)) { lua.insert(path.clone()); }
            }
        }
        let inputs = repo.inputs(name)?;
        manifests.insert(name, inputs.loaded(&tests));
        population.push(Suite { name, inputs, tests });
    }
    for (id, edit) in history(base, &lua)? {
        let checks = repo.affected(&edit.paths, |name, _, _| manifests.get(name).cloned())?;
        let costs = measure(&edit, &checks, &population);
        println!("{}", serde_json::json!({"merge":id, "checks":checks, "tests":costs}));
    }
    Ok(())
}

#[test]
fn untouched_files_need_only_lint_and_a_closure_edit_only_its_callers() -> Result<()> {
    let path = "addon/Example/Main.lua";
    let before = b"function f() return 1 end function g() return 1 end";
    let after = b"function f() return 2 end function g() return 1 end";
    let functions = bytecode::compile(before)?;
    let mut repo = super::tests::checkout()?;
    let population = [Suite {
        name: suites::AGENT,
        inputs: repo.inputs(suites::AGENT)?,
        tests: [(1, "f"), (2, "g")].map(|(slot, name)| Test {
            name: format!("agent::{name}"),
            binary: Binary::Harness([0; 32]),
            cpu_ns: 1,
            evidence: Evidence {
                files: [(path.into(), Input::Lua(blake3::hash(before).into(), "@main".into()))].into(),
                functions: [0, slot].map(|i| ("@main".into(), i as u32, functions[i].hash)).into(),
            },
        }).into(),
    }];
    let unused = Change { paths: ["docs/architecture.md".into()].into(), ..Default::default() };
    let checks = repo.affected(&unused.paths, |_, _, _| None)?;
    assert_eq!(checks, [suites::LINT]);
    assert!(measure(&unused, &checks, &population).values().all(|r| !r.baseline && r.reasons.is_empty()));

    let edit = Change {
        paths: [path.into()].into(),
        bodies: [(path.into(), bodies(before, after)?)].into(),
        ..Default::default()
    };
    let checks = repo.affected(&edit.paths, |_, _, _| Some([path.into()].into()))?;
    let rows = measure(&edit, &checks, &population);
    assert!(rows.values().all(|r| r.baseline));
    assert_eq!(rows["agent::f"].reasons, [format!("{path}:1")].into());
    assert!(rows["agent::g"].reasons.is_empty());

    let moved = bodies(before, b"\nfunction f() return 1 end function g() return 1 end")?;
    let change = Change { bodies: [(path.into(), moved)].into(), ..edit };
    let rows = measure(&change, &checks, &population);
    assert!(rows.values().all(|r| r.reasons.contains(&format!("{path}:1"))));
    Ok(())
}

#[test]
fn replay_rejects_mixed_harness_and_child_builds() -> Result<()> {
    let build = Build { harnesses: [("lua".into(), [1; 32])].into(), simulator: [2; 32] };
    let row = |binary| Test {
        name: "lua::host_apis_are_current".into(), binary, cpu_ns: 1, evidence: Evidence::default(),
    };
    let mut tests = [row(Binary::Harness([1; 32])), row(Binary::Simulator([2; 32]))];
    build.validate(&tests)?;
    tests[1].binary = Binary::Simulator([3; 32]);
    assert!(build.validate(&tests).is_err());
    tests[1].binary = Binary::Harness([2; 32]);
    assert!(build.validate(&tests).is_err());
    Ok(())
}
