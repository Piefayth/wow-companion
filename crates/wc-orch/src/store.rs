//! The orchestration directory. Store reads files. Only a scoped Writer changes card state.
//! - `queue.toml`, `specs/<id>.md`, `attachments/<id>/*`: the player (and the board's player commands).
//! - `journal/<id>.jsonl`: a card's lifecycle events, the only record of its progress.
//! - `feeds/<id>.jsonl`: what a card's jobs are doing, for people to read; never read for decisions.
//! - `jobs/<job>.json`: the reserved job. Its `.pid` holds the process identity and pending result.
//! - `slots/<slot>.json`: live job progress. A release hands its slot to the runner via `.released`.
//! - `logs/<job>.log`: a job's full command output.
//! - `outputs/<id>/<job>/`: Work's scratch copy. Published files live under `.objects`
//!   and are named by the digests in the revision.
mod landing;
pub(crate) use landing::Contribution;

use crate::{
    atomic_file::write_atomic,
    machine::{APPLY_SCRIPT, ActionPlan, Event, JobKind, Outcome, Outputs, Stage, TaskState},
    model::{CardId, QueueFile, Task},
};
use anyhow::{Context, Result, bail};
use serde::{Deserialize, Serialize};
use sha1::{Digest, Sha1};
use sha2::Sha256;
use std::{
    collections::BTreeSet,
    fs::{self, File, OpenOptions},
    io::{BufRead, BufReader, ErrorKind, Seek, SeekFrom, Write},
    path::{Path, PathBuf},
    sync::atomic::{AtomicU64, Ordering},
    time::{SystemTime, UNIX_EPOCH},
};

/// Maximum size of one uploaded image attachment (10 MiB).
pub const MAX_ATTACHMENT_BYTES: usize = 10 * 1024 * 1024;
/// Environment variable pointing a Work job to its per-job output directory.
pub const OUTPUTS_ENV: &str = "WC_ORCH_OUTPUTS";

struct ImageFormat {
    ext: &'static str,
    exts: &'static [&'static str],
    mime: &'static str,
    matches: fn(&[u8]) -> bool,
}

/// Single source of truth for supported image extensions, MIME types, and magic-byte sniffing.
const IMAGE_FORMATS: [ImageFormat; 4] = [
    ImageFormat { ext: "png", exts: &["png"], mime: "image/png", matches: |b| b.starts_with(b"\x89PNG\r\n\x1a\n") },
    ImageFormat { ext: "jpg", exts: &["jpg", "jpeg"], mime: "image/jpeg", matches: |b| b.starts_with(&[0xFF, 0xD8, 0xFF]) },
    ImageFormat {
        ext: "webp",
        exts: &["webp"],
        mime: "image/webp",
        matches: |b| b.len() >= 12 && &b[0..4] == b"RIFF" && &b[8..12] == b"WEBP",
    },
    ImageFormat { ext: "gif", exts: &["gif"], mime: "image/gif", matches: |b| b.starts_with(b"GIF87a") || b.starts_with(b"GIF89a") },
];

pub fn attachment_mimes() -> Vec<&'static str> {
    IMAGE_FORMATS.iter().map(|f| f.mime).collect()
}

/// Moved staged files that can be rolled back if persisting `queue.toml` fails afterward.
struct StagedCommit {
    moves: Vec<(PathBuf, PathBuf)>,
    dir: PathBuf,
    dir_existed: bool,
}

