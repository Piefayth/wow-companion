//! The Win32 calls the broker needs: overlapped named pipes (so one thread can wait for a
//! grant and for its client to vanish at once), events, and the private semaphores Cargo-era
//! tools read as their jobserver.
#![allow(non_snake_case)]
use std::{
    ffi::c_void,
    io,
    os::windows::ffi::OsStrExt,
    ptr::{null, null_mut},
};

pub type Handle = *mut c_void;
const INVALID: Handle = -1isize as Handle;

const PIPE_ACCESS_DUPLEX: u32 = 0x3;
const FILE_FLAG_OVERLAPPED: u32 = 0x4000_0000;
const FILE_FLAG_FIRST_PIPE_INSTANCE: u32 = 0x0008_0000;
const PIPE_UNLIMITED_INSTANCES: u32 = 255;
const ERROR_IO_PENDING: i32 = 997;
const ERROR_PIPE_CONNECTED: i32 = 535;
pub const ERROR_PIPE_BUSY: i32 = 231;
const WAIT_OBJECT_0: u32 = 0;
const INFINITE: u32 = u32::MAX;

#[repr(C)]
struct Overlapped {
    internal: usize,
    internal_high: usize,
    offset: u32,
    offset_high: u32,
    event: Handle,
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn CreateNamedPipeW(name: *const u16, open: u32, mode: u32, max: u32, out: u32, inb: u32, timeout: u32, sa: *const c_void) -> Handle;
    fn ConnectNamedPipe(pipe: Handle, ov: *mut Overlapped) -> i32;
    fn WaitNamedPipeW(name: *const u16, timeout: u32) -> i32;
    fn ReadFile(h: Handle, buf: *mut u8, len: u32, read: *mut u32, ov: *mut Overlapped) -> i32;
    fn WriteFile(h: Handle, buf: *const u8, len: u32, written: *mut u32, ov: *mut Overlapped) -> i32;
    fn GetOverlappedResult(h: Handle, ov: *mut Overlapped, n: *mut u32, wait: i32) -> i32;
    fn CancelIoEx(h: Handle, ov: *mut Overlapped) -> i32;
    fn CreateEventW(sa: *const c_void, manual: i32, initial: i32, name: *const u16) -> Handle;
    fn SetEvent(h: Handle) -> i32;
    fn WaitForMultipleObjects(n: u32, handles: *const Handle, all: i32, ms: u32) -> u32;
    fn CreateSemaphoreW(sa: *const c_void, initial: i32, max: i32, name: *const u16) -> Handle;
    fn OpenSemaphoreW(access: u32, inherit: i32, name: *const u16) -> Handle;
    fn ReleaseSemaphore(h: Handle, n: i32, previous: *mut i32) -> i32;
    fn CloseHandle(h: Handle) -> i32;
    fn CreateJobObjectW(sa: *const c_void, name: *const u16) -> Handle;
    fn AssignProcessToJobObject(job: Handle, process: Handle) -> i32;
    fn TerminateJobObject(job: Handle, code: u32) -> i32;
    fn GetCurrentProcess() -> Handle;
    fn IsProcessInJob(process: Handle, job: Handle, result: *mut i32) -> i32;
    fn QueryInformationJobObject(job: Handle, class: u32, info: *mut c_void, size: u32, ret: *mut u32) -> i32;
    fn SetInformationJobObject(job: Handle, class: u32, info: *const ExtendedLimitInformation, size: u32) -> i32;
    fn ResumeThread(thread: Handle) -> u32;
    fn TerminateProcess(process: Handle, code: u32) -> i32;
    fn GetNamedPipeClientProcessId(pipe: Handle, pid: *mut u32) -> i32;
}

#[link(name = "ntdll")]
unsafe extern "system" {
    fn NtResumeProcess(process: Handle) -> i32;
}

fn wide(s: &str) -> Vec<u16> {
    std::ffi::OsStr::new(s).encode_wide().chain(Some(0)).collect()
}

