//! The Win32 calls tickets need: byte-range file locks (which Windows takes back from a process
//! however it ends), events, the private semaphores Cargo-era tools read as their jobserver, and
//! jobs.
#![allow(non_snake_case)]
use std::{
    ffi::c_void,
    io,
    os::windows::ffi::OsStrExt,
    ptr::{null, null_mut},
};

pub type Handle = *mut c_void;
const INVALID: Handle = -1isize as Handle;

const FILE_FLAG_OVERLAPPED: u32 = 0x4000_0000;
const LOCKFILE_FAIL_IMMEDIATELY: u32 = 1;
const LOCKFILE_EXCLUSIVE_LOCK: u32 = 2;
const ERROR_HANDLE_EOF: i32 = 38;
const ERROR_LOCK_VIOLATION: i32 = 33;
const ERROR_IO_PENDING: i32 = 997;
const STATUS_PENDING: usize = 0x103;
const WAIT_OBJECT_0: u32 = 0;
pub const INFINITE: u32 = u32::MAX;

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
    fn ReadFile(h: Handle, buf: *mut u8, len: u32, read: *mut u32, ov: *mut Overlapped) -> i32;
    fn WriteFile(h: Handle, buf: *const u8, len: u32, written: *mut u32, ov: *mut Overlapped) -> i32;
    fn GetOverlappedResult(h: Handle, ov: *mut Overlapped, n: *mut u32, wait: i32) -> i32;
    fn CancelIoEx(h: Handle, ov: *const Overlapped) -> i32;
    fn CreateEventW(sa: *const c_void, manual: i32, initial: i32, name: *const u16) -> Handle;
    fn SetEvent(h: Handle) -> i32;
    fn ResetEvent(h: Handle) -> i32;
    fn LockFileEx(h: Handle, flags: u32, reserved: u32, len: u32, len_high: u32, ov: *mut Overlapped) -> i32;
    fn UnlockFileEx(h: Handle, reserved: u32, len: u32, len_high: u32, ov: *mut Overlapped) -> i32;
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

