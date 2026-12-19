//! Public-repository hygiene scans run as part of `wc-dev lint`:
//! - No tracked file under `player/`, no player account or character name from `WTF/Account`,
//!   and no identifying line from this PC's `character*.txt` exports.
//! - No private-server code or data (server emulator project names), except the paragraphs
//!   that state this ban (`CLAUDE.md`, `agent/code.md`, and this module).
use anyhow::{Context, Result, bail};
use std::{
    collections::HashMap,
    fs,
    io::Write,
    path::{Path, PathBuf},
    process::{Command, Stdio},
};

/// Allowed files that may contain paragraphs stating the ban on private-server code or data.
const BAN_STATEMENT_FILES: &[&str] = &["CLAUDE.md", "agent/code.md", "crates/wc-dev/src/privacy.rs"];

// No private-server code or data, ever (the player, 2026-12-04): a tracked file naming a
// server emulator's project fails, except the paragraphs that state this ban (CLAUDE.md,
// agent/code.md, and this module). It reads names only, never what a file was derived from:
// a packer reading only allowed sources is its own job (tools/data/baseline_pack.py).
const PRIVATE_SERVER_PATTERN: &str =
    r"(trinity ?core|c?mangos|vmangos|anocore|azeroth ?core|classic-?db)";

pub struct Report {
    violations: Vec<String>,
}

impl Report {
    pub fn print(&self) -> bool {
        if self.violations.is_empty() {
            println!("privacy & private-server scans clean");
            return true;
        }
        for v in &self.violations {
            println!("{v}");
        }
        false
    }
}

pub fn scan() -> Result<Report> {
    let accounts = wow_companion_settings::Settings::load()
        .get("addons")
        .and_then(|addons| wow_companion_settings::client_dir(Path::new(addons)).map(|c| c.join("WTF").join("Account")));
    let data_dir = wow_companion_settings::dir();
    let violations = check_repo(Path::new("."), accounts.as_deref(), data_dir.as_deref())?;
    Ok(Report { violations })
}

fn check_repo(
    root: &Path,
    accounts_dir: Option<&Path>,
    data_dir: Option<&Path>,
) -> Result<Vec<String>> {
    let names = accounts_dir.map(collect_account_and_character_names).unwrap_or_default();
    let export_tokens = data_dir.map(collect_export_tokens).unwrap_or_default();

    let ((player_res, names_res), (tokens_res, emulator_res)) = rayon::join(
        || rayon::join(|| check_no_tracked_player(root), || check_player_names(root, &names)),
        || {
            rayon::join(
                || check_export_tokens(root, &export_tokens),
                || check_private_server(root),
            )
        },
    );

    let mut violations = Vec::new();
    for res in [player_res, names_res, tokens_res, emulator_res] {
        if let Some(msg) = res? {
            violations.push(msg);
        }
    }
    Ok(violations)
}

fn subdirs(dir: &Path) -> Vec<PathBuf> {
    let mut found: Vec<PathBuf> = fs::read_dir(dir)
        .into_iter()
        .flatten()
        .flatten()
        .map(|entry| entry.path())
        .collect();
    found.retain(|path| path.is_dir() && !path.ends_with("SavedVariables"));
    found
}

fn collect_account_and_character_names(accounts: &Path) -> Vec<String> {
    let mut names = Vec::new();
    for account in subdirs(accounts) {
        if let Some(name) = account.file_name() {
            names.push(name.to_string_lossy().into_owned());
        }
        for character in subdirs(&account).iter().flat_map(|realm| subdirs(realm)) {
            if let Some(name) = character.file_name() {
                // The whole name only: a part alone is a common word or a public NPC's name
                // ("Bank", "Penny"), and the whole name is what identifies the player.
                names.push(name.to_string_lossy().replace('-', " "));
            }
        }
    }
    names.sort();
    names.dedup();
    names
}

