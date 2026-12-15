//! An agent run on disk, so a request outlives the companion copy that started
//! it (docs/PLAN.md, 2026-11-12).
//!
//! Each engine starts with no pipes to this process: its prompt is
//! a file it reads as stdin, and its stream and its complaints go to files in
//! the job's folder, `runs\<job>\`. Its atomic run.json holds the current round's process identity, engine and prompt state. A new companion
//! can replay the stream with exactly the inputs the departing copy used.
//!
//! A round is followed until its process has exited and its file is read to the
//! end: the answer is delivered only then, as with the pipe before (a turn can
//! wake again after its first result, and that result stays the answer).
//!
//! Every round runs contained (platform::Contained, a Job Object): the agent and
//! everything it starts (its shells, its scratch Python) at most EACH_GB a process
//! and TOTAL_GB together, at below-normal priority. An allocation past a limit
//! fails in the process that asked, never the machine (the player, 2026-12-05:
//! never crash an application; an agent's Python grew to 16 GB and Windows killed
//! the desktop's compositor, the browser and Battle.net). A failed run is kept in
//! `runs\failed\` (the newest KEPT_FAILED), and failures.log says why.

use std::{
    fs::{self, File},
    io::{self, Read},
    path::PathBuf,
    process::Command,
    sync::Arc,
    thread,
    time::Duration,
};

use serde::{Deserialize, Serialize};
use crate::{conversation::Conversation, ledger::{disk, RunOwner}};
use wow_companion_settings::platform::{Contained, Process};

/// How often a quiet stream is looked at again.
const LOOK: Duration = Duration::from_millis(100);

/// One process of a run at most (tools/guard.py's PROCESS_GB, a Python tool's
/// own limit), so one runaway leaves the agent itself room.
pub(crate) const EACH_GB: u64 = 4;
/// A run's whole tree at most: the agent (about 2 GB in a long session) and the
/// largest tool it runs.
pub(crate) const TOTAL_GB: u64 = 6;
/// Failed runs kept in `runs\failed\`, the newest.
const KEPT_FAILED: usize = 20;

/// One round of an agent run: the `round`th process of job `job`'s request
/// (a request that runs out of steps carries on in a new round).
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Run {
    #[serde(skip)]
    pub(crate) job: u64,
    #[serde(skip)]
    pub(crate) dir: PathBuf,
    #[serde(skip)]
    recovered: bool,
    #[serde(skip)]
    backup: Option<disk::Snapshot>,
    pub(crate) slot: String,
    pub(crate) round: u32,
    pid: u32,
    owner: RunOwner,
    pub(crate) model: Option<String>,
    pub(crate) effort: Option<String>,
    pub(crate) engine: String,
    pub(crate) phase: Phase,
    /// the process's start time (platform::Process::started): a later process
    /// given the same id is not this one
    started: u64,
    /// the process, held from its start by the copy that started it, so how it
    /// ended can still be read once it is gone; a copy that takes over opens it
    #[serde(skip)]
    process: Option<Arc<Process>>,
    /// Named job and completion port lent into its first process.
    lent: (String, u64),
    /// The owned tree, opened again for a verified member on takeover.
    #[serde(skip)]
    tree: std::cell::RefCell<Option<Contained>>,
}

#[derive(Serialize, Deserialize)]
pub(crate) enum Phase {
    Thinking { then: String },
    Turn(Conversation),
}

impl Run {
    pub(crate) fn attempt(&self) -> Option<u32> {
        match self.owner {
            RunOwner::Request(attempt) => Some(attempt),
            RunOwner::Command => None,
        }
    }

    pub(crate) fn request(&self) -> Option<(u64, String, u32)> {
        Some((self.job, self.slot.clone(), self.attempt()?))
    }

    pub(crate) fn active(&self) -> bool {
        let Some(attempt) = self.attempt() else { return false };
        crate::ledger::leader(&self.slot) == Some((self.job, attempt))
    }

