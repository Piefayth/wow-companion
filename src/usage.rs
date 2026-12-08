//! The chat footer follows the selected conversation. Account windows are read
//! once per configured provider, independently of the voice/channel heartbeat.
use std::{path::Path, thread, time::{Duration, Instant}};
use crate::message::Msg;
use wow_companion_settings::{Settings, platform, tool};

fn snapshot() -> Option<Msg> {
    let mut cmd = tool("agent_usage.py", &[]);
    let cfg = Settings::load();
    let slots = ["main", "l1", "l2", "r1", "r2", "quick"].map(|s| {
        (s, cfg.get(&format!("agent_cli_{s}")).unwrap_or("claude"),
            cfg.get(&format!("agent_model_{s}")).unwrap_or(""))
    });
    cmd.arg(Settings::path()?.parent()?).arg(serde_json::to_string(&slots).ok()?);
    for engine in ["claude", "codex", "agy"] {
        cmd.arg(platform::find_program(engine).unwrap_or_default());
    }
    let out = cmd.output().ok()?;
    if !out.stderr.is_empty() { eprint!("{}", String::from_utf8_lossy(&out.stderr)); }
    let rows: Vec<serde_json::Value> = serde_json::from_slice(&out.stdout).ok()?;
    let rows = rows.iter().filter_map(|row| {
        let mut msg = Msg::table().text("slot", row["slot"].as_str()?).text("engine", row["engine"].as_str()?);
        for key in ["context", "five", "week"] {
            if let Some(n) = row[key].as_u64().filter(|n| *n <= 100) { msg = msg.int(key, n); }
        }
        for key in ["tokens", "window", "fiveReset", "weekReset"] {
            if let Some(n) = row[key].as_u64() { msg = msg.int(key, n); }
        }
        Some(msg)
    }).collect();
    Some(Msg::new("usage").list("rows", rows))
}

pub(crate) fn start(addons: &Path, ready: fn() -> bool) {
    let addons = addons.to_owned();
    thread::spawn(move || {
        let mut sent = None;
        let mut next = Instant::now();
        let mut report = Msg::new("usage").list("rows", vec![]);
        loop {
            if ready() {
                if let Some(session) = crate::session::current().filter(|s| s.game.is_some()) {
                    if Instant::now() >= next {
                        report = snapshot().unwrap_or_else(|| Msg::new("usage").list("rows", vec![]));
                        sent = None;
                        next = Instant::now() + Duration::from_secs(180);
                    }
                    if sent.as_ref() != Some(&session) && ready() && crate::channel::send(&addons, &report).is_ok() {
                        sent = Some(session);
                    }
                }
            }
            thread::sleep(Duration::from_secs(4));
        }
    });
}
