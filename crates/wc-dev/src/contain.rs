//! Start suspended, assign the whole tree before user code runs, then measure that job alone.
use crate::job::{self, check};
use anyhow::{Context, Result, ensure};
use std::{
    ffi::c_void,
    mem::size_of,
    os::windows::{
        io::{AsRawHandle, RawHandle},
        process::CommandExt,
    },
    path::PathBuf,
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
    cargo_program("cargo", args)
}

fn cargo_program(program: &str, args: &[String]) -> Result<Command> {
    let mut command = Command::new(program);
    let split = args.iter().position(|a| a == "--").unwrap_or(args.len());
    let (options, tail) = args.split_at(split);
    let mut args = options.iter();
    let mut jobs = false;
    while let Some(arg) = args.next() {
        command.arg(arg);
        if arg == "-j" || arg == "--jobs" {
            ensure!(args.next().is_some_and(|n| n == "2"), "Cargo requires -j 2");
            command.arg("2");
            jobs = true;
        } else if arg.starts_with("-j") || arg.starts_with("--jobs=") {
            ensure!(matches!(arg.as_str(), "-j2" | "-j=2" | "--jobs=2"), "Cargo requires -j 2");
            jobs = true;
        }
    }
    if !jobs
        && options.iter().find(|a| !a.starts_with(['-', '+'])).is_some_and(|a| {
            matches!(
                a.as_str(),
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
            )
        })
    {
        command.args(["-j", "2"]);
    }
    command.args(tail);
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
