//! Start suspended, assign the whole tree before user code runs, then measure that job alone.
use crate::job::{self, check};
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
    #[arg(long, value_name = "SECONDS")]
    timeout: Option<u32>,
    #[arg(long, value_name = "DIR")]
    cwd: Option<PathBuf>,
    #[arg(required = true, trailing_var_arg = true, allow_hyphen_values = true)]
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

    pub fn set_default_timeout(&mut self, seconds: u32) {
        self.timeout.get_or_insert(seconds);
    }

    pub fn execute(self) -> Result<Stats> {
        self.execute_with_env(&[])
    }

    pub fn execute_with_env(self, extra_env: &[(&str, &str)]) -> Result<Stats> {
        self.validate()?;
        let mut command = if std::path::Path::new(&self.program[0])
            .file_stem()
            .is_some_and(|s| s.eq_ignore_ascii_case("cargo"))
        {
            cargo_program(&self.program[0], &self.program[1..])?
        } else {
            let mut cmd = Command::new(&self.program[0]);
            cmd.args(&self.program[1..]);
            cmd
        };
        if let Some(dir) = &self.cwd {
            command.current_dir(dir);
        }
        for &(k, v) in extra_env {
            command.env(k, v);
        }
        measure(&mut command, self.mem_gb, self.total_gb, self.timeout)
    }
}

pub fn cargo(args: &[String]) -> Result<Command> {
    let mut cmd = cargo_program("cargo", args)?;
    apply_compile_cache(&mut cmd, |k| std::env::var_os(k));
    Ok(cmd)
}

