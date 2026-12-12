//! Install: the addons, the slots and the bells laid down in the game's folder.
//! The addons are `companion_addons` (with the agent off, none that requires it);
//! what install wrote is its ledger, which the setup window's uninstall removes;
//! the build it laid down is stamped in Link's Build.lua (`build_id`).


use std::{fs, io, path::{Path, PathBuf}};
use crate::{bells::{self, bell_name, SETS, SLOTS}, channel::{slot_name, slot_toc, SLOT_XML}, context::{ADDON, AGENT, LINK}, inbox, modules};

pub(crate) fn install(addons: &Path) -> io::Result<()> {
    #[cfg(windows)]
    use std::os::windows::fs::OpenOptionsExt;
    let suite = wow_companion_settings::home().join("addon");
    // Modules.lua is built from modules/, never edited by hand
    modules::regenerate(None)?;
    let ownership = wow_companion_settings::changes::Install::open(addons)?;
    let mut written = Vec::new();
    let agents = wow_companion_settings::Settings::load().get("agent") != Some(wow_companion_settings::AGENT_OFF);
    let names = companion_addons(&suite, agents)?;
    for name in &names {
        let (source, installed) = (suite.join(name), ownership.claim(name)?);
        // Pin the manifest through cleanup so a pack publisher cannot retire its chunks underneath us.
        #[cfg(windows)]
        let _manifest = fs::File::options().read(true).share_mode(1).open(source.join(format!("{name}.toc")))?;
        copy_dir(&source, &installed, generated(&name))?;
        remove_stale(&source, &installed, generated(&name))?;
        written.push(installed);
        println!("installed {name}");
    }
    let build = build_id(&suite, &names)?;
    stamp(addons, &build)?;
    println!("build {build} (`wow-companion loaded` says whether the game runs it)");
    let signals = addons.join(LINK).join("Signals");
    fs::create_dir_all(&signals)?;
    // Install runs while the game plays (the agent installs its own changes), so it
    // only creates what is missing: emptying a bell or rewriting the inbox here
    // would wipe a message the addon has not read yet. They belong to the sender
    // alone.
    // every bell exists before the game can ask for it: one it asked for while
    // missing is never heard (bells.rs, rule 3)
    for bell in (0..SETS).flat_map(|set| (1..=SLOTS).map(move |n| bell_name(set, n))) {
        let path = signals.join(bell);
        if !path.try_exists()? {
            bells::empty(&path)?;
        }
    }
    // a slot is its .toc and its Slot.xml, which loads the inbox; nothing else
    let slot_files = |slot: u32| [format!("{}.toc", slot_name(slot)), "Slot.xml".to_string()];
    for slot in 1..=SLOTS {
        let dir = ownership.claim(&slot_name(slot))?;
        written.push(dir.clone());
        fs::write(dir.join(format!("{}.toc", slot_name(slot))), slot_toc(slot))?;
        fs::write(dir.join("Slot.xml"), SLOT_XML)?;
        for entry in fs::read_dir(&dir)?.flatten() {
            if entry.file_name() != wow_companion_settings::changes::OWNER && !slot_files(slot).iter().any(|kept| entry.file_name() == kept.as_str()) {
                if let Err(err) = fs::remove_file(entry.path()) {
                    println!("could not remove {} (the game may hold it): {err}", entry.path().display());
                }
            }
        }
    }
    // the inbox (src/inbox.rs), which the client must find at launch and never
    // empty: from the ledger and the session's writes on disk, never the repo's
    let inbox = inbox::path(addons);
    if !inbox.try_exists()? {
        let book = crate::ledger::on_disk()?;
        inbox::rewrite(addons, || book.mail())?;
    }
    ownership.retire(&written)?;
    println!("installed the companion's addons and {SLOTS} slots into {}", addons.display());
    let game = wow_companion_settings::platform::Process::find("Wow.exe").map(|wow| wow.started_at());
    println!("{}", restart_or_reload(&unseen(&written, game)));
    Ok(())
}

