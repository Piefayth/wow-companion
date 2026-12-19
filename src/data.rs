//! The player's data, `player/` inside the companion's update-safe data home
//! (`wow_companion_settings::dir()`, outside the program folder and off `C:` when
//! configured): their profile and findings, each conversation's notes and journal,
//! and the agents' modules (`player/modules/`, src/modules.rs). It is a git repository
//! of its own, apart from the source and never shipped, so nothing an agent keeps exists
//! only once (the journals, notes and modules were lost to one deletion, 2026-12-02).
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
const PLAYER_MIGRATING: &str = ".player-migrating";

/// Configured `<data_home>/player` path without migrating or acquiring locks (display/diagnostics only).
pub(crate) fn path() -> io::Result<PathBuf> {
    Ok(wow_companion_settings::resolve_dir()?.join("player"))
}

enum PlayerState {
    Ready(PathBuf),
    Unmigrated { legacy: PathBuf, dest: PathBuf },
}

/// Single owner of the `<data_home>/player` vs legacy `<program_home>/player` state check.
fn inspect_player_dir(
    data_home: &Path,
    source: wow_companion_settings::DataHomeSource,
    program_home: Option<&Path>,
) -> io::Result<PlayerState> {
    let dest = data_home.join("player");
    if source == wow_companion_settings::DataHomeSource::Env {
        return Ok(PlayerState::Ready(dest));
    }
    let Some(legacy) = program_home.map(|home| home.join("player")).filter(|p| p.is_dir()) else {
        return Ok(PlayerState::Ready(dest));
    };
    if wow_companion_settings::same_path(&legacy, &dest) {
        return Ok(PlayerState::Ready(dest));
    }
    if dest.exists() {
        return Err(split_brain_error(&dest, &legacy));
    }
    Ok(PlayerState::Unmigrated { legacy, dest })
}

/// `player/` inside the companion's update-safe data home (outside the program folder).
/// Refuses to return an empty `<data_home>/player` while a legacy `<program>/player` is
/// unmigrated or conflicting; migration itself runs through `install::ensure_player_data`
/// so `Modules.lua` is always rebuilt alongside migration.
pub fn dir() -> io::Result<PathBuf> {
    let (data_home, source) = wow_companion_settings::resolve_dir_with_source()?;
    let program_home = wow_companion_settings::find_home().as_ref().ok().map(PathBuf::as_path);
    match inspect_player_dir(&data_home, source, program_home)? {
        PlayerState::Ready(dest) => Ok(dest),
        PlayerState::Unmigrated { legacy, dest } => Err(io::Error::other(format!(
            "legacy player data still lives at {} while {} does not exist yet; \
             stop the companion (`wow-companion stop`) and run `wow-companion install` or `wow-companion data-home --default` to migrate it",
            legacy.display(),
            dest.display()
        ))),
    }
}

/// Atomically migrate legacy `<program>/player` into `<data_home>/player` once when safe,
/// running `publish` against the staged folder before removing `<program>/player`.
/// If `publish` fails, rolls back `<data_home>/player` so `<program>/player` remains intact
/// and the next run retries cleanly.
pub(crate) fn migrate_legacy(publish: impl FnOnce(&Path) -> io::Result<()>) -> io::Result<Option<(PathBuf, usize)>> {
    use wow_companion_settings::platform;
    let (data_home, source) = wow_companion_settings::resolve_dir_with_source()?;
    let program_home = wow_companion_settings::find_home().as_ref().ok().map(PathBuf::as_path);
    migrate_legacy_in(
        &data_home,
        source,
        program_home,
        |legacy, dest| take_process_locks(platform::WATCHER_LOCK, platform::COMPANION_LOCK, legacy, dest),
        publish,
    )
}

/// A legacy `player/` folder still sitting inside the program/checkout folder, if present.
pub(crate) fn legacy_dir() -> Option<PathBuf> {
    let legacy = wow_companion_settings::find_home().as_ref().ok()?.join("player");
    legacy.is_dir().then_some(legacy)
}

/// Use the same conversation key as journal_query, including "main".
pub(crate) fn journal(slot: &str) -> io::Result<PathBuf> {
    let slot = wow_companion_voice::Slot::named(slot);
    Ok(dir()?.join(format!("journal-{slot}.json")))
}

/// A conversation's run ended (job `job`, its key `slot`, "" for Main): commit what it
/// wrote, on a thread of its own.
pub(crate) fn after_run(job: u64, slot: &str, thinking: bool) {
    let what = format!("{} request {job}{}", wow_companion_voice::Slot::named(&slot), if thinking { " (thinking time)" } else { "" });
    thread::spawn(move || noted(dir().and_then(|dir| commit(&dir, &what))));
}

/// The watcher's commits, for what tools run by hand wrote: one now, then every `TICK`.
pub(crate) fn start() {
    thread::spawn(|| loop {
        noted(dir().and_then(|dir| commit(&dir, "watcher")));
        thread::sleep(TICK);
    });
}

fn split_brain_error(dest: &Path, legacy: &Path) -> io::Error {
    io::Error::other(format!(
        "both {} and legacy {} exist; merge or remove the legacy folder first",
        dest.display(),
        legacy.display()
    ))
}

