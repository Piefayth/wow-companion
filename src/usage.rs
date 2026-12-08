//! The chat footer follows the selected conversation. Account windows are read
//! once per configured provider, independently of the voice/channel heartbeat.
use std::{
    fs,
    io::Read as _,
    path::Path,
    process::Stdio,
    sync::atomic::Ordering,
    thread,
    time::{Duration, Instant},
};
use crate::message::Msg;
use wow_companion_settings::{Settings, platform, tool};
use wow_companion_voice::Slot;

const SNAPSHOT_TIMEOUT: Duration = Duration::from_secs(25);

fn snapshot() -> Option<Msg> {
    let mut cmd = tool("agent_usage.py", &[]);
    let cfg = Settings::load();
    let slots: Vec<(&str, &str, &str)> = Slot::CONVERSATIONS.iter().map(|slot| {
        let s = Slot::named(slot.key());
        (s, cfg.get(&format!("agent_cli_{s}")).unwrap_or("claude"),
            cfg.get(&format!("agent_model_{s}")).unwrap_or(""))
    }).collect();
    cmd.arg(Settings::path()?.parent()?).arg(serde_json::to_string(&slots).ok()?);
    for engine in ["claude", "codex", "agy"] {
        cmd.arg(platform::find_program(engine).unwrap_or_default());
    }
    let mut child = cmd.stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().ok()?;
    let mut stdout_pipe = child.stdout.take()?;
    let mut stderr_pipe = child.stderr.take()?;
    let read_out = thread::spawn(move || {
        let mut buf = Vec::new();
        let _ = stdout_pipe.read_to_end(&mut buf);
        buf
    });
    let read_err = thread::spawn(move || {
        let mut buf = Vec::new();
        let _ = stderr_pipe.read_to_end(&mut buf);
        buf
    });
    let deadline = Instant::now() + SNAPSHOT_TIMEOUT;
    let status = loop {
        match child.try_wait() {
            Ok(Some(status)) => break Some(status),
            Ok(None) if Instant::now() >= deadline || wow_companion_voice::SHUTDOWN.load(Ordering::SeqCst) => {
                let _ = child.kill();
                let _ = child.wait();
                break None;
            }
            Ok(None) => thread::sleep(Duration::from_millis(100)),
            Err(_) => break None,
        }
    };
    let stdout = read_out.join().unwrap_or_default();
    let stderr = read_err.join().unwrap_or_default();
    if !stderr.is_empty() { eprint!("{}", String::from_utf8_lossy(&stderr)); }
    if !status.is_some_and(|s| s.success()) { return None; }
    let rows: Vec<serde_json::Value> = serde_json::from_slice(&stdout).ok()?;
    let rows = rows.iter().filter_map(|row| {
        let mut msg = Msg::table().text("slot", row["slot"].as_str()?).text("engine", row["engine"].as_str()?);
        for key in ["context", "five", "week"] {
            if let Some(n) = row[key].as_u64().filter(|n| *n <= 100) { msg = msg.int(key, n); }
        }
        for key in ["tokens", "window", "fiveReset", "weekReset"] {
            if let Some(n) = row[key].as_u64() { msg = msg.int(key, n); }
        }
        if row["estimated"].as_bool() == Some(true) { msg = msg.flag("estimated", true); }
        Some(msg)
    }).collect();
    Some(Msg::new("usage").list("rows", rows))
}

pub(crate) fn start(addons: &Path, ready: fn() -> bool) {
    let addons = addons.to_owned();
    thread::spawn(move || {
        let mut sent = None;
        let mut next = Instant::now();
        let mut report: Option<Msg> = None;
        let mut settings_mtime = None;
        loop {
            if wow_companion_voice::SHUTDOWN.load(Ordering::SeqCst) {
                break;
            }
            if ready() {
                if let Some(session) = crate::session::current().filter(|s| s.game.is_some()) {
                    let mtime = Settings::path().and_then(|p| fs::metadata(p).ok()?.modified().ok());
                    if mtime != settings_mtime {
                        settings_mtime = mtime;
                        next = Instant::now();
                    }
                    if Instant::now() >= next {
                        if let Some(fresh) = snapshot() {
                            report = Some(fresh);
                            sent = None;
                        }
                        next = Instant::now() + Duration::from_secs(180);
                    }
                    if let Some(ref msg) = report {
                        if sent.as_ref() != Some(&session) && ready() {
                            crate::channel::send(&addons, msg);
                            sent = Some(session);
                        }
                    }
                }
            }
            thread::sleep(Duration::from_secs(4));
        }
    });
}
