//! One snapshot for account polls, completed turns and compactions.
use std::{
    collections::BTreeSet, fs,
    sync::{LazyLock, Mutex, atomic::Ordering},
    thread,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};
use crate::{channel, stream, wire::{self, Reading}};
use wow_companion_settings::{Settings, platform, tool};
use wow_companion_voice::Roster;

const SNAPSHOT_TIMEOUT: Duration = Duration::from_secs(25);

fn snapshot() -> Option<Vec<Reading>> {
    let mut cmd = tool("agent_usage.py", &[]);
    let cfg = Settings::read().ok()?;
    let roster = Roster::read(&cfg);
    let slots: Vec<_> = roster.active.iter().map(|slot| {
        let s = slot.wire();
        let agent = crate::conversation::selection(&cfg, s);
        (s, agent.cli, agent.model.unwrap_or_default())
    }).collect();
    let state_dir = Settings::path()?.parent()?.to_path_buf();
    cmd.arg(&state_dir).arg(serde_json::to_string(&slots).ok()?);
    let engines: std::collections::BTreeMap<_, _> = crate::conversation::catalogs()
        .map(|e| (e.cli, platform::find_program(e.cli).unwrap_or_default())).collect();
    cmd.arg(serde_json::to_string(&engines).ok()?);
    let tmp = std::env::temp_dir().join(format!("wc-usage-{}", std::process::id()));
    let _ = fs::create_dir_all(&tmp);
    let (in_p, out_p, err_p) = (tmp.join("in"), tmp.join("out"), tmp.join("err"));
    let _ = fs::write(&in_p, b"");
    let stdin = fs::File::open(&in_p).ok()?;
    let stdout_f = fs::File::create(&out_p).ok()?;
    let stderr_f = fs::File::create(&err_p).ok()?;
    const GB: u64 = 1 << 30;
    let (proc, tree) = platform::Contained::spawn_hidden(&cmd, &stdin, &stdout_f, &stderr_f, 2 * GB, 4 * GB, |_, _| Ok(())).ok()?;
    drop((stdin, stdout_f, stderr_f));
    let deadline = Instant::now() + SNAPSHOT_TIMEOUT;
    let ok = loop {
        if !proc.running() {
            break proc.exit_code() == Some(0);
        }
        if Instant::now() >= deadline || wow_companion_voice::SHUTDOWN.load(Ordering::SeqCst) {
            if let Err(err) = tree.terminate() { eprintln!("usage: {err}"); }
            break false;
        }
        thread::sleep(Duration::from_millis(100));
    };
    let stdout = fs::read(&out_p).unwrap_or_default();
    let stderr = fs::read(&err_p).unwrap_or_default();
    let _ = fs::remove_dir_all(&tmp);
    if !stderr.is_empty() { eprint!("{}", String::from_utf8_lossy(&stderr)); }
    if !ok { return None; }
    let mut rows: Vec<Reading> = serde_json::from_slice(&stdout).ok()?;
    // A provider can omit a row when quotas are unavailable.
    for (slot, (_, engine, _)) in roster.active.iter().zip(slots) {
        let slot = slot.key();
        if !rows.iter().any(|r| r.slot == slot) {
            rows.push(Reading::empty(slot, engine));
        }
    }
    Some(rows)
}

pub(crate) enum Context {
    Reset,
    Compacted(u64),
    Measured(u64, u64),
}

#[derive(Default)]
struct Usage {
    at: u64,
    rows: Vec<Reading>,
    changed: BTreeSet<String>,
}

static USAGE: LazyLock<Mutex<Usage>> = LazyLock::new(Default::default);

impl Usage {
    fn poll(&mut self, mut rows: Vec<Reading>) {
        // A turn can finish on a new slot or engine while the provider is polling.
        for current in self.rows.drain(..) {
            let changed = self.changed.contains(&current.slot);
            match rows.iter_mut().find(|r| r.slot == current.slot) {
                Some(row) if row.engine == current.engine => {
                    if changed || row.tokens.is_none() {
                        (row.tokens, row.window, row.estimated) = (current.tokens, current.window, current.estimated);
                    }
                }
                Some(row) if changed => *row = current,
                None if changed => rows.push(current),
                _ => {}
            }
        }
        self.rows = rows;
    }

