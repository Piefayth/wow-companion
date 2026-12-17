//! The player's data, `player/` in the companion's folder: their profile and findings,
//! each conversation's notes and journal, the agents' modules
//! (`player/modules/`, src/modules.rs). It is a git repository of its own, apart from
//! the source and never shipped, so nothing an agent keeps exists only once (the
//! journals, notes and modules were lost to one deletion, 2026-12-02).
//!
//! The companion commits it when an agent's run ends (`after_run`, from
//! runs::finished: a turn, a thinking time, a ponder, a tell or a note), and the
//! watcher every `TICK` (`start`), for what tools run by hand wrote. A commit is
//! made only when something changed; the repository is made at the first one.
//! Every commit runs off the caller's thread, hidden and below normal priority,
//! one at a time across processes (a lock file in `.git`); a failure goes to
//! failures.log once until it changes, and doctor shows the repository's state.

use std::{
    fs::{self, File},
    io,
    path::{Path, PathBuf},
    process::{Command, Output},
    sync::Mutex,
    thread,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

const TICK: Duration = Duration::from_secs(300);

/// `player/` in the companion's folder: every file of the player's data is under it.
pub fn dir() -> PathBuf {
    wow_companion_settings::home().join("player")
}

/// Use the same conversation key as journal_query, including "main".
pub(crate) fn journal(slot: &str) -> PathBuf {
    let slot = wow_companion_voice::Slot::named(slot);
    dir().join(format!("journal-{slot}.json"))
}

/// A conversation's run ended (job `job`, its key `slot`, "" for Main): commit what it
/// wrote, on a thread of its own.
pub(crate) fn after_run(job: u64, slot: &str, thinking: bool) {
    let what = format!("{} request {job}{}", wow_companion_voice::Slot::named(&slot), if thinking { " (thinking time)" } else { "" });
    thread::spawn(move || noted(commit(&dir(), &what)));
}

/// The watcher's commits, for what tools run by hand wrote: one now, then every `TICK`.
pub(crate) fn start() {
    thread::spawn(|| loop {
        noted(commit(&dir(), "watcher"));
        thread::sleep(TICK);
    });
}

/// A commit's failure, in failures.log once until it changes (git missing would
/// otherwise be said at every request).
fn noted(result: io::Result<bool>) {
    static SAID: Mutex<String> = Mutex::new(String::new());
    let failed = result.err().map(|err| err.to_string()).unwrap_or_default();
    let mut said = SAID.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    if *said != failed {
        if !failed.is_empty() {
            crate::logfile::failed(&format!("player data not committed: {failed}"));
        }
        *said = failed;
    }
}

/// Commit everything in `dir` as `what`, making the repository if it is not one yet.
/// Whether a commit was made: none when nothing changed.
fn commit(dir: &Path, what: &str) -> io::Result<bool> {
    fs::create_dir_all(dir)?;
    if !dir.join(".git").exists() {
        git(dir, &["init", "-q"])?;
    }
    // released when dropped, or when the process ends
    let lock = File::create(dir.join(".git").join("wow-companion.lock"))?;
    lock.lock()?;
    git(dir, &["add", "-A"])?;
    // exit 1: something is staged
    if git_status(dir, &["diff", "--cached", "--quiet"])?.status.success() {
        return Ok(false);
    }
    git(dir, &["commit", "-q", "-m", what])?;
    Ok(true)
}

/// The repository as doctor shows it: None when it is not made yet.
pub(crate) struct State {
    /// seconds since the last commit; None before the first
    pub(crate) since: Option<u64>,
    /// files changed since it
    pub(crate) changed: usize,
}

pub(crate) fn state(dir: &Path) -> io::Result<Option<State>> {
    if !dir.join(".git").exists() {
        return Ok(None);
    }
    let changed = git(dir, &["status", "--porcelain"])?.lines().count();
    let last = git_status(dir, &["log", "-1", "--format=%ct"])?;
    let now = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or_default();
    let since = String::from_utf8_lossy(&last.stdout).trim().parse::<u64>().ok().map(|at| now.saturating_sub(at));
    Ok(Some(State { since, changed }))
}

/// git in `dir`, its stdout; a failure is its stderr.
fn git(dir: &Path, args: &[&str]) -> io::Result<String> {
    let out = git_status(dir, args)?;
    if !out.status.success() {
        return Err(io::Error::other(format!("git {}: {}", args.join(" "), String::from_utf8_lossy(&out.stderr).trim())));
    }
    Ok(String::from_utf8_lossy(&out.stdout).into_owned())
}

/// git in `dir`, whatever it exits with. The files are kept byte for byte (no line
/// ending conversion), and the commits are the companion's own.
fn git_status(dir: &Path, args: &[&str]) -> io::Result<Output> {
    let mut command = Command::new("git");
    wow_companion_settings::platform::hide_window(&mut command);
    command
        .arg("-C")
        .arg(dir)
        .args(["-c", "core.autocrlf=false", "-c", "user.name=WoW Companion", "-c", "user.email=wow-companion@localhost"])
        .args(args);
    wow_companion_settings::platform::background(&mut command).output().map_err(|err| match err.kind() {
        io::ErrorKind::NotFound => io::Error::other("git is not installed (or not on PATH)"),
        _ => err,
    })
}

/// A conversation's own notes, `player/notes-<conversation>.md` ("main" for Main):
/// its standing work and plan, kept by the agent, sent with each of its requests so
/// neither a compaction nor starting over loses them. In the player's data (src/data.rs).
pub(crate) fn notes_file(slot: &str) -> std::path::PathBuf {
    dir().join(format!("notes-{}.md", wow_companion_voice::Slot::named(&slot)))
}


#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_folder_becomes_a_repository_and_commits_only_changes() {
        let dir = std::env::temp_dir().join(format!("wc-data-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("modules")).unwrap();
        fs::write(dir.join("journal-l2.json"), "{}\r\n").unwrap();
        fs::write(dir.join("modules").join("A.lua"), "x").unwrap();
        assert!(state(&dir).unwrap().is_none());
        assert!(commit(&dir, "first").unwrap());
        assert!(!commit(&dir, "nothing new").unwrap());
        let now = state(&dir).unwrap().unwrap();
        assert_eq!((now.since.is_some(), now.changed), (true, 0));
        fs::remove_file(dir.join("modules").join("A.lua")).unwrap();
        assert_eq!(state(&dir).unwrap().unwrap().changed, 1);
        assert!(commit(&dir, "a module removed").unwrap());
        assert_eq!(git(&dir, &["log", "--format=%s"]).unwrap().lines().collect::<Vec<_>>(), ["a module removed", "first"]);
        // byte for byte: the CR stays
        assert_eq!(git(&dir, &["show", "HEAD:journal-l2.json"]).unwrap(), "{}\r\n");
        let _ = fs::remove_dir_all(&dir);
    }

    /// Every file of the player's data the companion writes is under `dir()`.
    #[test]
    fn the_players_data_is_under_its_repository() {
        for path in [
            crate::modules::dir(),
            crate::data::notes_file("l2"),
            crate::data::notes_file(""),
            journal("l2"),
        ] {
            assert!(path.starts_with(dir()), "{} is outside {}", path.display(), dir().display());
        }
    }

    /// Nothing but this file and tools/game.py (`DATA`) names the folder: every
    /// path to the player's data, in the companion and the tools, goes through them.
    #[test]
    fn only_the_data_roots_name_the_folder() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR"));
        let mut files = Vec::new();
        for (folder, ext) in [("src", "rs"), ("tools", "py")] {
            for entry in fs::read_dir(root.join(folder)).unwrap().flatten() {
                if entry.path().extension().is_some_and(|e| e == ext) {
                    files.push(entry.path());
                }
            }
        }
        // a path is made with join(...): the game's unit token "player" in an event is not one
        let named = ["\"player/", "'player/"];
        let mut found = Vec::new();
        for file in files {
            let name = file.file_name().unwrap().to_string_lossy().into_owned();
            if name == "data.rs" || name == "game.py" {
                continue;
            }
            let text = fs::read_to_string(&file).unwrap();
            for (n, line) in text.lines().enumerate() {
                if named.iter().any(|named| line.contains(named)) || (line.contains("join(") && line.contains("\"player\"")) {
                    found.push(format!("{name}:{}: {}", n + 1, line.trim()));
                }
            }
        }
        assert!(found.is_empty(), "paths to player/ made outside data.rs and game.py's DATA:\n{}", found.join("\n"));
    }

    fn export_identifying_strings(text: &str) -> Vec<String> {
        let mut out = Vec::new();
        let mut section = "";
        for raw in text.lines() {
            let line = raw.trim();
            if let Some(rest) = line.strip_prefix("-- WowCompanion context, ") {
                if let Some((ts, _)) = rest.split_once(',') {
                    let ts = ts.trim();
                    if !ts.is_empty() {
                        out.push(ts.to_string());
                    }
                }
                continue;
            }
            if let Some(name) = line.strip_prefix("== ").and_then(|s| s.strip_suffix(" ==")) {
                section = name;
                continue;
            }
            match section {
                "character" => {
                    if let Some(val) = line.strip_prefix("name:") {
                        let name = val.trim();
                        if !name.is_empty() {
                            out.push(line.to_string());
                            out.push(format!("Character: {name} ("));
                        }
                    }
                }
                "equipped" => {
                    if let Some((_, rest)) = line.split_once(", link ") {
                        let link = rest.split(',').next().unwrap_or("").trim();
                        if link.starts_with("item:") {
                            out.push(link.to_string());
                        }
                    }
                    if line.contains(", durability ") {
                        out.push(line.to_string());
                    }
                }
                _ => {}
            }
        }
        out
    }

    #[test]
    fn shipped_packs_exclude_personal_observations() -> mlua::Result<()> {
        let addon = Path::new(env!("CARGO_MANIFEST_DIR")).join("addon");
        let lua = mlua::Lua::new();
        lua.load("WowCompanionItems = {}").exec()?;
        for file in ["WowCompanion_Items/Availability.lua", "Compendium_Professions/Data.lua"] {
            lua.load(fs::read(addon.join(file))?).set_name(file).exec()?;
        }
        lua.load(r#"
            local public = {
                ["defined:recipe"] = true, ["defined:eglink-quest"] = true,
                ["observed:eglink-loot"] = true, ["observed:eglink-use"] = true,
                ["observed:eglink-vendor"] = true,
            }
            for row in WowCompanionItems.evidence:gmatch("[^\n]+") do
                local id, facts = row:match("^(%d+)\t[^\t]+\t(.+)$")
                assert(id, "missing item evidence")
                for field in facts:gmatch("[^\t]+") do
                    local source = field:match("^([^=]+)=")
                    assert(public[source], "unapproved source for item " .. id .. ": " .. tostring(source))
                end
            end
            for spell, recipe in pairs(CompendiumProfessions.Recipes) do
                for key in pairs(recipe) do
                    assert(key == 1 or key == 2 or key == 3, "extra recipe field for spell " .. spell)
                end
            end
        "#).exec()
    }

    /// The source repository is public: no tracked file is under player/, and none
    /// names an account or character of this PC's game (the WTF's folders, each
    /// account's `<realm>/<First-Last>`; their names whole, case as written) or
    /// reproduces identifying lines from this PC's character exports (`character*.txt`).
    #[test]
    fn the_source_holds_none_of_the_players_data() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR"));
        let tracked = git(root, &["ls-files", "--", "player"]).unwrap();
        assert!(tracked.is_empty(), "tracked under player/, the player's own repository:\n{tracked}");

        let mut names: Vec<String> = Vec::new();
        if let Some(addons) = wow_companion_settings::Settings::load().get("addons").map(PathBuf::from) {
            if let Some(accounts) = addons.parent().and_then(Path::parent).map(|client| client.join("WTF").join("Account")) {
                let folders = |dir: &Path| -> Vec<PathBuf> {
                    let mut found: Vec<PathBuf> = fs::read_dir(dir).into_iter().flatten().flatten().map(|entry| entry.path()).collect();
                    found.retain(|path| path.is_dir() && !path.ends_with("SavedVariables"));
                    found
                };
                for account in folders(&accounts) {
                    names.push(account.file_name().unwrap().to_string_lossy().into_owned());
                    for character in folders(&account).iter().flat_map(|realm| folders(realm)) {
                        let name = character.file_name().unwrap().to_string_lossy().into_owned();
                        // the whole name only: a part alone is a common word or a public NPC's name
                        // ("Bank", "Penny"), and the whole name is what identifies the player
                        names.push(name.replace('-', " "));
                    }
                }
            }
        }
        names.sort();
        names.dedup();
        if !names.is_empty() {
            let mut args = vec!["grep", "-n", "-I", "-w", "-F"];
            for name in &names {
                args.extend(["-e", name.as_str()]);
            }
            let out = git_status(root, &args).unwrap();
            let hits = String::from_utf8_lossy(&out.stdout);
            assert!(hits.is_empty(), "tracked files name the player's accounts or characters ({names:?}):\n{hits}");
        }

        let mut export_tokens: Vec<String> = Vec::new();
        if let Ok(made) = wow_companion_settings::made_dir() {
            for entry in fs::read_dir(&made).into_iter().flatten().flatten() {
                let path = entry.path();
                let fname = path.file_name().and_then(|n| n.to_str()).unwrap_or("");
                if (fname == "character.txt" || (fname.starts_with("character-") && fname.ends_with(".txt")))
                    && path.is_file()
                {
                    if let Ok(text) = fs::read_to_string(&path) {
                        export_tokens.extend(export_identifying_strings(&text));
                    }
                }
            }
        }
        export_tokens.sort();
        export_tokens.dedup();
        if !export_tokens.is_empty() {
            let mut args = vec!["grep", "-n", "-I", "-F"];
            for tok in &export_tokens {
                args.extend(["-e", tok.as_str()]);
            }
            let out = git_status(root, &args).unwrap();
            let hits = String::from_utf8_lossy(&out.stdout);
            assert!(
                hits.is_empty(),
                "tracked files reproduce identifying lines from this PC's character export(s):\n{hits}"
            );
        }
    }

    #[test]
    fn export_identifying_strings_extracts_timestamp_name_links_and_durability() {
        let sample = "\
-- WowCompanion context, 2025-02-03 04:05:06, client 1.60.1 build 70000
== character ==
name: Samplechar
level: 50
== equipped ==
 1 head: Sample Helm (90001) ilvl 50, durability 41/50
12 finger2: Sample Ring (90012) ilvl 40, link item:90012::::::::50:100:::1:5001::::::
16 main hand: Sample Axe (90016) ilvl 55, TWO-HAND, link item:90016:1111:::::::50:::::, durability 80/100
17 off hand: empty
";
        let got = export_identifying_strings(sample);
        assert!(got.contains(&"2025-02-03 04:05:06".to_string()));
        assert!(got.contains(&"name: Samplechar".to_string()));
        assert!(got.contains(&"Character: Samplechar (".to_string()));
        assert!(got.contains(&"1 head: Sample Helm (90001) ilvl 50, durability 41/50".to_string()));
        assert!(got.contains(&"item:90012::::::::50:100:::1:5001::::::".to_string()));
        assert!(got.contains(&"item:90016:1111:::::::50:::::".to_string()));
        assert!(got.contains(&"16 main hand: Sample Axe (90016) ilvl 55, TWO-HAND, link item:90016:1111:::::::50:::::, durability 80/100".to_string()));
    }

    // No private-server code or data, ever (the player, 2026-12-04): a tracked file naming a
    // server emulator's project fails, but for the paragraphs that state this ban (CLAUDE.md,
    // agent/code.md) and this test's own words. It reads names only, never what a file was
    // derived from: a packer reading only allowed sources is its own job (baseline_pack.py).
    #[test]
    fn the_source_holds_no_private_server_code_or_data() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR"));
        let pattern = r"(trinity ?core|c?mangos|vmangos|anocore|azeroth ?core|classic-?db)";
        let out = git_status(root, &["grep", "-n", "-I", "-i", "-w", "-E", pattern]).unwrap();
        let hits = String::from_utf8_lossy(&out.stdout);
        let mut bad = Vec::new();
        for hit in hits.lines() {
            let mut parts = hit.splitn(3, ':');
            let (Some(path), Some(line)) = (parts.next(), parts.next().and_then(|n| n.parse::<usize>().ok())) else { continue };
            let stating = matches!(path, "CLAUDE.md" | "agent/code.md" | "src/data.rs") && {
                let text = fs::read_to_string(root.join(path)).unwrap_or_default();
                let lines: Vec<&str> = text.lines().collect();
                let (mut a, mut b) = (line - 1, line - 1);
                while a > 0 && !lines[a - 1].trim().is_empty() {
                    a -= 1;
                }
                while b + 1 < lines.len() && !lines[b + 1].trim().is_empty() {
                    b += 1;
                }
                lines[a..=b].join("\n").to_lowercase().contains("private-server code or data")
            };
            if !stating {
                bad.push(hit.to_string());
            }
        }
        assert!(bad.is_empty(), "tracked files name a server emulator's project (the player's ban on private-server code and data):
{}", bad.join("\n"));
    }
}
