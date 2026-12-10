//! An agent run on disk, so a request outlives the companion copy that started
//! it (docs/PLAN.md, 2026-11-12).
//!
//! The agent (`claude -p`) starts with no pipes to this process: its prompt is
//! a file it reads as stdin, and its stream and its complaints go to files in
//! the job's folder, `runs\<job>\`. `run.json` there says which conversation it
//! is for and which process is writing the newest round. Any copy of the
//! companion can follow the stream to its answer: the one that started it, the
//! one a restart hands over to, or the one started after a crash. A restart
//! therefore never waits for an agent, and a reply is never lost with the copy
//! that asked for it.
//!
//! A round is followed until its process has exited and its file is read to the
//! end: the answer is delivered only then, as with the pipe before (a turn can
//! wake again after its first result, and that result stays the answer).
//!
//! A request waiting behind another in its conversation keeps its words here
//! too (`queued.json`), so the copy that takes over queues it again.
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

use serde_json::{json, Value};
use wow_companion_settings::platform::{Contained, Process};

/// How often a quiet stream is looked at again.
const LOOK: Duration = Duration::from_millis(100);

/// One process of a run at most (tools/guard.py's PROCESS_GB, a Python tool's
/// own limit), so one runaway leaves the agent itself room.
const EACH_GB: u64 = 4;
/// A run's whole tree at most: the agent (about 2 GB in a long session) and the
/// largest tool it runs.
const TOTAL_GB: u64 = 6;
/// Failed runs kept in `runs\failed\`, the newest.
const KEPT_FAILED: usize = 20;

