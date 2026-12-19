//! Start suspended, assign the whole tree before user code runs, then measure that job alone.
//! Compiles and test binaries run on the machine's CPU tickets (`wc-tickets`), with sccache behind them.
use crate::job::{self, check};
use anyhow::{Context, Result, ensure};
use wow_companion_settings::{Engine, Settings};
use std::{
    collections::BTreeMap,
    ffi::{OsString, c_void},
    mem::size_of,
    net::Ipv4Addr,
    os::windows::{
        io::{AsRawHandle, RawHandle},
        process::CommandExt,
    },
    path::{Component, Path, PathBuf, Prefix},
    process::{Command, Stdio},
    ptr::null_mut,
    time::{Duration, Instant},
};

#[repr(C)]
#[derive(Default)]
struct Accounting {
    user: i64,
    kernel: i64,
    period: [i64; 2],
    faults: u32,
    total: u32,
    active: u32,
    terminated: u32,
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn QueryInformationJobObject(job: RawHandle, class: u32, data: *mut c_void, size: u32, written: *mut u32) -> i32;
    fn TerminateJobObject(job: RawHandle, code: u32) -> i32;
    fn WaitForSingleObject(process: RawHandle, milliseconds: u32) -> u32;
}

#[link(name = "ntdll")]
unsafe extern "system" {
    fn NtResumeProcess(process: RawHandle) -> i32;
}

#[derive(Debug, serde::Serialize, serde::Deserialize)]
pub struct Stats {
    pub exit_code: Option<i32>,
    pub processes: u32,
    pub peak_mb: f64,
    pub cpu_ms: f64,
    pub wall_ms: f64,
}

#[derive(clap::Args)]
pub struct Run {
    #[arg(long, default_value = "4", value_parser = gib)]
    mem_gb: usize,
    #[arg(long, value_parser = gib)]
    total_gb: Option<usize>,
    #[arg(long, value_name = "DIR")]
    cwd: Option<PathBuf>,
    #[arg(required = true, trailing_var_arg = true)]
    program: Vec<String>,
}

fn gib(value: &str) -> Result<usize, String> {
    let bytes = value.parse::<f64>().unwrap_or_default() * (1_u64 << 30) as f64;
    if !(1.0..usize::MAX as f64).contains(&bytes) {
        return Err("expected positive GiB".into());
    }
    Ok(bytes as usize)
}

// The first WoWSim consumer publishes the pack path for the whole process tree.
pub const UI_RUN: &str = "WC_WOWSIM_RUN";

pub struct UiRun {
    _lease: std::fs::File,
    dir: tempfile::TempDir,
}

impl UiRun {
    pub fn new() -> Result<Self> {
        use std::os::windows::fs::OpenOptionsExt;
        use windows_sys::Win32::Storage::FileSystem::FILE_FLAG_DELETE_ON_CLOSE;

        let dir = tempfile::Builder::new().prefix("wowsim-").tempdir()?;
        // Windows releases the lease even if a ticket timeout kills the runner.
        let lease = std::fs::File::options().write(true).create_new(true)
            .custom_flags(FILE_FLAG_DELETE_ON_CLOSE).open(dir.path().join("live"))?;
        Ok(Self { _lease: lease, dir })
    }

    pub fn path(&self) -> &Path {
        self.dir.path()
    }

    pub fn attach(cmd: &mut Command) -> Result<Option<Self>> {
        if std::env::var_os(UI_RUN).is_some() {
            return Ok(None);
        }
        let run = Self::new()?;
        cmd.env(UI_RUN, run.path());
        Ok(Some(run))
    }
}

impl Run {
    pub fn validate(&self) -> Result<()> {
        ensure!(
            self.mem_gb <= job::EACH && self.total_gb.is_none_or(|n| n <= job::TOTAL),
            "limits may only be tightened"
        );
        if let Some(dir) = &self.cwd {
            ensure!(dir.is_dir(), "working directory does not exist: {}", dir.display());
        }
        Ok(())
    }

    fn build_command(&self) -> Command {
        let mut command = Command::new(&self.program[0]);
        command.args(&self.program[1..]);
        if let Some(dir) = &self.cwd {
            command.current_dir(dir);
        }
        command
    }

    /// `wc-dev queue`: on one ticket, stopped past the hold limit.
    pub fn execute(self) -> Result<Stats> {
        self.validate()?;
        let mut command = self.build_command();
        let _run = UiRun::attach(&mut command)?;
        let held = on_ticket(&mut command)?;
        measure(&mut command, self.mem_gb, self.total_gb, held.as_ref().map(|_| wc_tickets::hold_limit()))
    }
}

/// The player's companion's Cargo profile (root Cargo.toml): its own folder, `target/companion`,
/// which only `wc-dev companion` builds, for this PC's speech backend. Every other build (any
/// subcommand, alias or profile) lands elsewhere, so none can replace or flip it.
pub const COMPANION_PROFILE: &str = "companion";

/// Inherit the wc-dev job and keep Cargo free to replace the debug build.
pub fn mcp_dev() -> Result<bool> {
    let root = std::env::current_dir()?.join("target");
    let debug = root.join("debug");
    let source = debug.join("wow-companion.exe");
    anyhow::ensure!(source.is_file(), "Build the dev server with `wc-dev cargo build`");
    let private = tempfile::Builder::new().prefix("mcp-dev-").tempdir_in(root)?;
    let exe = private.path().join("wow-companion.exe");
    std::fs::copy(&source, &exe)?;
    for entry in std::fs::read_dir(debug)? {
        let entry = entry?;
        if entry.path().extension().is_some_and(|ext| ext.eq_ignore_ascii_case("dll")) {
            std::fs::copy(entry.path(), private.path().join(entry.file_name()))?;
        }
    }
    let status = Command::new(exe).args(["mcp", "--dev"])
        .env(wow_companion_settings::SOURCE_EXE, source).status()?;
    private.close()?;
    Ok(status.success())
}