/// A handle closed on drop. Kernel handles may be used from any thread.
pub struct Owned(pub Handle);
unsafe impl Send for Owned {}
unsafe impl Sync for Owned {}
impl Drop for Owned {
    fn drop(&mut self) {
        // SAFETY: the handle is owned and closed once.
        unsafe { CloseHandle(self.0) };
    }
}

pub fn event() -> io::Result<Owned> {
    // SAFETY: plain manual-reset event, unnamed.
    let h = unsafe { CreateEventW(null(), 1, 0, null()) };
    if h.is_null() { Err(io::Error::last_os_error()) } else { Ok(Owned(h)) }
}

/// A manual-reset event other processes reach by `name`: created unset, or opened if it exists.
pub fn named_event(name: &str) -> io::Result<Owned> {
    // SAFETY: a named manual-reset event; an existing one of that name is opened.
    let h = unsafe { CreateEventW(null(), 1, 0, wide(name).as_ptr()) };
    if h.is_null() { Err(io::Error::last_os_error()) } else { Ok(Owned(h)) }
}

pub fn set(ev: &Owned) {
    // SAFETY: a live event handle.
    unsafe { SetEvent(ev.0) };
}

/// Index of the first signalled handle.
pub fn wait_any(handles: &[Handle]) -> usize {
    wait_any_for(handles, INFINITE).expect("an infinite wait ends signalled")
}

/// Index of the first handle signalled within `ms`, or `None` once it passes.
pub fn wait_any_for(handles: &[Handle], ms: u32) -> Option<usize> {
    // SAFETY: every handle is live for the call.
    let r = unsafe { WaitForMultipleObjects(handles.len() as u32, handles.as_ptr(), 0, ms) };
    (r < WAIT_OBJECT_0 + handles.len() as u32).then(|| (r - WAIT_OBJECT_0) as usize)
}

/// The process at the other end of a connected pipe (0 if Windows cannot say).
pub fn client_pid(pipe: &Owned) -> u32 {
    let mut pid = 0;
    // SAFETY: `pipe` is a live server end; `pid` is a valid out pointer.
    unsafe { GetNamedPipeClientProcessId(pipe.0, &mut pid) };
    pid
}

pub fn pipe_path(name: &str) -> String {
    format!(r"\\.\pipe\{name}")
}

/// A new server end of the pipe. The first one fails if another broker already owns the name.
pub fn listen(name: &str, first: bool) -> io::Result<Owned> {
    let flags = PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED | if first { FILE_FLAG_FIRST_PIPE_INSTANCE } else { 0 };
    // SAFETY: byte-mode pipe with default security (the same user's processes).
    let h = unsafe { CreateNamedPipeW(wide(&pipe_path(name)).as_ptr(), flags, 0, PIPE_UNLIMITED_INSTANCES, 512, 512, 0, null()) };
    if h == INVALID { Err(io::Error::last_os_error()) } else { Ok(Owned(h)) }
}

/// One overlapped operation on a pipe, with its own event.
pub struct Op {
    ov: Box<Overlapped>,
    pub done: Owned,
}

impl Op {
    pub fn new() -> io::Result<Self> {
        let done = event()?;
        let ov = Box::new(Overlapped { internal: 0, internal_high: 0, offset: 0, offset_high: 0, event: done.0 });
        Ok(Self { ov, done })
    }

    fn started(&mut self, ok: i32) -> io::Result<()> {
        if ok != 0 {
            return Ok(());
        }
        let e = io::Error::last_os_error();
        match e.raw_os_error() {
            Some(ERROR_IO_PENDING) => Ok(()),
            Some(ERROR_PIPE_CONNECTED) => {
                set(&self.done);
                Ok(())
            }
            _ => Err(e),
        }
    }

