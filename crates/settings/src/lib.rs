//! This PC's settings: where the game is, which model, pad, buttons and mic.
//!
//! One file, `%LOCALAPPDATA%\wow-companion\settings.toml`, written by the setup
//! window (`wow-companion-setup`) and read by `wow-companion run` and `doctor`.
//! Flat `key = "value"` lines, so it is plain to read and edit by hand; command-line
//! options still win over it.
//!
//! Keys: `addons` (the game's Interface\AddOns folder), `engine` (`cpu` to use
//! the CPU build a release ships beside the GPU one), and the run options: `pad`
//! (vid:pid; unset with no controller), `talk`, `l1`, `l2`, `r1`, `r2`, `quick`,
//! `say` (the talk button and the conversations' chords,
//! `byte:mask+vk:0x..+... NAME+...`, set on the game's settings page),
//! `feedback`, `chat`, `mic`, `cue`, `volume`, `agent`, `speech` (`whisper`,
//! `streaming` or `none`; unset is none: requests are typed), `model` (the
//! Whisper model file) and `stream_model` (the streaming model's folder); and
//! the names the player gave conversations (`name_main`, `name_l2`..., renamed
//! in the game: the companion's settings_page.rs); and a conversation on another
//! agent CLI than `claude -p`, `agent_cli_<conversation>` and `agent_model_<conversation>`
//! (`agent_cli_quick = "<engine>"`; the engines, and what each does differently, are
//! the companion's src/agent/engine.rs and its modules; taken at the next start); and
//! `dev_load_<conversation> = "on"`, permission to run edited addon files in this session
//! (off when unset, read live), and `player_rules`, the conversations given the player's own `~/.claude/CLAUDE.md` in their
//! prompt (a comma list of keys, `main, r1`; none unless set; the companion's src/agent.rs).

pub mod blizzard;
pub mod changes;
pub mod platform;
pub mod stream_model;

use std::{
    env, fs, io,
    path::{Path, PathBuf},
};

/// The companion's own folder, `%LOCALAPPDATA%\wow-companion`: settings, conversations,
/// logs, backups. None without LOCALAPPDATA; it may not exist yet (`made_dir`).
pub fn dir() -> Option<PathBuf> {
    Some(PathBuf::from(env::var_os("LOCALAPPDATA")?).join("wow-companion"))
}

/// `dir`, made if missing.
pub fn made_dir() -> io::Result<PathBuf> {
    let dir = dir().ok_or_else(|| io::Error::other("no LOCALAPPDATA"))?;
    fs::create_dir_all(&dir)?;
    Ok(dir)
}

/// `python -I tools/<script> <args>` from the companion's home, hidden and below normal
/// priority (`platform::background`), as the watcher runs its tools.
pub fn tool(script: &str, args: &[&str]) -> std::process::Command {
    let mut command = std::process::Command::new("python");
    command.arg("-I").arg(Path::new("tools").join(script)).args(args).current_dir(home());
    platform::background(&mut command);
    command
}

/// Set on the copy `run` executes from (`%LOCALAPPDATA%\wow-companionin`), naming the
/// exe it came from.
pub const SOURCE_EXE: &str = "WOW_COMPANION_SOURCE_EXE";
/// Set by the companion on every agent process. Present and empty means Main.
pub const AGENT_SLOT: &str = "WOW_COMPANION_SLOT";
/// Set on the watcher process, naming the exe it came from.
pub const WATCH_SOURCE: &str = "WOW_COMPANION_WATCH_SOURCE";

/// Where the companion's own files are (addon/, agent/, integrations/, and the player's
/// data, player/): the nearest folder holding the exe that has them, the exe's own in a
/// release, the checkout whose target/ holds it in development (build.rs: a checkout's
/// target/ holds only its own builds). `run` and the watcher execute from copies, which
/// name the exe they came from (`SOURCE_EXE`, `WATCH_SOURCE`), so that one counts. Found
/// once; never a path written in at build time (one named a deleted worktree, and every
/// request failed, 2026-12-05). A command asks `find_home` first and ends when there is none.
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

