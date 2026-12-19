//! Shared with the rustc-only bootstrap so even the first Cargo invocation is contained.
use std::{
    ffi::c_void,
    io,
    os::windows::io::{AsRawHandle, FromRawHandle, IntoRawHandle, OwnedHandle, RawHandle},
    ptr::null,
};

#[repr(C)]
#[derive(Default)]
struct Basic {
    time: [i64; 2],
    flags: u32,
    working_set: [usize; 2],
    active: u32,
    affinity: usize,
    priority: u32,
    scheduling: u32,
}

#[repr(C)]
#[derive(Default)]
pub struct Extended {
    basic: Basic,
    io: [u64; 6],
    process_memory: usize,
    job_memory: usize,
    pub peak_process_memory: usize,
    peak_job_memory: usize,
}

pub const EACH: usize = 4 << 30;
pub const TOTAL: usize = 8 << 30;
pub const BELOW_NORMAL: u32 = 0x4000;
const PRIORITY_CLASS: u32 = 0x20;
const PROCESS_MEMORY: u32 = 0x100;
const JOB_MEMORY: u32 = 0x200;
const KILL_ON_CLOSE: u32 = 0x2000;
/// Lets a child started with CREATE_BREAKAWAY_FROM_JOB leave: only the shared services (the
/// ticket broker, the compiler cache server) do, so they outlive the build that started them.
const BREAKAWAY_OK: u32 = 0x0800;
pub const EXTENDED_LIMITS: u32 = 9;

#[link(name = "kernel32")]
unsafe extern "system" {
    fn CreateJobObjectW(attributes: *const c_void, name: *const u16) -> RawHandle;
    fn SetInformationJobObject(job: RawHandle, class: u32, info: *const Extended, size: u32) -> i32;
    fn AssignProcessToJobObject(job: RawHandle, process: RawHandle) -> i32;
    fn GetCurrentProcess() -> RawHandle;
}

pub fn check(ok: i32) -> io::Result<()> {
    if ok == 0 { Err(io::Error::last_os_error()) } else { Ok(()) }
}

pub fn create(each: usize, total: Option<usize>) -> io::Result<OwnedHandle> {
    let limits = Extended {
        basic: Basic {
            flags: PROCESS_MEMORY | PRIORITY_CLASS | KILL_ON_CLOSE | BREAKAWAY_OK | if total.is_some() { JOB_MEMORY } else { 0 },
            priority: BELOW_NORMAL,
            ..Basic::default()
        },
        process_memory: each,
        job_memory: total.unwrap_or_default(),
        ..Extended::default()
    };
    // SAFETY: unnamed, non-inheritable handle, owned immediately. The buffer matches class 9.
    unsafe {
        let handle = CreateJobObjectW(null(), null());
        if handle.is_null() {
            return Err(io::Error::last_os_error());
        }
        let job = OwnedHandle::from_raw_handle(handle);
        check(SetInformationJobObject(
            handle,
            EXTENDED_LIMITS,
            &limits,
            size_of::<Extended>() as u32,
        ))?;
        Ok(job)
    }
}

pub fn assign(job: &OwnedHandle, process: RawHandle) -> io::Result<()> {
    // SAFETY: both handle owners outlive this call.
    check(unsafe { AssignProcessToJobObject(job.as_raw_handle(), process) })
}

pub fn join(total: Option<usize>) -> io::Result<()> {
    let job = create(EACH, total)?;
    // SAFETY: both handles are valid for the call. Keep the kill-on-close handle until exit.
    assign(&job, unsafe { GetCurrentProcess() })?;
    let _ = job.into_raw_handle();
    Ok(())
}