    pub fn connect(&mut self, pipe: &Owned) -> io::Result<()> {
        // SAFETY: `ov` lives in a Box owned by self until the operation completes.
        let ok = unsafe { ConnectNamedPipe(pipe.0, &mut *self.ov) };
        self.started(ok)
    }

    pub fn read(&mut self, pipe: &Owned, buf: &mut [u8]) -> io::Result<()> {
        // SAFETY: as above; the caller keeps `buf` alive until `finish`.
        let ok = unsafe { ReadFile(pipe.0, buf.as_mut_ptr(), buf.len() as u32, null_mut(), &mut *self.ov) };
        self.started(ok)
    }

    pub fn write(&mut self, pipe: &Owned, buf: &[u8]) -> io::Result<()> {
        // SAFETY: as above.
        let ok = unsafe { WriteFile(pipe.0, buf.as_ptr(), buf.len() as u32, null_mut(), &mut *self.ov) };
        self.started(ok)
    }

    /// Wait for the operation; the bytes it moved.
    pub fn finish(&mut self, pipe: &Owned) -> io::Result<u32> {
        let mut n = 0;
        // SAFETY: the operation was started on this pipe with this OVERLAPPED.
        let ok = unsafe { GetOverlappedResult(pipe.0, &mut *self.ov, &mut n, 1) };
        if ok == 0 { Err(io::Error::last_os_error()) } else { Ok(n) }
    }

    pub fn cancel(&mut self, pipe: &Owned) {
        // SAFETY: cancels only this operation, then waits it out so the buffer may be freed.
        unsafe { CancelIoEx(pipe.0, &mut *self.ov) };
        let _ = self.finish(pipe);
    }
}

/// Wait up to `ms` for a busy pipe to have a free instance.
pub fn wait_pipe(name: &str, ms: u32) -> bool {
    // SAFETY: a NUL-terminated name.
    unsafe { WaitNamedPipeW(wide(&pipe_path(name)).as_ptr(), ms) != 0 }
}

/// Open the client end of a named pipe in overlapped mode so reads can be cancelled.
pub fn open_pipe_overlapped(name: &str) -> io::Result<Owned> {
    use std::os::windows::{fs::OpenOptionsExt, io::IntoRawHandle};
    let path = pipe_path(name);
    loop {
        match std::fs::OpenOptions::new()
            .read(true)
            .write(true)
            .custom_flags(FILE_FLAG_OVERLAPPED)
            .open(&path)
        {
            Ok(f) => return Ok(Owned(f.into_raw_handle())),
            Err(e) if e.raw_os_error() == Some(ERROR_PIPE_BUSY) => {
                wait_pipe(name, 5000);
            }
            Err(e) => return Err(e),
        }
    }
}

/// A semaphore holding `tokens` of at most `max`: named, as a jobserver for one child process
/// tree, or unnamed for one process.
pub fn semaphore(name: Option<&str>, tokens: u32, max: u32) -> io::Result<Owned> {
    let name = name.map(wide);
    // SAFETY: a new semaphore; max is at least 1 as Windows requires.
    let h = unsafe { CreateSemaphoreW(null(), tokens as i32, max.max(1) as i32, name.as_ref().map_or(null(), |n| n.as_ptr())) };
    if h.is_null() { Err(io::Error::last_os_error()) } else { Ok(Owned(h)) }
}

pub fn open_semaphore(name: &str) -> io::Result<Owned> {
    const SYNCHRONIZE: u32 = 0x0010_0000;
    const SEMAPHORE_MODIFY_STATE: u32 = 0x0002;
    // SAFETY: opens an existing semaphore with wait and release rights, as jobserver clients do.
    let h = unsafe { OpenSemaphoreW(SYNCHRONIZE | SEMAPHORE_MODIFY_STATE, 0, wide(name).as_ptr()) };
    if h.is_null() { Err(io::Error::last_os_error()) } else { Ok(Owned(h)) }
}