/// `agent = "off"`: dictation only. No agent addons in the game, no agent on the
/// PC; everything said goes to the chat box.
pub const AGENT_OFF: &str = "off";

/// Which build this is: the release's tag (the release workflow sets
/// `WOW_COMPANION_VERSION` from it), or a build from the source.
pub const VERSION: &str = match option_env!("WOW_COMPANION_VERSION") {
    Some(version) => version,
    None => "a development build",
};

/// The run options a settings file may carry, in the order they are written.
pub const OPTIONS: &[&str] =
    &["pad", "talk", "l1", "l2", "r1", "r2", "quick", "say", "feedback", "chat", "mic", "cue", "volume", "agent", "speech", "model", "stream_model"];

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Settings {
    entries: Vec<(String, String)>,
}

impl Settings {
    pub fn path() -> Option<PathBuf> {
        Some(dir()?.join("settings.toml"))
    }

    /// The saved settings, or empty ones if there are none yet.
    pub fn load() -> Self {
        Self::path().and_then(|path| fs::read_to_string(path).ok()).map(|text| Self::parse(&text)).unwrap_or_default()
    }

    pub fn parse(text: &str) -> Self {
        let mut settings = Self::default();
        for line in text.lines() {
            let line = line.trim();
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            if let Some((key, value)) = line.split_once('=') {
                let value = value.trim();
                let value = value.strip_prefix('"').and_then(|v| v.strip_suffix('"')).unwrap_or(value);
                settings.set(key.trim(), &value.replace("\\\\", "\\").replace("\\\"", "\""));
            }
        }
        settings
    }

    pub fn get(&self, key: &str) -> Option<&str> {
        self.entries.iter().find(|(name, _)| name == key).map(|(_, value)| value.as_str()).filter(|v| !v.is_empty())
    }

    /// Set a key; an empty value removes it.
    pub fn set(&mut self, key: &str, value: &str) {
        self.entries.retain(|(name, _)| name != key);
        if !value.is_empty() {
            self.entries.push((key.to_string(), value.to_string()));
        }
    }

    /// The run options as `key=value` strings, for the voice loop's option list.
    pub fn options(&self) -> Vec<String> {
        OPTIONS.iter().filter_map(|key| self.get(key).map(|value| format!("{key}={value}"))).collect()
    }

    pub fn render(&self) -> String {
        let mut out = String::from("# WoW Companion settings for this PC (the setup window writes this)\n");
        let mut keys: Vec<&str> = vec!["addons", "engine"];
        keys.extend(OPTIONS);
        let extra: Vec<&str> =
            self.entries.iter().map(|(k, _)| k.as_str()).filter(|k| !keys.contains(k)).collect();
        keys.extend(extra);
        for key in keys {
            if let Some(value) = self.get(key) {
                out.push_str(&format!("{key} = \"{}\"\n", value.replace('\\', "\\\\").replace('"', "\\\"")));
            }
        }
        out
    }

    pub fn save(&self) -> io::Result<PathBuf> {
        let path = Self::path().ok_or_else(|| io::Error::other("LOCALAPPDATA is not set"))?;
        if let Some(dir) = path.parent() {
            fs::create_dir_all(dir)?;
        }
        fs::write(&path, self.render())?;
        Ok(path)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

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
    fn round_trips_paths_and_options() {
        let mut settings = Settings::default();
        settings.set("addons", r"S:\World of Warcraft\_forever_\Interface\AddOns");
        settings.set("talk", "9:0x10 PADSOCIAL");
        settings.set("mic", "AirPods \"Max\"");
        let again = Settings::parse(&settings.render());
        assert_eq!(again, settings);
        assert_eq!(again.options(), vec!["talk=9:0x10 PADSOCIAL".to_string(), "mic=AirPods \"Max\"".to_string()]);
    }

    #[test]
    fn an_empty_value_removes_a_key() {
        let mut settings = Settings::parse("mic = \"airpods\"\n");
        settings.set("mic", "");
        assert_eq!(settings.get("mic"), None);
    }
}
