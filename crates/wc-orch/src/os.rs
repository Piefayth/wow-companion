//! The few Windows facts the runner needs: whether a process lives, and free RAM and disk.
use std::{ffi::c_void, os::windows::ffi::OsStrExt, path::Path};

/// Below these, no new job starts.
const MIN_FREE_GB: f64 = 15.0;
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
    fn GetExitCodeProcess(process: *mut c_void, code: *mut u32) -> i32;
    fn OpenMutexW(access: u32, inherit: i32, name: *const u16) -> *mut c_void;
    fn CloseHandle(handle: *mut c_void) -> i32;
    fn TerminateProcess(process: *mut c_void, code: u32) -> i32;
}

/// End this one process, never its children (`agent::kill_tree` ends a whole tree).
pub fn kill(pid: u32) {
    const PROCESS_TERMINATE: u32 = 0x0001;
    // SAFETY: the handle is checked before use and closed once.
    unsafe {
        let h = OpenProcess(PROCESS_TERMINATE, 0, pid);
        if !h.is_null() {
            TerminateProcess(h, 1);
            CloseHandle(h);
        }
    }
}

pub fn pid_alive(pid: u32) -> bool {
    const PROCESS_QUERY_LIMITED_INFORMATION: u32 = 0x1000;
    const STILL_ACTIVE: u32 = 259;
    // SAFETY: the handle is checked before use and closed once.
    unsafe {
        let h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
        if h.is_null() {
            return false;
        }
        let mut code = 0;
        let ok = GetExitCodeProcess(h, &mut code);
        CloseHandle(h);
        ok != 0 && code == STILL_ACTIVE
    }
}

/// Whether a Windows named mutex currently exists (e.g. `"Local\\WowCompanion"`).
pub fn mutex_exists(name: &str) -> bool {
    const SYNCHRONIZE: u32 = 0x0010_0000;
    let wide: Vec<u16> = name.encode_utf16().chain(Some(0)).collect();
    // SAFETY: `wide` is NUL-terminated; the opened handle is closed before returning.
    unsafe {
        let h = OpenMutexW(SYNCHRONIZE, 0, wide.as_ptr());
        if h.is_null() {
            return false;
        }
        CloseHandle(h);
        true
    }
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

/// Why no new job may start now, if a resource is short. Checks both the pool drive and the
/// system drive (where Windows/agent state lives), plus free RAM.
pub fn resource_hold(pool: &Path) -> Option<String> {
    if let Some(gb) = free_disk_gb(pool).filter(|&gb| gb < MIN_FREE_GB) {
        return Some(format!("low disk on pool ({gb:.1} GB free)"));
    }
    let sys = std::env::var("SYSTEMDRIVE").unwrap_or_else(|_| "C:".into());
    let sys_root = format!("{}\\", sys.trim_end_matches(['\\', '/']));
    if let Some(gb) = free_disk_gb(Path::new(&sys_root)).filter(|&gb| gb < MIN_SYSTEM_FREE_GB) {
        return Some(format!("low disk on {sys} ({gb:.1} GB free)"));
    }
    free_ram_gb().filter(|&gb| gb < MIN_FREE_RAM_GB).map(|gb| format!("low RAM ({gb:.1} GB free)"))
}

#[cfg(test)]
mod tests {
    #[test]
    fn this_process_is_alive_and_readings_exist() {
        assert!(super::pid_alive(std::process::id()));
        assert!(!super::pid_alive(u32::MAX - 1));
        assert!(super::free_ram_gb().is_some_and(|g| g > 0.0));
        assert!(super::free_disk_gb(&std::env::temp_dir()).is_some());
    }

    #[test]
    fn mutex_exists_tracks_named_mutex_lifetime() {
        #[link(name = "kernel32")]
        unsafe extern "system" {
            fn CreateMutexW(attrs: *const std::ffi::c_void, initial: i32, name: *const u16) -> *mut std::ffi::c_void;
        }
        let name = format!(r"Local\wc-orch-test-mutex-{}", std::process::id());
        assert!(!super::mutex_exists(&name));
        let wide: Vec<u16> = name.encode_utf16().chain(Some(0)).collect();
        let h = unsafe { CreateMutexW(std::ptr::null(), 0, wide.as_ptr()) };
        assert!(!h.is_null());
        assert!(super::mutex_exists(&name));
        unsafe { super::CloseHandle(h) };
        assert!(!super::mutex_exists(&name));
    }

    /// The stack stops its runner this way, and the jobs the runner started live on.
    #[test]
    fn kill_ends_one_process_and_spares_its_children() {
        use std::io::BufRead;
        let mut parent = std::process::Command::new("powershell")
            .args(["-NoProfile", "-Command", "$p = Start-Process cmd -ArgumentList '/C','ping -n 30 127.0.0.1 >NUL' -WindowStyle Hidden -PassThru; $p.Id; Start-Sleep 30"])
            .stdout(std::process::Stdio::piped())
            .spawn()
            .unwrap();
        let mut line = String::new();
        std::io::BufReader::new(parent.stdout.take().unwrap()).read_line(&mut line).unwrap();
        let child: u32 = line.trim().parse().unwrap();
        super::kill(parent.id());
        parent.wait().unwrap();
        let survived = super::pid_alive(child);
        crate::agent::kill_tree(child);
        assert!(survived);
    }
}
