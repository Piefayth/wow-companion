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
    fn QueryInformationJobObject(job: Handle, class: u32, info: *mut ExtendedLimitInformation, size: u32, ret: *mut u32) -> i32;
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

pub fn set(ev: &Owned) {
    // SAFETY: a live event handle.
    unsafe { SetEvent(ev.0) };
}

/// Index of the first signalled handle.
pub fn wait_any(handles: &[Handle]) -> usize {
    // SAFETY: every handle is live for the call.
    let r = unsafe { WaitForMultipleObjects(handles.len() as u32, handles.as_ptr(), 0, INFINITE) };
    (r - WAIT_OBJECT_0) as usize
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

/// A named semaphore holding `tokens`, as a jobserver for one child process tree.
pub fn semaphore(name: &str, tokens: u32) -> io::Result<Owned> {
    // SAFETY: a new named semaphore; max is at least 1 as Windows requires.
    let h = unsafe { CreateSemaphoreW(null(), tokens as i32, tokens.max(1) as i32, wide(name).as_ptr()) };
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
    // SAFETY: the snapshot is checked, closed by `Owned`, and walked with a sized entry.
    unsafe {
        let snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
        if snap == INVALID || snap.is_null() {
            return false;
        }
        let snap = Owned(snap);
        let mut e: ProcessEntry = std::mem::zeroed();
        e.size = size_of::<ProcessEntry>() as u32;
        let mut more = Process32FirstW(snap.0, &mut e) != 0;
        while more {
            let len = e.exe.iter().position(|&c| c == 0).unwrap_or(e.exe.len());
            let exe = String::from_utf16_lossy(&e.exe[..len]);
            if names.iter().any(|n| exe.eq_ignore_ascii_case(n)) {
                return true;
            }
            more = Process32NextW(snap.0, &mut e) != 0;
        }
        false
    }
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
const DETACHED_PROCESS: u32 = 0x0000_0008;
const CREATE_NEW_PROCESS_GROUP: u32 = 0x0000_0200;
const CREATE_UNICODE_ENVIRONMENT: u32 = 0x0000_0400;
const CREATE_BREAKAWAY_FROM_JOB: u32 = 0x0100_0000;
const ERROR_ACCESS_DENIED: i32 = 5;
const JOB_OBJECT_EXTENDED_LIMIT_INFORMATION: u32 = 9;
const JOB_OBJECT_LIMIT_BREAKAWAY_OK: u32 = 0x0800;
const JOB_OBJECT_LIMIT_SILENT_BREAKAWAY_OK: u32 = 0x1000;

/// Where a detached child landed relative to the caller's Windows job object(s).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Detached {
    /// The child is not associated with any job object.
    OutsideJob,
    /// The child stayed inside a caller job object that forbids breakaway.
    InCallerJob,
}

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
            &mut info,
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

/// Start `program args` with this environment plus `envs`, inheriting no handle at all: std's
/// spawn hands the child every inheritable handle we hold, and a process that outlives us
/// holding our caller's output pipe keeps that caller reading forever.
///
/// When `require_breakaway` is true, the child must not remain in any job object (neither the
/// immediate job nor an outer nested job); if breakaway is forbidden, the child is never run and
/// `DetachError::CannotBreakAway` is returned. When false, staying in the caller's job is allowed
/// and reported as `Detached::InCallerJob`.
fn spawn_detached_inner(
    program: &std::path::Path,
    args: &[&str],
    envs: &[(&str, &std::ffi::OsStr)],
    require_breakaway: bool,
) -> Result<Detached, DetachError> {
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
    let si = StartupInfo { cb: size_of::<StartupInfo>() as u32, rest: [0; 12] };
    let base = DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_UNICODE_ENVIRONMENT;

    // Start suspended with CREATE_BREAKAWAY_FROM_JOB so we can verify via IsProcessInJob that
    // the child did not stay trapped inside an outer nested job that forbids breakaway.
    let mut cmd_try = cmd.clone();
    let mut pi = ProcessInformation { process: null_mut(), thread: null_mut(), pid: 0, tid: 0 };
    // SAFETY: every pointer is to a live, NUL-terminated buffer or zeroed struct of the right size.
    let ok = unsafe {
        CreateProcessW(
            null(),
            cmd_try.as_mut_ptr(),
            null(),
            null(),
            0,
            base | CREATE_BREAKAWAY_FROM_JOB | CREATE_SUSPENDED,
            block.as_ptr(),
            null(),
            &si,
            &mut pi,
        )
    };
    if ok != 0 {
        let (process, thread) = (Owned(pi.process), Owned(pi.thread));
        let abort = |p: &Owned| {
            // SAFETY: process is live and still suspended; wait until its image is unmapped so
            // callers (e.g. `wc-orch up`) can immediately delete a staged executable.
            unsafe { TerminateProcess(p.0, 1) };
            let _ = wait(p.0, 5_000);
        };
        let in_job = match process_in_job(process.0) {
            Ok(v) => v,
            Err(e) => {
                abort(&process);
                return Err(DetachError::Io(e));
            }
        };
        if in_job && require_breakaway {
            abort(&process);
            return Err(DetachError::CannotBreakAway);
        }
        // SAFETY: primary thread of a suspended process we just created.
        if unsafe { ResumeThread(thread.0) } == u32::MAX {
            let err = io::Error::last_os_error();
            abort(&process);
            return Err(DetachError::Io(err));
        }
        return Ok(if in_job { Detached::InCallerJob } else { Detached::OutsideJob });
    }

    let err = io::Error::last_os_error();
    let breakaway_denied = err.raw_os_error() == Some(ERROR_ACCESS_DENIED) && caller_job_forbids_breakaway();
    if !breakaway_denied {
        return Err(DetachError::Io(err));
    }
    if require_breakaway {
        return Err(DetachError::CannotBreakAway);
    }

    let mut cmd_fallback = cmd;
    let mut pi = ProcessInformation { process: null_mut(), thread: null_mut(), pid: 0, tid: 0 };
    // SAFETY: every pointer is to a live, NUL-terminated buffer or zeroed struct of the right size.
    if unsafe { CreateProcessW(null(), cmd_fallback.as_mut_ptr(), null(), null(), 0, base, block.as_ptr(), null(), &si, &mut pi) } != 0 {
        drop((Owned(pi.process), Owned(pi.thread)));
        return Ok(Detached::InCallerJob);
    }
    Err(DetachError::Io(io::Error::last_os_error()))
}

/// Start `program args` detached and outside every Windows job object containing the caller.
pub fn spawn_detached(program: &std::path::Path, args: &[&str], envs: &[(&str, &std::ffi::OsStr)]) -> Result<(), DetachError> {
    spawn_detached_inner(program, args, envs, true).map(|_| ())
}

/// Start `program args` detached, falling back to running inside the caller's job if breakaway is
/// forbidden, and reporting whether it left or stayed in the job.
pub fn spawn_detached_or_in_job(program: &std::path::Path, args: &[&str], envs: &[(&str, &std::ffi::OsStr)]) -> io::Result<Detached> {
    match spawn_detached_inner(program, args, envs, false) {
        Ok(d) => Ok(d),
        Err(DetachError::Io(e)) => Err(e),
        Err(DetachError::CannotBreakAway) => unreachable!("require_breakaway is false"),
    }
}

/// Wait up to `ms` for `handle` (a process) to be signalled; false if the time ran out.
pub fn wait(handle: Handle, ms: u32) -> bool {
    // SAFETY: the handle is live for the call.
    unsafe { WaitForMultipleObjects(1, &handle, 0, ms.min(INFINITE - 1)) == WAIT_OBJECT_0 }
}

/// A job object holding a program and everything it starts, so all of it can be stopped at once
/// on overtime. Allows `CREATE_BREAKAWAY_FROM_JOB` so detached services (the ticket broker,
/// sccache, or `wc-orch up` in tests) can leave while ordinary children stay in the job.
pub fn job() -> io::Result<Owned> {
    let mut limits = ExtendedLimitInformation::default();
    limits.basic.limit_flags = JOB_OBJECT_LIMIT_BREAKAWAY_OK;
    // SAFETY: no attributes, no name; `limits` matches class 9.
    let h = unsafe { CreateJobObjectW(null(), null()) };
    if h.is_null() {
        return Err(io::Error::last_os_error());
    }
    let owned = Owned(h);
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

/// Put a process started suspended into `job`, then let it run.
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