    pub(crate) fn recover(job: u64, slot: &str) -> io::Result<Self> {
        let mut run = Self::read(&folder(job)?)?;
        if run.slot != slot || !run.attempt().is_some_and(|attempt| crate::ledger::leader(slot) == Some((job, attempt))) {
            return Err(io::Error::other("run does not belong to this conversation"));
        }
        run.recovered = true;
        run.job = job;
        run.process = run.verified();
        if let Some(process) = run.process.as_ref().filter(|p| p.running()) {
            *run.tree.get_mut() = Contained::reclaim(process, &run.lent);
            if run.tree.get_mut().is_none() && process.running() {
                return Err(io::Error::other("could not reclaim the running agent's containment"));
            }
        }
        Ok(run)
    }

    pub(crate) fn published(&self) -> io::Result<bool> {
        let current = Self::read(&self.dir)?;
        Ok((self.owner, self.round, self.pid, self.started) == (current.owner, current.round, current.pid, current.started)
            && self.slot == current.slot && self.engine == current.engine)
    }

    fn verified(&self) -> Option<Arc<Process>> {
        self.process.clone().or_else(|| Process::open(self.pid).map(Arc::new))
            .filter(|p| p.started() == self.started)
    }

    pub(crate) fn cancel(&self) -> io::Result<()> {
        let Some(process) = self.verified() else { return Ok(()) };
        if let Some(tree) = self.tree.borrow().as_ref() { return tree.terminate() }
        if let Some(tree) = Contained::reclaim(&process, &self.lent) {
            tree.terminate()?;
        } else if process.running() {
            return Err(io::Error::other("cannot cancel without the agent's containment"));
        }
        Ok(())
    }

    #[cfg(test)]
    pub(crate) fn same_process(&self, other: &Self) -> bool {
        (self.pid, self.started) == (other.pid, other.started)
    }

    fn save(&self, dir: &std::path::Path) -> io::Result<()> {
        disk::write(&dir.join("run.json"), self)
    }

    fn read(dir: &std::path::Path) -> io::Result<Self> {
        let path = dir.join("run.json");
        let record = disk::read::<Self>(&path, None)?
            .ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, path.display().to_string()))?;
        let mut run = record.body;
        run.backup = record.backup;
        if run.pid == 0 || run.started == 0 || run.attempt() == Some(0)
            || !crate::conversation::catalogs().any(|engine| engine.cli == run.engine)
            || (run.attempt().is_some() && wow_companion_voice::Slot::conversation(&run.slot).map(|s| s.key()) != Some(&run.slot))
        {
            return Err(io::Error::new(io::ErrorKind::InvalidData, format!("{}: invalid run identity or engine", path.display())));
        }
        run.dir = dir.into();
        Ok(run)
    }
}

/// How a round's process ended.
#[derive(Clone, Copy, Debug, Default)]
pub(crate) struct Ending {
    /// its exit code, if it could be read
    pub(crate) exit: Option<u32>,
    /// allocations its tree's memory limits refused, as counted by the copies that followed it
    pub(crate) refused: u32,
}

/// How following a round ended.
pub(crate) enum Followed {
    /// its process exited and every line was read
    Ended(Ending),
    /// this copy is handing over: the run goes on, and the next copy follows it
    Left,
}

pub(crate) fn folder(job: u64) -> io::Result<PathBuf> {
    Ok(wow_companion_settings::made_dir()?.join("runs").join(job.to_string()))
}

/// A command never shares storage with the ledger or a concurrent invocation.
pub(crate) struct Workspace {
    pub id: u64,
    pub dir: PathBuf,
}

impl Workspace {
    pub fn reserve() -> io::Result<Self> {
        let root = wow_companion_settings::made_dir()?.join("commands");
        fs::create_dir_all(&root)?;
        loop {
            let id = crate::jobs::next_id();
            let dir = root.join(id.to_string());
            match fs::create_dir(&dir) {
                Ok(()) => return Ok(Self { id, dir }),
                Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
                Err(e) => return Err(e),
            }
        }
    }
}

impl Drop for Workspace {
    fn drop(&mut self) { let _ = fs::remove_dir_all(&self.dir); }
}

