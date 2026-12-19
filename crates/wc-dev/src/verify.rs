//! Prepare shared builds once, then run every check as the machine's CPU tickets allow.
#[cfg(test)]
mod tests;
use crate::{
    contain::{self, Stats},
    fresh,
    graph::Set,
    rust, source,
    suites::{
        self, ADDONS, ADDONS_ARROW, ADDONS_LOAD, AGENT, AGENT_PERM, BINARY, CHECKLIST, CLI, CLIENT,
        COMPENDIUM_INT, DATA_TESTS, DEV, DEV_PREFIX, GUIDES, LATENCY, LINT, MARKET, MARKET_TOOLS, MCP_INT,
        NAV_PREFIX, NAV_REST, NAV_TRAVEL, NAV_WALK, REPOSITORY, SHIPPING, SIM_UI, STREAM, TESTS,
        THIRDPARTY, WORKBENCH, WORKSPACE, WORKSPACE_AGENT, WORKSPACE_BUILD, WORKSPACE_HARVEST,
        WORKSPACE_ITEMS, WORKSPACE_LINK, WORKSPACE_MARKET, WOWSIM_PREFIX, WOWSIM_UI, WOWSIM_UNIT,
        affected_cargo_suites, by_area,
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
        Condvar, LazyLock, Mutex, OnceLock,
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

const LOCAL_CACHE: &str = "target/verify";
const PASS_VERSION: &str = "verify-pass-v3";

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
            | DATA_TESTS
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
        AGENT | AGENT_PERM | MARKET | MARKET_TOOLS | STREAM | CLIENT
            | SIM_UI | WORKBENCH | WOWSIM_UI | THIRDPARTY | LATENCY
    )
}

fn needs_dev(name: &str) -> bool {
    matches!(name, LINT | TESTS | SHIPPING | CLI | REPOSITORY)
}

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
enum PrepKind {
    Dev,
    DevTests,
    Companion,
    Wowsim,
    Nav,
}