pub fn reset(ev: &Owned) {
    // SAFETY: a live event handle.
    unsafe { ResetEvent(ev.0) };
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

/// An open file whose byte ranges are locked and waited on. Its locks are its own, even against
/// another opening in this process, and go with it: closing it, or the process ending in any way,
/// gives them all back. The ranges may lie past the file's end.
pub struct LockFile(Owned);

/// A range of bytes: its first, and how many.
pub type Range = (u64, u64);

fn overlapped(at: u64, event: Handle) -> Overlapped {
    Overlapped { internal: 0, internal_high: 0, offset: at as u32, offset_high: (at >> 32) as u32, event }
}

impl LockFile {
    pub fn open(path: &std::path::Path) -> io::Result<Self> {
        use std::os::windows::{fs::OpenOptionsExt, io::IntoRawHandle};
        let file = std::fs::OpenOptions::new()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .custom_flags(FILE_FLAG_OVERLAPPED)
            .open(path)?;
        Ok(Self(Owned(file.into_raw_handle())))
    }

    /// Wait out an operation started with `ov`; the bytes it moved.
    fn finish(&self, started: i32, ov: &mut Overlapped) -> io::Result<u32> {
        if started == 0 {
            let e = io::Error::last_os_error();
            if e.raw_os_error() != Some(ERROR_IO_PENDING) {
                return Err(e);
            }
        }
        let mut n = 0;
        // SAFETY: the operation was started on this file with this OVERLAPPED and its own event.
        if unsafe { GetOverlappedResult(self.0.0, ov, &mut n, 1) } == 0 { Err(io::Error::last_os_error()) } else { Ok(n) }
    }

    fn start(&self, flags: u32, len: u64, ov: &mut Overlapped) -> i32 {
        // SAFETY: a live file; every caller keeps `ov` in place until the operation has ended.
        unsafe { LockFileEx(self.0.0, flags, 0, len as u32, (len >> 32) as u32, ov) }
    }

    /// Hold the byte at `at` alone, waiting until nobody else has it.
    pub fn lock(&self, at: u64) -> io::Result<()> {
        let done = event()?;
        let mut ov = overlapped(at, done.0);
        let started = self.start(LOCKFILE_EXCLUSIVE_LOCK, 1, &mut ov);
        self.finish(started, &mut ov).map(drop)
    }

    pub fn unlock(&self, (at, len): Range) {
        let mut ov = overlapped(at, null_mut());
        // SAFETY: a live file; unlocking completes before it returns.
        unsafe { UnlockFileEx(self.0.0, 0, len as u32, (len >> 32) as u32, &mut ov) };
    }

    /// Whether anyone holds a byte of `range` now.
    pub fn held(&self, range: Range) -> io::Result<bool> {
        let done = event()?;
        let mut ov = overlapped(range.0, done.0);
        let started = self.start(LOCKFILE_FAIL_IMMEDIATELY, range.1, &mut ov);
        match self.finish(started, &mut ov) {
            Ok(_) => {
                self.unlock(range);
                Ok(false)
            }
            Err(e) if e.raw_os_error() == Some(ERROR_LOCK_VIOLATION) => Ok(true),
            Err(e) => Err(e),
        }
    }

    /// Watch `range` if anyone holds a byte of it now; `None` if nobody does. `cleared` is set
    /// once the whole range is free.
    pub fn watch(&self, range: Range, cleared: &Owned) -> io::Result<Option<Watch<'_>>> {
        let mut ov = Box::new(overlapped(range.0, cleared.0));
        let waits = self.start(0, range.1, &mut ov) == 0;
        if waits {
            let e = io::Error::last_os_error();
            if e.raw_os_error() != Some(ERROR_IO_PENDING) {
                return Err(e);
            }
        }
        // A lock granted at once goes back as `watch` is dropped here.
        let watch = Watch { file: self, range, ov };
        Ok(waits.then_some(watch))
    }

    /// The bytes at `at`; those past the file's end stay as they are in `buf`.
    pub fn read(&self, at: u64, buf: &mut [u8]) -> io::Result<()> {
        let done = event()?;
        let mut ov = overlapped(at, done.0);
        // SAFETY: `buf` and `ov` outlive the read, which `finish` waits out.
        let started = unsafe { ReadFile(self.0.0, buf.as_mut_ptr(), buf.len() as u32, null_mut(), &mut ov) };
        match self.finish(started, &mut ov) {
            Err(e) if e.raw_os_error() != Some(ERROR_HANDLE_EOF) => Err(e),
            _ => Ok(()),
        }
    }

    pub fn write(&self, at: u64, buf: &[u8]) -> io::Result<()> {
        let done = event()?;
        let mut ov = overlapped(at, done.0);
        // SAFETY: `buf` and `ov` outlive the write, which `finish` waits out.
        let started = unsafe { WriteFile(self.0.0, buf.as_ptr(), buf.len() as u32, null_mut(), &mut ov) };
        self.finish(started, &mut ov).map(drop)
    }
}

/// A shared lock asked for on a range somebody holds, granted once it is free. Dropping it takes
/// the request, or the lock it became, back.
pub struct Watch<'a> {
    file: &'a LockFile,
    range: Range,
    ov: Box<Overlapped>,
}

impl Watch<'_> {
    pub fn cleared(&self) -> bool {
        // SAFETY: Windows writes the status when the request ends, so it is read as volatile.
        unsafe { (&raw const self.ov.internal).read_volatile() != STATUS_PENDING }
    }
}

impl Drop for Watch<'_> {
    fn drop(&mut self) {
        // SAFETY: cancels only this request, on the file it was made on.
        unsafe { CancelIoEx(self.file.0.0, &*self.ov) };
        // Watches share an event, so only this request's own status says that it has ended.
        while !self.cleared() {
            std::thread::yield_now();
        }
        if self.ov.internal == 0 {
            self.file.unlock(self.range);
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

/// One token of a semaphore, given back when dropped, also by a thread that panics.
pub struct Token<'a>(&'a Owned);

impl<'a> Token<'a> {
    /// Wait for a token; `None` once `cancel` is set.
    pub fn take(sem: &'a Owned, cancel: &Owned) -> Option<Self> {
        (wait_any(&[sem.0, cancel.0]) == 0).then_some(Self(sem))
    }
}

impl Drop for Token<'_> {
    fn drop(&mut self) {
        give(self.0, 1);
    }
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