/// Start `agent` as round `round` of job `job`, detached and contained: `prompt`
/// as its stdin, its stream and complaints to files. It keeps a console of its
/// own, hidden, so the shells it starts open no window over the game.
pub(crate) fn start(dir: PathBuf, owner: RunOwner, job: u64, slot: &str, round: u32, engine: &str, model: Option<String>, effort: Option<String>, phase: Phase, agent: Command, prompt: &str) -> io::Result<Run> {
    let asked = dir.join(format!("round-{round}.prompt"));
    fs::write(&asked, prompt)?;
    let stdin = File::open(&asked)?;
    let stdout = File::create(dir.join(format!("round-{round}.jsonl")))?;
    let stderr = File::create(dir.join(format!("round-{round}.err")))?;
    // CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP on a hidden Win32 desktop
    // (`WowCompanionHidden`); the tree's priority is below normal so the game
    // keeps the CPU it wants, and neither the agent nor any descendant it spawns
    // (even with CREATE_NEW_CONSOLE / AllocConsole) can show a window or steal
    // focus from the game.
    let mut run = Run { dir: dir.clone(), recovered: false, backup: None, job, slot: slot.into(), round, engine: engine.into(), model, effort, phase,
        owner, pid: 0, started: 0, lent: Default::default(), process: None, tree: Default::default() };
    let (process, tree) = Contained::spawn_hidden(&agent, &stdin, &stdout, &stderr,
        0x0800_0000 | 0x0000_0200, EACH_GB << 30, TOTAL_GB << 30, |process, tree| {
            run.pid = process.pid;
            run.started = process.started();
            run.lent = tree.lent().clone();
            crate::ledger::with_owner(slot, job, |current| {
                if current != owner { return Err(io::Error::other("launch changed before publication")) }
                run.save(&dir)
            })
        })?;
    run.process = Some(Arc::new(process));
    *run.tree.get_mut() = Some(tree);
    Ok(run)
}

/// A directory without run.json is an unpublished launch. A failed read
/// cannot prove absence and must abort recovery before any job is retired.
pub(crate) fn inventory(local: &std::path::Path) -> io::Result<Vec<Run>> {
    let entries = match fs::read_dir(local.join("runs")) {
        Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(Vec::new()),
        other => other?,
    };
    let mut runs = Vec::new();
    for entry in entries {
        let entry = entry?;
        let Some(job) = entry.file_name().to_str().and_then(|name| name.parse::<u64>().ok()) else { continue };
        if !entry.file_type()?.is_dir() || job == 0 || entry.file_name() != job.to_string().as_str() {
            return Err(io::Error::other(format!("invalid run directory {}", entry.path().display())));
        }
        match Run::read(&entry.path()) {
            Ok(mut run) => {
                if let Some(backup) = &run.backup { backup.verify()?; }
                run.job = job;
                runs.push(run);
            }
            Err(err) if err.kind() == io::ErrorKind::NotFound => {}
            Err(err) => return Err(err),
        }
    }
    runs.sort_by_key(|run| run.job);
    Ok(runs)
}

#[cfg(test)]
pub(crate) fn left() -> Vec<Run> {
    inventory(&wow_companion_settings::dir().unwrap()).unwrap()
}

/// A round's stream as written.
pub(crate) fn transcript(run: &Run) -> io::Result<String> {
    fs::read_to_string(run.dir.join(format!("round-{}.jsonl", run.round)))
}

/// Copy job `job`'s folder (its rounds' streams and stderr) into `into`.
pub(crate) fn keep(dir: &std::path::Path, into: &std::path::Path) -> io::Result<()> {
    fs::create_dir_all(into)?;
    for entry in fs::read_dir(dir)?.flatten() {
        if entry.file_type()?.is_file() { fs::copy(entry.path(), into.join(entry.file_name()))?; }
    }
    Ok(())
}

/// The job's run is over (answered, failed or cancelled): its folder goes, and what
/// its agent wrote in the player's data is committed (src/data.rs). A job that never
/// started an agent (no run.json) wrote nothing.
pub(crate) fn finished(job: u64) {
    let Ok(dir) = folder(job) else { return };
    if let Ok(run) = Run::read(&dir) {
        crate::data::after_run(job, &run.slot, matches!(run.phase, Phase::Thinking { .. }));
    }
    let _ = fs::remove_dir_all(dir);
}

