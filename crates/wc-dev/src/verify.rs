//! Prepare shared builds once, then run every check as the machine's CPU tickets allow.
#[cfg(test)]
mod tests;
use crate::{
    contain::{self, Stats},
    graph::Set,
    memo, rust, source,
    suites::{
        self, AGENT, BINARY, CLI, CLIENT, DEV, LINT, MARKET, NAV, NAVIGATION, REPOSITORY, SHIPPING,
        TESTS, WORKBENCH, WORKSPACE, WOWSIM_CORE, affected_cargo_suites, by_area,
    },
    ui,
};
use anyhow::{Context, Result, ensure};
use std::{
    collections::BTreeMap,
    env, fs,
    path::{Path, PathBuf},
    process::{self, Command},
    sync::{
        LazyLock,
        atomic::{AtomicUsize, Ordering},
    },
    time::{Instant, SystemTime},
};

#[derive(clap::Args)]
pub struct Options {
    /// Area names or all.
    #[arg(required_unless_present = "changed", conflicts_with = "changed")]
    areas: Vec<String>,
    #[arg(long)]
    changed: bool,
    #[arg(long, requires = "changed")]
    base: Option<String>,
    /// Choose checks from the change between base and this commit instead of the working tree,
    /// and still run them on the working tree: run on base, they tell whether base breaks them.
    #[arg(long, requires = "changed")]
    head: Option<String>,
    #[arg(long)]
    plan: bool,
    /// Re-run checks and refresh cached passes.
    #[arg(long)]
    strict: bool,
    /// Neither reuse nor publish results.
    #[arg(long)]
    no_cache: bool,
}

const CACHE: &str = "target/verify";

fn prerequisite(name: &str) -> Option<&'static str> {
    match name {
        LINT | TESTS | SHIPPING | CLI | REPOSITORY => Some(DEV),
        AGENT | MARKET | WOWSIM_CORE | CLIENT | WORKBENCH => Some(BINARY),
        _ => None,
    }
}

struct Plan {
    prepare: Vec<&'static str>,
    checks: Vec<&'static str>,
}

