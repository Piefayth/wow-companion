//! `wc-orch up | down | startup`: keep the board, the runner, the in-game panel and the tunnel
//! running. The supervisor and its children run from a copy of this exe under `<dir>\bin`, so the
//! build output is never locked and a rebuild can always land; the supervisor watches the build
//! and hands over to a fresh copy of it. Jobs are their own processes: no restart touches them.
use crate::{os::{kill, pid_alive}, store::{Store, now}};
use anyhow::{Context, Result, bail};
use serde::{Deserialize, Serialize};
use std::{
    fs,
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    thread,
    time::{Duration, SystemTime},
};

const RUN_KEY: &str = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Run";
const STARTUP_NAME: &str = "WC-Orch";
const IDLE_NUDGE_DAYS: u64 = 7;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Options {
    pub port: u16,
    /// The companion panel the cards are pushed to.
    pub slot: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
struct StackState {
    supervisor: u32,
    started_at: u64,
    children: Vec<(String, u32)>,
}

fn state_path(store: &Store) -> PathBuf {
    store.root.join("stack.json")
}

fn modified(path: &Path) -> Option<SystemTime> {
    fs::metadata(path).and_then(|m| m.modified()).ok()
}

/// Copy the build at `build` into `<dir>\bin` and start the supervisor from the copy.
pub fn up(store: &Store, build: &Path, opts: &Options) -> Result<()> {
    let bin = store.root.join("bin");
    fs::create_dir_all(&bin)?;
    // Copies retired by earlier hand-overs go once nothing runs them.
    for e in fs::read_dir(&bin)?.flatten() {
        let _ = fs::remove_file(e.path());
    }
    let stamp = modified(build).and_then(|t| t.duration_since(SystemTime::UNIX_EPOCH).ok()).map_or(0, |d| d.as_nanos());
    let copy = bin.join(format!("wc-orch-{stamp:x}.exe"));
    fs::copy(build, &copy).with_context(|| format!("copying {} to {}", build.display(), copy.display()))?;
    let dir = store.root.to_string_lossy().into_owned();
    let (port, build_arg) = (opts.port.to_string(), build.to_string_lossy().into_owned());
    wc_tickets::start_detached(&copy, &["--dir", &dir, "supervise", "--from", &build_arg, "--port", &port, "--slot", &opts.slot], &[])?;
    println!("wc-orch stack starting from {} (board on port {port})", copy.display());
    Ok(())
}

/// The supervisor itself (`wc-orch supervise`), running from a copy.
pub fn supervise(store: &Store, build: &Path, opts: &Options) -> Result<()> {
    let _ = down(store);
    let me = std::env::current_exe()?;
    let dir = store.root.to_string_lossy().into_owned();
    let tunnel_config = store.root.join("cloudflared-wc-orch.yml");
    let mut specs: Vec<(&str, PathBuf, Vec<String>)> = vec![
        ("serve", me.clone(), vec!["--dir".into(), dir.clone(), "serve".into(), "--port".into(), opts.port.to_string()]),
        ("run", me.clone(), vec!["--dir".into(), dir.clone(), "run".into()]),
        ("panel", me.clone(), vec!["--dir".into(), dir.clone(), "panel-watch".into(), "--slot".into(), opts.slot.clone()]),
    ];
    if let Some(cloudflared) = find_cloudflared().filter(|_| tunnel_config.exists()) {
        let args = vec!["--config".into(), tunnel_config.to_string_lossy().into_owned(), "tunnel".into(), "run".into(), "wc-orch".into()];
        specs.push(("tunnel", cloudflared, args));
    }
    let mut children: Vec<(&str, Option<Child>)> = specs.iter().map(|(name, prog, args)| (*name, spawn(prog, args).ok())).collect();
    write_state(store, &children)?;
    let started_build = modified(build);
    let mut nudged = SystemTime::UNIX_EPOCH;
    loop {
        thread::sleep(Duration::from_secs(3));
        // A new build: a fresh supervisor from a fresh copy takes over (and stops this one).
        if modified(build).is_some_and(|t| Some(t) != started_build) {
            for (_, child) in &mut children {
                if let Some(c) = child {
                    kill(c.id());
                }
            }
            let _ = fs::remove_file(state_path(store));
            return up(store, build, opts);
        }
        let mut changed = false;
        for ((_, prog, args), (_, child)) in specs.iter().zip(&mut children) {
            if child.as_mut().is_none_or(|c| !matches!(c.try_wait(), Ok(None))) {
                *child = spawn(prog, args).ok();
                changed = true;
            }
        }
        if changed {
            write_state(store, &children)?;
        }
        if nudged.elapsed().map_or(true, |e| e >= Duration::from_secs(6 * 3600)) {
            nudged = SystemTime::now();
            let _ = maybe_idle_nudge(store);
        }
    }
}

fn spawn(prog: &Path, args: &[String]) -> Result<Child> {
    let mut cmd = Command::new(prog);
    cmd.args(args).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null());
    crate::exec::detach(&mut cmd);
    cmd.spawn().with_context(|| format!("starting {}", prog.display()))
}

