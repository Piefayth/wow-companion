//! Process identity for the selected install and for global mailbox admission.

use std::{io, path::{Path, PathBuf}, sync::Mutex};

use wow_companion_settings::platform::Process;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Identity {
    None,
    Single { pid: u32, created: u64 },
    Multiple,
    Unknown,
}

#[derive(Default)]
struct Observation {
    identity: Option<Identity>,
    process: Option<Process>,
}

static GAME: Mutex<Observation> = Mutex::new(Observation { identity: None, process: None });

fn executable(addons: &Path) -> io::Result<PathBuf> {
    let folder = wow_companion_settings::client_dir(addons)
        .ok_or_else(|| io::Error::other("missing client folder"))?;
    Ok(folder.join("Wow.exe"))
}

/// Recheck the image on the open handle, since a snapshot PID can be reused.
fn matches_client(exe: &Path, process: &Process) -> io::Result<bool> {
    Ok(process.executable()?.canonicalize()? == exe.canonicalize()? && process.running())
}

/// Maintenance requires this install to be closed. Launch still requires a sole client.
pub(crate) fn client(addons: &Path) -> io::Result<Option<Process>> {
    client_in(&executable(addons)?, &Process::matching("Wow.exe")?)
}

fn client_in(exe: &Path, ids: &[u32]) -> io::Result<Option<Process>> {
    for &pid in ids {
        let process = Process::open(pid).ok_or_else(|| io::Error::other("cannot inspect game process"))?;
        if matches_client(exe, &process)? {
            if ids.len() != 1 {
                return Err(io::Error::other("cannot verify a sole running client"));
            }
            return Ok(Some(process));
        }
    }
    Ok(None)
}

/// A window count misses loading clients. A cached handle misses a second client.
pub(crate) fn identity(addons: &Path) -> Identity {
    observe(&GAME, Process::matching("Wow.exe").as_deref().ok(), |p| verify(addons, p))
}

fn observe(cache: &Mutex<Observation>, ids: Option<&[u32]>, verify: impl FnOnce(&Process) -> Option<Identity>) -> Identity {
    let mut process = None;
    let identity = match ids {
        None => Identity::Unknown,
        Some([]) => Identity::None,
        Some([pid]) => {
            process = Process::open(*pid);
            process.as_ref().and_then(verify).unwrap_or(Identity::Unknown)
        }
        Some(_) => Identity::Multiple,
    };
    *cache.lock().unwrap_or_else(|p| p.into_inner()) = Observation { identity: Some(identity), process };
    identity
}

fn verify(addons: &Path, process: &Process) -> Option<Identity> {
    matches_client(&executable(addons).ok()?, process).ok()?
        .then(|| Identity::Single { pid: process.pid, created: process.started() })
}

/// A hint to re-read, never authority to publish. The periodic client check
/// also observes arrivals and the end of a multiple-client refusal.
pub(crate) fn latest() -> Option<Identity> {
    let guard = GAME.lock().unwrap_or_else(|p| p.into_inner());
    if let Some(Identity::Single { created, .. }) = guard.identity
        && !guard.process.as_ref().is_some_and(|p| p.started() == created && p.running()) {
        return Some(Identity::None);
    }
    guard.identity
}

pub(crate) fn supported(addons: &Path) -> std::io::Result<bool> {
    Ok(version(addons)?.is_some())
}

/// Only a single active Forever product identifies the client build.
pub(crate) fn version(addons: &Path) -> std::io::Result<Option<String>> {
    let Some(root) = wow_companion_settings::game_root(addons) else { return Ok(None) };
    wc_casc::Build::version(root)
}

/// When the running game started, or None when it does not run.
pub(crate) fn started() -> Option<u64> {
    started_of(&GAME, "Wow.exe")
}

