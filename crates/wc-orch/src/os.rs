//! Windows process identity, exit confirmation and resource readings.
use serde::{Deserialize, Serialize};
use std::{
    ffi::c_void, io,
    os::windows::{ffi::OsStrExt, io::{AsRawHandle, FromRawHandle, OwnedHandle}},
    path::Path, process::Child,
};

/// Below these, no new job starts.
const MIN_POOL_GIB: f64 = 15.0;
const MIN_SYSTEM_FREE_GB: f64 = 5.0;
const MIN_FREE_RAM_GB: f64 = 4.0;
const GB: f64 = 1024.0 * 1024.0 * 1024.0;

#[repr(C)]
struct MemoryStatusEx {
    length: u32,
    load: u32,
    total_phys: u64,
    avail_phys: u64,
    rest: [u64; 5],
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn GlobalMemoryStatusEx(buf: *mut MemoryStatusEx) -> i32;
    fn GetDiskFreeSpaceExW(dir: *const u16, avail: *mut u64, total: *mut u64, free: *mut u64) -> i32;
    fn OpenProcess(access: u32, inherit: i32, pid: u32) -> *mut c_void;
    fn GetCurrentProcess() -> *mut c_void;
    fn GetProcessTimes(process: *mut c_void, created: *mut u64, exit: *mut u64, kernel: *mut u64, user: *mut u64) -> i32;
    fn WaitForSingleObject(process: *mut c_void, milliseconds: u32) -> u32;
    fn TerminateProcess(process: *mut c_void, code: u32) -> i32;
}

/// A PID can be reused. Only the same process object may be waited on or stopped.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct Process {
    pid: u32,
    created: u64,
}

impl Process {
    fn identify(pid: u32, handle: *mut c_void) -> io::Result<Self> {
        let (mut created, mut exit, mut kernel, mut user) = (0, 0, 0, 0);
        // SAFETY: each FILETIME is two DWORDs and the caller holds the process handle.
        if unsafe { GetProcessTimes(handle, &mut created, &mut exit, &mut kernel, &mut user) } == 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(Self { pid, created })
    }

    pub fn current() -> io::Result<Self> {
        // SAFETY: the pseudo-handle is valid throughout this call.
        Self::identify(std::process::id(), unsafe { GetCurrentProcess() })
    }

    pub fn child(child: &Child) -> io::Result<Self> {
        Self::identify(child.id(), child.as_raw_handle())
    }

    pub fn pid(self) -> u32 {
        self.pid
    }

    fn open(self, access: u32) -> io::Result<Option<OwnedHandle>> {
        const QUERY_AND_WAIT: u32 = 0x1000 | 0x0010_0000;
        const ERROR_INVALID_PARAMETER: i32 = 87;
        // SAFETY: transfer the non-null result into exactly one owner.
        let raw = unsafe { OpenProcess(QUERY_AND_WAIT | access, 0, self.pid) };
        if raw.is_null() {
            let e = io::Error::last_os_error();
            // Our children grant query and wait access. Protected processes can reuse their PIDs.
            if e.raw_os_error() == Some(ERROR_INVALID_PARAMETER)
                || (access == 0 && e.kind() == io::ErrorKind::PermissionDenied)
            {
                return Ok(None);
            }
            return Err(e);
        }
        let handle = unsafe { OwnedHandle::from_raw_handle(raw) };
        Ok((Self::identify(self.pid, raw)? == self).then_some(handle))
    }

    pub fn alive(self) -> io::Result<bool> {
        match self.open(0)? {
            None => Ok(false),
            Some(handle) => Ok(!exited(&handle, 0)?),
        }
    }

    pub fn stop(self) -> io::Result<()> {
        const PROCESS_TERMINATE: u32 = 1;
        let handle = match self.open(PROCESS_TERMINATE) {
            Ok(Some(handle)) => handle,
            Ok(None) => return Ok(()),
            // Denial of terminate alone never releases a verified live owner.
            Err(e) if e.kind() == io::ErrorKind::PermissionDenied && !self.alive()? => return Ok(()),
            Err(e) => return Err(e),
        };
        if self.pid == std::process::id() {
            return Err(io::Error::other("refusing to terminate the calling process"));
        }
        terminate(&handle)
    }
}

pub(crate) fn exited(handle: &impl AsRawHandle, ms: u32) -> io::Result<bool> {
    // SAFETY: the owner keeps the process handle open throughout the wait.
    match unsafe { WaitForSingleObject(handle.as_raw_handle(), ms) } {
        0 => Ok(true),
        258 => Ok(false),
        _ => Err(io::Error::last_os_error()),
    }
}

