//! Install the addons, slots and bells. Build.lua publishes the completed install
//! to the game, the stream and orch.

#[path = "../.orch/shared/receipts.rs"]
mod receipts;

use receipts::{Content::{Fixed, Live}, Entry, Receipts};
use crate::context::stamp::{INVENTORY, PREFIX, build_id};
use ring::digest;
use std::{collections::{BTreeMap, BTreeSet}, fs, io, path::{Path, PathBuf}};
use crate::{bells::{self, bell_name, SETS, SLOTS}, channel::{slot_name, slot_toc, SLOT_XML}, context::{ADDON, AGENT, LINK, BUILD_FILE, installed_build}, inbox, modules};

fn rebuild_modules_from(modules_dir: &Path, addons: Option<&Path>) -> io::Result<()> {
    let settings = wow_companion_settings::Settings::read()?;
    if settings.get("agent") == Some(wow_companion_settings::AGENT_OFF) {
        return Ok(());
    }
    let installed = addons
        .map(PathBuf::from)
        .or_else(|| settings.get("addons").map(PathBuf::from))
        .filter(|path| path.join(AGENT).is_dir());
    modules::regenerate_from(modules_dir, installed.as_deref(), crate::ledger::on_disk()?.module_rev())
}

/// Rebuild `Modules.lua` in the repo and, if installed, in `addons` (defaulting to the
/// `addons` folder configured in `settings.toml`). Skips when `agent = "off"`.
pub(crate) fn rebuild_modules(addons: Option<&Path>) -> io::Result<()> {
    rebuild_modules_from(&modules::dir()?, addons)
}

/// Migrate legacy `<program>/player` into `<data_home>/player` once when safe, rebuilding
/// `Modules.lua` before removing the legacy folder so a rebuild failure rolls back and
/// retries on the next run. Returns `true` when a migration (and rebuild) ran.
pub(crate) fn ensure_player_data(addons: Option<&Path>) -> io::Result<bool> {
    if let Some((dir, migrated)) = crate::data::migrate_legacy(|dest| rebuild_modules_from(&dest.join("modules"), addons))? {
        println!("migrated {migrated} legacy player file(s) into {}", dir.display());
        return Ok(true);
    }
    Ok(false)
}