/// Job `job`'s run failed, `why`: said in failures.log, and its folder as it stands
/// (each round's prompt, stream and stderr) kept in `runs\failed\<job>\`, which
/// `finished` leaves. A thinking time that failed is kept before its turn goes on
/// in the same folder; the turn failing too adds its round.
pub(crate) fn failed(job: u64, slot: &str, why: &str) {
    let kept = wow_companion_settings::made_dir().map(|dir| dir.join("runs").join("failed")).and_then(|failed| {
        let into = failed.join(job.to_string());
        keep(&folder(job)?, &into)?;
        prune(&failed, KEPT_FAILED);
        Ok(into)
    });
    let kept = match kept {
        Ok(into) => format!("its files are in {}", into.display()),
        Err(err) => format!("its files could not be kept: {err}"),
    };
    crate::logfile::failed(&format!("agent run {job} [{slot}] failed: {why}; {kept}"));
}

/// Only the newest `kept` failed runs stay in `failed` (a job is its start in ms,
/// so the newest are the largest).
fn prune(failed: &std::path::Path, kept: usize) {
    let mut jobs: Vec<(u64, PathBuf)> = fs::read_dir(failed)
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|entry| Some((entry.file_name().to_str()?.parse().ok()?, entry.path())))
        .collect();
    jobs.sort_by_key(|(job, _)| std::cmp::Reverse(*job));
    for (_, old) in jobs.into_iter().skip(kept) {
        let _ = fs::remove_dir_all(old);
    }
}

/// What the round's process wrote to stderr.
pub(crate) fn complaints(run: &Run) -> String {
    fs::read_to_string(run.dir.join(format!("round-{}.err", run.round))).unwrap_or_default()
}

/// A cancelled or interrupted round may still be running when the old
/// companion exits. Independent command-line runs have no ledger entry.
pub(crate) fn reconcile(runs: Vec<Run>) -> io::Result<()> {
    for run in runs {
        match run.owner {
            RunOwner::Command if run.verified().is_some_and(|p| p.running()) => continue,
            RunOwner::Request(_) if run.active() => {
                if let Some(backup) = &run.backup {
                    backup.save()?;
                    run.save(&run.dir)?;
                }
            }
            _ => {
                run.cancel()?;
                finished(run.job);
            }
        }
    }
    Ok(())
}

/// A panic may have unwound the original handles. Never erase a published
/// identity until the tree is stopped or known to have exited.
pub(crate) fn stop(job: u64) -> io::Result<()> {
    match Run::read(&folder(job)?) {
        Ok(run) => run.cancel(),
        Err(err) if err.kind() == io::ErrorKind::NotFound => Ok(()),
        Err(err) => Err(err),
    }
}

/// Hand each line of the round's stream to `line`, from the first, as it is
/// written, until the process has exited and the file is read to its end, or
/// `leave()` says this copy is handing over.
pub(crate) fn follow(run: &Run, leave: impl Fn() -> bool, line: impl FnMut(Output)) -> io::Result<Followed> {
    let process = run.verified();
    // each refusal is counted as it comes and kept beside the stream, so the
    // copy a handover leaves it to counts on from there
    let kept = run.dir.join(format!("round-{}.refused", run.round));
    let before: u32 = fs::read_to_string(&kept).ok().and_then(|text| text.trim().parse().ok()).unwrap_or(0);
    let refused = std::cell::Cell::new(before);
    let count = || {
        let now = before + run.tree.borrow().as_ref().map_or(0, |tree| tree.memory_refused());
        if now != refused.get() {
            refused.set(now);
            let _ = wow_companion_settings::replace_file(&kept, now.to_string().as_bytes());
        }
    };
    let alive = || {
        count();
        let running = process.as_ref().is_some_and(|p| p.running());
        if !running {
            // Release the last job handle before draining any descendant's output.
            run.tree.take();
        }
        running
    };
    Ok(match follow_file(&run.dir.join(format!("round-{}.jsonl", run.round)), run.recovered, alive, leave, line)? {
        Followed::Ended(_) => {
            Followed::Ended(Ending { exit: process.and_then(|process| process.exit_code()), refused: refused.get() })
        }
        left => left,
    })
}

