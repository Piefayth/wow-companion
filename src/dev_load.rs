//! `wow-companion dev-load <worktree> [--restore]`: a developer's changed addon files
//! run again in the running game, as the addons' own code, so a builder sees its work
//! without the player's reload (tools/preview.py's way in; docs/ui-style.md, "Seeing
//! your work"). What changed is the worktree's `addon/` (what git tracks or would)
//! against the installed copy the game runs: what the game shows is what it loaded.
//! `--restore` runs the installed copies of the same files, putting the code back.
//!
//! The files go as one `dev_load` message (src/message.rs) through the running
//! companion's channel, an ask like `strip --look` (src/strip.rs), and the game's
//! answer is printed: `LOADED <files>` and each Lua error the run raised, or why it
//! ran nothing (a fight, the game's restriction: exit 1). The game takes `dev_load`
//! only from the PC's own writes, never from an agent's step (Link.lua); an agent
//! with a shell can run this command, as it can edit an addon's files.
//!
//! What it cannot show is said, never sent: a .toc (read at the game's start), an
//! .xml, art or any file the game reads from disk only at its load, a file of an
//! addon folder the game has not got (a restart), a file no .toc names, and a file
//! the worktree's own check refuses (tools/dev_load_refused.txt: one whose second run
//! leaves the session otherwise than it was, one using its addon's private table, one
//! marked never). What was built once at load from the old code stays as built
//! (docs/ui-style.md §11; Link.lua's dev_load says what running a file again reaches).
//! A reload clears all of it.

use std::{collections::HashMap, fs, io, path::Path, process::Command};

use crate::strip::{self, Ask};

/// How long the game has to answer, from the send: it runs none of it after.
const SECONDS: f64 = 30.0;

pub(crate) fn command(worktree: &Path, restore: bool) -> io::Result<()> {
    let installed = wow_companion_settings::Settings::load()
        .get("addons")
        .map(std::path::PathBuf::from)
        .ok_or_else(|| io::Error::other("no AddOns folder set: run wow-companion-setup"))?;
    let plan = plan(worktree, &installed, restore)?;
    for (path, why) in &plan.not_sent {
        println!("not sent: {path}: {why}");
    }
    if plan.files.is_empty() {
        println!("nothing to load");
        return Ok(());
    }
    let answer = String::from_utf8_lossy(&strip::ask(Ask::DevLoad(plan.files), SECONDS)?).into_owned();
    if let Some(why) = answer.strip_prefix("BUSY ") {
        return Err(io::Error::other(format!("nothing run: {why}")));
    }
    // LOADED <files run>, SKIPPED <file>: why, x<count> <error>
    for line in answer.lines() {
        if line.starts_with('x') {
            println!("LUA ERROR {line}");
        } else {
            println!("{line}");
        }
    }
    Ok(())
}

/// What a dev-load sends (each file's path under AddOns and its text, in the
/// game's load order) and what it cannot (each path under the worktree, and why).
#[derive(Debug, Default, PartialEq)]
struct Plan {
    files: Vec<(String, String)>,
    not_sent: Vec<(String, String)>,
}

fn plan(worktree: &Path, installed: &Path, restore: bool) -> io::Result<Plan> {
    let suite = worktree.join("addon");
    let rank = load_order(&suite);
    let refused = refused(worktree);
    let mut changed: Vec<(usize, String, String)> = Vec::new();
    let mut plan = Plan::default();
    for path in sources(worktree)? {
        let Some((addon, rest)) = path.strip_prefix("addon/").and_then(|p| p.split_once('/')) else { continue };
        let there = installed.join(addon).join(rest);
        let here = worktree.join(&path);
        let (now, was) = (read(&here), read(&there));
        if now == was {
            continue;
        }
        let why = if let Some(why) = refused.get(&format!("{addon}/{rest}")) {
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
        } else if restore && was.is_none() {
            Some("new: nothing installed to put back; what it made stays until a reload")
        } else {
            None
        };
        match why {
            Some(why) => plan.not_sent.push((path, why.to_string())),
            None => {
                let text = if restore { was } else { now }.unwrap_or_default();
                changed.push((rank[&path], format!("{addon}/{rest}"), String::from_utf8_lossy(&text).into_owned()));
            }
        }
    }
    changed.sort();
    plan.files = changed.into_iter().map(|(_, path, text)| (path, text)).collect();
    Ok(plan)
}

