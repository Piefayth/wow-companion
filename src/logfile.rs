//! Everything the companion prints also goes to
//! `%LOCALAPPDATA%\wow-companion\companion.log`, so a player who started it
//! hidden (the watcher, `start`) still has a record when something goes wrong.
//! Companion, crash and failure logs keep one previous file as `x.1.log`.
//! The audit writer rotates its own two logs to `x.old.log`.
//!
//! How: the process's stdout and stderr handles are swapped for pipes, and a
//! thread per pipe copies what arrives to the original handle and to the file.
//! Rust's println! looks the handle up on every write, so it follows the swap.
//! C code that captured the console at startup (Whisper's own prints) still
//! reaches the console only. Every exit is `exit`, which lets the copiers finish.

use std::{fs, path::PathBuf, sync::{Arc, Mutex}, thread, time::{SystemTime, UNIX_EPOCH}};

use std::io::Write;

const ROTATE_AT: u64 = 4 * 1024 * 1024;
// Use the console pipe drain's existing five-second exit budget for each writer.
const DRAIN_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(5);

struct LogFile {
    path: PathBuf,
    file: Option<fs::File>,
    len: u64,
}

impl LogFile {
    fn open(path: PathBuf) -> LogFile {
        let file = fs::OpenOptions::new().create(true).append(true).open(&path).ok();
        let len = file.as_ref().and_then(|f| f.metadata().ok()).map(|m| m.len()).unwrap_or(0);
        LogFile { path, file, len }
    }

    fn write(&mut self, bytes: &[u8]) {
        if self.len + bytes.len() as u64 > ROTATE_AT {
            self.file = None;
            let older = self.path.with_extension("1.log");
            let _ = fs::remove_file(&older);
            let _ = fs::rename(&self.path, &older);
            *self = LogFile::open(self.path.clone());
        }
        if let Some(file) = &mut self.file {
            if file.write_all(bytes).is_ok() {
                self.len += bytes.len() as u64;
            }
        }
    }
}

pub(crate) fn path() -> Option<PathBuf> {
    wow_companion_settings::made_dir().ok().map(|dir| dir.join("companion.log"))
}

/// Now, as "2026-11-11 03:12:45 UTC" (no time zone database here).
pub(crate) fn stamp() -> String {
    let secs = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or_default() as i64;
    let (days, rest) = (secs.div_euclid(86_400), secs.rem_euclid(86_400));
    // days since 1970-01-01 to a civil date (Howard Hinnant's algorithm)
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = yoe + era * 400 + if month <= 2 { 1 } else { 0 };
    format!("{year:04}-{month:02}-{day:02} {:02}:{:02}:{:02} UTC", rest / 3600, rest % 3600 / 60, rest % 60)
}

pub(crate) const CRASHES: &str = "crash.log";
pub(crate) const FAILURES: &str = "failures.log";

/// One stamped line added to the log `name` in the companion's folder.
pub(crate) fn append(name: &str, text: &str) {
    let Ok(dir) = wow_companion_settings::made_dir() else { return };
    LogFile::open(dir.join(name)).write(format!("{} {text}\n", stamp()).as_bytes());
}

/// What failed without a panic (an agent run, a tool's tick, a commit, an extension that would
/// not start, the watcher giving up): `failures.log`; crash.log holds panics only.
pub(crate) fn failed(text: &str) {
    append(FAILURES, text);
}

/// Start copying stdout and stderr into the log. Once per process.
pub(crate) fn tee() {
    let Some(path) = path() else { return };
    let log = Arc::new(Mutex::new(LogFile::open(path)));
    {
        let mut log = log.lock().unwrap();
        let line = format!("\n---- companion {} started (pid {}) ----\n", stamp(), std::process::id());
        log.write(line.as_bytes());
    }
    imp::swap(log);
}

/// Every exit of the process, the only `process::exit`: the mic closed first
/// (`voice::close`: an exit skips other threads' destructors, and an abandoned
/// hands-free stream can wedge the link), then what it printed is in the log.
/// A copier thread reads its pipe on its own time, so an exit straight after a
/// print lost the print's end (a start's error logged as a bare "error: ",
/// 2026-12-06).
pub(crate) fn exit(code: i32) -> ! {
    wow_companion_voice::close();
    crate::audit::close(DRAIN_TIMEOUT);
    imp::drain();
    std::process::exit(code);
}