fn collect_export_tokens(data_dir: &Path) -> Vec<String> {
    let mut tokens = Vec::new();
    for entry in fs::read_dir(data_dir).into_iter().flatten().flatten() {
        let path = entry.path();
        let fname = path.file_name().and_then(|n| n.to_str()).unwrap_or("");
        if (fname == "character.txt" || (fname.starts_with("character-") && fname.ends_with(".txt")))
            && path.is_file()
            && let Ok(text) = fs::read_to_string(&path)
        {
            tokens.extend(export_identifying_strings(&text));
        }
    }
    tokens.sort();
    tokens.dedup();
    tokens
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

fn check_no_tracked_player(root: &Path) -> Result<Option<String>> {
    let tracked = crate::source::git_at(root, &["--no-optional-locks", "ls-files", "--", "player"])
        .context("checking tracked files under player/")?;
    let trimmed = tracked.trim_end();
    if trimmed.is_empty() {
        Ok(None)
    } else {
        Ok(Some(format!(
            "privacy: tracked under player/, the player's own repository:\n{trimmed}"
        )))
    }
}

fn git_grep_patterns(root: &Path, args: &[&str], patterns: &[String]) -> Result<String> {
    let mut input = String::new();
    for pat in patterns {
        if !pat.is_empty() && !pat.contains('\n') && !pat.contains('\r') {
            input.push_str(pat);
            input.push('\n');
        }
    }
    if input.is_empty() {
        return Ok(String::new());
    }
    let mut child = Command::new("git")
        .arg("--no-optional-locks")
        .arg("grep")
        .args(args)
        .args(["-f", "-"])
        .current_dir(root)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .context("running git grep")?;
    let mut stdin = child.stdin.take().unwrap();
    let (written, output) = std::thread::scope(|s| {
        let writer = s.spawn(move || {
            let res = stdin.write_all(input.as_bytes());
            drop(stdin);
            res
        });
        let output = child.wait_with_output();
        (writer.join().unwrap(), output)
    });
    let output = output.context("waiting for git grep")?;
    match output.status.code() {
        Some(0) => {
            written.context("writing patterns to git grep")?;
            Ok(String::from_utf8_lossy(&output.stdout).into_owned())
        }
        Some(1) => {
            written.context("writing patterns to git grep")?;
            Ok(String::new())
        }
        _ => bail!(
            "git grep failed: {}",
            String::from_utf8_lossy(&output.stderr).trim()
        ),
    }
}

fn check_player_names(root: &Path, names: &[String]) -> Result<Option<String>> {
    let hits = git_grep_patterns(root, &["-n", "-I", "-w", "-F"], names)?;
    let trimmed = hits.trim_end();
    if trimmed.is_empty() {
        Ok(None)
    } else {
        Ok(Some(format!(
            "privacy: tracked files name the player's accounts or characters:\n{trimmed}"
        )))
    }
}

fn check_export_tokens(root: &Path, tokens: &[String]) -> Result<Option<String>> {
    let hits = git_grep_patterns(root, &["-n", "-I", "-F"], tokens)?;
    let trimmed = hits.trim_end();
    if trimmed.is_empty() {
        Ok(None)
    } else {
        Ok(Some(format!(
            "privacy: tracked files reproduce identifying lines from this PC's character export(s):\n{trimmed}"
        )))
    }
}

fn paragraph_states_ban(
    root: &Path,
    path: &str,
    line: usize,
    cache: &mut HashMap<String, Vec<String>>,
) -> bool {
    if !BAN_STATEMENT_FILES.contains(&path) {
        return false;
    }
    let lines = cache.entry(path.to_owned()).or_insert_with(|| {
        fs::read_to_string(root.join(path))
            .unwrap_or_default()
            .lines()
            .map(str::to_owned)
            .collect()
    });
    let Some(idx) = line.checked_sub(1).filter(|&i| i < lines.len()) else {
        return false;
    };
    let (mut a, mut b) = (idx, idx);
    while a > 0 && !lines[a - 1].trim().is_empty() {
        a -= 1;
    }
    while b + 1 < lines.len() && !lines[b + 1].trim().is_empty() {
        b += 1;
    }
    lines[a..=b]
        .join("\n")
        .to_lowercase()
        .contains("private-server code or data")
}

fn check_private_server(root: &Path) -> Result<Option<String>> {
    let output = Command::new("git")
        .args([
            "--no-optional-locks",
            "grep",
            "-n",
            "-I",
            "-i",
            "-w",
            "-P",
            "-e",
            PRIVATE_SERVER_PATTERN,
        ])
        .current_dir(root)
        .output()
        .context("running git grep for private-server scan")?;
    let hits = match output.status.code() {
        Some(0) => String::from_utf8_lossy(&output.stdout).into_owned(),
        Some(1) => return Ok(None),
        _ => bail!(
            "git grep failed: {}",
            String::from_utf8_lossy(&output.stderr).trim()
        ),
    };
    let mut bad = Vec::new();
    let mut cache = HashMap::new();
    for hit in hits.lines() {
        let mut parts = hit.splitn(3, ':');
        let (Some(path), Some(line)) = (
            parts.next(),
            parts.next().and_then(|n| n.parse::<usize>().ok()),
        ) else {
            continue;
        };
        if !paragraph_states_ban(root, path, line, &mut cache) {
            bad.push(hit.to_string());
        }
    }
    if bad.is_empty() {
        Ok(None)
    } else {
        Ok(Some(format!(
            "private-server: tracked files name a server emulator's project (the player's ban on private-server code and data):\n{}",
            bad.join("\n")
        )))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn init_repo(dir: &Path) {
        let run = |args: &[&str]| {
            let out = Command::new("git").args(args).current_dir(dir).output().unwrap();
            assert!(out.status.success(), "{args:?}: {out:?}");
        };
        run(&["init", "-q"]);
        run(&["config", "user.name", "test"]);
        run(&["config", "user.email", "test@example.org"]);
    }

    fn stage(dir: &Path, rel: &str, content: &str) {
        let full = dir.join(rel);
        if let Some(parent) = full.parent() {
            fs::create_dir_all(parent).unwrap();
        }
        fs::write(&full, content).unwrap();
        let out = Command::new("git")
            .args(["add", "--", rel])
            .current_dir(dir)
            .output()
            .unwrap();
        assert!(out.status.success(), "{out:?}");
    }

    fn unstage_and_delete(dir: &Path, rel: &str) {
        let out = Command::new("git")
            .args(["rm", "-qf", "--", rel])
            .current_dir(dir)
            .output()
            .unwrap();
        assert!(out.status.success(), "{out:?}");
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
        assert!(got.contains(
            &"16 main hand: Sample Axe (90016) ilvl 55, TWO-HAND, link item:90016:1111:::::::50:::::, durability 80/100"
                .to_string()
        ));
    }

    #[test]
    fn catches_tracked_player_files_account_character_names_and_export_lines() -> Result<()> {
        let tmp = tempfile::tempdir()?;
        let repo = tmp.path().join("repo");
        let accounts = tmp.path().join("WTF").join("Account");
        let data_dir = tmp.path().join("data");
        fs::create_dir_all(&repo)?;
        fs::create_dir_all(accounts.join("MYACCT42").join("SavedVariables"))?;
        fs::create_dir_all(accounts.join("MYACCT42").join("RealmOne").join("Penny-Bank"))?;
        fs::create_dir_all(&data_dir)?;
        fs::write(
            data_dir.join("character-main.txt"),
            "-- WowCompanion context, 2025-02-03 04:05:06, client 1.60.1\n\
             == character ==\n\
             name: SecretHero\n\
             == equipped ==\n\
             12 finger2: Ring (90012), link item:90012::::::::50:100:::1:5001::::::\n",
        )?;

        init_repo(&repo);
        // Partial character name ("Penny" or "Bank" alone) and SavedVariables must not trigger.
        stage(&repo, "notes.txt", "Penny visits the Bank and SavedVariables.\n");
        assert!(check_repo(&repo, Some(&accounts), Some(&data_dir))?.is_empty());

        // 1. Tracked file under player/.
        stage(&repo, "player/profile.md", "private\n");
        let hits = check_repo(&repo, Some(&accounts), Some(&data_dir))?;
        assert!(hits.iter().any(|h| h.contains("tracked under player/")), "{hits:?}");
        unstage_and_delete(&repo, "player/profile.md");

        // 2. Account name.
        stage(&repo, "leak.txt", "logged into MYACCT42 today\n");
        let hits = check_repo(&repo, Some(&accounts), Some(&data_dir))?;
        assert!(hits.iter().any(|h| h.contains("accounts or characters") && h.contains("leak.txt")), "{hits:?}");

        // 3. Full character name (hyphen normalized to space).
        stage(&repo, "leak.txt", "met Penny Bank in town\n");
        let hits = check_repo(&repo, Some(&accounts), Some(&data_dir))?;
        assert!(hits.iter().any(|h| h.contains("accounts or characters") && h.contains("leak.txt")), "{hits:?}");

        // 4. Character export identifying line.
        stage(&repo, "leak.txt", "copied item:90012::::::::50:100:::1:5001:::::: here\n");
        let hits = check_repo(&repo, Some(&accounts), Some(&data_dir))?;
        assert!(hits.iter().any(|h| h.contains("character export(s)") && h.contains("leak.txt")), "{hits:?}");

        unstage_and_delete(&repo, "leak.txt");
        assert!(check_repo(&repo, Some(&accounts), Some(&data_dir))?.is_empty());
        Ok(())
    }

    #[test]
    fn catches_private_server_names_except_ban_statement_paragraphs() -> Result<()> {
        let tmp = tempfile::tempdir()?;
        let repo = tmp.path().join("repo");
        fs::create_dir_all(&repo)?;
        init_repo(&repo);

        // Assemble probe words at runtime so this test does not trip the repository scan itself.
        let banned = ["azeroth", "core"].concat();
        let classic = ["classic", "db"].join("-");

        // Allowed ban-statement paragraphs pass.
        stage(
            &repo,
            "CLAUDE.md",
            &format!("- No private-server code or data: never use {banned} or {classic}.\n\nUnrelated paragraph.\n"),
        );
        stage(
            &repo,
            "agent/code.md",
            &format!("Never private-server code or data ({banned}).\n"),
        );
        assert!(check_repo(&repo, None, None)?.is_empty());

        // Same allowed file, but outside a paragraph mentioning "private-server code or data", fails.
        stage(
            &repo,
            "CLAUDE.md",
            &format!("- No private-server code or data.\n\nSecond paragraph mentions {banned}.\n"),
        );
        let hits = check_repo(&repo, None, None)?;
        assert!(hits.iter().any(|h| h.contains("CLAUDE.md:3:")), "{hits:?}");

        // Any other file fails even if the paragraph mentions "private-server code or data".
        stage(&repo, "CLAUDE.md", "- No private-server code or data.\n");
        stage(
            &repo,
            "src/other.rs",
            &format!("// private-server code or data: {classic}\n"),
        );
        let hits = check_repo(&repo, None, None)?;
        assert!(hits.iter().any(|h| h.contains("src/other.rs:1:")), "{hits:?}");
        Ok(())
    }
}
