//! Prepare shared inputs once, run fast Cargo suites in sequence, then run remaining
//! independent checks in parallel. All steps share the machine-wide Cargo jobserver.
mod inputs;
#[cfg(test)]
mod tests;

use crate::{
    contain::{self, Stats},
    graph::{Set, join},
    memo, rust, source, suites, ui,
};
use anyhow::{Context, Result, ensure};
use inputs::{Environment, Inputs};
use rayon::prelude::*;
use std::{
    collections::BTreeMap,
    env, fs,
    num::NonZeroUsize,
    path::{Path, PathBuf},
    process::{self, Command},
    sync::{LazyLock, atomic::{AtomicUsize, Ordering}},
    time::{Instant, SystemTime},
};

#[derive(clap::Args)]
pub struct Options {
    /// Area names, all, or test IDs relative to tools/.
    #[arg(required_unless_present = "changed", conflicts_with = "changed")]
    areas: Vec<String>,
    #[arg(long)]
    changed: bool,
    #[arg(long, requires = "changed")]
    base: Option<String>,
    #[arg(long)]
    plan: bool,
    /// Re-run checks and refresh cached passes.
    #[arg(long)]
    strict: bool,
    /// Neither reuse nor publish results.
    #[arg(long)]
    no_cache: bool,
    /// Concurrent checks (WC_TEST_WORKERS, else auto-sized by WoW state).
    #[arg(long)]
    jobs: Option<NonZeroUsize>,
}

const TIMEOUT: u32 = contain::DEFAULT_TIMEOUT;
const CACHE: &str = "target/verify";
const TRAVEL: &str = "data/eglink.py fetch";
const BINARY: &str = "cargo build --locked --bin wow-companion";
const LINT: &str = "wc-dev lint";
const WORKSPACE: &str = "cargo test --workspace --locked --quiet";
macro_rules! release_test {
    ($package:literal $(, $args:literal)?) => {
        concat!("cargo test --manifest-path crates/", $package, "/Cargo.toml --release --locked --quiet" $(, " ", $args)?)
    };
}
const DEV: &str = release_test!("wc-dev", "--no-run");
const TESTS: &str = release_test!("wc-dev", "--bin wc-dev");
const SHIPPING: &str = release_test!("wc-dev", "--test shipping");
const CLI: &str = release_test!("wc-dev", "--test cli");
const REPOSITORY: &str = release_test!("wc-dev", "--test repository");
const NAVIGATION: &str = release_test!("wc-nav", "--test navigation");
const NAV: &str = release_test!("wc-nav");
const SETUP: &str = "cargo test --manifest-path crates/setup/Cargo.toml --locked --quiet";
const WOWSIM_CORE: &str = release_test!("wowsim-core");
const GUIDES: &str = release_test!("wowsim-core", "--bin wowsim navigation::");
const ADDONS: &str = release_test!("wowsim-core", "--test addons");
const MARKET: &str = release_test!("wowsim-core", "--test market");
const CHECKLIST: &str = release_test!("wowsim-core", "--test checklist --test checklist_growth");
const SIM_UI: &str = release_test!("wowsim-core", "--bin wowsim -- tests::book:: tests::canvas:: tests::chat::");
const CLIENT: &str = release_test!(
    "wowsim-core",
    "--bin wowsim -- tests::client:: tests::thirdparty::fidelity:: tests::thirdparty::companion_stack tests::stream::"
);
const WORKBENCH: &str = release_test!("wowsim-core", "--bin wowsim -- tests::client::workbench::");
const WORK_CLOCK: &str = crate::clock::BUILD;
/// A consumer naming every Python check.
const PYTHON: &str = "python";
const PREPARE: &[(&str, &str)] = &[
    (PYTHON, WORK_CLOCK),
    (LINT, DEV),
    (NAV, TRAVEL),
    (MARKET, BINARY),
    (WOWSIM_CORE, BINARY),
    (TESTS, DEV),
    (SHIPPING, DEV),
    (CLI, DEV),
    (CLIENT, BINARY),
    (WORKBENCH, BINARY),
    (REPOSITORY, DEV),
];

fn consumes(consumer: &str, id: &str) -> bool {
    consumer == id || (consumer == PYTHON && !id.starts_with("cargo ") && id != LINT)
}