impl StagedCommit {
    fn rollback(self) {
        for (src, dst) in self.moves.into_iter().rev() {
            let _ = fs::rename(dst, src);
        }
        if !self.dir_existed {
            let _ = fs::remove_dir(&self.dir);
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Attachment {
    pub name: String,
    pub mime: String,
    pub bytes: u64,
}

#[cfg(test)]
thread_local! {
    static JOURNAL_READS: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

pub struct Writer<'a>(&'a Store);

impl std::ops::Deref for Writer<'_> {
    type Target = Store;

    fn deref(&self) -> &Store {
        self.0
    }
}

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

impl Store {
    pub fn open(root: PathBuf) -> Result<Self> {
        for d in ["journal", "feeds", "jobs", "slots", "logs", "specs", "attachments", "outputs", "tmp"] {
            fs::create_dir_all(root.join(d)).with_context(|| format!("creating {}", root.join(d).display()))?;
        }
        Ok(Self { root })
    }

    /// Closing the file releases the process lock, including on an error or unwind.
    pub fn locked<T>(&self, f: impl FnOnce(&Writer<'_>) -> Result<T>) -> Result<T> {
        let file = OpenOptions::new().create(true).truncate(false).write(true).open(self.root.join(".lock"))?;
        file.lock()?;
        f(&Writer(self))
    }

    fn queue_path(&self) -> PathBuf {
        self.root.join("queue.toml")
    }

    pub fn queue(&self) -> Result<QueueFile> {
        read_toml(&self.queue_path())
    }

    /// Apply a player edit to the current queue.
    pub fn edit_queue(&self, f: impl FnOnce(&mut QueueFile) -> Result<()>) -> Result<()> {
        self.locked(|writer| {
            let mut q = writer.queue()?;
            f(&mut q)?;
            writer.write_queue(&q)
        })
    }

    #[cfg(test)]
    pub(crate) fn block_queue_write(&self) -> PathBuf {
        let path = crate::atomic_file::temp_path(&self.queue_path());
        fs::create_dir(&path).unwrap();
        path
    }

    pub fn spec_path(&self, id: &CardId) -> PathBuf {
        self.root.join("specs").join(format!("{id}.md"))
    }

    /// The written spec file (`specs/<id>.md`) when it exists and is non-empty.
    pub fn written_spec(&self, id: &CardId) -> Option<String> {
        let text = fs::read_to_string(self.spec_path(id)).ok()?;
        (!text.trim().is_empty()).then_some(text)
    }

    /// Editable brief body: `specs/<id>.md` when a written spec file exists, otherwise `task.notes`.
    /// Single owner used by `CardDetail` and `commands::edit_brief`.
    pub fn brief(&self, task: &Task) -> String {
        if let Some(written) = self.written_spec(&task.id) {
            return written.trim().to_string();
        }
        task.notes.as_deref().map(str::trim).unwrap_or("").to_string()
    }

    pub fn spec(&self, task: &Task) -> String {
        if let Some(written) = self.written_spec(&task.id) {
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

    #[cfg(test)]
    pub(crate) fn journal_reads() -> usize {
        JOURNAL_READS.get()
    }

    /// Keep each complete record before the first failure for the board. A writer always
    /// terminates a record with a newline, even when the JSON itself is complete.
    fn read_journal(&self, id: &CardId, entries: &mut Vec<Entry>) -> Result<()> {
        #[cfg(test)]
        JOURNAL_READS.set(JOURNAL_READS.get() + 1);
        let file = match File::open(self.journal_path(id)) {
            Ok(file) => file,
            Err(e) if e.kind() == ErrorKind::NotFound => return Ok(()),
            Err(e) => bail!("journal of {id}: {e}"),
        };
        let mut reader = BufReader::new(file);
        let mut line = String::new();
        loop {
            let n = entries.len() + 1;
            line.clear();
            match reader.read_line(&mut line) {
                Ok(0) if entries.is_empty() => bail!("journal of {id} is empty"),
                Ok(0) => return Ok(()),
                Ok(_) if !line.ends_with('\n') => bail!("journal of {id}, line {n}: truncated record (missing newline)"),
                Ok(_) => {}
                Err(e) => bail!("journal of {id}, line {n}: {e}"),
            }
            match serde_json::from_str(&line) {
                Ok(entry) => entries.push(entry),
                Err(e) if e.is_eof() => bail!("journal of {id}, line {n}: truncated JSON ({e})"),
                Err(e) => bail!("journal of {id}, line {n}: {e}"),
            }
        }
    }

    pub fn journal(&self, id: &CardId) -> Result<Vec<Entry>> {
        let mut entries = Vec::new();
        self.read_journal(id, &mut entries)?;
        Ok(entries)
    }

    pub(crate) fn snapshot(&self, id: &CardId) -> (TaskState, Vec<Entry>) {
        let mut entries = Vec::new();
        let result = self.read_journal(id, &mut entries);
        let mut state = TaskState::fold(entries.iter().map(|e| &e.event));
        if let Err(e) = result {
            state.stage = Stage::Broken { reason: e.to_string() };
        }
        (state, entries)
    }

    pub fn state(&self, id: &CardId) -> Result<TaskState> {
        let (state, _) = self.snapshot(id);
        if let Stage::Broken { reason } = state.stage {
            bail!(reason);
        }
        Ok(state)
    }

    #[cfg(test)]
    pub(crate) fn record(&self, id: &CardId, event: Event) -> Result<()> {
        self.locked(|writer| {
            writer.journal(id)?;
            writer.record(id, event)
        })
    }

    pub fn pid_path(&self, job: &str) -> PathBuf {
        self.root.join("jobs").join(format!("{job}.pid"))
    }

    pub fn feed_tail(&self, id: &CardId, n: usize) -> Vec<FeedLine> {
        let text = fs::read_to_string(self.feed_path(id)).unwrap_or_default();
        let lines: Vec<FeedLine> = text.lines().filter_map(|l| serde_json::from_str(l).ok()).collect();
        lines[lines.len().saturating_sub(n)..].to_vec()
    }

    /// The latest `said` message written by `job` in `id`'s feed.
    pub fn latest_said(&self, id: &CardId, job: &str) -> Option<String> {
        let text = fs::read_to_string(self.feed_path(id)).ok()?;
        text.lines()
            .rev()
            .filter_map(|l| serde_json::from_str::<FeedLine>(l).ok())
            .find(|l| l.kind == "said" && l.job.as_deref() == Some(job))
            .map(|l| l.msg)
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

    pub fn paused(&self) -> bool {
        self.root.join("paused").exists()
    }

    /// Held for the runner's lifetime so two runners never drive one directory.
    pub fn runner_lock(&self) -> Result<File> {
        let f = OpenOptions::new().create(true).truncate(false).write(true).open(self.root.join("runner.lock"))?;
        f.try_lock().map_err(|_| anyhow::anyhow!("another runner already drives {}", self.root.display()))?;
        Ok(f)
    }

    pub fn outputs_card_dir(&self, id: &CardId) -> PathBuf {
        self.root.join("outputs").join(id.as_str())
    }

    pub fn outputs_dir(&self, id: &CardId, job: &str) -> PathBuf {
        self.outputs_card_dir(id).join(job)
    }

    fn publication(&self, id: &CardId, job: &str) -> Result<Outputs> {
        if !safe_segment(job) {
            bail!("invalid output path");
        }
        self.journal(id)?.into_iter().find_map(|entry| match entry.event {
            Event::Finished { job: j, outcome: Outcome::Revision(r), .. } if j == job => Some(r.outputs),
            _ => None,
        }).context("no published outputs")
    }

    fn object(&self, id: &CardId, hash: &str) -> Result<Vec<u8>> {
        if !safe_segment(hash) {
            bail!("invalid output object");
        }
        let bytes = fs::read(self.outputs_card_dir(id).join(".objects").join(hash))?;
        if content_hash(&bytes) != hash {
            bail!("published output {hash} is corrupt");
        }
        Ok(bytes)
    }

    fn restore(&self, id: &CardId, files: &Outputs, dir: &Path) -> Result<()> {
        for (name, hash) in files {
            if !name.split('/').all(safe_segment) {
                bail!("invalid output path");
            }
            let path = dir.join(name);
            fs::create_dir_all(path.parent().context("missing output directory")?)?;
            fs::write(path, self.object(id, hash)?)?;
        }
        Ok(())
    }

    #[cfg(test)]
    pub(crate) fn publish_fixture(&self, id: &CardId, job: &str) -> Result<Vec<String>> {
        let (outputs, plan) = self.locked(|w| w.capture_outputs(id, job, "description"))?;
        let names = outputs.keys().cloned().collect();
        let revision = crate::machine::Revision {
            branch: format!("orch/{id}"), base: "base".into(), requirements: Default::default(),
            session: None, head: "head".into(), ahead: 0, diff: Default::default(),
            summary: "description".into(), attachments: vec![], outputs, plan, spec_hash: None,
        };
        self.record(id, Event::Finished { job: job.into(), outcome: Outcome::Revision(revision), tokens: 0 })?;
        Ok(names)
    }

    pub fn read_output(&self, id: &CardId, job: &str, name: &str) -> Result<(Vec<u8>, &'static str)> {
        let files = self.publication(id, job)?;
        let hash = files.get(name).context("missing output")?;
        Ok((self.object(id, hash)?, output_mime(name)))
    }

    pub fn attachments_dir(&self, id: &CardId) -> PathBuf {
        self.root.join("attachments").join(id.as_str())
    }

    /// Every valid image attached to card `id`, sorted by upload sequence number then filename.
    pub fn attachments(&self, id: &CardId) -> Vec<Attachment> {
        let Ok(entries) = fs::read_dir(self.attachments_dir(id)) else {
            return Vec::new();
        };
        let mut out: Vec<Attachment> = entries
            .flatten()
            .filter_map(|e| {
                let meta = e.metadata().ok()?;
                if !meta.is_file() {
                    return None;
                }
                let name = e.file_name().to_str()?.to_string();
                let mime = mime_for_name(&name)?;
                Some(Attachment { name, mime: mime.into(), bytes: meta.len() })
            })
            .collect();
        out.sort_by(|a, b| {
            attachment_seq(&a.name)
                .unwrap_or(u32::MAX)
                .cmp(&attachment_seq(&b.name).unwrap_or(u32::MAX))
                .then_with(|| a.name.cmp(&b.name))
        });
        out
    }

    /// Read an attached image's bytes and MIME type; rejects any path traversal or non-image name.
    pub fn read_attachment(&self, id: &CardId, name: &str) -> Result<(Vec<u8>, &'static str)> {
        let (path, mime) = self.checked_attachment_path(id, name)?;
        let bytes = fs::read(&path).with_context(|| format!("reading attachment {id}/{name}"))?;
        Ok((bytes, mime))
    }

    fn checked_attachment_path(&self, id: &CardId, name: &str) -> Result<(PathBuf, &'static str)> {
        if !safe_segment(name) {
            bail!("invalid attachment path");
        }
        let Some(mime) = mime_for_name(name) else {
            bail!("unsupported image filename {name:?}");
        };
        Ok((self.attachments_dir(id).join(name), mime))
    }

    /// Where a Codex job writes its last message.
    pub fn last_message_path(&self, job: &str) -> PathBuf {
        self.root.join("jobs").join(format!("{job}.last-message.txt"))
    }

    pub(crate) fn feed_path(&self, id: &CardId) -> PathBuf {
        self.root.join("feeds").join(format!("{id}.jsonl"))
    }

    /// All stored journals, including cards outside the queue. A fresh store has none.
    pub fn journal_ids(&self) -> Result<BTreeSet<CardId>> {
        let entries = match fs::read_dir(self.root.join("journal")) {
            Err(e) if e.kind() == ErrorKind::NotFound => return Ok(BTreeSet::new()),
            result => result?,
        };
        entries.map(|entry| {
            let path = entry?.path();
            anyhow::ensure!(path.extension().is_some_and(|e| e == "jsonl"), "unexpected file {}", path.display());
            path.file_stem().and_then(|s| s.to_str()).context("journal name")?.parse()
        }).collect()
    }

    pub fn journal_path(&self, id: &CardId) -> PathBuf {
        self.root.join("journal").join(format!("{id}.jsonl"))
    }

    fn card_files(&self, id: &CardId) -> [PathBuf; 5] {
        [self.feed_path(id), self.spec_path(id), self.attachments_dir(id), self.outputs_card_dir(id), self.journal_path(id)]
    }

    pub(crate) fn has_card_files(&self, id: &CardId) -> Result<bool> {
        for path in self.card_files(id) {
            if path.try_exists()? {
                return Ok(true);
            }
        }
        Ok(false)
    }

    fn slot_path(&self, slot: &str) -> PathBuf {
        self.root.join("slots").join(format!("{slot}.json"))
    }
}

pub(crate) fn output_schema_path(last_message: &Path) -> PathBuf {
    last_message.with_extension("schema.json")
}

fn remove_file(path: PathBuf) -> Result<()> {
    match fs::remove_file(&path) {
        Err(e) if e.kind() == ErrorKind::NotFound => Ok(()),
        result => result.with_context(|| format!("removing {}", path.display())),
    }
}

impl Writer<'_> {
    /// Launch events own job files. Only the log is still needed by surviving batch members.
    pub(crate) fn remove_artifacts<'a>(&self, id: &CardId, entries: &[Entry], others: impl Iterator<Item = &'a Entry>) -> Result<()> {
        let launched = |e: &'a Entry| match &e.event {
            Event::Launched { job, .. } => Some(job.as_str()),
            _ => None,
        };
        let shared: std::collections::BTreeSet<_> = others.filter_map(launched).collect();
        for entry in entries {
            let Event::Launched { job, slot, .. } = &entry.event else { continue };
            if !safe_segment(job) || !safe_segment(slot) {
                bail!("invalid job or slot in journal of {id}");
            }
            self.clear_claim(slot, job)?;
            let last_message = self.last_message_path(job);
            remove_file(output_schema_path(&last_message))?;
            remove_file(last_message)?;
            remove_file(self.job_path(job))?;
            if !shared.contains(job.as_str()) {
                remove_file(self.log_path(job))?;
            }
        }
        let [feed, spec, attachments, outputs, _] = self.card_files(id);
        for dir in [attachments, outputs] {
            if dir.try_exists()? {
                fs::remove_dir_all(&dir).with_context(|| format!("removing {}", dir.display()))?;
            }
        }
        remove_file(feed)?;
        remove_file(spec)
    }

    pub(crate) fn remove_journal(&self, id: &CardId) -> Result<()> {
        remove_file(self.journal_path(id))
    }

    /// Persist an edited queue atomically.
    pub(crate) fn write_queue(&self, q: &QueueFile) -> Result<()> {
        write_atomic(&self.queue_path(), toml::to_string_pretty(q)?.as_bytes())
    }

    /// Overwrite or remove `specs/<id>.md` atomically, returning its prior bytes for rollback.
    pub(crate) fn write_or_remove_spec(&self, id: &CardId, body: &str) -> Result<Option<Vec<u8>>> {
        let path = self.spec_path(id);
        let prev = fs::read(&path).ok();
        let trimmed = body.trim();
        if trimmed.is_empty() {
            if path.exists() {
                fs::remove_file(&path).with_context(|| format!("removing {}", path.display()))?;
            }
        } else {
            write_atomic(&path, format!("{trimmed}\n").as_bytes())?;
        }
        Ok(prev)
    }

    /// Best-effort rollback of `specs/<id>.md` when persisting `queue.toml` fails afterward.
    pub(crate) fn restore_spec(&self, id: &CardId, prev: Option<Vec<u8>>) {
        let path = self.spec_path(id);
        match prev {
            Some(bytes) => {
                let _ = write_atomic(&path, &bytes);
            }
            None => {
                let _ = fs::remove_file(&path);
            }
        }
    }

    fn journal_line(event: Event) -> Result<String> {
        let mut line = serde_json::to_string(&Entry { ts: now(), event })?;
        line.push('\n');
        Ok(line)
    }

    pub fn record(&self, id: &CardId, event: Event) -> Result<()> {
        append(&self.journal_path(id), &Self::journal_line(event)?)
    }

    pub(crate) fn publish_job(&self, job: &str, kind: JobKind, slot: &str, ids: Vec<&CardId>, bytes: &[u8]) -> Result<()> {
        let path = self.job_path(job);
        write_atomic(&path, bytes)?;
        let events = ids.into_iter().map(|id| (id, Event::Launched { job: job.into(), kind, slot: slot.into() }));
        if let Err(e) = self.record_batch(events) {
            remove_file(path)?;
            return Err(e).with_context(|| format!("recording job {job}"));
        }
        Ok(())
    }

    /// Acquire the whole batch before changing a member. Roll back even a short write.
    pub(crate) fn record_batch<'a>(&self, events: impl IntoIterator<Item = (&'a CardId, Event)>) -> Result<()> {
        let mut journals = Vec::new();
        for (id, event) in events {
            let mut file = OpenOptions::new().write(true).open(self.journal_path(id))
                .with_context(|| format!("opening journal of {id}"))?;
            let end = file.seek(SeekFrom::End(0))?;
            journals.push((file, end, Self::journal_line(event)?));
        }
        for i in 0..journals.len() {
            let (file, _, line) = &mut journals[i];
            if let Err(e) = file.write_all(line.as_bytes()) {
                for (file, end, _) in &journals[..=i] {
                    file.set_len(*end)?;
                }
                return Err(e.into());
            }
        }
        Ok(())
    }

    pub(crate) fn feed(&self, id: &CardId, job: Option<&str>, kind: &str, msg: impl Into<String>) {
        let line = FeedLine { ts: now(), job: job.map(String::from), kind: kind.into(), msg: msg.into() };
        if let Ok(mut s) = serde_json::to_string(&line) {
            s.push('\n');
            let _ = append(&self.feed_path(id), &s);
        }
    }

    pub fn set_slot_live(&self, slot: &str, live: &SlotLive) {
        if let Ok(text) = serde_json::to_vec(live) {
            let _ = write_atomic(&self.slot_path(slot), &text);
        }
    }

    fn clear_claim(&self, slot: &str, job: &str) -> Result<()> {
        if self.slot_live(slot).is_some_and(|l| l.job == job) {
            remove_file(self.slot_path(slot))?;
        }
        remove_file(self.pid_path(job))
    }

    /// Stop can run in another process. Hand off only committed releases to the
    /// runner, which alone can order cleanup before the next launch.
    pub(crate) fn release(&self, slot: &str, job: &str, worktrees: impl IntoIterator<Item = String>) -> Result<()> {
        self.clear_claim(slot, job)?;
        for name in worktrees {
            self.return_worktree(&name);
        }
        if slot == crate::schedule::MERGE_SLOT {
            self.return_worktree(slot);
        }
        Ok(())
    }

    pub(crate) fn park(&self, id: &CardId, state: &TaskState, event: Event) -> Result<()> {
        self.record(id, event)?;
        if let Some(slot) = &state.slot {
            self.return_worktree(slot);
        }
        Ok(())
    }

    fn release_path(&self, slot: &str) -> PathBuf {
        self.slot_path(slot).with_extension("released")
    }

    pub(crate) fn return_worktree(&self, slot: &str) {
        if safe_segment(slot) && let Err(e) = File::create_new(self.release_path(slot))
            && e.kind() != ErrorKind::AlreadyExists
        {
            eprintln!("[wc-orch] recording release of {slot}: {e}");
        }
    }

    pub(crate) fn releases(&self) -> Vec<String> {
        fs::read_dir(self.root.join("slots")).into_iter().flatten().flatten().filter_map(|entry| {
            let name = entry.file_name().into_string().ok()?;
            let slot = name.strip_suffix(".released")?;
            safe_segment(slot).then(|| slot.into())
        }).collect()
    }

    pub(crate) fn acknowledge_release(&self, slot: &str) -> Result<()> {
        remove_file(self.release_path(slot))
    }

    pub(crate) fn log(&self, job: &str, lines: &str) -> Result<()> {
        append(&self.log_path(job), lines)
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

    /// Each turn starts from the previous publication, even after a reopen.
    pub fn prepare_outputs_dir(&self, id: &CardId, job: &str, seed: Option<&str>) -> Result<PathBuf> {
        if !safe_segment(job) {
            bail!("invalid outputs path");
        }
        let dir = self.outputs_dir(id, job);
        fs::create_dir_all(self.outputs_card_dir(id))?;
        fs::create_dir(&dir)?;
        if let Some(prev) = seed {
            self.restore(id, &self.publication(id, prev)?, &dir)?;
        }
        Ok(dir)
    }

    /// Capture each file once. Only the manifest in a completed Work event publishes it.
    pub fn capture_outputs(&self, id: &CardId, job: &str, summary: &str) -> Result<(Outputs, Option<ActionPlan>)> {
        if !safe_segment(job) {
            bail!("invalid outputs path");
        }
        let dir = self.outputs_dir(id, job);
        let objects = self.outputs_card_dir(id).join(".objects");
        fs::create_dir_all(&objects)?;
        let mut files = Outputs::new();
        let mut plan = None;
        visit_outputs(&dir, &mut |path| {
            let name = path.strip_prefix(&dir)?.to_str().context("non-UTF8 output")?.replace('\\', "/");
            let bytes = fs::read(path)?;
            if name == APPLY_SCRIPT && !summary.trim().is_empty() && std::str::from_utf8(&bytes).is_ok_and(|script| !script.trim().is_empty()) {
                plan = Some(ActionPlan { description: summary.to_owned() });
            }
            let hash = content_hash(&bytes);
            let object = objects.join(&hash);
            if !object.exists() {
                write_atomic(&object, &bytes)?;
            }
            files.insert(name, hash);
            Ok(())
        })?;
        Ok((files, plan))
    }

    pub fn action_dir(&self, id: &CardId, files: &Outputs) -> Result<tempfile::TempDir> {
        if !files.contains_key(APPLY_SCRIPT) {
            bail!("approved action has no {APPLY_SCRIPT}");
        }
        let dir = tempfile::tempdir_in(self.outputs_card_dir(id))?;
        self.restore(id, files, dir.path())?;
        Ok(dir)
    }

    /// Validate an entire batch of images before writing any file under `attachments/<id>/`.
    pub(crate) fn add_attachments(&self, id: &CardId, images: &[(&str, &[u8])]) -> Result<Vec<Attachment>> {
        if images.is_empty() {
            return Ok(Vec::new());
        }
        let checked: Vec<(&str, &str, &[u8], &str)> = images
            .iter()
            .map(|(filename, bytes)| {
                let (ext, mime) = validate_attachment(bytes)?;
                Ok((*filename, ext, *bytes, mime))
            })
            .collect::<Result<_>>()?;
        let dir = self.attachments_dir(id);
        let existed = dir.exists();
        fs::create_dir_all(&dir).with_context(|| format!("creating {}", dir.display()))?;
        let mut next = next_attachment_seq(&dir);
        let mut created_paths: Vec<PathBuf> = Vec::with_capacity(checked.len());
        let mut out = Vec::with_capacity(checked.len());
        for (filename, ext, bytes, mime) in checked {
            let name = format!("{next:02}-{}-{}.{ext}", clean_stem(filename), short_hash(bytes));
            next += 1;
            let path = dir.join(&name);
            if let Err(e) = write_atomic(&path, bytes) {
                for p in &created_paths {
                    let _ = fs::remove_file(p);
                }
                if !existed {
                    let _ = fs::remove_dir(&dir);
                }
                return Err(e);
            }
            created_paths.push(path);
            out.push(Attachment { name, mime: mime.into(), bytes: bytes.len() as u64 });
        }
        Ok(out)
    }

    /// Validate and stage one uploaded image under `tmp/` before a new card exists.
    /// Unused staged files are cleaned automatically by `runner::sweep_tmp`.
    pub fn stage_attachment(&self, filename: &str, bytes: &[u8]) -> Result<Attachment> {
        let (ext, mime) = validate_attachment(bytes)?;
        let tmp = self.root.join("tmp");
        static SEQ: AtomicU64 = AtomicU64::new(0);
        let seq = SEQ.fetch_add(1, Ordering::Relaxed);
        let name = format!("staged-{}-{seq}-{}-{}.{ext}", std::process::id(), clean_stem(filename), short_hash(bytes));
        write_atomic(&tmp.join(&name), bytes)?;
        Ok(Attachment { name, mime: mime.into(), bytes: bytes.len() as u64 })
    }

    /// Best-effort cleanup of a staged upload in `tmp/` (e.g. when a multi-file CLI stage fails).
    pub fn discard_staged(&self, name: &str) {
        if safe_segment(name) && strip_staged_prefix(name).is_some() {
            let _ = fs::remove_file(self.root.join("tmp").join(name));
        }
    }

    pub(crate) fn enqueue(&self, id: &CardId, staged: &[String], queue: &QueueFile) -> Result<()> {
        let committed = self.commit_staged(id, staged)?;
        self.write_queue(queue).inspect_err(|_| committed.rollback())
    }

    /// Move previously staged uploads from `tmp/` into `attachments/<id>/`, validating every staged
    /// file before moving any and rolling back earlier moves if a later rename fails.
    fn commit_staged(&self, id: &CardId, staged_names: &[String]) -> Result<StagedCommit> {
        let dir = self.attachments_dir(id);
        let dir_existed = dir.exists();
        if staged_names.is_empty() {
            return Ok(StagedCommit { moves: Vec::new(), dir, dir_existed });
        }
        let tmp = self.root.join("tmp");
        let mut sources: Vec<(PathBuf, &str)> = Vec::with_capacity(staged_names.len());
        for staged in staged_names {
            if !safe_segment(staged) {
                bail!("invalid staged attachment {staged:?}");
            }
            let Some(tail) = strip_staged_prefix(staged) else {
                bail!("invalid staged attachment {staged:?}");
            };
            if mime_for_name(staged).is_none() {
                bail!("unsupported staged attachment {staged:?}");
            }
            let src = tmp.join(staged);
            let meta = fs::metadata(&src).with_context(|| format!("missing staged attachment {staged}"))?;
            if !meta.is_file() {
                bail!("missing staged attachment {staged}");
            }
            sources.push((src, tail));
        }
        fs::create_dir_all(&dir).with_context(|| format!("creating {}", dir.display()))?;
        let mut next = next_attachment_seq(&dir);
        let mut commit = StagedCommit { moves: Vec::with_capacity(sources.len()), dir: dir.clone(), dir_existed };
        for (src, tail) in sources {
            let name = format!("{next:02}-{tail}");
            next += 1;
            let dst = dir.join(&name);
            if let Err(e) = fs::rename(&src, &dst) {
                commit.rollback();
                return Err(e).with_context(|| format!("moving staged attachment to {id}/{name}"));
            }
            commit.moves.push((src, dst));
        }
        Ok(commit)
    }

    /// Remove an attached image from `attachments/<id>/`.
    pub(crate) fn remove_attachment(&self, id: &CardId, name: &str) -> Result<()> {
        let (path, _) = self.checked_attachment_path(id, name)?;
        fs::remove_file(&path).with_context(|| format!("removing attachment {id}/{name}"))?;
        let dir = self.attachments_dir(id);
        if fs::read_dir(&dir).ok().is_some_and(|mut it| it.next().is_none()) {
            let _ = fs::remove_dir(dir);
        }
        Ok(())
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

fn safe_segment(s: &str) -> bool {
    !s.is_empty() && !s.starts_with('.') && !s.contains(['/', '\\', ':', '\0']) && !s.contains("..")
}

fn mime_for_name(name: &str) -> Option<&'static str> {
    let ext = Path::new(name).extension()?.to_str()?.to_ascii_lowercase();
    IMAGE_FORMATS.iter().find(|f| f.exts.contains(&ext.as_str())).map(|f| f.mime)
}

fn output_mime(name: &str) -> &'static str {
    if let Some(mime) = mime_for_name(name) {
        return mime;
    }
    match Path::new(name).extension().and_then(|e| e.to_str()).map(str::to_ascii_lowercase).as_deref() {
        Some("html" | "htm") => "text/html; charset=utf-8",
        Some("md" | "markdown") => "text/markdown; charset=utf-8",
        Some("css") => "text/css; charset=utf-8",
        Some("js" | "mjs") => "text/javascript; charset=utf-8",
        Some("json") => "application/json; charset=utf-8",
        Some("svg") => "image/svg+xml",
        Some("txt" | "log" | "csv" | "ps1") => "text/plain; charset=utf-8",
        Some("pdf") => "application/pdf",
        _ => "application/octet-stream",
    }
}

fn content_hash(bytes: &[u8]) -> String {
    Sha256::digest(bytes).iter().map(|byte| format!("{byte:02x}")).collect()
}

fn visit_outputs(dir: &Path, capture: &mut impl FnMut(&Path) -> Result<()>) -> Result<()> {
    for entry in fs::read_dir(dir)? {
        let entry = entry?;
        let ft = entry.file_type()?;
        if !safe_segment(entry.file_name().to_str().context("non-UTF8 output")?) {
            continue;
        }
        if ft.is_dir() {
            visit_outputs(&entry.path(), capture)?;
        } else if ft.is_file() {
            capture(&entry.path())?;
        }
    }
    Ok(())
}

fn attachment_seq(name: &str) -> Option<u32> {
    name.split('-').next()?.parse().ok()
}

fn next_attachment_seq(dir: &Path) -> u32 {
    fs::read_dir(dir)
        .ok()
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|e| attachment_seq(e.file_name().to_str()?))
        .max()
        .unwrap_or(0)
        + 1
}

/// Strip `staged-<pid>-<seq>-` to recover `<stem>-<hash>.<ext>`.
fn strip_staged_prefix(name: &str) -> Option<&str> {
    let rest = name.strip_prefix("staged-")?;
    let (_, rest) = rest.split_once('-')?;
    let (_, tail) = rest.split_once('-')?;
    (!tail.is_empty()).then_some(tail)
}

fn validate_attachment(bytes: &[u8]) -> Result<(&'static str, &'static str)> {
    if bytes.is_empty() {
        bail!("attachment is empty");
    }
    if bytes.len() > MAX_ATTACHMENT_BYTES {
        bail!("attachment exceeds {} MiB limit", MAX_ATTACHMENT_BYTES / (1024 * 1024));
    }
    sniff_image(bytes)
}

/// Sniff image format from magic bytes so non-image payloads can never be stored or served.
fn sniff_image(bytes: &[u8]) -> Result<(&'static str, &'static str)> {
    IMAGE_FORMATS
        .iter()
        .find(|f| (f.matches)(bytes))
        .map(|f| (f.ext, f.mime))
        .ok_or_else(|| anyhow::anyhow!("unsupported image format (expected PNG, JPEG, WebP, or GIF)"))
}

fn clean_stem(filename: &str) -> String {
    let base = filename.rsplit(['/', '\\']).next().unwrap_or(filename);
    let stem = base.rsplit_once('.').map_or(base, |(s, _)| s);
    let cleaned: String = stem
        .to_ascii_lowercase()
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
        .collect::<String>()
        .split('-')
        .filter(|w| !w.is_empty())
        .collect::<Vec<_>>()
        .join("-");
    let trimmed: String = cleaned.chars().take(40).collect();
    let trimmed = trimmed.trim_matches('-');
    if trimmed.is_empty() { "image".into() } else { trimmed.into() }
}

/// Stable digest of a card's title and spec, recorded on completed agent turns so a resumed
/// session sees edits made to the brief since its last turn.
pub fn spec_hash(title: &str, spec: &str) -> String {
    let mut h = Sha1::new();
    h.update(title.as_bytes());
    h.update(b"\0");
    h.update(spec.as_bytes());
    let digest = h.finalize();
    format!(
        "{:02x}{:02x}{:02x}{:02x}{:02x}{:02x}{:02x}{:02x}",
        digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7]
    )
}