pub(crate) fn install(addons: &Path) -> io::Result<()> {
    let suite = wow_companion_settings::home().join("addon");
    let settings = wow_companion_settings::Settings::read()?;
    let agents = settings.get("agent") != Some(wow_companion_settings::AGENT_OFF);
    let Addons { all, dictation } = companion_addons(&suite)?;
    let (commit, tracked) = source(&suite)?;
    let mut files = snapshot(&suite, &all, tracked.as_ref())?;
    let mut plan = if agents { all } else { dictation };
    let addons_count = plan.len();
    plan.extend((1..=SLOTS).map(slot_name));
    let (names, slots) = plan.split_at(addons_count);
    let ownership = wow_companion_settings::changes::Install::open(addons, &plan)?;
    // Migration can already write the installed Modules.lua.
    let stamp_path = addons.join(LINK).join(BUILD_FILE);
    if let Err(err) = fs::remove_file(stamp_path) && err.kind() != io::ErrorKind::NotFound {
        return Err(err);
    }
    let migrated = ensure_player_data(Some(addons))?;
    if agents {
        if !migrated {
            modules::regenerate(None, crate::ledger::on_disk()?.module_rev())?;
        }
        let hash = fingerprint(&fs::read(suite.join(AGENT).join("Modules.lua"))?);
        files.get_mut(AGENT).unwrap().insert("Modules.lua".into(), hash);
    }
    let cache = wow_companion_settings::made_dir()?.join(receipts::CACHE);
    let mut receipts = Receipts::load(&cache);
    let mut written = Vec::with_capacity(plan.len());
    let owner = fingerprint(&[]);
    let mut required: Vec<Entry> = plan.iter()
        .map(|name| (Path::new(name).join(wow_companion_settings::changes::OWNER), Fixed(owner)))
        .collect();
    for name in names {
        let installed = ownership.claim(name)?;
        copy_dir(&suite, &files, name, &installed, &mut receipts)?;
        remove_stale(&files, name, &installed)?;
        required.extend(addon_files(name, &files));
        written.push(installed);
    }
    required.push((crate::auctions::install(addons)?, Live(None)));
    let signals = Path::new(LINK).join("Signals");
    fs::create_dir_all(addons.join(&signals))?;
    // Seed every bell before the game asks for it, preserving unread messages.
    for bell in (0..SETS).flat_map(|set| (1..=SLOTS).map(move |n| bell_name(set, n))) {
        let relative = signals.join(bell);
        let path = addons.join(&relative);
        if !path.try_exists()? { bells::empty(&path)?; }
        if !path.is_file() { return Err(io::Error::other(format!("invalid signal {}", path.display()))) }
        required.push((relative, Live(None)));
    }
    for (slot, name) in (1..=SLOTS).zip(slots) {
        let dir = ownership.claim(name)?;
        let manifest = format!("{name}.toc");
        let slot_files = [("Slot.xml", SLOT_XML), (manifest.as_str(), &slot_toc(slot))];
        for (file, content) in slot_files {
            write_changed(&dir.join(file), content.as_bytes())?;
            required.push((Path::new(name).join(file), Fixed(fingerprint(content.as_bytes()))));
        }
        for entry in fs::read_dir(&dir)? {
            let entry = entry?;
            let file = entry.file_name();
            if file != wow_companion_settings::changes::OWNER && !slot_files.iter().any(|&(keep, _)| file == keep) {
                fs::remove_file(entry.path())?;
            }
        }
        written.push(dir);
    }
    let mail = inbox::path(Path::new(""));
    seed(&addons.join(&mail), inbox::EMPTY)?;
    required.push((mail, Live(None)));
    ownership.retire(&written)?;
    write_changed(&cache, receipts.as_ref())?;
    let inventory = serde_json::to_vec(&required)?;
    write_changed(&addons.join(LINK).join(INVENTORY), &inventory)?;
    let build = build_id(&commit, &inventory);
    // The install lock protects this build until publication.
    let pending = || crate::context::stream_addons(addons).map(|()| build.clone());
    if agents && let Err(err) = crate::stream::maintain(addons, pending) {
        eprintln!("stream maintenance: {err}");
    }
    stamp(addons, &build)?;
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

struct Addons {
    all: Vec<String>,
    dictation: Vec<String>,
}

/// One dependency graph determines both the release inventory and the installed subset.
fn companion_addons(suite: &Path) -> io::Result<Addons> {
    let mut requires = BTreeMap::new();
    let mut roots = Vec::new();
    for entry in fs::read_dir(suite)? {
        let entry = entry?;
        if !entry.file_type()?.is_dir() { continue }
        let name = entry.file_name().into_string().map_err(|_| io::Error::other("invalid addon name"))?;
        let path = entry.path().join(format!("{name}.toc"));
        let toc = fs::read_to_string(&path).map_err(|e| io::Error::other(format!("{}: {e}", path.display())))?;
        if !toc.lines().any(|l| l.starts_with("## Interface:")) { return Err(io::Error::other(format!("invalid {}", path.display()))) }
        if toc_values(&toc, "Group").iter().any(|g| g == ADDON) {
            roots.push(name.clone());
        }
        let mut deps = toc_values(&toc, "Dependencies");
        deps.extend(toc_values(&toc, "RequiredDeps"));
        requires.insert(name, deps);
    }
    let mut all = BTreeSet::new();
    let mut dictation = BTreeSet::new();
    for root in &roots {
        let mut closure = vec![root.as_str()];
        let mut at = 0;
        while at < closure.len() {
            for dep in &requires[closure[at]] {
                if !requires.contains_key(dep) { return Err(io::Error::other(format!("{} requires missing {dep}", closure[at]))) }
                if !closure.contains(&dep.as_str()) { closure.push(dep); }
            }
            at += 1;
        }
        if !closure.contains(&AGENT) {
            dictation.extend(closure.iter().copied());
        }
        all.extend(closure);
    }
    for required in [ADDON, LINK, inbox::MAILBOX, "Harvest_Checklist", "WowCompanion_Market"] {
        if !dictation.contains(required) { return Err(io::Error::other(format!("missing {required}"))) }
    }
    if !all.contains(AGENT) { return Err(io::Error::other(format!("missing {AGENT}"))) }
    Ok(Addons { all: all.into_iter().map(str::to_owned).collect(), dictation: dictation.into_iter().map(str::to_owned).collect() })
}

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

fn generated(addon: &str) -> &'static [&'static str] {
    match addon {
        LINK => &["Signals", "Stream", BUILD_FILE, INVENTORY],
        crate::inbox::MAILBOX => &["Mail.lua"],
        "WowCompanion_Market" => &[crate::auctions::SALES],
        // pictures an agent cropped for the chat, written by wow-companion chatshot
        crate::context::AGENT => &["Shots"],
        _ => &[],
    }
}