/// Take one token: waiting for it, or only if one is free now.
pub fn take(sem: &Owned, wait: bool) -> bool {
    // SAFETY: a live semaphore handle.
    unsafe { WaitForMultipleObjects(1, &sem.0, 0, if wait { INFINITE } else { 0 }) == WAIT_OBJECT_0 }
}

/// Wait for one semaphore token or `cancel`; returns true if a token was taken.
pub fn take_or_cancel(sem: &Owned, cancel: &Owned) -> bool {
    wait_any(&[sem.0, cancel.0]) == 0
}

pub fn give(sem: &Owned, n: u32) {
    // SAFETY: returns exactly the tokens this process took.
    unsafe { ReleaseSemaphore(sem.0, n as i32, null_mut()) };
}

const TH32CS_SNAPPROCESS: u32 = 0x2;

#[repr(C)]
struct ProcessEntry {
    size: u32,
    usage: u32,
    pid: u32,
    heap: usize,
    module: u32,
    threads: u32,
    parent: u32,
    priority: i32,
    flags: u32,
    exe: [u16; 260],
}

#[repr(C)]
struct MemoryStatus {
    length: u32,
    load: u32,
    total_phys: u64,
    avail_phys: u64,
    rest: [u64; 5],
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn CreateToolhelp32Snapshot(flags: u32, pid: u32) -> Handle;
    fn Process32FirstW(snapshot: Handle, entry: *mut ProcessEntry) -> i32;
    fn Process32NextW(snapshot: Handle, entry: *mut ProcessEntry) -> i32;
    fn GlobalMemoryStatusEx(status: *mut MemoryStatus) -> i32;
}

/// Whether a process with one of these executable names runs on this machine.
pub fn process_running(names: &[&str]) -> bool {
    processes().iter().any(|(_, exe)| names.iter().any(|n| exe.eq_ignore_ascii_case(n)))
}

/// Every process on this machine: its id and executable name.
pub fn processes() -> Vec<(u32, String)> {
    let mut out = Vec::new();
    // SAFETY: the snapshot is checked, closed by `Owned`, and walked with a sized entry.
    unsafe {
        let snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
        if snap == INVALID || snap.is_null() {
            return out;
        }
        let snap = Owned(snap);
        let mut e: ProcessEntry = std::mem::zeroed();
        e.size = size_of::<ProcessEntry>() as u32;
        let mut more = Process32FirstW(snap.0, &mut e) != 0;
        while more {
            let len = e.exe.iter().position(|&c| c == 0).unwrap_or(e.exe.len());
            out.push((e.pid, String::from_utf16_lossy(&e.exe[..len])));
            more = Process32NextW(snap.0, &mut e) != 0;
        }
    }
    out
}

pub fn free_ram_gb() -> Option<f64> {
    let mut m = MemoryStatus { length: size_of::<MemoryStatus>() as u32, load: 0, total_phys: 0, avail_phys: 0, rest: [0; 5] };
    // SAFETY: a correctly sized MEMORYSTATUSEX with its length set.
    (unsafe { GlobalMemoryStatusEx(&mut m) } != 0).then(|| m.avail_phys as f64 / (1u64 << 30) as f64)
}

#[repr(C)]
struct StartupInfo {
    cb: u32,
    rest: [usize; 12],
}

#[repr(C)]
struct ProcessInformation {
    process: Handle,
    thread: Handle,
    pid: u32,
    tid: u32,
}

#[repr(C)]
#[derive(Default)]
struct BasicAccountingInformation {
    times: [i64; 4],
    page_faults: u32,
    total_processes: u32,
    active_processes: u32,
    terminated_processes: u32,
}

#[repr(C)]
#[derive(Default)]
struct BasicLimitInformation {
    per_process_user_time_limit: i64,
    per_job_user_time_limit: i64,
    limit_flags: u32,
    minimum_working_set_size: usize,
    maximum_working_set_size: usize,
    active_process_limit: u32,
    affinity: usize,
    priority_class: u32,
    scheduling_class: u32,
}