fn plan(requested: &[String]) -> Result<Plan> {
    let mut seen = Set::new();
    let mut areas = Set::new();
    ensure!(!requested.is_empty(), "empty selection");
    for name in requested {
        ensure!(seen.insert(name.clone()), "duplicate selection {name}");
        let group = match name.as_str() {
            "bags" => "market mcp motion",
            "errands" => "market mcp motion nav",
            key @ ("all" | "common" | "agent" | "market" | "mcp" | "motion" | "compendium"
            | "nav") => key,
            _ => anyhow::bail!("unknown area {name}"),
        };
        areas.extend(group.split_whitespace().map(str::to_owned));
    }
    Ok(Plan::new(by_area(&areas)))
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum State {
    Ok,
    Same,
    Fail,
    Blocked,
}

impl Plan {
    fn new(mut checks: Vec<&'static str>) -> Self {
        let mut prepare = Vec::new();
        if !checks.is_empty() {
            checks.push(LINT);
            prepare.push(DEV);
        }
        if checks.iter().any(|s| prerequisite(s) == Some(BINARY)) {
            // Workspace integration tests publish the same debug exe the simulator launches.
            prepare.push(match checks.iter().position(|s| *s == WORKSPACE) {
                Some(i) => checks.remove(i),
                None => BINARY,
            });
        }
        Self { prepare, checks }
    }
    fn schedule(
        &self,
        one: impl Fn(&str) -> State + Sync,
    ) -> Result<BTreeMap<&'static str, State>> {
        use rayon::prelude::*;
        if self.checks.is_empty() {
            return Ok(BTreeMap::new());
        }
        let pool = rayon::ThreadPoolBuilder::new()
            // Compiles, test binaries and lint take CPU tickets, so they, not a thread count, bound
            // how much runs at once.
            .num_threads(self.checks.len())
            .build()?;
        // Each build gates only its consumers. Independent checks can start immediately.
        let one = &one;
        let group = |build: Option<&'static str>| {
            let (dep, workspace) = match build {
                Some(WORKSPACE) => (Some(BINARY), Some((WORKSPACE, one(WORKSPACE)))),
                _ => (build, None),
            };
            // A cached pass or failed run cannot guarantee a current executable.
            let built = match workspace {
                Some((_, State::Ok)) => None,
                _ => dep.map(|name| (name, one(name))),
            };
            let checks = self.checks
                .par_iter()
                .copied()
                .filter(move |name| prerequisite(name) == dep)
                .map(move |name| {
                    if let Some((build, State::Fail)) = built {
                        println!("blocked {name} by {build}");
                        (name, State::Blocked)
                    } else {
                        (name, one(name))
                    }
                });
            workspace.into_par_iter().chain(built).chain(checks)
        };
        Ok(pool.install(|| {
            self.prepare
                .par_iter()
                .copied()
                .map(Some)
                .chain(rayon::iter::once(None))
                .flat_map(group)
                .collect()
        }))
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
    if !name.starts_with("cargo test ") || name.starts_with(WOWSIM_CORE) || name == REPOSITORY {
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
        let base = if root.is_empty() {
            PathBuf::from(".")
        } else {
            PathBuf::from(root)
        };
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
    if name == TESTS {
        files.extend(suites::shipped_tools().map(PathBuf::from));
    }
    if matches!(name, NAV | NAVIGATION) {
        // Both targets execute the navigation fixtures against the working addon.
        files.extend(source::files("crates/wc-nav/tests", "lua").ok()?);
        files.extend(source::files("addon", "lua").ok()?);
    }
    if manifest == Path::new("Cargo.toml") {
        files.push(suites::SHARED_RANDOM.into());
        files.extend(source::files("src/stream/channel", "lua").ok()?);
        for dir in ["WowCompanion", "WowCompanion_Link", "WowCompanion_Agent"] {
            files.extend(source::files(Path::new("addon").join(dir), "lua").ok()?);
        }
        for f in [
            "Cargo.lock",
            ".mcp.json",
            ".codex/config.toml",
            ".agents/plugins/wc/mcp_config.json",
            "docs/shipping.md",
        ] {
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

type Environment = BTreeMap<String, String>;
fn command(name: &str, env: &Environment) -> Result<Command> {
    if let Some(args) = name.strip_prefix("cargo ") {
        return contain::cargo_with_env(
            &args
                .split_whitespace()
                .map(String::from)
                .collect::<Vec<_>>(),
            env,
        );
    }
    ensure!(name == LINT, "unknown check {name}");
    // The wc-dev `DEV` just built from this checkout, not the installed one running this check.
    let mut cmd = Command::new("crates/wc-dev/target/release/wc-dev.exe");
    cmd.arg("lint").env_clear().envs(env);
    Ok(cmd)
}

fn check(name: &str, opts: &Options, env: &Environment) -> Result<State> {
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

    let scratch = Scratch::new(Path::new(CACHE))?;
    let log = scratch.0.join("output");
    let output = fs::File::create(&log)?;
    let mut cmd = command(name, env)?;
    cmd.stdout(output.try_clone()?).stderr(output);
    // Lint computes on one ticket, stopped past the hold limit. A Cargo suite holds none: its
    // compiles and test binaries take their own (each stopped past the limit), so they are not
    // squeezed through one.
    let stats = if name.starts_with("cargo ") { contain::run(&mut cmd)? } else { contain::run_on_ticket(&mut cmd)? };
    let ok = stats.exit_code == Some(0);
    let state = if ok { "ok" } else { "FAIL" };
    println!(
        "{state:4} {name} {:.3}s wall, {:.3}s CPU, {:.1} MB peak, {} processes",
        stats.wall_ms / 1000.,
        stats.cpu_ms / 1000.,
        stats.peak_mb,
        stats.processes
    );
    if stats.exit_code.is_none() {
        println!("{}", wc_tickets::overtime(std::ffi::OsStr::new(name)));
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

    Ok(if ok { State::Ok } else { State::Fail })
}

pub fn run(opts: Options) -> Result<bool> {
    let start = Instant::now();
    let (summary, plan) = if opts.changed {
        match suites::changed_paths(Path::new("."), opts.base.as_deref(), opts.head.as_deref()) {
            Ok((base, files)) => (
                format!("{} changed paths (base {:.8})", files.len(), base),
                Plan::new(affected_cargo_suites(&files)),
            ),
            Err(err) => (
                format!("invalid comparison base ({err}): all"),
                plan(&["all".into()])?,
            ),
        }
    } else {
        (
            format!("requested: {}", opts.areas.join(", ")),
            plan(&opts.areas)?,
        )
    };
    println!(
        "{summary}, {} eligible",
        plan.prepare.len() + plan.checks.len()
    );
    for name in plan.prepare.iter().chain(&plan.checks) {
        println!("  {name}")
    }
    if opts.plan || plan.checks.is_empty() {
        return Ok(true);
    }
    let mut env: Environment = env::vars()
        .filter(|(k, _)| !k.starts_with('='))
        .map(|(k, v)| (k.to_uppercase(), v))
        .collect();
    env.remove("WOW_COMPANION_SOURCE_EXE");
    env.remove("WOW_COMPANION_WATCH_SOURCE");
    which::which("cargo").context("Cargo is required")?;
    ensure!(
        source::git_at(&ui::interface()?, &["rev-parse", "HEAD"])?.trim()
            == "733304ddcbc8d5253be566457fd2e95f59985d76",
        "Expected the pinned UI source revision from .github/workflows/ci.yml"
    );
    let results = plan.schedule(|id| {
        check(id, &opts, &env).unwrap_or_else(|e| {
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