pub fn cargo_with_env(args: &[String], env: &BTreeMap<String, String>) -> Result<Command> {
    let mut cmd = cargo_program("cargo", args)?;
    cmd.env_clear().envs(env);
    apply_compile_cache(&mut cmd, |k| env.get(k).map(OsString::from));
    Ok(cmd)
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

/// Parse a Cargo invocation using Cargo's CLI grammar (`cargo --help` and build subcommand `--help`).
/// Returns `Ok(Some(insert_at))` when a build subcommand lacks `-j`/`--jobs` and `-j 2` must be
/// inserted immediately after the subcommand, `Ok(None)` when no insertion is needed, or `Err` when
/// an explicit `-j`/`--jobs` value is not `2`.
fn cargo_jobs_insertion(args: &[String]) -> Result<Option<usize>> {
    // Phase 1: optional `+toolchain` and top-level options before the subcommand.
    let mut i = usize::from(args.first().is_some_and(|a| a.starts_with('+')));
    let mut z_script = false;
    let sub_idx = loop {
        let Some(arg) = args.get(i) else {
            return Ok(None);
        };
        if arg == "--" {
            return Ok(None);
        }
        if let Some(long) = arg.strip_prefix("--") {
            if !long.contains('=') && matches!(long, "color" | "config" | "explain") {
                i += 2;
            } else {
                i += 1;
            }
            continue;
        }
        if let Some(shorts) = arg.strip_prefix('-').filter(|s| !s.is_empty()) {
            let mut consumed_next = false;
            for (off, ch) in shorts.char_indices() {
                if matches!(ch, 'C' | 'Z') {
                    let rest = &shorts[off + ch.len_utf8()..];
                    let val = if rest.is_empty() {
                        consumed_next = true;
                        args.get(i + 1).map(String::as_str)
                    } else {
                        Some(rest.strip_prefix('=').unwrap_or(rest))
                    };
                    if ch == 'Z' && val == Some("script") {
                        z_script = true;
                    }
                    break;
                }
            }
            i += 1 + usize::from(consumed_next);
            continue;
        }
        if z_script {
            return Ok(None);
        }
        break i;
    };

    let sub = args[sub_idx].as_str();
    if !matches!(
        sub,
        "build"
            | "b"
            | "test"
            | "t"
            | "check"
            | "c"
            | "clippy"
            | "bench"
            | "run"
            | "r"
            | "rustc"
            | "doc"
            | "d"
            | "rustdoc"
            | "install"
            | "fix"
            | "package"
            | "publish"
    ) {
        return Ok(None);
    }

    // `cargo run` / `cargo r` uses trailing_var_arg: the first positional argument begins the program's args.
    let stop_at_positional = matches!(sub, "run" | "r");

    // Phase 2: subcommand options up to `--` (or the first positional argument for `run`/`r`).
    let mut jobs = false;
    i = sub_idx + 1;
    while let Some(arg) = args.get(i) {
        if arg == "--" {
            break;
        }
        if let Some(long) = arg.strip_prefix("--") {
            if let Some((name, val)) = long.split_once('=') {
                if name == "jobs" {
                    ensure!(val == "2", "Cargo requires -j 2");
                    jobs = true;
                }
                i += 1;
            } else if long == "jobs" {
                ensure!(args.get(i + 1).is_some_and(|n| n == "2"), "Cargo requires -j 2");
                jobs = true;
                i += 2;
            } else if matches!(
                long,
                "artifact-dir"
                    | "branch"
                    | "color"
                    | "config"
                    | "crate-type"
                    | "exclude"
                    | "explain"
                    | "features"
                    | "git"
                    | "index"
                    | "manifest-path"
                    | "message-format"
                    | "output-format"
                    | "path"
                    | "print"
                    | "profile"
                    | "registry"
                    | "rev"
                    | "root"
                    | "tag"
                    | "target-dir"
                    | "version"
            ) {
                i += 2;
            } else if matches!(long, "bench" | "bin" | "example" | "package" | "target" | "test") {
                let takes_next = args.get(i + 1).is_some_and(|next| !next.starts_with('-'));
                i += 1 + usize::from(takes_next);
            } else {
                i += 1;
            }
            continue;
        }
        if let Some(shorts) = arg.strip_prefix('-').filter(|s| !s.is_empty()) {
            let mut consumed_next = false;
            for (off, ch) in shorts.char_indices() {
                match ch {
                    'j' | 'F' | 'm' | 'Z' => {
                        let rest = &shorts[off + ch.len_utf8()..];
                        let val = if rest.is_empty() {
                            consumed_next = true;
                            args.get(i + 1).map(String::as_str)
                        } else {
                            Some(rest.strip_prefix('=').unwrap_or(rest))
                        };
                        if ch == 'j' {
                            ensure!(val == Some("2"), "Cargo requires -j 2");
                            jobs = true;
                        }
                        break;
                    }
                    'p' => {
                        let rest = &shorts[off + ch.len_utf8()..];
                        if rest.is_empty() && args.get(i + 1).is_some_and(|next| !next.starts_with('-')) {
                            consumed_next = true;
                        }
                        break;
                    }
                    _ => {}
                }
            }
            i += 1 + usize::from(consumed_next);
            continue;
        }
        if stop_at_positional {
            break;
        }
        i += 1;
    }

    Ok((!jobs).then_some(sub_idx + 1))
}

fn cargo_program(program: &str, args: &[String]) -> Result<Command> {
    let mut command = Command::new(program);
    match cargo_jobs_insertion(args)? {
        Some(pos) => {
            command.args(&args[..pos]);
            command.args(["-j", "2"]);
            command.args(&args[pos..]);
        }
        None => {
            command.args(args);
        }
    }
    Ok(command)
}

pub fn run(cmd: &mut Command, timeout: Option<u32>) -> Result<Stats> {
    measure(cmd, job::EACH, Some(job::TOTAL), timeout)
}

fn measure(cmd: &mut Command, each: usize, total: Option<usize>, timeout: Option<u32>) -> Result<Stats> {
    const SUSPENDED: u32 = 4;
    let start = Instant::now();
    let owned = job::create(each, total)?;
    let job = owned.as_raw_handle();
    let mut child = cmd
        .env("CARGO_BUILD_JOBS", "2")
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
        let millis = timeout.map_or(u32::MAX, |s| s.saturating_mul(1000).min(u32::MAX - 1));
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
    fn cargo_program_enforces_two_jobs_across_argument_orders() {
        let argv = |input: &[&str]| -> Vec<String> {
            let args: Vec<String> = input.iter().map(|s| (*s).into()).collect();
            let cmd = cargo_program("cargo", &args).unwrap();
            cmd.get_args().map(|a| a.to_string_lossy().into_owned()).collect()
        };
        let reject = |input: &[&str]| {
            let args: Vec<String> = input.iter().map(|s| (*s).into()).collect();
            let err = cargo_program("cargo", &args).unwrap_err();
            assert!(err.to_string().contains("requires -j 2"), "{input:?}: {err}");
        };

        // Inserts `-j 2` immediately after the subcommand, never after program arguments.
        assert_eq!(
            argv(&["check", "--config", "build.jobs=1"]),
            vec!["check", "-j", "2", "--config", "build.jobs=1"]
        );
        assert_eq!(
            argv(&["--config", "build.jobs=1", "check"]),
            vec!["--config", "build.jobs=1", "check", "-j", "2"]
        );
        assert_eq!(
            argv(&["--config", "build.jobs=1", "run", "--offline", "hello"]),
            vec!["--config", "build.jobs=1", "run", "-j", "2", "--offline", "hello"]
        );
        assert_eq!(
            argv(&["--config", "build.jobs=1", "run", "--offline", "--", "hello"]),
            vec!["--config", "build.jobs=1", "run", "-j", "2", "--offline", "--", "hello"]
        );
        assert_eq!(
            argv(&["--config", "build.jobs=1", "run", "--offline", "-j", "2", "hello"]),
            vec!["--config", "build.jobs=1", "run", "--offline", "-j", "2", "hello"]
        );
        // For `run`, `-j` after the first positional argument belongs to the program, not Cargo.
        assert_eq!(
            argv(&["--config", "build.jobs=1", "run", "--offline", "hello", "-j", "8"]),
            vec!["--config", "build.jobs=1", "run", "-j", "2", "--offline", "hello", "-j", "8"]
        );
        // Optional-value `--bin` consumes its value before the program's positional arguments begin.
        assert_eq!(
            argv(&["run", "--offline", "--bin", "app", "hello", "-j", "8"]),
            vec!["run", "-j", "2", "--offline", "--bin", "app", "hello", "-j", "8"]
        );
        reject(&["run", "--offline", "--bin", "app", "-j", "8", "hello"]);

        // Combined short-option clusters recognize `-j` when preceded by boolean flags,
        // and do not mistake attached values of `-F`, `-m`, `-p`, or `-Z` for `-j`.
        assert_eq!(
            argv(&["--config", "build.jobs=1", "check", "--offline", "-vj2"]),
            vec!["--config", "build.jobs=1", "check", "--offline", "-vj2"]
        );
        assert_eq!(
            argv(&["--config", "build.jobs=1", "check", "--offline", "-vj=2"]),
            vec!["--config", "build.jobs=1", "check", "--offline", "-vj=2"]
        );
        assert_eq!(
            argv(&["--config", "build.jobs=1", "check", "--offline", "-vj", "2"]),
            vec!["--config", "build.jobs=1", "check", "--offline", "-vj", "2"]
        );
        assert_eq!(
            argv(&["check", "--offline", "-Fj2"]),
            vec!["check", "-j", "2", "--offline", "-Fj2"]
        );
        assert_eq!(
            argv(&["check", "--offline", "-mj2"]),
            vec!["check", "-j", "2", "--offline", "-mj2"]
        );
        assert_eq!(
            argv(&["check", "--offline", "-pj2"]),
            vec!["check", "-j", "2", "--offline", "-pj2"]
        );
        for bad in [
            &["check", "-vj8"][..],
            &["check", "-vj=8"],
            &["check", "-vj", "8"],
            &["check", "-j2", "-j8"],
            &["test", "filter", "-j", "8"],
        ] {
            reject(bad);
        }

        // Top-level short clusters (`-vC`, `-vZ`), `+toolchain`, `--explain`, and `-Zscript`.
        assert_eq!(
            argv(&[
                "+nightly",
                "-vC",
                "crates/wc-dev",
                "--color",
                "never",
                "-Z",
                "unstable-options",
                "test",
                "--",
                "--nocapture",
            ]),
            vec![
                "+nightly",
                "-vC",
                "crates/wc-dev",
                "--color",
                "never",
                "-Z",
                "unstable-options",
                "test",
                "-j",
                "2",
                "--",
                "--nocapture",
            ]
        );
        assert_eq!(argv(&["--explain", "build"]), vec!["--explain", "build"]);
        assert_eq!(argv(&["-Zscript", "build"]), vec!["-Zscript", "build"]);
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