type Files = BTreeMap<String, BTreeMap<String, receipts::Hash>>;

fn fingerprint(bytes: &[u8]) -> receipts::Hash {
    digest::digest(&digest::SHA256, bytes).as_ref().try_into().unwrap()
}

// Consume the release inventory as each file is hashed, including addons disabled in settings.
fn snapshot(suite: &Path, names: &[String], tracked: Option<&BTreeSet<String>>) -> io::Result<Files> {
    fn mismatch() -> io::Error {
        io::Error::other("Addon files differ from release inventory. Extract into a fresh folder.")
    }

    let root = suite.parent().unwrap();
    let mut release: Option<BTreeMap<String, u32>> = if root.join(".git").try_exists()? {
        None
    } else {
        Some(serde_json::from_slice(&fs::read(root.join("addons.json"))?).map_err(io::Error::other)?)
    };
    let mut files = Files::new();
    for addon in names {
        let src = suite.join(addon);
        let mut entries = BTreeMap::new();
        let mut dirs = vec![String::new()];
        let manifest = format!("{addon}.toc");
        let mut toc = None;
        while let Some(prefix) = dirs.pop() {
            for entry in fs::read_dir(src.join(&prefix))? {
                let entry = entry?;
                let name = entry.file_name().into_string().map_err(|_| io::Error::other("invalid filename"))?;
                let path = format!("{prefix}{name}");
                if generated(addon).iter().any(|k| path.eq_ignore_ascii_case(k)) || (addon == AGENT && path == "Modules.lua") {
                    continue;
                }
                let kind = entry.file_type()?;
                if kind.is_dir() {
                    dirs.push(format!("{path}/"));
                } else if kind.is_file() {
                    let relative = format!("{addon}/{path}");
                    if tracked.is_some_and(|paths| !paths.contains(&relative)) { continue }
                    let bytes = fs::read(entry.path())?;
                    if let Some(expected) = &mut release {
                        if expected.remove(&relative) != Some(crc32fast::hash(&bytes)) {
                            return Err(mismatch());
                        }
                    }
                    let hash = fingerprint(&bytes);
                    if path == manifest {
                        toc = Some(String::from_utf8(bytes).map_err(io::Error::other)?);
                    }
                    entries.insert(path, hash);
                } else {
                    return Err(io::Error::other(format!("unexpected link {addon}/{path}")));
                }
            }
        }
        let toc = toc.ok_or_else(|| io::Error::other(format!("missing {manifest}")))?;
        for line in toc.lines().map(str::trim) {
            if line.is_empty() || line.starts_with('#') || generated(addon).contains(&line) || (addon == AGENT && line == "Modules.lua") { continue }
            let path = line.replace('\\', "/");
            if !entries.contains_key(&path) { return Err(io::Error::other(format!("missing addon file {addon}/{path}"))) }
        }
        files.insert(addon.clone(), entries);
    }
    if release.is_some_and(|left| !left.is_empty()) { return Err(mismatch()) }
    Ok(files)
}