/// The folders of `written` the running game has not seen: made (or made again) after it
/// started, which it cannot load until it is restarted. Every one when the game is not
/// running (its next start sees them all, and no reload is asked). Whether a folder is new
/// to the game is its creation time against the game's start, never whether this install
/// made it: an earlier install, or another copy's, may have made it while the game ran
/// (16 walking-map folders laid down while the game ran, and install said a reload would
/// do, 2026-12-05).
fn unseen(written: &[PathBuf], game_started: Option<std::time::SystemTime>) -> Option<Vec<String>> {
    let started = game_started?;
    Some(
        written
            .iter()
            .filter(|dir| fs::metadata(dir).and_then(|meta| meta.created()).map_or(true, |made| made > started))
            .map(|dir| dir.file_name().map(|name| name.to_string_lossy().into_owned()).unwrap_or_default())
            .collect(),
    )
}

/// What the player does next: nothing while the game is closed, a reload when it has seen
/// every folder, else a restart.
fn restart_or_reload(unseen: &Option<Vec<String>>) -> String {
    match unseen {
        None => "the game is not running: its next start loads everything".to_string(),
        Some(names) if names.is_empty() => "every folder is one the running game has seen: a /reload loads the changes".to_string(),
        Some(names) => format!(
            "{} folder(s) the running game has not seen ({}{}): fully restart the game, a reload cannot load them",
            names.len(),
            names.iter().take(3).cloned().collect::<Vec<_>>().join(", "),
            if names.len() > 3 { ", ..." } else { "" }
        ),
    }
}

/// The addons install lays down, sorted: the companion's, the addons whose .toc says
/// `## Group: WowCompanion`, and every addon they require (`## Dependencies`,
/// `## RequiredDeps`), transitively; optional ones pull nothing in. With the
/// agents off (`agents` false), the group's addons that need the agent are left
/// out, and so is what only they required. `suite` is the repo's addon folder.
/// The release ships the same set (packaging/addons.ps1, held to this by a test).
pub(crate) fn companion_addons(suite: &Path, agents: bool) -> io::Result<Vec<String>> {
    let mut wanted: Vec<String> = Vec::new();
    for entry in fs::read_dir(suite)? {
        let name = entry?.file_name().to_string_lossy().into_owned();
        let group = addon_toc_values(suite, &name, "Group").iter().any(|group| group == ADDON);
        if group && (agents || !needs_agent(suite, &name)) {
            wanted.push(name);
        }
    }
    let mut at = 0;
    while at < wanted.len() {
        for dep in requires(suite, &wanted[at]) {
            if !suite.join(&dep).is_dir() {
                return Err(io::Error::other(format!("{} requires {dep}, which is not in {}", wanted[at], suite.display())));
            }
            if !wanted.contains(&dep) {
                wanted.push(dep);
            }
        }
        at += 1;
    }
    wanted.sort();
    Ok(wanted)
}

/// The comma-separated values of a `## <field>:` line in the addon's .toc.
fn addon_toc_values(suite: &Path, name: &str, field: &str) -> Vec<String> {
    toc_values(&fs::read_to_string(suite.join(name).join(format!("{name}.toc"))).unwrap_or_default(), field)
}

/// The comma-separated values of a `## <field>:` line in a .toc's text.
pub(crate) fn toc_values(toc: &str, field: &str) -> Vec<String> {
    let prefix = format!("## {field}:");
    toc.lines()
        .filter_map(|line| line.strip_prefix(prefix.as_str()))
        .flat_map(|values| values.split(','))
        .map(str::trim)
        .filter(|value| !value.is_empty())
        .map(str::to_string)
        .collect()
}

/// The addons `name` cannot load without.
fn requires(suite: &Path, name: &str) -> Vec<String> {
    let mut deps = addon_toc_values(suite, name, "Dependencies");
    deps.extend(addon_toc_values(suite, name, "RequiredDeps"));
    deps
}

/// Whether the addon `name` (a folder in `suite`) is the agent's or requires it.
fn needs_agent(suite: &Path, name: &str) -> bool {
    name == AGENT || requires(suite, name).iter().any(|dep| dep != name && needs_agent(suite, dep))
}

