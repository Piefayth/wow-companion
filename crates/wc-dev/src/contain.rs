//! Start suspended, assign the whole tree before user code runs, then measure that job alone.
//! Every launched process tree inherits CARGO_MAKEFLAGS pointing to the shared Global\ jobserver semaphore.
use crate::{
    job::{self, check},
    queue,
};
use anyhow::{Context, Result, ensure};
use std::{
    collections::BTreeMap,
    ffi::{OsString, c_void},
    fs,
    mem::size_of,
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

/// Every Cargo run of wc-dev. A test run goes on past a failing target, so one run lists
/// every failure: each target's failing tests, then the targets that failed.
fn cargo_command(args: &[String]) -> Command {
    let mut cmd = Command::new("cargo");
    match args.split_first() {
        Some((test, rest)) if test == "test" && !rest.iter().any(|a| a == "--no-fail-fast") => {
            cmd.arg(test).arg("--no-fail-fast").args(rest)
        }
        _ => cmd.args(args),
    };
    cmd
}

pub fn cargo(args: &[String]) -> Command {
    let mut cmd = cargo_command(args);
    apply_compile_cache(&mut cmd, |k| std::env::var_os(k));
    cmd
}

pub fn cargo_with_env(args: &[String], env: &BTreeMap<String, String>) -> Command {
    let mut cmd = cargo_command(args);
    cmd.env_clear().envs(env);
    apply_compile_cache(&mut cmd, |k| env.get(k).map(OsString::from));
    cmd
}

fn default_cache_candidates() -> Vec<PathBuf> {
    let mut candidates = Vec::new();
    if let Ok(cwd) = std::env::current_dir() {
        if let Some(common) = git_common_checkout(&cwd) {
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

fn apply_compile_cache(cmd: &mut Command, env: impl Fn(&str) -> Option<OsString>) {
    apply_compile_cache_with_candidates(cmd, env, default_cache_candidates);
}

fn apply_compile_cache_with_candidates(
    cmd: &mut Command,
    env: impl Fn(&str) -> Option<OsString>,
    candidates: impl FnOnce() -> Vec<PathBuf>,
) {
    #[cfg(test)]
    CACHE_RESOLUTIONS.with(|c| c.set(c.get() + 1));
    if env("RUSTC_WRAPPER").is_some() {
        return;
    }
    let Ok(wrapper) = which::which_in("sccache", env("PATH"), ".") else {
        return;
    };
    let explicit_dir = env("SCCACHE_DIR").filter(|v| !v.is_empty()).map(PathBuf::from);
    let cache_dir = match explicit_dir {
        Some(dir) => dir,
        None => {
            let system_drive = env("SYSTEMDRIVE")
                .and_then(|v| v.into_string().ok())
                .unwrap_or_else(|| "C:".into());
            let candidates = candidates();
            let Some(dir) = non_system_cache_dir(&candidates, &system_drive) else {
                return;
            };
            dir
        }
    };
    cmd.env("RUSTC_WRAPPER", wrapper).env("SCCACHE_DIR", cache_dir);
    // sccache cannot cache rustc invocations with -C incremental=...; disable unless caller opted in.
    if env("CARGO_INCREMENTAL").is_none() {
        cmd.env("CARGO_INCREMENTAL", "0");
    }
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

fn git_common_checkout(start: &Path) -> Option<PathBuf> {
    let root = start.ancestors().find(|dir| dir.join(".git").exists())?;
    let dot_git = root.join(".git");
    if !dot_git.is_file() {
        return Some(root.to_path_buf());
    }
    let pointer = fs::read_to_string(&dot_git).ok()?;
    let gitdir = PathBuf::from(pointer.trim().strip_prefix("gitdir:")?.trim());
    let gitdir = if gitdir.is_absolute() {
        gitdir
    } else {
        root.join(gitdir)
    };
    let common = gitdir.join("commondir");
    let git = if common.is_file() {
        gitdir.join(fs::read_to_string(common).ok()?.trim())
    } else {
        gitdir
    };
    Some(std::path::absolute(git).ok()?.parent()?.to_path_buf())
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
    use std::collections::HashMap;

    #[test]
    fn a_test_run_goes_on_past_failing_targets() {
        let args = |cmd: Command| cmd.get_args().map(|a| a.to_str().unwrap().to_owned()).collect::<Vec<_>>();
        let words = |s: &str| s.split_whitespace().map(String::from).collect::<Vec<_>>();
        assert_eq!(args(cargo(&words("test --workspace -- --ignored"))), words("test --no-fail-fast --workspace -- --ignored"));
        assert_eq!(args(cargo(&words("test --no-fail-fast -p x"))), words("test --no-fail-fast -p x"));
        assert_eq!(args(cargo(&words("build --release"))), words("build --release"));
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
            apply_compile_cache_with_candidates(
                &mut cmd,
                |k| map.get(k).cloned(),
                || {
                    discovered = true;
                    candidates.to_vec()
                },
            );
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

        // Present on PATH: enables RUSTC_WRAPPER, puts SCCACHE_DIR on first non-system drive, disables incremental.
        let path_str = dir.to_str().unwrap();
        let (active, discovered) = envs(&[("PATH", path_str), ("SYSTEMDRIVE", "C:")], &mixed);
        assert!(discovered);
        assert!(active["RUSTC_WRAPPER"].to_ascii_lowercase().ends_with("sccache.cmd"));
        assert_eq!(active["SCCACHE_DIR"], r"S:\wc-sccache");
        assert_eq!(active["CARGO_INCREMENTAL"], "0");

        // Skips default cache activation when all candidate drives match SYSTEMDRIVE.
        let (skipped, discovered) = envs(&[("PATH", path_str), ("SYSTEMDRIVE", "C:")], &all_system);
        assert!(discovered);
        assert!(skipped.is_empty());

        // Explicit empty RUSTC_WRAPPER opts out without discovering candidates.
        let (opt_out, discovered) = envs(&[("PATH", path_str), ("RUSTC_WRAPPER", "")], &mixed);
        assert!(opt_out.is_empty());
        assert!(!discovered);

        // Explicit SCCACHE_DIR (even on SYSTEMDRIVE) and CARGO_INCREMENTAL are preserved verbatim without discovery.
        let (custom, discovered) = envs(
            &[
                ("PATH", path_str),
                ("SYSTEMDRIVE", "C:"),
                ("SCCACHE_DIR", r"C:\explicit-cache"),
                ("CARGO_INCREMENTAL", "1"),
            ],
            &all_system,
        );
        assert!(!discovered);
        assert_eq!(custom["SCCACHE_DIR"], r"C:\explicit-cache");
        assert!(!custom.contains_key("CARGO_INCREMENTAL"));

        fs::remove_dir_all(&dir).unwrap();
    }
}