fn source(suite: &Path) -> io::Result<(String, Option<BTreeSet<String>>)> {
    if !suite.parent().unwrap().join(".git").try_exists()? { return Ok(("nogit".into(), None)) }
    let git = |args: &[&str]| {
        let out = wow_companion_settings::platform::hide_window(&mut std::process::Command::new("git"))
            .current_dir(suite).args(args).args(["--", "."]).output()?;
        if !out.status.success() {
            return Err(io::Error::other(format!("reading install source: {}", String::from_utf8_lossy(&out.stderr))));
        }
        String::from_utf8(out.stdout).map_err(io::Error::other)
    };
    let status = git(&["status", "--porcelain=v2", "--branch", "--untracked-files=no"])?;
    if status.lines().any(|line| !line.starts_with("# ")) {
        return Err(io::Error::other("cannot stamp uncommitted addon files"));
    }
    let commit = status.lines().find_map(|line| line.strip_prefix("# branch.oid "))
        .filter(|id| crate::context::stamp::is_commit(id)).map(str::to_owned)
        .ok_or_else(|| io::Error::other("missing install commit"))?;
    // A clean index matches HEAD. Only ordinary tracked files (H) were checked
    // against it. Git skips sparse paths and those marked assume-unchanged.
    let tracked = git(&["ls-files", "-vz"])?;
    let paths = tracked.split_terminator('\0').map(|entry| {
        entry.strip_prefix("H ").map(str::to_owned)
            .ok_or_else(|| io::Error::other(format!("cannot verify addon file: {entry}")))
    }).collect::<io::Result<_>>()?;
    Ok((commit, Some(paths)))
}

fn addon_files<'a>(name: &'a str, files: &'a Files) -> impl Iterator<Item = Entry> + 'a {
    files[name].iter().map(move |(file, &hash)| {
        let content = if name == AGENT && file == "Modules.lua" { Live(Some(hash)) } else { Fixed(hash) };
        (Path::new(name).join(file), content)
    })
}

/// Readers must see either a complete stamp or none.
pub(crate) fn stamp(addons: &Path, build: &str) -> io::Result<()> {
    let file = addons.join(LINK).join(BUILD_FILE);
    let lua = format!("{PREFIX}{build}\"\n");
    bells::patiently(&file, "stamp", || wow_companion_settings::replace_file(&file, &lua))
}

/// `wow-companion loaded`: whether the running game has loaded the last install,
/// its UI session's `WowCompanion_Build` read through the strip.
pub(crate) fn loaded(addons: &Path) -> io::Result<()> {
    let installed = installed_build(addons)?;
    let running = crate::strip::send("WCAnswer(true, tostring(WowCompanion_Build or \"none\"))".into(), None)?;
    if running == installed {
        println!("loaded {installed}");
    } else {
        println!("installed but not loaded yet (reload): installed {installed}, the game runs {running}");
    }
    Ok(())
}

fn seed(path: &Path, bytes: &[u8]) -> io::Result<()> {
    if !path.try_exists()? { wow_companion_settings::replace_file(path, bytes)?; }
    if !path.is_file() { return Err(io::Error::other(format!("invalid file {}", path.display()))) }
    Ok(())
}

fn write_changed(path: &Path, bytes: &[u8]) -> io::Result<()> {
    if fs::read(path).is_ok_and(|old| old == bytes) { return Ok(()) }
    wow_companion_settings::replace_file(path, bytes)
}