/// Locally generated roots: install a shipped template only if the root is
/// missing. Once created, its producer owns its contents, including on update.
fn generated(addon: &str) -> &'static [&'static str] {
    match addon {
        LINK => &["Signals", BUILD_FILE],
        crate::inbox::MAILBOX => &["Mail.lua"],
        // Blizzard's sales for the item tooltip, written by tools/auctions.py
        "WowCompanion_Market" => &["Sales.lua"],
        // pictures an agent cropped for the chat, written by tools/chatshot.py
        crate::context::AGENT => &["Shots"],
        _ => &[],
    }
}

/// The build stamp in the installed Link: `WowCompanion_Build = "<id>"`, which the
/// game holds from the load that read it until the next.
const BUILD_FILE: &str = "Build.lua";

/// What an install lays down, named: the source's commit (`git rev-parse`, or
/// "nogit"), then a 64-bit FNV-1a hash of every file of the addons installed
/// (`names`, from `suite`), each as its path under the suite with `/`, a zero
/// byte, its length as 8 bytes, its bytes, in path order. The hash decides: a
/// change not committed changes it, the commit only names where it came from.
pub(crate) fn build_id(suite: &Path, names: &[String]) -> io::Result<String> {
    fn files(dir: &Path, rel: String, out: &mut Vec<(String, PathBuf)>) -> io::Result<()> {
        for entry in fs::read_dir(dir)? {
            let entry = entry?;
            let rel = format!("{rel}/{}", entry.file_name().to_string_lossy());
            if entry.file_type()?.is_dir() {
                files(&entry.path(), rel, out)?;
            } else {
                out.push((rel, entry.path()));
            }
        }
        Ok(())
    }
    let mut all = Vec::new();
    for name in names {
        files(&suite.join(name), name.clone(), &mut all)?;
    }
    all.sort();
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    let mut feed = |bytes: &[u8]| {
        for byte in bytes {
            hash = (hash ^ *byte as u64).wrapping_mul(0x0100_0000_01b3);
        }
    };
    for (rel, path) in &all {
        let bytes = fs::read(path)?;
        feed(rel.as_bytes());
        feed(&[0]);
        feed(&(bytes.len() as u64).to_le_bytes());
        feed(&bytes);
    }
    let commit = std::process::Command::new("git")
        .arg("-C")
        .arg(suite)
        .args(["rev-parse", "--short=10", "HEAD"])
        .output()
        .ok()
        .filter(|out| out.status.success())
        .map(|out| String::from_utf8_lossy(&out.stdout).trim().to_string())
        .unwrap_or_else(|| "nogit".into());
    Ok(format!("{commit}-{hash:016x}"))
}

/// Write the build stamp into the installed Link (only when it changes).
fn stamp(addons: &Path, build: &str) -> io::Result<()> {
    let file = addons.join(LINK).join(BUILD_FILE);
    let lua = format!("-- written by `wow-companion install`: the build these addons are (src/install.rs build_id)\nWowCompanion_Build = \"{build}\"\n");
    if fs::read_to_string(&file).is_ok_and(|existing| existing == lua) {
        return Ok(());
    }
    fs::write(file, lua)
}

/// The build the last install stamped into `addons`, if any.
pub(crate) fn installed_build(addons: &Path) -> Option<String> {
    let lua = fs::read_to_string(addons.join(LINK).join(BUILD_FILE)).ok()?;
    let start = lua.find("WowCompanion_Build = \"")? + "WowCompanion_Build = \"".len();
    let end = start + lua[start..].find('"')?;
    Some(lua[start..end].to_string())
}

/// `wow-companion loaded`: whether the running game has loaded the last install,
/// its UI session's `WowCompanion_Build` read through the strip.
pub(crate) fn loaded(addons: &Path) -> io::Result<()> {
    let installed = installed_build(addons)
        .ok_or_else(|| io::Error::other(format!("no build stamped in {}: run `wow-companion install` first", addons.display())))?;
    let running = crate::strip::ask(crate::strip::Ask::Lua("WowCompanion_Strip.Send(tostring(WowCompanion_Build or \"none\"))".into()), 10.0)?;
    let running = std::str::from_utf8(&running).map_err(io::Error::other)?.trim();
    if running == installed {
        println!("loaded {installed}");
    } else {
        println!("installed but not loaded yet (reload): installed {installed}, the game runs {running}");
    }
    Ok(())
}

