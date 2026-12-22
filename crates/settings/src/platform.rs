//! What the companion needs from the operating system, in one place: named
//! locks that die with their process (one companion, one watcher), counting a
//! program's processes (is the game up, are two clients running), hiding a
//! child's window, opening a file, finding a program on PATH, starting with
//! the user's session, and holding a process tree to memory limits (`Contained`).
//!
//! Windows is implemented; anything else answers "not supported yet" (or none,
//! for questions) rather than scattering platform checks through the callers,
//! so a macOS version (WoW runs on both) can fill this file in.

use std::{
    ffi::OsStr,
    io,
    path::{Path, PathBuf},
    process::Command,
};

/// Win32 ERROR_SHARING_VIOLATION and ERROR_LOCK_VIOLATION are temporary
/// file conflicts. PermissionDenied alone can also mean a permanent ACL.
pub fn transient(error: &io::Error) -> bool {
    use io::ErrorKind::{Interrupted, TimedOut, WouldBlock};
    matches!(error.kind(), Interrupted | TimedOut | WouldBlock)
        || cfg!(windows) && matches!(error.raw_os_error(), Some(32 | 33))
}

/// Share the bell writer's file contention budget with Link save reads.
pub fn wait_for_file(error: &io::Error, start: std::time::Instant) -> bool {
    use std::time::Duration;
    if !transient(error) || start.elapsed() >= Duration::from_secs(3) { return false }
    std::thread::sleep(Duration::from_millis(25));
    true
}

pub(crate) fn replace(part: &Path, path: &Path) -> io::Result<()> {
    let result = std::fs::rename(part, path);
    #[cfg(windows)]
    let result = result.map_err(|err| replacement_error(path, err));
    result
}

#[cfg(windows)]
const DELETE: u32 = 0x0001_0000;

#[cfg(windows)]
fn replacement_error(path: &Path, err: io::Error) -> io::Error {
    use std::os::windows::fs::OpenOptionsExt;
    const ERROR_ACCESS_DENIED: i32 = 5;
    const FILE_WRITE_DATA: u32 = 2;
    if err.raw_os_error() != Some(ERROR_ACCESS_DENIED) { return err }

    // DELETE alone opens read-only files. If the destination is writable
    // or gone, let the caller revalidate before trying to publish again.
    match std::fs::File::options().access_mode(FILE_WRITE_DATA | DELETE).share_mode(0).open(path) {
        Err(e) if e.kind() != io::ErrorKind::NotFound => e,
        _ => io::Error::new(io::ErrorKind::WouldBlock, err),
    }
}

/// A named mutex belongs to the thread that acquired it.
pub struct Lock {
    handle: isize,
    owner: std::marker::PhantomData<*mut ()>,
}

impl Drop for Lock {
    fn drop(&mut self) {
        imp::release(self.handle);
    }
}

/// A running process, held open: whether it still runs and when it started are
/// asked of its handle, in microseconds, where finding it walks every process
/// on the machine (about 50 ms).
pub struct Process {
    pub pid: u32,
    handle: isize,
    started: u64,
}

impl Process {
    pub fn matching(image: &str) -> io::Result<Vec<u32>> {
        imp::pids(image)
    }

    pub fn executable(&self) -> io::Result<PathBuf> {
        imp::executable(self.handle)
    }

    /// The oldest running process with this image name (e.g. "Wow.exe").
    pub fn find(image: &str) -> Option<Process> {
        imp::find(image)
    }

    /// The process with this id, if it still runs (or has exited but is still
    /// known); `started` tells it from a later process given the same id.
    pub fn open(pid: u32) -> Option<Process> {
        imp::open_process(pid)
    }

    /// Whether it still runs.
    pub fn running(&self) -> bool {
        imp::running(self.handle)
    }

    /// Wait for this process to exit and return its full exit code.
    pub fn wait(&self) -> io::Result<u32> {
        imp::wait(self.handle, None)
    }

    /// Read the exit code without blocking. None while running or unreadable.
    pub fn exit_code(&self) -> Option<u32> {
        imp::wait(self.handle, Some(std::time::Duration::ZERO)).ok()
    }

    /// When it started: an opaque, exact timestamp, equal for the same process
    /// and different for a new one.
    pub fn started(&self) -> u64 {
        self.started
    }

    /// When it started, as the clock (the creation FILETIME: 100 ns since 1601).
    pub fn started_at(&self) -> std::time::SystemTime {
        const UNIX_IN_FILETIME: u64 = 116_444_736_000_000_000;
        std::time::UNIX_EPOCH + std::time::Duration::from_nanos(self.started.saturating_sub(UNIX_IN_FILETIME).saturating_mul(100))
    }
}

impl Drop for Process {
    fn drop(&mut self) {
        imp::close(self.handle);
    }
}

#[cfg(windows)]
mod imp {
    use super::{Lock, Process};
    use std::{ffi::c_void, io, os::windows::process::CommandExt, path::Path, process::Command};