#[repr(C)]
#[derive(Default)]
struct ExtendedLimitInformation {
    basic: BasicLimitInformation,
    io: [u64; 6],
    process_memory_limit: usize,
    job_memory_limit: usize,
    peak_process_memory_used: usize,
    peak_job_memory_used: usize,
}

const CREATE_SUSPENDED: u32 = 0x0000_0004;
const CREATE_NO_WINDOW: u32 = 0x0800_0000;
const CREATE_NEW_PROCESS_GROUP: u32 = 0x0000_0200;
const CREATE_UNICODE_ENVIRONMENT: u32 = 0x0000_0400;
const CREATE_BREAKAWAY_FROM_JOB: u32 = 0x0100_0000;
// A hidden console, not none: console programs a detached process starts share it instead of each
// opening a visible window of its own (a console-less parent gives every console child a new one).
const DETACHED_BASE: u32 = CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP | CREATE_UNICODE_ENVIRONMENT;
const ERROR_ACCESS_DENIED: i32 = 5;
const JOB_OBJECT_BASIC_ACCOUNTING_INFORMATION: u32 = 1;
const JOB_OBJECT_EXTENDED_LIMIT_INFORMATION: u32 = 9;
const JOB_OBJECT_LIMIT_BREAKAWAY_OK: u32 = 0x0800;
const JOB_OBJECT_LIMIT_SILENT_BREAKAWAY_OK: u32 = 0x1000;
const JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE: u32 = 0x2000;

/// Why starting a strictly detached child failed.
#[derive(Debug)]
pub enum DetachError {
    /// A Windows job object containing the caller forbids breakaway, so the child was not run.
    CannotBreakAway,
    /// Starting the child failed for another OS reason.
    Io(io::Error),
}

impl std::fmt::Display for DetachError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::CannotBreakAway => f.write_str("caller's Windows job object forbids breakaway"),
            Self::Io(e) => e.fmt(f),
        }
    }
}

impl std::error::Error for DetachError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::CannotBreakAway => None,
            Self::Io(e) => Some(e),
        }
    }
}

fn process_in_job(process: Handle) -> io::Result<bool> {
    let mut in_job = 0;
    // SAFETY: `process` is a valid process handle; NULL queries membership in any job.
    if unsafe { IsProcessInJob(process, null_mut(), &mut in_job) } == 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(in_job != 0)
}

fn caller_job_forbids_breakaway() -> bool {
    // SAFETY: GetCurrentProcess returns a valid pseudo-handle.
    let current = unsafe { GetCurrentProcess() };
    if !process_in_job(current).unwrap_or(false) {
        return false;
    }
    let mut info = ExtendedLimitInformation::default();
    // SAFETY: NULL queries the job directly containing this process; `info` matches class 9.
    let ok = unsafe {
        QueryInformationJobObject(
            null_mut(),
            JOB_OBJECT_EXTENDED_LIMIT_INFORMATION,
            (&raw mut info).cast(),
            size_of::<ExtendedLimitInformation>() as u32,
            null_mut(),
        )
    };
    ok != 0 && (info.basic.limit_flags & (JOB_OBJECT_LIMIT_BREAKAWAY_OK | JOB_OBJECT_LIMIT_SILENT_BREAKAWAY_OK)) == 0
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn CreateProcessW(app: *const u16, cmd: *mut u16, psa: *const c_void, tsa: *const c_void, inherit: i32, flags: u32, env: *const u16, cwd: *const u16, si: *const StartupInfo, pi: *mut ProcessInformation) -> i32;
}