/// A loading game can lose its window while its process is still running.
fn started_of(cache: &Mutex<Observation>, image: &str) -> Option<u64> {
    let lock = || cache.lock().unwrap_or_else(|p| p.into_inner());
    if let Some(process) = lock().process.as_ref().filter(|p| p.running()) { return Some(process.started()) }
    let found = Process::find(image);
    let mut held = lock();
    if !held.process.as_ref().is_some_and(Process::running) { held.process = found; }
    held.process.as_ref().map(Process::started)
}

/// Whether the game runs: a process of it has not exited.
pub(crate) fn running() -> bool {
    started().is_some()
}

/// Count only windowed clients for the warning, checking all clients for Mail.
pub(crate) fn clients(addons: &Path) -> usize {
    let ids = Process::matching("Wow.exe");
    observe(&GAME, ids.as_deref().ok(), |p| verify(addons, p));
    wow_companion_settings::platform::windowed_count(&ids.unwrap_or_default())
}


#[cfg(all(test, windows))]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn only_a_verified_other_client_leaves_the_install_closed() -> io::Result<()> {
        let dir = tempfile::tempdir()?;
        let other = executable(&dir.path().join("Interface/AddOns"))?;
        fs::File::create(&other)?;
        let local = std::env::current_exe()?;
        let pid = std::process::id();
        assert!(client_in(&other, &[pid])?.is_none());
        assert_eq!(client_in(&local, &[pid])?.unwrap().pid, pid);
        assert!(client_in(&local, &[pid, 0]).is_err());
        assert!(client_in(&other, &[0]).is_err());
        Ok(())
    }

    #[test]
    fn process_verification_never_holds_the_handle_cache() {
        let cache = Mutex::new(Observation::default());
        let pid = std::process::id();
        let seen = observe(&cache, Some(&[pid]), |process| {
            assert!(cache.try_lock().is_ok());
            Some(Identity::Single { pid, created: process.started() })
        });
        assert!(matches!(seen, Identity::Single { .. }));
    }

    #[test]
    fn the_launcher_must_identify_one_supported_forever_build() {
        let dir = std::env::temp_dir().join(format!("wc-product-{}", std::process::id()));
        fs::create_dir(&dir).unwrap();
        let addons = dir.join("_forever_/Interface/AddOns");
        let manifest = dir.join(".build.info");
        for (rows, ok) in [
            ("wowf|1|1.60.1.71346", true),
            ("wowf|1|1.60.1.71427", true),
            ("wowf|1|", false),
            ("wowf|0|1.60.1.71346", false),
            ("wow|1|1.60.1.71346", false),
            ("wowf|1|1.60.1.71346\nwowf|1|1.60.1.71427", false),
        ] {
            fs::write(&manifest, format!("Product!STRING|Active!DEC|Version!STRING\n{rows}")).unwrap();
            assert_eq!(supported(&addons).unwrap(), ok);
        }
        fs::remove_dir_all(dir).unwrap();
    }

    /// A process with no window (as a game ghosted while it loads shows none of its
    /// own) runs until it has exited, and only then reads as gone.
    #[test]
    fn the_game_runs_until_its_process_exits_window_or_not() {
        let dir = std::env::temp_dir().join(format!("wc-game-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let image = format!("wc-game-{}.exe", std::process::id());
        let exe = dir.join(&image);
        let system = std::env::var_os("SystemRoot").map(std::path::PathBuf::from).unwrap_or_else(|| r"C:\Windows".into());
        fs::copy(system.join("System32").join("PING.EXE"), &exe).unwrap();
        let mut child = std::process::Command::new(&exe)
            .args(["-n", "3", "127.0.0.1"])
            .stdout(std::process::Stdio::null())
            .spawn()
            .unwrap();
        let held = Mutex::new(Observation::default());
        assert!(started_of(&held, &image).is_some());
        assert_eq!(wow_companion_settings::platform::windowed_count(&[child.id()]), 0, "no window");
        assert!(started_of(&held, &image).is_some(), "running with no window");
        child.wait().unwrap();
        assert!(started_of(&held, &image).is_none(), "gone once exited");
        drop(held);
        let _ = fs::remove_dir_all(&dir);
    }
}
