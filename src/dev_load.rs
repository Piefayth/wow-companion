//! `wow-companion dev-load`: a worktree's changed addon files
//! run again in the running game, as the addons' own code, so a builder sees its work
//! without the player's reload (tools/preview.py's way in; docs/ui-style.md, "Seeing
//! your work"). Compare the worktree (including local edits) and the installed files
//! to their common Git base, found from the install's Build.lua. Only a worktree
//! change whose installed file still matches the base can go.
//! `--restore` runs the installed copies of the same files, putting the code back.
//! A preview carries the installed text alongside every edit in a single read of
//! the two trees. The game owns those copies until its preview lease ends.
//!
//! The files go as one `dev_load` message (src/message.rs) through the running
//! companion's channel, an ask like `strip --look` (src/strip.rs), and the game's
//! answer is printed: `LOADED <files>` and each Lua error the run raised, or why it
//! ran nothing (a fight, the game's restriction: exit 1). The game takes `dev_load`
//! only from the PC's own writes (Link.lua). For an agent shell, the companion's
//! slot marker selects the conversation whose live-edit setting must be on.
//!
//! What it cannot show is said, never sent: a .toc (read at the game's start), an
//! .xml, art or any file the game reads from disk only at its load, a file of an
//! addon folder the game has not got (a restart), a file no .toc names, a file the
//! worktree's own check refuses (tools/dev_load_refused.txt: one whose second run
//! leaves the session otherwise than it was, one using its addon's private table, one
//! marked never), a data addon's file (`data_addon`), and a set past the `BUDGET`
//! (all of it refused, each file said). The inbox keeps the dev_load only until the
//! game answers it, its due passes or the next replaces it (src/inbox.rs), so at
//! most one is ever there. What was built once at load from the old code stays as
//! built (docs/ui-style.md §11; Link.lua's dev_load says what running a file again
//! reaches). A reload clears all of it.

use std::{collections::{BTreeMap, HashMap}, fs, io, path::Path, process::Command};

use crate::strip::{self, Ask};
use wow_companion_settings::Settings;

/// How long the game has to answer, from the send: it runs none of it after.
const SECONDS: f64 = 30.0;

/// No slot marker in a developer's terminal. A present, empty marker is Main.
pub(crate) fn permission(settings: &Settings) -> io::Result<()> {
    if let Some(slot) = std::env::var_os(wow_companion_settings::AGENT_SLOT) {
        let slot = slot.to_string_lossy();
        if !crate::settings_page::dev_load(settings, &slot) {
            let name = crate::settings_page::named(settings, &slot);
            return Err(io::Error::new(io::ErrorKind::PermissionDenied, format!("Live addon edits are off for the {name} conversation.")));
        }
    }
    Ok(())
}

#[derive(Clone, Copy, PartialEq)]
pub(crate) enum Mode<'a> {
    Load,
    Restore,
    Preview { id: &'a str, previous: &'a str, seconds: u32 },
}

/// Operate on an existing lease even when combat holds sandboxed Lua asks.
pub(crate) fn lease(id: &str, release: bool) -> io::Result<()> {
    if !release {
        permission(&Settings::load())?;
    }
    let answer = strip::ask(Ask::Lease { owner: id.into(), release }, SECONDS)?;
    println!("{}", std::str::from_utf8(&answer).map_err(io::Error::other)?);
    Ok(())
}

