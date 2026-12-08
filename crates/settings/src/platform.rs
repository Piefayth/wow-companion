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

/// A held lock: while this value lives, `lock_exists(name)` is true for every
/// process. The OS releases it when the process ends, crash included.
pub struct Lock {
    #[allow(dead_code)]
    handle: isize,
}

/// A running process, held open: whether it still runs and when it started are
/// asked of its handle, in microseconds, where finding it walks every process
/// on the machine (about 50 ms).
pub struct Process {
    handle: isize,
    started: u64,
}

impl Process {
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

    /// How it ended: its exit code (an NTSTATUS such as 0xC0000005 when it
    /// crashed); None while it runs or when it cannot be read.
    pub fn exit_code(&self) -> Option<u32> {
        imp::exit_code(self.handle)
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
    const INFINITE: u32 = u32::MAX;
    const TH32CS_SNAPPROCESS: u32 = 2;
    const NO_WINDOW: u32 = 0x0800_0000;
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
        fn OpenMutexW(access: u32, inherit: i32, name: *const u16) -> isize;
        fn WaitForSingleObject(handle: isize, millis: u32) -> u32;
        fn CloseHandle(handle: isize) -> i32;
        fn CreateToolhelp32Snapshot(flags: u32, pid: u32) -> isize;
        fn Process32FirstW(snapshot: isize, entry: *mut ProcessEntry) -> i32;
        fn Process32NextW(snapshot: isize, entry: *mut ProcessEntry) -> i32;
        fn OpenProcess(access: u32, inherit: i32, pid: u32) -> isize;
        fn GetProcessTimes(process: isize, creation: *mut u64, exit: *mut u64, kernel: *mut u64, user: *mut u64) -> i32;
        fn GetExitCodeProcess(process: isize, code: *mut u32) -> i32;
    }

    const PROCESS_QUERY_LIMITED_INFORMATION: u32 = 0x1000;

    /// The ids of the running processes with this image name.
    fn pids(image: &str) -> Vec<u32> {
        let mut found = Vec::new();
        // SAFETY: a process snapshot walked with a sized entry, then closed
        unsafe {
            let snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
            if snapshot == -1 || snapshot == 0 {
                return found;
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
            CloseHandle(snapshot);
        }
        found
    }

    /// The started time is the creation FILETIME (100 ns since 1601).
    pub fn find(image: &str) -> Option<Process> {
        pids(image)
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
            let (mut creation, mut exit, mut kernel, mut user) = (0u64, 0u64, 0u64, 0u64);
            if GetProcessTimes(handle, &mut creation, &mut exit, &mut kernel, &mut user) == 0 {
                CloseHandle(handle);
                return None;
            }
            Some(Process { handle, started: creation })
        }
    }

    pub fn running(handle: isize) -> bool {
        // SAFETY: a process handle opened with SYNCHRONIZE, still open
        unsafe { WaitForSingleObject(handle, 0) == WAIT_TIMEOUT }
    }

