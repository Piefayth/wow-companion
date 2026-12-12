//! Restarts that never cut a request off: run from a copy, hand over.
//!
//! Windows will not let a running .exe be replaced, so `cargo build` failed while
//! the companion ran, and the only way onto a new build was to kill it, losing any
//! reply in flight. So `run` executes from a copy, with its DLLs, in
//! `%LOCALAPPDATA%\wow-companion\bin`, leaving the
//! real one free to rebuild; `restart` leaves a request, and the running copy acts
//! on it only when no request is in flight and no button is held: it starts the
//! newest build from its own folder and exits once that copy is ready.

use std::{env, fs, io, path::{Path, PathBuf}, sync::atomic::Ordering, thread, time::{Duration, Instant}};
use crate::lifecycle;
use wow_companion_voice as voice;

pub(crate) fn restart_request() -> io::Result<PathBuf> {
    Ok(wow_companion_settings::made_dir()?.join("restart.request"))
}

pub(crate) fn request_restart() -> io::Result<()> {
    fs::write(restart_request()?, "")?;
    println!("asked the companion to restart onto the newest build once it is idle");
    Ok(())
}


/// Copy the build aside into `bin\<name>\`: the exe as `<name>.exe` and every DLL
/// beside it (the streaming engine's sherpa-onnx and ONNX Runtime). A folder per
/// copy, because Windows locks a loaded DLL: during a restart's overlap the old
/// copy holds its own while the new one loads its own.
pub(crate) fn copy_aside(source: &Path, name: &str) -> io::Result<PathBuf> {
    let folder = wow_companion_settings::made_dir()?.join("bin").join(name);
    fs::create_dir_all(&folder)?;
    let exe = folder.join(format!("{name}.exe"));
    fs::copy(source, &exe)?;
    if let Some(beside) = source.parent() {
        for entry in fs::read_dir(beside)?.flatten() {
            let path = entry.path();
            if path.extension().is_some_and(|ext| ext.eq_ignore_ascii_case("dll")) {
                fs::copy(&path, folder.join(entry.file_name()))?;
            }
        }
    }
    Ok(exe)
}

/// Remove the copies in `bin` that are not running, keeping `keep`'s folder. A
/// copy's folder goes only once its exe could be deleted (a running exe cannot
/// be), so a running copy never loses a DLL it has not loaded yet.
fn clear_bin(keep: Option<&Path>) -> io::Result<()> {
    let Ok(entries) = fs::read_dir(wow_companion_settings::made_dir()?.join("bin")) else { return Ok(()) };
    for entry in entries.flatten() {
        let path = entry.path();
        if keep.is_some_and(|keep| keep.starts_with(&path)) {
            continue;
        }
        if path.is_dir() {
            let exes: Vec<PathBuf> = fs::read_dir(&path)
                .map(|inside| inside.flatten().map(|e| e.path()).filter(|p| p.extension().is_some_and(|ext| ext == "exe")).collect())
                .unwrap_or_default();
            if exes.iter().all(|exe| fs::remove_file(exe).is_ok()) {
                let _ = fs::remove_dir_all(&path);
            }
        } else {
            let _ = fs::remove_file(&path);
        }
    }
    Ok(())
}

/// Started from the build itself: copy it aside, run the copy, and step away.
/// Returns Some when this process handed over and should exit.
pub(crate) fn run_from_copy() -> io::Result<Option<io::Result<()>>> {
    if env::var_os(wow_companion_settings::SOURCE_EXE).is_some() {
        // a copy: the generations before it are done (each is 180 MB in debug);
        // a predecessor still exiting is locked and goes next time
        clear_bin(env::current_exe().ok().as_deref())?;
        return Ok(None);
    }
    let source = env::current_exe()?;
    // earlier copies: whichever are not running can go
    clear_bin(None)?;
    let copy = copy_aside(&source, &format!("companion-{}", std::process::id()))?;
    // Not waited on: a launcher that waited would itself be the running build,
    // holding the lock this exists to free. The copy inherits the console, so its
    // output still lands where the companion was started.
    std::process::Command::new(&copy)
        .args(env::args_os().skip(1))
        .env(wow_companion_settings::SOURCE_EXE, &source)
        .spawn()?;
    println!("running as {} (the build itself stays free to rebuild)", copy.display());
    Ok(Some(Ok(())))
}

/// A failed candidate must be gone before a later handover can release the mutex.
fn ready(child: &mut std::process::Child, flag: &Path, timeout: Duration) -> io::Result<()> {
    let deadline = Instant::now() + timeout;
    let result = (|| loop {
        if let Some(status) = child.try_wait()? {
            return Err(io::Error::other(format!("replacement exited with {status}")));
        }
        if Instant::now() >= deadline {
            return Err(io::Error::new(io::ErrorKind::TimedOut, "replacement did not become ready"));
        }
        if flag.try_exists()? && !voice::HOLDING.load(Ordering::SeqCst) {
            fs::remove_file(flag)?;
            return Ok(());
        }
        thread::sleep(Duration::from_millis(100));
    })();
    if result.is_err() {
        if child.try_wait()?.is_none() {
            child.kill()?;
            child.wait()?;
        }
        if flag.try_exists()? { fs::remove_file(flag)?; }
    }
    result
}

#[cfg(test)]
#[test]
fn late_replacement_cannot_inherit_a_later_handover() {
    let flag = env::temp_dir().join(format!("wc-ready-{}", std::process::id()));
    fs::write(&flag, "").unwrap();
    let mut cmd = std::process::Command::new("python");
    cmd.args(["-I", "-c", "import time; time.sleep(10)"]);
    let mut child = wow_companion_settings::platform::hide_window(&mut cmd).spawn().unwrap();
    assert_eq!(ready(&mut child, &flag, Duration::ZERO).unwrap_err().kind(), io::ErrorKind::TimedOut);
    assert!(child.try_wait().unwrap().is_some());
    assert!(!flag.exists());
}

pub(crate) fn watch_for_restart(args: Vec<String>) {
    let (Ok(request), Some(source)) = (restart_request(), env::var_os(wow_companion_settings::SOURCE_EXE)) else { return };
    loop {
        thread::sleep(Duration::from_secs(1));
        if !request.exists() || !lifecycle::idle() {
            continue;
        }
        // copy the new build now; if it is mid-build the copy fails, so try again
        let Ok(next) = copy_aside(Path::new(&source), &format!("companion-next-{}", std::process::id())) else {
            continue;
        };
        let _ = fs::remove_file(&request);
        println!("restarting onto the new build");
        // Both mics stay open until the replacement has its mutex handle.
        let flag = next.with_extension("ready");
        if let Err(err) = fs::remove_file(&flag) {
            if err.kind() != io::ErrorKind::NotFound {
                eprintln!("cannot clear {}: {err}", flag.display());
                continue;
            }
        }
        let mut cmd = std::process::Command::new(&next);
        cmd.args(&args)
            .env(wow_companion_settings::SOURCE_EXE, &source)
            .env("WOW_COMPANION_READY_FILE", &flag);
        let mut child = match wow_companion_settings::platform::hide_window(&mut cmd).spawn() {
            Ok(child) => child,
            Err(err) => {
                eprintln!("restart failed: {err}");
                continue;
            }
        };
        if let Err(err) = ready(&mut child, &flag, Duration::from_secs(120)) {
            eprintln!("restart failed, still running this build: {err}");
            continue;
        }
        lifecycle::wind_down();
        println!("handed over to the new build");
        lifecycle::exited("handover");
        crate::logfile::exit(0);
    }
}