/// Delete what an installed addon folder holds that its repo folder does not
/// (a file moved to another addon, or deleted), except the PC's generated
/// files. A file the game holds open is reported, not hidden.
fn remove_stale(source: &Path, installed: &Path, keep: &[&str]) -> io::Result<()> {
    fn walk(source: &Path, installed: &Path, top: bool, keep: &[&str]) -> io::Result<()> {
        for entry in fs::read_dir(installed)? {
            let entry = entry?;
            let name = entry.file_name();
            if top && (name == wow_companion_settings::changes::OWNER || keep.iter().any(|kept| name == *kept)) {
                continue;
            }
            let (from, at) = (source.join(&name), entry.path());
            if entry.file_type()?.is_dir() {
                if from.is_dir() {
                    walk(&from, &at, false, keep)?;
                } else if let Err(err) = fs::remove_dir_all(&at) {
                    println!("could not remove {} (the game may hold it): {err}", at.display());
                } else {
                    println!("removed {}", at.display());
                }
            } else if !from.exists() {
                match fs::remove_file(&at) {
                    Ok(()) => println!("removed {}", at.display()),
                    Err(err) => println!("could not remove {} (the game may hold it): {err}", at.display()),
                }
            }
        }
        Ok(())
    }
    walk(source, installed, true, keep)
}

