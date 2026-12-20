//! This PC's settings: where the game is, which model, pad, buttons and mic.
//!
//! One file, `settings.toml` in the companion's update-safe data home (`dir()`:
//! `WOW_COMPANION_DATA`, else the path in `%LOCALAPPDATA%\wow-companion\data-home.txt`,
//! else `%LOCALAPPDATA%\wow-companion`), written by the setup window and the in-game
//! page through a locked read-modify-replace, and read by `wow-companion run` and `doctor`.
//! Flat `key = "value"` lines, so it is plain to read and edit by hand; command-line
//! options still win over it.
//!
//! Keys: `addons` (the game's Interface\AddOns folder), `engine` (the speech backend this
//! PC's companion is built for, `Engine`: `cpu` also runs the CPU build a release ships beside
//! the GPU one), and the run options: `pad`
//! (vid:pid; unset with no controller), `talk`, `l1`, `l2`, `r1`, `r2`, `quick`,
//! `say` (the talk button and the conversations' chords,
//! `byte:mask+vk:0x..+... NAME+...`, set on the game's settings page),
//! `feedback`, `mic`, `cue`, `volume`, `agent`, `speech` (`whisper`,
//! `streaming` or `none`; unset is none: requests are typed), `model` (the
//! Whisper model file) and `stream_model` (the streaming model's folder); and
//! the tab order (`conversations`, space-separated keys, archived keys prefixed
//! with `-`), optional `pin_<chord>` destinations, and conversation names (`name_main`, `name_l2`..., renamed
//! in the game: the companion's settings_page.rs). Each conversation's `agent_cli_<key>`,
//! `agent_model_<key>` and `agent_effort_<key>` apply on its next request
//! (src/agent/engine.rs and its modules). Also
//! `dev_load_<conversation> = "on"`, permission to run edited addon files in this session
//! (off when unset, read live), and `player_rules`, the conversations given the player's own `~/.claude/CLAUDE.md` in their
//! prompt (a comma list of keys, `main, r1`; none unless set; the companion's src/agent.rs).

#[cfg(test)]
#[macro_use]
extern crate wc_tickets;

pub mod blizzard;
pub mod changes;
pub mod harvest;
pub mod platform;
pub mod stream_model;

use fs2::FileExt;
use std::{
    collections::BTreeMap, env, fs, io,
    path::{Path, PathBuf},
    time::{Duration, Instant},
};

/// The product directory containing Wow.exe, Interface and WTF.
pub fn client_dir(addons: &Path) -> Option<&Path> {
    addons.parent()?.parent()
}

/// The installation containing .build.info and Data for all products.
pub fn game_root(addons: &Path) -> Option<&Path> {
    client_dir(addons)?.parent()
}

/// The AddOns folder chosen in `settings.toml` (`addons = "..."`).
pub fn addons_dir() -> Option<PathBuf> {
    Settings::load().get("addons").map(PathBuf::from)
}

/// The configured product directory containing Wow.exe, Interface and WTF.
pub fn configured_client_dir() -> Option<PathBuf> {
    client_dir(&addons_dir()?).map(Path::to_path_buf)
}

/// Environment override for the companion's data home (settings, `player/`, models, caches, logs).
pub const DATA_DIR: &str = "WOW_COMPANION_DATA";
/// Pointer file in `%LOCALAPPDATA%\wow-companion` naming an alternate data home (e.g. off C:).
pub const DATA_HOME_POINTER: &str = "data-home.txt";

/// How `resolve_dir` selected the companion's data home.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DataHomeSource {
    /// Selected by the `WOW_COMPANION_DATA` environment variable.
    Env,
    /// Selected by `%LOCALAPPDATA%\wow-companion\data-home.txt`.
    Configured,
    /// Default `%LOCALAPPDATA%\wow-companion`.
    Default,
}

/// The default companion data home, `%LOCALAPPDATA%\wow-companion` (also where
/// `data-home.txt` lives when configured to another drive/folder).
pub fn default_dir() -> Option<PathBuf> {
    Some(PathBuf::from(env::var_os("LOCALAPPDATA")?).join("wow-companion"))
}

