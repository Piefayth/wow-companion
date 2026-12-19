//! The orchestration directory. Each file has one writer:
//! - `queue.toml`, `specs/<id>.md`: the player (and the board's player commands).
//! - `journal/<id>.jsonl`: a card's lifecycle events, the only record of its progress.
//! - `feeds/<id>.jsonl`: what a card's jobs are doing, for people to read; never read for decisions.
//! - `jobs/<job>.json`: the runner, describing one job for the process that runs it.
//! - `slots/<slot>.json`: the job running in that slot, while it runs.
//! - `logs/<job>.log`: a job's full command output.
use crate::{
    machine::{Event, Rules, TaskState},
    model::{Policy, QueueFile, Task},
};
use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};
use std::{
    fs::{self, File, OpenOptions},
    io::Write,
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};

pub struct Store {
    pub root: PathBuf,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Entry {
    pub ts: u64,
    #[serde(flatten)]
    pub event: Event,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct FeedLine {
    pub ts: u64,
    /// The job that wrote it; none for a line about the card itself.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub job: Option<String>,
    pub kind: String,
    pub msg: String,
}

/// The job running in a slot, written only by that job's process.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct SlotLive {
    pub job: String,
    pub pid: u32,
    pub started_at: u64,
    #[serde(default)]
    pub model: Option<String>,
    #[serde(default)]
    pub turns: u32,
    #[serde(default)]
    pub tokens: u64,
    #[serde(default)]
    pub done: Option<u32>,
    #[serde(default)]
    pub total: Option<u32>,
    #[serde(default)]
    pub last_line: String,
}

pub fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs())
}

pub fn rules(task: &Task, policy: &Policy) -> Rules {
    Rules { tries: policy.tries, max_batch: policy.max_batch, review: task.roles.reviewer.is_some() }
}

impl Store {
    pub fn open(root: PathBuf) -> Result<Self> {
        for d in ["journal", "feeds", "jobs", "slots", "logs", "specs"] {
            fs::create_dir_all(root.join(d)).with_context(|| format!("creating {}", root.join(d).display()))?;
        }
        Ok(Self { root })
    }

    /// Serializes every read-modify-write and append across processes.
    pub fn locked<T>(&self, f: impl FnOnce() -> Result<T>) -> Result<T> {
        let file = OpenOptions::new().create(true).truncate(false).write(true).open(self.root.join(".lock"))?;
        file.lock()?;
        let out = f();
        let _ = file.unlock();
        out
    }

    pub fn queue(&self) -> Result<QueueFile> {
        read_toml(&self.root.join("queue.toml"))
    }

    /// For the player's own commands (enqueue, priority); the engine never edits the queue.
    pub fn edit_queue(&self, f: impl FnOnce(&mut QueueFile) -> Result<()>) -> Result<()> {
        self.locked(|| {
            let mut q = self.queue()?;
            f(&mut q)?;
            write_atomic(&self.root.join("queue.toml"), toml::to_string_pretty(&q)?.as_bytes())
        })
    }

    pub fn spec(&self, task: &Task) -> String {
        let written = fs::read_to_string(self.root.join("specs").join(format!("{}.md", task.id))).unwrap_or_default();
        if !written.trim().is_empty() {
            return written;
        }
        let mut s = format!("# {}\n", task.title);
        for (label, v) in [
            ("Design reference", &task.design_ref),
            ("Must delete", &task.deletes),
            ("Required proof", &task.proof),
            ("Notes", &task.notes),
        ] {
            if let Some(v) = v {
                s.push_str(&format!("\n{label}: {v}\n"));
            }
        }
        s
    }

    pub fn journal(&self, id: &str) -> Result<Vec<Entry>> {
        let Ok(text) = fs::read_to_string(self.journal_path(id)) else {
            return Ok(Vec::new());
        };
        text.lines()
            .filter(|l| !l.trim().is_empty())
            .map(|l| serde_json::from_str(l).with_context(|| format!("journal of {id}: {l}")))
            .collect()
    }

    pub fn state(&self, task: &Task, policy: &Policy) -> Result<TaskState> {
        let entries = self.journal(&task.id)?;
        Ok(TaskState::fold(rules(task, policy), entries.iter().map(|e| &e.event)))
    }

    pub fn record(&self, id: &str, event: Event) -> Result<()> {
        self.locked(|| self.record_holding_lock(id, event))
    }

    /// For callers already inside `locked`.
    pub fn record_holding_lock(&self, id: &str, event: Event) -> Result<()> {
        let mut line = serde_json::to_string(&Entry { ts: now(), event })?;
        line.push('\n');
        append(&self.journal_path(id), &line)
    }