/// Run every selected test target and reserve the companion profile for `wc-dev companion`.
fn plan(args: &[String]) -> Result<Vec<String>> {
    let Some((sub, rest)) = args.split_first() else { return Ok(args.to_vec()) };
    let options = &rest[..rest.iter().position(|a| a == "--").unwrap_or(rest.len())];
    let profile = options
        .iter()
        .enumerate()
        .find_map(|(i, a)| match a.strip_prefix("--profile=") {
            Some(value) => Some(value),
            None => (a == "--profile").then(|| options.get(i + 1).map(String::as_str)).flatten(),
        });
    ensure!(
        profile != Some(COMPANION_PROFILE),
        "the {COMPANION_PROFILE} profile is the player's companion: `wc-dev companion` builds it, for this PC's speech backend"
    );
    let mut all = vec![sub.clone()];
    if sub == "test" && !options.iter().any(|a| a == "--no-fail-fast") {
        all.push("--no-fail-fast".to_owned());
    }
    all.extend(rest.iter().cloned());
    Ok(all)
}

/// `wc-dev companion [cargo build options]`: the player's companion, `target/companion/wow-companion.exe`,
/// built for this PC's speech backend (settings' `engine`, `wow_companion_settings::Engine`): its
/// feature, and for CUDA the GPU's compute capability. Features and profiles are never chosen
/// here: the backend's one owner is `engine`.
pub fn companion(args: &[String]) -> Result<Command> {
    let engine = engine()?;
    let (args, env) = companion_plan(args, engine)?;
    let mut cmd = Command::new("cargo");
    cmd.args(args).envs(env);
    with_build_env(&mut cmd, |k| std::env::var_os(k))?;
    Ok(cmd)
}

fn companion_plan(args: &[String], engine: Engine) -> Result<(Vec<String>, Vec<(String, String)>)> {
    let chosen = ["--features", "-F", "--no-default-features", "--all-features", "--profile", "--release", "-r", "--manifest-path"];
    if let Some(a) = args.iter().find(|a| chosen.iter().any(|c| *a == c || a.starts_with(&format!("{c}=")))) {
        anyhow::bail!("`wc-dev companion` builds the root workspace's companion in the {COMPANION_PROFILE} profile for settings' engine; {a} is not chosen per build");
    }
    let mut all: Vec<String> = ["build", "--profile", COMPANION_PROFILE, "--bin", "wow-companion"].map(String::from).into();
    all.extend(engine.feature().map(|f| ["--features".to_owned(), f.to_owned()]).into_iter().flatten());
    all.extend(args.iter().cloned());
    let env = match engine {
        Engine::Cuda { architectures } => vec![("CMAKE_CUDA_ARCHITECTURES".to_owned(), architectures)],
        _ => Vec::new(),
    };
    Ok((all, env))
}

/// This PC's speech backend, which the player's companion is built for; a refusal when the
/// settings name none, so the build never silently drops the player's GPU.
fn engine() -> Result<Engine> {
    let path = Settings::path().context("LOCALAPPDATA is not set")?;
    Settings::read()?.engine().map_err(anyhow::Error::msg)?.with_context(|| {
        format!(
            "{}: engine is unset, so the player's companion has no speech backend to build for: the setup window records it, or set engine = \"cpu\", \"vulkan\" or \"cuda:<compute capability>\"",
            path.display()
        )
    })
}

/// `wc-dev cargo`.
pub fn cargo(args: &[String]) -> Result<Command> {
    let mut cmd = Command::new("cargo");
    cmd.args(plan(args)?);
    with_build_env(&mut cmd, |k| std::env::var_os(k))?;
    Ok(cmd)
}

/// A Cargo run of verify, in its recorded environment.
pub fn cargo_with_env(args: &[String], env: &BTreeMap<String, String>) -> Result<Command> {
    let mut cmd = Command::new("cargo");
    cmd.args(plan(args)?).env_clear().envs(env);
    with_build_env(&mut cmd, |k| env.get(k).map(OsString::from))?;
    Ok(cmd)
}

#[derive(serde::Deserialize)]
struct ArtifactMessage {
    reason: String,
    #[serde(default)]
    manifest_path: Option<PathBuf>,
    #[serde(default)]
    target: Option<ArtifactTarget>,
    #[serde(default)]
    profile: Option<ArtifactProfile>,
    #[serde(default)]
    executable: Option<PathBuf>,
}

#[derive(serde::Deserialize)]
struct ArtifactTarget {
    #[serde(default)]
    doctest: bool,
}

#[derive(serde::Deserialize)]
struct ArtifactProfile {
    #[serde(default)]
    test: bool,
}

/// Split `cargo test [OPTIONS] [TESTNAME] [-- ARGS...]` into `(cargo_options, test_args, wants_doc)`.
/// Returns `None` when Cargo should run directly (not `test`, or `--no-run`/`--doc`/`--help`/`--list`/`--message-format`).
fn split_cargo_test_args(planned: &[String]) -> Option<(Vec<String>, Vec<String>, bool)> {
    if planned.first().map(String::as_str) != Some("test") {
        return None;
    }
    let rest = &planned[1..];
    let (before, after) = match rest.iter().position(|a| a == "--") {
        Some(i) => (&rest[..i], &rest[i + 1..]),
        None => (rest, &[][..]),
    };
    if before.iter().any(|a| {
        matches!(a.as_str(), "--no-run" | "--doc" | "--help" | "-h" | "--list" | "--message-format")
            || a.starts_with("--message-format=")
    }) {
        return None;
    }
    let mut cargo_args = Vec::new();
    let mut test_args = Vec::new();
    let mut i = 0;
    while i < before.len() {
        let a = &before[i];
        let takes_value = matches!(
            a.as_str(),
            "-p" | "--package"
                | "--exclude"
                | "--manifest-path"
                | "--bin"
                | "--example"
                | "--test"
                | "--bench"
                | "-F"
                | "--features"
                | "--target"
                | "--target-dir"
                | "--profile"
                | "-j"
                | "--jobs"
                | "--color"
                | "--config"
                | "-Z"
                | "--timings"
                | "--lockfile-path"
                | "--crate-type"
                | "--artifact-dir"
                | "--out-dir"
        );
        if takes_value {
            cargo_args.push(a.clone());
            if let Some(val) = before.get(i + 1) {
                cargo_args.push(val.clone());
                i += 2;
            } else {
                i += 1;
            }
        } else if a.starts_with('-') {
            cargo_args.push(a.clone());
            i += 1;
        } else {
            test_args.push(a.clone());
            i += 1;
        }
    }
    test_args.extend(after.iter().cloned());
    let wants_doc = !cargo_args.iter().any(|a| {
        matches!(
            a.as_str(),
            "--lib" | "--bin" | "--bins" | "--test" | "--tests" | "--example" | "--examples" | "--bench" | "--benches" | "--all-targets"
        ) || a.starts_with("--bin=")
            || a.starts_with("--test=")
            || a.starts_with("--example=")
            || a.starts_with("--bench=")
    });
    Some((cargo_args, test_args, wants_doc))
}