fn copy_dir(from: &Path, to: &Path, generated_roots: &[&str]) -> io::Result<()> {
    fs::create_dir_all(to)?;
    // Immutable pack chunks must all be in place before their manifest becomes visible.
    let mut entries = fs::read_dir(from)?.collect::<io::Result<Vec<_>>>()?;
    entries.sort_by_cached_key(|entry| entry.path().extension().is_some_and(|s| s == "toc"));
    for entry in entries {
        let target: PathBuf = to.join(entry.file_name());
        if generated_roots.iter().any(|name| target.file_name() == Some(std::ffi::OsStr::new(name))) && target.try_exists()? {
            continue;
        }
        if entry.file_type()?.is_dir() {
            copy_dir(&entry.path(), &target, &[])?;
        } else {
            // write only when the bytes differ: the addon's mtime is how we tell a
            // stale UI session from a current one, so a pointless copy would lie
            let source = fs::read(entry.path())?;
            if fs::read(&target).is_ok_and(|existing| existing == source) {
                continue;
            }
            wow_companion_settings::replace_file(&target, &source)?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use wow_companion_settings::changes::Changes;

    #[test]
    fn a_failed_chunk_copy_keeps_the_installed_manifest() {
        let root = std::env::temp_dir().join(format!("wc-pack-{}", std::process::id()));
        let (src, dst) = (root.join("source"), root.join("installed"));
        fs::create_dir_all(&src).unwrap();
        fs::create_dir_all(dst.join("Data_new.lua")).unwrap();
        fs::write(dst.join("Pack.toc"), "Data_old.lua").unwrap();
        fs::write(dst.join("Data_old.lua"), "old").unwrap();
        fs::write(src.join("Pack.toc"), "Data_new.lua").unwrap();
        fs::write(src.join("Data_new.lua"), "new").unwrap();
        assert!(copy_dir(&src, &dst, &[]).is_err());
        assert_eq!(fs::read(dst.join("Pack.toc")).unwrap(), b"Data_old.lua");
        assert_eq!(fs::read(dst.join("Data_old.lua")).unwrap(), b"old");
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn a_generated_file_survives_install() {
        let root = std::env::temp_dir().join(format!("wc-generated-test-{}-{}", std::process::id(),
            std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos()));
        fs::create_dir(&root).unwrap();
        let src = root.join("source");
        let dst = root.join("installed");
        fs::create_dir(&src).unwrap();
        let key = "Sales.lua";
        let keep = generated("WowCompanion_Market");
        fs::write(src.join(key), "-- empty").unwrap();
        copy_dir(&src, &dst, keep).unwrap();
        assert_eq!(fs::read(dst.join(key)).unwrap(), b"-- empty");
        fs::write(dst.join(key), "private").unwrap();
        copy_dir(&src, &dst, keep).unwrap();
        assert_eq!(fs::read(dst.join(key)).unwrap(), b"private");
        assert_eq!(fs::read(src.join(key)).unwrap(), b"-- empty");
        fs::remove_file(src.join(key)).unwrap();
        remove_stale(&src, &dst, keep).unwrap();
        assert!(dst.join(key).is_file());
        fs::remove_dir_all(root).unwrap();
    }

    /// A folder made after the game started is one it cannot load until restarted, whoever
    /// made it and whether or not this install did; one made before is a reload's.
    #[test]
    fn a_folder_made_after_the_game_started_asks_for_a_restart() {
        let root = std::env::temp_dir().join(format!("wc-unseen-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let (old, new) = (root.join("Seen"), root.join("WowCompanion_Walk1_1"));
        fs::create_dir_all(&old).unwrap();
        std::thread::sleep(std::time::Duration::from_millis(50));
        let started = std::time::SystemTime::now();
        std::thread::sleep(std::time::Duration::from_millis(50));
        fs::create_dir_all(&new).unwrap();
        let written = vec![old.clone(), new.clone()];
        let got = unseen(&written, Some(started));
        assert_eq!(got, Some(vec!["WowCompanion_Walk1_1".to_string()]));
        assert!(restart_or_reload(&got).contains("fully restart the game"));
        assert!(restart_or_reload(&unseen(&written[..1], Some(started))).contains("a /reload loads the changes"));
        assert_eq!(unseen(&written, None), None);
        assert!(!restart_or_reload(&None).contains("reload"));
        fs::remove_dir_all(&root).unwrap();
    }

    /// The release scripts run only when a release is made, so a mistake in them
    /// waits there unseen: parse every packaging/*.ps1 script.
    #[cfg(windows)]
    #[test]
    fn the_release_script_parses() {
        #[cfg(windows)]
        fn powershell() -> std::process::Command {
            use std::os::windows::process::CommandExt;
            let mut cmd = std::process::Command::new("powershell");
            cmd.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
            cmd
        }
        let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("packaging");
        for name in ["addons.ps1", "shipped.ps1", "index.ps1", "package.ps1"] {
            let script = dir.join(name);
            let check = format!(
                "$e = $null; [void][System.Management.Automation.Language.Parser]::ParseFile('{}', [ref]$null, [ref]$e); \
                 if ($e) {{ $e | ForEach-Object {{ $_.Message }}; exit 1 }}",
                script.display()
            );
            let out = powershell().args(["-NoProfile", "-Command", &check]).output().unwrap();
            assert!(out.status.success(), "{name}: {}", String::from_utf8_lossy(&out.stdout));
        }
    }

    /// The build id changes with any byte or name of the installed files and with
    /// nothing else, and the stamp reads back as written.
    #[test]
    fn the_build_id_is_the_installed_files_and_the_stamp_reads_back() {
        let root = std::env::temp_dir().join(format!("wc-build-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let (suite, addons) = (root.join("addon"), root.join("AddOns"));
        fs::create_dir_all(suite.join("A").join("sub")).unwrap();
        fs::create_dir_all(addons.join(LINK)).unwrap();
        fs::write(suite.join("A").join("a.lua"), "x = 1").unwrap();
        fs::write(suite.join("A").join("sub").join("b.lua"), "y = 2").unwrap();
        let names = vec!["A".to_string()];
        let hash = |id: String| id.rsplit_once('-').unwrap().1.to_string();
        let first = hash(build_id(&suite, &names).unwrap());
        assert_eq!(first.len(), 16);
        assert_eq!(hash(build_id(&suite, &names).unwrap()), first, "the same files, the same id");
        fs::write(suite.join("A").join("a.lua"), "x = 2").unwrap();
        let changed = hash(build_id(&suite, &names).unwrap());
        assert_ne!(changed, first, "a byte changed");
        fs::rename(suite.join("A").join("sub").join("b.lua"), suite.join("A").join("sub").join("c.lua")).unwrap();
        assert_ne!(hash(build_id(&suite, &names).unwrap()), changed, "a file renamed");
        stamp(&addons, "abc-0123456789abcdef").unwrap();
        assert_eq!(installed_build(&addons).as_deref(), Some("abc-0123456789abcdef"));
        // kept when the installed Link is brought in line with the repo's
        assert!(generated(LINK).contains(&BUILD_FILE));
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn install_lays_down_the_companion_and_what_it_requires() {
        let suite = Path::new(env!("CARGO_MANIFEST_DIR")).join("addon");
        let all = companion_addons(&suite, true).unwrap();
        for name in ["WowCompanion", "WowCompanion_Link", "WowCompanion_Agent", "WowCompanion_Mailbox", "WowCompanion_Loot"] {
            assert!(all.iter().any(|addon| addon == name), "{name} is the companion's");
        }
        // required by the group: Loot needs Harvest
        assert!(all.iter().any(|addon| addon == "Harvest"), "Harvest is required");
        // the Simple Controller suite never ships with the companion: what of ours
        // uses it takes it as an optional integration
        let suite_addons: Vec<&String> = all.iter().filter(|addon| addon.starts_with("SimpleController")).collect();
        assert!(suite_addons.is_empty(), "the companion requires {suite_addons:?}");
        // standalone, installed by hand: nothing of the companion's requires them
        for name in ["WowCompanion_Buffs", "WowCompanion_Fonts"] {
            assert!(!all.iter().any(|addon| addon == name), "{name} is not the companion's");
        }
        let dictation = companion_addons(&suite, false).unwrap();
        let left_out: Vec<&String> = all.iter().filter(|name| !dictation.contains(name)).collect();
        // the walking maps need Travel alone, so dictation keeps them with the arrow
        assert!(dictation.iter().any(|name| name == "WowCompanion_Walk1"), "the walking maps are the companion's");
        assert_eq!(left_out, ["Harvest_Checklist", "WowCompanion_Agent", "WowCompanion_Errands"]);
    }

    /// The release ships the addons install lays down: its copy of the rule
    /// (packaging/addons.ps1) gives the same set.
    #[cfg(windows)]
    #[test]
    fn the_release_ships_what_install_lays_down() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR"));
        let script = format!(
            ". '{}'; Get-CompanionAddons '{}'",
            root.join("packaging").join("addons.ps1").display(),
            root.join("addon").display()
        );
        use std::os::windows::process::CommandExt;
        let out = std::process::Command::new("powershell").creation_flags(0x0800_0000).args(["-NoProfile", "-Command", &script]).output().unwrap();
        assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
        let mut shipped: Vec<String> = String::from_utf8_lossy(&out.stdout).lines().map(str::trim).filter(|line| !line.is_empty()).map(str::to_string).collect();
        shipped.sort();
        assert_eq!(shipped, companion_addons(&root.join("addon"), true).unwrap());
    }

    /// docs/shipping.md is what packaging/index.ps1 writes from the shipping rule now.
    #[cfg(windows)]
    #[test]
    fn the_shipping_index_is_current() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR"));
        let fresh = std::env::temp_dir().join(format!("wc-shipping-{}.md", std::process::id()));
        use std::os::windows::process::CommandExt;
        let out = std::process::Command::new("powershell")
            .creation_flags(0x0800_0000)
            .args(["-NoProfile", "-File"])
            .arg(root.join("packaging").join("index.ps1"))
            .arg("-Out")
            .arg(&fresh)
            .output()
            .unwrap();
        assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
        let read = |path: &Path| fs::read_to_string(path).unwrap().replace("\r\n", "\n");
        let (want, have) = (read(&fresh), read(&root.join("docs").join("shipping.md")));
        fs::remove_file(&fresh).unwrap();
        assert!(
            want == have,
            "docs/shipping.md is out of date: run powershell -NoProfile -File packaging/index.ps1"
        );
    }

    /// Every tool the agents' rules name (`<name>.py` in agent/ and integrations/), every
    /// tool the companion or setup window runs (`src/` and `crates/`), and every tool any
    /// of those imports (including `tools/data/*.py` and multi-module imports), ships.
    #[cfg(windows)]
    #[test]
    fn the_release_ships_every_tool_the_agents_run() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR"));
        let script = format!(
            ". '{}'; Get-ShippedFiles '{}' | ForEach-Object {{ $_.To }}",
            root.join("packaging").join("shipped.ps1").display(),
            root.display()
        );
        use std::os::windows::process::CommandExt;
        let out = std::process::Command::new("powershell").creation_flags(0x0800_0000).args(["-NoProfile", "-Command", &script]).output().unwrap();
        assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
        let shipped: Vec<String> = String::from_utf8_lossy(&out.stdout).lines().map(|line| line.trim().to_string()).collect();
        let tools = root.join("tools");
        let is_tool = |name: &str| !name.is_empty() && !name.starts_with('/') && tools.join(format!("{name}.py")).is_file();
        let word = |c: char| c.is_ascii_alphanumeric() || c == '_';
        let path_char = |c: char| word(c) || c == '/';
        let mut wanted: Vec<String> = Vec::new();
        let add = |wanted: &mut Vec<String>, name: &str| {
            if is_tool(name) && !wanted.iter().any(|seen| seen == name) {
                wanted.push(name.to_string());
            }
        };
        for dir in ["agent", "integrations"] {
            for entry in fs::read_dir(root.join(dir)).unwrap().flatten() {
                let text = fs::read_to_string(entry.path()).unwrap();
                for (at, _) in text.match_indices(".py") {
                    if text[at + 3..].starts_with(word) {
                        continue;
                    }
                    let start = text[..at].rfind(|c: char| !path_char(c)).map_or(0, |i| i + 1);
                    let candidate = text[start..at].strip_prefix("tools/").unwrap_or(&text[start..at]);
                    add(&mut wanted, candidate);
                }
            }
        }
        // scan Rust runtime code (src/ and crates/, skipping // comments and #[cfg(test)] blocks)
        // for quoted tool filenames passed to tool("..."), tools/..., or .join("...py")
        let mut rs_dirs = vec![root.join("src")];
        for entry in fs::read_dir(root.join("crates")).unwrap().flatten() {
            let src = entry.path().join("src");
            if src.is_dir() {
                rs_dirs.push(src);
            }
        }
        while let Some(dir) = rs_dirs.pop() {
            for entry in fs::read_dir(&dir).unwrap().flatten() {
                let path = entry.path();
                if path.is_dir() {
                    rs_dirs.push(path);
                } else if path.extension().is_some_and(|e| e == "rs") {
                    let text = fs::read_to_string(&path).unwrap();
                    let body = text.split("#[cfg(test)]").next().unwrap_or(&text);
                    for line in body.lines() {
                        let code = line.split("//").next().unwrap_or(line);
                        for (at, _) in code.match_indices(".py\"") {
                            let before = &code[..at];
                            if let Some(q) = before.rfind('"') {
                                let raw = &before[q + 1..];
                                let candidate = raw.strip_prefix("tools/").unwrap_or(raw);
                                add(&mut wanted, candidate);
                            }
                        }
                    }
                }
            }
        }
        // tools the companion binary itself runs via tool("<name>.py", ...)
        for rel in files(&root.join("src")) {
            if !rel.ends_with(".rs") {
                continue;
            }
            let text = fs::read_to_string(root.join("src").join(&rel)).unwrap();
            for (at, _) in text.match_indices("tool(\"") {
                let rest = &text[at + 6..];
                if let Some(end) = rest.find(".py\"") {
                    let name = &rest[..end];
                    if name.chars().all(word) && is_tool(name) && !wanted.iter().any(|seen| seen == name) {
                        wanted.push(name.to_string());
                    }
                }
            }
        }
        let mut at = 0;
        while at < wanted.len() {
            let current = wanted[at].clone();
            let current_dir = current.rsplit_once('/').map(|(d, _)| d);
            let source = fs::read_to_string(tools.join(format!("{current}.py"))).unwrap();
            for line in source.lines().map(str::trim_start) {
                let line = line.split('#').next().unwrap_or(line).trim();
                if let Some(rest) = line.strip_prefix("import ") {
                    for part in rest.split(',') {
                        let item = part.trim().split_whitespace().next().unwrap_or_default().replace('.', "/");
                        if is_tool(&item) {
                            add(&mut wanted, &item);
                        } else if let Some(dir) = current_dir {
                            add(&mut wanted, &format!("{dir}/{item}"));
                        }
                    }
                } else if let Some(rest) = line.strip_prefix("from ") {
                    if let Some((pkg, imported)) = rest.split_once(" import ") {
                        let pkg_path = pkg.trim().replace('.', "/");
                        if is_tool(&pkg_path) {
                            add(&mut wanted, &pkg_path);
                        } else if let Some(dir) = current_dir {
                            add(&mut wanted, &format!("{dir}/{pkg_path}"));
                        }
                        for part in imported.split(',') {
                            let sym = part.trim().split_whitespace().next().unwrap_or_default();
                            if !sym.is_empty() && sym.chars().all(word) {
                                add(&mut wanted, &format!("{pkg_path}/{sym}"));
                            }
                        }
                    }
                }
            }
            at += 1;
        }
        let missing: Vec<&String> = wanted.iter().filter(|name| !shipped.contains(&format!("tools/{name}.py"))).collect();
        assert!(missing.is_empty(), "the agents or companion run these tools, which do not ship: {missing:?}");
    }

    /// Every file under `dir`, relative to it, sorted.
    fn files(dir: &Path) -> Vec<String> {
        let mut found = Vec::new();
        let mut walk = vec![dir.to_path_buf()];
        while let Some(at) = walk.pop() {
            for entry in fs::read_dir(&at).into_iter().flatten().flatten() {
                let path = entry.path();
                if path.is_dir() {
                    walk.push(path);
                } else {
                    found.push(path.strip_prefix(dir).unwrap().to_string_lossy().into_owned());
                }
            }
        }
        found.sort();
        found
    }

    /// Run alone (`--ignored`: it points LOCALAPPDATA at a throwaway folder for
    /// the whole process). A real install into a throwaway game folder, then the
    /// setup window's uninstall: the game folder is as it was, someone else's
    /// addon and save untouched, and the companion's data folder gone.
    #[test]
    #[ignore]
    fn uninstall_takes_back_exactly_what_install_put_down() {
        let root = std::env::temp_dir().join(format!("wc-uninstall-{}", std::process::id()));
        let game = root.join("game");
        let addons = game.join("Interface").join("AddOns");
        let saved = game.join("WTF").join("Account").join("TEST").join("SavedVariables");
        fs::create_dir_all(addons.join("SomeoneElses")).unwrap();
        fs::write(addons.join("SomeoneElses").join("SomeoneElses.toc"), "## Title: theirs\n").unwrap();
        fs::create_dir_all(&saved).unwrap();
        fs::write(saved.join("SomeoneElses.lua"), "SomeoneElsesDB = {}\n").unwrap();
        let before = files(&game);
        // SAFETY: this test runs alone (ignored by default), so no other thread
        // reads the environment while it changes
        unsafe { std::env::set_var("LOCALAPPDATA", root.join("appdata")) };
        install(&addons).unwrap();
        // what the game writes for our addons once it has run
        fs::write(saved.join("WowCompanion_Link.lua"), "WowCompanionLinkDB = {}\n").unwrap();
        assert!(files(&game).len() > before.len() + 1500, "install put down the addons, slots and bells");
        let mut changes = Changes::find(Some(&addons));
        // the real "Start with Windows" entry is not this test's to remove
        changes.startup = None;
        assert_eq!(changes.remove(true), Vec::<String>::new());
        assert_eq!(files(&game), before);
        assert!(!root.join("appdata").join("wow-companion").exists());
        fs::remove_dir_all(&root).unwrap();
    }
}