/// One argument quoted the way the C runtime splits a command line back into arguments.
fn quote(arg: &str, line: &mut String) {
    if !arg.is_empty() && !arg.contains([' ', '\t', '"']) {
        line.push_str(arg);
        return;
    }
    line.push('"');
    let mut slashes = 0;
    for c in arg.chars() {
        match c {
            '\\' => slashes += 1,
            // Backslashes before a quote are doubled, and the quote escaped.
            '"' => {
                line.extend(std::iter::repeat_n('\\', slashes + 1));
                slashes = 0;
            }
            _ => slashes = 0,
        }
        line.push(c);
    }
    // Backslashes before the closing quote are doubled.
    line.extend(std::iter::repeat_n('\\', slashes));
    line.push('"');
}

fn prepare_command(program: &std::path::Path, args: &[&str], envs: &[(&str, &std::ffi::OsStr)]) -> (Vec<u16>, Vec<u16>) {
    let mut line = String::new();
    quote(&program.to_string_lossy(), &mut line);
    for a in args {
        line.push(' ');
        quote(a, &mut line);
    }
    let cmd = wide(&line);
    // Sorted and unique by name, ignoring case, as Windows expects of an environment block.
    let mut vars: std::collections::BTreeMap<String, Vec<u16>> = std::collections::BTreeMap::new();
    let own = std::env::vars_os();
    for (k, v) in own.chain(envs.iter().map(|(k, v)| (std::ffi::OsString::from(k), v.to_os_string()))) {
        let entry = k.encode_wide().chain("=".encode_utf16()).chain(v.encode_wide()).chain(Some(0)).collect();
        vars.insert(k.to_string_lossy().to_uppercase(), entry);
    }
    let mut block: Vec<u16> = vars.into_values().flatten().collect();
    block.push(0);
    (cmd, block)
}

fn create_process(cmd: &[u16], block: &[u16], flags: u32) -> io::Result<(Owned, Owned)> {
    let mut cmd_buf = cmd.to_vec();
    let si = StartupInfo { cb: size_of::<StartupInfo>() as u32, rest: [0; 12] };
    let mut pi = ProcessInformation { process: null_mut(), thread: null_mut(), pid: 0, tid: 0 };
    // SAFETY: every pointer is to a live, NUL-terminated buffer or zeroed struct of the right size.
    let ok = unsafe { CreateProcessW(null(), cmd_buf.as_mut_ptr(), null(), null(), 0, flags, block.as_ptr(), null(), &si, &mut pi) };
    if ok == 0 { Err(io::Error::last_os_error()) } else { Ok((Owned(pi.process), Owned(pi.thread))) }
}

fn abort_suspended(process: &Owned) {
    // SAFETY: process is live and still suspended; wait until its image is unmapped so callers
    // (e.g. `wc-orch up`) can immediately delete a staged executable.
    unsafe { TerminateProcess(process.0, 1) };
    let _ = wait(process.0, 5_000);
}

fn spawn_outside_job(cmd: &[u16], block: &[u16]) -> Result<(), DetachError> {
    // Start suspended with CREATE_BREAKAWAY_FROM_JOB so we can verify via IsProcessInJob that
    // the child did not stay trapped inside an outer nested job that forbids breakaway.
    match create_process(cmd, block, DETACHED_BASE | CREATE_BREAKAWAY_FROM_JOB | CREATE_SUSPENDED) {
        Ok((process, thread)) => {
            let in_job = match process_in_job(process.0) {
                Ok(v) => v,
                Err(e) => {
                    abort_suspended(&process);
                    return Err(DetachError::Io(e));
                }
            };
            if in_job {
                abort_suspended(&process);
                return Err(DetachError::CannotBreakAway);
            }
            // SAFETY: primary thread of a suspended process we just created.
            if unsafe { ResumeThread(thread.0) } == u32::MAX {
                let err = io::Error::last_os_error();
                abort_suspended(&process);
                return Err(DetachError::Io(err));
            }
            Ok(())
        }
        Err(err) => {
            if err.raw_os_error() == Some(ERROR_ACCESS_DENIED) && caller_job_forbids_breakaway() {
                Err(DetachError::CannotBreakAway)
            } else {
                Err(DetachError::Io(err))
            }
        }
    }
}