fn attach_output(cmd: &mut Command, output: Option<&std::fs::File>) -> Result<()> {
    if let Some(file) = output {
        cmd.stdout(file.try_clone()?).stderr(file.try_clone()?);
    }
    Ok(())
}

/// Run a `wc-dev cargo` or `wc-dev verify` Cargo invocation.
///
/// For `cargo test` (excluding `--no-run`/`--doc`), Cargo compiles the test binaries with
/// `--no-run` and exits before `wc-dev` executes each test binary directly under `wc-tickets`:
/// on Windows, `cargo.exe` wraps every child it runs in a `KILL_ON_JOB_CLOSE` job that forbids
/// breakaway, which would otherwise block `CREATE_BREAKAWAY_FROM_JOB` inside tests (such as
/// `wc-orch up` or detached service tests) even though `wc-dev`'s own job allows breakaway.
pub fn run_cargo(args: &[String], env: Option<&BTreeMap<String, String>>, output: Option<&std::fs::File>) -> Result<Stats> {
    let planned = plan(args)?;
    let ui_run = if env.is_none() && std::env::var_os(UI_RUN).is_none() { Some(UiRun::new()?) } else { None };
    let build_cmd = |cargo_argv: &[String]| -> Result<Command> {
        let mut cmd = match env {
            Some(recorded) => cargo_with_env(cargo_argv, recorded)?,
            None => cargo(cargo_argv)?,
        };
        if let Some(r) = ui_run.as_ref() {
            cmd.env(UI_RUN, r.path());
        }
        Ok(cmd)
    };
    let Some((cargo_args, test_args, wants_doc)) = split_cargo_test_args(&planned) else {
        let mut cmd = build_cmd(args)?;
        attach_output(&mut cmd, output)?;
        return run(&mut cmd);
    };

    let start = Instant::now();
    let mut compile_args = vec![
        "test".to_owned(),
        "--no-run".to_owned(),
        "--message-format=json-render-diagnostics".to_owned(),
    ];
    compile_args.extend(cargo_args.iter().cloned());
    let mut compile_cmd = build_cmd(&compile_args)?;
    let artifacts_file = tempfile::NamedTempFile::new().context("creating Cargo artifact list")?;
    compile_cmd.stdout(artifacts_file.reopen()?);
    if let Some(file) = output {
        compile_cmd.stderr(file.try_clone()?);
    }
    let compile_stats = run(&mut compile_cmd)?;
    if compile_stats.exit_code != Some(0) {
        return Ok(compile_stats);
    }

    let raw = std::fs::read_to_string(artifacts_file.path()).context("reading Cargo artifact list")?;
    let mut tests: Vec<(PathBuf, Option<PathBuf>)> = Vec::new();
    let mut has_doctest = false;
    for line in raw.lines() {
        let Ok(msg) = serde_json::from_str::<ArtifactMessage>(line) else { continue };
        if msg.reason != "compiler-artifact" || !msg.profile.is_some_and(|p| p.test) {
            continue;
        }
        if msg.target.is_some_and(|t| t.doctest) {
            has_doctest = true;
        }
        if let Some(exe) = msg.executable {
            tests.push((exe, msg.manifest_path));
        }
    }

    let tickets = tickets_exe()?;
    let mut cpu_ms = compile_stats.cpu_ms;
    let mut peak_mb = compile_stats.peak_mb;
    let mut processes = compile_stats.processes;
    let mut exit_code = compile_stats.exit_code;
    let mut fold = |step: Stats| {
        cpu_ms += step.cpu_ms;
        peak_mb = peak_mb.max(step.peak_mb);
        processes += step.processes;
        exit_code = match (exit_code, step.exit_code) {
            (None, _) | (_, None) => None,
            (Some(0), other) => other,
            (Some(c), _) => Some(c),
        };
    };

    let base_path = env
        .and_then(|e| e.get("PATH").map(OsString::from))
        .or_else(|| std::env::var_os("PATH"));
    for (exe, manifest) in tests {
        let mut test_cmd = Command::new(&tickets);
        test_cmd.arg("tests").arg(&exe).args(&test_args);
        if let Some(recorded) = env {
            test_cmd.env_clear().envs(recorded);
            for key in [wc_tickets::PRIORITY_ENV, wc_tickets::PIPE_ENV, wc_tickets::INHERITED_ENV] {
                if let Some(v) = std::env::var_os(key) {
                    test_cmd.env(key, v);
                }
            }
        }
        if let Some(r) = ui_run.as_ref() {
            test_cmd.env(UI_RUN, r.path());
        }
        if let Some(dir) = manifest.as_deref().and_then(Path::parent) {
            test_cmd.current_dir(dir).env("CARGO_MANIFEST_DIR", dir);
        }
        let mut paths = Vec::new();
        if let Some(deps) = exe.parent() {
            paths.push(deps.to_path_buf());
            if let Some(profile_dir) = deps.parent() {
                paths.push(profile_dir.to_path_buf());
            }
        }
        if let Some(existing) = base_path.as_ref() {
            paths.extend(std::env::split_paths(existing));
        }
        if let Ok(joined) = std::env::join_paths(paths) {
            test_cmd.env("PATH", joined);
        }
        attach_output(&mut test_cmd, output)?;
        fold(run(&mut test_cmd)?);
    }

    if wants_doc && has_doctest {
        let mut doc_args = vec!["test".to_owned(), "--doc".to_owned()];
        doc_args.extend(cargo_args);
        if !test_args.is_empty() {
            doc_args.push("--".to_owned());
            doc_args.extend(test_args);
        }
        let mut doc_cmd = build_cmd(&doc_args)?;
        attach_output(&mut doc_cmd, output)?;
        fold(run(&mut doc_cmd)?);
    }

    Ok(Stats {
        exit_code,
        processes,
        peak_mb,
        cpu_ms,
        wall_ms: start.elapsed().as_secs_f64() * 1000.,
    })
}