    pub fn pid_path(&self, job: &str) -> PathBuf {
        self.root.join("jobs").join(format!("{job}.pid"))
    }

    /// The pid a job's process claimed it with.
    pub fn claimed_pid(&self, job: &str) -> Option<u32> {
        fs::read_to_string(self.pid_path(job)).ok()?.trim().parse().ok()
    }

    pub fn feed(&self, id: &str, job: Option<&str>, kind: &str, msg: impl Into<String>) {
        let line = FeedLine { ts: now(), job: job.map(String::from), kind: kind.into(), msg: msg.into() };
        if let Ok(mut s) = serde_json::to_string(&line) {
            s.push('\n');
            let _ = append(&self.root.join("feeds").join(format!("{id}.jsonl")), &s);
        }
    }

    pub fn feed_tail(&self, id: &str, n: usize) -> Vec<FeedLine> {
        self.feed_status(id, n, None)
    }

    /// The card's last `n` feed lines, prepending `job`'s latest `said` line if it fell before
    /// the tail so a running job's narration stays visible on status rows after many commands.
    pub fn feed_status(&self, id: &str, n: usize, job: Option<&str>) -> Vec<FeedLine> {
        let text = fs::read_to_string(self.root.join("feeds").join(format!("{id}.jsonl"))).unwrap_or_default();
        let lines: Vec<FeedLine> = text.lines().filter_map(|l| serde_json::from_str(l).ok()).collect();
        let start = lines.len().saturating_sub(n);
        let tail = &lines[start..];
        let extra = job.and_then(|j| {
            let in_tail = tail.iter().any(|l| l.kind == "said" && l.job.as_deref() == Some(j));
            (!in_tail)
                .then(|| lines[..start].iter().rev().find(|l| l.kind == "said" && l.job.as_deref() == Some(j)).cloned())
                .flatten()
        });
        extra.into_iter().chain(tail.iter().cloned()).collect()
    }

    pub fn job_path(&self, job: &str) -> PathBuf {
        self.root.join("jobs").join(format!("{job}.json"))
    }

    pub fn log_path(&self, job: &str) -> PathBuf {
        self.root.join("logs").join(format!("{job}.log"))
    }

    pub fn slot_live(&self, slot: &str) -> Option<SlotLive> {
        serde_json::from_str(&fs::read_to_string(self.slot_path(slot)).ok()?).ok()
    }

    pub fn set_slot_live(&self, slot: &str, live: &SlotLive) {
        if let Ok(text) = serde_json::to_vec(live) {
            let _ = write_atomic(&self.slot_path(slot), &text);
        }
    }

    pub fn clear_slot_live(&self, slot: &str, job: &str) {
        if self.slot_live(slot).is_some_and(|l| l.job == job) {
            let _ = fs::remove_file(self.slot_path(slot));
        }
    }

    pub fn paused(&self) -> bool {
        self.root.join("paused").exists()
    }

    pub fn set_paused(&self, paused: bool) -> Result<()> {
        let p = self.root.join("paused");
        if paused {
            fs::write(p, b"")?;
        } else if p.exists() {
            fs::remove_file(p)?;
        }
        Ok(())
    }

    /// Held for the runner's lifetime so two runners never drive one directory.
    pub fn runner_lock(&self) -> Result<File> {
        let f = OpenOptions::new().create(true).truncate(false).write(true).open(self.root.join("runner.lock"))?;
        f.try_lock().map_err(|_| anyhow::anyhow!("another runner already drives {}", self.root.display()))?;
        Ok(f)
    }

    /// Held while one landing's after-landing commands run in the main checkout; the next waits.
    pub fn after_land_turn(&self) -> Result<File> {
        let f = OpenOptions::new().create(true).truncate(false).write(true).open(self.root.join("after-land.lock"))?;
        f.lock()?;
        Ok(f)
    }

    /// Persist an edited queue and remove every on-disk file for deleted card `id`. Caller holds `.lock`.
    pub fn delete_card_holding_lock(&self, id: &str, queue: &QueueFile) -> Result<()> {
        write_atomic(&self.root.join("queue.toml"), toml::to_string_pretty(queue)?.as_bytes())?;
        for p in [
            self.journal_path(id),
            self.root.join("feeds").join(format!("{id}.jsonl")),
            self.root.join("specs").join(format!("{id}.md")),
        ] {
            let _ = fs::remove_file(p);
        }
        Ok(())
    }

    /// Where a Codex job writes its last message.
    pub fn last_message_path(&self, job: &str) -> PathBuf {
        self.root.join("jobs").join(format!("{job}.last-message.txt"))
    }