fn prepare_edges() -> impl Iterator<Item = (&'static str, &'static str)> {
    PREPARE
        .iter()
        .copied()
        .chain(suites::COMPANION_BINARY.iter().map(|&id| (id, BINARY)))
}

struct Plan {
    prepare: Vec<&'static str>,
    checks: Vec<String>,
    cargo: Vec<&'static str>,
}

fn resolve_prepare(checks: &[String], cargo: &[&'static str]) -> Result<Vec<&'static str>> {
    let edges: Vec<_> = prepare_edges().collect();
    let mut needed_preps: Vec<&'static str> = Vec::new();
    let mut changed = true;
    while changed {
        changed = false;
        for &(id, prep) in &edges {
            let wanted = checks.iter().any(|s| consumes(id, s))
                || cargo.contains(&id)
                || needed_preps.contains(&id);
            if wanted && !needed_preps.contains(&prep) {
                needed_preps.push(prep);
                changed = true;
            }
        }
    }
    let mut prepare: Vec<&'static str> = Vec::new();
    while prepare.len() < needed_preps.len() {
        let next = needed_preps.iter().copied().find(|&p| {
            !prepare.contains(&p)
                && edges
                    .iter()
                    .filter(|&&(consumer, _)| consumer == p)
                    .all(|&(_, prereq)| !needed_preps.contains(&prereq) || prepare.contains(&prereq))
        });
        let Some(p) = next else {
            anyhow::bail!("cyclic preparation dependencies");
        };
        prepare.push(p);
    }
    Ok(prepare)
}

fn plan(requested: &[String], files: &[String], dependents: &[String]) -> Result<Plan> {
    let registry = suites::registry(files)?;
    for (name, _) in prepare_edges() {
        ensure!(
            !name.ends_with(".py") || files.iter().any(|s| s == name),
            "missing {name}"
        );
    }
    let mut seen = Set::new();
    let mut selected = Set::new();
    let mut areas = Set::new();
    ensure!(!requested.is_empty(), "empty selection");
    for name in requested {
        let key = name.strip_prefix("tools/").unwrap_or(name);
        ensure!(seen.insert(key.into()), "duplicate selection {key}");
        if files.iter().any(|p| p == key) {
            selected.insert(key.into());
            continue;
        }
        if key == "all" {
            areas.insert(key.into());
            selected.extend(files.iter().cloned());
            continue;
        }
        let groups = match key {
            "bags" => "market mcp motion",
            "errands" => "market mcp motion nav",
            _ => {
                ensure!(registry.contains_key(key), "unknown area or test {name}");
                key
            }
        };
        for group in groups.split_whitespace() {
            areas.insert(group.into());
            selected.extend(registry[group].iter().cloned());
        }
    }
    let mut cargo = Vec::new();
    if !areas.is_empty() {
        selected.extend(registry["common"].iter().cloned());
        cargo.extend([WORKSPACE, TESTS, SHIPPING, CLI, REPOSITORY]);
        let all = areas.contains("all");
        let nav = all || areas.contains("nav");
        let navigation = nav || areas.contains("compendium") || areas.contains("motion");
        if nav {
            cargo.push(NAV);
        } else if navigation {
            cargo.push(NAVIGATION);
        }
        if all {
            cargo.extend([SETUP, WOWSIM_CORE]);
        } else {
            cargo.push(ADDONS);
            if nav {
                cargo.push(GUIDES);
            }
            if areas.iter().any(|area| area != "common") {
                cargo.push(CHECKLIST);
            }
            if areas.contains("agent") || areas.contains("motion") {
                cargo.push(SIM_UI);
                cargo.push(if areas.contains("agent") { CLIENT } else { WORKBENCH });
            }
            if ["market", "compendium", "nav", "motion", "mcp"].iter().any(|area| areas.contains(*area)) {
                cargo.push(MARKET);
            }
        }
    }
    let mut extra = Set::new();
    for id in dependents {
        ensure!(
            files.contains(id) && extra.insert(id.clone()),
            "unknown or duplicate dependent {id}"
        );
    }
    selected.extend(extra);
    let mut checks = Vec::from_iter(selected);
    if !areas.is_empty() {
        checks.push(LINT.into());
    }
    let prepare = resolve_prepare(&checks, &cargo)?;
    Ok(Plan {
        prepare,
        checks,
        cargo,
    })
}

fn plan_from_impact(
    impact: &crate::impact::Impact,
    files: &[String],
    dependents: &[String],
) -> Result<Plan> {
    let mut selected = Set::new();
    for path in &impact.tests {
        let id = path.strip_prefix("tools/").unwrap_or(path);
        if files.iter().any(|p| p == id) {
            selected.insert(id.to_owned());
        }
    }
    for id in dependents {
        if files.contains(id) {
            selected.insert(id.clone());
        }
    }
    let mut checks = Vec::from_iter(selected);
    let mut cargo = Vec::new();
    if !impact.files.is_empty() {
        checks.push(LINT.into());
        cargo.extend(affected_cargo_suites(&impact.files));
    }
    let prepare = resolve_prepare(&checks, &cargo)?;
    Ok(Plan {
        prepare,
        checks,
        cargo,
    })
}

/// Select Cargo tests by their source and runtime inputs.
fn affected_cargo_suites(changed: &Set) -> Vec<&'static str> {
    let any = |pred: fn(&str) -> bool| changed.iter().any(|p| pred(p.as_str()));
    // Any tracked file can contain a repository reference or be a plant target.
    let mut cargo = vec![REPOSITORY];
    if any(|p| {
        p.starts_with("src/")
            || p.starts_with("tests/")
            || p.starts_with("crates/pad/")
            || p.starts_with("crates/voice/")
            || p.starts_with("crates/settings/")
            || p.starts_with("addon/")
            || p.starts_with("packaging/")
            || p.starts_with("tools/")
            || matches!(
                p,
                "Cargo.toml"
                    | "Cargo.lock"
                    | "docs/shipping.md"
                    | ".mcp.json"
                    | ".codex/config.toml"
                    | ".agents/plugins/wc/mcp_config.json"
            )
    }) {
        cargo.push(WORKSPACE);
    }
    if any(|p| p.starts_with("crates/wc-dev/") || p.starts_with("crates/settings/")) {
        cargo.push(TESTS);
    }
    if any(|p| {
        p.starts_with("packaging/")
            || p.starts_with("addon/")
            || p.starts_with("src/")
            || p.starts_with("crates/settings/")
            || p.starts_with("crates/pad/")
            || p.starts_with("crates/voice/")
            || p == "crates/wc-dev/tests/shipping.rs"
    }) {
        cargo.push(SHIPPING);
    }
    if any(|p| p.starts_with("crates/wc-dev/") || p.starts_with("crates/settings/")) {
        cargo.push(CLI);
    }
    if any(|p| {
        p.starts_with("crates/wc-nav/")
            || p.starts_with("addon/WowCompanion_Nav/")
            || p.starts_with("addon/WowCompanion_Travel/")
            || p.starts_with("addon/WowCompanion_Walk")
            || matches!(
                p,
                "addon/WowCompanion/Background.lua" | "addon/WowCompanion/Startup.lua"
            )
    }) {
        cargo.push(NAV);
    } else if any(|p| {
        p.starts_with("addon/WowCompanion_Pins/")
            || p.starts_with("addon/Harvest_Checklist/")
            || p == "addon/WowCompanion/Nav.lua"
    }) {
        cargo.push(NAVIGATION);
    }
    if any(|p| {
        p.starts_with("crates/setup/")
            || p.starts_with("crates/pad/")
            || p.starts_with("crates/settings/")
    }) {
        cargo.push(SETUP);
    }
    if any(|p| p.starts_with("crates/wowsim-core/") || p.starts_with("addon/")) {
        cargo.push(WOWSIM_CORE);
    } else {
        if any(|p| {
            p.starts_with("tools/channel_traces/")
                || matches!(p, "docs/api-1.60.1-signatures.txt" | "crates/wc-nav/audit_manifest.json")
        }) {
            cargo.push(ADDONS);
        }
        if any(|p| matches!(p, "tools/data_coverage_allow.txt" | "tools/luagame_ui.lua" | "src/mcp/live/place.lua")) {
            cargo.push(CHECKLIST);
        }
        if any(|p| {
            p.starts_with("src/stream/")
                || p.starts_with("src/wire/")
                || matches!(
                    p,
                    "src/commands.rs"
                        | "src/turn/draft.rs"
                        | "src/wire.rs"
                        | "crates/wc-nav/src/casc.rs"
                        | "tools/luagame_ui.lua"
                        | "tools/wowsim/probe.lua"
                        | "tools/wowsim/forever_1601_golden.json"
                        | "tools/wowsim/forever_1601_engine_data.json"
                        | "tools/wowsim/xml_helpers.lua"
                        | "tools/wowsim/sim_base.lua"
                        | "tools/wowsim/pre_shared.lua"
                        | "tools/wowsim/shared_core.txt"
                        | "tools/wowsim/shared_templates.txt"
                        | "tools/wowsim/blizzard_ui.lua"
                        | "docs/api-1.60.1-signatures.txt"
                        | "docs/trials/market-search-trial.lua"
                        | "docs/trials/market-search.md"
                        | "docs/ui-taste.json"
                )
        }) {
            cargo.push(CLIENT);
        }
        if any(|p| p.starts_with("src/") || p.starts_with("agent/")
            || matches!(p, "docs/proposals/ah-trading.md" | "docs/api-1.60.1-signatures.txt" | "tools/luagame_ui.lua")) {
            cargo.push(MARKET);
        }
    }
    cargo
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum State {
    Ok,
    Same,
    Fail,
    Blocked,
}

impl Plan {
    fn schedule(&self, jobs: usize, one: impl Fn(&str) -> State + Sync) -> Result<BTreeMap<&str, State>> {
        let mut results = BTreeMap::new();
        for &name in &self.prepare {
            if let Some((_, prereq)) = prepare_edges().find(|&(consumer, prereq)| {
                consumer == name && matches!(results.get(prereq), Some(State::Fail | State::Blocked))
            }) {
                println!("blocked {name} by {prereq}");
                results.insert(name, State::Blocked);
                continue;
            }
            results.insert(name, one(name));
        }
        for name in self.checks.iter().map(String::as_str).chain(self.cargo.iter().copied()) {
            if let Some((_, prep)) = prepare_edges().find(|&(consumer, prep)| {
                consumes(consumer, name) && matches!(results.get(prep), Some(State::Fail | State::Blocked))
            }) {
                println!("blocked {name} by {prep}");
                results.insert(name, State::Blocked);
            }
        }
        for &name in &self.cargo {
            results.entry(name).or_insert_with(|| one(name));
        }
        let ready: Vec<_> = self
            .checks
            .iter()
            .map(String::as_str)
            .filter(|id| !results.contains_key(id))
            .collect();
        let next = AtomicUsize::new(0);
        std::thread::scope(|scope| -> Result<()> {
            let mut workers = Vec::new();
            for _ in 0..jobs.min(ready.len()) {
                workers.push(scope.spawn(|| {
                    let mut done = Vec::new();
                    while let Some(&name) = ready.get(next.fetch_add(1, Ordering::Relaxed)) {
                        done.push((name, one(name)));
                    }
                    done
                }));
            }
            for worker in workers {
                results.extend(worker.join().map_err(|_| anyhow::anyhow!("worker failed"))?);
            }
            Ok(())
        })?;
        Ok(results)
    }
}

struct Scratch(PathBuf);
impl Scratch {
    fn new(dir: &Path) -> Result<Self> {
        static NEXT: AtomicUsize = AtomicUsize::new(0);
        fs::create_dir_all(dir)?;
        loop {
            let path = dir.join(format!(
                "run-{}-{}",
                process::id(),
                NEXT.fetch_add(1, Ordering::Relaxed)
            ));
            match fs::create_dir(&path) {
                Ok(()) => return Ok(Self(path)),
                Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
                Err(e) => return Err(e.into()),
            }
        }
    }
    fn publish(&self, path: &Path, bytes: &[u8]) -> Result<()> {
        let tmp = self.0.join(path.file_name().unwrap());
        fs::write(&tmp, bytes)?;
        Ok(fs::rename(tmp, path)?)
    }
}
impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[derive(serde::Serialize, serde::Deserialize)]
struct Pass {
    inputs: Inputs,
    stats: Stats,
    when: SystemTime,
}

#[derive(serde::Serialize, serde::Deserialize)]
struct CargoPass {
    digest: [u8; 32],
    stats: Stats,
    when: SystemTime,
}

/// Exclude the orchestration module so its edits preserve cached test passes.
fn engine_digest() -> Option<[u8; 32]> {
    static DIGEST: LazyLock<Option<[u8; 32]>> = LazyLock::new(|| {
        let src = Path::new("crates/wc-dev/src");
        if !src.is_dir() {
            return memo::binary();
        }
        let mut files = source::files(src, "rs").ok()?;
        files.retain(|p| {
            let norm = source::slash(p);
            !norm.ends_with("/orch.rs") && !norm.contains("/orch/")
        });
        for extra in ["crates/wc-dev/Cargo.toml", "crates/wc-dev/Cargo.lock"] {
            let p = PathBuf::from(extra);
            if p.is_file() {
                files.push(p);
            }
        }
        files.sort();
        let mut h = blake3::Hasher::new();
        for p in files {
            h.update(source::slash(&p).as_bytes());
            h.update(&[0]);
            if let Ok(bytes) = fs::read(&p) {
                h.update(&bytes);
            }
            h.update(&[0]);
        }
        Some(h.finalize().into())
    });
    *DIGEST
}

fn rustc_version() -> &'static str {
    static VER: LazyLock<String> = LazyLock::new(|| {
        Command::new("rustc")
            .arg("-V")
            .output()
            .ok()
            .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
            .unwrap_or_default()
    });
    &VER
}

/// Skip suites whose runtime inputs extend beyond the digest.
fn cargo_suite_digest(name: &str) -> Option<[u8; 32]> {
    if !name.starts_with("cargo test ") || name.contains("--no-run") || name.starts_with(WOWSIM_CORE) || name == REPOSITORY {
        return None;
    }
    let tokens: Vec<&str> = name.split_whitespace().collect();
    let manifest = tokens
        .windows(2)
        .find(|w| w[0] == "--manifest-path")
        .map(|w| PathBuf::from(w[1]))
        .unwrap_or_else(|| PathBuf::from("Cargo.toml"));
    let roots = rust::crate_roots(&manifest).ok()?;
    let included = rust::crate_included_files(&roots).ok()?;

    let mut files: Vec<PathBuf> = Vec::new();
    for root in &roots {
        let base = if root.is_empty() { PathBuf::from(".") } else { PathBuf::from(root) };
        for sub in ["src", "tests", "examples"] {
            let dir = base.join(sub);
            if dir.is_dir()
                && let Ok(found) = source::files(&dir, "rs")
            {
                files.extend(found);
            }
        }
        for top in ["Cargo.toml", "Cargo.lock", "build.rs"] {
            let f = base.join(top);
            if f.is_file() {
                files.push(f);
            }
        }
    }
    for inc in included {
        let p = PathBuf::from(inc);
        if p.is_file() {
            files.push(p);
        }
    }
    if matches!(name, NAV | NAVIGATION) {
        // Both targets execute the navigation fixtures against the working addon.
        files.extend(source::files("crates/wc-nav/tests", "lua").ok()?);
        files.extend(source::files("addon", "lua").ok()?);
    }
    if manifest == Path::new("Cargo.toml") {
        for f in ["Cargo.lock", ".mcp.json", ".codex/config.toml", ".agents/plugins/wc/mcp_config.json", "docs/shipping.md"] {
            let p = PathBuf::from(f);
            if p.is_file() {
                files.push(p);
            }
        }
    }
    files.sort();
    files.dedup();

    let mut h = blake3::Hasher::new();
    h.update(name.as_bytes());
    h.update(&[0]);
    h.update(rustc_version().as_bytes());
    h.update(&[0]);
    for p in files {
        h.update(source::slash(&p).as_bytes());
        h.update(&[0]);
        let Ok(bytes) = fs::read(&p) else {
            return None;
        };
        h.update(&bytes);
        h.update(&[0]);
    }
    Some(h.finalize().into())
}

fn cargo_cache_path(name: &str) -> PathBuf {
    let key = bincode::serialize(&("cargo-v1", engine_digest(), name)).unwrap();
    Path::new(CACHE).join(format!("cargo-{}.json", blake3::hash(&key)))
}

fn cache_path(id: &str, python: &Path) -> PathBuf {
    let key = bincode::serialize(&(engine_digest(), id, suites::seeds(id), python)).unwrap();
    Path::new(CACHE).join(format!("{}.json", blake3::hash(&key)))
}
fn cached(path: &Path) -> Option<Pass> {
    serde_json::from_slice::<Pass>(&fs::read(path).ok()?)
        .ok()
        .filter(|pass| pass.stats.exit_code == Some(0))
}

fn command(name: &str, python: &Path, record: bool, env: &Environment) -> Result<Command> {
    if let Some(args) = name.strip_prefix("cargo ") {
        return contain::cargo_with_env(&args.split_whitespace().map(String::from).collect::<Vec<_>>(), env);
    }
    let mut cmd = if name == LINT {
        let mut cmd = Command::new("crates/wc-dev/target/release/wc-dev.exe");
        cmd.arg("lint");
        cmd
    } else {
        let mut cmd = Command::new(python);
        cmd.args(["-I", "-c"]);
        let start = if record {
            "import inputs; inputs.record(os.environ['WC_INPUTS'], start=True); "
        } else {
            ""
        };
        cmd.arg(format!(
            "import os,sys; sys.path.insert(0,os.path.abspath('tools')); {start}import guard; guard.run()"
        ));
        if name == TRAVEL {
            let (script, arg) = TRAVEL.split_once(' ').unwrap();
            cmd.arg(Path::new("tools").join(script)).arg(arg);
        } else {
            cmd.arg(Path::new("tools").join(name));
        }
        cmd.args(suites::seeds(name));
        cmd
    };
    cmd.env_clear().envs(env);
    Ok(cmd)
}

pub(crate) fn passed(stats: &Stats) -> bool {
    stats.exit_code == Some(0)
}

fn check(name: &str, opts: &Options, python: &Path, env: &Environment) -> Result<State> {
    let cargo_digest = if !opts.no_cache {
        cargo_suite_digest(name)
    } else {
        None
    };
    if let Some(digest) = cargo_digest
        && !opts.strict
    {
        let cpath = cargo_cache_path(name);
        if let Ok(bytes) = fs::read(&cpath)
            && let Ok(pass) = serde_json::from_slice::<CargoPass>(&bytes)
            && pass.stats.exit_code == Some(0)
            && pass.digest == digest
        {
            println!(
                "same {name} passed {:.0}s ago ({:.2}s wall, {:.2}s CPU, {:.0} MB peak)",
                pass.when.elapsed().unwrap_or_default().as_secs_f64(),
                pass.stats.wall_ms / 1000.,
                pass.stats.cpu_ms / 1000.,
                pass.stats.peak_mb
            );
            return Ok(State::Same);
        }
    }

    let recorded = name.ends_with(".py");
    let cache = recorded && !opts.no_cache;
    let path = cache_path(name, python);
    if cache && !opts.strict {
        if let Some(pass) = cached(&path).filter(|p| inputs::unchanged(&p.inputs, env)) {
            println!(
                "same {name} passed {:.0}s ago ({:.2}s wall, {:.2}s CPU, {:.0} MB peak)",
                pass.when.elapsed().unwrap_or_default().as_secs_f64(),
                pass.stats.wall_ms / 1000.,
                pass.stats.cpu_ms / 1000.,
                pass.stats.peak_mb
            );
            return Ok(State::Same);
        }
    }
    let scratch = Scratch::new(Path::new(CACHE))?;
    let log = scratch.0.join("output");
    let output = fs::File::create(&log)?;
    let records = scratch.0.join("inputs");
    if cache {
        fs::create_dir(&records)?
    }
    let mut cmd = command(name, python, cache, env)?;
    if cache {
        cmd.env("WC_INPUTS", std::path::absolute(&records)?);
    }
    cmd.stdout(output.try_clone()?).stderr(output);
    let _check_slot = crate::queue::enter_check_slot(crate::queue::budget().test_workers)?;
    let stats = contain::run(&mut cmd, TIMEOUT)?;
    drop(_check_slot);
    let ok = passed(&stats);
    let state = if ok { "ok" } else { "FAIL" };
    println!(
        "{state:4} {name} {:.3}s wall, {:.3}s CPU, {:.1} MB peak, {} processes",
        stats.wall_ms / 1000.,
        stats.cpu_ms / 1000.,
        stats.peak_mb,
        stats.processes
    );
    if stats.exit_code.is_none() {
        println!("{name} timed out after {TIMEOUT} s");
    }
    if !ok {
        println!("{}", String::from_utf8_lossy(&fs::read(log)?).trim_end());
    }
    if let Some(digest) = cargo_digest {
        let cpath = cargo_cache_path(name);
        if ok {
            let pass = CargoPass {
                digest,
                stats,
                when: SystemTime::now(),
            };
            scratch.publish(&cpath, &serde_json::to_vec(&pass)?)?;
            return Ok(State::Ok);
        }
        let _ = fs::remove_file(cpath);
        return Ok(State::Fail);
    }
    if cache {
        if ok {
            let start = Instant::now();
            match inputs::fingerprints(&records, stats.processes) {
                Ok(inputs) => {
                    println!(
                        "{name} {} inputs in {:.2} ms",
                        inputs.len(),
                        start.elapsed().as_secs_f64() * 1000.
                    );
                    let pass = Pass {
                        inputs,
                        stats,
                        when: SystemTime::now(),
                    };
                    scratch.publish(&path, &serde_json::to_vec(&pass)?)?;
                    return Ok(State::Ok);
                }
                Err(e) => println!("{name} uncached: {e:#}"),
            }
        }
        if let Err(e) = fs::remove_file(path) {
            if e.kind() != std::io::ErrorKind::NotFound {
                return Err(e.into());
            }
        }
    }
    Ok(if ok { State::Ok } else { State::Fail })
}

pub fn run(opts: Options) -> Result<bool> {
    let start = Instant::now();
    let files = suites::discover(Path::new("."))?;
    let env = inputs::environment()?;
    let (summary, plan, rejected) = if opts.changed {
        match suites::changed_paths(Path::new("."), opts.base.as_deref()) {
            Ok((base_rev, paths)) => {
                if paths.is_empty() {
                    println!("0 changed paths (base {base_rev}): nothing to run");
                    return Ok(true);
                }
                let index = crate::load_index()?;
                let impact = crate::impact::analyze(&index, paths.clone(), Some(&base_rev));
                let python = which::which("python")?;
                let dependents: Vec<String> = files
                    .par_iter()
                    .filter(|id| {
                        cached(&cache_path(id, &python)).is_some_and(|p| !inputs::unchanged(&p.inputs, &env))
                    })
                    .cloned()
                    .collect();
                (
                    format!("{} changed paths (base {:.8})", paths.len(), base_rev),
                    plan_from_impact(&impact, &files, &dependents)?,
                    impact.rejected_recordings,
                )
            }
            Err(e) => (
                format!("invalid comparison base ({e}): all"),
                plan(&["all".into()], &files, &[])?,
                BTreeMap::new(),
            ),
        }
    } else {
        (
            format!(
                "requested: {}",
                join(&opts.areas.iter().cloned().collect(), ", ")
            ),
            plan(&opts.areas, &files, &[])?,
            BTreeMap::new(),
        )
    };
    println!(
        "{summary}, {} discovered, {} eligible",
        files.len(),
        plan.prepare.len() + plan.checks.len() + plan.cargo.len(),
    );
    if !rejected.is_empty() {
        println!("rejected recordings ({}):", rejected.len());
        for (suite, reason) in &rejected {
            println!("  {suite}: {reason}");
        }
    }
    for name in plan
        .prepare
        .iter()
        .copied()
        .chain(plan.cargo.iter().copied())
        .chain(plan.checks.iter().map(String::as_str))
    {
        println!(
            "  {}",
            std::iter::once(name)
                .chain(suites::seeds(name).iter().copied())
                .collect::<Vec<_>>()
                .join(" ")
        );
    }
    if opts.plan {
        return Ok(true);
    }
    let jobs = match opts.jobs {
        Some(n) => n.get(),
        None => match env::var("WC_TEST_WORKERS") {
            Ok(v) => v.parse::<NonZeroUsize>()?.get(),
            Err(_) => crate::queue::budget().test_workers,
        },
    };
    which::which("cargo").context("Cargo is required")?;
    let python = which::which("python")?;
    ensure!(
        source::git_at(&ui::interface()?, &["rev-parse", "HEAD"])?.trim() == "733304ddcbc8d5253be566457fd2e95f59985d76",
        "Expected the pinned UI source revision from .github/workflows/ci.yml"
    );
    let results = plan.schedule(jobs, |id| {
        check(id, &opts, &python, &env).unwrap_or_else(|e| {
            eprintln!("FAIL {id}: {e:#}");
            State::Fail
        })
    })?;
    let count = |state| results.values().filter(|s| **s == state).count();
    println!(
        "{} ok, {} same, {} FAIL, {} blocked, {:.3}s wall",
        count(State::Ok),
        count(State::Same),
        count(State::Fail),
        count(State::Blocked),
        start.elapsed().as_secs_f64()
    );
    Ok(count(State::Fail) + count(State::Blocked) == 0)
}