fn remove_stale(files: &Files, name: &str, installed: &Path) -> io::Result<()> {
    // A Windows case-only rename still addresses the file just published.
    fn key(mut name: String) -> String {
        if cfg!(windows) { name.make_ascii_lowercase(); }
        name
    }
    let expected = files[name].keys().cloned().map(key).collect();
    fn walk(expected: &std::collections::HashSet<String>, prefix: &str, dir: &Path, keep: &[&str]) -> io::Result<()> {
        for entry in fs::read_dir(dir)? {
            let entry = entry?;
            let name = entry.file_name();
            if name == wow_companion_settings::changes::OWNER || keep.iter().any(|k| name.eq_ignore_ascii_case(k)) { continue }
            let mut path = key(format!("{prefix}{}", name.to_string_lossy()));
            if entry.file_type()?.is_dir() {
                path.push('/');
                walk(expected, &path, &entry.path(), &[])?;
                if fs::read_dir(entry.path())?.next().is_none() {
                    if let Err(err) = fs::remove_dir(entry.path()) {
                        eprintln!("  warning: could not remove stale dir {}: {err}", entry.path().display());
                    }
                }
            } else if !expected.contains(&path) {
                if let Err(err) = fs::remove_file(entry.path()) {
                    eprintln!("  warning: could not remove stale file {} (game may hold it): {err}", entry.path().display());
                }
            }
        }
        Ok(())
    }
    walk(&expected, "", installed, generated(name))
}

// Publish immutable chunks before switching the manifest. A source edit after preflight
// must never publish bytes different from the ones we verified and stamped.
fn copy_dir(suite: &Path, files: &Files, name: &str, to: &Path, receipts: &mut Receipts) -> io::Result<()> {
    let mut entries: Vec<_> = files[name].iter().collect();
    entries.sort_by_key(|(key, _)| key.ends_with(".toc"));
    for (path, &hash) in entries {
        let target = to.join(path);
        if receipts.matches(&target, hash)? { continue }
        let source = suite.join(name).join(path);
        let bytes = fs::read(&source)?;
        if fingerprint(&bytes) != hash {
            return Err(io::Error::other(format!("{} changed during install", source.display())));
        }
        fs::create_dir_all(target.parent().unwrap())?;
        wow_companion_settings::replace_file(&target, bytes)?;
        if !receipts.matches(&target, hash)? {
            return Err(io::Error::other(format!("{} changed during install", target.display())));
        }
    }
    Ok(())
}