    fn journal_path(&self, id: &str) -> PathBuf {
        self.root.join("journal").join(format!("{id}.jsonl"))
    }

    fn slot_path(&self, slot: &str) -> PathBuf {
        self.root.join("slots").join(format!("{slot}.json"))
    }
}

/// The (year, month, day) of a day counted from 1970-01-01.
pub fn civil(days: u64) -> (i64, u64, u64) {
    let z = days as i64 + 719_468;
    let era = z.div_euclid(146_097);
    let doe = (z - era * 146_097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (yoe as i64 + era * 400 + i64::from(m <= 2), m, d)
}

fn read_toml<T: Default + for<'de> Deserialize<'de>>(path: &Path) -> Result<T> {
    match fs::read_to_string(path) {
        Ok(text) => toml::from_str(&text).with_context(|| format!("parsing {}", path.display())),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(T::default()),
        Err(e) => Err(e).with_context(|| format!("reading {}", path.display())),
    }
}

fn append(path: &Path, line: &str) -> Result<()> {
    OpenOptions::new().create(true).append(true).open(path)?.write_all(line.as_bytes())?;
    Ok(())
}

fn write_atomic(path: &Path, bytes: &[u8]) -> Result<()> {
    let tmp = path.with_extension(format!("tmp{}", std::process::id()));
    fs::write(&tmp, bytes)?;
    fs::rename(&tmp, path)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::machine::{JobKind, Outcome, Stage};

    pub fn temp(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("wc-orch-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&d);
        d
    }

    #[test]
    fn the_journal_is_the_state() -> Result<()> {
        let store = Store::open(temp("journal"))?;
        let task = Task { id: "a".into(), title: "A".into(), ..Default::default() };
        let policy = Policy::default();
        store.record("a", Event::Launched { job: "1".into(), kind: JobKind::Work, slot: "slot-1".into() })?;
        store.record("a", Event::Finished { job: "1".into(), outcome: Outcome::Worked { session: None, head: "h".into(), summary: String::new() } })?;
        assert_eq!(store.state(&task, &policy)?.stage, Stage::Check);
        assert_eq!(store.journal("a")?.len(), 2);
        assert!(store.journal("missing")?.is_empty());
        Ok(())
    }

    #[test]
    fn a_missing_queue_is_empty_and_player_edits_round_trip() -> Result<()> {
        let store = Store::open(temp("queue"))?;
        assert!(store.queue()?.tasks.is_empty());
        store.edit_queue(|q| {
            q.tasks.push(Task { id: "x".into(), title: "X".into(), priority: "P0".into(), ..Default::default() });
            Ok(())
        })?;
        assert_eq!(store.queue()?.tasks[0].priority, "P0");
        Ok(())
    }

    #[test]
    fn a_slot_file_is_cleared_only_by_its_own_job() -> Result<()> {
        let store = Store::open(temp("slots"))?;
        store.set_slot_live("slot-1", &SlotLive { job: "a".into(), ..Default::default() });
        store.clear_slot_live("slot-1", "b");
        assert!(store.slot_live("slot-1").is_some());
        store.clear_slot_live("slot-1", "a");
        assert!(store.slot_live("slot-1").is_none());
        Ok(())
    }

    #[test]
    fn feed_status_keeps_running_jobs_latest_said_beyond_tail() -> Result<()> {
        let store = Store::open(temp("feed-status"))?;
        store.feed("c", Some("j1"), "said", "old job spoke");
        store.feed("c", Some("j2"), "said", "first narration");
        store.feed("c", Some("j2"), "said", "latest narration");
        for i in 0..10 {
            store.feed("c", Some("j2"), "ran", format!("cmd {i}"));
        }
        let got = store.feed_status("c", 3, Some("j2"));
        assert_eq!(got.len(), 4);
        assert_eq!((got[0].kind.as_str(), got[0].msg.as_str()), ("said", "latest narration"));
        assert_eq!(got[1].msg, "cmd 7");

        // Another running job without its own `said` does not pull in j2's or j1's.
        let other = store.feed_status("c", 3, Some("j3"));
        assert_eq!(other.len(), 3);
        assert!(other.iter().all(|l| l.kind == "ran"));

        // When the running job's latest `said` is already in the tail, it is not duplicated.
        store.feed("c", Some("j2"), "said", "fresh narration");
        let fresh = store.feed_status("c", 3, Some("j2"));
        assert_eq!(fresh.len(), 3);
        assert_eq!(fresh.iter().filter(|l| l.kind == "said").count(), 1);
        Ok(())
    }
}
