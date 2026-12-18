//! Start suspended, assign the whole tree before user code runs, then measure that job alone.
//! Every launched process tree inherits CARGO_MAKEFLAGS pointing to the shared Global\ jobserver semaphore.
use crate::{
    job::{self, check},
    queue,
};
use anyhow::{Context, Result, ensure};
use wow_companion_settings::{Engine, Settings};
use std::{
    collections::BTreeMap,
    ffi::{OsString, c_void},
    mem::size_of,
    net::{Ipv4Addr, TcpListener},
    os::windows::{
        io::{AsRawHandle, RawHandle},
        process::CommandExt,
    },
    path::{Component, Path, PathBuf, Prefix},
    process::Command,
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

pub const DEFAULT_TIMEOUT: u32 = 900;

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
    #[arg(
        long,
        default_value_t = DEFAULT_TIMEOUT,
        value_parser = clap::value_parser!(u32).range(1..),
        value_name = "SECONDS"
    )]
    timeout: u32,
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

    #[cfg(test)]
    pub(crate) fn timeout(&self) -> u32 {
        self.timeout
    }

    fn build_command(&self) -> Command {
        let mut command = Command::new(&self.program[0]);
        command.args(&self.program[1..]);
        if let Some(dir) = &self.cwd {
            command.current_dir(dir);
        }
        command
    }

    pub fn execute(self) -> Result<Stats> {
        self.validate()?;
        let mut command = self.build_command();
        measure(&mut command, self.mem_gb, self.total_gb, self.timeout)
    }

    pub fn execute_queued(self) -> Result<Stats> {
        self.validate()?;
        let mut command = self.build_command();
        let slot = queue::enter_queue()?;
        command.env(queue::QUEUE_HELD_ENV, slot.namespace());
        measure(&mut command, self.mem_gb, self.total_gb, self.timeout)
    }
}

fn cmd_env(cmd: &Command, key: &str) -> Option<OsString> {
    if let Some((_, value)) = cmd.get_envs().find(|(k, _)| k.eq_ignore_ascii_case(key)) {
        return value.map(OsString::from);
    }
    std::env::var_os(key)
}

pub(crate) fn timeout_millis(timeout: u32) -> u32 {
    timeout.saturating_mul(1000).min(u32::MAX - 1)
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
    apply_compile_cache(&mut cmd, |k| std::env::var_os(k), default_cache_candidates)?;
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
    apply_compile_cache(&mut cmd, |k| std::env::var_os(k), default_cache_candidates)?;
    Ok(cmd)
}