/// What the release ships, by the one rule package.ps1 copies by (packaging/shipped.ps1):
/// each file's path in the release.
#[cfg(all(test, windows))]
pub(crate) fn shipped_files(root: &Path) -> Vec<String> {
    use std::os::windows::process::CommandExt;
    let script = format!(
        "$ErrorActionPreference='Stop'; . '{}'; Get-ShippedFiles '{}' | ForEach-Object {{ $_.To }}",
        root.join("packaging").join("shipped.ps1").display(),
        root.display()
    );
    let out = std::process::Command::new("powershell").creation_flags(0x0800_0000).args(["-NoProfile", "-Command", &script]).output().unwrap();
    assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
    String::from_utf8_lossy(&out.stdout).lines().map(str::trim).filter(|line| !line.is_empty()).map(str::to_string).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn release_inventory_is_exact_and_only_verified_bytes_can_publish() -> io::Result<()> {
        let root = tempfile::tempdir()?;
        let suite = root.path().join("addon");
        let src = suite.join("A");
        let dst = root.path().join("installed");
        fs::create_dir_all(&src)?;
        let names = ["A".to_owned()];
        let mut inventory = BTreeMap::new();
        for (name, bytes) in [("A.toc", "chunk.lua"), ("chunk.lua", "original")] {
            fs::write(src.join(name), bytes)?;
            inventory.insert(format!("A/{name}"), crc32fast::hash(bytes.as_bytes()));
        }
        fs::write(root.path().join("addons.json"), serde_json::to_vec(&inventory)?)?;
        let snapshot = || snapshot(&suite, &names, None);
        let files = snapshot()?;
        fs::write(src.join("extra"), "")?;
        assert!(snapshot().is_err());
        fs::remove_file(src.join("extra"))?;
        fs::write(src.join("chunk.lua"), "modified")?;
        assert!(snapshot().is_err());
        assert!(copy_dir(&suite, &files, "A", &dst, &mut Receipts::default()).is_err());
        assert!(!dst.join("A.toc").exists());
        fs::remove_file(src.join("chunk.lua"))?;
        assert!(snapshot().is_err());
        Ok(())
    }

    #[test]
    fn a_warm_install_repairs_changes_even_with_original_size_and_write_time() -> io::Result<()> {
        let root = tempfile::tempdir()?;
        let suite = root.path().join("addon");
        let src = suite.join("A");
        let dst = root.path().join("installed");
        let cache = root.path().join("receipts");
        fs::create_dir(root.path().join(".git"))?;
        fs::create_dir_all(&src)?;
        fs::write(src.join("A.toc"), "chunk.lua")?;
        fs::write(src.join("chunk.lua"), "original")?;
        let publish = || -> io::Result<()> {
            let files = snapshot(&suite, &["A".into()], None)?;
            let mut receipts = Receipts::load(&cache);
            copy_dir(&suite, &files, "A", &dst, &mut receipts)?;
            write_changed(&cache, receipts.as_ref())
        };
        publish()?;
        let path = dst.join("chunk.lua");
        let modified = fs::metadata(&path)?.modified()?;
        publish()?;
        assert_eq!(fs::metadata(&path)?.modified()?, modified);
        fs::write(&path, "tampered")?;
        fs::File::options().write(true).open(&path)?.set_modified(modified)?;
        publish()?;
        assert_eq!(fs::read(&path)?, b"original");
        fs::write(src.join("chunk.lua"), "new-data")?;
        publish()?;
        assert_eq!(fs::read(&path)?, b"new-data");
        Ok(())
    }

    #[test]
    fn a_failed_chunk_copy_keeps_the_installed_manifest() -> io::Result<()> {
        let root = tempfile::tempdir()?;
        fs::create_dir(root.path().join(".git"))?;
        let generation = |n: i32| {
            let suite = root.path().join(n.to_string());
            let src = suite.join("Fixture");
            fs::create_dir_all(&src)?;
            fs::write(src.join(format!("Init{n}.lua")), format!("pack={{{n}}}"))?;
            fs::write(src.join(format!("Index{n}.lua")), format!("pack[2]={n}"))?;
            fs::write(src.join(format!("License{n}.txt")), format!("{n}"))?;
            fs::write(src.join("Fixture.toc"),
                format!("## X-Data-License: License{n}.txt\nInit{n}.lua\nIndex{n}.lua\n"))?;
            snapshot(&suite, &["Fixture".into()], None)
        };
        let first = generation(1)?;
        let second = generation(2)?;
        let publish = |n: i32, files: &Files, dst: &Path| {
            copy_dir(&root.path().join(n.to_string()), files, "Fixture", dst, &mut Receipts::default())
        };
        let check = |dir: &Path, n: i32| -> io::Result<()> {
            let lua = mlua::Lua::new();
            let toc = fs::read_to_string(dir.join("Fixture.toc"))?;
            assert_eq!(toc, format!("## X-Data-License: License{n}.txt\nInit{n}.lua\nIndex{n}.lua\n"));
            for line in toc.lines() {
                if let Some(name) = line.strip_prefix("## X-Data-License: ") {
                    assert_eq!(fs::read_to_string(dir.join(name))?, n.to_string());
                } else {
                    lua.load(fs::read(dir.join(line))?).exec().unwrap();
                }
            }
            assert_eq!(lua.globals().get::<Vec<i32>>("pack").unwrap(), [n, n]);
            Ok(())
        };
        for blocked in ["Index2.lua", "Init2.lua", "License2.txt", #[cfg(windows)] "Fixture.toc"] {
            let dst = root.path().join(blocked);
            publish(1, &first, &dst)?;
            let target = dst.join(blocked);
            #[cfg(windows)]
            let hold = |path: &Path| {
                use std::os::windows::fs::OpenOptionsExt;
                fs::OpenOptions::new().read(true).share_mode(1).open(path)
            };
            if blocked == "Fixture.toc" {
                #[cfg(windows)]
                let _manifest = hold(&target)?;
                assert!(publish(2, &second, &dst).is_err());
            } else {
                fs::create_dir(&target)?;
                assert!(publish(2, &second, &dst).is_err());
                fs::remove_dir(&target)?;
            }
            check(&dst, 1)?;
            publish(2, &second, &dst)?;
            check(&dst, 2)?;
            #[cfg(windows)]
            {
                let old = dst.join("Init1.lua");
                let _chunk = hold(&old)?;
                remove_stale(&second, "Fixture", &dst)?;
                assert!(old.is_file());
                check(&dst, 2)?;
            }
            remove_stale(&second, "Fixture", &dst)?;
            check(&dst, 2)?;
            assert_eq!(fs::read_dir(&dst)?.count(), second["Fixture"].len());
        }
        Ok(())
    }

    #[test]
    fn a_generated_file_survives_install() {
        let root = std::env::temp_dir().join(format!("wc-generated-test-{}-{}", std::process::id(),
            std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos()));
        fs::create_dir(&root).unwrap();
        let market = root.join("WowCompanion_Market");
        fs::create_dir(&market).unwrap();
        crate::auctions::install(&root).unwrap();
        let sales = market.join(crate::auctions::SALES);
        assert!(sales.is_file());
        fs::write(&sales, "published").unwrap();
        crate::auctions::install(&root).unwrap();
        assert_eq!(fs::read(sales).unwrap(), b"published");
        let mail = root.join("Mail.lua");
        seed(&mail, inbox::EMPTY).unwrap();
        assert_eq!(fs::read(&mail).unwrap(), inbox::EMPTY);
        fs::write(&mail, "private").unwrap();
        seed(&mail, inbox::EMPTY).unwrap();
        assert_eq!(fs::read(mail).unwrap(), b"private");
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

    /// At one commit the hash tracks file names and bytes, and the stamp reads back.
    #[test]
    fn the_build_id_is_the_installed_files_and_the_stamp_reads_back() {
        let root = std::env::temp_dir().join(format!("wc-build-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let (suite, addons) = (root.join("addon"), root.join("AddOns"));
        fs::create_dir_all(suite.join("A").join("sub")).unwrap();
        fs::create_dir(root.join(".git")).unwrap();
        fs::create_dir_all(addons.join(LINK)).unwrap();
        fs::write(suite.join("A").join("a.lua"), "x = 1").unwrap();
        fs::write(suite.join("A").join("sub").join("b.lua"), "y = 2").unwrap();
        fs::write(suite.join("A/A.toc"), "a.lua").unwrap();
        let names = vec!["A".to_string()];
        let hash = |id: String| id.rsplit_once('-').unwrap().1.to_string();
        let id = || {
            let files = snapshot(&suite, &names, None).unwrap();
            let entries: Vec<_> = addon_files("A", &files).collect();
            build_id("abc", &serde_json::to_vec(&entries).unwrap())
        };
        let first = hash(id());
        assert_eq!(first.len(), 16);
        assert_eq!(hash(id()), first, "the same files, the same id");
        fs::write(suite.join("A").join("a.lua"), "x = 2").unwrap();
        let changed = hash(id());
        assert_ne!(changed, first, "a byte changed");
        fs::rename(suite.join("A").join("sub").join("b.lua"), suite.join("A").join("sub").join("c.lua")).unwrap();
        assert_ne!(hash(id()), changed, "a file renamed");
        stamp(&addons, "abc-0123456789abcdef").unwrap();
        assert_eq!(installed_build(&addons).unwrap(), "abc-0123456789abcdef");
        // kept when the installed Link is brought in line with the repo's
        assert!(generated(LINK).contains(&BUILD_FILE));
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn install_lays_down_the_companion_and_what_it_requires() {
        let suite = Path::new(env!("CARGO_MANIFEST_DIR")).join("addon");
        let Addons { all, dictation } = companion_addons(&suite).unwrap();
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
        let left_out: Vec<&String> = all.iter().filter(|name| !dictation.contains(name)).collect();
        // the walking maps need Travel alone, so dictation keeps them with the arrow
        assert!(dictation.iter().any(|name| name == "WowCompanion_Walk1"), "the walking maps are the companion's");
        // the Agent and what requires it (Errands, by its .toc)
        assert_eq!(left_out, [AGENT, "WowCompanion_Errands"]);
        for name in ["Harvest_Checklist", LINK, ADDON, "Harvest", "WowCompanion_Panels", "WowCompanion_Compendium"] {
            assert!(dictation.iter().any(|n| n == name));
        }
        snapshot(&suite, &all, None).unwrap();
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
        assert_eq!(shipped, companion_addons(&root.join("addon")).unwrap().all);
    }

    /// The release credits the native runtimes it bundles.
    #[cfg(windows)]
    #[test]
    fn the_release_ships_its_native_notices() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR"));
        let shipped = shipped_files(root);
        for (name, credit) in [
            ("lua-5.1.5", "Copyright (C) 1994-2012 Lua.org, PUC-Rio"),
            ("sherpa-onnx-2.0.1", "Apache License"),
            ("onnxruntime-1.28.2", "Copyright (c) Microsoft Corporation"),
            ("whisper.cpp-whisper-rs-sys-0.15.0", "The ggml authors"),
        ] {
            let path = format!("THIRD-PARTY-LICENSES/{name}.txt");
            assert!(shipped.contains(&path), "{path} does not ship");
            assert!(fs::read_to_string(root.join(&path)).unwrap().contains(credit));
        }
    }

    /// Ship the Python tools named by the agents, companion and setup.
    #[cfg(windows)]
    #[test]
    fn the_release_ships_every_tool_the_agents_run() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR"));
        let shipped = shipped_files(root);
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
        // Only the player applications (package.ps1's -Exe and -Setup) and every crate they
        // depend on by path require packaged tools: their manifests say which those are.
        let mut manifests = vec![root.to_path_buf(), root.join("crates").join("setup")];
        let mut player: Vec<PathBuf> = Vec::new();
        while let Some(dir) = manifests.pop() {
            let dir = dir.canonicalize().unwrap();
            if player.contains(&dir) {
                continue;
            }
            let manifest: toml::Table = fs::read_to_string(dir.join("Cargo.toml")).unwrap().parse().unwrap();
            let targets = manifest.get("target").and_then(|t| t.as_table()).into_iter().flat_map(|t| t.values());
            for deps in std::iter::once(&toml::Value::Table(manifest.clone())).chain(targets).filter_map(|t| t.get("dependencies")).filter_map(|d| d.as_table()) {
                manifests.extend(deps.values().filter_map(|d| d.get("path")).filter_map(|p| p.as_str()).map(|p| dir.join(p)));
            }
            player.push(dir);
        }
        let mut rs_dirs: Vec<PathBuf> = player.iter().map(|dir| dir.join("src")).collect();
        while let Some(dir) = rs_dirs.pop() {
            for entry in fs::read_dir(&dir).unwrap().flatten() {
                let path = entry.path();
                if path.is_dir() {
                    rs_dirs.push(path);
                } else if path.extension().is_some_and(|e| e == "rs") {
                    // Developer-only MCP server wraps repo-only engineering tools that never ship.
                    if path.ends_with(Path::new("mcp").join("dev.rs")) {
                        continue;
                    }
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
        let missing: Vec<&String> = wanted.iter().filter(|name| !shipped.contains(&format!("tools/{name}.py"))).collect();
        assert!(missing.is_empty(), "the agents or companion run these tools, which do not ship: {missing:?}");
    }
}
