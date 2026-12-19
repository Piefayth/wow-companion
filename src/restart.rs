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

/// A request an older release left (takeover, after migrating v0.6.4's records):
/// it names no build of this one, so it would only spend a handover attempt.
pub(crate) fn forget_request() -> io::Result<()> {
    match fs::remove_file(restart_request()?) {
        Err(err) if err.kind() == io::ErrorKind::NotFound => Ok(()),
        result => result,
    }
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

/// The mutex callback signals the incumbent. Until this check succeeds,
/// nothing may announce a handover or replace a recovery file.
pub(crate) fn acquire(addons: &Path, agents: bool) -> io::Result<wow_companion_settings::platform::Lock> {
    let local = wow_companion_settings::resolve_dir()?;
    wow_companion_settings::Settings::read()?;
    wow_companion_settings::blizzard::read()?;
    wow_companion_settings::harvest::read()?;
    crate::runs::inventory(&local)?;
    crate::inbox::preflight(&local, addons, agents)?;
    lifecycle::hold()
}

#[test]
fn an_undeletable_restart_is_reported_once_and_claimed_after_release() {
    let request = env::temp_dir().join(format!("wc-held-restart-{}", std::process::id()));
    fs::create_dir(&request).unwrap();
    let mut requests = Requests::default();
    let first = requests.claim(&request, || -> io::Result<()> { panic!("unclaimed restart") });
    let second = requests.claim(&request, || -> io::Result<()> { panic!("unclaimed restart") });
    fs::remove_dir(&request).unwrap();
    fs::write(&request, "").unwrap();
    assert!(requests.claim(&request, || Ok(())).unwrap().is_some());
    assert!(first.is_err());
    assert!(second.unwrap().is_none());
}

#[test]
fn incompatible_candidate_leaves_the_incumbent_running() {
    let root = env::temp_dir().join(format!("wc-preflight-{}", std::process::id()));
    let local = root.join("wow-companion");
    let mut requests = Requests::default();
    let flag = root.join("ready");
    fs::create_dir_all(&local).unwrap();
    fs::create_dir_all(root.join("Interface/AddOns").join(crate::inbox::MAILBOX)).unwrap();
    for (name, broken) in [("ledger.json", r#"{"v":99}"#), ("inbox.json", "{"), ("blizzard.toml", "[")] {
        let path = local.join(name);
        fs::write(&path, broken).unwrap();
        let mut candidate = std::process::Command::new(env::current_exe().unwrap())
            .args(["--exact", "restart::candidate", "--ignored"])
            .env_remove(wow_companion_settings::DATA_DIR)
            .env("LOCALAPPDATA", &root).env("WOW_COMPANION_READY_FILE", &flag)
            .env("WC_TEST_CANDIDATE", &root).stdout(std::process::Stdio::piped()).spawn().unwrap();
        let incumbent = lifecycle::Lifetime::from_identity(None).unwrap();
        let request = local.join("restart.request");
        fs::write(&request, "").unwrap();
        let error = requests.claim(&request, || ready(&mut candidate, &flag, Duration::from_secs(5), &incumbent)).unwrap_err();
        assert!(error.to_string().contains("replacement exited"), "{error}");
        assert!(requests.claim(&request, || -> io::Result<()> { panic!("repeated a refused handover") }).unwrap().is_none());
        let output = candidate.wait_with_output().unwrap();
        assert!(output.status.success() && String::from_utf8_lossy(&output.stdout).contains("1 passed"));
        assert!(incumbent.exit().is_none() && !flag.exists());
        assert_eq!(fs::read_to_string(&path).unwrap(), broken);
        fs::remove_file(path).unwrap();
    }
    fs::remove_dir_all(root).unwrap();
}

#[test]
#[ignore = "spawned by incompatible_candidate_leaves_the_incumbent_running"]
fn candidate() {
    let root = PathBuf::from(env::var_os("WC_TEST_CANDIDATE").unwrap());
    let err = acquire(&root.join("Interface/AddOns"), true).err().unwrap();
    assert_eq!(err.kind(), io::ErrorKind::InvalidData);
    assert!(!root.join("ready").exists());
}

/// A failed candidate must be gone before a later handover can release the mutex.
fn ready(child: &mut std::process::Child, flag: &Path, timeout: Duration, lifetime: &lifecycle::Lifetime) -> io::Result<()> {
    let deadline = Instant::now() + timeout;
    let result = (|| loop {
        if let Some(status) = child.try_wait()? {
            return Err(io::Error::other(format!("replacement exited with {status}")));
        }
        if let Some(why) = lifetime.exit() { return Err(io::Error::other(why)); }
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
    assert_eq!(ready(&mut child, &flag, Duration::ZERO, &lifecycle::Lifetime::from_identity(None).unwrap()).unwrap_err().kind(), io::ErrorKind::TimedOut);
    assert!(child.try_wait().unwrap().is_some());
    assert!(!flag.exists());
}

#[derive(Default)]
pub(crate) struct Requests {
    failure: Option<io::ErrorKind>,
}

impl Requests {
    /// The copy this one handed over to, ready to take the lock as this one exits.
    pub(crate) fn replace(&mut self, lifetime: &lifecycle::Lifetime) -> Option<lifecycle::Instance> {
        let (Ok(request), Some(source)) = (restart_request(), env::var_os(wow_companion_settings::SOURCE_EXE)) else { return None };
        self.claim(&request, || handover(Path::new(&source), lifetime)).unwrap_or_else(|err| {
            eprintln!("restart failed, still running this build: {err}");
            None
        })
    }

    // Keep trying a blocked claim, reporting only changes. Once claimed,
    // one request buys one attempt even if the replacement refuses to run.
    fn claim<T>(&mut self, request: &Path, attempt: impl FnOnce() -> io::Result<T>) -> io::Result<Option<T>> {
        match fs::remove_file(request) {
            Err(err) if err.kind() == io::ErrorKind::NotFound => {
                self.failure = None;
                Ok(None)
            }
            Err(err) if self.failure.replace(err.kind()) == Some(err.kind()) => Ok(None),
            Err(err) => Err(err),
            Ok(()) => {
                self.failure = None;
                attempt().map(Some)
            }
        }
    }
}

fn handover(source: &Path, lifetime: &lifecycle::Lifetime) -> io::Result<lifecycle::Instance> {
    let next = copy_aside(source, &format!("companion-next-{}", std::process::id()))?;
    println!("restarting onto the new build");
    // The candidate validates recovery before signalling from the mutex callback.
    let flag = next.with_extension("ready");
    if let Err(err) = fs::remove_file(&flag) {
        if err.kind() != io::ErrorKind::NotFound {
            return Err(err);
        }
    }
    let mut cmd = std::process::Command::new(&next);
    cmd.args(env::args_os().skip(1))
        .env(wow_companion_settings::SOURCE_EXE, source)
        .env("WOW_COMPANION_READY_FILE", &flag);
    let mut child = wow_companion_settings::platform::hide_window(&mut cmd).spawn()?;
    // named before it can take the lock, for the exit record (lifecycle::handover)
    let Some(next) = wow_companion_settings::platform::Process::open(child.id()).map(|process| lifecycle::Instance::of(&process)) else {
        child.kill()?;
        child.wait()?;
        return Err(io::Error::other("the replacement's process could not be named"));
    };
    ready(&mut child, &flag, Duration::from_secs(120), lifetime)?;
    Ok(next)
}