    const SYNCHRONIZE: u32 = 0x0010_0000;
    const WAIT_OBJECT_0: u32 = 0;
    const WAIT_TIMEOUT: u32 = 0x102;
    const WAIT_ABANDONED: u32 = 0x80;
    const TH32CS_SNAPPROCESS: u32 = 2;
    pub(super) const NO_WINDOW: u32 = 0x0800_0000;
    const RUN_KEY: &str = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Run";
    const RUN_VALUE: &str = "WowCompanion";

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

    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn CreateMutexW(attributes: *const c_void, initial_owner: i32, name: *const u16) -> isize;
        fn ReleaseMutex(handle: isize) -> i32;
        fn OpenMutexW(access: u32, inherit: i32, name: *const u16) -> isize;
        fn WaitForSingleObject(handle: isize, millis: u32) -> u32;
        fn CloseHandle(handle: isize) -> i32;
        fn CreateToolhelp32Snapshot(flags: u32, pid: u32) -> isize;
        fn Process32FirstW(snapshot: isize, entry: *mut ProcessEntry) -> i32;
        fn Process32NextW(snapshot: isize, entry: *mut ProcessEntry) -> i32;
        fn OpenProcess(access: u32, inherit: i32, pid: u32) -> isize;
        fn QueryFullProcessImageNameW(process: isize, flags: u32, name: *mut u16, len: *mut u32) -> i32;
        fn GetProcessTimes(process: isize, creation: *mut u64, exit: *mut u64, kernel: *mut u64, user: *mut u64) -> i32;
        fn GetExitCodeProcess(process: isize, code: *mut u32) -> i32;
    }

    const PROCESS_QUERY_LIMITED_INFORMATION: u32 = 0x1000;

    pub fn executable(handle: isize) -> io::Result<std::path::PathBuf> {
        use std::os::windows::ffi::OsStringExt;
        let mut buf = vec![0; 32768];
        let mut len = buf.len() as u32;
        // SAFETY: the caller holds the process and len is the writable buffer capacity.
        if unsafe { QueryFullProcessImageNameW(handle, 0, buf.as_mut_ptr(), &mut len) } == 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(std::ffi::OsString::from_wide(&buf[..len as usize]).into())
    }

    pub fn pids(image: &str) -> io::Result<Vec<u32>> {
        let mut found = Vec::new();
        // SAFETY: a process snapshot walked with a sized entry, then closed
        unsafe {
            let snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
            if snapshot == -1 || snapshot == 0 {
                return Err(io::Error::last_os_error());
            }
            let mut entry: ProcessEntry = std::mem::zeroed();
            entry.size = std::mem::size_of::<ProcessEntry>() as u32;
            let mut more = Process32FirstW(snapshot, &mut entry) != 0;
            while more {
                let len = entry.exe.iter().position(|&c| c == 0).unwrap_or(entry.exe.len());
                if String::from_utf16_lossy(&entry.exe[..len]).eq_ignore_ascii_case(image) {
                    found.push(entry.pid);
                }
                more = Process32NextW(snapshot, &mut entry) != 0;
            }
            let end = io::Error::last_os_error();
            CloseHandle(snapshot);
            if end.raw_os_error() != Some(18) { return Err(end) } // ERROR_NO_MORE_FILES
        }
        Ok(found)
    }

    /// The started time is the creation FILETIME (100 ns since 1601).
    pub fn find(image: &str) -> Option<Process> {
        pids(image).unwrap_or_default()
            .into_iter()
            .filter_map(open_process)
            // the others are dropped, which closes them
            .min_by_key(Process::started)
    }

    pub fn open_process(pid: u32) -> Option<Process> {
        // SAFETY: the handle is owned by the Process made from it, or closed here
        // when its times cannot be read; the times are four u64s
        unsafe {
            let handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE, 0, pid);
            if handle == 0 {
                return None;
            }
            match creation(handle) {
                Ok(started) => Some(Process { handle, pid, started }),
                Err(_) => { close(handle); None }
            }
        }
    }

    pub(super) fn creation(handle: isize) -> io::Result<u64> {
        let (mut creation, mut exit, mut kernel, mut user) = (0, 0, 0, 0);
        if unsafe { GetProcessTimes(handle, &mut creation, &mut exit, &mut kernel, &mut user) } == 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(creation)
    }

    pub fn running(handle: isize) -> bool {
        // SAFETY: a process handle opened with SYNCHRONIZE, still open
        unsafe { WaitForSingleObject(handle, 0) == WAIT_TIMEOUT }
    }

    pub fn wait(handle: isize, timeout: Option<std::time::Duration>) -> io::Result<u32> {
        const INFINITE: u32 = u32::MAX;
        let millis = timeout.map_or(INFINITE, |t| t.as_millis().min(u128::from(INFINITE - 1)) as u32);
        // SAFETY: Process holds the synchronized, queryable handle throughout both calls.
        match unsafe { WaitForSingleObject(handle, millis) } {
            WAIT_OBJECT_0 => {}
            WAIT_TIMEOUT => return Err(io::ErrorKind::TimedOut.into()),
            _ => return Err(io::Error::last_os_error()),
        }
        let mut code = 0;
        if unsafe { GetExitCodeProcess(handle, &mut code) } == 0 { return Err(io::Error::last_os_error()) }
        Ok(code)
    }

    pub fn close(handle: isize) {
        // SAFETY: the handle is closed once, by its Process's drop
        unsafe {
            CloseHandle(handle);
        }
    }

    fn wide(text: &str) -> Vec<u16> {
        text.encode_utf16().chain(Some(0)).collect()
    }

    fn local(name: &str) -> Vec<u16> {
        wide(&format!("Local\\{name}"))
    }

    pub fn lock_exists(name: &str) -> bool {
        let name = local(name);
        // SAFETY: a NUL-terminated name; the handle is closed at once
        unsafe {
            let handle = OpenMutexW(SYNCHRONIZE, 0, name.as_ptr());
            if handle == 0 {
                return false;
            }
            CloseHandle(handle);
            true
        }
    }

    pub fn take_lock(name: &str, timeout: u32, created: impl FnOnce() -> io::Result<()>) -> io::Result<Lock> {
        let name = local(name);
        // SAFETY: the name lives through CreateMutexW and the owned handle
        // stays open across the readiness signal and the wait.
        let handle = unsafe { CreateMutexW(std::ptr::null(), 0, name.as_ptr()) };
        if handle == 0 { return Err(io::Error::last_os_error()) }
        let result = created().and_then(|()| match unsafe { WaitForSingleObject(handle, timeout) } {
            WAIT_OBJECT_0 | WAIT_ABANDONED => Ok(Lock { handle, owner: std::marker::PhantomData }),
            WAIT_TIMEOUT => Err(io::Error::new(io::ErrorKind::TimedOut, "another process holds the mutex")),
            _ => Err(io::Error::last_os_error()),
        });
        if result.is_err() { close(handle); }
        result
    }

    pub fn release(handle: isize) {
        // SAFETY: Lock cannot leave its acquiring thread.
        unsafe { ReleaseMutex(handle); }
        close(handle);
    }

    pub fn process_count(image: &str) -> usize {
        pids(image).unwrap_or_default().len()
    }

    #[link(name = "user32")]
    unsafe extern "system" {
        fn EnumWindows(callback: extern "system" fn(isize, isize) -> i32, param: isize) -> i32;
        fn GetForegroundWindow() -> isize;
        fn GetWindowThreadProcessId(window: isize, pid: *mut u32) -> u32;
        fn IsWindowVisible(window: isize) -> i32;
        fn GetWindow(window: isize, command: u32) -> isize;
    }

    pub fn foreground(image: &str) -> bool {
        let mut pid = 0;
        // SAFETY: the query writes one process ID, or leaves it zero.
        unsafe { GetWindowThreadProcessId(GetForegroundWindow(), &mut pid); }
        pid != 0 && pids(image).is_ok_and(|ids| ids.contains(&pid))
    }

    const GW_OWNER: u32 = 4;

    extern "system" fn note_window(window: isize, param: isize) -> i32 {
        // SAFETY: param is the &mut Vec<u32> windowed_count passed, alive for
        // the EnumWindows call that calls this
        unsafe {
            let owners = &mut *(param as *mut Vec<u32>);
            if IsWindowVisible(window) != 0 && GetWindow(window, GW_OWNER) == 0 {
                let mut pid = 0;
                GetWindowThreadProcessId(window, &mut pid);
                owners.push(pid);
            }
        }
        1
    }

    pub fn windowed_count(ids: &[u32]) -> usize {
        let mut owners: Vec<u32> = Vec::new();
        // SAFETY: the callback only pushes into `owners`, which outlives the call
        unsafe {
            EnumWindows(note_window, &mut owners as *mut Vec<u32> as isize);
        }
        ids.iter().filter(|pid| owners.contains(pid)).count()
    }

    pub fn hide_window(command: &mut Command) -> &mut Command {
        command.creation_flags(NO_WINDOW)
    }

    pub fn open(path: &Path) -> io::Result<()> {
        Command::new("explorer.exe").arg(path).creation_flags(NO_WINDOW).spawn().map(|_| ())
    }

    pub fn autostart() -> Option<String> {
        let out = Command::new("reg").args(["query", RUN_KEY, "/v", RUN_VALUE]).creation_flags(NO_WINDOW).output().ok()?;
        if !out.status.success() {
            return None;
        }
        let text = String::from_utf8_lossy(&out.stdout).to_string();
        let line = text.lines().find(|line| line.trim_start().starts_with(RUN_VALUE))?;
        let at = line.find("REG_SZ")? + "REG_SZ".len();
        Some(line[at..].trim().to_string())
    }

    pub fn set_autostart(command: Option<&str>) -> io::Result<()> {
        let status = match command {
            Some(command) => Command::new("reg")
                .args(["add", RUN_KEY, "/v", RUN_VALUE, "/t", "REG_SZ", "/d", command, "/f"])
                .creation_flags(NO_WINDOW)
                .status()?,
            None if autostart().is_none() => return Ok(()),
            None => Command::new("reg").args(["delete", RUN_KEY, "/v", RUN_VALUE, "/f"]).creation_flags(NO_WINDOW).status()?,
        };
        if status.success() { Ok(()) } else { Err(io::Error::other("the registry refused the change")) }
    }

    pub fn autostart_place() -> String {
        format!(r"{RUN_KEY}\{RUN_VALUE}")
    }
}

#[cfg(not(windows))]
mod imp {
    use super::{Lock, Process};
    use std::{io, path::Path, process::Command};

    fn unsupported() -> io::Error {
        io::Error::new(io::ErrorKind::Unsupported, "not supported on this platform yet (Windows only for now)")
    }
    pub fn lock_exists(_name: &str) -> bool {
        false
    }
    pub fn take_lock(_name: &str, _timeout: u32, _created: impl FnOnce() -> io::Result<()>) -> io::Result<Lock> {
        Err(unsupported())
    }
    pub fn release(_handle: isize) {}
    pub fn process_count(_image: &str) -> usize {
        0
    }
    pub fn windowed_count(_ids: &[u32]) -> usize {
        0
    }
    pub fn pids(_image: &str) -> io::Result<Vec<u32>> { Err(unsupported()) }
    pub fn executable(_handle: isize) -> io::Result<std::path::PathBuf> { Err(unsupported()) }
    pub fn open_process(_pid: u32) -> Option<Process> {
        None
    }

