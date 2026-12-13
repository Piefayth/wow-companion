//! What the agent is given: the saved export, its sections, the game's Lua errors
//! since it launched, the player profile and the integrations (only those whose
//! addon folder is installed).

use std::{fs, io, path::{Path, PathBuf}};

pub(crate) const BUILD_FILE: &str = "Build.lua";

pub(crate) fn installed_build(addons: &Path) -> Option<String> {
    let lua = fs::read_to_string(addons.join(LINK).join(BUILD_FILE)).ok()?;
    let line = lua.lines().find_map(|l| l.strip_prefix("WowCompanion_Build = \""))?;
    line.strip_suffix('"').filter(|s| !s.is_empty()).map(str::to_owned)
}

/// Core, the addon every one of ours needs.
pub(crate) const ADDON: &str = "WowCompanion";
/// The PC bridge's addon: its Signals (bells) and its saved table
/// (`WowCompanionLinkDB`: channel, loads).
pub(crate) const LINK: &str = "WowCompanion_Link";
/// The agent's addon: its saved table (`WowCompanionAgentDB`: the export,
/// lines, jobModel, links) and the generated Modules.lua.
pub(crate) const AGENT: &str = "WowCompanion_Agent";

/// Agent can be retired by a settings change while the game is running.
/// A new stamp qualifies only if both ends of the stream are still installed.
pub(crate) fn stream_build(addons: &Path) -> io::Result<String> {
    use wow_companion_settings::changes::OWNER;
    if ![LINK, AGENT].iter().all(|name| addons.join(name).join(OWNER).is_file()) {
        return Err(io::Error::other("stream requires installed Link and Agent"));
    }
    installed_build(addons).ok_or_else(|| io::Error::other("missing Link build stamp"))
}

/// `context <AddOns> <out>`: one string of the Agent addon's save (the export,
/// `context`) into a plain text file.
pub(crate) fn pull(addons: &Path, key: &str, out: &Path) -> io::Result<()> {
    let body = saved_string(addons, key)?;
    let kept = body.lines().filter(|line| !line.starts_with("--")).count();
    fs::write(out, &body)?;
    println!("wrote {kept} lines ({} bytes) to {}", body.len(), out.display());
    Ok(())
}

pub(crate) fn saved_string(addons: &Path, key: &str) -> io::Result<String> {
    let saved = save_path(addons, AGENT)?
        .ok_or_else(|| io::Error::other("no SavedVariables yet: /reload in game first"))?;
    let db = crate::savedvars::global(&crate::savedvars::read(&saved)?, "WowCompanionAgentDB")
        .ok_or_else(|| io::Error::other(format!("{} does not parse (the game may be writing it)", saved.display())))?;
    match db.get(key) {
        Some(crate::savedvars::Lua::Text(text)) => Ok(text.clone()),
        _ => Err(io::Error::other(format!("no {key} in SavedVariables: /reload in game first"))),
    }
}

pub(crate) fn sections<'a>(context: &'a str, wanted: &[&str]) -> Vec<(&'a str, Vec<&'a str>)> {
    let mut kept: Vec<(&str, Vec<&str>)> = Vec::new();
    let mut current: Option<&str> = None;
    for line in context.lines() {
        if let Some(name) = line.strip_prefix("== ").and_then(|rest| rest.strip_suffix(" ==")) {
            current = wanted.contains(&name).then_some(name);
            if let Some(name) = current {
                kept.push((name, Vec::new()));
            }
        } else if current.is_some() && !line.trim().is_empty() {
            if let Some((_, lines)) = kept.last_mut() {
                lines.push(line);
            }
        }
    }
    kept
}