fn take_process_locks(
    watcher_lock: &str,
    companion_lock: &str,
    legacy: &Path,
    dest: &Path,
) -> io::Result<(wow_companion_settings::platform::Lock, wow_companion_settings::platform::Lock)> {
    use wow_companion_settings::platform;
    let take = |name, owner| {
        platform::take_lock(name, Duration::ZERO, || Ok(())).map_err(|_| {
            io::Error::other(format!(
                "legacy player data at {} has not been migrated to {} yet while the {owner} is running; \
                 run `wow-companion stop` and rerun so player data and modules migrate safely",
                legacy.display(),
                dest.display()
            ))
        })
    };
    let watcher = take(watcher_lock, "watcher")?;
    let companion = take(companion_lock, "companion")?;
    Ok((watcher, companion))
}

/// Atomically stage-copy `legacy` into `dest` via a sibling staging folder and same-parent
/// rename, leaving `legacy` intact until the caller commits and removes it.
fn stage_legacy_player(legacy: &Path, dest: &Path) -> io::Result<usize> {
    let parent = dest.parent().ok_or_else(|| io::Error::other("player data path has no parent"))?;
    fs::create_dir_all(parent)?;
    let staging = parent.join(PLAYER_MIGRATING);
    remove_tree(&staging)?;
    let files = match copy_tree_verified(legacy, &staging, false) {
        Ok(files) => files,
        Err(err) => {
            let _ = remove_tree(&staging);
            return Err(err);
        }
    };
    if let Err(err) = fs::rename(&staging, dest) {
        let _ = remove_tree(&staging);
        return Err(err);
    }
    Ok(files)
}