pub(crate) fn command(worktree: &Path, mode: Mode<'_>) -> io::Result<()> {
    let settings = Settings::load();
    permission(&settings)?;
    let installed = settings
        .get("addons")
        .map(std::path::PathBuf::from)
        .ok_or_else(|| io::Error::other("no AddOns folder set: run wow-companion-setup"))?;
    let plan = plan(worktree, &installed, mode)?;
    for (path, why) in &plan.not_sent {
        println!("not sent: {path}: {why}");
    }
    let ask = if let Mode::Preview { id, previous, seconds } = mode {
        if !plan.not_sent.is_empty() {
            return Err(io::Error::other("preview needs every change to have a live, restorable copy"));
        }
        Ask::Preview { id: id.into(), previous: previous.into(), seconds, build: plan.build, files: plan.files }
    } else {
        if plan.files.is_empty() {
            println!("nothing to load");
            return Ok(());
        }
        Ask::DevLoad(plan.files.into_iter().map(|(path, text, _)| (path, text)).collect())
    };
    let answer = String::from_utf8(strip::ask(ask, SECONDS)?).map_err(io::Error::other)?;
    if let Some(why) = answer.strip_prefix("BUSY ") {
        return Err(io::Error::other(format!("nothing run: {why}")));
    }
    if matches!(mode, Mode::Preview { .. }) && answer.starts_with("LOADED") {
        return Err(io::Error::other("the running Link addon needs preview lease support"));
    }
    for line in answer.lines() {
        if line.starts_with('x') {
            println!("LUA ERROR {line}");
        } else {
            println!("{line}");
        }
    }
    Ok(())
}

/// Load-ordered (path, source, installed rollback source) and each refusal.
/// Only a lease carries rollback source.
#[derive(Debug, Default, PartialEq)]
struct Plan {
    build: String,
    files: Vec<(String, String, String)>,
    not_sent: Vec<(String, String)>,
}

fn plan(worktree: &Path, installed: &Path, mode: Mode<'_>) -> io::Result<Plan> {
    let suite = worktree.join("addon");
    let rank = load_order(&suite);
    let refused = refused(worktree)?;
    let mut changed = Vec::new();
    let build = crate::context::installed_build(installed).ok_or_else(|| io::Error::other("no installed build stamp"))?;
    let mut plan = Plan { build, ..Plan::default() };
    for (path, blob) in sources(worktree, &plan.build)? {
        let Some((addon, rest)) = path.strip_prefix("addon/").and_then(|p| p.split_once('/')) else { continue };
        if addon.eq_ignore_ascii_case(crate::context::LINK) && rest.split('/').next().is_some_and(|p| p.eq_ignore_ascii_case("Stream")) { continue }
        let there = installed.join(addon).join(rest);
        let here = worktree.join(&path);
        let (now, was) = (read(&here)?, read(&there)?);
        if now == was {
            continue;
        }
        let relative = format!("{addon}/{rest}");
        let base = blob.map(|id| git(worktree, &["cat-file", "blob", &id]).map(normalize)).transpose()?;
        if now == base {
            continue;
        }
        let why = if was != base {
            Some("refused: both the worktree and the installed file changed since their merge base")
        } else if NEVER.iter().any(|fixed| relative.eq_ignore_ascii_case(fixed)) {
            Some("refused: the channel and sandbox files cannot be replaced in a running session")
        } else if data_addon(addon) {
            Some("refused: a data addon's file, written by its tool: it reaches the game by an install and a reload")
        } else if let Some(why) = refused.get(&relative.to_ascii_lowercase()) {
            Some(why.as_str())
        } else if now.is_none() {
            Some("removed: what it made stays until a reload")
        } else if !installed.join(addon).is_dir() {
            Some("a new addon folder: needs an install and a game restart")
        } else if path.ends_with(".toc") {
            Some("a .toc is read at the game's start (a new file in it: at a reload; a new addon folder: a restart)")
        } else if !path.ends_with(".lua") {
            Some(if [".tga", ".blp", ".png"].iter().any(|ext| path.to_lowercase().ends_with(ext)) {
                "the game reads the installed copy at its load: needs an install and a reload (a changed texture also a new name)"
            } else {
                "the game reads the installed copy at its load: needs an install and a reload"
            })
        } else if !rank.contains_key(&path) {
            Some("named by no .toc: the game never loads it")
        } else if mode != Mode::Load && was.is_none() {
            Some("new: nothing installed to put back")
        } else {
            None
        };
        match why {
            Some(why) => plan.not_sent.push((path, why.to_string())),
            None => {
                let (text, back) = match mode {
                    Mode::Load => (source(&here, now)?, String::new()),
                    Mode::Restore => (source(&there, was)?, String::new()),
                    Mode::Preview { .. } => (source(&here, now)?, source(&there, was)?),
                };
                changed.push((rank[&path], (relative, text, back)));
            }
        }
    }
    changed.sort();
    let carried: usize = changed.iter().map(|(_, (_, text, back))| text.len() + back.len()).sum();
    if carried > BUDGET {
        for (_, (path, text, back)) in changed {
            let why = format!("refused, with every file of this dev-load: {} KB of {} KB, past the {} KB one may carry: install and reload", (text.len() + back.len()) >> 10, carried >> 10, BUDGET >> 10);
            plan.not_sent.push((format!("addon/{path}"), why));
        }
        return Ok(plan);
    }
    plan.files = changed.into_iter().map(|(_, file)| file).collect();
    Ok(plan)
}

