//! The game: whether it runs (its process, the clients open) and when it last wrote a file.

use std::{fs, path::Path, sync::Mutex, time::UNIX_EPOCH};

use wow_companion_settings::platform::Process;

/// The game, held while it runs: asking the held process costs microseconds,
/// where finding it walks every process (about 50 ms), so the walk happens only
/// when no game is held or it has exited.
static GAME: Mutex<Option<Process>> = Mutex::new(None);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Identity {
    None,
    Single { pid: u32, created: u64 },
    Multiple,
    Unknown,
}

/// A window count misses loading clients. A cached handle alone misses a second client.
pub(crate) fn identity(addons: &Path) -> Identity {
    let Ok(ids) = Process::matching("Wow.exe") else { return Identity::Unknown };
    let pid = match ids.as_slice() {
        [] => return Identity::None,
        [pid] => *pid,
        _ => return Identity::Multiple,
    };
    let mut held = GAME.lock().unwrap_or_else(|p| p.into_inner());
    if !held.as_ref().is_some_and(|p| p.pid == pid && p.running()) {
        *held = Process::open(pid);
    }
    let Some(process) = held.as_ref() else { return Identity::Unknown };
    let Some(root) = addons.parent().and_then(Path::parent) else { return Identity::Unknown };
    let Ok(expected) = root.join("Wow.exe").canonicalize() else { return Identity::Unknown };
    if !process.executable().and_then(fs::canonicalize).is_ok_and(|p| p == expected) || !process.running() {
        return Identity::Unknown;
    }
    Identity::Single { pid, created: process.started() }
}

pub(crate) fn supported(addons: &Path) -> std::io::Result<bool> {
    Ok(version(addons)?.is_some())
}

/// Only a single active Forever product identifies the client build.
pub(crate) fn version(addons: &Path) -> std::io::Result<Option<String>> {
    let Some(root) = addons.ancestors().nth(3) else { return Ok(None) };
    let text = fs::read_to_string(root.join(".build.info"))?;
    let mut lines = text.trim_start_matches('\u{feff}').lines();
    let fields: Vec<_> = lines.next().unwrap_or_default().split('|').map(|s| s.split('!').next().unwrap()).collect();
    let mut active = lines.filter_map(|line| {
        let row = fields.iter().copied().zip(line.split('|'));
        let get = |key| row.clone().find(|(name, _)| *name == key).map(|(_, value)| value);
        (get("Product") == Some("wowf") && get("Active") == Some("1")).then(|| get("Version"))
    });
    Ok(active.next().flatten().filter(|v| !v.is_empty() && active.next().is_none()).map(str::to_owned))
}

/// When the running game started, or None when it does not run.
pub(crate) fn started() -> Option<u64> {
    started_of(&mut GAME.lock().unwrap_or_else(|poisoned| poisoned.into_inner()), "Wow.exe")
}

/// The process held, or the oldest of `image` once it has exited: none only when
/// no process of `image` runs. Never a window: a game busy loading (a reload, a
/// loading screen) stops answering its window, which Windows then hides behind a
/// ghost window of its own, and a window count read the game as closed (2026-12-06).
fn started_of(held: &mut Option<Process>, image: &str) -> Option<u64> {
    if !held.as_ref().is_some_and(Process::running) {
        *held = Process::find(image);
    }
    held.as_ref().map(Process::started)
}

/// Whether the game runs: a process of it has not exited.
pub(crate) fn running() -> bool {
    started().is_some()
}

/// How many game clients have a window open (multiboxing: each reads every
/// message). Never whether the game runs: `running`.
pub(crate) fn clients() -> usize {
    wow_companion_settings::platform::windowed_count("Wow.exe")
}

pub(crate) fn modified_millis(path: &Path) -> Option<u128> {
    fs::metadata(path)
        .and_then(|meta| meta.modified())
        .ok()?
        .duration_since(UNIX_EPOCH)
        .ok()
        .map(|since| since.as_millis())
}


#[cfg(all(test, windows))]
mod tests {
    use super::*;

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
        let mut held = None;
        assert!(started_of(&mut held, &image).is_some());
        assert_eq!(wow_companion_settings::platform::windowed_count(&image), 0, "no window");
        assert!(started_of(&mut held, &image).is_some(), "running with no window");
        child.wait().unwrap();
        assert!(started_of(&mut held, &image).is_none(), "gone once exited");
        drop(held);
        let _ = fs::remove_dir_all(&dir);
    }
}