/// Resolve the companion's data home and how it was selected:
/// 1. `WOW_COMPANION_DATA` (must be an absolute path)
/// 2. `%LOCALAPPDATA%\wow-companion\data-home.txt` (single absolute path line)
/// 3. `%LOCALAPPDATA%\wow-companion`
pub fn resolve_dir_with_source() -> io::Result<(PathBuf, DataHomeSource)> {
    if let Some(raw) = env::var_os(DATA_DIR).filter(|v| !v.is_empty()) {
        let path = PathBuf::from(raw);
        if !path.is_absolute() {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                format!("{DATA_DIR} must be an absolute path: {}", path.display()),
            ));
        }
        return Ok((path, DataHomeSource::Env));
    }
    let default = default_dir().ok_or_else(|| io::Error::other("LOCALAPPDATA is not set"))?;
    resolve_dir_from(&default)
}

/// Resolve the data home given the default `%LOCALAPPDATA%\wow-companion` root.
pub fn resolve_dir_from(default: &Path) -> io::Result<(PathBuf, DataHomeSource)> {
    let pointer = default.join(DATA_HOME_POINTER);
    match fs::read_to_string(&pointer) {
        Ok(text) => {
            let trimmed = text.trim_start_matches('\u{feff}').trim();
            if trimmed.is_empty() {
                return Ok((default.to_path_buf(), DataHomeSource::Default));
            }
            if trimmed.contains('\n') || trimmed.contains('\r') {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    format!("{}: expected a single path line", pointer.display()),
                ));
            }
            let path = PathBuf::from(trimmed);
            if !path.is_absolute() {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    format!("{}: data home must be an absolute path ({trimmed})", pointer.display()),
                ));
            }
            Ok((path, DataHomeSource::Configured))
        }
        Err(err) if err.kind() == io::ErrorKind::NotFound => Ok((default.to_path_buf(), DataHomeSource::Default)),
        Err(err) => Err(io::Error::new(err.kind(), format!("{}: {err}", pointer.display()))),
    }
}

/// Resolve the companion's data home, returning an error if unconfigured/invalid.
pub fn resolve_dir() -> io::Result<PathBuf> {
    resolve_dir_with_source().map(|(path, _)| path)
}

/// The companion's update-safe data home: settings, `player/`, models, conversations,
/// logs, backups. None if unavailable or misconfigured; it may not exist yet (`made_dir`).
pub fn dir() -> Option<PathBuf> {
    resolve_dir().ok()
}

/// `dir`, made if missing.
pub fn made_dir() -> io::Result<PathBuf> {
    let dir = resolve_dir()?;
    fs::create_dir_all(&dir)?;
    Ok(dir)
}

/// `player/` inside the companion's update-safe data home (outside the program folder).
pub fn player_dir() -> Option<PathBuf> {
    Some(dir()?.join("player"))
}

/// `player_dir`, made if missing.
pub fn made_player_dir() -> io::Result<PathBuf> {
    let dir = resolve_dir()?.join("player");
    fs::create_dir_all(&dir)?;
    Ok(dir)
}

/// Normalized path key for case-insensitive comparison on Windows.
fn normalized_components(path: &Path) -> Vec<String> {
    use std::path::Component;
    let mut parts = Vec::new();
    for c in path.components() {
        match c {
            Component::CurDir => {}
            Component::ParentDir => {
                parts.pop();
            }
            other => {
                let s = other.as_os_str().to_string_lossy();
                let s = if cfg!(windows) { s.trim_start_matches(r"\\?\").to_ascii_lowercase() } else { s.into_owned() };
                parts.push(s);
            }
        }
    }
    parts
}

/// Whether `path` equals or lies inside `root`.
pub fn is_same_or_under(path: &Path, root: &Path) -> bool {
    let a = normalized_components(path);
    let b = normalized_components(root);
    !b.is_empty() && a.len() >= b.len() && a[..b.len()] == b[..]
}

/// Whether two paths denote the same location (after component normalization).
pub fn same_path(a: &Path, b: &Path) -> bool {
    let na = normalized_components(a);
    let nb = normalized_components(b);
    !na.is_empty() && na == nb
}

/// Write or clear `data-home.txt` in `default`, returning the resulting active data home.
pub fn write_pointer(default: &Path, target: Option<&Path>) -> io::Result<PathBuf> {
    let pointer = default.join(DATA_HOME_POINTER);
    match target {
        None => {
            if let Err(err) = fs::remove_file(&pointer)
                && err.kind() != io::ErrorKind::NotFound
            {
                return Err(err);
            }
            Ok(default.to_path_buf())
        }
        Some(path) if same_path(path, default) => {
            if let Err(err) = fs::remove_file(&pointer)
                && err.kind() != io::ErrorKind::NotFound
            {
                return Err(err);
            }
            Ok(default.to_path_buf())
        }
        Some(path) => {
            if !path.is_absolute() {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidInput,
                    format!("data home must be an absolute path: {}", path.display()),
                ));
            }
            fs::create_dir_all(default)?;
            replace_file(&pointer, format!("{}\n", path.display()).as_bytes())?;
            Ok(path.to_path_buf())
        }
    }
}