    fn context(&mut self, slot: &str, engine: &str, size: Context) {
        let row = match self.rows.iter_mut().find(|r| r.slot == slot) {
            Some(r) => r,
            None => {
                self.rows.push(Reading::empty(slot, engine));
                self.rows.last_mut().unwrap()
            }
        };
        if row.engine != engine { *row = Reading::empty(slot, engine); }
        (row.tokens, row.window) = match size {
            Context::Reset => (None, None),
            Context::Compacted(tokens) => (Some(tokens), row.window),
            Context::Measured(tokens, window) => (Some(tokens), Some(window)),
        };
        row.estimated = false;
        self.changed.insert(slot.into());
    }

    fn publish(&mut self) {
        // Unix milliseconds order Mail and stream, including updates in one tick.
        let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_millis() as u64;
        self.at = now.max(self.at + 1);
        match wire::usage(self.at, &self.rows) {
            Ok((msg, bytes)) => channel::hold_then("usage", msg, channel::revision(), channel::Delivery::Ride,
                move || stream::usage(bytes)),
            Err(err) => eprintln!("usage: {err}"),
        }
    }
}

pub(crate) fn context(slot: &str, engine: &str, size: Context) {
    let mut usage = USAGE.lock().unwrap();
    usage.context(slot, engine, size);
    usage.publish();
}

pub(crate) fn start(ready: fn() -> bool) {
    thread::spawn(move || {
        let mut next = Instant::now();
        let mut settings_mtime = None;
        loop {
            if wow_companion_voice::SHUTDOWN.load(Ordering::SeqCst) {
                break;
            }
            if ready() && crate::game::running() {
                let mtime = Settings::path().and_then(|p| fs::metadata(p).ok()?.modified().ok());
                if mtime != settings_mtime {
                    settings_mtime = mtime;
                    next = Instant::now();
                }
                if Instant::now() >= next {
                    USAGE.lock().unwrap().changed.clear();
                    if let Some(rows) = snapshot() {
                        let mut usage = USAGE.lock().unwrap();
                        usage.poll(rows);
                        usage.publish();
                    }
                    next = Instant::now() + Duration::from_secs(180);
                }
            }
            thread::sleep(Duration::from_secs(4));
        }
    });
}

#[test]
fn polls_merge_quotas_without_reviving_a_reset_or_overwriting_a_newer_answer() {
    let mut usage = Usage::default();
    let sample = || serde_json::from_str(r#"[
        {"slot":"","engine":"codex","five":0,"fiveReset":100,"tokens":80,"window":100},
        {"slot":"l1","engine":"agy","week":40,"weekReset":200,"tokens":31,"window":100,"estimated":true},
        {"slot":"r1","engine":"claude"}
    ]"#).unwrap();
    usage.context("r1", "claude", Context::Measured(10, 200));
    usage.changed.clear();
    usage.context("", "codex", Context::Reset);
    usage.context("l1", "agy", Context::Measured(12, 100));
    usage.context("l2", "claude", Context::Measured(5, 100));
    usage.poll(sample());
    let body = wire::usage(1, &usage.rows).unwrap().0.lua();
    assert!(body.contains(r#"engine = "codex", five = 0, fiveReset = 100"#));
    assert!(body.contains("tokens = 12, window = 100, estimated = false }, week = 40, weekReset = 200"));
    assert!(body.contains("tokens = 10, window = 200, estimated = false"));
    assert!(body.contains("tokens = 5, window = 100, estimated = false"));
    usage.changed.clear();
    usage.context("r1", "codex", Context::Measured(7, 150));
    usage.poll(sample());
    let body = wire::usage(2, &usage.rows).unwrap().0.lua();
    assert!(body.contains("tokens = 31, window = 100, estimated = true"));
    assert!(body.contains(r#"slot = "r1", engine = "codex", context = { tokens = 7, window = 150"#));
    assert!(!body.contains("l2"));
}