fn default_cache_candidates() -> Vec<PathBuf> {
    let mut candidates = Vec::new();
    if let Ok(cwd) = std::env::current_dir() {
        if let Some(common) = cwd.ancestors().find(|dir| dir.join(".git").exists()).and_then(crate::source::checkout_of) {
            candidates.push(common);
        }
        candidates.push(cwd);
    }
    if let Ok(exe) = std::env::current_exe() {
        candidates.push(exe);
    }
    candidates
}

#[cfg(test)]
std::thread_local! {
    static CACHE_RESOLUTIONS: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

#[cfg(test)]
pub(crate) fn count_cache_resolutions<T>(f: impl FnOnce() -> T) -> (T, usize) {
    CACHE_RESOLUTIONS.with(|c| c.set(0));
    let out = f();
    let count = CACHE_RESOLUTIONS.with(std::cell::Cell::get);
    (out, count)
}

/// Every compile and test binary Cargo starts runs through `wc-tickets` (installed beside this
/// exe), so the machine's CPU budget bounds them all. Compiles reach sccache behind it: one
/// shared server per cache folder and set of checkout roots, which it strips from its keys, so
/// each worktree reuses what any other compiled. An explicit `RUSTC_WRAPPER` runs behind the
/// tickets instead of sccache; an empty one turns the cache off. The choice is made once, by the
/// outermost build, and always named (empty for none): a build inside it finds it already made
/// and keeps it, since the `RUSTC_WRAPPER` it inherits is then the outer build's own tickets.
fn apply_build_env(
    cmd: &mut Command,
    tickets: &Path,
    env: impl Fn(&str) -> Option<OsString>,
    candidates: impl FnOnce() -> Vec<PathBuf>,
    roots: impl FnOnce() -> Vec<PathBuf>,
) {
    #[cfg(test)]
    CACHE_RESOLUTIONS.with(|c| c.set(c.get() + 1));
    cmd.env("RUSTC_WRAPPER", tickets).env(RUNNER_ENV, format!("{} tests", tickets.display()));
    // Cargo schedules with its own private jobserver; only its wrapped compilers draw tickets. A
    // cargo holding tokens from the pool its compilers wait on could deadlock.
    for key in ["CARGO_MAKEFLAGS", "MAKEFLAGS", "MFLAGS"] {
        cmd.env_remove(key);
    }
    // Scheduling only: taken from this process, never from a recorded environment.
    for key in [wc_tickets::PRIORITY_ENV, wc_tickets::PIPE_ENV, wc_tickets::INHERITED_ENV] {
        if let Some(v) = std::env::var_os(key) {
            cmd.env(key, v);
        }
    }
    if let Some(chosen) = env(wc_tickets::NEXT_WRAPPER_ENV) {
        cmd.env(wc_tickets::NEXT_WRAPPER_ENV, chosen);
        return;
    }
    cmd.env(wc_tickets::NEXT_WRAPPER_ENV, "");
    let sccache = match env("RUSTC_WRAPPER") {
        Some(w) if w.is_empty() => return,
        Some(w) => {
            cmd.env(wc_tickets::NEXT_WRAPPER_ENV, w);
            return;
        }
        None => match which::which_in("sccache", env("PATH"), ".") {
            Ok(s) => s,
            Err(_) => return,
        },
    };
    let dir = match env("SCCACHE_DIR").filter(|v| !v.is_empty()).map(PathBuf::from) {
        Some(dir) => dir,
        None => {
            let system_drive = env("SYSTEMDRIVE").and_then(|v| v.into_string().ok()).unwrap_or_else(|| "C:".into());
            let Some(dir) = non_system_cache_dir(&candidates(), &system_drive) else { return };
            dir
        }
    };
    let basedirs = roots().iter().map(|r| r.display().to_string()).collect::<Vec<_>>().join(";");
    let port = match env("SCCACHE_SERVER_PORT") {
        Some(p) => p,
        None => cache_port(&dir, &basedirs).to_string().into(),
    };
    cmd.env(wc_tickets::NEXT_WRAPPER_ENV, sccache)
        .env("SCCACHE_DIR", dir)
        .env("SCCACHE_BASEDIRS", basedirs)
        .env("SCCACHE_SERVER_PORT", port)
        // Cargo's own incremental builds stay on: crates.io dependencies (never incremental) come
        // from the cache, and the checkout's own crates rebuild incrementally. Measured on wc-nav
        // (2026-12-18): an edit-and-rebuild took 2.1 s this way against 5.7 s with incremental
        // off, while a fresh checkout's first build took 10.4 s against 9.1 s.
        .env("SCCACHE_ALLOW_INCREMENTAL", "1");
}

/// Cargo's target runner for this machine's binaries: test binaries run under `wc-tickets tests`.
const RUNNER_ENV: &str = "CARGO_TARGET_X86_64_PC_WINDOWS_MSVC_RUNNER";

/// High, unallocated port band for `sccache` servers (away from Windows/IANA services like 4800
/// and 4801, and below the Windows dynamic ephemeral range 49152..65535).
const CACHE_PORT_BASE: u16 = 34300;
const CACHE_PORT_SPAN: u16 = 600;

/// One server per cache folder and set of roots: a port derived from both, so builds with the
/// same roots share a server and a new set of worktrees gets its own (the old one idles out).
fn cache_port(dir: &Path, basedirs: &str) -> u16 {
    let h = blake3::hash(format!("{}\0{basedirs}", dir.display()).as_bytes());
    CACHE_PORT_BASE + u16::from_le_bytes([h.as_bytes()[0], h.as_bytes()[1]]) % CACHE_PORT_SPAN
}

/// The `wc-tickets` installed beside this wc-dev.
fn tickets_exe() -> Result<PathBuf> {
    let path = std::env::current_exe()?.with_file_name("wc-tickets.exe");
    // Unit tests only build commands, never run them, so they need no installed wrapper.
    ensure!(cfg!(test) || path.is_file(), "{} is missing: rebuild with ./crates/wc-dev/bootstrap.ps1", path.display());
    Ok(path)
}

/// Every checkout of this repository (`git worktree list`), as sccache's base directories.
fn worktree_roots() -> Vec<PathBuf> {
    let Ok(out) = Command::new("git").args(["worktree", "list", "--porcelain"]).output() else { return Vec::new() };
    String::from_utf8_lossy(&out.stdout)
        .lines()
        .filter_map(|l| l.strip_prefix("worktree "))
        .map(|p| PathBuf::from(p.replace('/', "\\")))
        .collect()
}

fn with_build_env(cmd: &mut Command, env: impl Fn(&str) -> Option<OsString>) -> Result<()> {
    apply_build_env(cmd, &tickets_exe()?, env, default_cache_candidates, worktree_roots);
    Ok(())
}

fn tcp_open(port: u16) -> bool {
    std::net::TcpStream::connect_timeout(&(Ipv4Addr::LOCALHOST, port).into(), Duration::from_millis(200)).is_ok()
}

/// True only when an actual `sccache` server answers `--show-stats` on `port` within 2s. A foreign
/// service listening on the port either rejects the handshake or hangs; both return false.
fn cache_server_healthy(sccache: &Path, port: u16) -> bool {
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    let Ok(mut child) = Command::new(sccache)
        .arg("--show-stats")
        .env("SCCACHE_SERVER_PORT", port.to_string())
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .creation_flags(CREATE_NO_WINDOW)
        .spawn()
    else {
        return false;
    };
    let deadline = Instant::now() + Duration::from_secs(2);
    loop {
        match child.try_wait() {
            Ok(Some(status)) => return status.success(),
            Ok(None) if Instant::now() < deadline => std::thread::sleep(Duration::from_millis(20)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                return false;
            }
        }
    }
}

/// Start the shared sccache server a command is set up for, outside every job, before the
/// command runs; otherwise its first compile would start one inside the job, dying with it.
/// Never trusts a bare TCP connect: if a foreign process holds the hashed port, steps to a free
/// port in the band, or disables the cache wrapper rather than letting compiles fail on a collision.
fn ensure_cache_server(cmd: &mut Command) {
    let get = |k: &str| cmd.get_envs().find(|(key, _)| key.eq_ignore_ascii_case(k)).and_then(|(_, v)| v.map(OsString::from));
    let (Some(sccache), Some(port)) = (get(wc_tickets::NEXT_WRAPPER_ENV).filter(|v| !v.is_empty()), get("SCCACHE_SERVER_PORT")) else {
        return;
    };
    let Some(start_port) = port.to_str().and_then(|p| p.parse::<u16>().ok()) else { return };
    let in_band = (CACHE_PORT_BASE..CACHE_PORT_BASE + CACHE_PORT_SPAN).contains(&start_port);
    let steps = if in_band { 16 } else { 1 };
    let sccache_path = Path::new(&sccache);

    for offset in 0..steps {
        let port = if in_band {
            CACHE_PORT_BASE + (start_port - CACHE_PORT_BASE + offset) % CACHE_PORT_SPAN
        } else {
            start_port
        };
        if tcp_open(port) {
            if cache_server_healthy(sccache_path, port) {
                cmd.env("SCCACHE_SERVER_PORT", port.to_string());
                return;
            }
            continue;
        }
        let port_val = OsString::from(port.to_string());
        let mut envs: Vec<(String, OsString)> = ["SCCACHE_DIR", "SCCACHE_BASEDIRS", "SCCACHE_ALLOW_INCREMENTAL"]
            .iter()
            .filter_map(|k| Some((k.to_string(), get(k)?)))
            .collect();
        envs.push(("SCCACHE_SERVER_PORT".into(), port_val));
        // A shared sccache daemon outlives the job that started it: NEVER let it inherit an
        // ephemeral per-job TEMP/TMP that will be deleted when that job exits.
        if let Some(tmp) = daemon_temp_dir(&default_cache_candidates()) {
            let _ = std::fs::create_dir_all(&tmp);
            envs.push(("TEMP".into(), tmp.as_os_str().to_os_string()));
            envs.push(("TMP".into(), tmp.into_os_string()));
        }
        let env_refs: Vec<(&str, &std::ffi::OsStr)> = envs.iter().map(|(k, v)| (k.as_str(), v.as_os_str())).collect();
        // sccache is restarted on demand by the next build, so staying in a non-breakaway caller job is fine.
        if wc_tickets::start_detached_or_in_job(sccache_path, &["--start-server"], &env_refs).is_err() {
            continue;
        }
        let deadline = Instant::now() + Duration::from_secs(15);
        while !tcp_open(port) && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(50));
        }
        if tcp_open(port) && cache_server_healthy(sccache_path, port) {
            cmd.env("SCCACHE_SERVER_PORT", port.to_string());
            return;
        }
    }
    // No healthy cache server could be reached: drop the cache wrapper so Cargo compiles directly
    // on CPU tickets instead of failing on a dead or colliding port.
    cmd.env(wc_tickets::NEXT_WRAPPER_ENV, "");
}