/// Run a companion tool through `python -I tools/guard.py` from home, hidden and below
/// normal priority. The watcher, setup, usage and both MCP servers use this launcher.
pub fn tool(script: &str, args: &[&str]) -> std::process::Command {
    let mut command = std::process::Command::new("python");
    command.arg("-I").arg("tools/guard.py").arg(Path::new("tools").join(script)).args(args).current_dir(home())
        .env(TOOL, script);
    platform::background(&mut command);
    command
}

/// Inherited script name set by `tool`. wow-companion, wc-dev and wowsim refuse
/// to start with this variable. The standalone wc-dev test runner uses its own launcher.
pub const TOOL: &str = "WOW_COMPANION_TOOL";

/// Set on the copy `run` executes from (`%LOCALAPPDATA%\wow-companionin`), naming the
/// exe it came from.
pub const SOURCE_EXE: &str = "WOW_COMPANION_SOURCE_EXE";
/// Set by the companion on every agent process. Present and empty means Main.
pub const AGENT_SLOT: &str = "WOW_COMPANION_SLOT";
/// Set on the watcher process, naming the exe it came from.
pub const WATCH_SOURCE: &str = "WOW_COMPANION_WATCH_SOURCE";

/// Where the companion's shipped program files are (`addon/`, `agent/`, `integrations/`):
/// the nearest folder holding the exe that has them, the exe's own in a release, or the
/// checkout whose `target/` holds it in development (build.rs: a checkout's `target/` holds
/// only its own builds). `run` and the watcher execute from copies, which name the exe they
/// came from (`SOURCE_EXE`, `WATCH_SOURCE`), so that one counts. Found once; never a path
/// written in at build time (one named a deleted worktree, and every request failed,
/// 2026-12-05). Player data lives outside this folder under `dir()` / `player_dir()`.
/// A command asks `find_home` first and ends when there is none.
pub fn home() -> PathBuf {
    match find_home() {
        Ok(home) => home.clone(),
        Err(err) => panic!("{err}"),
    }
}

/// `home`, or why there is none.
pub fn find_home() -> &'static Result<PathBuf, String> {
    static HOME: std::sync::OnceLock<Result<PathBuf, String>> = std::sync::OnceLock::new();
    HOME.get_or_init(|| {
        let exe = env::var_os(SOURCE_EXE)
            .or_else(|| env::var_os(WATCH_SOURCE))
            .map(PathBuf::from)
            .or_else(|| env::current_exe().ok())
            .ok_or("the companion cannot tell where its exe is")?;
        home_of(&exe).ok_or_else(|| format!("no folder holding {} has the companion's files (addon\\WowCompanion, agent\\rules.md)", exe.display()))
    })
}

/// The nearest folder holding `exe` with the companion's files.
fn home_of(exe: &Path) -> Option<PathBuf> {
    exe.ancestors()
        .skip(1)
        .find(|dir| dir.join("addon").join("WowCompanion").is_dir() && dir.join("agent").join("rules.md").is_file())
        .map(Path::to_path_buf)
}

/// `agent = "off"`: dictation only. The Compendium window stays installed. No agent on the
/// PC; everything said goes to the chat box.
pub const AGENT_OFF: &str = "off";