/// The most file text one dev-load carries. The inbox holds it, and every slot
/// load reads it, until the game has answered it (src/inbox.rs): 2.2 ms a slot
/// load for each MB, measured (31.7 MB: 65-70 ms, 2026-12-10). A changed set
/// larger than this is never a preview's: the install it is measured against is
/// behind (the incident's 43 code files from a stale install were 1.4 MB).
const BUDGET: usize = 2 << 20;

/// Generated data addons can carry megabytes per file. Install and reload them as a unit.
fn data_addon(addon: &str) -> bool {
    addon.starts_with("WowCompanion_Walk")
        || matches!(
            addon,
            "WowCompanion_Items" | "Compendium_EGLink" | "Compendium_DropTables"
                | "Compendium_Places" | "Compendium_PlacesLocal"
                | "Compendium_Spells" | "Compendium_SpellsLocal"
        )
}

/// These files enforce the channel and sandbox. Their exclusion is independent of the worktree.
const NEVER: &[&str] = &[
    "WowCompanion_Link/Link.lua",
    "WowCompanion_Link/Status.lua",
    "WowCompanion_Link/Strip.lua",
    "WowCompanion_Agent/Sandbox.lua",
];

/// What the worktree's own check found no file may run again: { "Addon/File.lua": why }, from
/// tools/dev_load_refused.txt, which `python -I tools/guard.py tools/load_all.py --again` writes (a file whose
/// second run left the session broken, one that uses its addon's private table, one marked
/// `-- dev-load: never (why)`).
fn refused(worktree: &Path) -> io::Result<HashMap<String, String>> {
    let path = worktree.join("tools").join("dev_load_refused.txt");
    Ok(fs::read_to_string(&path).map_err(|err| io::Error::new(err.kind(), format!("{}: {err}", path.display())))?
        .lines()
        .filter(|line| !line.starts_with('#'))
        .filter_map(|line| line.split_once(": "))
        .map(|(file, why)| (file.to_ascii_lowercase(), format!("refused: {why}")))
        .collect())
}

fn git(worktree: &Path, args: &[&str]) -> io::Result<Vec<u8>> {
    let mut command = Command::new("git");
    wow_companion_settings::platform::hide_window(&mut command);
    let out = command
        .arg("-C")
        .arg(worktree)
        .args(args)
        .output()?;
    if !out.status.success() {
        return Err(io::Error::other(format!("git {} in {} failed: {}", args.join(" "), worktree.display(), String::from_utf8_lossy(&out.stderr).trim())));
    }
    Ok(out.stdout)
}

/// Changed addon paths mapped to their original blob, or None for an addition.
/// The raw diff covers committed, staged, unstaged and deleted files. Untracked
/// files follow the same ignore rules as git add.
fn sources(worktree: &Path, build: &str) -> io::Result<BTreeMap<String, Option<String>>> {
    let commit = build.split_once('-').filter(|(id, hash)| !id.is_empty() && hash.len() == 16
        && id.bytes().chain(hash.bytes()).all(|c| c.is_ascii_hexdigit()))
        .ok_or_else(|| io::Error::other(format!("installed build {build} has no Git commit")))?.0;
    let base = git(worktree, &["merge-base", "--all", "HEAD", commit])?;
    let base = std::str::from_utf8(&base).map_err(io::Error::other)?.trim();
    if base.lines().count() != 1 {
        return Err(io::Error::other("the worktree and installed build need a single merge base"));
    }
    let raw = git(worktree, &["diff", "--raw", "-z", "--no-abbrev", "--no-renames", base, "--", "addon"])?;
    let mut fields = std::str::from_utf8(&raw).map_err(io::Error::other)?.split_terminator('\0');
    let mut paths = BTreeMap::new();
    while let Some(header) = fields.next() {
        let blob = header.split_whitespace().nth(2).ok_or_else(|| io::Error::other("missing git diff blob"))?;
        let path = fields.next().ok_or_else(|| io::Error::other("missing git diff path"))?;
        paths.insert(path.to_owned(), (!blob.bytes().all(|c| c == b'0')).then(|| blob.to_owned()));
    }
    let others = git(worktree, &["ls-files", "-z", "--others", "--exclude-standard", "--", "addon"])?;
    for path in std::str::from_utf8(&others).map_err(io::Error::other)?.split_terminator('\0') {
        paths.entry(path.to_owned()).or_insert(None);
    }
    Ok(paths)
}