/// Put `cmd` on one CPU ticket, held until the returned guard drops, which its descendants share
/// as their jobserver (a `wc-dev queue` job, a verify check, a coverage suite). Under an ancestor
/// that holds tickets, the command already shares that allotment and takes nothing more.
fn on_ticket(cmd: &mut Command) -> Result<Option<(wc_tickets::Lease, wc_tickets::Exported)>> {
    if std::env::var_os(wc_tickets::INHERITED_ENV).is_some_and(|v| !v.is_empty()) {
        return Ok(None);
    }
    let tickets = tickets_exe()?;
    let want = wc_tickets::Want { min: 1, max: 1, priority: wc_tickets::priority() };
    let lease = wc_tickets::acquire_or_start(&wc_tickets::pipe_name(), want, || {
        let mut envs = Vec::new();
        if let Some(tmp) = daemon_temp_dir(&default_cache_candidates()) {
            let _ = std::fs::create_dir_all(&tmp);
            envs.push(("TEMP", tmp.clone()));
            envs.push(("TMP", tmp));
        }
        let refs: Vec<(&str, &std::ffi::OsStr)> = envs.iter().map(|(k, v)| (*k, v.as_os_str())).collect();
        // The ticket broker is restarted on demand by the next build, so staying in a non-breakaway caller job is fine.
        wc_tickets::start_detached_or_in_job(&tickets, &["serve"], &refs).map(|_| ())
    })?;
    let exported = lease.export()?;
    cmd.env(wc_tickets::INHERITED_ENV, &exported.name).env_remove("CARGO_MAKEFLAGS");
    Ok(Some((lease, exported)))
}