/// Which build this is: the release's tag (the release workflow sets
/// `WOW_COMPANION_VERSION` from it), or a build from the source.
pub const VERSION: &str = match option_env!("WOW_COMPANION_VERSION") {
    Some(version) => version,
    None => "a development build",
};

/// The speech backend this PC's companion is built for, settings' `engine`, which the setup
/// window records from the graphics card it finds: the one owner of that choice. `wc-dev`
/// builds the player's companion with its feature; test builds never ask for one.
#[derive(Clone, Debug, PartialEq)]
pub enum Engine {
    Cpu,
    Vulkan,
    /// NVIDIA, with the GPU's compute capability without the point (`cuda:89`), which
    /// whisper-rs-sys's CMake build needs as `CMAKE_CUDA_ARCHITECTURES`.
    Cuda { architectures: String },
}

impl Engine {
    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "cpu" => Some(Self::Cpu),
            "vulkan" => Some(Self::Vulkan),
            _ => value
                .strip_prefix("cuda:")
                .filter(|a| !a.is_empty() && a.bytes().all(|b| b.is_ascii_digit()))
                .map(|a| Self::Cuda { architectures: a.into() }),
        }
    }

    pub fn value(&self) -> String {
        match self {
            Self::Cpu => "cpu".into(),
            Self::Vulkan => "vulkan".into(),
            Self::Cuda { architectures } => format!("cuda:{architectures}"),
        }
    }

    /// The companion's Cargo feature for it (crates/voice/Cargo.toml); none is the CPU.
    pub fn feature(&self) -> Option<&'static str> {
        match self {
            Self::Cpu => None,
            Self::Vulkan => Some("vulkan"),
            Self::Cuda { .. } => Some("cuda"),
        }
    }
}

/// The run options a settings file may carry, in the order they are written.
pub const OPTIONS: &[&str] =
    &["pad", "talk", "l1", "l2", "r1", "r2", "quick", "say", "feedback", "mic", "cue", "volume", "agent", "speech", "model", "stream_model"];

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Settings {
    entries: BTreeMap<String, String>,
}

impl Settings {
    pub fn path() -> Option<PathBuf> {
        Some(dir()?.join("settings.toml"))
    }

    pub fn read() -> io::Result<Self> {
        Self::read_file("settings.toml")
    }

    fn read_file(name: &str) -> io::Result<Self> {
        Self::read_in(&resolve_dir()?, name)
    }

    /// `name` in the companion's folder `local` (`dir`, a test's own).
    pub fn read_in(local: &Path, name: &str) -> io::Result<Self> {
        let path = local.join(name);
        Self::read_at(&path).map_err(|err| io::Error::new(err.kind(), format!("{}: {err}", path.display())))
    }

    fn read_at(path: &Path) -> io::Result<Self> {
        match fs::read_to_string(path) {
            Ok(text) => Self::parse(&text),
            Err(err) if err.kind() == io::ErrorKind::NotFound => Ok(Self::default()),
            Err(err) => Err(err),
        }
    }

    pub fn load() -> Self {
        Self::read().unwrap_or_else(Self::report)
    }

    fn report(err: io::Error) -> Self {
        eprintln!("Configuration unavailable: {err}");
        Self::default()
    }