/// A flush makes all facts read so far visible. Replayed records share one flush.
pub(crate) enum Output<'a> {
    Poll,
    Line(&'a str),
    Flush,
}

fn follow_file(path: &std::path::Path, recover: bool, mut alive: impl FnMut() -> bool, leave: impl Fn() -> bool, mut emit: impl FnMut(Output)) -> io::Result<Followed> {
    let mut file = File::open(path)?;
    let mut replay = if recover { file.metadata()?.len() } else { 0 };
    let mut pending = Vec::new();
    let mut decoded = Ok(());
    let mut chunk = [0u8; 64 * 1024];
    loop {
        if leave() {
            return Ok(Followed::Left);
        }
        if replay == 0 { emit(Output::Poll); }
        // looked at before reading: an exit seen here means everything it wrote
        // is in the file, so a read that comes back empty after it is the end
        let writing = alive();
        let limit = if replay > 0 { replay.min(chunk.len() as u64) as usize } else { chunk.len() };
        let read = file.read(&mut chunk[..limit])?;
        if read > 0 {
            for part in chunk[..read].split_inclusive(|&b| b == b'\n') {
                pending.extend_from_slice(part);
                if part.ends_with(b"\n") {
                    decoded = decoded.and_then(|()| std::str::from_utf8(&pending).map(|s| emit(Output::Line(s.trim_end()))));
                    pending.clear();
                    if replay == 0 { emit(Output::Flush); }
                }
            }
            if replay > 0 {
                replay -= read as u64;
                if replay == 0 { emit(Output::Flush); }
            }
            continue;
        }
        if !writing {
            if !pending.is_empty() {
                decoded = decoded.and_then(|()| std::str::from_utf8(&pending).map(|s| emit(Output::Line(s.trim_end()))));
                emit(Output::Flush);
            }
            // Retain ownership until the process exits even if its stream was invalid.
            decoded.map_err(io::Error::other)?;
            return Ok(Followed::Ended(Ending::default()));
        }
        thread::sleep(LOOK);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write as _;

    fn scratch(name: &str) -> PathBuf {
        let path = std::env::temp_dir().join(format!("wc-runs-{name}-{}.jsonl", std::process::id()));
        let _ = fs::remove_file(&path);
        path
    }

    #[test]
    fn unreadable_inventory_is_not_an_empty_inventory() {
        let root = scratch("inventory");
        fs::create_dir_all(&root).unwrap();
        assert!(inventory(&root).unwrap().is_empty());
        let runs = root.join("runs");
        fs::write(&runs, "file").unwrap();
        assert!(inventory(&root).is_err());
        fs::remove_file(&runs).unwrap();
        let dir = runs.join("42");
        fs::create_dir_all(&dir).unwrap();
        assert!(inventory(&root).unwrap().is_empty());
        for bytes in ["{", r#"{"v":99}"#, "{}"] {
            fs::write(dir.join("run.json"), bytes).unwrap();
            assert!(inventory(&root).is_err());
        }
        let path = dir.join("run.json");
        fs::write(&path, r#"{"slot":"","round":0,"pid":1,"owner":{"Request":1},"engine":"claude",
            "phase":{"Turn":{}},"started":1,"lent":["test",1]}"#).unwrap();
        let run = inventory(&root).unwrap().pop().unwrap();
        assert!(run.backup.is_some());
        run.save(&dir).unwrap();
        assert_eq!(serde_json::from_slice::<serde_json::Value>(&fs::read(&path).unwrap()).unwrap()["v"], 1);
        assert!(run.published().unwrap());
        let mut next = Run::read(&dir).unwrap();
        next.owner = RunOwner::Request(2);
        next.save(&dir).unwrap();
        assert!(!run.published().unwrap());
        fs::remove_dir_all(root).unwrap();
    }

    /// An ended process: every whole line, then the last one without its
    /// newline, in order, and the follow ends.
    #[test]
    fn an_ended_runs_every_line_is_read_its_last_unfinished_too() {
        let path = scratch("ended");
        fs::write(&path, "{\"a\":1}\r\n{\"b\":2}\n{\"c\":3}").unwrap();
        let mut lines = Vec::new();
        let followed = follow_file(&path, false, || false, || false, |event| if let Output::Line(line) = event { lines.push(line.to_string()) }).unwrap();
        assert!(matches!(followed, Followed::Ended(_)));
        assert_eq!(lines, ["{\"a\":1}", "{\"b\":2}", "{\"c\":3}"]);
        let _ = fs::remove_file(path);
    }

    /// A line written in two parts while the process runs is handed over once,
    /// whole; what is written before the process is seen gone is read too.
    #[test]
    fn a_line_written_in_parts_is_handed_over_whole_once() {
        let path = scratch("parts");
        fs::write(&path, "").unwrap();
        let writer = {
            let path = path.clone();
            thread::spawn(move || {
                let mut file = fs::OpenOptions::new().append(true).open(&path).unwrap();
                for part in ["{\"type\":", "\"system\"}\n", "{\"type\":\"result\"}\n"] {
                    file.write_all(part.as_bytes()).unwrap();
                    file.flush().unwrap();
                    thread::sleep(Duration::from_millis(150));
                }
            })
        };
        let mut lines = Vec::new();
        let followed = follow_file(&path, false, || !writer.is_finished(), || false, |event| if let Output::Line(line) = event { lines.push(line.to_string()) }).unwrap();
        assert!(matches!(followed, Followed::Ended(_)));
        assert_eq!(lines, ["{\"type\":\"system\"}", "{\"type\":\"result\"}"]);
        let _ = fs::remove_file(path);
    }

    /// Only the newest failed runs are kept: the largest job numbers, whatever
    /// order they were written in; anything not a job is left.
    #[test]
    fn only_the_newest_failed_runs_are_kept() {
        let failed = std::env::temp_dir().join(format!("wc-runs-failed-{}", std::process::id()));
        let _ = fs::remove_dir_all(&failed);
        for job in ["30", "10", "40", "20", "notes"] {
            fs::create_dir_all(failed.join(job)).unwrap();
            fs::write(failed.join(job).join("round-0.err"), "").unwrap();
        }
        prune(&failed, 2);
        let mut left: Vec<String> = fs::read_dir(&failed).unwrap().map(|entry| entry.unwrap().file_name().to_string_lossy().to_string()).collect();
        left.sort();
        assert_eq!(left, ["30", "40", "notes"]);
        fs::remove_dir_all(failed).unwrap();
    }

    /// A copy handing over leaves the run to the next one.
    #[test]
    fn a_copy_leaving_stops_following() {
        let path = scratch("leave");
        fs::write(&path, "{}\n").unwrap();
        let followed = follow_file(&path, false, || true, || true, |_| panic!("nothing is read once leaving")).unwrap();
        assert!(matches!(followed, Followed::Left));
        let _ = fs::remove_file(path);
    }

    #[test]
    fn takeover_replays_an_incomplete_utf8_line_once_after_exit() {
        let path = scratch("split");
        fs::write(&path, b"first\npart \xc3").unwrap();
        let read = std::cell::Cell::new(false);
        let mut lines = Vec::new();
        let left = follow_file(&path, false, || true, || read.get(), |event| if let Output::Line(line) = event {
            lines.push(line.to_string());
            read.set(true);
        }).unwrap();
        assert!(matches!(left, Followed::Left));
        assert_eq!(lines, ["first"]);
        fs::OpenOptions::new().append(true).open(&path).unwrap().write_all(b"\xa9\n").unwrap();
        lines.clear();
        let done = follow_file(&path, false, || false, || false, |event| if let Output::Line(line) = event { lines.push(line.to_string()) }).unwrap();
        assert!(matches!(done, Followed::Ended(_)));
        assert_eq!(lines, ["first", "part \u{e9}"]);
        fs::remove_file(path).unwrap();
    }

    #[test]
    fn recovery_folds_only_complete_records_before_the_initial_boundary() {
        let path = scratch("fold");
        fs::write(&path, b"one\ntwo\nthree \xc3").unwrap();
        let mut seen = Vec::new();
        let mut flushes = Vec::new();
        let mut append = true;
        follow_file(&path, true, || {
            if append {
                fs::OpenOptions::new().append(true).open(&path).unwrap().write_all(b"\xa9\nfour").unwrap();
                append = false;
            }
            false
        }, || false, |event| match event {
            Output::Poll => {}
            Output::Line(s) => seen.push(s.to_owned()),
            Output::Flush => flushes.push(seen.len()),
        }).unwrap();
        assert_eq!(seen, ["one", "two", "three é", "four"]);
        assert_eq!(flushes, [2, 3, 4]);
        fs::remove_file(path).unwrap();
    }

    #[cfg(windows)]
    #[test]
    fn descendants_survive_handover_only_while_the_root_lives() {
        for reclaim in [false, true] {
            let signal = scratch("release");
            let output = scratch("descendant");
            let input = File::open("NUL").unwrap();
            let out = File::create(&output).unwrap();
            let mut command = Command::new("python");
            command.args(["-I", "-c", r#"
import os, subprocess, sys, time
p = subprocess.Popen([sys.executable, "-I", "-c", "import time; time.sleep(10)"])
print(p.pid, flush=True)
for _ in range(500):
    if os.path.exists(sys.argv[1]): break
    time.sleep(.01)
"#]).arg(&signal);
            let (root, tree) = Contained::spawn_hidden(&command, &input, &out, &out, 0x0800_0000,
                EACH_GB << 30, TOTAL_GB << 30, |_, _| Ok(())).unwrap();
            let lent = tree.lent().clone();
            drop((tree, out));
            let deadline = std::time::Instant::now() + Duration::from_secs(4);
            let child = loop {
                if let Some(p) = fs::read_to_string(&output).unwrap().trim().parse().ok().and_then(Process::open) { break p }
                assert!(root.running() && std::time::Instant::now() < deadline);
                thread::sleep(Duration::from_millis(10));
            };
            let mut follower = reclaim.then(|| Contained::reclaim(&root, &lent).unwrap());
            assert!(child.running());
            fs::write(&signal, "").unwrap();
            for process in [&root, &child] {
                while process.running() {
                    assert!(std::time::Instant::now() < deadline);
                    thread::sleep(Duration::from_millis(10));
                }
                if process.pid == root.pid { follower.take(); }
            }
            assert_eq!(root.exit_code(), Some(0));
            fs::remove_file(signal).unwrap();
            fs::remove_file(output).unwrap();
        }
    }

    #[cfg(windows)]
    #[test]
    fn publication_failure_and_reused_pid_cannot_run_or_kill_the_wrong_child() {
        let marker = scratch("publication");
        let mut command = Command::new("cmd.exe");
        command.args(["/d", "/c", "echo started"]);
        let input = File::open("NUL").unwrap();
        let output = File::create(&marker).unwrap();
        let failed = Contained::spawn_hidden(&command, &input, &output, &output, 0x0800_0000,
            EACH_GB << 30, TOTAL_GB << 30, |_, _| Err(io::Error::other("publication refused")));
        assert_eq!(failed.err().unwrap().to_string(), "publication refused");
        assert_eq!(fs::metadata(&marker).unwrap().len(), 0);

        let mut command = Command::new("node");
        command.args(["-e", "setTimeout(()=>{},5000)"]);
        let (process, tree) = Contained::spawn_hidden(&command, &input, &output, &output, 0x0800_0000,
            EACH_GB << 30, TOTAL_GB << 30, |_, _| Ok(())).unwrap();
        let mut run = Run { dir: Default::default(), recovered: false, backup: None, job: 1, slot: String::new(), round: 0, engine: "claude".into(), model: None, effort: None,
            owner: RunOwner::Request(1), phase: Phase::Turn(Conversation::default()), pid: process.pid, started: process.started() + 1,
            process: None, lent: tree.lent().clone(), tree: Default::default() };
        drop(tree);
        run.cancel().unwrap();
        assert!(process.running());
        run.started = process.started();
        run.cancel().unwrap();
        let deadline = std::time::Instant::now() + Duration::from_secs(1);
        while process.running() && std::time::Instant::now() < deadline { thread::yield_now(); }
        assert!(!process.running());
        drop(output);
        fs::remove_file(marker).unwrap();
    }
}
