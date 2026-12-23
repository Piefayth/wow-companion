//! Prepare shared builds once, then run every check as the machine's CPU tickets allow.
mod inputs;
use crate::evidence;
mod receipt;
mod selection;
use selection::Selection;
use inputs::{Inputs, Repo};
#[cfg(test)]
mod tests;
use crate::{
    contain::{self, Stats},
    fresh,
    graph::Set,
    rust, source,
    suites::{
        self, AGENT, BINARY, CLIENT, COMPENDIUM_INT, DEV_PREFIX, LINT, MARKET, MCP_INT, NAV_CORE,
        NAV_PREFIX, NAV_TRAVEL, STREAM,
        WORKSPACE, WORKSPACE_AGENT, WORKSPACE_BUILD,
        WORKSPACE_HARVEST, WORKSPACE_ITEMS, WORKSPACE_LINK, WORKSPACE_MARKET,
        WOWSIM_PREFIX, by_area,
    },
    ui,
};
use anyhow::{Context, Result, ensure};
use rayon::prelude::*;
use std::{
    collections::{BTreeMap, HashMap},
    env, fs,
    path::{Path, PathBuf},
    process::{self, Command},
    sync::{
        Condvar, LazyLock, Mutex,
        atomic::{AtomicUsize, Ordering},
    },
    time::{Instant, SystemTime},
};

#[derive(clap::Args)]
#[command(group(clap::ArgGroup::new("selection").required(true).args(["areas", "changed", "suite"])))]
pub struct Options {
    /// Area names or all.
    #[arg(conflicts_with_all = ["filter", "base", "head"])]
    areas: Vec<String>,
    /// Run suites with the same shared builds and pass records as --changed.
    #[arg(long, value_enum, ignore_case = true, conflicts_with_all = ["base", "head"])]
    suite: Vec<suites::Suite>,
    /// Test name and harness arguments. Filtered runs never read or write suite records.
    #[arg(last = true, conflicts_with = "changed")]
    filter: Vec<String>,
    #[arg(long)]
    changed: bool,
    #[arg(long, requires = "changed")]
    base: Option<String>,
    /// Compare the checked-out commit to base.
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

const LOCAL_CACHE: &str = "target/verify";
const PASS_VERSION: &str = "verify-pass-v5";

fn is_dev_test(name: &str) -> bool {
    name.starts_with(DEV_PREFIX) && !name.contains(" --no-run")
}

fn is_wowsim(name: &str) -> bool {
    name.starts_with(WOWSIM_PREFIX) && !name.contains(" --no-run")
}

fn is_nav(name: &str) -> bool {
    name.starts_with(NAV_PREFIX) && !name.contains(" --no-run")
}

fn is_workspace_check(name: &str) -> bool {
    matches!(
        name,
        WORKSPACE
            | WORKSPACE_LINK
            | WORKSPACE_AGENT
            | WORKSPACE_MARKET
            | WORKSPACE_HARVEST
            | WORKSPACE_ITEMS
            | COMPENDIUM_INT
            | MCP_INT
    )
}

fn needs_binary(name: &str) -> bool {
    matches!(
        name,
        AGENT | MARKET | STREAM | CLIENT
    )
}

fn scoped_no_run(prefix: &str, checks: &[&str]) -> String {
    let mut targets = Vec::new();
    for check in checks {
        let mut args = check.split_whitespace();
        while let Some(arg) = args.next() {
            let target = match arg {
                "--" => break,
                "--lib" => arg.to_owned(),
                "--bin" | "--test" => format!("{arg} {}", args.next().expect("target name")),
                _ => continue,
            };
            if !targets.contains(&target) {
                targets.push(target);
            }
        }
    }
    format!("{prefix} --no-run {}", targets.join(" "))
}

struct Plan {
    prepare: Vec<(Vec<&'static str>, String)>,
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
    fn new(checks: Vec<&'static str>) -> Self {
        Self::selected(checks, &Selection::default())
    }

    fn selected(checks: Vec<&'static str>, selection: &Selection) -> Self {
        let mut prepare = Vec::new();
        let group = |include: fn(&str) -> bool| checks.iter().copied().filter(|s| include(s)).collect::<Vec<_>>();
        let shared = |prefix: &str, suites: Vec<&'static str>| {
            (suites.len() >= 2).then(|| {
                let cmd = scoped_no_run(prefix, &suites);
                (suites, cmd)
            })
        };
        prepare.extend(shared(DEV_PREFIX, group(is_dev_test)));

        // Keep the exact consumers with each build for scheduling and for retries on base.
        let mut workspace = group(is_workspace_check);
        let consumers: Vec<_> = group(needs_binary).into_iter()
            .filter(|s| !selection.exact.contains_key(s) || selection.companion.contains(*s)).collect();
        if !consumers.is_empty() || workspace.len() >= 2 {
            let cmd = if workspace.contains(&WORKSPACE) {
                WORKSPACE_BUILD.to_owned()
            } else if !consumers.is_empty() && !workspace.contains(&COMPENDIUM_INT) && !workspace.contains(&MCP_INT) {
                BINARY.to_owned()
            } else {
                scoped_no_run("cargo test --locked --quiet", &workspace)
            };
            workspace.extend(consumers);
            prepare.push((workspace, cmd));
        }
        prepare.extend(shared(WOWSIM_PREFIX, group(is_wowsim)));
        prepare.extend(shared(NAV_PREFIX, group(is_nav)));
        Self { prepare, checks }
    }