    pub fn parse(text: &str) -> io::Result<Self> {
        let mut entries: BTreeMap<String, String> = toml::from_str(text)
            .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "expected flat TOML with string values"))?;
        if entries.remove("schema_version").is_some_and(|v| v != "1") {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "unsupported configuration schema_version"));
        }
        Ok(Self { entries })
    }

    /// `engine`, unset or what it names; a value that names none is an error.
    pub fn engine(&self) -> Result<Option<Engine>, String> {
        self.get("engine")
            .map(|v| Engine::parse(v).ok_or_else(|| format!("engine = {v:?} names no speech backend (cpu, vulkan, cuda:<compute capability>)")))
            .transpose()
    }

    pub fn get(&self, key: &str) -> Option<&str> {
        self.entries.get(key).map(String::as_str).filter(|v| !v.is_empty())
    }

    /// Set a key; an empty value removes it.
    pub fn set(&mut self, key: &str, value: &str) {
        if value.is_empty() {
            self.entries.remove(key);
        } else {
            self.entries.insert(key.into(), value.into());
        }
    }

    /// The run options as `key=value` strings, for the voice loop's option list.
    pub fn options(&self) -> Vec<String> {
        OPTIONS.iter().filter_map(|key| self.get(key).map(|value| format!("{key}={value}"))).collect()
    }

    pub fn render(&self) -> String {
        let mut out = String::from("# WoW Companion settings for this PC (the setup window writes this)\nschema_version = \"1\"\n");
        let mut keys: Vec<&str> = vec!["addons", "engine"];
        keys.extend(OPTIONS);
        let extra: Vec<&str> =
            self.entries.iter().map(|(k, _)| k.as_str()).filter(|k| !keys.contains(k)).collect();
        keys.extend(extra);
        for key in keys {
            if let Some(value) = self.get(key) {
                let key = if key.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'_' || c == b'-') && !key.is_empty() {
                    key.to_owned()
                } else {
                    serde_json::to_string(key).unwrap()
                };
                out.push_str(&format!("{key} = {}\n", serde_json::to_string(value).unwrap()));
            }
        }
        out
    }

    pub fn update(change: impl FnOnce(&mut Settings) -> io::Result<()>) -> io::Result<Self> {
        Self::update_at(&made_dir()?.join("settings.toml"), change)
    }

    /// Update a settings file at an explicit path under a file lock.
    pub fn update_at(path: &Path, change: impl FnOnce(&mut Settings) -> io::Result<()>) -> io::Result<Self> {
        let _lock = lock_file(&path.with_extension("lock"))?;
        let mut current = Self::read_at(path)?;
        let before = current.clone();
        change(&mut current)?;
        if current != before || !path.try_exists()? {
            replace_file(path, current.render().as_bytes())?;
        }
        Ok(current)
    }
}

/// Keep the lock file in place so every process locks the same file object.
pub fn lock_file(path: &Path) -> io::Result<fs::File> {
    lock_file_until(path, None)
}

/// Acquire an exclusive cross-process file lock, failing with `TimedOut` if `deadline` elapses
/// while another process holds the lock.
pub fn lock_file_until(path: &Path, deadline: Option<Instant>) -> io::Result<fs::File> {
    let file = fs::OpenOptions::new().read(true).write(true).create(true).truncate(false).open(path)?;
    let Some(dl) = deadline else {
        file.lock_exclusive()?;
        return Ok(file);
    };
    let contended_os = fs2::lock_contended_error().raw_os_error();
    loop {
        match file.try_lock_exclusive() {
            Ok(()) => return Ok(file),
            Err(e)
                if e.kind() == io::ErrorKind::WouldBlock
                    || (contended_os.is_some() && e.raw_os_error() == contended_os) =>
            {
                let rem = dl.saturating_duration_since(Instant::now());
                if rem.is_zero() {
                    return Err(io::Error::new(
                        io::ErrorKind::TimedOut,
                        format!("timed out waiting for lock {}", path.display()),
                    ));
                }
                std::thread::sleep(rem.min(Duration::from_millis(20)));
            }
            Err(e) => return Err(e),
        }
    }
}