fn drive_prefix(path: &Path) -> Option<String> {
    let abs = std::path::absolute(path).ok()?;
    match abs.components().next()? {
        Component::Prefix(p) => match p.kind() {
            Prefix::Disk(letter) | Prefix::VerbatimDisk(letter) => {
                Some(format!("{}:", (letter as char).to_ascii_uppercase()))
            }
            _ => None,
        },
        _ => None,
    }
}

fn non_system_dir(candidates: &[PathBuf], system_drive: &str, leaf: &str) -> Option<PathBuf> {
    for path in candidates {
        if let Some(drive) = drive_prefix(path) {
            if !drive.eq_ignore_ascii_case(system_drive.trim()) {
                return Some(PathBuf::from(format!("{drive}\\{leaf}")));
            }
        }
    }
    None
}

fn non_system_cache_dir(candidates: &[PathBuf], system_drive: &str) -> Option<PathBuf> {
    non_system_dir(candidates, system_drive, "wc-sccache")
}

/// Shared cache directory off the system drive (e.g. `S:\wc-verify-cache`), reused across all
/// worktrees of this checkout. Returns `None` when every candidate lives on the system drive.
pub fn shared_cache_dir(folder: &str) -> Option<PathBuf> {
    let system_drive = std::env::var("SYSTEMDRIVE").unwrap_or_else(|_| "C:".into());
    non_system_dir(&default_cache_candidates(), &system_drive, folder)
}

/// Permanent, never-deleted temp root for shared daemons (`sccache`, `wc-tickets`) that outlive
/// the job that spawned them.
fn daemon_temp_dir(candidates: &[PathBuf]) -> Option<PathBuf> {
    let system_drive = std::env::var("SYSTEMDRIVE").unwrap_or_else(|_| "C:".into());
    non_system_dir(candidates, &system_drive, "wc-tmp")
}

/// Choose a non-system root for a job's `TEMP`/`TMP` when the current `TEMP` is unset or on the
/// system drive. If `TEMP` is already off the system drive (for example inherited from an outer
/// `wc-dev` or `wc-orch` job), keep it.
fn off_system_temp_root(current_temp: Option<&Path>, candidates: &[PathBuf], system_drive: &str) -> Option<PathBuf> {
    if let Some(cur) = current_temp
        && let Some(drive) = drive_prefix(cur)
        && !drive.eq_ignore_ascii_case(system_drive.trim())
    {
        return None;
    }
    non_system_dir(candidates, system_drive, "wc-tmp")
}

/// Point `cmd`'s `TEMP`/`TMP` at the permanent off-system temp root (`S:\wc-tmp`) when `TEMP` is
/// unset or on the system drive. Never uses an ephemeral deleted-on-drop directory: any detached
/// daemon (`sccache`, `wc-tickets`) spawned inside the build inherits `TEMP` and outlives the job.
fn assign_job_temp(cmd: &mut Command) {
    if cmd.get_envs().any(|(k, v)| k.eq_ignore_ascii_case("TEMP") && v.is_some()) {
        return;
    }
    let system_drive = std::env::var("SYSTEMDRIVE").unwrap_or_else(|_| "C:".into());
    let current = std::env::var_os("TEMP").filter(|v| !v.is_empty()).map(PathBuf::from);
    let Some(root) = off_system_temp_root(current.as_deref(), &default_cache_candidates(), &system_drive) else {
        return;
    };
    if std::fs::create_dir_all(&root).is_ok() {
        cmd.env("TEMP", &root).env("TMP", &root);
    }
}

/// Run `cmd` contained, as long as it takes: it holds no ticket, so no time limit is its own
/// (whatever it runs on tickets is stopped by its own holder past the hold limit).
pub fn run(cmd: &mut Command) -> Result<Stats> {
    measure(cmd, job::EACH, Some(job::TOTAL), None)
}

/// Run `cmd` contained on one ticket (`on_ticket`), stopped once it has held it past
/// `wc_tickets::hold_limit`.
pub fn run_on_ticket(cmd: &mut Command) -> Result<Stats> {
    let held = on_ticket(cmd)?;
    measure(cmd, job::EACH, Some(job::TOTAL), held.as_ref().map(|_| wc_tickets::hold_limit()))
}