    fn failed_checks(&self, results: &BTreeMap<String, State>, named: &BTreeMap<String, Set>) -> BTreeMap<String, Vec<String>> {
        let mut failed = BTreeMap::new();
        for (name, state) in results {
            if *state != State::Fail { continue }
            if name == LINT {
                failed.insert(name.clone(), vec![]);
            } else if let Some((group, _)) = self.prepare.iter().find(|(_, cmd)| cmd == name) {
                failed.insert(name.clone(), group.iter().map(|s| suites::label(s)).collect());
            } else {
                let label = suites::label(name);
                if !named.contains_key(&label) { failed.insert(label.clone(), vec![label]); }
            }
        }
        failed
    }

    fn schedule(
        &self,
        one: impl Fn(&str) -> State + Sync,
    ) -> Result<BTreeMap<String, State>> {
        if self.prepare.is_empty() && self.checks.is_empty() {
            return Ok(BTreeMap::new());
        }
        let slots: Vec<_> = self.prepare.iter()
            .map(|(group, cmd)| (group, cmd.as_str(), Mutex::new(None), Condvar::new()))
            .collect();
        let threads = (self.prepare.len() + self.checks.len()).max(1);
        let pool = rayon::ThreadPoolBuilder::new()
            // Compiles, test binaries and lint take CPU tickets, so they, not a thread count, bound
            // how much runs at once.
            .num_threads(threads)
            .build()?;
        let one = &one;
        let results: Mutex<BTreeMap<String, State>> = Mutex::new(BTreeMap::new());
        pool.install(|| {
            rayon::scope(|s| {
                for &(_, cmd, ref lock, ref cvar) in &slots {
                    let results = &results;
                    s.spawn(move |_| {
                        let st = one(cmd);
                        *lock.lock().unwrap() = Some(st);
                        cvar.notify_all();
                        results.lock().unwrap().insert(cmd.to_owned(), st);
                    });
                }
                for &chk in &self.checks {
                    let results = &results;
                    let slots = &slots;
                    s.spawn(move |_| {
                        let mut blocked_by = None;
                        for (group, cmd, lock, cvar) in slots {
                            if !group.contains(&chk) { continue }
                            let mut guard = lock.lock().unwrap();
                            while guard.is_none() {
                                guard = cvar.wait(guard).unwrap();
                            }
                            if guard.unwrap() == State::Fail && blocked_by.is_none() {
                                blocked_by = Some(*cmd);
                            }
                        }
                        let st = if let Some(dep) = blocked_by {
                            println!("blocked {chk} by {dep}");
                            State::Blocked
                        } else {
                            one(chk)
                        };
                        results.lock().unwrap().insert(chk.to_owned(), st);
                    });
                }
            });
        });
        Ok(results.into_inner().unwrap())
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
        // Content-addressed entries may already exist from another worktree.
        match fs::rename(&tmp, path) {
            Ok(()) => Ok(()),
            Err(_) if path.is_file() => {
                let _ = fs::remove_file(&tmp);
                Ok(())
            }
            Err(e) => Err(e.into()),
        }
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

fn pass_cache_dir() -> PathBuf {
    contain::shared_cache_dir("wc-verify-cache").unwrap_or_else(|| PathBuf::from(LOCAL_CACHE))
}

fn pass_cache_path(dir: &Path, digest: &[u8; 32]) -> PathBuf {
    dir.join(format!("pass-{}.json", blake3::Hash::from(*digest).to_hex()))
}

fn test_records(dir: &Path) -> Result<Vec<evidence::Test>> {
    let mut tests = Vec::new();
    for entry in fs::read_dir(dir)? {
        tests.push(bincode::deserialize(&fs::read(entry?.path())?)?);
    }
    ensure!(!tests.is_empty(), "empty test recording {}", dir.display());
    Ok(tests)
}

/// The tests of one check that asked for the simulator pack in vain, each with the reason.
fn refusals(dir: &Path) -> Result<BTreeMap<String, String>> {
    let rows = match fs::read_dir(dir) {
        Ok(rows) => rows,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(BTreeMap::new()),
        Err(e) => return Err(e.into()),
    };
    rows.map(|row| {
        let row: evidence::Refusal = bincode::deserialize(&fs::read(row?.path())?)?;
        let (_, test) = row.test.split_once("::").context("missing target")?;
        Ok((test.to_owned(), row.reason))
    }).collect()
}

/// A check's output without what the tests in `refused` printed: they all say the same.
fn told<'a>(log: &'a str, refused: &'a Set) -> impl Iterator<Item = &'a str> {
    let mut skip = false;
    log.lines().filter(move |line| {
        if let Some(test) = line.strip_prefix("---- ").and_then(|l| l.strip_suffix(" stdout ----")) {
            skip = refused.contains(test);
        } else if *line == "failures:" {
            skip = false;
        }
        !skip
    })
}

fn attach_records(cmd: &mut Command, scratch: &Scratch) -> Result<PathBuf> {
    let path = std::path::absolute(scratch.0.join("records"))?;
    cmd.env(evidence::DIRECTORY, &path);
    Ok(path)
}

/// In-memory blake3 cache for files hashed during one command run, so overlapping suites never
/// re-read the same file from disk.
#[derive(Default)]
struct FileHasher {
    files: Mutex<HashMap<PathBuf, Option<[u8; 32]>>>,
}

impl FileHasher {
    fn hash_many(&self, paths: &[PathBuf]) -> Option<Vec<(PathBuf, [u8; 32])>> {
        let missing: Vec<PathBuf> = {
            let guard = self.files.lock().unwrap();
            paths
                .iter()
                .filter(|p| !guard.contains_key(*p))
                .cloned()
                .collect()
        };
        if !missing.is_empty() {
            let computed: Vec<(PathBuf, Option<[u8; 32]>)> = missing
                .into_par_iter()
                .map(|p| {
                    let h = fs::read(&p).ok().map(|b| *blake3::hash(&b).as_bytes());
                    (p, h)
                })
                .collect();
            let mut guard = self.files.lock().unwrap();
            for (p, h) in computed {
                guard.entry(p).or_insert(h);
            }
        }
        let guard = self.files.lock().unwrap();
        let mut out = Vec::with_capacity(paths.len());
        for p in paths {
            let h = (*guard.get(p)?)?;
            out.push((p.clone(), h));
        }
        Some(out)
    }

    fn hash_opt(&self, path: &Path) -> Option<Option<[u8; 32]>> {
        match path.try_exists() {
            Ok(false) => Some(None),
            Ok(true) => {
                let one = self.hash_many(&[path.to_path_buf()])?;
                Some(Some(one[0].1))
            }
            Err(_) => None,
        }
    }
}

pub(crate) fn affected_checks(changed: &Set, explicit: &Set, base: &str) -> Result<Vec<&'static str>> {
    let mut repo = Repo::new(Path::new("."), pass_cache_dir(), changed)?;
    let mut checks = repo.affected(changed)?;
    Selection::changed(&mut repo, base, changed, explicit, &environment(), &mut checks)?;
    Ok(checks)
}

fn player_root() -> Option<PathBuf> {
    wow_companion_settings::player_dir()
}

fn hash_optional_file(h: &mut blake3::Hasher, label: &str, path: &Path, hasher: &FileHasher) -> Option<()> {
    h.update(label.as_bytes());
    h.update(&[0]);
    match hasher.hash_opt(path)? {
        Some(digest) => {
            h.update(&[1]);
            h.update(&digest);
        }
        None => {
            h.update(&[0]);
        }
    }
    Some(())
}

fn hash_suite_inputs(
    name: &str,
    mut files: Vec<PathBuf>,
    extra: &[u8; 32],
    env: Option<&Environment>,
    hasher: &FileHasher,
) -> Option<[u8; 32]> {
    files.sort();
    files.dedup();
    let hashed = hasher.hash_many(&files)?;

    let mut h = blake3::Hasher::new();
    h.update(PASS_VERSION.as_bytes());
    h.update(&[0]);
    h.update(name.as_bytes());
    h.update(&[0]);
    if let Some(env) = env {
        h.update(rustc_version().as_bytes());
        h.update(&[0]);
        let declared = suites::environment(name)?;
        for (key, value) in env {
            if declared(key) {
                h.update(key.as_bytes());
                h.update(b"=");
                h.update(value.as_bytes());
                h.update(&[0]);
            }
        }
    }
    h.update(extra);
    for (p, digest) in hashed {
        h.update(source::slash(&p).as_bytes());
        h.update(&[0]);
        h.update(&digest);
    }
    Some(h.finalize().into())
}

fn cargo_suite_digest(name: &str, inputs: &Inputs, env: &Environment, hasher: &FileHasher) -> Option<[u8; 32]> {
    let files: Vec<PathBuf> = inputs.files().into_iter().map(PathBuf::from).collect();
    let mut extra = blake3::Hasher::new();
    match name {
        LINT | NAV_TRAVEL => return None,
        NAV_CORE => {
            let fl = player_root()?.join("addons/WowCompanion_Preferences/FieldLap.lua");
            hash_optional_file(&mut extra, "fieldlap", &fl, hasher)?;
        }
        WORKSPACE | COMPENDIUM_INT => {
            if wow_companion_settings::made_dir().is_ok_and(|p| p.join("status").exists()) {
                return None;
            }
            extra.update(b"status-absent\0");
        }
        _ if is_wowsim(name) => return None,
        _ => {}
    }
    hash_suite_inputs(name, files, extra.finalize().as_bytes(), Some(env), hasher)
}

fn companion_fresh() -> bool {
    let Ok(roots) = rust::crate_roots(Path::new("Cargo.toml")) else {
        return false;
    };
    let mut extra = vec![PathBuf::from("Cargo.lock")];
    for root in roots {
        let base = Path::new(&root);
        for top in ["Cargo.toml", "build.rs"] {
            let f = base.join(top);
            if f.is_file() {
                extra.push(f);
            }
        }
    }
    fresh::binary_fresh(Path::new(suites::COMPANION_PATH), Path::new("."), &extra)
}

type Environment = BTreeMap<String, String>;

fn environment() -> Environment {
    let mut env: Environment = env::vars()
        .filter(|(k, _)| !k.starts_with('='))
        .map(|(k, v)| (k.to_uppercase(), v))
        .collect();
    env.remove("WOW_COMPANION_SOURCE_EXE");
    env.remove("WOW_COMPANION_WATCH_SOURCE");
    env.remove(evidence::DIRECTORY);
    env.remove(evidence::REFUSALS);
    env.remove(receipt::OUTPUT);
    env
}

fn command(name: &str, env: &Environment) -> Result<Command> {
    if let Some(args) = name.strip_prefix("cargo ") {
        let mut cmd = contain::cargo_with_env(env)?;
        let mut args = args.split_whitespace();
        let sub = args.next().context("missing Cargo subcommand")?;
        cmd.arg(sub);
        if sub == "test" {
            cmd.arg("--no-fail-fast");
        }
        cmd.args(args);
        return Ok(cmd);
    }
    ensure!(name == LINT, "unknown check {name}");
    let mut cmd = Command::new(env::current_exe()?);
    cmd.arg("lint").env_clear().envs(env);
    Ok(cmd)
}

fn filtered_command(name: &str, env: &Environment, args: &[String], scratch: &Scratch) -> Result<Command> {
    let Some((target, _)) = name.split_once(" -- ") else {
        let mut cmd = command(name, env)?;
        cmd.arg("--").args(args);
        return Ok(cmd);
    };
    // Libtest ORs positive filters, and --exact also changes the meaning of --skip.
    // Intersect the requested name with the suite's actual test list instead.
    let (filter, flags) = args.split_first().unwrap();
    if filter.starts_with('-') {
        ensure!(args.iter().all(|a| a.starts_with('-') && a != "--exact"),
            "put the test name first, before harness options");
        let mut cmd = command(name, env)?;
        cmd.args(args);
        return Ok(cmd);
    }
    ensure!(flags.iter().all(|a| a.starts_with('-')), "expected one test name followed by harness options");
    let list = scratch.0.join("tests");
    let mut cmd = command(name, env)?;
    cmd.arg("--list").stdout(fs::File::create(&list)?);
    ensure!(contain::run(&mut cmd)?.exit_code == Some(0), "listing tests for {name} failed");
    let tests = fs::read_to_string(list)?;
    let exact = flags.iter().any(|a| a == "--exact");
    let names: Vec<_> = tests.lines().filter_map(|line| line.strip_suffix(": test"))
        .filter(|test| if exact { test == filter } else { test.contains(filter) }).collect();
    ensure!(!names.is_empty(), "no test matching {filter:?} in {name}");
    let mut cmd = command(target, env)?;
    cmd.args(["--", "--exact"]).args(names).args(flags.iter().filter(|a| *a != "--exact"));
    Ok(cmd)
}

fn cached_hit(cache_dir: &Path, name: &str, digest: &[u8; 32]) -> bool {
    let cpath = pass_cache_path(cache_dir, digest);
    if let Ok(bytes) = fs::read(&cpath)
        && let Ok(pass) = serde_json::from_slice::<CargoPass>(&bytes)
        && pass.stats.exit_code == Some(0)
        && pass.digest == *digest
    {
        println!(
            "same {name} passed {:.0}s ago ({:.2}s wall, {:.2}s CPU, {:.0} MB peak)",
            pass.when.elapsed().unwrap_or_default().as_secs_f64(),
            pass.stats.wall_ms / 1000.,
            pass.stats.cpu_ms / 1000.,
            pass.stats.peak_mb
        );
        return true;
    }
    false
}

fn outcomes(log: &str) -> (Set, Set) {
    let mut passed = Set::new();
    let mut failed = Set::new();
    for line in log.lines() {
        let Some((name, status)) = line.strip_prefix("test ").and_then(|l| l.rsplit_once(" ... ")) else { continue };
        match status {
            "ok" => { passed.insert(name.to_owned()); }
            "FAILED" => { failed.insert(name.to_owned()); }
            _ => {}
        }
    }
    (passed, failed)
}

fn check(
    name: &str,
    opts: &Options,
    env: &Environment,
    cache_dir: &Path,
    precomputed: Option<[u8; 32]>,
    record: Option<(&Repo, Inputs)>,
    selection: &Selection,
    report: Option<&Mutex<receipt::Receipt>>,
    without_pack: &Mutex<BTreeMap<String, BTreeMap<String, Set>>>,
) -> Result<State> {
    if name == BINARY && !opts.no_cache && !opts.strict && companion_fresh() {
        println!("same {name} (fresh)");
        return Ok(State::Same);
    }

    let scratch = Scratch::new(Path::new(LOCAL_CACHE))?;
    let log = scratch.0.join("output");
    let output = fs::File::create(&log)?;
    let filtered = !opts.filter.is_empty() && opts.suite[0].command() == name;
    let mut cmd = if filtered {
        let mut cmd = filtered_command(name, env, &opts.filter, &scratch)?;
        if report.is_some() { cmd.arg("--format=pretty"); }
        cmd
    } else if name.starts_with("cargo test ") && !name.contains(" --no-run") {
        let (target, filter) = name.split_once(" -- ").unwrap_or((name, ""));
        let mut cmd = command(target, env)?;
        if record.is_some() { cmd.arg("--message-format=json-render-diagnostics"); }
        cmd.args(["--", "--format", "pretty"]);
        if let Some(tests) = selection.exact.get(name) {
            cmd.arg("--exact").args(tests);
        } else {
            cmd.args(filter.split_whitespace());
        }
        cmd
    } else {
        command(name, env)?
    };
    let records = if opts.head.is_some() && report.is_some() && record.is_some() && is_wowsim(name) {
        Some(attach_records(&mut cmd, &scratch)?)
    } else {
        None
    };
    let asked = std::path::absolute(scratch.0.join("refusals"))?;
    cmd.env(evidence::REFUSALS, &asked);
    cmd.stdout(output.try_clone()?).stderr(output);
    // Lint computes on one ticket, stopped past the hold limit. A Cargo suite holds none: its
    // compiles and test binaries take their own (each stopped past the limit), so they are not
    // squeezed through one.
    let stats = if name.starts_with("cargo ") {
        contain::run(&mut cmd)?
    } else {
        contain::run_on_ticket(&mut cmd)?
    };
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
    let said = fs::read(&log)?;
    let said = String::from_utf8_lossy(&said);
    let (ran, failed) = outcomes(&said);
    let mut refused = Set::new();
    if !ok {
        let mut all = without_pack.lock().unwrap();
        for (test, reason) in refusals(&asked)? {
            if failed.contains(&test) {
                refused.insert(test.clone());
                all.entry(reason).or_default().entry(suites::label(name)).or_default().insert(test);
            }
        }
    }
    if !ok || filtered {
        for line in told(&said, &refused) {
            if filtered || !line.starts_with(r#"{"reason":"#) {
                println!("{line}");
            }
        }
    }
    let mut passed = Set::new();
    if (report.is_some() && (record.is_some() || filtered) && name.starts_with("cargo test ")) || selection.exact.contains_key(name) {
        if !failed.is_empty() && let Some(report) = report {
            report.lock().unwrap().failed.insert(suites::label(name), failed);
        }
        if ok && let Some(expected) = selection.exact.get(name) {
            ensure!(&ran == expected, "expected {expected:?}, ran {ran:?}");
        }
        passed = ran;
    }
    if !ok {
        if let Some(digest) = precomputed {
            let _ = fs::remove_file(pass_cache_path(cache_dir, &digest));
        }
        return Ok(State::Fail);
    }
    if let Some((repo, mut inputs)) = record {
        inputs.record(name, &log)?;
        if let Some(report) = report {
            let suite = if let Some(path) = records {
                selection.record(name, repo, &inputs, passed, &path, &log)?
            } else {
                receipt::Suite { build: None, passed: passed.into_iter().map(|n| (n, None)).collect() }
            };
            report.lock().unwrap().suites.insert(suites::label(name), suite);
        }
        if inputs.recorded() && let Some(digest) = cargo_suite_digest(name, &inputs, env, repo.hasher()) {
            let pass = CargoPass { digest, stats, when: SystemTime::now() };
            Scratch::new(cache_dir)?.publish(&pass_cache_path(cache_dir, &digest), &serde_json::to_vec(&pass)?)?;
        }
    }
    Ok(State::Ok)
}

pub fn run(opts: Options) -> Result<bool> {
    let start = Instant::now();
    let cache_dir = pass_cache_dir();
    let mut repo = None;
    let mut env = environment();
    let mut selection = Selection::default();
    let output = env::var_os(receipt::OUTPUT).filter(|_| (opts.head.is_some() || !opts.suite.is_empty()) && !opts.no_cache);
    let (summary, plan) = if !opts.suite.is_empty() {
        let mut checks = Vec::new();
        for suite in &opts.suite {
            ensure!(!checks.contains(&suite.command()), "duplicate suite {}", suites::label(suite.command()));
            checks.push(suite.command());
        }
        let mut summary = format!("suite {}", checks.iter().map(|s| suites::label(s)).collect::<Vec<_>>().join(", "));
        if !opts.filter.is_empty() {
            ensure!(checks.len() == 1, "a test filter requires a single suite");
            summary.push_str(&format!(" -- {}", opts.filter.join(" ")));
        }
        (summary, Plan::new(checks))
    } else if opts.changed {
        match suites::changed_paths(Path::new("."), opts.base.as_deref(), opts.head.as_deref()) {
            Ok((base, files)) => {
                let mut inputs = Repo::new(Path::new("."), cache_dir.clone(), &files)?;
                let mut checks = inputs.affected(&files)?;
                selection = Selection::changed(&mut inputs, &base, &files, &Set::new(), &env, &mut checks)?;
                if let Some(head) = &opts.head {
                    let commit = source::git(&["rev-parse", "--verify", head])?;
                    ensure!(commit == source::git(&["rev-parse", "HEAD"])?, "--head must be checked out");
                    selection.tree = source::git(&["rev-parse", "HEAD^{tree}"])?.trim().into();
                }
                repo = Some(inputs);
                (format!("{} changed paths (base {:.8})", files.len(), base), Plan::selected(checks, &selection))
            }
            Err(err) if output.is_some() => return Err(err),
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
    for (_, name) in &plan.prepare {
        println!("  {name}")
    }
    for name in &plan.checks {
        if let Some(tests) = selection.exact.get(name) {
            println!("  {} -- --exact {}", name.split(" -- ").next().unwrap(), crate::graph::join(tests, " "));
        } else {
            println!("  {name}");
        }
    }
    if opts.plan || plan.checks.is_empty() {
        return Ok(true);
    }
    let run = contain::UiRun::new()?;
    env.insert(evidence::RUN.into(), run.path().to_str().context("non-UTF8 run directory")?.into());
    if plan.checks.iter().any(|s| *s != LINT) { which::which("cargo").context("Cargo is required")?; }
    ensure!(
        source::git_at(&ui::interface()?, &["rev-parse", "HEAD"])?.trim()
            == "733304ddcbc8d5253be566457fd2e95f59985d76",
        "Expected the pinned UI source revision from .github/workflows/ci.yml"
    );

    let mut records = HashMap::new();
    if !opts.no_cache && opts.filter.is_empty() {
        if repo.is_none() { repo = Some(Repo::new(Path::new("."), cache_dir.clone(), &Set::new())?); }
        let repo = repo.as_mut().unwrap();
        for &name in &plan.checks {
            if name != LINT {
                records.insert(name, repo.inputs(name)?);
            }
        }
    }
    let digests: HashMap<_, _> = records.par_iter().filter_map(|(&name, inputs)| {
        let repo = repo.as_ref()?;
        if !inputs.recorded() { return None; }
        Some((name, cargo_suite_digest(name, &inputs, &env, repo.hasher())?))
    }).collect();

    let mut results: BTreeMap<String, State> = BTreeMap::new();
    let mut remaining = Vec::new();
    for &name in &plan.checks {
        if !opts.strict
            && let Some(digest) = digests.get(name)
            && cached_hit(&cache_dir, name, digest)
        {
            results.insert(name.to_owned(), State::Same);
            continue;
        }
        remaining.push(name);
    }

    let report = Mutex::new(receipt::Receipt::default());
    let without_pack = Mutex::new(BTreeMap::new());
    let runnable = Plan::selected(remaining, &selection);
    let ran = runnable.schedule(|id| {
        let digest = digests.get(id).copied();
        let record = repo.as_ref().zip(records.get(id).cloned());
        check(id, &opts, &env, &cache_dir, digest, record, &selection, output.as_ref().map(|_| &report), &without_pack).unwrap_or_else(|e| {
            eprintln!("FAIL {id}: {e:#}");
            State::Fail
        })
    })?;
    results.extend(ran);
    let refused = without_pack.into_inner().unwrap();
    for (reason, suites) in &refused {
        println!("{} failed tests need the simulator pack, which cannot be built: {reason}", suites.values().map(Set::len).sum::<usize>());
    }
    if let Some(path) = output {
        let updated = report.into_inner().unwrap();
        for &name in &plan.checks {
            if name != LINT { selection.receipt.suites.remove(&suites::label(name)); }
        }
        selection.receipt.suites.extend(updated.suites);
        selection.receipt.failed = updated.failed;
        selection.receipt.refused = refused;
        selection.receipt.checks = runnable.failed_checks(&results, &selection.receipt.failed);
        fs::write(path, serde_json::to_vec(&selection.receipt)?)?;
    }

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