/// A file's bytes as Lua reads them (an installed copy may end its lines in CR LF).
fn read(path: &Path) -> io::Result<Option<Vec<u8>>> {
    match fs::read(path) {
        Ok(bytes) => Ok(Some(normalize(bytes))),
        Err(err) if err.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(err) => Err(err),
    }
}

fn source(path: &Path, bytes: Option<Vec<u8>>) -> io::Result<String> {
    let bytes = bytes.ok_or_else(|| io::Error::other(format!("missing source {}", path.display())))?;
    String::from_utf8(bytes).map_err(|err| io::Error::new(io::ErrorKind::InvalidData, format!("{}: {err}", path.display())))
}

#[cfg(test)]
#[test]
fn executable_source_is_never_repaired() {
    let path = Path::new("café.lua");
    let lua = "return '雪'";
    assert_eq!(source(path, Some(lua.as_bytes().to_vec())).unwrap(), lua);
    let err = source(path, Some(vec![0xff])).unwrap_err();
    assert!(err.to_string().contains("café.lua") && err.to_string().contains("utf-8"));
}

fn normalize(bytes: Vec<u8>) -> Vec<u8> {
    if !bytes.contains(&b'\r') {
        return bytes;
    }
    let mut out = Vec::with_capacity(bytes.len());
    for (at, &byte) in bytes.iter().enumerate() {
        if !(byte == b'\r' && bytes.get(at + 1) == Some(&b'\n')) {
            out.push(byte);
        }
    }
    out
}