    pub fn find(_image: &str) -> Option<Process> {
        None
    }
    pub fn running(_handle: isize) -> bool {
        false
    }
    pub fn wait(_handle: isize, _timeout: Option<std::time::Duration>) -> io::Result<u32> {
        Err(unsupported())
    }
    pub fn close(_handle: isize) {}
    pub fn hide_window(command: &mut Command) -> &mut Command {
        command
    }
    pub fn open(_path: &Path) -> io::Result<()> {
        Err(unsupported())
    }
    pub fn autostart() -> Option<String> {
        None
    }
    pub fn set_autostart(_command: Option<&str>) -> io::Result<()> {
        Err(unsupported())
    }
    pub fn autostart_place() -> String {
        String::new()
    }
}

/// Whether some process holds (or waits for) the lock `name`.
pub fn lock_exists(name: &str) -> bool {
    imp::lock_exists(name)
}

/// Signal creation before waiting. Only the owning thread receives a guard.
pub fn take_lock(name: &str, wait: std::time::Duration, created: impl FnOnce() -> io::Result<()>) -> io::Result<Lock> {
    imp::take_lock(name, wait.as_millis().min(u128::from(u32::MAX - 1)) as u32, created)
}

/// How many processes run the program `image` (e.g. "Wow.exe").
pub fn process_count(image: &str) -> usize {
    imp::process_count(image)
}

/// Count visible, unowned windows once per process in the given snapshot.
pub use imp::windowed_count;

#[cfg(windows)]
pub use imp::foreground;

/// Claude Code's `claude` command, the agents: a native install's claude.exe or an
/// npm install's claude.cmd (Rust's Command finds only an .exe by a bare name).
/// Spawning a .cmd passes every argument through intact, except that Rust refuses
/// one holding a line break: the agents' arguments are single lines.
pub fn claude() -> io::Result<PathBuf> {
    find_program("claude").ok_or_else(|| {
        io::Error::other("Claude Code's `claude` command is not on PATH: install Claude Code (claude.com/claude-code) and sign in")
    })
}

/// A program on PATH as the shell finds it: each folder in PATH's order, and in each
/// the name with each extension PATHEXT lists, in its order (Windows); elsewhere the
/// bare name. A process's PATH is a copy taken when what started it started: one
/// installed since (on the user's PATH in the registry, as installers put it) is not in
/// it until a new sign-in, and a companion started by the watcher, started by the tray
/// at sign-in, did not find an agent CLI installed that day (2026-12-07). So the PATH the
/// user's environment holds now (the user's own, then the machine's) is searched after
/// the process's own.
pub fn find_program(name: &str) -> Option<PathBuf> {
    let pathext = std::env::var_os("PATHEXT");
    let own = std::env::var_os("PATH").and_then(|path| find_in(name, &path, pathext.as_deref()));
    own.or_else(|| live_path().and_then(|path| find_in(name, &path, pathext.as_deref())))
}

/// The PATH the user's environment holds now, read where Windows keeps it (the user's
/// `Environment\Path`, then the machine's), each `%VARIABLE%` expanded; None elsewhere.
#[cfg(windows)]
fn live_path() -> Option<std::ffi::OsString> {
    use std::os::windows::ffi::{OsStrExt, OsStringExt};
    #[link(name = "advapi32")]
    unsafe extern "system" {
        fn RegGetValueW(key: isize, subkey: *const u16, value: *const u16, flags: u32, kind: *mut u32, data: *mut std::ffi::c_void, size: *mut u32) -> i32;
    }
    const HKEY_CURRENT_USER: isize = 0x8000_0001_u32 as i32 as isize;
    const HKEY_LOCAL_MACHINE: isize = 0x8000_0002_u32 as i32 as isize;
    // REG_SZ, and REG_EXPAND_SZ expanded (RegGetValueW expands it unless told not to)
    const RRF_RT_REG_SZ: u32 = 0x0000_0002;
    let wide = |text: &str| OsStr::new(text).encode_wide().chain([0]).collect::<Vec<u16>>();
    let read = |key: isize, subkey: &str| -> Option<Vec<u16>> {
        let (subkey, value) = (wide(subkey), wide("Path"));
        let mut size = 0u32;
        // SAFETY: a size query (null data), then a read into a buffer of that size
        if unsafe { RegGetValueW(key, subkey.as_ptr(), value.as_ptr(), RRF_RT_REG_SZ, std::ptr::null_mut(), std::ptr::null_mut(), &mut size) } != 0 {
            return None;
        }
        let mut data = vec![0u16; size as usize / 2 + 1];
        let mut size = (data.len() * 2) as u32;
        if unsafe { RegGetValueW(key, subkey.as_ptr(), value.as_ptr(), RRF_RT_REG_SZ, std::ptr::null_mut(), data.as_mut_ptr().cast(), &mut size) } != 0 {
            return None;
        }
        data.truncate(data.iter().position(|&c| c == 0).unwrap_or(data.len()));
        Some(data)
    };
    let user = read(HKEY_CURRENT_USER, "Environment");
    let machine = read(HKEY_LOCAL_MACHINE, r"SYSTEM\CurrentControlSet\Control\Session Manager\Environment");
    let mut path: Vec<u16> = Vec::new();
    for part in [user, machine].into_iter().flatten() {
        if !path.is_empty() {
            path.push(u16::from(b';'));
        }
        path.extend(part);
    }
    (!path.is_empty()).then(|| std::ffi::OsString::from_wide(&path))
}
#[cfg(not(windows))]
fn live_path() -> Option<std::ffi::OsString> {
    None
}

fn find_in(name: &str, path: &OsStr, pathext: Option<&OsStr>) -> Option<PathBuf> {
    let extensions: Vec<String> = if cfg!(windows) {
        // Windows' own default when PATHEXT is unset
        let list = pathext.map_or(".COM;.EXE;.BAT;.CMD".into(), |list| list.to_string_lossy().into_owned());
        // lower case, as installers name their files (Windows matches either)
        list.split(';').filter(|ext| !ext.is_empty()).map(str::to_ascii_lowercase).collect()
    } else {
        vec![String::new()]
    };
    std::env::split_paths(path)
        .flat_map(|dir| extensions.iter().map(move |ext| dir.join(format!("{name}{ext}"))))
        .find(|candidate| candidate.is_file())
}

/// A process nobody watches (the watcher's tools, the player's data's git): hidden,
/// below normal priority, so the game keeps the CPU.
pub fn background(command: &mut Command) -> &mut Command {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        // CREATE_NO_WINDOW | BELOW_NORMAL_PRIORITY_CLASS
        command.creation_flags(0x0800_0000 | 0x0000_4000);
    }
    command
}

/// Start `command` with no window of its own.
pub fn hide_window(command: &mut Command) -> &mut Command {
    imp::hide_window(command)
}

/// Open a file with the program the user has for it.
pub fn open(path: &Path) -> io::Result<()> {
    imp::open(path)
}

/// The command started with the user's session, if one is set.
pub fn autostart() -> Option<String> {
    imp::autostart()
}

/// Start `command` with the user's session, or (None) stop doing so.
pub fn set_autostart(command: Option<&str>) -> io::Result<()> {
    imp::set_autostart(command)
}

/// Where the autostart entry lives, for "what this put on your PC".
pub fn autostart_place() -> String {
    imp::autostart_place()
}

/// The lock the running companion holds.
pub const COMPANION_LOCK: &str = "WowCompanionRun";
/// The lock the watcher (`wow-companion start`) holds.
pub const WATCHER_LOCK: &str = "WowCompanionWatch";

/// What the watcher says it is doing (`%LOCALAPPDATA%\wow-companion\status.txt`):
/// waiting, starting, listening, paused, gave-up. None when no watcher runs.
pub fn watcher_status() -> Option<String> {
    if !lock_exists(WATCHER_LOCK) {
        return None;
    }
    let path = crate::dir()?.join("status.txt");
    Some(std::fs::read_to_string(path).unwrap_or_default().trim().to_string())
}

#[cfg(all(test, windows))]
mod tests {
    use super::*;