pub(crate) fn terminate(handle: &impl AsRawHandle) -> io::Result<()> {
    // SAFETY: use the same live handle for termination and confirmation, including an exit race.
    if unsafe { TerminateProcess(handle.as_raw_handle(), 1) } == 0 {
        let e = io::Error::last_os_error();
        return if exited(handle, 0)? { Ok(()) } else { Err(e) };
    }
    if !exited(handle, 5000)? {
        return Err(io::Error::new(io::ErrorKind::TimedOut, "process exit not confirmed"));
    }
    Ok(())
}

pub fn free_ram_gb() -> Option<f64> {
    let mut m = MemoryStatusEx { length: size_of::<MemoryStatusEx>() as u32, load: 0, total_phys: 0, avail_phys: 0, rest: [0; 5] };
    // SAFETY: `m` is a correctly sized MEMORYSTATUSEX with its length set.
    (unsafe { GlobalMemoryStatusEx(&mut m) } != 0).then(|| m.avail_phys as f64 / GB)
}

pub fn free_disk_gb(path: &Path) -> Option<f64> {
    let probe = path.ancestors().find(|p| p.exists())?;
    let wide: Vec<u16> = probe.as_os_str().encode_wide().chain(Some(0)).collect();
    let mut avail = 0;
    // SAFETY: `wide` is NUL-terminated; the optional outputs may be null.
    let ok = unsafe { GetDiskFreeSpaceExW(wide.as_ptr(), &mut avail, std::ptr::null_mut(), std::ptr::null_mut()) };
    (ok != 0).then(|| avail as f64 / GB)
}

pub enum Hold {
    Pool(f64),
    Other(String),
}

impl Hold {
    pub fn reason(self) -> String {
        match self {
            Self::Pool(free) => {
                let needed = ((MIN_POOL_GIB - free) * 1024.).ceil();
                format!("low disk on pool ({free:.2} GiB free, need {needed} MiB more to resume)")
            }
            Self::Other(reason) => reason,
        }
    }
}

/// Only a shortage on the pool volume calls for evicting builds.
pub fn resource_hold(pool: &Path) -> Option<Hold> {
    if let Some(gb) = free_disk_gb(pool).filter(|&gb| gb < MIN_POOL_GIB) {
        return Some(Hold::Pool(gb));
    }
    let sys = std::env::var("SYSTEMDRIVE").unwrap_or_else(|_| "C:".into());
    let sys_root = format!("{}\\", sys.trim_end_matches(['\\', '/']));
    if let Some(gb) = free_disk_gb(Path::new(&sys_root)).filter(|&gb| gb < MIN_SYSTEM_FREE_GB) {
        return Some(Hold::Other(format!("low disk on {sys} ({gb:.1} GiB free)")));
    }
    free_ram_gb().filter(|&gb| gb < MIN_FREE_RAM_GB).map(|gb| Hold::Other(format!("low RAM ({gb:.1} GiB free)")))
}

#[cfg(test)]
mod tests {
    #[test]
    fn pool_cleanup_shows_the_remaining_shortfall() {
        let reason = super::Hold::Pool(super::MIN_POOL_GIB - 0.5).reason();
        assert!(reason.contains("512 MiB more"), "{reason}");
    }

    #[test]
    fn this_process_is_alive_and_readings_exist() {
        let me = super::Process::current().unwrap();
        assert!(me.alive().unwrap());
        assert!(!super::Process { created: me.created + 1, ..me }.alive().unwrap());
        assert!(super::free_ram_gb().is_some_and(|g| g > 0.0));
        assert!(super::free_disk_gb(&std::env::temp_dir()).is_some());
    }

    /// The stack stops its runner this way, and the jobs the runner started live on.
    #[test]
    fn kill_ends_one_process_and_spares_its_children() {
        use std::io::BufRead;
        let mut parent = std::process::Command::new("powershell")
            .args(["-NoProfile", "-Command", r#"
                $p = Start-Process ping -ArgumentList '-n','30','127.0.0.1' -WindowStyle Hidden -PassThru
                @{pid=$p.Id; created=$p.StartTime.ToFileTimeUtc()} | ConvertTo-Json -Compress
                Start-Sleep 30
            "#])
            .stdout(std::process::Stdio::piped())
            .spawn()
            .unwrap();
        let mut line = String::new();
        std::io::BufReader::new(parent.stdout.take().unwrap()).read_line(&mut line).unwrap();
        let child: super::Process = serde_json::from_str(&line).unwrap();
        super::Process::child(&parent).unwrap().stop().unwrap();
        assert!(!parent.wait().unwrap().success());
        assert!(child.alive().unwrap());
        child.stop().unwrap();
        assert!(!child.alive().unwrap());
    }
}