/// One round of an agent run: the `round`th process of job `job`'s request
/// (a request that runs out of steps carries on in a new round).
#[derive(Clone)]
pub(crate) struct Run {
    pub(crate) job: u64,
    pub(crate) slot: String,
    pub(crate) round: u32,
    pub(crate) pid: u32,
    /// the conversation's thinking time (agent.rs `start_thinking`), not its turn
    pub(crate) thinking: bool,
    /// the process's start time (platform::Process::started): a later process
    /// given the same id is not this one
    started: u64,
    /// the process, held from its start by the copy that started it, so how it
    /// ended can still be read once it is gone; a copy that takes over opens it
    process: Option<Arc<Process>>,
    /// its tree's port as lent into the process (platform::Contained::lent)
    lent: u64,
    /// its tree, held by the copy that started it; a copy that takes over takes
    /// its port back
    tree: Option<Arc<Contained>>,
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

fn stream(job: u64, round: u32) -> io::Result<PathBuf> {
    Ok(folder(job)?.join(format!("round-{round}.jsonl")))
}

/// Start `agent` as round `round` of job `job`, detached and contained: `prompt`
/// as its stdin, its stream and complaints to files. It keeps a console of its
/// own, hidden, so the shells it starts open no window over the game.
pub(crate) fn start(job: u64, slot: &str, round: u32, thinking: bool, mut agent: Command, prompt: &str) -> io::Result<Run> {
    agent.env(wow_companion_settings::AGENT_SLOT, slot);
    let dir = folder(job)?;
    fs::create_dir_all(&dir)?;
    let asked = dir.join(format!("round-{round}.prompt"));
    fs::write(&asked, prompt)?;
    let stdin = File::open(&asked)?;
    let stdout = File::create(stream(job, round)?)?;
    let stderr = File::create(dir.join(format!("round-{round}.err")))?;
    // CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP on a hidden Win32 desktop
    // (`WowCompanionHidden`); the tree's priority is below normal so the game
    // keeps the CPU it wants, and neither the agent nor any descendant it spawns
    // (even with CREATE_NEW_CONSOLE / AllocConsole) can show a window or steal
    // focus from the game.
    let (pid, tree) = Contained::spawn_hidden(&agent, &stdin, &stdout, &stderr, 0x0800_0000 | 0x0000_0200, EACH_GB << 30, TOTAL_GB << 30)?;
    // the process was just made: if it is gone already, started is 0 and the
    // follower finds it ended, which it is
    let process = Process::open(pid).map(Arc::new);
    let started = process.as_ref().map(|process| process.started()).unwrap_or_default();
    let lent = tree.lent();
    let run = Run { job, slot: slot.to_string(), round, pid, thinking, started, process, lent, tree: Some(Arc::new(tree)) };
    let record = json!({ "slot": slot, "round": round, "pid": pid, "thinking": thinking, "started": started.to_string(), "lent": lent });
    fs::write(dir.join("run.json"), record.to_string())?;
    // it was waiting in its conversation's queue; now it runs
    let _ = fs::remove_file(dir.join("queued.json"));
    Ok(run)
}

/// Job `job` waits behind another request in conversation `slot`: its words,
/// kept for a companion that takes over.
pub(crate) fn queue(job: u64, slot: &str, from: crate::jobs::Sender, text: &str) {
    let written = folder(job).and_then(|dir| {
        fs::create_dir_all(&dir)?;
        fs::write(dir.join("queued.json"), json!({ "slot": slot, "from": from.name(), "text": text }).to_string())
    });
    if let Err(err) = written {
        eprintln!("  the queued request's words could not be kept for a restart: {err}");
    }
}

/// Every request a companion left waiting in a queue: job, conversation, sender, words.
pub(crate) fn queued() -> Vec<(u64, String, crate::jobs::Sender, String)> {
    let Ok(dir) = wow_companion_settings::made_dir().map(|dir| dir.join("runs")) else { return Vec::new() };
    let mut found = Vec::new();
    for entry in fs::read_dir(dir).into_iter().flatten().flatten() {
        let Some(job) = entry.file_name().to_str().and_then(|name| name.parse::<u64>().ok()) else { continue };
        let Ok(text) = fs::read_to_string(entry.path().join("queued.json")) else { continue };
        let Ok(record) = serde_json::from_str::<Value>(&text) else { continue };
        let field = |key: &str| record.get(key).and_then(Value::as_str).unwrap_or_default().to_string();
        let Some(from) = crate::jobs::Sender::named(&field("from")) else { continue };
        found.push((job, field("slot"), from, field("text")));
    }
    found.sort_by_key(|(job, ..)| *job);
    found
}

/// Every run a companion left going: its newest round, whether its agent still
/// runs or has finished.
pub(crate) fn left() -> Vec<Run> {
    let Ok(dir) = wow_companion_settings::made_dir().map(|dir| dir.join("runs")) else { return Vec::new() };
    let mut found = Vec::new();
    for entry in fs::read_dir(dir).into_iter().flatten().flatten() {
        let Some(job) = entry.file_name().to_str().and_then(|name| name.parse::<u64>().ok()) else { continue };
        let Ok(text) = fs::read_to_string(entry.path().join("run.json")) else { continue };
        let Ok(record) = serde_json::from_str::<Value>(&text) else { continue };
        let number = |key: &str| record.get(key).and_then(Value::as_u64);
        let (Some(round), Some(pid)) = (number("round"), number("pid")) else { continue };
        let started = record.get("started").and_then(Value::as_str).and_then(|text| text.parse().ok()).unwrap_or_default();
        let slot = record.get("slot").and_then(Value::as_str).unwrap_or_default().to_string();
        let thinking = record.get("thinking").and_then(Value::as_bool).unwrap_or_default();
        let lent = number("lent").unwrap_or_default();
        found.push(Run { job, slot, round: round as u32, pid: pid as u32, thinking, started, process: None, lent, tree: None });
    }
    found.sort_by_key(|run| run.job);
    found
}

/// Job `job`'s request as its conversation is given it once its thinking time is over,
/// kept beside the thinking round for a companion that takes over.
pub(crate) fn then(job: u64, said: &str) -> io::Result<()> {
    let dir = folder(job)?;
    fs::create_dir_all(&dir)?;
    fs::write(dir.join("then.prompt"), said)
}

/// What `then` kept for job `job`.
pub(crate) fn after_thinking(job: u64) -> io::Result<String> {
    fs::read_to_string(folder(job)?.join("then.prompt"))
}

/// A round's stream as written.
pub(crate) fn transcript(run: &Run) -> io::Result<String> {
    fs::read_to_string(stream(run.job, run.round)?)
}

/// Copy job `job`'s folder (its rounds' streams and stderr) into `into`.
pub(crate) fn keep(job: u64, into: &std::path::Path) -> io::Result<()> {
    fs::create_dir_all(into)?;
    for entry in fs::read_dir(folder(job)?)?.flatten() {
        fs::copy(entry.path(), into.join(entry.file_name()))?;
    }
    Ok(())
}

/// The job's run is over (answered, failed or cancelled): its folder goes, and what
/// its agent wrote in the player's data is committed (src/data.rs). A job that never
/// started an agent (no run.json) wrote nothing.
pub(crate) fn finished(job: u64) {
    let Ok(dir) = folder(job) else { return };
    if let Some(record) = fs::read_to_string(dir.join("run.json")).ok().and_then(|text| serde_json::from_str::<Value>(&text).ok()) {
        let slot = record.get("slot").and_then(Value::as_str).unwrap_or_default();
        crate::data::after_run(job, slot, record.get("thinking").and_then(Value::as_bool).unwrap_or_default());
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
        keep(job, &into)?;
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
    folder(run.job).and_then(|dir| fs::read_to_string(dir.join(format!("round-{}.err", run.round)))).unwrap_or_default()
}

/// Whether the round's process still runs.
pub(crate) fn alive(run: &Run) -> bool {
    running(Process::open(run.pid).as_ref(), run)
}

/// Whether the round's process still runs (and is the one that started it).
fn running(process: Option<&Process>, run: &Run) -> bool {
    process.is_some_and(|process| process.started() == run.started && process.running())
}

/// Hand each line of the round's stream to `line`, from the first, as it is
/// written, until the process has exited and the file is read to its end, or
/// `leave()` says this copy is handing over.
pub(crate) fn follow(run: &Run, leave: impl Fn() -> bool, line: impl FnMut(&str)) -> io::Result<Followed> {
    let process = run.process.clone().or_else(|| Process::open(run.pid).map(Arc::new));
    let process = process.filter(|process| process.started() == run.started);
    // the port is taken back only from the process it was lent to
    let tree = run.tree.clone().or_else(|| {
        process.as_ref()?;
        Contained::reclaim(run.pid, run.lent).map(Arc::new)
    });
    // each refusal is counted as it comes and kept beside the stream, so the
    // copy a handover leaves it to counts on from there
    let kept = folder(run.job)?.join(format!("round-{}.refused", run.round));
    let before: u32 = fs::read_to_string(&kept).ok().and_then(|text| text.trim().parse().ok()).unwrap_or(0);
    let refused = std::cell::Cell::new(before);
    let count = || {
        let now = before + tree.as_ref().map_or(0, |tree| tree.memory_refused());
        if now != refused.get() {
            refused.set(now);
            let _ = fs::write(&kept, now.to_string());
        }
    };
    let alive = || {
        count();
        running(process.as_deref(), run)
    };
    Ok(match follow_file(&stream(run.job, run.round)?, alive, leave, line)? {
        Followed::Ended(_) => {
            count();
            Followed::Ended(Ending { exit: process.and_then(|process| process.exit_code()), refused: refused.get() })
        }
        left => left,
    })
}

/// `follow` over the file at `path`, written by a process `alive()` says runs.
fn follow_file(path: &std::path::Path, mut alive: impl FnMut() -> bool, leave: impl Fn() -> bool, mut line: impl FnMut(&str)) -> io::Result<Followed> {
    let mut file = File::open(path)?;
    let mut pending: Vec<u8> = Vec::new();
    let mut chunk = [0u8; 64 * 1024];
    loop {
        if leave() {
            return Ok(Followed::Left);
        }
        // looked at before reading: an exit seen here means everything it wrote
        // is in the file, so a read that comes back empty after it is the end
        let writing = alive();
        let read = file.read(&mut chunk)?;
        if read > 0 {
            pending.extend_from_slice(&chunk[..read]);
            while let Some(end) = pending.iter().position(|byte| *byte == b'\n') {
                let whole: Vec<u8> = pending.drain(..=end).collect();
                line(String::from_utf8_lossy(&whole).trim_end());
            }
            continue;
        }
        if !writing {
            if !pending.is_empty() {
                line(String::from_utf8_lossy(&pending).trim_end());
            }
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

    /// An ended process: every whole line, then the last one without its
    /// newline, in order, and the follow ends.
    #[test]
    fn an_ended_runs_every_line_is_read_its_last_unfinished_too() {
        let path = scratch("ended");
        fs::write(&path, "{\"a\":1}\r\n{\"b\":2}\n{\"c\":3}").unwrap();
        let mut lines = Vec::new();
        let followed = follow_file(&path, || false, || false, |line| lines.push(line.to_string())).unwrap();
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
        let followed = follow_file(&path, || !writer.is_finished(), || false, |line| lines.push(line.to_string())).unwrap();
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
        let followed = follow_file(&path, || true, || true, |_| panic!("nothing is read once leaving")).unwrap();
        assert!(matches!(followed, Followed::Left));
        let _ = fs::remove_file(path);
    }
}