/// Migrate `<program_home>/player` into `<data_home>/player` once under `acquire_locks`,
/// removing the legacy folder only after `publish(&dest)` succeeds.
fn migrate_legacy_in<L>(
    data_home: &Path,
    source: wow_companion_settings::DataHomeSource,
    program_home: Option<&Path>,
    acquire_locks: impl FnOnce(&Path, &Path) -> io::Result<L>,
    publish: impl FnOnce(&Path) -> io::Result<()>,
) -> io::Result<Option<(PathBuf, usize)>> {
    let PlayerState::Unmigrated { legacy, dest } = inspect_player_dir(data_home, source, program_home)? else {
        return Ok(None);
    };
    let _locks = acquire_locks(&legacy, &dest)?;
    // Re-check under the locks: another process may have finished migrating before we took them.
    let PlayerState::Unmigrated { legacy, dest } = inspect_player_dir(data_home, source, program_home)? else {
        return Ok(None);
    };
    let files = stage_legacy_player(&legacy, &dest)?;
    if let Err(err) = publish(&dest) {
        let _ = remove_tree(&dest);
        return Err(err);
    }
    remove_tree(&legacy)?;
    Ok(Some((dest, files)))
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

/// A conversation's own notes, `<data_home>/player/notes-<conversation>.md` ("main" for Main):
/// its standing work and plan, kept by the agent, sent with each of its requests so
/// neither a compaction nor starting over loses them. In the player's data (src/data.rs).
pub(crate) fn notes_file(slot: &str) -> io::Result<std::path::PathBuf> {
    Ok(dir()?.join(format!("notes-{}.md", wow_companion_voice::Slot::named(&slot))))
}

/// Summary of a completed `data-home` move/adoption.
#[derive(Debug, PartialEq, Eq)]
pub(crate) struct MoveReport {
    pub(crate) dest: PathBuf,
    pub(crate) adopted: bool,
    pub(crate) copied_data_files: usize,
    pub(crate) migrated_legacy_player_files: usize,
    pub(crate) updated_model_paths: bool,
}

/// `wow-companion data-home [<dir> | --default]`: show or relocate the unified data home.
/// Returns `Ok(true)` when legacy player data was migrated or an existing data home was adopted
/// and generated addon modules should be refreshed.
pub(crate) fn command(args: &[String]) -> Option<io::Result<bool>> {
    match args {
        [] => Some(show_home().map(|()| false)),
        [flag] if flag == "--default" => Some(move_home(None)),
        [path] if !path.starts_with('-') => Some(move_home(Some(Path::new(path)))),
        _ => None,
    }
}

fn show_home() -> io::Result<()> {
    use wow_companion_settings::DataHomeSource;
    let (home, source) = wow_companion_settings::resolve_dir_with_source()?;
    let how = match source {
        DataHomeSource::Env => wow_companion_settings::DATA_DIR,
        DataHomeSource::Configured => wow_companion_settings::DATA_HOME_POINTER,
        DataHomeSource::Default => "default (%LOCALAPPDATA%\\wow-companion)",
    };
    println!("data home: {} ({how})", home.display());
    println!("player data: {}", home.join("player").display());
    if let Some(legacy) = legacy_dir() {
        println!(
            "legacy folder still in program folder: {} (run `wow-companion data-home {}` with WoW and companion stopped to move it)",
            legacy.display(),
            home.display()
        );
    }
    Ok(())
}

fn move_home(target: Option<&Path>) -> io::Result<bool> {
    use wow_companion_settings::{DATA_DIR, platform::{self, Process}};
    if std::env::var_os(DATA_DIR).is_some_and(|v| !v.is_empty()) {
        return Err(io::Error::other(format!(
            "{DATA_DIR} is set in the environment and overrides data-home.txt; unset it before moving"
        )));
    }
    let lock = |name| platform::take_lock(name, Duration::ZERO, || Ok(()));
    let _watcher = lock(platform::WATCHER_LOCK).map_err(|_| io::Error::other("Stop the watcher first (`wow-companion stop`)."))?;
    let _companion = lock(platform::COMPANION_LOCK).map_err(|_| io::Error::other("Stop the companion first (`wow-companion stop`)."))?;
    if !Process::matching("Wow.exe")?.is_empty() {
        return Err(io::Error::other("Close WoW before moving the data home."));
    }
    let default = wow_companion_settings::default_dir().ok_or_else(|| io::Error::other("LOCALAPPDATA is not set"))?;
    let (current, _) = wow_companion_settings::resolve_dir_from(&default)?;
    let program = wow_companion_settings::home();
    let report = move_home_in(&default, &current, &program, target)?;
    println!("data home: {}", report.dest.display());
    println!("player data: {}", report.dest.join("player").display());
    if report.adopted {
        println!("adopted existing data home");
    } else if report.copied_data_files > 0 {
        println!("moved {} companion data file(s)", report.copied_data_files);
    }
    if report.migrated_legacy_player_files > 0 {
        println!("moved {} legacy player/ file(s) out of program folder", report.migrated_legacy_player_files);
    }
    if report.updated_model_paths {
        println!("updated model paths in settings.toml");
    }
    Ok(report.migrated_legacy_player_files > 0 || report.adopted)
}

fn is_transient_top_entry(name: &std::ffi::OsStr) -> bool {
    let s = name.to_string_lossy();
    s.eq_ignore_ascii_case(wow_companion_settings::DATA_HOME_POINTER)
        || s.eq_ignore_ascii_case("bin")
        || s.eq_ignore_ascii_case(PLAYER_MIGRATING)
        || s.to_ascii_lowercase().ends_with(".lock")
}

fn has_meaningful_data(dir: &Path) -> io::Result<bool> {
    if !dir.is_dir() {
        return Ok(false);
    }
    for entry in fs::read_dir(dir)? {
        let entry = entry?;
        if !is_transient_top_entry(&entry.file_name()) {
            return Ok(true);
        }
    }
    Ok(false)
}

fn has_any_entries(dir: &Path) -> io::Result<bool> {
    if !dir.is_dir() {
        return Ok(false);
    }
    Ok(fs::read_dir(dir)?.next().is_some())
}

fn copy_tree_verified(src: &Path, dst: &Path, skip_top_transient: bool) -> io::Result<usize> {
    fs::create_dir_all(dst)?;
    let mut copied = 0;
    for entry in fs::read_dir(src)? {
        let entry = entry?;
        let name = entry.file_name();
        if skip_top_transient && is_transient_top_entry(&name) {
            continue;
        }
        let from = entry.path();
        let to = dst.join(&name);
        let kind = entry.file_type()?;
        if kind.is_dir() {
            copied += copy_tree_verified(&from, &to, false)?;
        } else if kind.is_file() {
            fs::copy(&from, &to)?;
            let want = fs::metadata(&from)?.len();
            let got = fs::metadata(&to)?.len();
            if got != want {
                return Err(io::Error::other(format!(
                    "short copy for {}: expected {want} bytes, got {got}",
                    to.display()
                )));
            }
            copied += 1;
        } else {
            return Err(io::Error::other(format!(
                "refusing to copy non-regular entry {}",
                from.display()
            )));
        }
    }
    Ok(copied)
}

/// Remove a directory tree, clearing Windows read-only attributes (such as `.git/objects/*`).
fn remove_tree(path: &Path) -> io::Result<()> {
    let meta = match fs::symlink_metadata(path) {
        Ok(m) => m,
        Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(()),
        Err(err) => return Err(err),
    };
    if meta.is_dir() {
        for entry in fs::read_dir(path)? {
            remove_tree(&entry?.path())?;
        }
        let mut perms = meta.permissions();
        if perms.readonly() {
            perms.set_readonly(false);
            let _ = fs::set_permissions(path, perms);
        }
        fs::remove_dir(path)
    } else {
        let mut perms = meta.permissions();
        if perms.readonly() {
            perms.set_readonly(false);
            let _ = fs::set_permissions(path, perms);
        }
        fs::remove_file(path)
    }
}

fn strip_prefix_norm(path: &Path, root: &Path) -> Option<PathBuf> {
    use std::path::Component;
    if !wow_companion_settings::is_same_or_under(path, root) {
        return None;
    }
    fn collapse(p: &Path) -> Vec<Component<'_>> {
        let mut out = Vec::new();
        for c in p.components() {
            match c {
                Component::CurDir => {}
                Component::ParentDir => {
                    out.pop();
                }
                other => out.push(other),
            }
        }
        out
    }
    let p_parts = collapse(path);
    let r_parts = collapse(root);
    let tail: PathBuf = p_parts.into_iter().skip(r_parts.len()).collect();
    Some(tail)
}