/// `exit_code` is none when `limit` ran out and the whole tree was stopped.
fn measure(cmd: &mut Command, each: usize, total: Option<usize>, limit: Option<Duration>) -> Result<Stats> {
    const SUSPENDED: u32 = 4;
    ensure_cache_server(cmd);
    assign_job_temp(cmd);
    let start = Instant::now();
    let owned = job::create(each, total)?;
    let job = owned.as_raw_handle();
    let mut child = cmd
        .creation_flags(SUSPENDED | job::BELOW_NORMAL)
        .spawn()
        .with_context(|| format!("start {:?}", cmd.get_program()))?;
    let process = child.as_raw_handle();
    // SAFETY: the child and job own their handles through the final query.
    // On assignment failure only the suspended child needs explicit cleanup.
    unsafe {
        if let Err(error) = job::assign(&owned, process) {
            child.kill()?;
            child.wait()?;
            return Err(error).context("assign suspended process to job");
        }
        let status = NtResumeProcess(process);
        ensure!(status >= 0, "resume process: NTSTATUS {status:#x}");
        const INFINITE: u32 = u32::MAX;
        let millis = limit.map_or(INFINITE, |l| l.as_millis().min(u128::from(INFINITE - 1)) as u32);
        let timed_out = match WaitForSingleObject(process, millis) {
            0 => false,
            258 => true,
            _ => return Err(std::io::Error::last_os_error().into()),
        };
        if timed_out {
            eprintln!("{}", wc_tickets::overtime(cmd.get_program()));
        }
        let mut counts = Accounting::default();
        let mut limits = job::Extended::default();
        loop {
            check(QueryInformationJobObject(
                job,
                1,
                (&raw mut counts).cast(),
                size_of::<Accounting>() as u32,
                null_mut(),
            ))?;
            if counts.active == 0 {
                break;
            }
            check(TerminateJobObject(job, 1))?;
            std::thread::sleep(Duration::from_millis(1));
        }
        let code = child.wait()?.code();
        check(QueryInformationJobObject(
            job,
            job::EXTENDED_LIMITS,
            (&raw mut limits).cast(),
            size_of::<job::Extended>() as u32,
            null_mut(),
        ))?;
        Ok(Stats {
            exit_code: if timed_out { None } else { code },
            wall_ms: start.elapsed().as_secs_f64() * 1000.,
            cpu_ms: (counts.user + counts.kernel) as f64 / 10_000.,
            peak_mb: limits.peak_process_memory as f64 / 1048576.,
            processes: counts.total,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::collections::HashMap;

    #[test]
    fn no_spelling_of_a_cargo_run_builds_the_player_s_companion() {
        let words = |s: &str| s.split_whitespace().map(String::from).collect::<Vec<_>>();
        // tests go on past failing targets
        assert_eq!(plan(&words("test --workspace -- --ignored")).unwrap(), words("test --no-fail-fast --workspace -- --ignored"));
        assert_eq!(plan(&words("test --no-fail-fast -p x")).unwrap(), words("test --no-fail-fast -p x"));
        // every spelling of a build is left as it is: none reaches target/companion
        for theirs in ["build", "b", "r --bin wow-companion", "t", "run -- install", "rustc --bin wow-companion",
            "build --profile dev", "build --profile=dev", "build --release", "build --features cuda", "check"] {
            assert_eq!(plan(&words(theirs)).unwrap(), words(theirs), "{theirs}");
        }
        // only `wc-dev companion` builds the player's profile, under any subcommand or alias
        for refused in ["build --profile companion", "b --profile=companion", "r --profile companion", "rustc --profile=companion --bin wow-companion", "t --profile companion"] {
            assert!(plan(&words(refused)).is_err(), "{refused}");
        }
        assert_eq!(plan(&words("run -- --profile companion")).unwrap(), words("run -- --profile companion"), "the program's own arguments");
    }

    #[test]
    fn the_player_s_build_is_for_this_pc_s_backend() {
        let words = |s: &str| s.split_whitespace().map(String::from).collect::<Vec<_>>();
        let cuda = Engine::Cuda { architectures: "89".into() };
        assert_eq!(companion_plan(&words("--locked"), cuda.clone()).unwrap(),
            (words("build --profile companion --bin wow-companion --features cuda --locked"), vec![("CMAKE_CUDA_ARCHITECTURES".into(), "89".into())]));
        assert_eq!(companion_plan(&[], Engine::Cpu).unwrap(), (words("build --profile companion --bin wow-companion"), vec![]));
        assert_eq!(companion_plan(&[], Engine::Vulkan).unwrap().0, words("build --profile companion --bin wow-companion --features vulkan"));
        for chosen in ["--features vulkan", "--no-default-features", "-F cuda", "--profile dev", "--release", "--manifest-path=x/Cargo.toml"] {
            assert!(companion_plan(&words(chosen), cuda.clone()).is_err(), "{chosen}");
        }
    }

    #[test]
    fn cache_dir_prefers_non_system_drive_and_refuses_system_drive() {
        assert_eq!(
            non_system_cache_dir(&[PathBuf::from(r"S:\wc-worktrees\infra-queue")], "C:"),
            Some(PathBuf::from(r"S:\wc-sccache"))
        );
        assert_eq!(
            non_system_cache_dir(
                &[
                    PathBuf::from(r"C:\Users\Sean\AppData\Local\worktree"),
                    PathBuf::from(r"S:\github\wow-companion")
                ],
                "C:"
            ),
            Some(PathBuf::from(r"S:\wc-sccache"))
        );
        assert_eq!(
            non_system_cache_dir(&[PathBuf::from(r"C:\repo")], "c:"),
            None
        );
    }

    #[test]
    fn every_compile_and_test_binary_runs_on_tickets_with_a_shared_cache_behind() {
        let dir = std::env::temp_dir().join(format!("wc-dev-cache-unit-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("sccache.cmd"), "@echo off\r\n").unwrap();
        let tickets = PathBuf::from(r"S:\bin\wc-tickets.exe");
        let roots = vec![PathBuf::from(r"S:\repo"), PathBuf::from(r"S:\wc-pool\slot-1")];
        let envs = |map: &[(&str, &str)], candidates: &[PathBuf]| {
            let map: HashMap<String, OsString> = map.iter().map(|(k, v)| (k.to_string(), OsString::from(v))).collect();
            let mut cmd = Command::new("cargo");
            let mut discovered = false;
            apply_build_env(&mut cmd, &tickets, |k| map.get(k).cloned(), || {
                discovered = true;
                candidates.to_vec()
            }, || roots.clone());
            let out = cmd
                .get_envs()
                .filter_map(|(k, v)| Some((k.to_string_lossy().into_owned(), v?.to_string_lossy().into_owned())))
                .collect::<HashMap<_, _>>();
            (out, discovered)
        };
        let mixed = [PathBuf::from(r"C:\worktree"), PathBuf::from(r"S:\repo")];
        let all_system = [PathBuf::from(r"C:\worktree"), PathBuf::from(r"C:\bin\wc-dev.exe")];
        let path = dir.to_str().unwrap();

        // Tickets always; the cache only where sccache is installed.
        let (bare, discovered) = envs(&[("PATH", "")], &mixed);
        assert_eq!(bare["RUSTC_WRAPPER"], r"S:\bin\wc-tickets.exe");
        assert_eq!(bare[RUNNER_ENV], r"S:\bin\wc-tickets.exe tests");
        assert!(bare[wc_tickets::NEXT_WRAPPER_ENV].is_empty() && !discovered);

        let defaults = [("PATH", path), ("SYSTEMDRIVE", "C:")];
        let (active, discovered) = envs(&defaults, &mixed);
        assert!(discovered);
        assert_eq!(active["RUSTC_WRAPPER"], r"S:\bin\wc-tickets.exe");
        assert!(active[wc_tickets::NEXT_WRAPPER_ENV].to_ascii_lowercase().ends_with("sccache.cmd"));
        assert_eq!(active["SCCACHE_DIR"], r"S:\wc-sccache");
        assert_eq!(active["SCCACHE_BASEDIRS"], r"S:\repo;S:\wc-pool\slot-1");
        assert_eq!(active["SCCACHE_ALLOW_INCREMENTAL"], "1");
        assert!(!active.contains_key("CARGO_INCREMENTAL"), "Cargo's own incremental builds stay on");
        // The same roots and folder always reach the same server.
        let (again, _) = envs(&defaults, &mixed);
        assert_eq!(active["SCCACHE_SERVER_PORT"], again["SCCACHE_SERVER_PORT"]);
        assert_eq!(active["SCCACHE_SERVER_PORT"], cache_port(Path::new(r"S:\wc-sccache"), r"S:\repo;S:\wc-pool\slot-1").to_string());
        assert_ne!(cache_port(Path::new(r"S:\wc-sccache"), r"S:\repo"), cache_port(Path::new(r"S:\wc-sccache"), r"S:\repo;S:\x"));

        // No cache folder off the system drive: tickets only.
        let (skipped, _) = envs(&defaults, &all_system);
        assert!(skipped[wc_tickets::NEXT_WRAPPER_ENV].is_empty() && !skipped.contains_key("SCCACHE_DIR"));

        // An empty RUSTC_WRAPPER turns the cache off; a named one runs behind the tickets.
        let (off, discovered) = envs(&[("PATH", path), ("RUSTC_WRAPPER", "")], &mixed);
        assert!(off[wc_tickets::NEXT_WRAPPER_ENV].is_empty() && !discovered);
        let (named, _) = envs(&[("PATH", path), ("RUSTC_WRAPPER", r"C:\tools\other.exe")], &mixed);
        assert_eq!(named[wc_tickets::NEXT_WRAPPER_ENV], r"C:\tools\other.exe");
        assert!(!named.contains_key("SCCACHE_DIR"));

        // A build inside one of ours inherits the outer tickets as its RUSTC_WRAPPER, wherever
        // that copy lives; it keeps the outer choice instead of chaining tickets behind tickets.
        for chosen in ["", r"C:\cache\sccache.exe"] {
            let outer = [("PATH", path), ("RUSTC_WRAPPER", r"S:\elsewhere\wc-tickets.exe"), (wc_tickets::NEXT_WRAPPER_ENV, chosen)];
            let (inner, discovered) = envs(&outer, &mixed);
            assert_eq!(inner["RUSTC_WRAPPER"], r"S:\bin\wc-tickets.exe");
            assert_eq!(inner[wc_tickets::NEXT_WRAPPER_ENV], chosen);
            assert!(!discovered);
        }

        let (custom, discovered) = envs(
            &[("PATH", path), ("SCCACHE_DIR", r"C:\explicit-cache"), ("SCCACHE_SERVER_PORT", "4227")],
            &all_system,
        );
        assert!(!discovered);
        assert_eq!((custom["SCCACHE_DIR"].as_str(), custom["SCCACHE_SERVER_PORT"].as_str()), (r"C:\explicit-cache", "4227"));
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn ensure_cache_server_rejects_foreign_listener_instead_of_reusing_it() {
        let listener = std::net::TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        let port = listener.local_addr().unwrap().port();
        let _accept = std::thread::spawn(move || {
            for stream in listener.incoming().flatten() {
                drop(stream);
            }
        });
        let dir = std::env::temp_dir().join(format!("wc-dev-foreign-port-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        // Fake sccache that always fails --show-stats (simulating a foreign protocol on the port).
        let fake = dir.join("fake-sccache.cmd");
        fs::write(&fake, "@exit /b 1\r\n").unwrap();

        let mut cmd = Command::new("cargo");
        cmd.env(wc_tickets::NEXT_WRAPPER_ENV, &fake).env("SCCACHE_SERVER_PORT", port.to_string());
        ensure_cache_server(&mut cmd);
        let wrapper = cmd
            .get_envs()
            .find(|(k, _)| k.eq_ignore_ascii_case(wc_tickets::NEXT_WRAPPER_ENV))
            .and_then(|(_, v)| v.map(|s| s.to_string_lossy().into_owned()));
        assert_eq!(wrapper.as_deref(), Some(""), "must drop cache wrapper when the port belongs to another service");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn job_temp_moves_off_system_drive_and_keeps_existing_non_system_temp() {
        let candidates = [PathBuf::from(r"C:\worktree"), PathBuf::from(r"S:\github\wow-companion")];
        assert_eq!(
            off_system_temp_root(Some(Path::new(r"C:\Users\Sean\AppData\Local\Temp")), &candidates, "C:"),
            Some(PathBuf::from(r"S:\wc-tmp"))
        );
        assert_eq!(off_system_temp_root(None, &candidates, "C:"), Some(PathBuf::from(r"S:\wc-tmp")));
        assert_eq!(
            off_system_temp_root(Some(Path::new(r"S:\wc-tmp\outer")), &candidates, "C:"),
            None,
            "already off the system drive: inherit it"
        );
        assert_eq!(
            off_system_temp_root(Some(Path::new(r"C:\Temp")), &[PathBuf::from(r"C:\repo")], "C:"),
            None,
            "no non-system drive available"
        );
        assert_eq!(
            daemon_temp_dir(&candidates),
            Some(PathBuf::from(r"S:\wc-tmp")),
            "shared daemons always get the permanent root, never a per-job subdir"
        );
    }

    #[test]
    fn split_cargo_test_args_separates_cargo_options_from_test_filters() {
        let s = |xs: &[&str]| xs.iter().map(|x| (*x).to_owned()).collect::<Vec<_>>();
        assert_eq!(split_cargo_test_args(&s(&["build", "--release"])), None);
        assert_eq!(split_cargo_test_args(&s(&["test", "--no-run"])), None);
        assert_eq!(split_cargo_test_args(&s(&["test", "--doc"])), None);
        assert_eq!(
            split_cargo_test_args(&s(&["test", "--manifest-path", "crates/wc-orch/Cargo.toml", "--release", "--locked", "--test", "stack", "up_fails", "--", "--nocapture"])),
            Some((
                s(&["--manifest-path", "crates/wc-orch/Cargo.toml", "--release", "--locked", "--test", "stack"]),
                s(&["up_fails", "--nocapture"]),
                false,
            ))
        );
        assert_eq!(
            split_cargo_test_args(&s(&["test", "--workspace", "--locked", "--quiet"])),
            Some((s(&["--workspace", "--locked", "--quiet"]), Vec::new(), true))
        );
    }
}