pub(crate) fn agent_context(addons: &Path) -> Option<String> {
    let context = saved_string(addons, "context").ok()?;
    let stamp = context.lines().next().unwrap_or_default();
    let mut out = vec![stamp.to_string()];
    // every section the export writes is the agent's (Export.lua decides)
    out.extend(context.lines().skip(1).filter(|line| !line.trim().is_empty()).map(str::to_string));
    out.push("== lua errors ==".to_string());
    out.push(lua_errors(addons));
    // the profile is in the agent's system prompt (agent.rs appended_prompt)
    out.push("== integrations ==".to_string());
    out.push(integrations(addons));
    Some(out.join("
"))
}

/// Every Lua error since the game launched, from the game's own log: Blizzard's
/// error handler writes each one to `Logs\General.log` through `C_Log` as it
/// happens (Blizzard_ScriptErrors), and the game starts that file afresh at each
/// launch. So this is live, needs no reload, and holds errors no addon could
/// catch: those from save files and addons loaded before ours. Repeats are
/// counted, newest last.
pub(crate) fn lua_errors(addons: &Path) -> String {
    let log = addons.parent().and_then(Path::parent).map(|client| client.join("Logs").join("General.log"));
    let Some(text) = log.and_then(|log| fs::read_to_string(log).ok()) else {
        return r"(the game's log, Logs\General.log, could not be read)".to_string();
    };
    errors_in(&text)
}

/// The error handler's lines of a General.log (`[E][Lua] Lua Error: `; other
/// `C_Log` lines share the tag), each message once
/// with its count and its last time, the newest ten.
fn errors_in(log: &str) -> String {
    let mut seen: Vec<(String, String, usize)> = Vec::new();
    for line in log.lines() {
        let Some((stamp, message)) = line.split_once("  [E][Lua] Lua Error: ") else { continue };
        let message = message.trim().to_string();
        match seen.iter().position(|(_, m, _)| *m == message) {
            Some(at) => {
                let (_, m, n) = seen.remove(at);
                seen.push((stamp.to_string(), m, n + 1));
            }
            None => seen.push((stamp.to_string(), message, 1)),
        }
    }
    if seen.is_empty() {
        return "none since the game launched".to_string();
    }
    let skip = seen.len().saturating_sub(10);
    seen[skip..].iter().map(|(stamp, message, n)| format!("{stamp} x{n}: {message}")).collect::<Vec<_>>().join("
")
}

/// The notes for each addon whose folder is in the AddOns folder now (read from
/// disk, so an install counts before any reload): another author's addon,
/// `<folder>.md` in integrations/ (which ships); an addon of ours, its own
/// `Agents.md`, which travels with it, so a note is there exactly when its addon is.
/// Other players have other addons: the agent is told only about the ones present.
/// An addon of ours carries its agents' note in its own folder, under this name.
pub(crate) const OWN_NOTE: &str = "Agents.md";

pub(crate) fn integrations(addons: &Path) -> String {
    integration_notes(&wow_companion_settings::home().join("integrations"), addons)
}

fn integration_notes(dir: &Path, addons: &Path) -> String {
    let mut notes: Vec<(String, PathBuf)> = fs::read_dir(dir)
        .into_iter()
        .flatten()
        .flatten()
        .map(|entry| entry.path())
        .filter(|path| path.extension().is_some_and(|ext| ext == "md"))
        .map(|path| (path.file_stem().unwrap_or_default().to_string_lossy().into_owned(), path))
        .collect();
    let installed = |folder: &str| addons.join(folder).join(format!("{folder}.toc")).exists();
    notes.extend(
        fs::read_dir(addons)
            .into_iter()
            .flatten()
            .flatten()
            .map(|entry| (entry.file_name().to_string_lossy().into_owned(), entry.path().join(OWN_NOTE)))
            .filter(|(folder, note)| note.exists() && installed(folder)),
    );
    notes.sort();
    let mut present = Vec::new();
    let mut absent = Vec::new();
    for (folder, path) in notes {
        if installed(&folder) {
            present.push(fs::read_to_string(&path).unwrap_or_default());
        } else {
            absent.push(folder);
        }
    }
    if present.is_empty() {
        present.push("none installed".to_string());
    }
    if !absent.is_empty() {
        present.push(format!("Not installed: {} (do not call them).", absent.join(", ")));
    }
    present.join("\n")
}

/// Spell and macro names, for Whisper's prompt: the words this player will say and
/// a general model will misspell. Unique, in spellbook order.
pub(crate) fn vocabulary(addons: &Path) -> Vec<String> {
    let Ok(context) = saved_string(addons, "context") else {
        return Vec::new();
    };
    let mut words: Vec<String> = Vec::new();
    for (name, lines) in sections(&context, &["spellbook", "macros"]) {
        for line in lines {
            if line.starts_with("--") || line.starts_with("    ") {
                continue;
            }
            // spellbook: "1 Healing Touch (5185)"; macros: "1: Ping"
            let word = match name {
                "spellbook" => line
                    .split_once(' ')
                    .map(|(_, rest)| rest.rsplit_once(" (").map_or(rest, |(word, _)| word)),
                _ => line.split_once(": ").map(|(_, word)| word),
            };
            if let Some(word) = word.map(str::trim).filter(|word| !word.is_empty()) {
                if !words.iter().any(|seen| seen == word) {
                    words.push(word.to_string());
                }
            }
        }
    }
    words
}

/// Only Link selects an account. Every other file is a sibling of that save.
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(crate) struct Account(pub(crate) PathBuf);

impl Account {
    pub(crate) fn save(&self, addon: &str) -> io::Result<Option<PathBuf>> {
        let path = self.0.join("SavedVariables").join(format!("{addon}.lua"));
        Ok(path.try_exists()?.then_some(path))
    }

    fn links(addons: &Path) -> io::Result<Vec<(Self, std::time::SystemTime)>> {
        let root = addons.parent().and_then(Path::parent).ok_or_else(|| io::Error::other("no game folder above AddOns"))?;
        let entries = match fs::read_dir(root.join("WTF").join("Account")) {
            Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(Vec::new()),
            entries => entries?,
        };
        let mut links = Vec::new();
        for entry in entries {
            let entry = entry?;
            if !entry.file_type()?.is_dir() { continue }
            let account = Self(entry.path());
            if let Some(link) = account.save(LINK)? {
                links.push((account, fs::metadata(link)?.modified()?));
            }
        }
        Ok(links)
    }

    pub(crate) fn sole(addons: &Path) -> io::Result<Self> {
        let mut links = Self::links(addons)?;
        if links.len() != 1 { return Err(io::Error::other("stream requires one Link account")) }
        Ok(links.pop().unwrap().0)
    }

    pub(crate) fn latest(addons: &Path) -> io::Result<Option<(Self, std::time::SystemTime)>> {
        let mut links = Self::links(addons)?;
        links.sort_by_key(|(_, at)| *at);
        let latest = links.pop();
        if let (Some((_, a)), Some((_, b))) = (&latest, links.last()) {
            if a == b { return Err(io::Error::other("ambiguous account: simultaneous Link saves")); }
        }
        Ok(latest)
    }
}

pub(crate) fn saved_variables(addons: &Path, addon: &str) -> Option<PathBuf> {
    save_path(addons, addon).ok().flatten()
}

fn save_path(addons: &Path, addon: &str) -> io::Result<Option<PathBuf>> {
    match Account::latest(addons)? {
        Some((account, _)) => account.save(addon),
        None => Ok(None),
    }
}

/// The player's profile. A release ships only `profile.template.md`, so unzipping
/// an update over an install never overwrites what the agent wrote: the profile
/// is made from the template the first time it is wanted.
pub(crate) fn profile() -> PathBuf {
    let dir = crate::data::dir();
    let path = dir.join("profile.md");
    if !path.exists() {
        let _ = fs::copy(dir.join("profile.template.md"), &path);
    }
    path
}

#[cfg(test)]
mod lua_error_tests {
    use super::errors_in;

    #[test]
    fn counts_repeats_and_keeps_only_lua_errors() {
        let log = "11/11 00:27:04.716  [N][AccountData] PreLoadGameCVars
11/11 00:27:11.222  [E][Lua] Lua Error: WowCompanion.lua:10924: attempt to call a nil value

11/11 00:29:00.000  [E][Lua] a line an addon logged, not an error
11/11 00:30:00.000  [E][Lua] Lua Error: Bags.lua:5: boom
11/11 00:31:00.000  [E][Lua] Lua Error: WowCompanion.lua:10924: attempt to call a nil value
";
        assert_eq!(
            errors_in(log),
            "11/11 00:30:00.000 x1: Bags.lua:5: boom
11/11 00:31:00.000 x2: WowCompanion.lua:10924: attempt to call a nil value"
        );
        assert_eq!(errors_in("11/11 00:00:00.000  [N][Lua] fine
"), "none since the game launched");
    }
}

#[cfg(test)]
mod integration_tests {
    use super::integration_notes;
    use std::fs;

    /// Other authors' notes from integrations/, ours from inside each addon, each
    /// given only while its addon's folder is installed.
    #[test]
    fn notes_only_for_installed_addons() {
        let root = std::env::temp_dir().join(format!("wc-integrations-{}", std::process::id()));
        let (shipped, addons) = (root.join("integrations"), root.join("AddOns"));
        fs::create_dir_all(&shipped).unwrap();
        fs::write(shipped.join("Theirs.md"), "their note").unwrap();
        fs::write(shipped.join("Absent.md"), "absent note").unwrap();
        fs::write(shipped.join("notes.txt"), "not a note").unwrap();
        for folder in ["Theirs", "Mine", "Bare"] {
            fs::create_dir_all(addons.join(folder)).unwrap();
            fs::write(addons.join(folder).join(format!("{folder}.toc")), "").unwrap();
        }
        fs::write(addons.join("Mine").join(super::OWN_NOTE), "my note").unwrap();
        // a folder without its .toc is not an addon
        fs::create_dir_all(addons.join("Loose")).unwrap();
        fs::write(addons.join("Loose").join(super::OWN_NOTE), "loose note").unwrap();
        assert_eq!(
            integration_notes(&shipped, &addons),
            "my note\ntheir note\nNot installed: Absent (do not call them)."
        );
        assert_eq!(integration_notes(&root.join("none"), &root.join("nothing")), "none installed");
        fs::remove_dir_all(&root).unwrap();
    }
}