/// Start `program args` with this environment plus `envs`, inheriting no handle at all (std's
/// spawn hands the child every inheritable handle we hold, keeping a caller's output pipe open)
/// and outside every Windows job object containing the caller.
pub fn spawn_detached(program: &std::path::Path, args: &[&str], envs: &[(&str, &std::ffi::OsStr)]) -> Result<(), DetachError> {
    let (cmd, block) = prepare_command(program, args, envs);
    spawn_outside_job(&cmd, &block)
}

/// Start `program args` detached and inheriting no handle, falling back to running inside the
/// caller's job if breakaway is forbidden.
pub fn spawn_detached_or_in_job(program: &std::path::Path, args: &[&str], envs: &[(&str, &std::ffi::OsStr)]) -> io::Result<()> {
    let (cmd, block) = prepare_command(program, args, envs);
    match spawn_outside_job(&cmd, &block) {
        Ok(()) => Ok(()),
        Err(DetachError::Io(e)) => Err(e),
        Err(DetachError::CannotBreakAway) => {
            create_process(&cmd, &block, DETACHED_BASE)?;
            Ok(())
        }
    }
}

/// Wait up to `ms` for `handle` (a process) to be signalled; false if the time ran out.
pub fn wait(handle: Handle, ms: u32) -> bool {
    // SAFETY: the handle is live for the call.
    unsafe { WaitForMultipleObjects(1, &handle, 0, ms.min(INFINITE - 1)) == WAIT_OBJECT_0 }
}

/// A job object holding a program and everything it starts, so all of it can be stopped at once.
pub fn job() -> io::Result<Owned> {
    // SAFETY: no attributes, no name.
    let h = unsafe { CreateJobObjectW(null(), null()) };
    if h.is_null() { Err(io::Error::last_os_error()) } else { Ok(Owned(h)) }
}

/// A job object that kills every member if the runner dies, while still allowing intentional
/// breakaway (shared daemons, breakaway tests).
pub fn job_kill_on_close() -> io::Result<Owned> {
    let owned = job()?;
    let mut limits = ExtendedLimitInformation::default();
    limits.basic.limit_flags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_BREAKAWAY_OK;
    // SAFETY: `owned` is a live job handle; `limits` matches class 9.
    let ok = unsafe {
        SetInformationJobObject(
            owned.0,
            JOB_OBJECT_EXTENDED_LIMIT_INFORMATION,
            &limits,
            size_of::<ExtendedLimitInformation>() as u32,
        )
    };
    if ok == 0 { Err(io::Error::last_os_error()) } else { Ok(owned) }
}

/// Put a process started suspended into `job`, then let it run: nothing it starts escapes.
pub fn assign_and_resume(job: &Owned, process: Handle) -> io::Result<()> {
    // SAFETY: both handles are live for the calls.
    unsafe {
        if AssignProcessToJobObject(job.0, process) == 0 {
            return Err(io::Error::last_os_error());
        }
        let status = NtResumeProcess(process);
        if status < 0 {
            return Err(io::Error::other(format!("resuming the process: NTSTATUS {status:#x}")));
        }
    }
    Ok(())
}

/// Stop every process in `job`.
pub fn terminate(job: &Owned, code: u32) {
    // SAFETY: the handle is live for the call.
    unsafe { TerminateJobObject(job.0, code) };
}

/// A Windows job object with explicit breakaway and lifetime rules.
pub struct Job(Owned);

impl Job {
    /// The OS closes the job with this process, even on abrupt termination. A supervisor
    /// can go away without taking this process or its children with it.
    pub fn contain_current() -> io::Result<()> {
        let job = job_kill_on_close()?;
        // SAFETY: both the fresh job and the current process pseudo-handle are live.
        if unsafe { AssignProcessToJobObject(job.0, GetCurrentProcess()) } == 0 {
            return Err(io::Error::last_os_error());
        }
        std::mem::forget(job);
        Ok(())
    }