/// A Cargo run of verify, in its recorded environment.
pub fn cargo_with_env(args: &[String], env: &BTreeMap<String, String>) -> Result<Command> {
    let mut cmd = Command::new("cargo");
    cmd.args(plan(args)?).env_clear().envs(env);
    apply_compile_cache(&mut cmd, |k| env.get(k).map(OsString::from), default_cache_candidates)?;
    Ok(cmd)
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

fn apply_compile_cache(
    cmd: &mut Command,
    env: impl Fn(&str) -> Option<OsString>,
    candidates: impl FnOnce() -> Vec<PathBuf>,
) -> Result<()> {
    #[cfg(test)]
    CACHE_RESOLUTIONS.with(|c| c.set(c.get() + 1));
    if env("RUSTC_WRAPPER").is_some() {
        return Ok(());
    }
    let Ok(wrapper) = which::which_in("sccache", env("PATH"), ".") else {
        return Ok(());
    };
    let explicit_dir = env("SCCACHE_DIR").filter(|v| !v.is_empty()).map(PathBuf::from);
    let cache_dir = match explicit_dir {
        Some(dir) => dir,
        None => {
            let system_drive = env("SYSTEMDRIVE")
                .and_then(|v| v.into_string().ok())
                .unwrap_or_else(|| "C:".into());
            let Some(dir) = non_system_cache_dir(&candidates(), &system_drive) else {
                return Ok(());
            };
            dir
        }
    };
    cmd.env("RUSTC_WRAPPER", wrapper).env("SCCACHE_DIR", cache_dir);
    // The job kills its sccache server when Cargo exits. Other jobs can share the disk cache
    // but must not send compiles to that server.
    if env("SCCACHE_SERVER_PORT").is_none() {
        let socket = TcpListener::bind((Ipv4Addr::LOCALHOST, 0))?;
        cmd.env("SCCACHE_SERVER_PORT", socket.local_addr()?.port().to_string());
    }
    if env("CARGO_INCREMENTAL").is_none() {
        cmd.env("CARGO_INCREMENTAL", "0");
    }
    Ok(())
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

fn non_system_cache_dir(candidates: &[PathBuf], system_drive: &str) -> Option<PathBuf> {
    for path in candidates {
        if let Some(drive) = drive_prefix(path) {
            if !drive.eq_ignore_ascii_case(system_drive.trim()) {
                return Some(PathBuf::from(format!("{drive}\\wc-sccache")));
            }
        }
    }
    None
}

pub fn run(cmd: &mut Command, timeout: u32) -> Result<Stats> {
    measure(cmd, job::EACH, Some(job::TOTAL), timeout)
}

fn measure(cmd: &mut Command, each: usize, total: Option<usize>, timeout: u32) -> Result<Stats> {
    const SUSPENDED: u32 = 4;
    let _jobserver = queue::open_jobserver_with_env(|k| cmd_env(cmd, k))?;
    cmd.env(queue::CARGO_MAKEFLAGS_ENV, _jobserver.makeflags());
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
        let millis = timeout_millis(timeout);
        let timed_out = match WaitForSingleObject(process, millis) {
            0 => false,
            258 => true,
            _ => return Err(std::io::Error::last_os_error().into()),
        };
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
    fn timeout_millis_never_returns_infinite() {
        assert_eq!(timeout_millis(1), 1_000);
        assert_eq!(timeout_millis(DEFAULT_TIMEOUT), DEFAULT_TIMEOUT * 1000);
        assert_eq!(timeout_millis(u32::MAX), u32::MAX - 1);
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
    fn compile_cache_opt_in_and_overrides() {
        let dir = std::env::temp_dir().join(format!("wc-dev-cache-unit-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let fake = dir.join("sccache.cmd");
        fs::write(&fake, "@echo off\r\n").unwrap();

        let envs = |map: &[(&str, &str)], candidates: &[PathBuf]| {
            let map: HashMap<String, OsString> = map
                .iter()
                .map(|(k, v)| (k.to_string(), OsString::from(v)))
                .collect();
            let mut cmd = Command::new("cargo");
            let mut discovered = false;
            apply_compile_cache(&mut cmd, |k| map.get(k).cloned(), || {
                discovered = true;
                candidates.to_vec()
            }).unwrap();
            let out = cmd
                .get_envs()
                .filter_map(|(k, v)| Some((k.to_string_lossy().into_owned(), v?.to_string_lossy().into_owned())))
                .collect::<HashMap<_, _>>();
            (out, discovered)
        };

        let mixed = [PathBuf::from(r"C:\worktree"), PathBuf::from(r"S:\repo")];
        let all_system = [
            PathBuf::from(r"C:\worktree"),
            PathBuf::from(r"C:\repo"),
            PathBuf::from(r"C:\bin\wc-dev.exe"),
        ];

        // Absent from PATH: no wrapper, no env changes, no candidate discovery.
        let (absent, discovered) = envs(&[("PATH", "")], &mixed);
        assert!(absent.is_empty());
        assert!(!discovered);

        let path_str = dir.to_str().unwrap();
        let defaults = [("PATH", path_str), ("SYSTEMDRIVE", "C:")];
        let (active, discovered) = envs(&defaults, &mixed);
        assert!(discovered);
        assert!(active["RUSTC_WRAPPER"].to_ascii_lowercase().ends_with("sccache.cmd"));
        assert_eq!(active["SCCACHE_DIR"], r"S:\wc-sccache");
        assert_eq!(active["CARGO_INCREMENTAL"], "0");

        let port = active["SCCACHE_SERVER_PORT"].parse::<u16>().unwrap();
        assert_ne!(port, 0);
        let _server = TcpListener::bind((Ipv4Addr::LOCALHOST, port)).unwrap();
        let (other, _) = envs(&defaults, &mixed);
        assert_ne!(active["SCCACHE_SERVER_PORT"], other["SCCACHE_SERVER_PORT"]);
        assert_eq!(active["SCCACHE_DIR"], other["SCCACHE_DIR"]);

        // Skips default cache activation when all candidate drives match SYSTEMDRIVE.
        let (skipped, discovered) = envs(&[("PATH", path_str), ("SYSTEMDRIVE", "C:")], &all_system);
        assert!(discovered);
        assert!(skipped.is_empty());

        // Explicit empty RUSTC_WRAPPER opts out without discovering candidates.
        let (opt_out, discovered) = envs(&[("PATH", path_str), ("RUSTC_WRAPPER", "")], &mixed);
        assert!(opt_out.is_empty());
        assert!(!discovered);

        let (custom, discovered) = envs(
            &[
                ("PATH", path_str),
                ("SYSTEMDRIVE", "C:"),
                ("SCCACHE_DIR", r"C:\explicit-cache"),
                ("SCCACHE_SERVER_PORT", "4227"),
                ("CARGO_INCREMENTAL", "1"),
            ],
            &all_system,
        );
        assert!(!discovered);
        assert_eq!(custom["SCCACHE_DIR"], r"C:\explicit-cache");
        assert!(!custom.contains_key("SCCACHE_SERVER_PORT"));
        assert!(!custom.contains_key("CARGO_INCREMENTAL"));

        fs::remove_dir_all(&dir).unwrap();
    }
}
