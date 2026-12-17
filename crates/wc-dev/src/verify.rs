//! Plan from the complete suite inventory. Prepare shared inputs once, run independent
//! checks by descending CPU budget, then give each Cargo invocation the machine alone.
mod inputs;
pub(crate) mod suites;
#[cfg(test)]
mod tests;

use crate::{
    contain::{self, Stats},
    graph::{Set, join},
    memo, source, ui,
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
    sync::atomic::{AtomicUsize, Ordering},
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
    /// Concurrent checks (WC_TEST_WORKERS, default 3).
    #[arg(long)]
    jobs: Option<NonZeroUsize>,
}

const TIMEOUT: u32 = contain::DEFAULT_TIMEOUT;
const CACHE: &str = "target/verify";
const TRAVEL: &str = "data/eglink_pack.py combined";
const BINARY: &str = "cargo build --locked --bin wow-companion --no-default-features";
const LINT: &str = "wc-dev lint";
const WORKSPACE: &str = "cargo test --no-default-features --workspace --locked --quiet";
// Building the integration tests also builds the release CLI. Charge each ported
// suite for its own CPU time, excluding compilation.
macro_rules! dev_test {
    ($args:literal) => {
        concat!(
            "cargo test --manifest-path crates/wc-dev/Cargo.toml --release --locked --quiet ",
            $args
        )
    };
}
const DEV: &str = dev_test!("--no-run");
const TESTS: &str = dev_test!("--bin wc-dev");
const SHIPPING: &str = dev_test!("--test shipping");
const CLI: &str = dev_test!("--test cli");
const SETUP: &str = "cargo test --manifest-path crates/setup/Cargo.toml --locked --quiet";
const PREPARE: &[(&str, &str)] = &[
    (LINT, DEV),
    (TRAVEL, BINARY),
    ("test_travel.py", BINARY),
    ("test_travel.py", TRAVEL),
    ("test_guard.py", BINARY),
    ("test_fullstack_sim.py", BINARY),
    ("test_items.py", BINARY),
    ("test_presence_batch.py", BINARY),
    ("test_harvest.py", BINARY),
    ("test_map_overlays.py", BINARY),
    ("test_profession_spells.py", BINARY),
    ("test_offline_ui.py", BINARY),
    ("test_input_latency.py", BINARY),
    ("test_ui_design.py", BINARY),
    ("test_window_standalone.py", BINARY),
    ("test_wowsim.py", BINARY),
    ("test_wowsim_e2e.py", BINARY),
    ("test_wowsim_stability.py", BINARY),
    ("test_wowsim_storyboard.py", BINARY),
    ("test_wowsim_fidelity.py", BINARY),
    ("test_wowsim_thirdparty.py", BINARY),
    (TESTS, DEV),
    (SHIPPING, DEV),
    (CLI, DEV),
];

/// Every Python suite that depends on the compiled `wow-companion.exe` binary (one owner: `PREPARE`).
pub(crate) fn companion_suites() -> Set {
    PREPARE
        .iter()
        .filter(|&&(name, prep)| prep == BINARY && name.ends_with(".py"))
        .map(|&(name, _)| name.to_owned())
        .collect()
}

struct Plan {
    prepare: Vec<&'static str>,
    checks: Vec<String>,
    cargo: Vec<&'static str>,
    excluded: Set,
}

