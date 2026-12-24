//! A player's own extensions: programs that run beside the companion for as long as the
//! watcher does, kept in `player/extensions/<name>/` (the player's private data, never
//! released). Each folder with a `main.py` is started through the Python job launcher from that
//! folder, hidden and below normal priority, with `WOW_COMPANION_PARENT` set to the
//! watcher's pid: an extension exits by itself when that process is gone (a Quit, a
//! watcher moving to a new build). One that exits is started again, at most once a minute.
//! `extensions.txt` names the process each one runs in, so the next watcher starts it only
//! once the last watcher's is gone. Empty or missing folder: nothing runs.

use std::{fs, io, path::{Path, PathBuf}, time::{Duration, Instant}};
use wow_companion_settings::platform::Process;
use crate::lifecycle::Instance;

pub(crate) const PARENT: &str = "WOW_COMPANION_PARENT";

struct Extension {
    dir: PathBuf,
    process: Option<Instance>,
    started: Option<Instant>,
}

fn found(last_err: &mut String) -> Vec<PathBuf> {
    let folder = match crate::data::dir() {
        Ok(dir) => {
            last_err.clear();
            dir.join("extensions")
        }
        Err(err) => {
            let msg = err.to_string();
            if *last_err != msg {
                crate::logfile::failed(&format!("extensions: {msg}"));
                *last_err = msg;
            }
            return Vec::new();
        }
    };
    let Ok(entries) = fs::read_dir(folder) else { return Vec::new() };
    let mut out: Vec<PathBuf> = entries
        .flatten()
        .map(|entry| entry.path())
        .filter(|path| path.join("main.py").is_file())
        .collect();
    out.sort();
    out
}

fn spawn(dir: &Path) -> io::Result<Instance> {
    let mut command = std::process::Command::new("pythonw");
    command.arg(wow_companion_settings::home().join("tools/guard.py")).arg(dir.join("main.py")).current_dir(dir).env(PARENT, std::process::id().to_string());
    wow_companion_settings::platform::background(&mut command);
    let mut child = command.spawn()?;
    match Process::open(child.id()) {
        Some(process) => Ok(Instance::of(&process)),
        None => {
            child.kill()?;
            Err(io::Error::other("its process could not be named"))
        }
    }
}

fn recorded(record: &Path) -> io::Result<Vec<Extension>> {
    let text = match fs::read_to_string(record) {
        Err(err) if err.kind() == io::ErrorKind::NotFound => String::new(),
        result => result?,
    };
    Ok(text.lines().filter_map(|line| {
        let (process, dir) = line.split_once(' ')?;
        Some(Extension { dir: dir.into(), process: Some(Instance::parse(process)?), started: None })
    }).collect())
}

fn write(record: &Path, extensions: &[Extension]) -> io::Result<()> {
    let text: String = extensions.iter()
        .filter_map(|each| Some(format!("{} {}\n", each.process?, each.dir.display())))
        .collect();
    wow_companion_settings::replace_file(record, text)
}

/// Start each extension that is not running, and record it.
fn tend(found: Vec<PathBuf>, extensions: &mut Vec<Extension>, record: &Path, spawn: impl Fn(&Path) -> io::Result<Instance>) {
    for dir in found {
        if !extensions.iter().any(|known| known.dir == dir) {
            extensions.push(Extension { dir, process: None, started: None });
        }
    }
    let mut changed = false;
    for each in extensions.iter_mut() {
        if each.process.and_then(Instance::open).is_some()
            || !each.dir.join("main.py").is_file()
            || each.started.is_some_and(|at| at.elapsed() < Duration::from_secs(60))
        {
            continue;
        }
        each.started = Some(Instant::now());
        each.process = match spawn(&each.dir) {
            Ok(process) => Some(process),
            Err(err) => {
                crate::logfile::failed(&format!("extension {}: could not start ({err})", each.dir.display()));
                None
            }
        };
        changed = true;
    }
    if changed && let Err(err) = write(record, extensions) {
        crate::logfile::failed(&format!("extensions: {} could not be written ({err})", record.display()));
    }
}

/// Starts every extension found and keeps them running.
pub(crate) fn start() -> io::Result<()> {
    let record = wow_companion_settings::made_dir()?.join("extensions.txt");
    let mut extensions = recorded(&record)?;
    let mut last_err = String::new();
    crate::background::every(Duration::from_secs(5), move || tend(found(&mut last_err), &mut extensions, &record, spawn));
    Ok(())
}

#[cfg(all(test, windows))]
#[test]
fn the_next_watcher_waits_for_the_last_ones_extension_to_exit() {
    let root = tempfile::tempdir().unwrap();
    let record = root.path().join("extensions.txt");
    let dir = root.path().join("an extension");
    fs::create_dir(&dir).unwrap();
    fs::write(dir.join("main.py"), "").unwrap();
    let me = crate::lifecycle::this().unwrap();

    tend(vec![dir.clone()], &mut Vec::new(), &record, |_| Ok(me));
    let mut next = recorded(&record).unwrap();
    tend(vec![dir.clone()], &mut next, &record, |_| panic!("started beside the one still running"));

    let gone = Instance { started: me.started + 1, ..me };
    write(&record, &[Extension { dir: dir.clone(), process: Some(gone), started: None }]).unwrap();
    let mut next = recorded(&record).unwrap();
    tend(vec![dir], &mut next, &record, |_| Ok(me));
    assert_eq!(next.len(), 1);
    assert_eq!(recorded(&record).unwrap()[0].process, Some(me));
}