/// Publish a complete file by renaming beside its destination. Each writer owns its staging file.
pub fn replace_file(path: impl AsRef<Path>, bytes: impl AsRef<[u8]>) -> io::Result<()> {
    use std::{io::Write, sync::atomic::{AtomicU64, Ordering}};
    static NEXT: AtomicU64 = AtomicU64::new(0);
    let path = path.as_ref();
    let mut part = path.as_os_str().to_owned();
    part.push(format!(".{}-{}.part", std::process::id(), NEXT.fetch_add(1, Ordering::Relaxed)));
    let mut file = fs::File::create_new(&part)?;
    let write = || {
        file.write_all(bytes.as_ref())?;
        file.sync_all()?;
        drop(file);
        platform::replace(Path::new(&part), path)
    };
    let result = write();
    if result.is_err() { let _ = fs::remove_file(&part); }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn engine_names_one_backend_or_is_refused() {
        for value in ["cpu", "vulkan", "cuda:89"] {
            assert_eq!(Engine::parse(value).unwrap().value(), value);
        }
        for value in ["cuda", "cuda:", "cuda:8.9", "gpu", "CPU"] {
            assert_eq!(Engine::parse(value), None, "{value}");
        }
        let with = |v: &str| Settings::parse(&format!("engine = \"{v}\"\n")).unwrap().engine();
        assert_eq!(with("cuda:120"), Ok(Some(Engine::Cuda { architectures: "120".into() })));
        assert!(with("gpu").is_err());
        assert_eq!(Settings::default().engine(), Ok(None));
    }

    #[test]
    fn tool_marks_the_command_with_its_script_name() {
        let command = tool("recipes.py", &["item", "50"]);
        assert!(command.get_envs().any(|(key, value)| key == "WOW_COMPANION_TOOL" && value == Some("recipes.py".as_ref())));
    }

    /// The companion's files are found from where its exe sits, a release's folder or
    /// the checkout whose target/ holds it, and nowhere else.
    #[test]
    fn home_is_the_nearest_folder_holding_the_exe_with_the_companions_files() {
        let root = std::env::temp_dir().join(format!("wc-home-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(root.join("addon").join("WowCompanion")).unwrap();
        fs::create_dir_all(root.join("agent")).unwrap();
        let built = root.join("target").join("debug").join("wow-companion.exe");
        let released = root.join("wow-companion.exe");
        // addon/ alone is not the companion's files
        assert_eq!(home_of(&built), None);
        fs::write(root.join("agent").join("rules.md"), "").unwrap();
        assert_eq!(home_of(&built), Some(root.clone()));
        assert_eq!(home_of(&released), Some(root.clone()));
        assert_eq!(home_of(&std::env::temp_dir().join("elsewhere").join("wow-companion.exe")), None);
        let _ = fs::remove_dir_all(&root);
        // and the build these tests run is in this checkout (crates/settings is two below it)
        assert_eq!(Some(home().as_path()), Path::new(env!("CARGO_MANIFEST_DIR")).ancestors().nth(2));
    }

    #[test]
    fn concurrent_replacements_publish_complete_files_and_preserve_open_readers() {
        use std::io::Read;
        let dir = env::temp_dir().join(format!("wc-replace-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("state.json");
        fs::write(&path, b"original").unwrap();
        let mut original = fs::File::open(&path).unwrap();
        let start = std::sync::Barrier::new(2);
        std::thread::scope(|scope| {
            for bytes in [b"first".as_slice(), b"second".as_slice()] {
                let (path, start) = (&path, &start);
                scope.spawn(move || {
                    start.wait();
                    replace_file(path, bytes).unwrap();
                });
            }
        });
        let mut seen = String::new();
        original.read_to_string(&mut seen).unwrap();
        assert_eq!(seen, "original");
        assert!(matches!(fs::read(&path).unwrap().as_slice(), b"first" | b"second"));
        let blocked = dir.join("directory");
        fs::create_dir(&blocked).unwrap();
        assert!(replace_file(&blocked, b"cannot replace a directory").is_err());
        assert!(blocked.is_dir());
        assert_eq!(fs::read_dir(&dir).unwrap().count(), 2, "all staging files are gone");
        drop(original);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn overlapping_edits_merge_and_a_broken_file_is_preserved() {
        let dir = env::temp_dir().join(format!("wc-settings-update-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("settings.toml");
        let start = std::sync::Barrier::new(2);
        std::thread::scope(|scope| {
            for key in ["mic", "dev_load_main"] {
                let (path, start) = (&path, &start);
                scope.spawn(move || {
                    start.wait();
                    Settings::update_at(path, |file| { file.set(key, "on"); Ok(()) }).unwrap();
                });
            }
        });
        let saved = Settings::read_at(&path).unwrap();
        assert_eq!((saved.get("mic"), saved.get("dev_load_main")), (Some("on"), Some("on")));
        fs::write(&path, "broken file").unwrap();
        assert!(Settings::update_at(&path, |_| Ok(())).is_err());
        assert_eq!(fs::read_to_string(path).unwrap(), "broken file");
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn only_absence_defaults_and_schema_is_not_a_runtime_option() {
        let root = env::temp_dir().join(format!("wc-schema-{}", std::process::id()));
        fs::create_dir_all(&root).unwrap();
        for name in ["settings.toml", "blizzard.toml", "harvest.toml"] {
            let path = root.join(name);
            assert_eq!(Settings::read_at(&path).unwrap(), Settings::default());
            for bad in ["[broken", "schema_version = 1", "schema_version = \"99\"", "token = 3"] {
                fs::write(&path, bad).unwrap();
                assert_eq!(Settings::read_at(&path).unwrap_err().kind(), io::ErrorKind::InvalidData);
                assert!(Settings::update_at(&path, |_| Ok(())).is_err());
                assert_eq!(fs::read_to_string(&path).unwrap(), bad);
            }
        }
        let settings = Settings::parse("schema_version = \"1\"\nunknown = \"kept\"").unwrap();
        assert_eq!(settings.get("schema_version"), None);
        assert_eq!(Settings::parse(&settings.render()).unwrap(), settings);
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn round_trips_paths_and_options() {
        let mut settings = Settings::default();
        settings.set("addons", r"S:\World of Warcraft\_forever_\Interface\AddOns");
        settings.set("talk", "9:0x10 PADSOCIAL");
        settings.set("mic", "AirPods \"Max\"");
        let again = Settings::parse(&settings.render()).unwrap();
        assert_eq!(again, settings);
        assert_eq!(again.options(), vec!["talk=9:0x10 PADSOCIAL".to_string(), "mic=AirPods \"Max\"".to_string()]);
    }

    #[test]
    fn an_empty_value_removes_a_key() {
        let mut settings = Settings::parse("mic = \"airpods\"\n").unwrap();
        settings.set("mic", "");
        assert_eq!(settings.get("mic"), None);
    }

    #[test]
    fn data_home_pointer_resolves_and_rejects_invalid_paths() {
        let root = env::temp_dir().join(format!("wc-data-home-ptr-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let default = root.join("default");
        let custom = root.join("off-c");
        fs::create_dir_all(&default).unwrap();

        // Missing pointer -> default
        assert_eq!(resolve_dir_from(&default).unwrap(), (default.clone(), DataHomeSource::Default));

        // Configured absolute path (with BOM + whitespace)
        fs::write(default.join(DATA_HOME_POINTER), format!("\u{feff}  {}  \r\n", custom.display())).unwrap();
        assert_eq!(resolve_dir_from(&default).unwrap(), (custom.clone(), DataHomeSource::Configured));

        // Relative path -> InvalidData (never silently falls back)
        fs::write(default.join(DATA_HOME_POINTER), "relative/path\n").unwrap();
        assert_eq!(resolve_dir_from(&default).unwrap_err().kind(), io::ErrorKind::InvalidData);

        // Multi-line pointer -> InvalidData
        fs::write(default.join(DATA_HOME_POINTER), format!("{}\n{}\n", custom.display(), default.display())).unwrap();
        assert_eq!(resolve_dir_from(&default).unwrap_err().kind(), io::ErrorKind::InvalidData);

        // write_pointer writes custom and clears on None or default
        assert_eq!(write_pointer(&default, Some(&custom)).unwrap(), custom);
        assert_eq!(resolve_dir_from(&default).unwrap(), (custom.clone(), DataHomeSource::Configured));
        assert_eq!(write_pointer(&default, Some(&default)).unwrap(), default);
        assert!(!default.join(DATA_HOME_POINTER).exists());
        assert_eq!(write_pointer(&default, Some(&custom)).unwrap(), custom);
        assert_eq!(write_pointer(&default, None).unwrap(), default);
        assert!(!default.join(DATA_HOME_POINTER).exists());

        // Path containment checks
        assert!(is_same_or_under(&custom.join("player"), &custom));
        assert!(is_same_or_under(&custom, &custom));
        assert!(!is_same_or_under(&default, &custom));
        assert!(same_path(&custom.join("a").join(".."), &custom));

        let _ = fs::remove_dir_all(&root);
    }
}
