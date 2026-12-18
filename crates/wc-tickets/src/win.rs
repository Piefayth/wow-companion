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