fn rewrite_moved_paths(settings_path: &Path, old_home: &Path, new_home: &Path) -> io::Result<bool> {
    if !settings_path.is_file() {
        return Ok(false);
    }
    let mut changed = false;
    wow_companion_settings::Settings::update_at(settings_path, |settings| {
        for key in ["model", "stream_model"] {
            if let Some(val) = settings.get(key).map(str::to_owned) {
                let p = Path::new(&val);
                if let Some(rel) = strip_prefix_norm(p, old_home) {
                    let moved = new_home.join(rel);
                    if moved.exists() {
                        settings.set(key, &moved.display().to_string());
                        changed = true;
                    }
                }
            }
        }
        Ok(())
    })?;
    Ok(changed)
}

fn move_home_in(default_home: &Path, current_home: &Path, program_home: &Path, target: Option<&Path>) -> io::Result<MoveReport> {
    let dest = target.unwrap_or(default_home);
    if !dest.is_absolute() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            format!("data home must be an absolute path: {}", dest.display()),
        ));
    }
    if wow_companion_settings::is_same_or_under(dest, program_home) {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            format!("data home ({}) must be outside the program folder ({})", dest.display(), program_home.display()),
        ));
    }
    let same_dest = wow_companion_settings::same_path(dest, current_home);
    if !same_dest
        && (wow_companion_settings::is_same_or_under(dest, current_home)
            || wow_companion_settings::is_same_or_under(current_home, dest))
    {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            format!("destination ({}) cannot overlap current data home ({})", dest.display(), current_home.display()),
        ));
    }

    if same_dest {
        let (legacy_to_remove, migrated_legacy_player_files) =
            match inspect_player_dir(dest, wow_companion_settings::DataHomeSource::Default, Some(program_home))? {
                PlayerState::Ready(_) => (None, 0),
                PlayerState::Unmigrated { legacy, dest } => {
                    let files = stage_legacy_player(&legacy, &dest)?;
                    (Some(legacy), files)
                }
            };
        wow_companion_settings::write_pointer(default_home, target)?;
        if let Some(legacy) = legacy_to_remove {
            remove_tree(&legacy)?;
        }
        return Ok(MoveReport {
            dest: dest.to_path_buf(),
            adopted: false,
            copied_data_files: 0,
            migrated_legacy_player_files,
            updated_model_paths: false,
        });
    }

    let current_has_data = has_meaningful_data(current_home)?;
    let dest_has_entries = if wow_companion_settings::same_path(dest, default_home) {
        has_meaningful_data(dest)?
    } else {
        has_any_entries(dest)?
    };
    let dest_looks_like_home = dest.join("settings.toml").is_file() || dest.join("player").is_dir();

    let adopted = if dest_has_entries {
        if !current_has_data && dest_looks_like_home {
            true
        } else {
            return Err(io::Error::other(format!(
                "destination {} is not empty; choose an empty folder or clear it first",
                dest.display()
            )));
        }
    } else {
        false
    };

    // Check legacy player/ state before copying anything into `dest` so a split-brain conflict
    // fails cleanly without leaving a partial copy in `dest`.
    let source_for_player = if adopted { dest } else { current_home };
    let legacy_to_stage = match inspect_player_dir(
        source_for_player,
        wow_companion_settings::DataHomeSource::Default,
        Some(program_home),
    )? {
        PlayerState::Ready(_) => None,
        PlayerState::Unmigrated { legacy, .. } => Some(legacy),
    };

    let copied_data_files = if adopted {
        0
    } else if current_has_data {
        copy_tree_verified(current_home, dest, true)?
    } else {
        fs::create_dir_all(dest)?;
        0
    };

    let migrated_legacy_player_files = match &legacy_to_stage {
        Some(legacy) => stage_legacy_player(legacy, &dest.join("player"))?,
        None => 0,
    };

    let updated_model_paths = if !adopted {
        rewrite_moved_paths(&dest.join("settings.toml"), current_home, dest)?
    } else {
        false
    };

    wow_companion_settings::write_pointer(default_home, target)?;

    if !adopted && current_home.is_dir() {
        let keep_pointer = wow_companion_settings::same_path(current_home, default_home);
        for entry in fs::read_dir(current_home)? {
            let entry = entry?;
            let name = entry.file_name();
            if keep_pointer && name.to_string_lossy().eq_ignore_ascii_case(wow_companion_settings::DATA_HOME_POINTER) {
                continue;
            }
            if name.to_string_lossy().to_ascii_lowercase().ends_with(".lock") {
                continue;
            }
            remove_tree(&entry.path())?;
        }
    }
    if let Some(legacy) = legacy_to_stage {
        remove_tree(&legacy)?;
    }

    Ok(MoveReport {
        dest: dest.to_path_buf(),
        adopted,
        copied_data_files,
        migrated_legacy_player_files,
        updated_model_paths,
    })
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

    /// Every file of the player's data the companion writes is under `dir()`,
    /// and `dir()` lives inside the update-safe data home, outside the program folder.
    #[test]
    fn the_players_data_is_under_its_repository() {
        let data = dir().unwrap();
        assert!(data.starts_with(wow_companion_settings::dir().unwrap()));
        assert!(!wow_companion_settings::is_same_or_under(&data, &wow_companion_settings::home()));
        for path in [
            crate::modules::dir().unwrap(),
            crate::data::notes_file("l2").unwrap(),
            crate::data::notes_file("").unwrap(),
            journal("l2").unwrap(),
        ] {
            assert!(path.starts_with(&data), "{} is outside {}", path.display(), data.display());
        }
    }

    #[test]
    fn move_home_unifies_local_and_legacy_player_rewrites_models_and_guards_boundaries() {
        let root = std::env::temp_dir().join(format!("wc-move-home-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let default = root.join("local").join("wow-companion");
        let program = root.join("program");
        let off_c = root.join("drive-s").join("wow-companion");
        fs::create_dir_all(default.join("models")).unwrap();
        fs::create_dir_all(default.join("bin")).unwrap();
        fs::create_dir_all(program.join("player").join("modules")).unwrap();

        let old_model = default.join("models").join("ggml-small.bin");
        fs::write(&old_model, "model-bytes").unwrap();
        fs::write(default.join("bin").join("temp.exe"), "ephemeral").unwrap();
        let mut settings = wow_companion_settings::Settings::default();
        settings.set("model", &old_model.display().to_string());
        fs::write(default.join("settings.toml"), settings.render()).unwrap();
        fs::write(program.join("player").join("profile.md"), "my profile").unwrap();
        fs::write(program.join("player").join("modules").join("Mod.lua"), "x=1").unwrap();
        // Make a real git repo in legacy player/ to prove read-only .git/objects files migrate cleanly.
        assert!(commit(&program.join("player"), "legacy").unwrap());

        // Refuses placing data home inside the program folder.
        assert!(move_home_in(&default, &default, &program, Some(&program.join("data"))).is_err());
        // Refuses overlapping current data home.
        assert!(move_home_in(&default, &default, &program, Some(&default.join("nested"))).is_err());
        // Refuses relative path.
        assert!(move_home_in(&default, &default, &program, Some(Path::new("relative"))).is_err());

        // Move default + legacy program/player into off_c.
        let report = move_home_in(&default, &default, &program, Some(&off_c)).unwrap();
        assert!(!report.adopted);
        assert_eq!(report.dest, off_c);
        assert!(report.copied_data_files >= 2);
        assert!(report.migrated_legacy_player_files >= 2);
        assert!(report.updated_model_paths);
        assert!(!program.join("player").exists(), "legacy player/ removed from program folder");
        assert!(!default.join("settings.toml").exists(), "old settings moved out of default");
        assert!(default.join(wow_companion_settings::DATA_HOME_POINTER).is_file(), "pointer kept in default");
        assert!(!off_c.join("bin").exists(), "ephemeral bin/ not copied");
        assert_eq!(fs::read_to_string(off_c.join("player").join("profile.md")).unwrap(), "my profile");
        assert!(off_c.join("player").join(".git").is_dir(), "git history preserved");
        assert_eq!(wow_companion_settings::resolve_dir_from(&default).unwrap().0, off_c);
        let moved_settings = wow_companion_settings::Settings::read_in(&off_c, "settings.toml").unwrap();
        assert_eq!(moved_settings.get("model"), Some(off_c.join("models").join("ggml-small.bin").to_string_lossy().as_ref()));

        // Refuses moving into a non-empty folder when source also has data.
        let occupied = root.join("occupied");
        fs::create_dir_all(&occupied).unwrap();
        fs::write(occupied.join("existing.txt"), "keep").unwrap();
        assert!(move_home_in(&default, &off_c, &program, Some(&occupied)).is_err());

        // Adopting an already-populated home when current has no data succeeds without overwriting.
        let fresh_default = root.join("fresh-local").join("wow-companion");
        fs::create_dir_all(&fresh_default).unwrap();
        let adopt = move_home_in(&fresh_default, &fresh_default, &program, Some(&off_c)).unwrap();
        assert!(adopt.adopted);
        assert_eq!(wow_companion_settings::resolve_dir_from(&fresh_default).unwrap().0, off_c);
        assert_eq!(fs::read_to_string(off_c.join("player").join("profile.md")).unwrap(), "my profile");

        // Moving back to --default restores default and removes pointer.
        let back = move_home_in(&default, &off_c, &program, None).unwrap();
        assert!(!back.adopted);
        assert_eq!(back.dest, default);
        assert!(!default.join(wow_companion_settings::DATA_HOME_POINTER).exists());
        assert_eq!(fs::read_to_string(default.join("player").join("profile.md")).unwrap(), "my profile");
        let restored = wow_companion_settings::Settings::read_in(&default, "settings.toml").unwrap();
        assert_eq!(restored.get("model"), Some(old_model.to_string_lossy().as_ref()));

        let _ = remove_tree(&root);
    }

    fn seed_legacy_player(program: &Path) {
        fs::create_dir_all(program.join("player").join("modules")).unwrap();
        fs::write(
            program.join("player").join("modules").join("MenuWheel.lua"),
            "local M = WC.Module('MenuWheel')\n",
        )
        .unwrap();
        fs::write(program.join("player").join("profile.md"), "player profile\n").unwrap();
        assert!(commit(&program.join("player"), "initial").unwrap());
    }

    const WATCHER_CHILD_ENV: &str = "WC_TEST_WATCHER_LOCK_CHILD";

    #[test]
    #[ignore = "run in isolation by migrate_legacy_handles_cross_process_locks_handoff_and_split_brain"]
    fn cross_process_watcher_lock_child() {
        use wow_companion_settings::DataHomeSource;
        if std::env::var_os(WATCHER_CHILD_ENV).is_none() {
            return;
        }
        let data_home = PathBuf::from(std::env::var_os("WC_TEST_DATA_HOME").unwrap());
        let program = PathBuf::from(std::env::var_os("WC_TEST_PROGRAM").unwrap());
        let watcher_lock = std::env::var("WC_TEST_WATCHER_LOCK").unwrap();
        let companion_lock = std::env::var("WC_TEST_COMPANION_LOCK").unwrap();
        let mode = std::env::var("WC_TEST_MODE").unwrap();
        match mode.as_str() {
            "expect-blocked" => {
                let err = migrate_legacy_in(
                    &data_home,
                    DataHomeSource::Default,
                    Some(&program),
                    |l, d| take_process_locks(&watcher_lock, &companion_lock, l, d),
                    |_| Ok(()),
                )
                .unwrap_err();
                assert!(err.to_string().contains("watcher"), "{err}");
                assert!(program.join("player").is_dir());
                assert!(!data_home.join("player").exists());
            }
            "expect-ready" => {
                let migrated = migrate_legacy_in(
                    &data_home,
                    DataHomeSource::Default,
                    Some(&program),
                    |l, d| take_process_locks(&watcher_lock, &companion_lock, l, d),
                    |_| Ok(()),
                )
                .unwrap();
                assert_eq!(migrated, None);
                assert!(matches!(
                    inspect_player_dir(&data_home, DataHomeSource::Default, Some(&program)).unwrap(),
                    PlayerState::Ready(ref dest) if *dest == data_home.join("player")
                ));
            }
            other => panic!("unexpected mode {other}"),
        }
    }

    #[test]
    fn migrate_legacy_handles_cross_process_locks_handoff_and_split_brain() {
        use std::sync::mpsc;
        use wow_companion_settings::{DataHomeSource, platform};

        let pid = std::process::id();
        let root = std::env::temp_dir().join(format!("wc-legacy-locks-{pid}"));
        let _ = remove_tree(&root);

        // 1. Cross-process watcher lock: while the parent process holds WATCHER_LOCK and legacy
        //    player/ is unmigrated, a separate child process refuses migration. Once the parent
        //    migrates re-entrantly on its own thread (watcher startup), a separate child process
        //    resolves player/ cleanly while the parent still holds WATCHER_LOCK.
        let w1 = format!("WowCompanionTestWatcher1_{pid}");
        let c1 = format!("WowCompanionTestCompanion1_{pid}");
        let data1 = root.join("case1-data");
        let prog1 = root.join("case1-prog");
        fs::create_dir_all(&data1).unwrap();
        seed_legacy_player(&prog1);

        let run_child = |mode: &str| {
            let out = Command::new(std::env::current_exe().unwrap())
                .args([
                    "--exact",
                    "data::tests::cross_process_watcher_lock_child",
                    "--ignored",
                    "--nocapture",
                    "--test-threads",
                    "1",
                ])
                .env(WATCHER_CHILD_ENV, "1")
                .env("WC_TEST_DATA_HOME", &data1)
                .env("WC_TEST_PROGRAM", &prog1)
                .env("WC_TEST_WATCHER_LOCK", &w1)
                .env("WC_TEST_COMPANION_LOCK", &c1)
                .env("WC_TEST_MODE", mode)
                .output()
                .unwrap();
            assert!(
                out.status.success(),
                "child ({mode}) failed:\nstdout:\n{}\nstderr:\n{}",
                String::from_utf8_lossy(&out.stdout),
                String::from_utf8_lossy(&out.stderr)
            );
        };

        let watcher_lock = platform::take_lock(&w1, Duration::ZERO, || Ok(())).unwrap();
        // Child process sees parent's OS mutex and refuses while legacy player/ is unmigrated.
        run_child("expect-blocked");

        // If publish (Modules.lua rebuild) fails, dest is rolled back and legacy stays intact so
        // the next attempt retries cleanly.
        let err = migrate_legacy_in(
            &data1,
            DataHomeSource::Default,
            Some(&prog1),
            |l, d| take_process_locks(&w1, &c1, l, d),
            |_| Err(io::Error::other("simulated ledger read failure")),
        )
        .unwrap_err();
        assert!(err.to_string().contains("simulated ledger read failure"), "{err}");
        assert!(prog1.join("player").is_dir(), "legacy must stay intact when publish fails");
        assert!(!data1.join("player").exists(), "staged dest must be rolled back when publish fails");

        // Parent (holding WATCHER_LOCK on this thread) retries and migrates re-entrantly.
        let mut published_dir = None;
        let (dest, files) = migrate_legacy_in(
            &data1,
            DataHomeSource::Default,
            Some(&prog1),
            |l, d| take_process_locks(&w1, &c1, l, d),
            |staged| {
                assert!(prog1.join("player").is_dir(), "legacy must remain until publish succeeds");
                published_dir = Some(staged.to_path_buf());
                Ok(())
            },
        )
        .unwrap()
        .expect("expected migration");
        assert_eq!(published_dir.as_deref(), Some(dest.as_path()));
        assert_eq!(dest, data1.join("player"));
        assert!(files >= 2);
        assert!(!prog1.join("player").exists());
        assert!(!data1.join(PLAYER_MIGRATING).exists());
        assert!(dest.join(".git").is_dir());
        assert_eq!(
            fs::read_to_string(dest.join("modules").join("MenuWheel.lua")).unwrap(),
            "local M = WC.Module('MenuWheel')\n"
        );

        // Parent still holds WATCHER_LOCK: child process now sees Ready with no migration needed.
        run_child("expect-ready");
        drop(watcher_lock);

        // 2. Restart handoff: while another thread holds COMPANION_LOCK, migration refuses;
        //    once that holder releases COMPANION_LOCK and the new owner acquires it on this
        //    thread (as after lifecycle::hold), migration succeeds re-entrantly.
        let w2 = format!("WowCompanionTestWatcher2_{pid}");
        let c2 = format!("WowCompanionTestCompanion2_{pid}");
        let data2 = root.join("case2-data");
        let prog2 = root.join("case2-prog");
        fs::create_dir_all(&data2).unwrap();
        seed_legacy_player(&prog2);

        let (old_tx, old_rx) = mpsc::channel();
        let (exit_tx, exit_rx) = mpsc::channel();
        let c2_old = c2.clone();
        let old_companion = thread::spawn(move || {
            let _lock = platform::take_lock(&c2_old, Duration::ZERO, || Ok(())).unwrap();
            old_tx.send(()).unwrap();
            exit_rx.recv().unwrap();
        });
        old_rx.recv().unwrap();

        let err = migrate_legacy_in(
            &data2,
            DataHomeSource::Default,
            Some(&prog2),
            |l, d| take_process_locks(&w2, &c2, l, d),
            |_| Ok(()),
        )
        .unwrap_err();
        assert!(err.to_string().contains("companion"), "{err}");
        assert!(prog2.join("player").is_dir());

        exit_tx.send(()).unwrap();
        old_companion.join().unwrap();

        let _new_companion_lock = platform::take_lock(&c2, Duration::ZERO, || Ok(())).unwrap();
        let (_, handoff_migrated) = migrate_legacy_in(
            &data2,
            DataHomeSource::Default,
            Some(&prog2),
            |l, d| take_process_locks(&w2, &c2, l, d),
            |_| Ok(()),
        )
        .unwrap()
        .expect("expected migration after handoff");
        assert!(handoff_migrated >= 2);
        assert!(!prog2.join("player").exists());
        drop(_new_companion_lock);

        // 3. Split-brain refuses without modifying either folder; DataHomeSource::Env ignores legacy;
        //    move_home_in refuses split-brain before creating or copying into a new destination.
        fs::create_dir_all(prog2.join("player")).unwrap();
        fs::write(prog2.join("player").join("extra.txt"), "conflict").unwrap();
        assert!(
            migrate_legacy_in(
                &data2,
                DataHomeSource::Default,
                Some(&prog2),
                |l, d| take_process_locks(&w2, &c2, l, d),
                |_| Ok(()),
            )
            .is_err()
        );
        assert!(prog2.join("player").join("extra.txt").is_file());
        assert!(data2.join("player").join("modules").join("MenuWheel.lua").is_file());

        let new_dest = root.join("case3-new-dest");
        assert!(move_home_in(&data2, &data2, &prog2, Some(&new_dest)).is_err());
        assert!(!new_dest.exists(), "split-brain refusal must not leave a partial copy in dest");

        let env_res = migrate_legacy_in(
            &data2,
            DataHomeSource::Env,
            Some(&prog2),
            |_, _| -> io::Result<()> { panic!("env override must not lock or migrate legacy player/") },
            |_| panic!("env override must not publish"),
        )
        .unwrap();
        assert_eq!(env_res, None);

        let _ = remove_tree(&root);
    }

    const MODULES_CHILD_ENV: &str = "WC_TEST_MODULES_REGENERATE_CHILD";

    #[test]
    #[ignore = "run in isolation by modules_regenerate_refuses_unmigrated_and_split_brain_then_publishes_menu_wheel"]
    fn modules_regenerate_child() {
        if std::env::var_os(MODULES_CHILD_ENV).is_none() {
            return;
        }
        let addons = PathBuf::from(std::env::var_os("WC_TEST_ADDONS").unwrap());
        let repo_out = wow_companion_settings::home()
            .join("addon")
            .join(crate::context::AGENT)
            .join("Modules.lua");
        let installed_out = addons.join(crate::context::AGENT).join("Modules.lua");

        // 1. Unmigrated legacy player/: data::dir() and modules::regenerate refuse without migrating
        //    behind Modules.lua's back and preserve existing Modules.lua files untouched.
        let err = crate::modules::regenerate(Some(&addons), 7).unwrap_err();
        assert!(err.to_string().contains("legacy player data"), "{err}");
        assert!(wow_companion_settings::home().join("player").is_dir());
        assert!(!path().unwrap().exists());
        assert_eq!(fs::read_to_string(&repo_out).unwrap(), "-- existing repo modules\n");
        assert_eq!(fs::read_to_string(&installed_out).unwrap(), "-- existing installed modules\n");

        // 2. Split-brain (both active and legacy player/ exist): refuses and preserves Modules.lua.
        let active_modules = path().unwrap().join("modules");
        fs::create_dir_all(&active_modules).unwrap();
        fs::write(active_modules.join("MenuWheel.lua"), "local M = WC.Module('MenuWheel')\n").unwrap();
        let err = crate::modules::regenerate(Some(&addons), 7).unwrap_err();
        assert!(err.to_string().contains("both"), "{err}");
        assert_eq!(fs::read_to_string(&repo_out).unwrap(), "-- existing repo modules\n");
        assert_eq!(fs::read_to_string(&installed_out).unwrap(), "-- existing installed modules\n");

        // 3. Once legacy player/ is gone, real modules::regenerate publishes MenuWheel to both files.
        remove_tree(&wow_companion_settings::home().join("player")).unwrap();
        crate::modules::regenerate(Some(&addons), 7).unwrap();
        for out in [&repo_out, &installed_out] {
            let text = fs::read_to_string(out).unwrap();
            assert!(text.contains("rev = 7"), "{text}");
            assert!(text.contains("[\"MenuWheel\"]"), "{text}");
            assert!(text.contains("WC.Module('MenuWheel')"), "{text}");
        }
    }

    #[test]
    fn modules_regenerate_refuses_unmigrated_and_split_brain_then_publishes_menu_wheel() {
        let root = std::env::temp_dir().join(format!("wc-modules-regen-{}", std::process::id()));
        let _ = remove_tree(&root);
        let program = root.join("program");
        let local = root.join("local");
        let addons = root.join("addons");
        fs::create_dir_all(program.join("addon").join("WowCompanion")).unwrap();
        fs::create_dir_all(program.join("addon").join(crate::context::AGENT)).unwrap();
        fs::create_dir_all(program.join("agent")).unwrap();
        fs::write(program.join("agent").join("rules.md"), "# rules\n").unwrap();
        fs::create_dir_all(program.join("player").join("modules")).unwrap();
        fs::write(
            program.join("player").join("modules").join("MenuWheel.lua"),
            "local M = WC.Module('MenuWheel')\n",
        )
        .unwrap();

        fs::create_dir_all(addons.join(crate::context::AGENT)).unwrap();
        fs::write(
            program.join("addon").join(crate::context::AGENT).join("Modules.lua"),
            "-- existing repo modules\n",
        )
        .unwrap();
        fs::write(
            addons.join(crate::context::AGENT).join("Modules.lua"),
            "-- existing installed modules\n",
        )
        .unwrap();

        let out = Command::new(std::env::current_exe().unwrap())
            .args([
                "--exact",
                "data::tests::modules_regenerate_child",
                "--ignored",
                "--nocapture",
                "--test-threads",
                "1",
            ])
            .env_remove(wow_companion_settings::DATA_DIR)
            .env(wow_companion_settings::SOURCE_EXE, program.join("wow-companion.exe"))
            .env("LOCALAPPDATA", &local)
            .env(MODULES_CHILD_ENV, "1")
            .env("WC_TEST_ADDONS", &addons)
            .output()
            .unwrap();
        let _ = remove_tree(&root);
        assert!(
            out.status.success(),
            "child failed:\nstdout:\n{}\nstderr:\n{}",
            String::from_utf8_lossy(&out.stdout),
            String::from_utf8_lossy(&out.stderr)
        );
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

        std::thread::scope(|scope| {
            let names_job = (!names.is_empty()).then(|| {
                let names = &names;
                scope.spawn(move || {
                    let mut args = vec!["grep", "-n", "-I", "-w", "-F"];
                    for name in names {
                        args.extend(["-e", name.as_str()]);
                    }
                    git_status(root, &args).unwrap()
                })
            });
            let tokens_job = (!export_tokens.is_empty()).then(|| {
                let export_tokens = &export_tokens;
                scope.spawn(move || {
                    let mut args = vec!["grep", "-n", "-I", "-F"];
                    for tok in export_tokens {
                        args.extend(["-e", tok.as_str()]);
                    }
                    git_status(root, &args).unwrap()
                })
            });
            if let Some(job) = names_job {
                let out = job.join().unwrap();
                let hits = String::from_utf8_lossy(&out.stdout);
                assert!(hits.is_empty(), "tracked files name the player's accounts or characters ({names:?}):\n{hits}");
            }
            if let Some(job) = tokens_job {
                let out = job.join().unwrap();
                let hits = String::from_utf8_lossy(&out.stdout);
                assert!(
                    hits.is_empty(),
                    "tracked files reproduce identifying lines from this PC's character export(s):\n{hits}"
                );
            }
        });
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
        let out = git_status(root, &["grep", "-n", "-I", "-i", "-w", "-P", pattern]).unwrap();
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