    #[test]
    fn replacement_after_a_reader_closes_or_unlinks_the_target_is_retryable() {
        use std::{fs, os::windows::fs::OpenOptionsExt};
        let root = std::env::temp_dir().join(format!("wc-reader-{}", std::process::id()));
        fs::create_dir(&root).unwrap();
        let path = root.join("Mail.lua");
        let part = root.join("stage");
        fs::write(&part, "new").unwrap();
        fs::write(&path, "old").unwrap();
        let held = fs::File::options().read(true).share_mode(1).open(&path).unwrap(); // FILE_SHARE_READ
        let denied = || {
            let err = fs::rename(&part, &path).unwrap_err();
            assert_eq!(err.raw_os_error(), Some(5));
            err
        };
        let conflict = replacement_error(&path, denied());
        let (closed, gone) = (denied(), denied());
        drop(held);
        let closed = replacement_error(&path, closed);
        assert_eq!(fs::read_to_string(&path).unwrap(), "old");
        fs::remove_file(&path).unwrap();
        let gone = replacement_error(&path, gone);
        fs::remove_dir_all(root).unwrap();
        assert_eq!(conflict.raw_os_error(), Some(32));
        assert!(transient(&closed) && transient(&gone), "closed {closed}, deleted {gone}");
    }

    #[test]
    fn replacement_of_read_only_files_and_directories_stays_denied() {
        use std::{fs, os::windows::fs::OpenOptionsExt};
        let root = std::env::temp_dir().join(format!("wc-denied-{}", std::process::id()));
        fs::create_dir(&root).unwrap();
        let path = root.join("Mail.lua");
        let part = root.join("stage");
        fs::write(&part, "new").unwrap();
        fs::write(&path, "old").unwrap();
        let original = path.metadata().unwrap().permissions();
        let mut protected = original.clone();
        protected.set_readonly(true);
        fs::set_permissions(&path, protected).unwrap();
        let delete_only = fs::File::options().access_mode(DELETE).share_mode(0).open(&path).map(drop);
        let file = replace(&part, &path).unwrap_err();
        fs::set_permissions(&path, original).unwrap();
        fs::remove_file(&path).unwrap();
        fs::create_dir(&path).unwrap();
        let directory = replace(&part, &path).unwrap_err();
        fs::remove_dir_all(root).unwrap();
        delete_only.expect("DELETE alone opens a read-only NTFS file");
        for err in [file, directory] {
            assert_eq!(err.raw_os_error(), Some(5));
            assert!(!transient(&err));
        }
    }

    #[test]
    fn a_lock_is_seen_by_everyone_and_taken_once() {
        let name = format!("WowCompanionTest{}", std::process::id());
        assert!(!lock_exists(&name));
        let held = take_lock(&name, std::time::Duration::ZERO, || Ok(())).expect("free");
        assert!(lock_exists(&name));
        // another thread (as another process would) cannot take it
        let again = std::thread::spawn({
            let name = name.clone();
            move || take_lock(&name, std::time::Duration::ZERO, || Ok(())).err().unwrap().kind()
        });
        assert_eq!(again.join().unwrap(), io::ErrorKind::TimedOut);
        drop(held);
        assert!(!lock_exists(&name));
        assert!(take_lock(&name, std::time::Duration::ZERO, || Err(io::Error::other("signal failed"))).is_err());
        assert!(!lock_exists(&name));
    }

    #[test]
    fn processes_are_counted_by_name() {
        let me = std::env::current_exe().unwrap();
        let image = me.file_name().unwrap().to_string_lossy().to_string();
        assert!(process_count(&image) >= 1);
        assert_eq!(process_count("surely-not-running-12345.exe"), 0);
        assert_eq!(windowed_count(&[std::process::id()]), 0, "a test runs with no window: running, not open");
    }

    #[test]
    fn a_program_is_found_by_paths_order_then_pathexts() {
        let root = std::env::temp_dir().join(format!("wc-path-{}", std::process::id()));
        let (npm, native) = (root.join("npm"), root.join("native"));
        std::fs::create_dir_all(&npm).unwrap();
        std::fs::create_dir_all(&native).unwrap();
        std::fs::write(npm.join("claude"), "").unwrap(); // npm's sh shim, not for Windows
        std::fs::write(npm.join("claude.cmd"), "").unwrap();
        std::fs::write(native.join("claude.exe"), "").unwrap();
        let path = |dirs: &[&Path]| std::env::join_paths(dirs).unwrap();
        let pathext = Some(OsStr::new(".COM;.EXE;.BAT;.CMD"));
        assert_eq!(find_in("claude", &path(&[&npm, &native]), pathext), Some(npm.join("claude.cmd")));
        assert_eq!(find_in("claude", &path(&[&native, &npm]), pathext), Some(native.join("claude.exe")));
        std::fs::write(npm.join("claude.exe"), "").unwrap();
        assert_eq!(find_in("claude", &path(&[&npm]), pathext), Some(npm.join("claude.exe")));
        assert_eq!(find_in("nothing", &path(&[&npm, &native]), pathext), None);
        std::fs::remove_dir_all(&root).unwrap();
    }

    #[cfg(windows)]
    #[test]
    fn the_live_path_is_the_registrys() {
        // this PC's user PATH holds folders (a user PATH is set on every Windows sign-in this
        // project runs on); the read must give at least one existing folder, expanded
        let path = live_path().expect("the user's PATH in the registry");
        let dirs: Vec<_> = std::env::split_paths(&path).collect();
        assert!(dirs.iter().any(|dir| dir.is_dir()), "no folder of the live PATH exists: {path:?}");
        assert!(!path.to_string_lossy().contains('%'), "a %VARIABLE% left unexpanded: {path:?}");
    }
}

/// A process tree held to limits by the OS (a Windows Job Object): every process
/// in it, and every one they start, at most `each` bytes committed and all of them
/// together at most `total`, at below-normal priority. An allocation past a limit
/// fails in the process that asked; the tree's port counts each such refusal.
/// The port is lent into the tree's first process, so a later companion copy can
/// take it back (`reclaim`) and go on counting while that process lives.
/// How a contained tree shares the CPU with the game. Background tools yield to it; the
/// speech worker is the player's own voice, waited on press by press, so it does not.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Priority {
    /// Below normal: the watcher's tools, agent runs, the MCP's Python, data commits.
    Background,
    /// Normal, as the companion itself: the speech worker (it ran inside the companion at
    /// normal priority until it moved into its own job on 2026-12-13, and streaming then lagged
    /// whenever the game or a build wanted the CPU).
    Interactive,
}

pub struct Contained {
    job: isize,
    port: isize,
    lent: (String, u64),
    hits: std::sync::atomic::AtomicU32,
}

impl Contained {
    /// Start `command` in its own process group on a hidden Win32 desktop
    /// (`WowCompanionHidden`), with its stdio wired to `stdin`, `stdout`, and
    /// `stderr`. Neither the process nor any descendant it spawns (even with
    /// `CREATE_NEW_CONSOLE` or `AllocConsole`) can show a window on the user's
    /// desktop or steal focus from the game. Publish the identity while the child
    /// is suspended. A failed publication terminates the tree without running it.
    pub fn spawn_hidden(
        command: &Command,
        stdin: &std::fs::File,
        stdout: &std::fs::File,
        stderr: &std::fs::File,
        each: u64,
        total: u64,
        publish: impl FnOnce(&Process, &Contained) -> io::Result<()>,
    ) -> io::Result<(Process, Contained)> {
        contain::spawn_hidden(command, stdin, stdout, stderr, each, total, Priority::Background, Some(publish))
    }

    /// Reopen the named job only for its verified member. The port is borrowed
    /// from that same process while its identity is pinned by the handle.
    pub fn reclaim(process: &Process, lent: &(String, u64)) -> Option<Contained> {
        contain::reclaim(process, lent)
    }

    pub fn lent(&self) -> &(String, u64) {
        &self.lent
    }

    /// How many allocations the limits refused so far, as this copy has counted.
    pub fn memory_refused(&self) -> u32 {
        let new = contain::drain(self.port);
        self.hits.fetch_add(new, std::sync::atomic::Ordering::Relaxed) + new
    }

    /// End every process in this contained tree.
    pub fn terminate(&self) -> io::Result<()> {
        contain::terminate(self.job)
    }
}

pub use contain::{capture, capture_input, piped};

impl Drop for Contained {
    fn drop(&mut self) {
        contain::close(self.job, self.port);
    }
}

