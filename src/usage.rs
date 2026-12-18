//! One snapshot for account polls, completed turns and compactions.
use std::{
    collections::BTreeSet, fs,
    sync::{LazyLock, Mutex, atomic::Ordering},
    thread,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};
use crate::{channel, stream, wire::{self, Reading}};
use wow_companion_settings::Settings;
use wow_companion_voice::Roster;

mod providers;

fn snapshot() -> Option<Vec<Reading>> {
    let cfg = Settings::read().ok()?;
    let roster = Roster::read(&cfg);
    let agents: Vec<_> = roster.active.iter()
        .map(|slot| (slot.key(), crate::conversation::selection(&cfg, slot.wire()))).collect();
    let reports = thread::scope(|scope| {
        let mut jobs = std::collections::BTreeMap::new();
        for (_, agent) in &agents {
            jobs.entry(agent.cli).or_insert_with(|| scope.spawn(|| providers::poll(agent.cli)));
        }
        jobs.into_iter().map(|(cli, job)| (cli, job.join().unwrap())).collect::<std::collections::BTreeMap<_, _>>()
    });
    Some(agents.into_iter().map(|(slot, agent)| {
        reports[agent.cli].reading(slot, agent.cli, agent.model.unwrap_or_default())
    }).collect())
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