fn short_hash(bytes: &[u8]) -> String {
    let digest = Sha1::digest(bytes);
    format!("{:02x}{:02x}{:02x}", digest[0], digest[1], digest[2])
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::machine::{JobKind, Stage};

    pub fn temp(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("wc-orch-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&d);
        d
    }

    #[test]
    fn the_journal_is_the_state() -> Result<()> {
        let store = Store::open(temp("journal"))?;
        let id = "a".parse()?;
        store.record(&id, Event::Granted { tries: 3, answer: None })?;
        store.record(&id, Event::Launched { job: "1".into(), kind: JobKind::Work, slot: "slot-1".into() })?;
        store.record(&id, Event::Finished {
            job: "1".into(),
            outcome: Outcome::Revision(crate::machine::Revision {
                branch: "orch/a".into(), base: "b".into(), requirements: Default::default(),
                session: None,
                head: "h".into(),
                ahead: 1,
                diff: crate::machine::DiffStat::default(),
                summary: String::new(),
                attachments: vec![],
                outputs: Default::default(),
                plan: None,
                spec_hash: None,
            }),
            tokens: 0,
        })?;
        assert_eq!(store.state(&id)?.stage, Stage::Gate { gate: crate::model::Gate::Checks });
        assert_eq!(store.journal(&id)?.len(), 3);
        Ok(())
    }

    #[test]
    fn journal_only_absence_means_new() -> Result<()> {
        let store = Store::open(temp("broken-journal"))?;
        let task = Task::new("sample".parse()?, "Sample");
        let id = &task.id;
        let path = store.journal_path(id);
        assert!(store.journal(id)?.is_empty());
        assert_eq!(store.state(id)?, TaskState::fold([]));

        fs::create_dir(&path)?;
        assert!(store.state(id).unwrap_err().to_string().contains("journal of sample"));
        fs::remove_dir(&path)?;
        fs::write(&path, [])?;
        assert!(store.journal(id).unwrap_err().to_string().contains("empty"));
        fs::remove_file(&path)?;

        store.record(id, Event::Stopped { tokens: 23 })?;
        let prefix = fs::read(&path)?;
        for (tail, cause) in [
            (&b"\xff\n"[..], "UTF-8"),
            (b"{\"ts\":", "truncated"),
            (b"{\"ts\":\n", "truncated JSON"),
            (b"{\"ts\":1,\"event\":\"archived\"}", "missing newline"),
            (b"bad\n", "expected"),
        ] {
            let bytes = [prefix.as_slice(), tail].concat();
            fs::write(&path, &bytes)?;
            let reason = store.journal(id).unwrap_err().to_string();
            assert!(reason.contains("journal of sample, line 2") && reason.contains(cause), "{reason}");
            assert_eq!(store.state(id).unwrap_err().to_string(), reason);
            let (state, entries) = store.snapshot(id);
            assert_eq!(state.stage, Stage::Broken { reason });
            assert_eq!(state.next_job(), None);
            assert_eq!(entries.len(), 1);
            assert_eq!(entries[0].event, Event::Stopped { tokens: 23 });
            assert!(store.record(id, Event::Archived).is_err());
            assert_eq!(fs::read(&path)?, bytes);
        }
        Ok(())
    }

    #[test]
    fn queue_rejects_invalid_card_ids() -> Result<()> {
        let store = Store::open(temp("invalid-ids"))?;
        for id in ["", ".", "..", "../a", "a/b", r"a\b", "c:drive", "a.", "a ", "A", "nul", "com1", "lpt9", &"a".repeat(256)] {
            for fields in [format!("id = '{id}'"), format!("id = 'a'\ndepends_on = ['{id}']")] {
                fs::write(store.queue_path(), format!("[[tasks]]\ntitle = 'A'\n{fields}\n"))?;
                let err = store.queue().unwrap_err();
                assert!(format!("{err:#}").contains("invalid card id"), "{fields}: {err:#}");
            }
        }
        fs::remove_dir_all(store.root)?;
        Ok(())
    }

    #[test]
    fn a_missing_queue_is_empty_and_player_edits_round_trip() -> Result<()> {
        let store = Store::open(temp("queue"))?;
        assert!(store.queue()?.tasks.is_empty());
        store.edit_queue(|q| {
            q.tasks.push(Task { priority: "P0".into(), ..Task::new("x".parse()?, "X") });
            Ok(())
        })?;
        assert_eq!(store.queue()?.tasks[0].priority, "P0");
        Ok(())
    }

    #[test]
    fn a_slot_file_is_cleared_only_by_its_own_job() -> Result<()> {
        let store = Store::open(temp("slots"))?;
        store.locked(|w| {
            w.set_slot_live("slot-1", &SlotLive { job: "a".into(), ..Default::default() });
            w.release("slot-1", "b", [])?;
            assert!(w.slot_live("slot-1").is_some());
            w.release("slot-1", "a", [])?;
            assert!(w.slot_live("slot-1").is_none());
            Ok(())
        })
    }

    #[test]
    fn latest_said_matches_only_the_requested_job_even_behind_many_commands() -> Result<()> {
        let store = Store::open(temp("latest-said"))?;
        let id = "c".parse()?;
        store.locked(|w| {
            w.feed(&id, Some("j1"), "info", "old reviewer verdict");
            w.feed(&id, Some("j1"), "said", "old job spoke");
            w.feed(&id, Some("j2"), "said", "first narration");
            w.feed(&id, Some("j2"), "said", "latest narration");
            for i in 0..20 {
                w.feed(&id, Some("j2"), "ran", format!("cmd {i}"));
            }
            Ok(())
        })?;
        assert_eq!(store.latest_said(&id, "j2").as_deref(), Some("latest narration"));
        assert_eq!(store.latest_said(&id, "j3"), None, "another job's said never leaks");
        assert_eq!(store.latest_said(&"missing".parse()?, "j2"), None);
        Ok(())
    }

    #[test]
    fn attachments_sniff_sanitize_order_and_guard_paths() -> Result<()> {
        let store = Store::open(temp("attachments"))?;
        let png = b"\x89PNG\r\n\x1a\nfake-png";
        let jpg = b"\xFF\xD8\xFF\xE0fake-jpg";
        let webp = b"RIFF\x00\x00\x00\x00WEBPvp8 ";
        let gif = b"GIF89afake-gif";

        let [one, two, three, four] = ["c1", "c2", "c3", "c4"].map(|s| s.parse().unwrap());
        let batch = store.locked(|store| {
            store.add_attachments(
                &one,
                &[(r"C:\Users\me\My Screenshot (1).PNG", png), ("photo.jpeg", jpg), ("", webp), ("anim.gif", gif)],
            )
        })?;
        let [a1, a2, a3, a4] = batch.as_slice() else { panic!("{batch:?}") };
        assert!(a1.name.starts_with("01-my-screenshot-1-") && a1.name.ends_with(".png"), "{}", a1.name);
        assert_eq!(a1.mime, "image/png");
        assert!(a2.name.starts_with("02-photo-") && a2.name.ends_with(".jpg"), "{}", a2.name);
        assert!(a3.name.starts_with("03-image-") && a3.name.ends_with(".webp"), "{}", a3.name);
        assert!(a4.name.starts_with("04-anim-") && a4.name.ends_with(".gif"), "{}", a4.name);

        let list = store.attachments(&one);
        assert_eq!(list.iter().map(|a| a.name.as_str()).collect::<Vec<_>>(), vec![a1.name.as_str(), a2.name.as_str(), a3.name.as_str(), a4.name.as_str()]);
        let (read_bytes, read_mime) = store.read_attachment(&one, &a1.name)?;
        assert_eq!((read_bytes.as_slice(), read_mime), (png.as_slice(), "image/png"));

        // Reject non-image payloads, empty payloads, and path traversal.
        assert!(store.locked(|store| store.add_attachments(&one, &[("evil.html", b"<script>alert(1)</script>")])).is_err());
        assert!(store.locked(|store| store.add_attachments(&one, &[("empty.png", b"")])).is_err());
        assert!(store.read_attachment(&one, "../secret.png").is_err());
        assert!(store.read_attachment(&one, "evil.html").is_err());

        // Removing all attachments cleans up the empty directory; re-uploading different bytes gets a new hash.
        for a in &list {
            store.locked(|store| store.remove_attachment(&one, &a.name))?;
        }
        assert!(store.attachments(&one).is_empty());
        assert!(!store.attachments_dir(&one).exists());
        let a_new = store
            .locked(|store| store.add_attachments(&one, &[("My Screenshot (1).PNG", b"\x89PNG\r\n\x1a\ndifferent")]))?
            .pop()
            .unwrap();
        assert_ne!(a_new.name, a1.name, "different content produces a distinct filename");

        // Batch validation rejects the whole batch before writing any file.
        assert!(store.locked(|store| store.add_attachments(&two, &[("ok.png", png), ("bad.bmp", b"BM\x00\x00")])).is_err());
        assert!(!store.attachments_dir(&two).exists(), "failed batch leaves no partial files");

        // Staging and committing moves staged files atomically into attachments/<id>/.
        let staged = store.locked(|w| w.stage_attachment("shot.png", png))?;
        assert!(staged.name.starts_with("staged-") && store.root.join("tmp").join(&staged.name).is_file());
        store.locked(|store| store.commit_staged(&three, std::slice::from_ref(&staged.name)))?;
        let c3 = store.attachments(&three);
        assert_eq!(c3.len(), 1);
        assert!(c3[0].name.starts_with("01-shot-") && c3[0].name.ends_with(".png"));
        assert!(!store.root.join("tmp").join(&staged.name).exists());
        assert!(store.locked(|store| store.commit_staged(&three, &["../evil.png".into()])).is_err());

        // Sequence sorting orders numerically past 99 (`11-...` before `100-...`) and puts unnumbered last.
        fs::write(store.attachments_dir(&three).join("11-mid.png"), png)?;
        fs::write(store.attachments_dir(&three).join("100-late.png"), png)?;
        fs::write(store.attachments_dir(&three).join("manual.png"), png)?;
        let ordered: Vec<String> = store.attachments(&three).into_iter().map(|a| a.name).collect();
        assert_eq!(ordered, vec![c3[0].name.clone(), "11-mid.png".into(), "100-late.png".into(), "manual.png".into()]);

        // If a later rename fails mid-batch (duplicate staged name fails on second move), earlier moves roll back.
        let s1 = store.locked(|w| w.stage_attachment("one.png", png))?;
        assert!(store.locked(|store| store.commit_staged(&four, &[s1.name.clone(), s1.name.clone()])).is_err());
        assert!(store.root.join("tmp").join(&s1.name).is_file(), "rolled back into tmp/");
        assert!(!store.attachments_dir(&four).exists(), "new attachment dir removed on rollback");
        Ok(())
    }

    #[test]
    fn outputs_seed_list_read_and_guard_paths() -> Result<()> {
        let store = Store::open(temp("outputs"))?;
        let one = "c1".parse()?;
        let j1 = store.locked(|w| w.prepare_outputs_dir(&one, "job-1", None))?;
        fs::write(j1.join("report.md"), "# v1\n")?;
        fs::create_dir_all(j1.join("sub"))?;
        fs::write(j1.join("sub").join("shot.png"), b"\x89PNG\r\n\x1a\npng")?;
        fs::write(j1.join(".hidden"), "ignored")?;
        assert_eq!(store.publish_fixture(&one, "job-1")?, vec!["report.md", "sub/shot.png"]);

        // A changed scratch copy cannot affect either publication or the next turn.
        fs::write(j1.join("report.md"), "replacement")?;
        let j2 = store.locked(|w| w.prepare_outputs_dir(&one, "job-2", Some("job-1")))?;
        assert_eq!(fs::read(j2.join("report.md"))?, b"# v1\n");
        fs::write(j2.join("report.md"), "# v2\n")?;
        fs::write(j2.join("demo.html"), "<h1>hi</h1>")?;
        assert_eq!(store.publish_fixture(&one, "job-2")?, vec!["demo.html", "report.md", "sub/shot.png"]);
        assert_eq!(store.read_output(&one, "job-1", "report.md")?, (b"# v1\n".to_vec(), "text/markdown; charset=utf-8"));
        assert_eq!(store.read_output(&one, "job-2", "report.md")?, (b"# v2\n".to_vec(), "text/markdown; charset=utf-8"));
        assert_eq!(store.read_output(&one, "job-2", "demo.html")?, (b"<h1>hi</h1>".to_vec(), "text/html; charset=utf-8"));
        assert_eq!(store.read_output(&one, "job-2", "sub/shot.png")?, (b"\x89PNG\r\n\x1a\npng".to_vec(), "image/png"));

        // Guard rejects traversal, backslashes, dotfiles, and missing files.
        for bad in ["../job-1/report.md", "sub/../report.md", r"sub\shot.png", ".hidden", "", "missing.md"] {
            assert!(store.read_output(&one, "job-2", bad).is_err(), "{bad}");
        }
        assert!(store.read_output(&one, "..", "report.md").is_err());
        Ok(())
    }
}