    pub fn exit_code(handle: isize) -> Option<u32> {
        if running(handle) {
            return None;
        }
        let mut code = 0u32;
        // SAFETY: a process handle opened with PROCESS_QUERY_LIMITED_INFORMATION, still open
        (unsafe { GetExitCodeProcess(handle, &mut code) } != 0).then_some(code)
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

    pub fn take_lock(name: &str, wait: bool) -> Option<Lock> {
        let name = local(name);
        // SAFETY: a NUL-terminated name. The mutex belongs to the thread whose
        // wait succeeds; the handle stays open for the life of the Lock (and the
        // process), so the lock is held until the process ends.
        unsafe {
            let handle = CreateMutexW(std::ptr::null(), 0, name.as_ptr());
            if handle == 0 {
                return None;
            }
            match WaitForSingleObject(handle, if wait { INFINITE } else { 0 }) {
                // abandoned: the holder ended without letting go (a crash); ours now
                WAIT_OBJECT_0 | WAIT_ABANDONED => Some(Lock { handle }),
                _ => {
                    CloseHandle(handle);
                    None
                }
            }
        }
    }

    pub fn process_count(image: &str) -> usize {
        pids(image).len()
    }

    #[link(name = "user32")]
    unsafe extern "system" {
        fn EnumWindows(callback: extern "system" fn(isize, isize) -> i32, param: isize) -> i32;
        fn GetWindowThreadProcessId(window: isize, pid: *mut u32) -> u32;
        fn IsWindowVisible(window: isize) -> i32;
        fn GetWindow(window: isize, command: u32) -> isize;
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

    pub fn windowed_count(image: &str) -> usize {
        let mut owners: Vec<u32> = Vec::new();
        // SAFETY: the callback only pushes into `owners`, which outlives the call
        unsafe {
            EnumWindows(note_window, &mut owners as *mut Vec<u32> as isize);
        }
        pids(image).into_iter().filter(|pid| owners.contains(pid)).count()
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
    pub fn take_lock(_name: &str, _wait: bool) -> Option<Lock> {
        Some(Lock { handle: 0 })
    }
    pub fn process_count(_image: &str) -> usize {
        0
    }
    pub fn windowed_count(_image: &str) -> usize {
        0
    }
    pub fn open_process(_pid: u32) -> Option<Process> {
        None
    }

    pub fn find(_image: &str) -> Option<Process> {
        None
    }
    pub fn running(_handle: isize) -> bool {
        false
    }
    pub fn exit_code(_handle: isize) -> Option<u32> {
        None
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

/// Take the lock `name`: at once or not at all, or (`wait`) whenever its holder
/// lets go. Hold the returned value for as long as the lock should be held, on
/// a thread that lives as long (the lock belongs to the thread that took it).
pub fn take_lock(name: &str, wait: bool) -> Option<Lock> {
    imp::take_lock(name, wait)
}

/// How many processes run the program `image` (e.g. "Wow.exe").
pub fn process_count(image: &str) -> usize {
    imp::process_count(image)
}

/// How many processes of `image` have a window open: a game that is closing
/// has dropped its window but still runs while it saves, and is not a client
/// any more (at a restart it would count as a second client beside the new one).
pub fn windowed_count(image: &str) -> usize {
    imp::windowed_count(image)
}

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
    fn a_lock_is_seen_by_everyone_and_taken_once() {
        let name = format!("WowCompanionTest{}", std::process::id());
        assert!(!lock_exists(&name));
        let held = take_lock(&name, false).expect("free");
        assert!(lock_exists(&name));
        // another thread (as another process would) cannot take it
        let again = std::thread::spawn({
            let name = name.clone();
            move || take_lock(&name, false).is_some()
        });
        assert!(!again.join().unwrap());
        drop(held);
    }

    #[test]
    fn processes_are_counted_by_name() {
        let me = std::env::current_exe().unwrap();
        let image = me.file_name().unwrap().to_string_lossy().to_string();
        assert!(process_count(&image) >= 1);
        assert_eq!(process_count("surely-not-running-12345.exe"), 0);
        assert_eq!(windowed_count(&image), 0, "a test runs with no window: running, not open");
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
pub struct Contained {
    #[allow(dead_code)]
    job: isize,
    port: isize,
    /// the port's handle in the first process, for `reclaim`
    lent: u64,
    hits: std::sync::atomic::AtomicU32,
}

impl Contained {
    /// Start `command` inside a new contained tree, with `flags` its creation
    /// flags: it is made suspended, put in the tree, then let run, so nothing it
    /// starts is ever outside. Never started uncontained: a tree the OS refuses
    /// is an error, and the process is ended.
    pub fn spawn(command: &mut Command, flags: u32, each: u64, total: u64) -> io::Result<(std::process::Child, Contained)> {
        contain::spawn(command, flags, each, total)
    }

    /// Start `command` inside a new contained tree on a hidden Win32 desktop
    /// (`WowCompanionHidden`), with its stdio wired to `stdin`, `stdout`, and
    /// `stderr`. Neither the process nor any descendant it spawns (even with
    /// `CREATE_NEW_CONSOLE` or `AllocConsole`) can show a window on the user's
    /// desktop or steal focus from the game. Returns the child's PID and tree.
    pub fn spawn_hidden(
        command: &Command,
        stdin: &std::fs::File,
        stdout: &std::fs::File,
        stderr: &std::fs::File,
        flags: u32,
        each: u64,
        total: u64,
    ) -> io::Result<(u32, Contained)> {
        contain::spawn_hidden(command, stdin, stdout, stderr, flags, each, total)
    }

    /// The port lent into the first process, as `lent()` said, taken back by
    /// another copy; None once that process is gone.
    pub fn reclaim(pid: u32, lent: u64) -> Option<Contained> {
        contain::reclaim(pid, lent)
    }

    /// The port's handle value in the tree's first process.
    pub fn lent(&self) -> u64 {
        self.lent
    }

    /// How many allocations the limits refused so far, as this copy has counted.
    pub fn memory_refused(&self) -> u32 {
        let new = contain::drain(self.port);
        self.hits.fetch_add(new, std::sync::atomic::Ordering::Relaxed) + new
    }

    /// End every process in this contained tree.
    pub fn terminate(&self) {
        contain::terminate(self.job);
    }
}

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
        os::windows::{io::AsRawHandle, process::CommandExt},
        process::{Child, Command},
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

    #[repr(C)]
    struct ThreadEntry {
        size: u32,
        usage: u32,
        thread: u32,
        owner: u32,
        base_priority: i32,
        delta_priority: i32,
        flags: u32,
    }

    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn CreateJobObjectW(attributes: *const c_void, name: *const u16) -> isize;
        fn SetInformationJobObject(job: isize, class: i32, info: *const c_void, size: u32) -> i32;
        fn AssignProcessToJobObject(job: isize, process: isize) -> i32;
        fn CreateIoCompletionPort(file: isize, existing: isize, key: usize, threads: u32) -> isize;
        fn GetQueuedCompletionStatus(port: isize, bytes: *mut u32, key: *mut usize, overlapped: *mut *mut c_void, millis: u32) -> i32;
        fn DuplicateHandle(from: isize, handle: isize, to: isize, out: *mut isize, access: u32, inherit: i32, options: u32) -> i32;
        fn GetCurrentProcess() -> isize;
        fn OpenProcess(access: u32, inherit: i32, pid: u32) -> isize;
        fn CreateToolhelp32Snapshot(flags: u32, pid: u32) -> isize;
        fn Thread32First(snapshot: isize, entry: *mut ThreadEntry) -> i32;
        fn Thread32Next(snapshot: isize, entry: *mut ThreadEntry) -> i32;
        fn OpenThread(access: u32, inherit: i32, thread: u32) -> isize;
        fn ResumeThread(thread: isize) -> u32;
        fn TerminateProcess(process: isize, exit_code: u32) -> i32;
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
    const CREATE_UNICODE_ENVIRONMENT: u32 = 0x0000_0400;
    const STARTF_USESHOWWINDOW: u32 = 0x0000_0001;
    const STARTF_USESTDHANDLES: u32 = 0x0000_0100;
    const SW_HIDE: u16 = 0;
    const DESKTOP_ALL_ACCESS: u32 = 0x000F_01FF;
    const PROCESS_MEMORY: u32 = 0x100;
    const JOB_MEMORY: u32 = 0x200;
    const PRIORITY_CLASS: u32 = 0x20;
    const BELOW_NORMAL: u32 = 0x4000;
    const EXTENDED_LIMITS: i32 = 9;
    const COMPLETION_PORT: i32 = 7;
    const MSG_PROCESS_MEMORY_LIMIT: u32 = 9;
    const MSG_JOB_MEMORY_LIMIT: u32 = 10;
    const DUPLICATE_SAME_ACCESS: u32 = 2;
    const PROCESS_DUP_HANDLE: u32 = 0x40;
    const SNAPTHREAD: u32 = 4;
    const THREAD_SUSPEND_RESUME: u32 = 2;

    fn last(what: &str) -> io::Error {
        let err = io::Error::last_os_error();
        io::Error::new(err.kind(), format!("{what}: {err}"))
    }

    pub fn spawn(command: &mut Command, flags: u32, each: u64, total: u64) -> io::Result<(Child, Contained)> {
        // SAFETY: each handle made here is owned by the Contained returned, or
        // closed by its drop on an error; the structs are the documented layouts
        unsafe {
            let job = CreateJobObjectW(std::ptr::null(), std::ptr::null());
            if job == 0 {
                return Err(last("no job object"));
            }
            let port = CreateIoCompletionPort(-1, 0, 0, 1);
            let mut tree = Contained { job, port, lent: 0, hits: Default::default() };
            if port == 0 {
                return Err(last("no completion port"));
            }
            let mut limits = Extended::default();
            limits.basic.flags = PROCESS_MEMORY | JOB_MEMORY | PRIORITY_CLASS;
            limits.basic.priority_class = BELOW_NORMAL;
            limits.process_memory = each as usize;
            limits.job_memory = total as usize;
            if SetInformationJobObject(job, EXTENDED_LIMITS, (&limits as *const Extended).cast(), size_of::<Extended>() as u32) == 0 {
                return Err(last("the job's limits refused"));
            }
            let info = PortInfo { key: std::ptr::null_mut(), port };
            if SetInformationJobObject(job, COMPLETION_PORT, (&info as *const PortInfo).cast(), size_of::<PortInfo>() as u32) == 0 {
                return Err(last("the job's port refused"));
            }
            let mut child = command.creation_flags(flags | CREATE_SUSPENDED).spawn()?;
            let handle = child.as_raw_handle() as isize;
            let mut lent = 0isize;
            let held = AssignProcessToJobObject(job, handle) != 0
                && DuplicateHandle(GetCurrentProcess(), port, handle, &mut lent, 0, 0, DUPLICATE_SAME_ACCESS) != 0;
            if !held {
                let err = last("not put in its job");
                let _ = child.kill();
                let _ = child.wait();
                return Err(err);
            }
            tree.lent = lent as u64;
            resume(child.id());
            Ok((child, tree))
        }
    }

    /// Lazily create (or open) the process-wide hidden desktop `WowCompanionHidden`.
    /// Its handle stays open for the lifetime of this process so the desktop remains
    /// valid for every child spawned onto it.
    fn hidden_desktop() -> Option<&'static [u16]> {
        use std::sync::OnceLock;
        static DESKTOP: OnceLock<Option<(isize, Vec<u16>)>> = OnceLock::new();
        DESKTOP
            .get_or_init(|| {
                let name: Vec<u16> = "WowCompanionHidden".encode_utf16().chain([0]).collect();
                // SAFETY: NUL-terminated desktop name; handle is intentionally kept open for process lifetime.
                let handle = unsafe {
                    CreateDesktopW(name.as_ptr(), std::ptr::null(), std::ptr::null(), 0, DESKTOP_ALL_ACCESS, std::ptr::null())
                };
                (handle != 0).then_some((handle, name))
            })
            .as_ref()
            .map(|(_, name)| name.as_slice())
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

    fn dup_inheritable(file: &std::fs::File) -> io::Result<isize> {
        let mut out = 0isize;
        // SAFETY: duplicating a valid open File handle into the current process as inheritable.
        let ok = unsafe {
            let me = GetCurrentProcess();
            DuplicateHandle(me, file.as_raw_handle() as isize, me, &mut out, 0, 1, DUPLICATE_SAME_ACCESS)
        };
        if ok == 0 { Err(last("duplicate stdio handle")) } else { Ok(out) }
    }

    pub fn spawn_hidden(
        command: &Command,
        stdin: &std::fs::File,
        stdout: &std::fs::File,
        stderr: &std::fs::File,
        flags: u32,
        each: u64,
        total: u64,
    ) -> io::Result<(u32, Contained)> {
        use std::os::windows::ffi::OsStrExt;
        // SAFETY: every Win32 handle created here is either owned by the returned Contained
        // or explicitly closed before returning (including on every error path).
        unsafe {
            let job = CreateJobObjectW(std::ptr::null(), std::ptr::null());
            if job == 0 {
                return Err(last("no job object"));
            }
            let port = CreateIoCompletionPort(-1, 0, 0, 1);
            let mut tree = Contained { job, port, lent: 0, hits: Default::default() };
            if port == 0 {
                return Err(last("no completion port"));
            }
            let mut limits = Extended::default();
            limits.basic.flags = PROCESS_MEMORY | JOB_MEMORY | PRIORITY_CLASS;
            limits.basic.priority_class = BELOW_NORMAL;
            limits.process_memory = each as usize;
            limits.job_memory = total as usize;
            if SetInformationJobObject(job, EXTENDED_LIMITS, (&limits as *const Extended).cast(), size_of::<Extended>() as u32) == 0 {
                return Err(last("the job's limits refused"));
            }
            let info = PortInfo { key: std::ptr::null_mut(), port };
            if SetInformationJobObject(job, COMPLETION_PORT, (&info as *const PortInfo).cast(), size_of::<PortInfo>() as u32) == 0 {
                return Err(last("the job's port refused"));
            }

            let h_in = dup_inheritable(stdin)?;
            let h_out = match dup_inheritable(stdout) {
                Ok(h) => h,
                Err(e) => { CloseHandle(h_in); return Err(e); }
            };
            let h_err = match dup_inheritable(stderr) {
                Ok(h) => h,
                Err(e) => { CloseHandle(h_in); CloseHandle(h_out); return Err(e); }
            };

            let (app, mut cmdline) = build_cmdline(command);
            let env = build_env(command);
            let cwd: Option<Vec<u16>> = command.get_current_dir().map(|p| p.as_os_str().encode_wide().chain([0]).collect());
            let mut desktop_buf: Option<Vec<u16>> = hidden_desktop().map(|s| s.to_vec());

            let mut si: StartupInfoW = std::mem::zeroed();
            si.cb = size_of::<StartupInfoW>() as u32;
            si.dw_flags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
            si.w_show_window = SW_HIDE;
            si.h_std_input = h_in;
            si.h_std_output = h_out;
            si.h_std_error = h_err;
            if let Some(ref mut d) = desktop_buf {
                si.lp_desktop = d.as_mut_ptr();
            }

            let mut pi: ProcessInformation = std::mem::zeroed();
            let created = CreateProcessW(
                app.as_ref().map_or(std::ptr::null(), |v| v.as_ptr()),
                cmdline.as_mut_ptr(),
                std::ptr::null(),
                std::ptr::null(),
                1,
                flags | CREATE_SUSPENDED | CREATE_UNICODE_ENVIRONMENT,
                env.as_ptr().cast(),
                cwd.as_ref().map_or(std::ptr::null(), |v| v.as_ptr()),
                &si,
                &mut pi,
            );
            CloseHandle(h_in);
            CloseHandle(h_out);
            CloseHandle(h_err);
            if created == 0 {
                return Err(last("CreateProcessW failed"));
            }

            let mut lent = 0isize;
            let held = AssignProcessToJobObject(job, pi.h_process) != 0
                && DuplicateHandle(GetCurrentProcess(), port, pi.h_process, &mut lent, 0, 0, DUPLICATE_SAME_ACCESS) != 0;
            if !held {
                let err = last("not put in its job");
                TerminateProcess(pi.h_process, 1);
                CloseHandle(pi.h_thread);
                CloseHandle(pi.h_process);
                return Err(err);
            }
            tree.lent = lent as u64;
            ResumeThread(pi.h_thread);
            CloseHandle(pi.h_thread);
            CloseHandle(pi.h_process);
            Ok((pi.dw_process_id, tree))
        }
    }

    /// Let every thread of process `pid` run (it was made suspended).
    fn resume(pid: u32) {
        // SAFETY: a thread snapshot walked with a sized entry; each thread opened
        // is resumed once and closed; the snapshot is closed
        unsafe {
            let snapshot = CreateToolhelp32Snapshot(SNAPTHREAD, 0);
            if snapshot == -1 || snapshot == 0 {
                return;
            }
            let mut entry: ThreadEntry = std::mem::zeroed();
            entry.size = size_of::<ThreadEntry>() as u32;
            let mut more = Thread32First(snapshot, &mut entry) != 0;
            while more {
                if entry.owner == pid {
                    let thread = OpenThread(THREAD_SUSPEND_RESUME, 0, entry.thread);
                    if thread != 0 {
                        ResumeThread(thread);
                        CloseHandle(thread);
                    }
                }
                more = Thread32Next(snapshot, &mut entry) != 0;
            }
            CloseHandle(snapshot);
        }
    }

    pub fn reclaim(pid: u32, lent: u64) -> Option<Contained> {
        // SAFETY: the process handle is closed here; the port duplicated is owned
        // by the Contained returned
        unsafe {
            let process = OpenProcess(PROCESS_DUP_HANDLE, 0, pid);
            if process == 0 {
                return None;
            }
            let mut port = 0isize;
            let ok = DuplicateHandle(process, lent as isize, GetCurrentProcess(), &mut port, 0, 0, DUPLICATE_SAME_ACCESS) != 0;
            CloseHandle(process);
            ok.then(|| Contained { job: 0, port, lent, hits: Default::default() })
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

    pub fn terminate(job: isize) {
        if job != 0 {
            // SAFETY: valid job handle owned by Contained
            unsafe {
                TerminateJobObject(job, 1);
            }
        }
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

    pub fn spawn(_command: &mut Command, _flags: u32, _each: u64, _total: u64) -> io::Result<(std::process::Child, Contained)> {
        Err(io::Error::new(io::ErrorKind::Unsupported, "not supported on this platform yet (Windows only for now)"))
    }
    pub fn spawn_hidden(
        _command: &Command,
        _stdin: &std::fs::File,
        _stdout: &std::fs::File,
        _stderr: &std::fs::File,
        _flags: u32,
        _each: u64,
        _total: u64,
    ) -> io::Result<(u32, Contained)> {
        Err(io::Error::new(io::ErrorKind::Unsupported, "not supported on this platform yet (Windows only for now)"))
    }
    pub fn reclaim(_pid: u32, _lent: u64) -> Option<Contained> {
        None
    }
    pub fn drain(_port: isize) -> u32 {
        0
    }
    pub fn terminate(_job: isize) {}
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

    #[test]
    fn a_process_that_exited_is_seen_to_have_exited() {
        let mut child = std::process::Command::new("python")
            .args(["-I", "-c", "import time; time.sleep(0.3)"])
            .stdout(std::process::Stdio::null())
            .spawn()
            .unwrap();
        let held = super::Process::open(child.id()).expect("child is running");
        assert!(held.running());
        child.wait().unwrap();
        assert!(!held.running());
    }

    /// How a process ended is read from a handle held while it ran, after its
    /// starter let go of its own: a crash's NTSTATUS whole.
    #[test]
    fn a_held_process_says_how_it_exited() {
        let mut child = std::process::Command::new("python")
            .args(["-I", "-c", "import ctypes, time; time.sleep(0.3); ctypes.windll.kernel32.ExitProcess(0xC00000FD)"])
            .stdout(std::process::Stdio::null())
            .spawn()
            .unwrap();
        let held = super::Process::open(child.id()).expect("it runs");
        assert_eq!(held.exit_code(), None, "it still runs");
        child.wait().unwrap();
        drop(child);
        assert_eq!(held.exit_code(), Some(0xC000_00FD));
    }

    /// A contained tree's process asking past its limit is refused alone, and
    /// the refusal is counted, by the tree and by a copy that took its port back.
    #[test]
    fn a_contained_tree_refuses_past_its_limit_and_counts_it() {
        const MB: u64 = 1 << 20;
        let grow = "x = []\ntry:\n    while True: x.append(bytearray(8 << 20))\nexcept MemoryError:\n    print(len(x) * 8)";
        let mut command = std::process::Command::new("python");
        command.args(["-I", "-c", grow]).stdout(std::process::Stdio::piped());
        let (child, tree) = super::Contained::spawn(&mut command, 0, 96 * MB, 128 * MB).expect("contained");
        let taken = super::Contained::reclaim(child.id(), tree.lent());
        let out = child.wait_with_output().unwrap();
        assert!(out.status.success(), "the refused allocation was the process's own MemoryError");
        let grown: u64 = String::from_utf8_lossy(&out.stdout).trim().parse().unwrap();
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
        let (pid, _tree) = super::Contained::spawn_hidden(
            &command,
            &stdin,
            &stdout,
            &stderr,
            0x0800_0000 | 0x0000_0200,
            256 * MB,
            512 * MB,
        )
        .expect("spawn_hidden");
        drop((stdin, stdout, stderr));
        let proc = super::Process::open(pid).expect("process handle");
        for _ in 0..100 {
            if !proc.running() {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(50));
        }
        assert!(!proc.running(), "child should have exited");
        assert_eq!(proc.exit_code(), Some(0));
        let out = std::fs::read_to_string(&out_path).unwrap();
        let err = std::fs::read_to_string(&err_path).unwrap();
        assert!(out.contains("desktop=WowCompanionHidden"), "expected hidden desktop, got: {out:?}");
        assert!(out.contains("stdin=ping-from-stdin"), "expected stdin passthrough, got: {out:?}");
        assert!(err.contains("err-ok"), "expected stderr passthrough, got: {err:?}");
        let _ = std::fs::remove_dir_all(&dir);
    }
}