fn scoped_no_run(prefix: &str, checks: &[&'static str], extra_bin: Option<&str>) -> String {
    let mut lib = false;
    let mut bins: Vec<&str> = Vec::new();
    let mut tests: Vec<&str> = Vec::new();
    if let Some(bin) = extra_bin {
        bins.push(bin);
    }
    for &c in checks {
        let before = c.split(" -- ").next().unwrap_or(c);
        let tokens: Vec<&str> = before.split_whitespace().collect();
        let mut i = 0;
        while i < tokens.len() {
            match tokens[i] {
                "--lib" => lib = true,
                "--bin" if i + 1 < tokens.len() => {
                    if !bins.contains(&tokens[i + 1]) {
                        bins.push(tokens[i + 1]);
                    }
                    i += 1;
                }
                "--test" if i + 1 < tokens.len() => {
                    if !tests.contains(&tokens[i + 1]) {
                        tests.push(tokens[i + 1]);
                    }
                    i += 1;
                }
                _ => {}
            }
            i += 1;
        }
    }
    let mut cmd = format!("{prefix} --no-run");
    if lib {
        cmd.push_str(" --lib");
    }
    for b in bins {
        cmd.push_str(" --bin ");
        cmd.push_str(b);
    }
    for t in tests {
        cmd.push_str(" --test ");
        cmd.push_str(t);
    }
    cmd
}

fn prerequisites(name: &str, prepare: &[(PrepKind, String)]) -> Vec<PrepKind> {
    let mut deps = Vec::new();
    let has = |k: PrepKind| prepare.iter().any(|(kind, _)| *kind == k);
    if needs_dev(name) && has(PrepKind::Dev) {
        deps.push(PrepKind::Dev);
    }
    if is_dev_test(name) && has(PrepKind::DevTests) {
        deps.push(PrepKind::DevTests);
    }
    if (needs_binary(name) || is_workspace_check(name)) && has(PrepKind::Companion) {
        deps.push(PrepKind::Companion);
    }
    if is_wowsim(name) && has(PrepKind::Wowsim) {
        deps.push(PrepKind::Wowsim);
    }
    if is_nav(name) && has(PrepKind::Nav) {
        deps.push(PrepKind::Nav);
    }
    deps
}

struct Plan {
    prepare: Vec<(PrepKind, String)>,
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
        if !checks.is_empty() && !checks.contains(&LINT) {
            checks.push(LINT);
        }
        Self::for_checks(checks)
    }

    /// Build a plan with only the prepare steps required by `checks`.
    fn for_checks(checks: Vec<&'static str>) -> Self {
        let mut prepare = Vec::new();
        if checks.iter().any(|s| needs_dev(s)) {
            prepare.push((PrepKind::Dev, DEV.to_owned()));
        }
        let dev_checks: Vec<&'static str> =
            checks.iter().copied().filter(|s| is_dev_test(s)).collect();
        if dev_checks.len() >= 2 {
            prepare.push((PrepKind::DevTests, scoped_no_run(DEV_PREFIX, &dev_checks, None)));
        }
        let ws_checks: Vec<&'static str> =
            checks.iter().copied().filter(|s| is_workspace_check(s)).collect();
        let sim_needs_bin = checks.iter().any(|s| needs_binary(s));
        let ws_builds_exe =
            ws_checks.contains(&COMPENDIUM_INT) || ws_checks.contains(&MCP_INT);
        if ws_checks.contains(&WORKSPACE) && (sim_needs_bin || ws_checks.len() >= 2) {
            // `cargo test --workspace` unifies workspace features and gives `wow-companion.exe`
            // a distinct fingerprint from `cargo build --bin wow-companion`. Building once with
            // `--workspace --no-run` ensures `WORKSPACE` never overwrites `wow-companion.exe`
            // while concurrent simulator tests execute it.
            prepare.push((PrepKind::Companion, WORKSPACE_BUILD.to_owned()));
        } else if ws_builds_exe && (sim_needs_bin || ws_checks.len() >= 2) {
            // Root integration tests (`tests/*.rs`) build `target/debug/wow-companion.exe` via
            // `CARGO_BIN_EXE_wow-companion`. Pre-building them once avoids overwriting the exe
            // while concurrent simulator tests run it.
            let cmd = scoped_no_run("cargo test --locked --quiet", &ws_checks, None);
            prepare.push((PrepKind::Companion, cmd));
        } else if sim_needs_bin {
            prepare.push((PrepKind::Companion, BINARY.to_owned()));
        } else if ws_checks.len() >= 2 {
            let cmd = scoped_no_run("cargo test --locked --quiet", &ws_checks, None);
            prepare.push((PrepKind::Companion, cmd));
        }
        let wowsim_checks: Vec<&'static str> =
            checks.iter().copied().filter(|s| is_wowsim(s)).collect();
        if wowsim_checks.len() >= 2 {
            prepare.push((PrepKind::Wowsim, scoped_no_run(WOWSIM_PREFIX, &wowsim_checks, None)));
        }
        let nav_checks: Vec<&'static str> =
            checks.iter().copied().filter(|s| is_nav(s)).collect();
        if nav_checks.len() >= 2 {
            prepare.push((PrepKind::Nav, scoped_no_run(NAV_PREFIX, &nav_checks, None)));
        }
        Self { prepare, checks }
    }

    fn schedule(
        &self,
        one: impl Fn(&str) -> State + Sync,
    ) -> Result<BTreeMap<String, State>> {
        if self.prepare.is_empty() && self.checks.is_empty() {
            return Ok(BTreeMap::new());
        }
        let slots: BTreeMap<PrepKind, (Mutex<Option<State>>, Condvar, String)> = self
            .prepare
            .iter()
            .map(|(kind, cmd)| (*kind, (Mutex::new(None), Condvar::new(), cmd.clone())))
            .collect();
        let threads = (self.prepare.len() + self.checks.len()).max(1);
        let pool = rayon::ThreadPoolBuilder::new()
            // Compiles, test binaries and lint take CPU tickets, so they, not a thread count, bound
            // how much runs at once.
            .num_threads(threads)
            .build()?;
        let one = &one;
        let slots = &slots;
        let prepare_list = &self.prepare;
        let results: Mutex<BTreeMap<String, State>> = Mutex::new(BTreeMap::new());
        pool.install(|| {
            rayon::scope(|s| {
                for (kind, cmd) in prepare_list {
                    let kind = *kind;
                    let cmd = cmd.as_str();
                    let results = &results;
                    s.spawn(move |_| {
                        let st = one(cmd);
                        let (lock, cvar, _) = &slots[&kind];
                        *lock.lock().unwrap() = Some(st);
                        cvar.notify_all();
                        results.lock().unwrap().insert(cmd.to_owned(), st);
                    });
                }
                for &chk in &self.checks {
                    let results = &results;
                    s.spawn(move |_| {
                        let deps = prerequisites(chk, prepare_list);
                        let mut blocked_by = None;
                        for dep in deps {
                            let (lock, cvar, dep_cmd) = &slots[&dep];
                            let mut guard = lock.lock().unwrap();
                            while guard.is_none() {
                                guard = cvar.wait(guard).unwrap();
                            }
                            if guard.unwrap() == State::Fail && blocked_by.is_none() {
                                blocked_by = Some(dep_cmd.as_str());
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
        // Content-addressed passes may already exist from another worktree.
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

/// In-memory blake3 cache for files hashed during one `verify` run, so overlapping suites never
/// re-read the same file from disk.
#[derive(Default)]
struct FileHasher {
    ui_pack: OnceLock<Option<PathBuf>>,
    files: Mutex<HashMap<PathBuf, Option<[u8; 32]>>>,
    dirs: Mutex<HashMap<(PathBuf, String), Vec<PathBuf>>>,
}

impl FileHasher {
    fn ui_files(&self, env: &Environment) -> Option<Vec<PathBuf>> {
        let dir = self.ui_pack.get_or_init(|| ui_pack(env)).as_ref()?;
        self.list(dir, "").ok()
    }

    fn list(&self, dir: impl AsRef<Path>, ext: &str) -> Result<Vec<PathBuf>> {
        let key = (dir.as_ref().to_path_buf(), ext.to_owned());
        if let Some(cached) = self.dirs.lock().unwrap().get(&key) {
            return Ok(cached.clone());
        }
        let found = source::files(&key.0, &key.1)?;
        self.dirs.lock().unwrap().insert(key, found.clone());
        Ok(found)
    }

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

fn manifest_of(name: &str) -> PathBuf {
    let tokens: Vec<&str> = name.split_whitespace().collect();
    tokens
        .windows(2)
        .find(|w| w[0] == "--manifest-path")
        .map(|w| PathBuf::from(w[1]))
        .unwrap_or_else(|| PathBuf::from("Cargo.toml"))
}

fn collect_crate_dir(
    base: &Path,
    is_root: bool,
    hasher: &FileHasher,
    out: &mut Vec<PathBuf>,
) -> Option<()> {
    if is_root {
        // The repo root also holds non-crate trees (addon/, docs/, tools/, crates/);
        // collect only its own source/test trees, manifests, and build.rs inputs.
        for sub in ["src", "tests", "examples"] {
            let dir = base.join(sub);
            if dir.is_dir() {
                out.extend(hasher.list(&dir, "").ok()?);
            }
        }
        for top in ["Cargo.toml", "Cargo.lock", "build.rs", "addon/Harvest/Model.lua"] {
            let f = base.join(top);
            if f.is_file() {
                out.push(f);
            }
        }
        return Some(());
    }
    // Every non-target file inside a crate directory (Rust, C/C++ native sources in src/, cpp/,
    // recast/, fixtures, manifests, build.rs) is an input to that crate.
    for entry in fs::read_dir(base).ok()? {
        let entry = entry.ok()?;
        let name = entry.file_name();
        let name = name.to_string_lossy();
        if name.starts_with('.') || name == "target" {
            continue;
        }
        let path = entry.path();
        let kind = entry.file_type().ok()?;
        if kind.is_dir() {
            out.extend(hasher.list(&path, "").ok()?);
        } else if kind.is_file() {
            out.push(path);
        }
    }
    Some(())
}

fn collect_crate_sources(manifest: &Path, include_dev: bool, hasher: &FileHasher) -> Option<Vec<PathBuf>> {
    let roots = rust::crate_roots_with_dev(manifest, include_dev).ok()?;
    let included = rust::crate_included_files(&roots).ok()?;
    let mut files = Vec::new();
    for root in &roots {
        let base = if root.is_empty() {
            PathBuf::new()
        } else {
            PathBuf::from(root)
        };
        collect_crate_dir(&base, root.is_empty(), hasher, &mut files)?;
    }
    for inc in included {
        let p = PathBuf::from(inc);
        if p.is_file() {
            files.push(p);
        }
    }
    Some(files)
}

fn collect_dir_files(dir: &Path, exts: &[&str], hasher: &FileHasher, out: &mut Vec<PathBuf>) -> Option<()> {
    if !dir.is_dir() {
        return Some(());
    }
    if exts.is_empty() {
        out.extend(hasher.list(dir, "").ok()?);
    } else {
        for ext in exts {
            out.extend(hasher.list(dir, ext).ok()?);
        }
    }
    Some(())
}

/// Hash the external inputs read by `data::tests` (`WTF/Account` folder names and `character*.txt`).
fn hash_data_test_externals(h: &mut blake3::Hasher, hasher: &FileHasher) -> Option<()> {
    let settings = wow_companion_settings::Settings::load();
    let addons = settings.get("addons").map(PathBuf::from);
    h.update(b"data-externals\0");
    if let Some(addons) = addons {
        if let Some(accounts) = addons
            .parent()
            .and_then(Path::parent)
            .map(|client| client.join("WTF").join("Account"))
        {
            if accounts.is_dir() {
                let folders = |dir: &Path| -> Vec<PathBuf> {
                    let mut found: Vec<PathBuf> = fs::read_dir(dir)
                        .into_iter()
                        .flatten()
                        .flatten()
                        .map(|e| e.path())
                        .collect();
                    found.retain(|p| p.is_dir() && !p.ends_with("SavedVariables"));
                    found.sort();
                    found
                };
                for account in folders(&accounts) {
                    h.update(account.file_name()?.to_string_lossy().as_bytes());
                    h.update(&[0]);
                    for realm in folders(&account) {
                        for character in folders(&realm) {
                            h.update(character.file_name()?.to_string_lossy().as_bytes());
                            h.update(&[0]);
                        }
                    }
                }
            }
        }
    }
    h.update(b"exports\0");
    if let Ok(made) = wow_companion_settings::made_dir() {
        let mut exports = Vec::new();
        for entry in fs::read_dir(&made).into_iter().flatten().flatten() {
            let path = entry.path();
            let fname = path.file_name().and_then(|n| n.to_str()).unwrap_or("");
            if (fname == "character.txt"
                || (fname.starts_with("character-") && fname.ends_with(".txt")))
                && path.is_file()
            {
                exports.push(path);
            }
        }
        exports.sort();
        for (p, digest) in hasher.hash_many(&exports)? {
            h.update(p.file_name()?.to_string_lossy().as_bytes());
            h.update(&digest);
        }
    }
    Some(())
}

fn player_root() -> Option<PathBuf> {
    if Path::new("player").is_dir() {
        Some(PathBuf::from("player"))
    } else {
        source::checkout().ok().map(|r| r.join("player"))
    }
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

/// Hash the newest SavedVariables file matching `filename` across `accounts`, mirroring
/// `crates/wowsim-core/tests/checklist/characterization.rs::newest`.
fn hash_newest_save(
    h: &mut blake3::Hasher,
    accounts: &Path,
    filename: &str,
    hasher: &FileHasher,
) -> Option<()> {
    let mut saves = Vec::new();
    if accounts.is_dir() {
        for entry in fs::read_dir(accounts).ok()? {
            let p = entry.ok()?.path().join("SavedVariables").join(filename);
            if p.try_exists().ok()? {
                saves.push((p.metadata().ok()?.modified().ok()?, p));
            }
        }
    }
    saves.sort_unstable();
    let Some((time, p)) = saves.pop() else {
        h.update(&[0]);
        return Some(());
    };
    if saves.last().is_some_and(|(t, _)| *t == time) {
        return None;
    }
    let digest = hasher.hash_many(&[p])?[0].1;
    h.update(&[1]);
    h.update(&digest);
    Some(())
}

fn hash_checklist_externals(h: &mut blake3::Hasher, hasher: &FileHasher) -> Option<()> {
    h.update(b"checklist-ext\0");
    let baseline = env::temp_dir().join("tier3-baseline/QuestieDB-Forever/QuestieDB/QuestieDB_Forever.toc");
    hash_optional_file(h, "baseline-toc", &baseline, hasher)?;

    let local = env::var_os("LOCALAPPDATA").map(PathBuf::from);
    if let Some(base) = local {
        let home = base.join("wow-companion");
        let settings_path = home.join("settings.toml");
        hash_optional_file(h, "settings", &settings_path, hasher)?;
        if settings_path.is_file() {
            let text = fs::read_to_string(&settings_path).ok()?;
            if let Some(m) = re!(r#"(?m)^addons\s*=\s*"(.*)""#).captures(&text) {
                let addons = m[1].replace("\\\\", "\\").replace("\\\"", "\"");
                if let Some(accounts) = Path::new(&addons).ancestors().nth(2).map(|p| p.join("WTF/Account")) {
                    hash_newest_save(h, &accounts, "Harvest.lua", hasher)?;
                    hash_newest_save(h, &accounts, "WowCompanion_Loot.lua", hasher)?;
                }
            }
        }
        let harvest_dir = home.join("harvest");
        if harvest_dir.is_dir() {
            let mut chunks = hasher.list(&harvest_dir, "txt").ok()?;
            chunks.sort();
            for (p, digest) in hasher.hash_many(&chunks)? {
                h.update(source::slash(&p).as_bytes());
                h.update(&digest);
            }
        }
        // `catalog_db2` reads SpellName/SpellMisc/SpellCooldowns CSVs for the build in Compendium_Spells.
        let gamedata = home.join("gamedata");
        if gamedata.is_dir() {
            let mut csvs = Vec::new();
            for entry in fs::read_dir(&gamedata).ok()? {
                let dir = entry.ok()?.path();
                if !dir.is_dir() {
                    continue;
                }
                for name in ["SpellName.csv", "SpellMisc.csv", "SpellCooldowns.csv"] {
                    let f = dir.join(name);
                    if f.is_file() {
                        csvs.push(f);
                    }
                }
            }
            csvs.sort();
            for (p, digest) in hasher.hash_many(&csvs)? {
                h.update(source::slash(&p).as_bytes());
                h.update(&digest);
            }
        }
    }
    Some(())
}

// Pass lookup precedes build preparation. Without a current extractor there is
// no proof of the active pack, so let the suite run without a cached verdict.
fn ui_pack(env: &Environment) -> Option<PathBuf> {
    let exe = Path::new(suites::WOWSIM_EXE);
    if !binary_fresh(exe, Path::new("crates/wowsim-core/Cargo.toml")) {
        return None;
    }
    let output = Path::new(env.get(contain::UI_RUN)?).join("pack");
    let mut cmd = Command::new(exe);
    cmd.arg("extract").env_clear().envs(env).stdout(std::process::Stdio::null());
    if contain::run_on_ticket(&mut cmd).ok()?.exit_code != Some(0) {
        return None;
    }
    let path = PathBuf::from(fs::read_to_string(output).ok()?.trim());
    path.is_dir().then_some(path)
}

/// Compute an exact content-addressed digest for `name`, or `None` if `name`'s runtime inputs
/// extend outside what this digest captures.
fn cargo_suite_digest(name: &str, env: &Environment, hasher: &FileHasher) -> Option<[u8; 32]> {
    if !name.starts_with("cargo test ")
        || matches!(name, REPOSITORY | THIRDPARTY | CLIENT | NAV_TRAVEL)
    {
        return None;
    }
    let manifest = manifest_of(name);
    let mut files = collect_crate_sources(&manifest, true, hasher)?;
    let mut extra = blake3::Hasher::new();

    if needs_binary(name) {
        files.extend(collect_crate_sources(Path::new("Cargo.toml"), false, hasher)?);
    }

    match name {
        TESTS => {
            files.extend(suites::shipped_tools().map(PathBuf::from));
            files.push(PathBuf::from("packaging/shipped.ps1"));
        }
        CLI => {
            files.extend(suites::shipped_tools().map(PathBuf::from));
            files.push(PathBuf::from("packaging/shipped.ps1"));
            collect_dir_files(Path::new("addon"), &["toc", "lua"], hasher, &mut files)?;
            collect_dir_files(Path::new("src"), &["rs"], hasher, &mut files)?;
            collect_dir_files(Path::new("tools"), &["py"], hasher, &mut files)?;
            files.push(PathBuf::from("tools/panel_contract.txt"));
        }
        SHIPPING => {
            collect_dir_files(Path::new("packaging"), &[], hasher, &mut files)?;
            collect_dir_files(Path::new("THIRD-PARTY-LICENSES"), &[], hasher, &mut files)?;
            let tracked = source::git(&["ls-files", "-z"]).ok()?;
            extra.update(b"tracked\0");
            extra.update(tracked.as_bytes());
            for path in tracked.split_terminator('\0') {
                if path.starts_with("addon/WowCompanion_Link/Stream/") {
                    continue;
                }
                let p = Path::new(path);
                if p.is_file() {
                    files.push(p.to_path_buf());
                }
            }
        }
        n if is_nav(n) => {
            collect_dir_files(Path::new("addon"), &["lua", "toc"], hasher, &mut files)?;
            if n == NAV_WALK {
                hash_optional_file(
                    &mut extra,
                    "nav-walks-json",
                    Path::new(r"S:\wc-cache\nav-walks.json"),
                    hasher,
                )?;
            }
            if n == NAV_REST {
                let fl = player_root()?.join("addons/WowCompanion_Preferences/FieldLap.lua");
                hash_optional_file(&mut extra, "fieldlap", &fl, hasher)?;
            }
        }
        n if is_workspace_check(n) => {
            files.push(suites::SHARED_RANDOM.into());
            for f in [
                ".mcp.json",
                ".codex/config.toml",
                ".agents/plugins/wc/mcp_config.json",
                "crates/wowsim-core/tests/agent/sandbox.lua",
                "crates/wowsim-core/src/bin/storyboard/draft.json",
            ] {
                let p = PathBuf::from(f);
                if p.is_file() {
                    files.push(p);
                }
            }
            match n {
                WORKSPACE_LINK => {
                    files.push(PathBuf::from("addon/WowCompanion/Startup.lua"));
                    collect_dir_files(Path::new("addon/WowCompanion_Link"), &["lua"], hasher, &mut files)?;
                }
                WORKSPACE_AGENT => {
                    collect_dir_files(Path::new("addon/WowCompanion_Agent"), &["lua"], hasher, &mut files)?;
                    files.push(PathBuf::from("addon/WowCompanion_Panels/Panel.lua"));
                }
                WORKSPACE_MARKET => {
                    collect_dir_files(Path::new("addon/WowCompanion_Market"), &["lua"], hasher, &mut files)?;
                }
                WORKSPACE_HARVEST => {}
                WORKSPACE_ITEMS => {
                    collect_dir_files(Path::new("addon/Compendium_Professions"), &["lua"], hasher, &mut files)?;
                    collect_dir_files(Path::new("addon/Compendium_EGLink"), &["lua", "toc"], hasher, &mut files)?;
                    files.push(PathBuf::from("addon/Harvest_Checklist/Claims.lua"));
                }
                COMPENDIUM_INT => {
                    collect_dir_files(Path::new("addon"), &["lua", "toc"], hasher, &mut files)?;
                    // `availability(None)` reads `%LOCALAPPDATA%\wow-companion\status` if present.
                    if let Ok(made) = wow_companion_settings::made_dir() {
                        let status = made.join("status");
                        if status.exists() {
                            return None;
                        }
                        extra.update(b"status-absent\0");
                    }
                }
                MCP_INT => {
                    collect_dir_files(Path::new("agent"), &[], hasher, &mut files)?;
                    collect_dir_files(Path::new("addon/WowCompanion"), &[], hasher, &mut files)?;
                    collect_dir_files(Path::new("tools"), &[], hasher, &mut files)?;
                }
                DATA_TESTS | WORKSPACE => {
                    // `data::tests` scans every tracked file in the repository.
                    let tracked = source::git(&["ls-files", "-z"]).ok()?;
                    extra.update(b"tracked\0");
                    extra.update(tracked.as_bytes());
                    for path in tracked.split_terminator('\0') {
                        let p = Path::new(path);
                        if p.is_file() {
                            files.push(p.to_path_buf());
                        }
                    }
                    hash_data_test_externals(&mut extra, hasher)?;
                    if n == WORKSPACE
                        && let Ok(made) = wow_companion_settings::made_dir()
                        && made.join("status").exists()
                    {
                        return None;
                    }
                }
                _ => return None,
            }
        }
        WOWSIM_UNIT => {}
        ADDONS | ADDONS_LOAD | ADDONS_ARROW => {
            collect_dir_files(Path::new("addon"), &[], hasher, &mut files)?;
            collect_dir_files(Path::new("tools/channel_traces"), &[], hasher, &mut files)?;
            files.push(PathBuf::from("docs/api-1.60.1-signatures.txt"));
            let ui_rev = source::git_at(&ui::interface().ok()?, &["rev-parse", "HEAD"]).ok()?;
            extra.update(ui_rev.trim().as_bytes());
            let inc = player_root()?.join("addons/WowCompanion_Preferences/ArrowIncidents.lua");
            hash_optional_file(&mut extra, "arrow-incidents", &inc, hasher)?;
        }
        AGENT | AGENT_PERM => {
            files.extend(hasher.ui_files(env)?);
            collect_dir_files(Path::new("addon"), &["lua", "toc"], hasher, &mut files)?;
            collect_dir_files(Path::new("agent"), &[], hasher, &mut files)?;
            collect_dir_files(Path::new("tools"), &[], hasher, &mut files)?;
            for f in [
                "docs/proposals/agent-panel.md",
                "docs/ui-style.md",
                "docs/api-1.60.1-signatures.txt",
            ] {
                files.push(PathBuf::from(f));
            }
            files.extend(suites::shipped_tools().map(PathBuf::from));
        }
        MARKET | MARKET_TOOLS => {
            // `source_ownership` walks addon, src, tools, crates (.py/.rs/.lua).
            for top in ["addon", "src", "tools", "crates"] {
                collect_dir_files(Path::new(top), &["lua", "rs", "py", "toc"], hasher, &mut files)?;
            }
            collect_dir_files(Path::new("agent"), &["md"], hasher, &mut files)?;
            for f in [
                "docs/proposals/ah-trading.md",
                "docs/api-1.60.1-signatures.txt",
            ] {
                files.push(PathBuf::from(f));
            }
        }
        CHECKLIST => {
            collect_dir_files(Path::new("addon"), &[], hasher, &mut files)?;
            for f in [
                "tools/data_coverage_allow.txt",
                "tools/luagame_ui.lua",
                "src/mcp/live/place.lua",
            ] {
                files.push(PathBuf::from(f));
            }
            hash_checklist_externals(&mut extra, hasher)?;
        }
        SIM_UI | WORKBENCH | GUIDES | STREAM | WOWSIM_UI | LATENCY => {
            files.extend(hasher.ui_files(env)?);
            collect_dir_files(Path::new("addon"), &[], hasher, &mut files)?;
            collect_dir_files(Path::new("tools/wowsim"), &[], hasher, &mut files)?;
            collect_dir_files(Path::new("docs/trials"), &[], hasher, &mut files)?;
            for f in ["docs/api-1.60.1-signatures.txt", "docs/ui-taste.json"] {
                files.push(PathBuf::from(f));
            }
        }
        _ => {}
    }

    files.sort();
    files.dedup();
    let hashed = hasher.hash_many(&files)?;

    let mut h = blake3::Hasher::new();
    h.update(PASS_VERSION.as_bytes());
    h.update(&[0]);
    h.update(name.as_bytes());
    h.update(&[0]);
    h.update(rustc_version().as_bytes());
    h.update(&[0]);
    for (k, v) in env {
        if k.starts_with("WC_")
            || k.starts_with("WOW_")
            || k.starts_with("WOWSIM_")
            || k.starts_with("RUST")
            || k.starts_with("CARGO_")
            || k == "LOCALAPPDATA"
        {
            // Ignore ticket scheduling metadata and test-cache-unrelated path envs.
            if matches!(
                k.as_str(),
                "WC_TICKETS_PRIORITY" | "WC_TICKETS_PIPE" | "WC_TICKETS_JOBSERVER" | contain::UI_RUN
            ) {
                continue;
            }
            h.update(k.as_bytes());
            h.update(b"=");
            h.update(v.as_bytes());
            h.update(&[0]);
        }
    }
    h.update(extra.finalize().as_bytes());
    for (p, digest) in hashed {
        h.update(source::slash(&p).as_bytes());
        h.update(&[0]);
        h.update(&digest);
    }
    Some(h.finalize().into())
}

fn prepare_fresh(name: &str) -> bool {
    let (exe, manifest) = match name {
        DEV => (
            Path::new("crates/wc-dev/target/release/wc-dev.exe"),
            Path::new("crates/wc-dev/Cargo.toml"),
        ),
        BINARY => (
            Path::new("target/debug/wow-companion.exe"),
            Path::new("Cargo.toml"),
        ),
        _ => return false,
    };
    binary_fresh(exe, manifest)
}

fn binary_fresh(exe: &Path, manifest: &Path) -> bool {
    let Ok(roots) = rust::crate_roots(manifest) else {
        return false;
    };
    let mut extra = Vec::new();
    for root in roots {
        let base = if root.is_empty() {
            PathBuf::from(".")
        } else {
            PathBuf::from(root)
        };
        for top in ["Cargo.toml", "Cargo.lock", "build.rs"] {
            let f = base.join(top);
            if f.is_file() {
                extra.push(f);
            }
        }
    }
    fresh::binary_fresh(exe, &extra)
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

fn check(
    name: &str,
    opts: &Options,
    env: &Environment,
    cache_dir: &Path,
    precomputed: Option<[u8; 32]>,
) -> Result<State> {
    if !opts.no_cache && !opts.strict && prepare_fresh(name) {
        println!("same {name} (fresh)");
        return Ok(State::Same);
    }

    let scratch = Scratch::new(Path::new(LOCAL_CACHE))?;
    let log = scratch.0.join("output");
    let output = fs::File::create(&log)?;
    let mut cmd = command(name, env)?;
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
    if !ok {
        println!("{}", String::from_utf8_lossy(&fs::read(log)?).trim_end());
    }
    if let Some(digest) = precomputed {
        let cpath = pass_cache_path(cache_dir, &digest);
        if ok {
            let pass = CargoPass {
                digest,
                stats,
                when: SystemTime::now(),
            };
            let publish_scratch = Scratch::new(cache_dir)?;
            publish_scratch.publish(&cpath, &serde_json::to_vec(&pass)?)?;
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
    for (_, name) in &plan.prepare {
        println!("  {name}")
    }
    for name in &plan.checks {
        println!("  {name}")
    }
    if opts.plan || plan.checks.is_empty() {
        return Ok(true);
    }
    let mut env: Environment = env::vars()
        .filter(|(k, _)| !k.starts_with('='))
        .map(|(k, v)| (k.to_uppercase(), v))
        .collect();
    let run = contain::UiRun::new()?;
    env.insert(contain::UI_RUN.into(), run.path().to_str().context("non-UTF8 run directory")?.into());
    env.remove("WOW_COMPANION_SOURCE_EXE");
    env.remove("WOW_COMPANION_WATCH_SOURCE");
    which::which("cargo").context("Cargo is required")?;
    ensure!(
        source::git_at(&ui::interface()?, &["rev-parse", "HEAD"])?.trim()
            == "733304ddcbc8d5253be566457fd2e95f59985d76",
        "Expected the pinned UI source revision from .github/workflows/ci.yml"
    );

    let cache_dir = pass_cache_dir();
    let hasher = FileHasher::default();
    let digests: HashMap<&'static str, Option<[u8; 32]>> = if opts.no_cache {
        HashMap::new()
    } else {
        plan.checks
            .par_iter()
            .copied()
            .map(|name| (name, cargo_suite_digest(name, &env, &hasher)))
            .collect()
    };

    let mut results: BTreeMap<String, State> = BTreeMap::new();
    let mut remaining = Vec::new();
    for &name in &plan.checks {
        if !opts.no_cache
            && !opts.strict
            && let Some(Some(digest)) = digests.get(name)
            && cached_hit(&cache_dir, name, digest)
        {
            results.insert(name.to_owned(), State::Same);
            continue;
        }
        remaining.push(name);
    }

    let runnable = Plan::for_checks(remaining);
    let ran = runnable.schedule(|id| {
        let digest = digests.get(id).copied().flatten();
        check(id, &opts, &env, &cache_dir, digest).unwrap_or_else(|e| {
            eprintln!("FAIL {id}: {e:#}");
            State::Fail
        })
    })?;
    results.extend(ran);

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