/// Every addon file a .toc names, ranked in the order the game loads it: an addon
/// after those it names in its .toc (`## Dependencies`, `## RequiredDeps`,
/// `## OptionalDeps`), else by name; each addon's files in its .toc's order.
/// -> { "addon/<Addon>/<file>": rank }
fn load_order(suite: &Path) -> HashMap<String, usize> {
    let mut tocs: HashMap<String, String> = HashMap::new();
    for entry in fs::read_dir(suite).into_iter().flatten().flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        if let Ok(toc) = fs::read_to_string(entry.path().join(format!("{name}.toc"))) {
            tocs.insert(name, toc);
        }
    }
    let mut names: Vec<&String> = tocs.keys().collect();
    names.sort();
    let mut order: Vec<String> = Vec::new();
    fn visit(name: &str, tocs: &HashMap<String, String>, order: &mut Vec<String>, path: &mut Vec<String>) {
        if order.iter().any(|done| done == name) || path.iter().any(|on| on == name) {
            return;
        }
        path.push(name.to_string());
        for field in ["Dependencies", "RequiredDeps", "OptionalDeps"] {
            for dep in crate::install::toc_values(&tocs[name], field) {
                if tocs.contains_key(&dep) {
                    visit(&dep, tocs, order, path);
                }
            }
        }
        path.pop();
        order.push(name.to_string());
    }
    for name in names {
        visit(name, &tocs, &mut order, &mut Vec::new());
    }
    let mut rank = HashMap::new();
    for name in &order {
        for line in tocs[name].lines().map(str::trim).filter(|line| !line.is_empty() && !line.starts_with('#')) {
            let next = rank.len();
            rank.insert(format!("addon/{name}/{}", line.replace('\\', "/")), next);
        }
    }
    rank
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write(root: &Path, path: &str, text: &str) {
        let path = root.join(path);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, text).unwrap();
    }

    fn commit(tree: &Path) -> String {
        git(tree, &["add", "-A"]).unwrap();
        git(tree, &["-c", "user.name=Test", "-c", "user.email=test@example.org", "commit", "-qm", "fixture"]).unwrap();
        String::from_utf8(git(tree, &["rev-parse", "--short=10", "HEAD"]).unwrap()).unwrap().trim().to_owned()
    }

    fn stamp(game: &Path, id: &str) {
        write(game, "WowCompanion_Link/Build.lua", &format!("WowCompanion_Build = \"{id}-0000000000000000\"\n"));
    }

    #[test]
    fn the_command_and_help_use_the_callers_conversation() {
        let local = std::env::temp_dir().join(format!("wc-permission-{}", std::process::id()));
        write(&local, "wow-companion/settings.toml", "name_main = \"Workshop\"\ndev_load_r2 = \"on\"\n");
        for (slot, outcome) in [(None, "allowed"), (Some(""), "Workshop"), (Some("l2"), "Three"), (Some("r2"), "allowed")] {
            let mut child = Command::new(std::env::current_exe().unwrap());
            child.args(["--exact", "dev_load::tests::caller", "--ignored"])
                .env("LOCALAPPDATA", &local).env("WC_TEST_PERMISSION", outcome).env_remove(wow_companion_settings::AGENT_SLOT);
            if let Some(slot) = slot { child.env(wow_companion_settings::AGENT_SLOT, slot); }
            let out = child.output().unwrap();
            assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stdout));
        }
        fs::remove_dir_all(local).unwrap();
    }

    #[test]
    #[ignore = "started with an isolated settings file and caller environment"]
    fn caller() {
        let Ok(outcome) = std::env::var("WC_TEST_PERMISSION") else { return };
        assert_eq!(crate::commands::usage().contains("dev-load"), outcome == "allowed");
        for mode in [Mode::Load, Mode::Restore, Mode::Preview { id: "test", previous: "none", seconds: 120 }] {
            let err = command(Path::new("."), mode).unwrap_err();
            if outcome == "allowed" {
                assert!(err.to_string().starts_with("no AddOns folder set"));
            } else {
                assert_eq!(err.kind(), io::ErrorKind::PermissionDenied);
                assert_eq!(err.to_string(), format!("Live addon edits are off for the {outcome} conversation."));
            }
        }
    }

    #[test]
    fn what_changed_is_sent_in_load_order_and_the_rest_said() {
        let root = std::env::temp_dir().join(format!("wc-dev-load-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let (tree, game) = (root.join("tree"), root.join("AddOns"));
        fs::create_dir_all(&tree).unwrap();
        git(&tree, &["init", "-q"]).unwrap();
        // Core, and Bags after it (it names Core), each file in its .toc's order
        let core_toc = "## Title: Core\n\nStyle.lua\nPage.lua\n";
        let bags_toc = "## Title: Bags\n## Dependencies: Core\n\nCounter.lua\nNew.lua\n";
        for (path, text) in [
            ("addon/Core/Core.toc", core_toc),
            ("addon/Core/Style.lua", "S = 1\n"),
            ("addon/Core/Page.lua", "P = 1\n"),
            ("addon/Core/Art.tga", "a"),
            ("addon/Core/Loose.lua", "L = 1\n"),
            ("addon/Bags/Bags.toc", bags_toc),
            ("addon/Bags/Counter.lua", "C = 1\n"),
        ] {
            write(&game, &path["addon/".len()..], text);
            write(&tree, path, text);
        }
        // the installed copy in CR LF is the same file
        write(&game, "Core/Page.lua", "P = 1\r\n");
        stamp(&game, &commit(&tree));
        write(&tree, "addon/Core/Style.lua", "S = 2\n");
        for path in NEVER {
            let (addon, file) = path.split_once('/').unwrap();
            let toc = format!("{addon}/{addon}.toc");
            let entries = format!("{}{file}\n", fs::read_to_string(game.join(&toc)).unwrap_or_default());
            write(&game, &toc, &entries);
            write(&tree, &format!("addon/{toc}"), &entries);
            write(&tree, &format!("addon/{path}"), "X = 2\n");
        }
        write(&tree, "addon/Bags/Counter.lua", "C = 2\n");
        write(&tree, "addon/Bags/New.lua", "N = 1\n");
        write(&tree, "addon/Bags/Bags.toc", &format!("{bags_toc}Later.lua\n"));
        write(&tree, "addon/Core/Art.tga", "b");
        write(&tree, "addon/Core/Loose.lua", "L = 2\n");
        write(&tree, "addon/Fresh/Fresh.toc", "F.lua\n");
        write(&tree, "addon/Fresh/F.lua", "F = 1\n");
        assert_eq!(plan(&tree, &game, Mode::Load).unwrap_err().kind(), io::ErrorKind::NotFound);
        // Even with none of the permanently excluded paths in the worktree's list.
        write(&tree, "tools/dev_load_refused.txt", "# written by the check\nBags/Counter.lua: its second run left the session broken: events 1 -> 2\n");
        // what the companion writes into a checkout is ignored
        write(&tree, ".gitignore", "addon/Core/Modules.lua\n");
        write(&tree, "addon/Core/Modules.lua", "M = 1\n");

        let sent = plan(&tree, &game, Mode::Load).unwrap();
        let files: Vec<(&str, &str)> = sent.files.iter().map(|(p, t, _)| (p.as_str(), t.as_str())).collect();
        assert_eq!(files, [("Core/Style.lua", "S = 2\n"), ("Bags/New.lua", "N = 1\n")]);
        let said: Vec<&str> = sent.not_sent.iter().map(|(p, _)| p.as_str()).collect();
        assert_eq!(&said[..6], ["addon/Bags/Bags.toc", "addon/Bags/Counter.lua", "addon/Core/Art.tga", "addon/Core/Loose.lua", "addon/Fresh/F.lua", "addon/Fresh/Fresh.toc"]);
        assert_eq!(said.len(), 6 + NEVER.len());
        for path in NEVER {
            assert!(sent.not_sent.iter().any(|(file, why)| file == &format!("addon/{path}") && why.starts_with("refused:")));
        }
        assert!(sent.not_sent[1].1.starts_with("refused: its second run left the session broken"));

        // put back: the installed copies of the same files; a new one has none
        let back = plan(&tree, &game, Mode::Restore).unwrap();
        let files: Vec<(&str, &str)> = back.files.iter().map(|(p, t, _)| (p.as_str(), t.as_str())).collect();
        assert_eq!(files, [("Core/Style.lua", "S = 1\n")]);
        assert!(back.not_sent.iter().any(|(p, why)| p == "addon/Bags/New.lua" && why.starts_with("new")));
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn only_worktree_changes_whose_installed_copy_matches_the_fork_can_go() {
        let root = std::env::temp_dir().join(format!("wc-dev-load-fork-{}", std::process::id()));
        let (tree, game) = (root.join("tree"), root.join("AddOns"));
        fs::create_dir_all(&tree).unwrap();
        git(&tree, &["init", "-q"]).unwrap();
        write(&tree, "tools/dev_load_refused.txt", "");
        write(&tree, "addon/Core/Core.toc", "Behind.lua\nBoth.lua\nBranch.lua\nDirty.lua\nDeleted.lua\n");
        for name in ["Behind", "Both", "Branch", "Dirty", "Deleted"] {
            write(&tree, &format!("addon/Core/{name}.lua"), "base\n");
            write(&game, &format!("Core/{name}.lua"), "base\r\n");
        }
        let fork = commit(&tree);
        for name in ["Behind", "Both"] {
            write(&tree, &format!("addon/Core/{name}.lua"), "installed\n");
            write(&game, &format!("Core/{name}.lua"), "installed\n");
        }
        let installed = commit(&tree);
        git(&tree, &["checkout", "-q", "-b", "preview", &fork]).unwrap();
        write(&tree, "addon/Core/Branch.lua", "committed\n");
        commit(&tree);
        write(&tree, "addon/Core/Both.lua", "staged\n");
        git(&tree, &["add", "addon/Core/Both.lua"]).unwrap();
        write(&game, "Core/Dirty.lua", "uncommitted at install\n");
        write(&tree, "addon/Core/Dirty.lua", "local edit\n");
        fs::remove_file(tree.join("addon/Core/Deleted.lua")).unwrap();

        assert!(plan(&tree, &game, Mode::Load).is_err());
        for id in ["nogit", "badc0ffee0"] {
            stamp(&game, id);
            assert!(plan(&tree, &game, Mode::Load).is_err());
        }
        stamp(&game, &installed);
        for mode in [Mode::Load, Mode::Restore, Mode::Preview { id: "test", previous: "none", seconds: 120 }] {
            let plan = plan(&tree, &game, mode).unwrap();
            let expected = if mode == Mode::Restore { "base\n" } else { "committed\n" };
            let back = if matches!(mode, Mode::Preview { .. }) { "base\n" } else { "" };
            assert_eq!(plan.files, [("Core/Branch.lua".into(), expected.into(), back.into())]);
            assert_eq!(plan.not_sent.len(), 3);
            for name in ["Both", "Dirty"] {
                assert!(plan.not_sent.iter().any(|(path, why)| path == &format!("addon/Core/{name}.lua") && why.contains("merge base")));
            }
            assert!(plan.not_sent.iter().any(|(path, why)| path.ends_with("/Deleted.lua") && why.starts_with("removed")));
        }
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn a_data_addons_file_is_refused_and_a_set_past_the_budget_goes_not_at_all() {
        let root = std::env::temp_dir().join(format!("wc-dev-load-data-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let (tree, game) = (root.join("tree"), root.join("AddOns"));
        fs::create_dir_all(&tree).unwrap();
        git(&tree, &["init", "-q"]).unwrap();
        for (path, text) in [
            ("addon/Core/Core.toc", "A.lua\nB.lua\n"),
            ("addon/Core/A.lua", "A = 1\n"),
            ("addon/Core/B.lua", "B = 1\n"),
            ("addon/WowCompanion_Walk0_1/WowCompanion_Walk0_1.toc", "Tiles.lua\n"),
            ("addon/WowCompanion_Walk0_1/Tiles.lua", "T = 1\n"),
            ("addon/WowCompanion_Items/WowCompanion_Items.toc", "Items.lua\n"),
            ("addon/WowCompanion_Items/Items.lua", "I = 1\n"),
        ] {
            write(&game, &path["addon/".len()..], text);
            write(&tree, path, text);
        }
        stamp(&game, &commit(&tree));
        write(&tree, "tools/dev_load_refused.txt", "# written by the check\n");
        write(&tree, "addon/Core/A.lua", "A = 2\n");
        write(&tree, "addon/WowCompanion_Walk0_1/Tiles.lua", "T = 2\n");
        write(&tree, "addon/WowCompanion_Items/Items.lua", "I = 2\n");
        let sent = plan(&tree, &game, Mode::Load).unwrap();
        assert_eq!(sent.files, [("Core/A.lua".into(), "A = 2\n".into(), String::new())]);
        let data: Vec<&str> = sent.not_sent.iter().filter(|(_, why)| why.starts_with("refused: a data addon's file")).map(|(p, _)| p.as_str()).collect();
        assert_eq!(data, ["addon/WowCompanion_Items/Items.lua", "addon/WowCompanion_Walk0_1/Tiles.lua"]);

        // one file too many bytes: none goes, each said with its size
        write(&tree, "addon/Core/A.lua", &"A".repeat(BUDGET));
        write(&tree, "addon/Core/B.lua", "B = 2\n");
        let over = plan(&tree, &game, Mode::Load).unwrap();
        assert!(over.files.is_empty());
        let refused: Vec<(&str, &str)> = over.not_sent.iter().filter(|(_, why)| why.starts_with("refused, with every file")).map(|(p, w)| (p.as_str(), w.as_str())).collect();
        assert_eq!(refused.iter().map(|(p, _)| *p).collect::<Vec<_>>(), ["addon/Core/A.lua", "addon/Core/B.lua"]);
        assert!(refused[0].1.contains("2048 KB of 2048 KB, past the 2048 KB"), "{}", refused[0].1);
        let _ = fs::remove_dir_all(&root);
    }
}