fn resolve_prepare(checks: &[String], cargo: &[&'static str]) -> Result<Vec<&'static str>> {
    let mut needed_preps: Vec<&'static str> = Vec::new();
    let mut changed = true;
    while changed {
        changed = false;
        for &(id, prep) in PREPARE {
            let wanted = checks.iter().any(|s| s == id)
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
                && PREPARE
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

fn plan(requested: &[String], files: &[String], private: &Set, dependents: &[String]) -> Result<Plan> {
    let registry = suites::registry(files)?;
    for &(name, _) in PREPARE {
        ensure!(
            !name.ends_with(".py") || files.iter().any(|s| s == name),
            "missing {name}"
        );
    }
    let mut seen = Set::new();
    let mut selected = Set::new();
    let mut area = false;
    ensure!(!requested.is_empty(), "empty selection");
    for name in requested {
        let key = name.strip_prefix("tools/").unwrap_or(name);
        ensure!(seen.insert(key.into()), "duplicate selection {key}");
        if files.iter().any(|p| p == key) {
            selected.insert(key.into());
            continue;
        }
        area = true;
        if key == "all" {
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
            selected.extend(registry[group].iter().cloned());
        }
    }
    let mut cargo = Vec::new();
    if area {
        selected.extend(registry["common"].iter().cloned());
        cargo.extend([WORKSPACE, TESTS, SHIPPING, CLI]);
        if seen.contains("all") {
            cargo.push(SETUP);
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
    let mut excluded = Set::new();
    for (id, _) in suites::PRIVATE {
        if !private.contains(id) && selected.remove(id) {
            excluded.insert(id.into());
        }
    }
    let mut checks = Vec::from_iter(selected);
    if area {
        checks.push(LINT.into());
    }
    let prepare = resolve_prepare(&checks, &cargo)?;
    Ok(Plan {
        prepare,
        checks,
        cargo,
        excluded,
    })
}

fn plan_from_impact(
    impact: &crate::impact::Impact,
    files: &[String],
    private: &Set,
    dependents: &[String],
) -> Result<Plan> {
    if impact.fallback_all {
        return plan(&["all".into()], files, private, dependents);
    }
    let _ = suites::registry(files)?;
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
    let mut excluded = Set::new();
    for (id, _) in suites::PRIVATE {
        if !private.contains(id) && selected.remove(id) {
            excluded.insert(id.into());
        }
    }
    let mut checks = Vec::from_iter(selected);
    if !impact.linters.is_empty() || impact.wc_dev_affected {
        checks.push(LINT.into());
    }
    let mut cargo = Vec::new();
    if impact.workspace_affected {
        cargo.push(WORKSPACE);
    }
    if impact.wc_dev_affected {
        cargo.push(TESTS);
    }
    if impact.shipping_index_affected || impact.wc_dev_affected {
        cargo.push(SHIPPING);
    }
    if impact.wc_dev_affected {
        cargo.push(CLI);
    }
    if impact.setup_affected {
        cargo.push(SETUP);
    }
    let prepare = resolve_prepare(&checks, &cargo)?;
    Ok(Plan {
        prepare,
        checks,
        cargo,
        excluded,
    })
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
            if let Some(&(_, prereq)) = PREPARE.iter().find(|&&(consumer, prereq)| {
                consumer == name && matches!(results.get(prereq), Some(State::Fail | State::Blocked))
            }) {
                println!("blocked {name} by {prereq}");
                results.insert(name, State::Blocked);
                continue;
            }
            results.insert(name, one(name));
        }
        for &(name, prep) in PREPARE {
            if matches!(results.get(prep), Some(State::Fail | State::Blocked))
                && (self.checks.iter().any(|s| s == name) || self.cargo.contains(&name))
            {
                println!("blocked {name} by {prep}");
                results.insert(name, State::Blocked);
            }
        }
        let mut ready: Vec<_> = self
            .checks
            .iter()
            .map(String::as_str)
            .filter(|id| !results.contains_key(id))
            .collect();
        ready.sort_by_key(|id| std::cmp::Reverse(suites::budget(id)));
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
        for &name in &self.cargo {
            results.entry(name).or_insert_with(|| one(name));
        }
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

fn cache_path(id: &str, python: &Path) -> PathBuf {
    let key = bincode::serialize(&(
        memo::binary(),
        id,
        suites::seeds(id),
        python,
        env::var("WC_TIMING").ok(),
    ))
    .unwrap();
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
            let (script, mode) = TRAVEL.split_once(' ').unwrap();
            cmd.arg(Path::new("tools").join(script)).arg(mode);
        } else {
            cmd.arg(Path::new("tools").join(name)).args(suites::seeds(name));
        }
        cmd
    };
    cmd.env_clear().envs(env);
    Ok(cmd)
}

fn check(name: &str, opts: &Options, python: &Path, env: &Environment) -> Result<State> {
    let recorded = name.ends_with(".py");
    let held = (recorded || matches!(name, TESTS | SHIPPING)).then(|| suites::budget(name));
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
    let stats = contain::run(&mut cmd, Some(TIMEOUT))?;
    let report = env.get("WC_TIMING").is_some_and(|s| s == "report");
    let over = held.is_some_and(|b| stats.cpu_ms > f64::from(b) * 1000.);
    let ok = stats.exit_code == Some(0) && (!over || report);
    let state = if ok { "ok" } else { "FAIL" };
    println!(
        "{state:4} {name} {:.3}s wall, {:.3}s CPU, {}s budget, {:.1} MB peak, {} processes",
        stats.wall_ms / 1000.,
        stats.cpu_ms / 1000.,
        held.map_or("-".into(), |n| n.to_string()),
        stats.peak_mb,
        stats.processes
    );
    if stats.exit_code.is_none() {
        println!("{name} timed out after {TIMEOUT} s");
    }
    if over {
        println!("{name} exceeded CPU budget (WC_TIMING=report: {report})");
    }
    if !ok || report {
        println!("{}", String::from_utf8_lossy(&fs::read(log)?).trim_end());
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
    let player = if Path::new("player").is_dir() {
        PathBuf::from("player")
    } else {
        source::checkout()?.join("player")
    };
    let private = suites::PRIVATE
        .iter()
        .filter(|(_, file)| player.join("addons/WowCompanion_Preferences").join(file).is_file())
        .map(|(id, _)| id.to_string())
        .collect();
    let env = inputs::environment();
    let (summary, plan) = if opts.changed {
        match suites::changed_paths(Path::new("."), opts.base.as_deref()) {
            Ok((base_rev, paths)) => {
                if paths.is_empty() {
                    println!("0 changed paths (base {base_rev}): nothing to run");
                    return Ok(true);
                }
                let index = crate::load_index()?;
                let impact = crate::impact::analyze(&index, paths.clone(), Some(&base_rev));
                let dependents = if impact.fallback_all {
                    Vec::new()
                } else {
                    let python = which::which("python")?;
                    files
                        .par_iter()
                        .filter(|id| {
                            cached(&cache_path(id, &python)).is_some_and(|p| !inputs::unchanged(&p.inputs, &env))
                        })
                        .cloned()
                        .collect()
                };
                (
                    format!("{} changed paths (base {:.8})", paths.len(), base_rev),
                    plan_from_impact(&impact, &files, &private, &dependents)?,
                )
            }
            Err(e) => (
                format!("invalid comparison base ({e}): all"),
                plan(&["all".into()], &files, &private, &[])?,
            ),
        }
    } else {
        (
            format!(
                "requested: {}",
                join(&opts.areas.iter().cloned().collect(), ", ")
            ),
            plan(&opts.areas, &files, &private, &[])?,
        )
    };
    println!(
        "{summary}, {} discovered, {} eligible, {} excluded",
        files.len(),
        plan.prepare.len() + plan.checks.len() + plan.cargo.len(),
        plan.excluded.len()
    );
    for name in &plan.excluded {
        println!("{name}: out of public scope")
    }
    for name in plan
        .prepare
        .iter()
        .copied()
        .chain(plan.checks.iter().map(String::as_str))
        .chain(plan.cargo.iter().copied())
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
        None => env::var("WC_TEST_WORKERS")
            .unwrap_or_else(|_| "3".into())
            .parse::<NonZeroUsize>()?
            .get(),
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
        "{} ok, {} same, {} FAIL, {} blocked, {} out of public scope, {:.3}s wall",
        count(State::Ok),
        count(State::Same),
        count(State::Fail),
        count(State::Blocked),
        plan.excluded.len(),
        start.elapsed().as_secs_f64()
    );
    Ok(count(State::Fail) + count(State::Blocked) == 0)
}