/// Written into each pipe by `drain` once the process's handles point back at the
/// console: the copier has copied everything before it when it reaches it. A NUL
/// starts it, which printed text never holds.
#[cfg_attr(not(windows), allow(dead_code))]
const END: &[u8] = b"\0wow-companion: log ends\0";

/// What of `held` (bytes kept back from the last read) and `bytes` goes out now,
/// and whether `END` was among them: everything before `END`, else everything but
/// a tail that may be its start (kept in `held` for the next read).
#[cfg_attr(not(windows), allow(dead_code))]
fn take(held: &mut Vec<u8>, bytes: &[u8]) -> (Vec<u8>, bool) {
    held.extend_from_slice(bytes);
    if let Some(at) = held.windows(END.len()).position(|window| window == END) {
        let out = held[..at].to_vec();
        held.clear();
        return (out, true);
    }
    let keep = (1..END.len().min(held.len() + 1)).rev().find(|&n| held.ends_with(&END[..n])).unwrap_or(0);
    let out = held.drain(..held.len() - keep).collect();
    (out, false)
}

#[cfg(windows)]
mod imp {
    use super::*;
    use std::{ffi::c_void, sync::mpsc};

    const STD_OUTPUT_HANDLE: u32 = -11i32 as u32;
    const STD_ERROR_HANDLE: u32 = -12i32 as u32;

    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn CreatePipe(read: *mut isize, write: *mut isize, attributes: *const c_void, size: u32) -> i32;
        fn GetStdHandle(id: u32) -> isize;
        fn SetStdHandle(id: u32, handle: isize) -> i32;
        fn ReadFile(handle: isize, buffer: *mut u8, len: u32, read: *mut u32, overlapped: *mut c_void) -> i32;
        fn WriteFile(handle: isize, buffer: *const u8, len: u32, written: *mut u32, overlapped: *mut c_void) -> i32;
        fn GetConsoleMode(handle: isize, mode: *mut u32) -> i32;
        fn WriteConsoleW(handle: isize, buffer: *const u16, len: u32, written: *mut u32, reserved: *const c_void) -> i32;
    }

    /// Each swapped handle: its id, the handle it had, the pipe's write end, and
    /// word from its copier once it has reached `END`.
    struct Swapped {
        id: u32,
        original: isize,
        write: isize,
        done: mpsc::Receiver<()>,
    }

    static SWAPPED: Mutex<Vec<Swapped>> = Mutex::new(Vec::new());

    pub(super) fn swap(log: Arc<Mutex<LogFile>>) {
        for id in [STD_OUTPUT_HANDLE, STD_ERROR_HANDLE] {
            let (mut read, mut write) = (0isize, 0isize);
            // SAFETY: plain handle calls; the pipe's ends live for the process
            unsafe {
                let original = GetStdHandle(id);
                if CreatePipe(&mut read, &mut write, std::ptr::null(), 1 << 20) == 0 {
                    continue;
                }
                if SetStdHandle(id, write) == 0 {
                    continue;
                }
                let log = Arc::clone(&log);
                let (tell, done) = mpsc::channel();
                thread::spawn(move || {
                    copy(read, original, &log);
                    let _ = tell.send(());
                });
                SWAPPED.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).push(Swapped { id, original, write, done });
            }
        }
    }

    /// The handles back to what the process had, then `END` down each pipe, and
    /// wait for its copier to reach it. The wait is bounded only for a console
    /// that stopped taking writes.
    pub(super) fn drain() {
        let swapped = std::mem::take(&mut *SWAPPED.lock().unwrap_or_else(|poisoned| poisoned.into_inner()));
        for pipe in &swapped {
            let mut written = 0u32;
            // SAFETY: plain handle calls on handles this module made or was given
            unsafe {
                SetStdHandle(pipe.id, pipe.original);
                WriteFile(pipe.write, END.as_ptr(), END.len() as u32, &mut written, std::ptr::null_mut());
            }
        }
        for pipe in swapped {
            let _ = pipe.done.recv_timeout(DRAIN_TIMEOUT);
        }
    }

    /// Copy what arrives on `read` to the console (or file) the process had,
    /// and to the log, until `END`. Whole UTF-8 sequences only reach a console,
    /// which takes UTF-16.
    fn copy(read: isize, original: isize, log: &Mutex<LogFile>) {
        let mut buffer = vec![0u8; 64 * 1024];
        let mut held: Vec<u8> = Vec::new();
        let mut pending: Vec<u8> = Vec::new();
        let mut mode = 0u32;
        // SAFETY: the original handle is only asked whether it is a console
        let console = original != 0 && original != -1 && unsafe { GetConsoleMode(original, &mut mode) } != 0;
        loop {
            let mut got = 0u32;
            // SAFETY: reads into a buffer of the length given
            let ok = unsafe { ReadFile(read, buffer.as_mut_ptr(), buffer.len() as u32, &mut got, std::ptr::null_mut()) };
            if ok == 0 || got == 0 {
                return;
            }
            let (bytes, ended) = take(&mut held, &buffer[..got as usize]);
            log.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).write(&bytes);
            if original != 0 && original != -1 {
                if console {
                    pending.extend_from_slice(&bytes);
                    // all of it, unless it ends partway through a character (the
                    // rest of which is in the next read); bytes that are simply not
                    // UTF-8 are written as replacement characters
                    let whole = match std::str::from_utf8(&pending) {
                        Err(err) if err.error_len().is_none() => err.valid_up_to(),
                        _ => pending.len(),
                    };
                    let text: Vec<u16> = String::from_utf8_lossy(&pending[..whole]).encode_utf16().collect();
                    let mut written = 0u32;
                    // SAFETY: writes the UTF-16 buffer of the length given
                    unsafe { WriteConsoleW(original, text.as_ptr(), text.len() as u32, &mut written, std::ptr::null()) };
                    pending.drain(..whole);
                } else {
                    let mut written = 0u32;
                    // SAFETY: writes the bytes just read to the handle the process had
                    unsafe { WriteFile(original, bytes.as_ptr(), bytes.len() as u32, &mut written, std::ptr::null_mut()) };
                }
            }
            if ended {
                return;
            }
        }
    }
}