fn write_state(store: &Store, children: &[(&str, Option<Child>)]) -> Result<()> {
    let state = StackState {
        supervisor: std::process::id(),
        started_at: now(),
        children: children.iter().filter_map(|(n, c)| c.as_ref().map(|c| ((*n).to_string(), c.id()))).collect(),
    };
    fs::write(state_path(store), serde_json::to_vec_pretty(&state)?)?;
    Ok(())
}

/// Stop the supervisor and its children (board, runner, panel, tunnel), each alone and never as
/// a tree: the jobs the runner started finish on their own, and a later runner picks their
/// results up.
pub fn down(store: &Store) -> Result<bool> {
    let Ok(text) = fs::read_to_string(state_path(store)) else {
        return Ok(false);
    };
    let _ = fs::remove_file(state_path(store));
    let Ok(st) = serde_json::from_str::<StackState>(&text) else {
        return Ok(false);
    };
    if st.supervisor != std::process::id() && pid_alive(st.supervisor) {
        kill(st.supervisor);
    }
    for (_, pid) in st.children {
        if pid_alive(pid) {
            kill(pid);
        }
    }
    Ok(true)
}

fn find_cloudflared() -> Option<PathBuf> {
    [r"C:\Program Files (x86)\cloudflared\cloudflared.exe", r"C:\Program Files\cloudflared\cloudflared.exe"]
        .into_iter()
        .map(PathBuf::from)
        .find(|p| p.exists())
        .or_else(|| which::which("cloudflared").ok())
}

/// Start the stack at sign-in (a user-level Run entry; no elevation).
pub fn startup_install(build: &Path, opts: &Options) -> Result<()> {
    let value = format!("\"{}\" up --port {} --slot {}", build.display(), opts.port, opts.slot);
    let out = Command::new("reg").args(["add", RUN_KEY, "/v", STARTUP_NAME, "/t", "REG_SZ", "/d", &value, "/f"]).output()?;
    if !out.status.success() {
        bail!("reg add failed: {}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
    }
    println!("{STARTUP_NAME} starts at sign-in; after {IDLE_NUDGE_DAYS} idle days it reminds you it still does.");
    Ok(())
}

pub fn startup_remove(store: &Store) -> Result<()> {
    let _ = down(store);
    let removed = Command::new("reg").args(["delete", RUN_KEY, "/v", STARTUP_NAME, "/f"]).output()?.status.success();
    println!("{}", if removed { "Removed the sign-in start and stopped the stack." } else { "No sign-in start was registered; stopped any running stack." });
    Ok(())
}

pub fn startup_status(store: &Store) -> Result<()> {
    let registered = Command::new("reg").args(["query", RUN_KEY, "/v", STARTUP_NAME]).output().is_ok_and(|o| o.status.success());
    let st = fs::read_to_string(state_path(store)).ok().and_then(|t| serde_json::from_str::<StackState>(&t).ok());
    let running = st.as_ref().is_some_and(|s| pid_alive(s.supervisor));
    println!("sign-in start: {registered} | stack running: {running} | idle days: {}", idle_days(store));
    for (name, pid) in st.into_iter().filter(|_| running).flat_map(|s| s.children) {
        println!("  {name:<8} pid {pid} alive {}", pid_alive(pid));
    }
    Ok(())
}

/// Days since any card's journal or feed last changed.
fn idle_days(store: &Store) -> u64 {
    let latest = ["journal", "feeds"]
        .iter()
        .flat_map(|d| fs::read_dir(store.root.join(d)).into_iter().flatten().flatten())
        .filter_map(|e| e.metadata().and_then(|m| m.modified()).ok())
        .max();
    latest.and_then(|t| t.elapsed().ok()).map_or(0, |e| e.as_secs() / 86_400)
}

fn maybe_idle_nudge(store: &Store) -> Result<()> {
    let days = idle_days(store);
    let stamp = store.root.join("last_nudge.txt");
    let last: u64 = fs::read_to_string(&stamp).ok().and_then(|s| s.trim().parse().ok()).unwrap_or(0);
    if days < IDLE_NUDGE_DAYS || now().saturating_sub(last) < IDLE_NUDGE_DAYS * 86_400 {
        return Ok(());
    }
    fs::write(&stamp, now().to_string())?;
    let body = format!("WC-Orch has been idle for {days} days and still starts at sign-in. Run `wc-orch startup remove` if you are done with wow-companion.");
    let script = format!(
        "Add-Type -AssemblyName System.Windows.Forms; $n = New-Object System.Windows.Forms.NotifyIcon; \
         $n.Icon = [System.Drawing.SystemIcons]::Information; $n.Visible = $true; \
         $n.ShowBalloonTip(10000, 'WC-Orch still starts at sign-in', '{}', [System.Windows.Forms.ToolTipIcon]::Info); \
         Start-Sleep -Seconds 11; $n.Dispose()",
        body.replace('\'', "''")
    );
    let mut cmd = Command::new("powershell");
    cmd.args(["-NoProfile", "-WindowStyle", "Hidden", "-Command", &script]).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null());
    crate::exec::detach(&mut cmd);
    let _ = cmd.spawn();
    Ok(())
}

