//! The chat footer follows the selected conversation. Account windows are read
//! once per configured provider, independently of the voice/channel heartbeat.
use std::{
    fs,
    sync::atomic::Ordering,
    thread,
    time::{Duration, Instant},
};
use crate::message::Msg;
use wow_companion_settings::{Settings, platform, tool};
use wow_companion_voice::Roster;

const SNAPSHOT_TIMEOUT: Duration = Duration::from_secs(25);

fn snapshot() -> Option<Msg> {
    let mut cmd = tool("agent_usage.py", &[]);
    let cfg = Settings::read().ok()?;
    let slots: Vec<(&str, &str, &str)> = Roster::read(&cfg).active.iter().map(|slot| {
        let s = slot.wire();
        let agent = crate::agent::engine::selection(&cfg, s);
        (s, agent.cli, agent.model.unwrap_or_default())
    }).collect();
    let state_dir = Settings::path()?.parent()?.to_path_buf();
    cmd.arg(&state_dir).arg(serde_json::to_string(&slots).ok()?);
    let engines: std::collections::BTreeMap<_, _> = crate::agent::engine::catalogs()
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
    let (proc, tree) = platform::Contained::spawn_hidden(&cmd, &stdin, &stdout_f, &stderr_f, 0x0800_0000 | 0x0000_0200, 2 * GB, 4 * GB, |_, _| Ok(())).ok()?;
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

pub(crate) fn start(ready: fn() -> bool) {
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
                            crate::channel::send(msg);
                            sent = Some(session);
                        }
                    }
                }
            }
            thread::sleep(Duration::from_secs(4));
        }
    });
}