/// What the worktree's own check found no file may run again: { "Addon/File.lua": why }, from
/// tools/dev_load_refused.txt, which `python -I tools/load_all.py --again` writes (a file whose
/// second run left the session broken, one that uses its addon's private table, one marked
/// `-- dev-load: never (why)`).
fn refused(worktree: &Path) -> HashMap<String, String> {
    fs::read_to_string(worktree.join("tools").join("dev_load_refused.txt"))
        .unwrap_or_default()
        .lines()
        .filter(|line| !line.starts_with('#'))
        .filter_map(|line| line.split_once(": "))
        .map(|(file, why)| (file.to_string(), format!("refused: {why}")))
        .collect()
}

/// The worktree's addon files as git sees them: tracked or not ignored (never what
/// the companion writes into a checkout: Modules.lua, Mail.lua, Sales.lua).
fn sources(worktree: &Path) -> io::Result<Vec<String>> {
    let mut command = Command::new("git");
    wow_companion_settings::platform::hide_window(&mut command);
    let out = command
        .arg("-C")
        .arg(worktree)
        .args(["ls-files", "--cached", "--others", "--exclude-standard", "--", "addon"])
        .output()?;
    if !out.status.success() {
        return Err(io::Error::other(format!("git ls-files in {}: {}", worktree.display(), String::from_utf8_lossy(&out.stderr).trim())));
    }
    let mut paths: Vec<String> = String::from_utf8_lossy(&out.stdout).lines().map(str::to_string).collect();
    paths.sort();
    paths.dedup();
    Ok(paths)
}

/// A file's bytes as Lua reads them (an installed copy may end its lines in CR LF).
fn read(path: &Path) -> Option<Vec<u8>> {
    let bytes = fs::read(path).ok()?;
    if !bytes.contains(&b'\r') {
        return Some(bytes);
    }
    let mut out = Vec::with_capacity(bytes.len());
    for (at, &byte) in bytes.iter().enumerate() {
        if !(byte == b'\r' && bytes.get(at + 1) == Some(&b'\n')) {
            out.push(byte);
        }
    }
    Some(out)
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

    #[test]
    fn what_changed_is_sent_in_load_order_and_the_rest_said() {
        let root = std::env::temp_dir().join(format!("wc-dev-load-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let (tree, game) = (root.join("tree"), root.join("AddOns"));
        let git = |args: &[&str]| assert!(Command::new("git").arg("-C").arg(&tree).args(args).output().unwrap().status.success());
        fs::create_dir_all(&tree).unwrap();
        git(&["init", "-q"]);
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
        write(&tree, "addon/Core/Style.lua", "S = 2\n");
        write(&tree, "addon/Bags/Counter.lua", "C = 2\n");
        write(&tree, "addon/Bags/New.lua", "N = 1\n");
        write(&tree, "addon/Bags/Bags.toc", &format!("{bags_toc}Later.lua\n"));
        write(&tree, "addon/Core/Art.tga", "b");
        write(&tree, "addon/Core/Loose.lua", "L = 2\n");
        write(&tree, "addon/Fresh/Fresh.toc", "F.lua\n");
        write(&tree, "addon/Fresh/F.lua", "F = 1\n");
        // a file the check refused is said with its reason
        write(&tree, "tools/dev_load_refused.txt", "# written by the check\nBags/Counter.lua: its second run left the session broken: events 1 -> 2\n");
        // what the companion writes into a checkout is ignored
        write(&tree, ".gitignore", "addon/Core/Modules.lua\n");
        write(&tree, "addon/Core/Modules.lua", "M = 1\n");

        let sent = plan(&tree, &game, false).unwrap();
        let files: Vec<(&str, &str)> = sent.files.iter().map(|(p, t)| (p.as_str(), t.as_str())).collect();
        assert_eq!(files, [("Core/Style.lua", "S = 2\n"), ("Bags/New.lua", "N = 1\n")]);
        let said: Vec<&str> = sent.not_sent.iter().map(|(p, _)| p.as_str()).collect();
        assert_eq!(said, ["addon/Bags/Bags.toc", "addon/Bags/Counter.lua", "addon/Core/Art.tga", "addon/Core/Loose.lua", "addon/Fresh/F.lua", "addon/Fresh/Fresh.toc"]);
        assert!(sent.not_sent[1].1.starts_with("refused: its second run left the session broken"));

        // put back: the installed copies of the same files; a new one has none
        let back = plan(&tree, &game, true).unwrap();
        let files: Vec<(&str, &str)> = back.files.iter().map(|(p, t)| (p.as_str(), t.as_str())).collect();
        assert_eq!(files, [("Core/Style.lua", "S = 1\n")]);
        assert!(back.not_sent.iter().any(|(p, why)| p == "addon/Bags/New.lua" && why.starts_with("new")));
        let _ = fs::remove_dir_all(&root);
    }
}