    pub fn new(breakaway_ok: bool, kill_on_close: bool) -> io::Result<Self> {
        let owned = job()?;
        let mut limits = ExtendedLimitInformation::default();
        if breakaway_ok {
            limits.basic.limit_flags |= JOB_OBJECT_LIMIT_BREAKAWAY_OK;
        }
        if kill_on_close {
            limits.basic.limit_flags |= JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        }
        // SAFETY: `owned` is a live job handle; `limits` matches class 9.
        let ok = unsafe {
            SetInformationJobObject(
                owned.0,
                JOB_OBJECT_EXTENDED_LIMIT_INFORMATION,
                &limits,
                size_of::<ExtendedLimitInformation>() as u32,
            )
        };
        if ok == 0 { Err(io::Error::last_os_error()) } else { Ok(Self(owned)) }
    }

    pub fn active_processes(&self) -> io::Result<u32> {
        let mut acc = BasicAccountingInformation::default();
        // SAFETY: `self.0` is a live job handle; `acc` matches class 1.
        let ok = unsafe {
            QueryInformationJobObject(
                self.0.0,
                JOB_OBJECT_BASIC_ACCOUNTING_INFORMATION,
                (&raw mut acc).cast(),
                size_of::<BasicAccountingInformation>() as u32,
                null_mut(),
            )
        };
        if ok == 0 { Err(io::Error::last_os_error()) } else { Ok(acc.active_processes) }
    }

    /// Run `cmd` assigned to every job in `jobs` (outermost first) before its first instruction.
    pub fn run_in_jobs(cmd: &mut std::process::Command, jobs: &[&Job]) -> io::Result<std::process::Output> {
        cmd.stdout(std::process::Stdio::piped()).stderr(std::process::Stdio::piped());
        Self::spawn(cmd, jobs)?.wait_with_output()
    }

    /// Assign the process before it can start any children.
    pub fn spawn(cmd: &mut std::process::Command, jobs: &[&Job]) -> io::Result<std::process::Child> {
        use std::os::windows::{io::AsRawHandle, process::CommandExt};
        let mut child = cmd.creation_flags(CREATE_SUSPENDED).spawn()?;
        let proc_handle = child.as_raw_handle();
        for j in jobs {
            // SAFETY: both handles are live for the call.
            if unsafe { AssignProcessToJobObject(j.0.0, proc_handle) } == 0 {
                let err = io::Error::last_os_error();
                let _ = child.kill();
                let _ = child.wait();
                return Err(err);
            }
        }
        // SAFETY: `proc_handle` is a live suspended child process.
        let status = unsafe { NtResumeProcess(proc_handle) };
        if status < 0 {
            let _ = child.kill();
            let _ = child.wait();
            return Err(io::Error::other(format!("resuming the process: NTSTATUS {status:#x}")));
        }
        Ok(child)
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn this_process_is_found_by_name_and_memory_is_read() {
        let exe = std::env::current_exe().unwrap();
        let name = exe.file_name().unwrap().to_str().unwrap();
        assert!(super::process_running(&["no-such-program.exe", name]));
        assert!(!super::process_running(&["no-such-program.exe"]));
        assert!(super::free_ram_gb().is_some_and(|g| g > 0.0));
    }

    #[test]
    fn arguments_are_quoted_so_the_c_runtime_splits_them_back() {
        let q = |a: &str| {
            let mut l = String::new();
            super::quote(a, &mut l);
            l
        };
        assert_eq!(q("plain"), "plain");
        assert_eq!(q(""), r#""""#);
        assert_eq!(q(r"C:\Program Files\x"), r#""C:\Program Files\x""#);
        assert_eq!(q(r"a dir\"), r#""a dir\\""#);
        assert_eq!(q(r#"say "hi""#), r#""say \"hi\"""#);
        assert_eq!(q(r#"x\"y"#), r#""x\\\"y""#);
    }
}
