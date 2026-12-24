//! Run from a private copy. On a restart request the incumbent waits for
//! idle, starts a fresh copy and exits once that copy is ready.

mod build;
pub(crate) use build::{companion_copy, copy_aside};
use build::restart_request;

use std::{env, fs, io, path::{Path, PathBuf}, sync::atomic::Ordering, thread, time::{Duration, Instant}};
use crate::lifecycle;
use wow_companion_voice as voice;

/// Written even with no companion serving: one still starting claims it, and a
/// later start drops it (`companion_copy`).
pub(crate) fn request_restart() -> io::Result<()> {
    fs::write(restart_request()?, "")?;
    println!("{}", if lifecycle::serves_here() {
        "asked the companion to restart onto the newest build once it is idle"
    } else {
        "no companion is running; the next one starts on the newest build"
    });
    Ok(())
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
    let copy = companion_copy(&source)?;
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
        let error = requests.claim(&request, || ready(&mut candidate, &flag, Duration::from_secs(5), &incumbent, || true)).unwrap_err();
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

/// Wait up to `timeout` for the candidate's flag, then take no new press and wait
/// until `idle`: a held press ends when the player lets go. The candidate has to
/// outlast that wait; if it does not, this companion listens again.
/// A failed candidate must be gone before a later handover can release the mutex.
fn ready(child: &mut std::process::Child, flag: &Path, timeout: Duration, lifetime: &lifecycle::Lifetime, idle: impl Fn() -> bool) -> io::Result<()> {
    let deadline = Instant::now() + timeout;
    let mut deaf = false;
    let result = (|| loop {
        if let Some(status) = child.try_wait()? {
            return Err(io::Error::other(format!("replacement exited with {status}")));
        }
        if let Some(why) = lifetime.exit() { return Err(io::Error::other(why)); }
        if !deaf {
            if Instant::now() >= deadline {
                return Err(io::Error::new(io::ErrorKind::TimedOut, "replacement did not become ready"));
            }
            if flag.try_exists()? {
                deaf = true;
                voice::DEAF.store(true, Ordering::SeqCst);
            }
        }
        if deaf && idle() {
            fs::remove_file(flag)?;
            return Ok(());
        }
        thread::sleep(Duration::from_millis(100));
    })();
    if result.is_err() {
        if deaf { voice::DEAF.store(false, Ordering::SeqCst); }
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
    assert_eq!(ready(&mut child, &flag, Duration::ZERO, &lifecycle::Lifetime::from_identity(None).unwrap(), || true).unwrap_err().kind(), io::ErrorKind::TimedOut);
    assert!(child.try_wait().unwrap().is_some());
    assert!(!flag.exists());
}

#[cfg(test)]
#[test]
fn a_held_press_outlasts_the_deadline_and_a_lost_replacement() {
    let flag = env::temp_dir().join(format!("wc-held-press-{}", std::process::id()));
    let lifetime = lifecycle::Lifetime::from_identity(None).unwrap();
    let timeout = Duration::from_millis(500);
    let candidate = |seconds: u32| {
        fs::write(&flag, "").unwrap();
        let mut cmd = std::process::Command::new("python");
        cmd.args(["-I", "-c", &format!("import time; time.sleep({seconds})")]);
        wow_companion_settings::platform::hide_window(&mut cmd).spawn().unwrap()
    };
    let deaf = || voice::DEAF.load(Ordering::SeqCst);

    let mut child = candidate(60);
    let held = Instant::now();
    let released = || { assert!(deaf(), "no new press while the old one ends"); held.elapsed() > timeout * 2 };
    let result = ready(&mut child, &flag, timeout, &lifetime, released);
    child.kill().unwrap();
    child.wait().unwrap();
    result.unwrap();
    assert!(held.elapsed() > timeout * 2 && deaf() && !flag.exists());

    let mut child = candidate(1);
    let error = ready(&mut child, &flag, timeout, &lifetime, || false).unwrap_err();
    assert!(error.to_string().contains("replacement exited"), "{error}");
    assert!(!deaf() && !flag.exists(), "the incumbent listens again");
}

#[derive(Default)]
pub(crate) struct Requests {
    failure: Option<io::ErrorKind>,
}

impl Requests {
    /// The copy this one handed over to, ready to take the lock as this one exits.
    pub(crate) fn replace(&mut self, lifetime: &lifecycle::Lifetime, idle: fn() -> bool) -> Option<lifecycle::Instance> {
        let (Ok(request), Some(source)) = (restart_request(), env::var_os(wow_companion_settings::SOURCE_EXE)) else { return None };
        self.claim(&request, || handover(Path::new(&source), lifetime, idle)).unwrap_or_else(|err| {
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

fn handover(source: &Path, lifetime: &lifecycle::Lifetime, idle: fn() -> bool) -> io::Result<lifecycle::Instance> {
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
    ready(&mut child, &flag, Duration::from_secs(120), lifetime, idle)?;
    Ok(next)
}
