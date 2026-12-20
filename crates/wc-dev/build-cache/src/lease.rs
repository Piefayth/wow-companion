//! Shared by the rustc-only bootstrap, wc-dev and the exclusive cache writer.
use std::{
    fs::File,
    io,
    os::windows::{fs::OpenOptionsExt, io::{AsRawHandle, IntoRawHandle, RawHandle}},
    path::Path,
};

#[repr(C)]
#[derive(Default)]
struct Overlapped {
    internal: [usize; 2],
    offset: [u32; 2],
    event: usize,
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn LockFileEx(file: RawHandle, flags: u32, reserved: u32, low: u32, high: u32, offset: *mut Overlapped) -> i32;
}

/// The linked worktree's pointer survives git clean and exists before any target.
/// Lock one byte beyond EOF so Git can still read the entire pointer.
pub(super) fn lock(root: &Path, flags: u32) -> io::Result<File> {
    let file = File::options().read(true)
        .share_mode(1) // FILE_SHARE_READ
        .custom_flags(0x00200000) // FILE_FLAG_OPEN_REPARSE_POINT
        .open(root.join(".git"))?;
    let mut offset = Overlapped { offset: [0, 1], ..Default::default() };
    // SAFETY: the handle is synchronous and the OVERLAPPED lives through the call.
    if unsafe { LockFileEx(file.as_raw_handle(), flags, 0, 1, 0, &mut offset) } == 0 {
        let error = io::Error::last_os_error();
        const ERROR_LOCK_VIOLATION: i32 = 33;
        if error.raw_os_error() == Some(ERROR_LOCK_VIOLATION) {
            return Err(io::Error::new(io::ErrorKind::WouldBlock, error));
        }
        return Err(error);
    }
    Ok(file)
}

pub fn build(root: &Path) -> io::Result<File> {
    lock(root, 0)
}

/// Keep the lease for the lifetime of the kill-on-close job owner, including process::exit.
pub fn pin(path: &Path) -> io::Result<()> {
    let path = std::path::absolute(path)?;
    if let Some(root) = path.ancestors().find(|p| p.join(".git").is_file()) {
        let _ = build(root)?.into_raw_handle();
    }
    Ok(())
}