#[cfg(windows)]
mod contain {
    use super::Contained;
    use std::{
        ffi::c_void,
        io,
        os::windows::io::{AsRawHandle, FromRawHandle, OwnedHandle},
        process::Command,
    };

    #[repr(C)]
    #[derive(Default)]
    struct Basic {
        per_process_user_time: i64,
        per_job_user_time: i64,
        flags: u32,
        min_working_set: usize,
        max_working_set: usize,
        active_processes: u32,
        affinity: usize,
        priority_class: u32,
        scheduling_class: u32,
    }

    #[repr(C)]
    #[derive(Default)]
    struct Extended {
        basic: Basic,
        io: [u64; 6],
        process_memory: usize,
        job_memory: usize,
        peak_process_memory: usize,
        peak_job_memory: usize,
    }

    #[repr(C)]
    struct PortInfo {
        key: *mut c_void,
        port: isize,
    }

    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn OpenJobObjectW(access: u32, inherit: i32, name: *const u16) -> isize;
        fn IsProcessInJob(process: isize, job: isize, result: *mut i32) -> i32;
        fn CreateJobObjectW(attributes: *const c_void, name: *const u16) -> isize;
        fn SetInformationJobObject(job: isize, class: i32, info: *const c_void, size: u32) -> i32;
        fn InitializeProcThreadAttributeList(list: *mut c_void, count: u32, flags: u32, bytes: *mut usize) -> i32;
        fn UpdateProcThreadAttribute(list: *mut c_void, flags: u32, key: usize, value: *const c_void, bytes: usize, old: *mut c_void, size: *mut usize) -> i32;
        fn DeleteProcThreadAttributeList(list: *mut c_void);
        fn CreateIoCompletionPort(file: isize, existing: isize, key: usize, threads: u32) -> isize;
        fn GetQueuedCompletionStatus(port: isize, bytes: *mut u32, key: *mut usize, overlapped: *mut *mut c_void, millis: u32) -> i32;
        fn DuplicateHandle(from: isize, handle: isize, to: isize, out: *mut isize, access: u32, inherit: i32, options: u32) -> i32;
        fn GetCurrentProcess() -> isize;
        fn OpenProcess(access: u32, inherit: i32, pid: u32) -> isize;
        fn ResumeThread(thread: isize) -> u32;
        fn TerminateJobObject(job: isize, exit_code: u32) -> i32;
        fn CloseHandle(handle: isize) -> i32;
        fn CreateProcessW(
            application_name: *const u16,
            command_line: *mut u16,
            process_attributes: *const c_void,
            thread_attributes: *const c_void,
            inherit_handles: i32,
            creation_flags: u32,
            environment: *const c_void,
            current_directory: *const u16,
            startup_info: *const StartupInfoW,
            process_info: *mut ProcessInformation,
        ) -> i32;
    }

    #[repr(C)]
    struct StartupInfoW {
        cb: u32,
        lp_reserved: *mut u16,
        lp_desktop: *mut u16,
        lp_title: *mut u16,
        dw_x: u32,
        dw_y: u32,
        dw_x_size: u32,
        dw_y_size: u32,
        dw_x_count_chars: u32,
        dw_y_count_chars: u32,
        dw_fill_attribute: u32,
        dw_flags: u32,
        w_show_window: u16,
        cb_reserved2: u16,
        lp_reserved2: *mut u8,
        h_std_input: isize,
        h_std_output: isize,
        h_std_error: isize,
        attributes: *mut c_void,
    }

    #[repr(C)]
    struct ProcessInformation {
        h_process: isize,
        h_thread: isize,
        dw_process_id: u32,
        dw_thread_id: u32,
    }

    #[link(name = "user32")]
    unsafe extern "system" {
        fn CreateDesktopW(
            desktop: *const u16,
            device: *const u16,
            devmode: *const c_void,
            flags: u32,
            access: u32,
            security: *const c_void,
        ) -> isize;
    }

    const CREATE_SUSPENDED: u32 = 0x4;
    const CREATE_NEW_PROCESS_GROUP: u32 = 0x0000_0200;
    const CREATE_UNICODE_ENVIRONMENT: u32 = 0x0000_0400;
    const STARTF_USESHOWWINDOW: u32 = 0x0000_0001;
    const STARTF_USESTDHANDLES: u32 = 0x0000_0100;
    const SW_HIDE: u16 = 0;
    const DESKTOP_CREATEWINDOW: u32 = 0x0002;
    const PROCESS_MEMORY: u32 = 0x100;
    const JOB_MEMORY: u32 = 0x200;
    const PRIORITY_CLASS: u32 = 0x20;
    const BELOW_NORMAL: u32 = 0x4000;
    const NORMAL: u32 = 0x20; // NORMAL_PRIORITY_CLASS (equal to the PRIORITY_CLASS limit flag by coincidence)
    const EXTENDED_LIMITS: i32 = 9;
    const COMPLETION_PORT: i32 = 7;
    const MSG_PROCESS_MEMORY_LIMIT: u32 = 9;
    const MSG_JOB_MEMORY_LIMIT: u32 = 10;
    const DUPLICATE_SAME_ACCESS: u32 = 2;
    const PROCESS_DUP_HANDLE: u32 = 0x40;
    const EXTENDED_STARTUPINFO_PRESENT: u32 = 0x80000;
    const HANDLE_LIST: usize = 0x20002;
    const JOB_LIST: usize = 0x2000d;

    fn last(what: &str) -> io::Error {
        let err = io::Error::last_os_error();
        io::Error::new(err.kind(), format!("{what}: {err}"))
    }

    fn hidden_desktop() -> io::Result<&'static [u16]> {
        static DESKTOP: std::sync::OnceLock<Result<Vec<u16>, i32>> = std::sync::OnceLock::new();
        let desktop = DESKTOP.get_or_init(|| {
            let name: Vec<u16> = "WowCompanionHidden".encode_utf16().chain([0]).collect();
            // CreateDesktopW creates a window internally. We only keep the handle open until exit.
            let handle = unsafe { CreateDesktopW(name.as_ptr(), std::ptr::null(), std::ptr::null(), 0, DESKTOP_CREATEWINDOW, std::ptr::null()) };
            if handle == 0 { return Err(io::Error::last_os_error().raw_os_error().unwrap()) }
            Ok(name)
        });
        desktop.as_deref().map_err(|code| io::Error::other(format!("hidden desktop: {}", io::Error::from_raw_os_error(*code))))
    }

    #[test]
    fn another_process_can_use_the_open_desktop() {
        hidden_desktop().unwrap();
        let child = Command::new(std::env::current_exe().unwrap())
            .args(["--exact", "platform::live::spawn_hidden_runs_on_hidden_desktop_with_stdio"])
            .output().unwrap();
        assert!(child.status.success() && String::from_utf8_lossy(&child.stdout).contains("1 passed"), "{child:?}");
    }

    /// Quote one argument per Windows `CommandLineToArgvW` rules.
    fn push_arg(out: &mut Vec<u16>, arg: &std::ffi::OsStr) {
        use std::os::windows::ffi::OsStrExt;
        let units: Vec<u16> = arg.encode_wide().collect();
        let needs_quote = units.is_empty() || units.iter().any(|&c| c == b' ' as u16 || c == b'\t' as u16 || c == b'"' as u16);
        if !needs_quote {
            out.extend_from_slice(&units);
            return;
        }
        out.push(b'"' as u16);
        let mut slashes = 0usize;
        for &c in &units {
            if c == b'\\' as u16 {
                slashes += 1;
            } else if c == b'"' as u16 {
                for _ in 0..(slashes * 2 + 1) {
                    out.push(b'\\' as u16);
                }
                slashes = 0;
                out.push(b'"' as u16);
            } else {
                for _ in 0..slashes {
                    out.push(b'\\' as u16);
                }
                slashes = 0;
                out.push(c);
            }
        }
        for _ in 0..(slashes * 2) {
            out.push(b'\\' as u16);
        }
        out.push(b'"' as u16);
    }

    /// Build a NUL-terminated UTF-16 command line for `CreateProcessW`.
    fn build_cmdline(command: &Command) -> (Option<Vec<u16>>, Vec<u16>) {
        use std::os::windows::ffi::OsStrExt;
        let program = command.get_program();
        let is_batch = std::path::Path::new(program)
            .extension()
            .and_then(|e| e.to_str())
            .is_some_and(|e| e.eq_ignore_ascii_case("cmd") || e.eq_ignore_ascii_case("bat"));
        let mut raw: Vec<u16> = Vec::new();
        push_arg(&mut raw, program);
        for arg in command.get_args() {
            raw.push(b' ' as u16);
            push_arg(&mut raw, arg);
        }
        let mut cmdline: Vec<u16> = Vec::new();
        if is_batch {
            // CreateProcessW invokes cmd.exe natively when lpApplicationName is NULL.
            // Escape cmd.exe metacharacters wherever cmd.exe considers us outside quotes
            // (cmd.exe does not treat `\"` as an escaped quote, so every `"` toggles its state).
            let mut in_quotes = false;
            for c in raw {
                if c == b'"' as u16 {
                    in_quotes = !in_quotes;
                    cmdline.push(c);
                } else if !in_quotes && matches!(c as u8, b'&' | b'|' | b'<' | b'>' | b'(' | b')' | b'^') && c < 128 {
                    // cmd.exe parses once on /c and a second time when expanding %* in the .cmd file
                    cmdline.push(b'^' as u16);
                    cmdline.push(b'^' as u16);
                    cmdline.push(b'^' as u16);
                    cmdline.push(c);
                } else {
                    cmdline.push(c);
                }
            }
        } else {
            cmdline = raw;
        }
        cmdline.push(0);
        // For .cmd/.bat, pass lpApplicationName = NULL so CreateProcessW invokes cmd.exe natively.
        let app = (!is_batch && std::path::Path::new(program).is_file())
            .then(|| program.encode_wide().chain([0]).collect());
        (app, cmdline)
    }

    /// Build a double-NUL-terminated UTF-16 environment block (`CREATE_UNICODE_ENVIRONMENT`)
    /// merging the current process environment with `command.get_envs()`.
    fn build_env(command: &Command) -> Vec<u16> {
        use std::collections::BTreeMap;
        use std::ffi::OsString;
        use std::os::windows::ffi::OsStrExt;
        let mut map: BTreeMap<String, (OsString, OsString)> = BTreeMap::new();
        for (k, v) in std::env::vars_os() {
            map.insert(k.to_string_lossy().to_ascii_uppercase(), (k, v));
        }
        for (k, v) in command.get_envs() {
            let upper = k.to_string_lossy().to_ascii_uppercase();
            match v {
                Some(val) => {
                    map.insert(upper, (k.to_os_string(), val.to_os_string()));
                }
                None => {
                    map.remove(&upper);
                }
            }
        }
        let mut block: Vec<u16> = Vec::new();
        for (_, (k, v)) in map {
            block.extend(k.encode_wide());
            block.push(b'=' as u16);
            block.extend(v.encode_wide());
            block.push(0);
        }
        block.push(0);
        block
    }

    fn dup_inheritable(file: &std::fs::File) -> io::Result<OwnedHandle> {
        let mut out = 0isize;
        // SAFETY: duplicating a valid open File handle into the current process as inheritable.
        let ok = unsafe {
            let me = GetCurrentProcess();
            DuplicateHandle(me, file.as_raw_handle() as isize, me, &mut out, 0, 1, DUPLICATE_SAME_ACCESS)
        };
        if ok == 0 { return Err(last("duplicate stdio handle")) }
        Ok(unsafe { OwnedHandle::from_raw_handle(out as _) })
    }

    fn start_tool(command: &Command, input: std::fs::File, priority: super::Priority, each: u64, total: u64)
        -> io::Result<(super::Process, Contained, io::PipeReader)>
    {
        let (read, write) = io::pipe()?;
        let output = std::fs::File::from(OwnedHandle::from(write));
        let (child, job) = spawn_hidden(command, &input, &output, &output, each, total, priority,
            None::<fn(&super::Process, &Contained) -> io::Result<()>>)?;
        Ok((child, job, read))
    }

    /// A hidden request/reply process. Dropping the job closes the whole tree.
    pub fn piped(command: &Command, priority: super::Priority, each: u64, total: u64) -> io::Result<(Contained, io::PipeWriter, io::PipeReader)> {
        let (input, send) = io::pipe()?;
        let input = std::fs::File::from(OwnedHandle::from(input));
        let (_, job, receive) = start_tool(command, input, priority, each, total)?;
        Ok((job, send, receive))
    }

    pub fn capture(command: &Command, timeout: std::time::Duration, limit: u64, each: u64, total: u64) -> io::Result<(u32, Vec<u8>)> {
        capture_input(command, timeout, limit, each, total, None)
    }

    pub fn capture_input(command: &Command, timeout: std::time::Duration, limit: u64, each: u64, total: u64, bytes: Option<Vec<u8>>) -> io::Result<(u32, Vec<u8>)> {
        use std::{fs::File, io::Write};
        let input = if let Some(bytes) = bytes {
            let (reader, mut writer) = io::pipe()?;
            std::thread::Builder::new().spawn(move || writer.write_all(&bytes))?;
            File::from(OwnedHandle::from(reader))
        } else { File::open("NUL")? };
        let (child, job, read) = start_tool(command, input, super::Priority::Background, each, total)?;
        finish_capture(child, job, read, timeout, limit)
    }

    fn finish_capture(child: super::Process, job: Contained, mut read: io::PipeReader, timeout: std::time::Duration, limit: u64) -> io::Result<(u32, Vec<u8>)> {
        use std::io::Read;
        let drain = std::thread::Builder::new().spawn(move || -> io::Result<_> {
            let mut bytes = Vec::new();
            read.by_ref().take(limit).read_to_end(&mut bytes)?;
            io::copy(&mut read, &mut io::sink())?;
            Ok(bytes)
        })?;
        let status = super::imp::wait(child.handle, Some(timeout)).map_err(|err| {
            if err.kind() == io::ErrorKind::TimedOut {
                io::Error::new(err.kind(), format!("Tool timed out after {}s", timeout.as_secs()))
            } else { err }
        });
        drop(job);
        let bytes = drain.join().map_err(|_| io::Error::other("tool output reader failed"))??;
        Ok((status?, bytes))
    }

    #[test]
    fn a_timeout_closes_the_job_even_when_a_grandchild_holds_the_pipe() {
        use std::io::BufRead;
        let mut command = Command::new("python");
        command.args(["-I", "-c", r#"
import subprocess, sys
subprocess.check_call([sys.executable, "-I", "-c",
    "import os, threading; print(os.getpid(), flush=True); threading.Event().wait()"])
"#]);
        let input = std::fs::File::open("NUL").unwrap();
        let (child, job, mut read) = start_tool(&command, input, super::Priority::Background, 1 << 30, 1 << 30).unwrap();
        // The grandchild itself proves it owns the writer before the wait expires.
        let mut pid = String::new();
        io::BufReader::new(&mut read).read_line(&mut pid).unwrap();
        let grandchild = super::Process::open(pid.trim().parse().unwrap()).unwrap();
        assert_ne!(child.pid, grandchild.pid);
        assert!(child.running() && grandchild.running());
        let err = finish_capture(child, job, read, std::time::Duration::ZERO, 0).unwrap_err();
        assert_eq!(err.kind(), io::ErrorKind::TimedOut);
        grandchild.wait().unwrap();
    }

    pub fn spawn_hidden(
        command: &Command,
        stdin: &std::fs::File,
        stdout: &std::fs::File,
        stderr: &std::fs::File,
        each: u64,
        total: u64,
        priority: super::Priority,
        publish: Option<impl FnOnce(&super::Process, &Contained) -> io::Result<()>>,
    ) -> io::Result<(super::Process, Contained)> {
        use std::os::windows::ffi::OsStrExt;
        // SAFETY: every Win32 handle created here is either owned by the returned Contained
        // or explicitly closed before returning (including on every error path).
        unsafe {
            use std::sync::atomic::{AtomicU64, Ordering};
            static NEXT: AtomicU64 = AtomicU64::new(0);
            let name = format!("WowCompanionRun-{}-{}", std::process::id(), NEXT.fetch_add(1, Ordering::Relaxed));
            let wide: Vec<_> = name.encode_utf16().chain([0]).collect();
            let job = CreateJobObjectW(std::ptr::null(), wide.as_ptr());
            if job == 0 {
                return Err(last("no job object"));
            }
            if io::Error::last_os_error().raw_os_error() == Some(183) {
                CloseHandle(job);
                return Err(io::Error::other("job name already in use"));
            }
            let port = CreateIoCompletionPort(-1, 0, 0, 1);
            let mut tree = Contained { job, port, lent: (name, 0), hits: Default::default() };
            if port == 0 {
                return Err(last("no completion port"));
            }
            let mut limits = Extended::default();
            // A crash before publication or resume must leave no orphan, even
            // a suspended one. Only a published, running tree may outlive us.
            const KILL_ON_CLOSE: u32 = 0x2000;
            limits.basic.flags = PROCESS_MEMORY | JOB_MEMORY | PRIORITY_CLASS | KILL_ON_CLOSE;
            limits.basic.priority_class = match priority { super::Priority::Background => BELOW_NORMAL, super::Priority::Interactive => NORMAL };
            limits.process_memory = each as usize;
            limits.job_memory = total as usize;
            if SetInformationJobObject(job, EXTENDED_LIMITS, (&limits as *const Extended).cast(), size_of::<Extended>() as u32) == 0 {
                return Err(last("the job's limits refused"));
            }
            let info = PortInfo { key: std::ptr::null_mut(), port };
            if SetInformationJobObject(job, COMPLETION_PORT, (&info as *const PortInfo).cast(), size_of::<PortInfo>() as u32) == 0 {
                return Err(last("the job's port refused"));
            }

            let mut desktop = hidden_desktop()?.to_vec();
            let stdio = [dup_inheritable(stdin)?, dup_inheritable(stdout)?, dup_inheritable(stderr)?];
            let handles = stdio.each_ref().map(|h| h.as_raw_handle() as isize);
            // STARTUPINFOEX installs both constraints in CreateProcessW itself.
            // The list and its borrowed arrays live through that call.
            let mut bytes = 0;
            InitializeProcThreadAttributeList(std::ptr::null_mut(), 2, 0, &mut bytes);
            if bytes == 0 { return Err(last("size process attributes")) }
            let mut storage = vec![0usize; bytes.div_ceil(size_of::<usize>())];
            let list = storage.as_mut_ptr().cast();
            if InitializeProcThreadAttributeList(list, 2, 0, &mut bytes) == 0 {
                return Err(last("initialize process attributes"));
            }
            struct Attributes(*mut c_void);
            impl Drop for Attributes {
                fn drop(&mut self) { unsafe { DeleteProcThreadAttributeList(self.0); } }
            }
            let _attributes = Attributes(list);
            for (key, values) in [(HANDLE_LIST, handles.as_slice()), (JOB_LIST, std::slice::from_ref(&job))] {
                if UpdateProcThreadAttribute(list, 0, key, values.as_ptr().cast(), std::mem::size_of_val(values),
                    std::ptr::null_mut(), std::ptr::null_mut()) == 0 {
                    return Err(last("restrict child handles and assign job"));
                }
            }

            let (app, mut cmdline) = build_cmdline(command);
            let env = build_env(command);
            let cwd: Option<Vec<u16>> = command.get_current_dir().map(|p| p.as_os_str().encode_wide().chain([0]).collect());

            let mut si: StartupInfoW = std::mem::zeroed();
            si.cb = size_of::<StartupInfoW>() as u32;
            si.dw_flags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
            si.w_show_window = SW_HIDE;
            [si.h_std_input, si.h_std_output, si.h_std_error] = handles;
            si.lp_desktop = desktop.as_mut_ptr();
            si.attributes = list;

            // Published runs can outlive the launcher and own their process group.
            let scoped = publish.is_none();
            let group = if scoped { 0 } else { CREATE_NEW_PROCESS_GROUP };
            let mut pi: ProcessInformation = std::mem::zeroed();
            let created = CreateProcessW(
                app.as_ref().map_or(std::ptr::null(), |v| v.as_ptr()),
                cmdline.as_mut_ptr(),
                std::ptr::null(),
                std::ptr::null(),
                1,
                super::imp::NO_WINDOW | group | CREATE_SUSPENDED | CREATE_UNICODE_ENVIRONMENT | EXTENDED_STARTUPINFO_PRESENT,
                env.as_ptr().cast(),
                cwd.as_ref().map_or(std::ptr::null(), |v| v.as_ptr()),
                &si,
                &mut pi,
            );
            if created == 0 { return Err(last("CreateProcessW failed")); }
            let _thread = OwnedHandle::from_raw_handle(pi.h_thread as _);
            let mut process = super::Process { handle: pi.h_process, pid: pi.dw_process_id, started: 0 };
            let launch = (|| {
                process.started = super::imp::creation(process.handle)?;
                if let Some(publish) = publish {
                    let mut lent = 0;
                    if DuplicateHandle(GetCurrentProcess(), port, process.handle, &mut lent, 0, 0, DUPLICATE_SAME_ACCESS) == 0 {
                        return Err(last("lend completion port"));
                    }
                    tree.lent.1 = lent as u64;
                    publish(&process, &tree)?;
                }
                match ResumeThread(pi.h_thread) {
                    1 if scoped => Ok(()),
                    1 => {
                        // A named job becomes unreachable when its last handle
                        // closes. Keep its name alive across handover without
                        // granting the child permission to change its limits.
                        let mut anchor = 0;
                        if DuplicateHandle(GetCurrentProcess(), job, process.handle, &mut anchor, 0, 0, 0) == 0 && process.running() {
                            return Err(last("retain published job"));
                        }
                        Ok(())
                    }
                    u32::MAX => Err(last("resume child")),
                    count => Err(io::Error::other(format!("unexpected child suspend count {count}"))),
                }
            })();
            if let Err(err) = launch {
                tree.terminate()?;
                return Err(err);
            }
            Ok((process, tree))
        }
    }

    pub fn reclaim(member: &super::Process, lent: &(String, u64)) -> Option<Contained> {
        const JOB_QUERY_TERMINATE: u32 = 0x0004 | 0x0008;
        let wide: Vec<_> = lent.0.encode_utf16().chain([0]).collect();
        // SAFETY: the member stays open through the membership and creation
        // checks. Contained closes both owned handles on every return path.
        unsafe {
            let job = OpenJobObjectW(JOB_QUERY_TERMINATE, 0, wide.as_ptr());
            if job == 0 { return None }
            let mut tree = Contained { job, port: 0, lent: lent.clone(), hits: Default::default() };
            let mut inside = 0;
            if IsProcessInJob(member.handle, job, &mut inside) == 0 || inside == 0 { return None }
            let source = OpenProcess(PROCESS_DUP_HANDLE | 0x1000, 0, member.pid);
            if source == 0 { return None }
            let _source = OwnedHandle::from_raw_handle(source as _);
            if super::imp::creation(source).ok()? != member.started() { return None }
            let ok = DuplicateHandle(source, lent.1 as isize, GetCurrentProcess(), &mut tree.port, 0, 0, DUPLICATE_SAME_ACCESS);
            (ok != 0).then_some(tree)
        }
    }

    pub fn drain(port: isize) -> u32 {
        let mut refused = 0;
        loop {
            let (mut message, mut key, mut overlapped) = (0u32, 0usize, std::ptr::null_mut());
            // SAFETY: the port is open; a zero wait returns at once
            if unsafe { GetQueuedCompletionStatus(port, &mut message, &mut key, &mut overlapped, 0) } == 0 {
                return refused;
            }
            if matches!(message, MSG_PROCESS_MEMORY_LIMIT | MSG_JOB_MEMORY_LIMIT) {
                refused += 1;
            }
        }
    }

    pub fn terminate(job: isize) -> io::Result<()> {
        // SAFETY: valid job handle owned by Contained.
        if unsafe { TerminateJobObject(job, 1) } == 0 { return Err(last("terminate job")); }
        Ok(())
    }

    pub fn close(job: isize, port: isize) {
        // SAFETY: each handle is closed once, by its Contained's drop
        unsafe {
            for handle in [job, port] {
                if handle != 0 {
                    CloseHandle(handle);
                }
            }
        }
    }
}

#[cfg(not(windows))]
mod contain {
    use super::Contained;
    use std::{io, process::Command};

    pub fn piped(_: &Command, _: super::Priority, _: u64, _: u64) -> io::Result<(Contained, io::PipeWriter, io::PipeReader)> {
        Err(io::ErrorKind::Unsupported.into())
    }

    pub fn capture(_: &Command, _: std::time::Duration, _: u64, _: u64, _: u64) -> io::Result<(u32, Vec<u8>)> {
        Err(io::ErrorKind::Unsupported.into())
    }

    pub fn capture_input(_: &Command, _: std::time::Duration, _: u64, _: u64, _: u64, _: Option<Vec<u8>>) -> io::Result<(u32, Vec<u8>)> {
        Err(io::ErrorKind::Unsupported.into())
    }

    pub fn spawn_hidden(
        _command: &Command,
        _stdin: &std::fs::File,
        _stdout: &std::fs::File,
        _stderr: &std::fs::File,
        _each: u64,
        _total: u64,
        _priority: super::Priority,
        _publish: Option<impl FnOnce(&super::Process, &Contained) -> io::Result<()>>,
    ) -> io::Result<(super::Process, Contained)> {
        Err(io::Error::new(io::ErrorKind::Unsupported, "not supported on this platform yet (Windows only for now)"))
    }
    pub fn reclaim(_process: &super::Process, _lent: &(String, u64)) -> Option<Contained> {
        None
    }
    pub fn drain(_port: isize) -> u32 {
        0
    }
    pub fn terminate(_job: isize) -> io::Result<()> { Err(io::ErrorKind::Unsupported.into()) }
    pub fn close(_job: isize, _port: isize) {}
}

#[cfg(test)]
mod live {
    /// Run with the game open (`--ignored`): it is found, held, and its start
    /// time is the same when found again, so the session stamp only changes
    /// with a new game.
    #[test]
    #[ignore]
    fn the_running_game_is_found_held_and_stable() {
        let game = super::Process::find("Wow.exe").expect("the game is running");
        assert!(game.running());
        assert_eq!(super::Process::find("Wow.exe").map(|again| again.started()), Some(game.started()));
        assert!(super::Process::find("NoSuchProcess.exe").is_none());
    }

    /// The held handle reports a crash's full NTSTATUS after the starter lets go.
    #[test]
    fn a_held_process_says_how_it_exited() {
        let mut child = std::process::Command::new("python")
            .args(["-I", "-c", "import ctypes, sys; sys.stdin.read(); ctypes.windll.kernel32.ExitProcess(0xC00000FD)"])
            .stdin(std::process::Stdio::piped())
            .spawn()
            .unwrap();
        let held = super::Process::open(child.id()).expect("it runs");
        assert!(held.running());
        assert_eq!(held.exit_code(), None, "it still runs");
        child.wait().unwrap();
        drop(child);
        assert!(!held.running());
        assert_eq!(held.wait().unwrap(), 0xC000_00FD);
        assert_eq!(held.exit_code(), Some(0xC000_00FD));
    }

    #[test]
    fn a_piped_tree_runs_at_the_priority_asked() {
        use std::io::Read;
        // the child reports its own priority class: 0x20 normal, 0x4000 below normal
        let own = "import ctypes; k = ctypes.windll.kernel32; k.GetCurrentProcess.restype = ctypes.c_void_p; k.GetPriorityClass.argtypes = [ctypes.c_void_p]; print(k.GetPriorityClass(k.GetCurrentProcess()))";
        // Interactive runs as an uncontained child of this process would (normal for the companion;
        // a test runner's own job may cap it lower), Background always below normal
        let plain = std::process::Command::new("python").args(["-I", "-c", own]).output().expect("python");
        let inherited: u32 = String::from_utf8_lossy(&plain.stdout).trim().parse().expect("own class");
        for (priority, class) in [(crate::platform::Priority::Interactive, inherited), (crate::platform::Priority::Background, 0x4000)] {
            let mut command = std::process::Command::new("python");
            command.args(["-I", "-c", own]);
            let (tree, send, mut receive) = crate::platform::piped(&command, priority, 1 << 30, 1 << 30).expect("piped");
            drop(send);
            let mut said = String::new();
            receive.read_to_string(&mut said).unwrap();
            drop(tree);
            assert_eq!(said.trim().parse::<u32>().ok(), Some(class), "{priority:?} ran as {said:?}");
        }
    }

    #[test]
    fn a_contained_tree_refuses_past_its_limit_and_counts_it() {
        const MB: u64 = 1 << 20;
        let grow = "x = []\ntry:\n    while True: x.append(bytearray(8 << 20))\nexcept MemoryError:\n    print(len(x) * 8)";
        let mut command = std::process::Command::new("python");
        command.args(["-I", "-c", grow]);
        let path = std::env::temp_dir().join(format!("wc-limit-{}", std::process::id()));
        let input = std::fs::File::open("NUL").unwrap();
        let output = std::fs::File::create(&path).unwrap();
        let (child, tree) = super::Contained::spawn_hidden(&command, &input, &output, &output, 96 * MB, 128 * MB, |_, _| Ok(())).expect("contained");
        let taken = super::Contained::reclaim(&child, tree.lent());
        assert_eq!(child.wait().unwrap(), 0, "the refused allocation was the process's own MemoryError");
        let grown: u64 = std::fs::read_to_string(&path).unwrap().trim().parse().unwrap();
        std::fs::remove_file(path).unwrap();
        assert!((40..96).contains(&grown), "it grew to {grown} MB and no further");
        // the port taken back while it ran is the same port: a copy that took over
        // counts what happened after the first let go
        assert!(taken.expect("taken back while it ran").memory_refused() >= 1);
        assert_eq!(tree.memory_refused(), 0, "each refusal is counted once, by whoever reads the port");
    }

    /// A process started with `Contained::spawn_hidden` runs on the hidden Win32
    /// desktop (`WowCompanionHidden`), inherits its stdio files, and any child it
    /// spawns (even with CREATE_NEW_CONSOLE) inherits the same hidden desktop.
    #[cfg(windows)]
    #[test]
    fn spawn_hidden_runs_on_hidden_desktop_with_stdio() {
        const MB: u64 = 1 << 20;
        let dir = std::env::temp_dir().join(format!("wc-hidden-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let in_path = dir.join("in.txt");
        let out_path = dir.join("out.txt");
        let err_path = dir.join("err.txt");
        std::fs::write(&in_path, "ping-from-stdin\n").unwrap();
        let script = r#"
import ctypes, sys
u32 = ctypes.windll.user32
k32 = ctypes.windll.kernel32
hdesk = u32.GetThreadDesktop(k32.GetCurrentThreadId())
buf = ctypes.create_unicode_buffer(128)
needed = ctypes.c_uint(0)
u32.GetUserObjectInformationW(hdesk, 2, buf, ctypes.sizeof(buf), ctypes.byref(needed))
print(f"desktop={buf.value}")
print(f"stdin={sys.stdin.read().strip()}")
print("err-ok", file=sys.stderr)
"#;
        let mut command = std::process::Command::new("python");
        command.args(["-I", "-c", script]);
        let stdin = std::fs::File::open(&in_path).unwrap();
        let stdout = std::fs::File::create(&out_path).unwrap();
        let stderr = std::fs::File::create(&err_path).unwrap();
        let (proc, _tree) = super::Contained::spawn_hidden(
            &command,
            &stdin,
            &stdout,
            &stderr,
            256 * MB,
            512 * MB,
            |_, _| Ok(()),
        )
        .expect("spawn_hidden");
        drop((stdin, stdout, stderr));
        assert_eq!(proc.wait().unwrap(), 0);
        let out = std::fs::read_to_string(&out_path).unwrap();
        let err = std::fs::read_to_string(&err_path).unwrap();
        assert!(out.contains("desktop=WowCompanionHidden"), "expected hidden desktop, got: {out:?}");
        assert!(out.contains("stdin=ping-from-stdin"), "expected stdin passthrough, got: {out:?}");
        assert!(err.contains("err-ok"), "expected stderr passthrough, got: {err:?}");
        let _ = std::fs::remove_dir_all(&dir);
    }
}
