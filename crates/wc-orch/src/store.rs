//! The orchestration directory. Each file has one writer:
//! - `queue.toml`, `specs/<id>.md`, `attachments/<id>/*`: the player (and the board's player commands).
//! - `journal/<id>.jsonl`: a card's lifecycle events, the only record of its progress.
//! - `feeds/<id>.jsonl`: what a card's jobs are doing, for people to read; never read for decisions.
//! - `jobs/<job>.json`: the runner, describing one job for the process that runs it.
//! - `slots/<slot>.json`: the job running in that slot, while it runs.
//! - `logs/<job>.log`: a job's full command output.
use crate::{
    machine::{Event, Rules, TaskState},
    model::{Policy, QueueFile, Task},
};
use anyhow::{Context, Result, bail};
use serde::{Deserialize, Serialize};
use sha1::{Digest, Sha1};
use std::{
    fs::{self, File, OpenOptions},
    io::Write,
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};

/// Maximum size of one uploaded image attachment (10 MiB).
pub const MAX_ATTACHMENT_BYTES: usize = 10 * 1024 * 1024;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Attachment {
    pub name: String,
    pub mime: String,
    pub bytes: u64,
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
        for d in ["journal", "feeds", "jobs", "slots", "logs", "specs", "attachments"] {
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
        let text = fs::read_to_string(self.root.join("feeds").join(format!("{id}.jsonl"))).unwrap_or_default();
        let lines: Vec<FeedLine> = text.lines().filter_map(|l| serde_json::from_str(l).ok()).collect();
        lines[lines.len().saturating_sub(n)..].to_vec()
    }

    /// The latest `said` message written by `job` in `id`'s feed.
    pub fn latest_said(&self, id: &str, job: &str) -> Option<String> {
        let text = fs::read_to_string(self.root.join("feeds").join(format!("{id}.jsonl"))).ok()?;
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
        let _ = fs::remove_dir_all(self.attachments_dir(id));
        Ok(())
    }

    pub fn attachments_dir(&self, id: &str) -> PathBuf {
        self.root.join("attachments").join(id)
    }

    /// Every valid image attached to card `id`, sorted by filename (upload order).
    pub fn attachments(&self, id: &str) -> Vec<Attachment> {
        if !safe_segment(id) {
            return Vec::new();
        }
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
        out.sort_by(|a, b| a.name.cmp(&b.name));
        out
    }

    /// Save one image under `attachments/<id>/`, sniffing format from magic bytes.
    pub fn add_attachment(&self, id: &str, filename: &str, bytes: &[u8]) -> Result<Attachment> {
        self.locked(|| self.add_attachment_holding_lock(id, filename, bytes))
    }

    /// Caller holds `.lock`.
    pub fn add_attachment_holding_lock(&self, id: &str, filename: &str, bytes: &[u8]) -> Result<Attachment> {
        if !safe_segment(id) {
            bail!("invalid card id {id:?}");
        }
        if bytes.is_empty() {
            bail!("attachment is empty");
        }
        if bytes.len() > MAX_ATTACHMENT_BYTES {
            bail!("attachment exceeds {} MiB limit", MAX_ATTACHMENT_BYTES / (1024 * 1024));
        }
        let (ext, mime) = sniff_image(bytes)?;
        let dir = self.attachments_dir(id);
        fs::create_dir_all(&dir).with_context(|| format!("creating {}", dir.display()))?;
        let next = fs::read_dir(&dir)
            .ok()
            .into_iter()
            .flatten()
            .flatten()
            .filter_map(|e| e.file_name().to_str()?.split('-').next()?.parse::<u32>().ok())
            .max()
            .unwrap_or(0)
            + 1;
        let stem = clean_stem(filename);
        let hash = short_hash(bytes);
        let name = format!("{next:02}-{stem}-{hash}.{ext}");
        write_atomic(&dir.join(&name), bytes)?;
        Ok(Attachment { name, mime: mime.into(), bytes: bytes.len() as u64 })
    }

    /// Read an attached image's bytes and MIME type; rejects any path traversal or non-image name.
    pub fn read_attachment(&self, id: &str, name: &str) -> Result<(Vec<u8>, &'static str)> {
        let (path, mime) = self.checked_attachment_path(id, name)?;
        let bytes = fs::read(&path).with_context(|| format!("reading attachment {id}/{name}"))?;
        Ok((bytes, mime))
    }

    /// Remove an attached image from `attachments/<id>/`.
    pub fn remove_attachment(&self, id: &str, name: &str) -> Result<()> {
        let (path, _) = self.checked_attachment_path(id, name)?;
        self.locked(|| {
            fs::remove_file(&path).with_context(|| format!("removing attachment {id}/{name}"))?;
            let dir = self.attachments_dir(id);
            if fs::read_dir(&dir).ok().is_some_and(|mut it| it.next().is_none()) {
                let _ = fs::remove_dir(dir);
            }
            Ok(())
        })
    }

    fn checked_attachment_path(&self, id: &str, name: &str) -> Result<(PathBuf, &'static str)> {
        if !safe_segment(id) || !safe_segment(name) {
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

fn safe_segment(s: &str) -> bool {
    !s.is_empty() && !s.starts_with('.') && !s.contains(['/', '\\', ':', '\0']) && !s.contains("..")
}

fn mime_for_name(name: &str) -> Option<&'static str> {
    let ext = Path::new(name).extension()?.to_str()?.to_ascii_lowercase();
    match ext.as_str() {
        "png" => Some("image/png"),
        "jpg" | "jpeg" => Some("image/jpeg"),
        "webp" => Some("image/webp"),
        "gif" => Some("image/gif"),
        _ => None,
    }
}

/// Sniff image format from magic bytes so non-image payloads can never be stored or served.
pub fn sniff_image(bytes: &[u8]) -> Result<(&'static str, &'static str)> {
    if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        Ok(("png", "image/png"))
    } else if bytes.starts_with(&[0xFF, 0xD8, 0xFF]) {
        Ok(("jpg", "image/jpeg"))
    } else if bytes.starts_with(b"GIF87a") || bytes.starts_with(b"GIF89a") {
        Ok(("gif", "image/gif"))
    } else if bytes.len() >= 12 && &bytes[0..4] == b"RIFF" && &bytes[8..12] == b"WEBP" {
        Ok(("webp", "image/webp"))
    } else {
        bail!("unsupported image format (expected PNG, JPEG, WebP, or GIF)")
    }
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

fn short_hash(bytes: &[u8]) -> String {
    let digest = Sha1::digest(bytes);
    format!("{:02x}{:02x}{:02x}", digest[0], digest[1], digest[2])
}

pub(crate) fn b64_encode(input: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(input.len().div_ceil(3) * 4);
    for chunk in input.chunks(3) {
        let b0 = chunk[0] as u32;
        let b1 = *chunk.get(1).unwrap_or(&0) as u32;
        let b2 = *chunk.get(2).unwrap_or(&0) as u32;
        let n = (b0 << 16) | (b1 << 8) | b2;
        out.push(T[((n >> 18) & 63) as usize] as char);
        out.push(T[((n >> 12) & 63) as usize] as char);
        out.push(if chunk.len() > 1 { T[((n >> 6) & 63) as usize] as char } else { '=' });
        out.push(if chunk.len() > 2 { T[(n & 63) as usize] as char } else { '=' });
    }
    out
}

pub(crate) fn b64_decode(input: &str) -> Result<Vec<u8>> {
    let mut out = Vec::with_capacity(input.len() * 3 / 4);
    let mut buf: u32 = 0;
    let mut bits: u8 = 0;
    for b in input.bytes() {
        let v = match b {
            b'A'..=b'Z' => b - b'A',
            b'a'..=b'z' => b - b'a' + 26,
            b'0'..=b'9' => b - b'0' + 52,
            b'+' => 62,
            b'/' => 63,
            b'=' | b'\r' | b'\n' | b' ' | b'\t' => continue,
            _ => bail!("invalid base64 byte {b}"),
        };
        buf = (buf << 6) | (v as u32);
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push((buf >> bits) as u8);
            buf &= (1u32 << bits) - 1;
        }
    }
    Ok(out)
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
        store.record("a", Event::Finished { job: "1".into(), outcome: Outcome::Worked { session: None, head: "h".into(), summary: String::new(), attachments: vec![] } })?;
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
    fn latest_said_matches_only_the_requested_job_even_behind_many_commands() -> Result<()> {
        let store = Store::open(temp("latest-said"))?;
        store.feed("c", Some("j1"), "info", "old reviewer verdict");
        store.feed("c", Some("j1"), "said", "old job spoke");
        store.feed("c", Some("j2"), "said", "first narration");
        store.feed("c", Some("j2"), "said", "latest narration");
        for i in 0..20 {
            store.feed("c", Some("j2"), "ran", format!("cmd {i}"));
        }
        assert_eq!(store.latest_said("c", "j2").as_deref(), Some("latest narration"));
        assert_eq!(store.latest_said("c", "j3"), None, "another job's said never leaks");
        assert_eq!(store.latest_said("missing", "j2"), None);
        Ok(())
    }

    #[test]
    fn attachments_sniff_sanitize_order_and_guard_paths() -> Result<()> {
        let store = Store::open(temp("attachments"))?;
        let png = b"\x89PNG\r\n\x1a\nfake-png";
        let jpg = b"\xFF\xD8\xFF\xE0fake-jpg";
        let webp = b"RIFF\x00\x00\x00\x00WEBPvp8 ";
        let gif = b"GIF89afake-gif";

        let a1 = store.add_attachment("c1", r"C:\Users\me\My Screenshot (1).PNG", png)?;
        assert!(a1.name.starts_with("01-my-screenshot-1-") && a1.name.ends_with(".png"), "{}", a1.name);
        assert_eq!(a1.mime, "image/png");
        let a2 = store.add_attachment("c1", "photo.jpeg", jpg)?;
        assert!(a2.name.starts_with("02-photo-") && a2.name.ends_with(".jpg"), "{}", a2.name);
        let a3 = store.add_attachment("c1", "", webp)?;
        assert!(a3.name.starts_with("03-image-") && a3.name.ends_with(".webp"), "{}", a3.name);
        let a4 = store.add_attachment("c1", "anim.gif", gif)?;
        assert!(a4.name.starts_with("04-anim-") && a4.name.ends_with(".gif"), "{}", a4.name);

        let list = store.attachments("c1");
        assert_eq!(list.iter().map(|a| a.name.as_str()).collect::<Vec<_>>(), vec![a1.name.as_str(), a2.name.as_str(), a3.name.as_str(), a4.name.as_str()]);
        let (read_bytes, read_mime) = store.read_attachment("c1", &a1.name)?;
        assert_eq!((read_bytes.as_slice(), read_mime), (png.as_slice(), "image/png"));

        // Reject non-image payloads, empty payloads, and path traversal.
        assert!(store.add_attachment("c1", "evil.html", b"<script>alert(1)</script>").is_err());
        assert!(store.add_attachment("c1", "empty.png", b"").is_err());
        assert!(store.read_attachment("..", &a1.name).is_err());
        assert!(store.read_attachment("c1", "../secret.png").is_err());
        assert!(store.read_attachment("c1", "evil.html").is_err());

        // Removing all attachments cleans up the empty directory; re-uploading different bytes gets a new hash.
        for a in &list {
            store.remove_attachment("c1", &a.name)?;
        }
        assert!(store.attachments("c1").is_empty());
        assert!(!store.attachments_dir("c1").exists());
        let a_new = store.add_attachment("c1", "My Screenshot (1).PNG", b"\x89PNG\r\n\x1a\ndifferent")?;
        assert_ne!(a_new.name, a1.name, "different content produces a distinct filename");
        Ok(())
    }

    #[test]
    fn base64_roundtrip_matches_rfc_vectors() {
        assert_eq!(b64_encode(b"hello world"), "aGVsbG8gd29ybGQ=");
        assert_eq!(b64_decode("aGVsbG8gd29ybGQ=").unwrap(), b"hello world");
        assert_eq!(b64_encode(b"a"), "YQ==");
        assert_eq!(b64_decode("YQ==").unwrap(), b"a");
    }
}