#[cfg(not(windows))]
mod imp {
    use super::*;
    pub(super) fn swap(_log: Arc<Mutex<LogFile>>) {
        // not supported yet: the console output is all there is
    }
    pub(super) fn drain() {}
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_pipe_is_copied_up_to_its_end_whatever_the_reads_cut() {
        let text = b"error: the streaming model would not load\n";
        let mut stream = text.to_vec();
        stream.extend_from_slice(END);
        stream.extend_from_slice(b"after");
        for cut in 1..stream.len() {
            let mut held = Vec::new();
            let (mut out, mut ended) = take(&mut held, &stream[..cut]);
            if !ended {
                let (rest, end) = take(&mut held, &stream[cut..]);
                out.extend(rest);
                ended = end;
            }
            assert!(ended, "cut at {cut}");
            assert_eq!(out, text, "cut at {cut}");
        }
        let mut held = Vec::new();
        assert_eq!(take(&mut held, b"plain"), (b"plain".to_vec(), false));
        assert!(held.is_empty());
    }

    /// `exit` closes the mic; a process ended anywhere else would skip it.
    #[test]
    fn the_process_ends_only_through_exit() {
        fn sources(dir: &std::path::Path, found: &mut Vec<PathBuf>) {
            for entry in fs::read_dir(dir).unwrap().flatten() {
                let path = entry.path();
                if path.is_dir() { sources(&path, found) } else if path.extension().is_some_and(|ext| ext == "rs") { found.push(path) }
            }
        }
        let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("src");
        let mut found = Vec::new();
        sources(&root, &mut found);
        let ending = ["process::exit(", "process::abort("];
        let elsewhere: Vec<_> = found.iter()
            .filter(|path| !path.ends_with("logfile.rs"))
            .filter(|path| fs::read_to_string(path).is_ok_and(|text| ending.iter().any(|call| text.contains(call))))
            .collect();
        assert!(elsewhere.is_empty(), "the process ends outside logfile::exit in {elsewhere:?}");
        assert!(!found.is_empty());
    }

    #[test]
    fn the_log_rotates_into_one_older_file() {
        let dir = std::env::temp_dir().join(format!("wc-log-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("companion.log");
        let mut log = LogFile::open(path.clone());
        let chunk = vec![b'x'; 1024 * 1024];
        for _ in 0..9 {
            log.write(&chunk);
        }
        let now = fs::metadata(&path).unwrap().len();
        let older = fs::metadata(dir.join("companion.1.log")).unwrap().len();
        assert!(now <= ROTATE_AT && older <= ROTATE_AT, "{now} {older}");
        assert!(now > 0 && older > 0);
        let _ = fs::remove_dir_all(&dir);
    }
}
