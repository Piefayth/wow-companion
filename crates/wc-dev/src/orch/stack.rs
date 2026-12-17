//! Persistent orchestration stack supervisor (`wc-dev orch up | down | startup install|remove|status`)
//! with an automatic 7-day idle Windows notification reminder so Sean never forgets it's auto-starting
//! once he moves on from the project.
use crate::orch::state::{Store, kill_pid, kill_process_tree, now_unix, pid_alive};
use anyhow::{Context, Result, bail};
use serde::{Deserialize, Serialize};
use std::{
    fs,
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    thread,
    time::{Duration, Instant},
};

const RUN_KEY: &str = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Run";
const TASK_NAME: &str = "WC-Orch";
const IDLE_NUDGE_DAYS: u64 = 7;
/// Children restarted onto a rebuilt wc-dev. `loop` spawns each slot and merge-queue as an
/// independent child process, so restarting `loop` onto a new binary never kills in-flight work.
const RELOAD_ON_REBUILD: [&str; 3] = ["serve", "panel-watch", "loop"];

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct StackState {
    pub supervisor_pid: u32,
    pub started_at: u64,
    pub port: u16,
    pub slot: String,
    pub with_loop: bool,
    pub children: Vec<ChildInfo>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ChildInfo {
    pub name: String,
    pub pid: u32,
}

fn stack_path(orch_dir: &Path) -> PathBuf {
    orch_dir.join("stack.json")
}

fn last_nudge_path(orch_dir: &Path) -> PathBuf {
    orch_dir.join("last_nudge.txt")
}

fn find_cloudflared() -> Option<PathBuf> {
    for p in [
        r"C:\Program Files (x86)\cloudflared\cloudflared.exe",
        r"C:\Program Files\cloudflared\cloudflared.exe",
    ] {
        let pb = PathBuf::from(p);
        if pb.exists() {
            return Some(pb);
        }
    }
    which::which("cloudflared").ok()
}

/// Supervise `serve`, `panel-watch`, `cloudflared` (if configured), and optional `run --loop`,
/// restarting any that exit and moving `RELOAD_ON_REBUILD` onto each newly installed wc-dev.
pub fn up(
    store: &Store,
    wc_dev_exe: &Path,
    port: u16,
    slot: &str,
    with_loop: bool,
    no_push: bool,
) -> Result<()> {
    // Stop any previous supervisor cleanly first.
    let _ = down(store);

    let cf_cfg = store.root.join("cloudflared-wc-orch.yml");
    let cf_exe = find_cloudflared().filter(|_| cf_cfg.exists());

    let mut specs: Vec<(&str, PathBuf, Vec<String>)> = vec![
        (
            "serve",
            wc_dev_exe.to_path_buf(),
            vec![
                "orch".into(),
                "--dir".into(),
                store.root.to_string_lossy().into_owned(),
                "--pool".into(),
                store.pool.to_string_lossy().into_owned(),
                "serve".into(),
                "--port".into(),
                port.to_string(),
            ],
        ),
        (
            "panel-watch",
            wc_dev_exe.to_path_buf(),
            vec![
                "orch".into(),
                "--dir".into(),
                store.root.to_string_lossy().into_owned(),
                "--pool".into(),
                store.pool.to_string_lossy().into_owned(),
                "panel-watch".into(),
                "--slot".into(),
                slot.to_string(),
            ],
        ),
    ];

    if let Some(cf) = cf_exe {
        specs.push((
            "cloudflared",
            cf,
            vec![
                "--config".into(),
                cf_cfg.to_string_lossy().into_owned(),
                "tunnel".into(),
                "run".into(),
                "wc-orch".into(),
            ],
        ));
    }

    if with_loop {
        let mut args = vec![
            "orch".into(),
            "--dir".into(),
            store.root.to_string_lossy().into_owned(),
            "--pool".into(),
            store.pool.to_string_lossy().into_owned(),
            "run".into(),
            "--loop".into(),
        ];
        if no_push {
            args.push("--no-push".into());
        }
        specs.push(("loop", wc_dev_exe.to_path_buf(), args));
    }

    let mut running: Vec<(&str, PathBuf, Vec<String>, Option<Child>)> = specs
        .into_iter()
        .map(|(name, prog, args)| {
            let child = spawn_child(&prog, &args).ok();
            (name, prog, args, child)
        })
        .collect();

    write_stack_state(store, port, slot, with_loop, &running)?;
    println!(
        "WC-Orch stack running (supervisor pid={}, port={port}, slot={slot}, loop={with_loop})",
        std::process::id()
    );

    let built = |exe: &Path| fs::metadata(exe).and_then(|m| m.modified()).ok();
    let mut running_build = built(wc_dev_exe);
    let mut last_idle_check = Instant::now() - Duration::from_secs(86_400);
    loop {
        // bootstrap.rs installs by renames, so the path names the new binary as soon as it exists.
        if let Some(now) = built(wc_dev_exe)
            && Some(now) != running_build
        {
            running_build = Some(now);
            for (name, _, _, child_opt) in &mut running {
                if RELOAD_ON_REBUILD.contains(name)
                    && let Some(ch) = child_opt
                {
                    eprintln!("[orch up] wc-dev rebuilt; restarting `{name}`...");
                    let _ = ch.kill();
                    let _ = ch.wait();
                }
            }
        }
        if last_idle_check.elapsed() >= Duration::from_secs(3600 * 6) {
            let _ = maybe_idle_nudge(store);
            last_idle_check = Instant::now();
        }
        let mut changed = false;
        for (name, prog, args, child_opt) in &mut running {
            let needs_restart = match child_opt {
                Some(ch) => matches!(ch.try_wait(), Ok(Some(_))),
                None => true,
            };
            if needs_restart {
                eprintln!("[orch up] restarting child `{name}`...");
                *child_opt = spawn_child(prog, args).ok();
                changed = true;
            }
        }
        if changed {
            let _ = write_stack_state(store, port, slot, with_loop, &running);
        }
        thread::sleep(Duration::from_secs(3));
    }
}

fn spawn_child(prog: &Path, args: &[String]) -> Result<Child> {
    let mut cmd = Command::new(prog);
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    cmd.spawn()
        .with_context(|| format!("spawning {}", prog.display()))
}

fn write_stack_state(
    store: &Store,
    port: u16,
    slot: &str,
    with_loop: bool,
    running: &[(&str, PathBuf, Vec<String>, Option<Child>)],
) -> Result<()> {
    let state = StackState {
        supervisor_pid: std::process::id(),
        started_at: now_unix(),
        port,
        slot: slot.to_string(),
        with_loop,
        children: running
            .iter()
            .filter_map(|(name, _, _, ch)| {
                ch.as_ref().map(|c| ChildInfo {
                    name: (*name).to_string(),
                    pid: c.id(),
                })
            })
            .collect(),
    };
    let text = serde_json::to_string_pretty(&state)?;
    fs::write(stack_path(&store.root), text)?;
    Ok(())
}

pub fn down(store: &Store) -> Result<bool> {
    let path = stack_path(&store.root);
    let Ok(text) = fs::read_to_string(&path) else {
        return Ok(false);
    };
    let Ok(st) = serde_json::from_str::<StackState>(&text) else {
        let _ = fs::remove_file(&path);
        return Ok(false);
    };
    if st.supervisor_pid != std::process::id() && pid_alive(st.supervisor_pid) {
        let _ = kill_pid(st.supervisor_pid);
    }
    for ch in &st.children {
        if pid_alive(ch.pid) {
            let _ = kill_pid(ch.pid);
        }
    }
    // Tear down any independent per-slot runner processes & their child trees cleanly on explicit `orch down`.
    if let Ok(rt) = store.load_runtime() {
        for slot in rt.slots.values() {
            if let Some(pid) = slot.pid
                && pid_alive(pid)
            {
                let _ = kill_process_tree(pid);
            }
            if let Some(owner) = slot.owner_pid
                && owner != std::process::id()
                && pid_alive(owner)
            {
                let _ = kill_process_tree(owner);
            }
        }
    }
    let _ = fs::remove_file(&path);
    let _ = store.reap_dead_slots();
    Ok(true)
}

/// Register a user-level Windows logon entry (`HKCU\...\Run\WC-Orch`) to launch `wc-dev orch up`
/// silently at sign-in (no admin elevation required).
pub fn startup_install(
    wc_dev_exe: &Path,
    port: u16,
    slot: &str,
    with_loop: bool,
) -> Result<()> {
    let loop_flag = if with_loop { " --with-loop" } else { "" };
    let val = format!(
        "\"{}\" orch up --port {port} --slot {slot}{loop_flag}",
        wc_dev_exe.display()
    );
    let out = Command::new("reg")
        .args(["add", RUN_KEY, "/v", TASK_NAME, "/t", "REG_SZ", "/d", &val, "/f"])
        .output()
        .context("running reg add")?;
    if !out.status.success() {
        bail!(
            "reg add failed:\n{}{}",
            String::from_utf8_lossy(&out.stdout),
            String::from_utf8_lossy(&out.stderr)
        );
    }
    println!(
        "Installed logon auto-start `{TASK_NAME}` in HKCU\\...\\Run (idle >= {IDLE_NUDGE_DAYS}d triggers a reminder notification)."
    );
    Ok(())
}

pub fn startup_remove(store: &Store) -> Result<()> {
    let _ = down(store);
    let out = Command::new("reg")
        .args(["delete", RUN_KEY, "/v", TASK_NAME, "/f"])
        .output()
        .context("running reg delete")?;
    if out.status.success() {
        println!("Removed logon auto-start `{TASK_NAME}` and stopped WC-Orch stack.");
    } else {
        println!("Logon auto-start `{TASK_NAME}` was not registered (stopped any running stack).");
    }
    Ok(())
}

pub fn startup_status(store: &Store) -> Result<()> {
    let reg = Command::new("reg")
        .args(["query", RUN_KEY, "/v", TASK_NAME])
        .output();
    let registered = reg.as_ref().is_ok_and(|o| o.status.success());
    let stack = fs::read_to_string(stack_path(&store.root))
        .ok()
        .and_then(|t| serde_json::from_str::<StackState>(&t).ok());
    let running = stack.as_ref().is_some_and(|s| pid_alive(s.supervisor_pid));
    let idle_days = idle_days_since_activity(store);
    println!(
        "Startup `{TASK_NAME}`: {} | Stack running: {} | Idle: {}d",
        if registered { "installed (HKCU Run)" } else { "not installed" },
        running,
        idle_days
    );
    if let Some(st) = stack
        && running
    {
        for ch in &st.children {
            println!("  child {:<12} pid={} alive={}", ch.name, ch.pid, pid_alive(ch.pid));
        }
    }
    Ok(())
}

pub fn idle_days_since_activity(store: &Store) -> u64 {
    let now = now_unix();
    let mut latest = store.load_runtime().ok().map(|r| r.updated_at).unwrap_or(0);
    if let Ok(entries) = fs::read_dir(store.root.join("feeds")) {
        for e in entries.flatten() {
            if let Ok(m) = e.metadata().and_then(|m| m.modified())
                && let Ok(d) = m.duration_since(std::time::UNIX_EPOCH)
            {
                latest = latest.max(d.as_secs());
            }
        }
    }
    if latest == 0 || now <= latest {
        0
    } else {
        (now - latest) / 86_400
    }
}

fn maybe_idle_nudge(store: &Store) -> Result<()> {
    let days = idle_days_since_activity(store);
    if days < IDLE_NUDGE_DAYS {
        return Ok(());
    }
    let now = now_unix();
    let last = fs::read_to_string(last_nudge_path(&store.root))
        .ok()
        .and_then(|s| s.trim().parse::<u64>().ok())
        .unwrap_or(0);
    if now.saturating_sub(last) < IDLE_NUDGE_DAYS * 86_400 {
        return Ok(());
    }
    let _ = fs::write(last_nudge_path(&store.root), format!("{now}\n"));
    let msg = format!(
        "WC-Orch (orch.piefayth.dev) has been idle for {days} days and is still auto-starting. Run `wc-dev orch startup remove` if you are done with wow-companion."
    );
    show_windows_balloon("WC-Orch still running at startup", &msg);
    Ok(())
}

#[cfg(windows)]
fn show_windows_balloon(title: &str, body: &str) {
    let script = format!(
        "Add-Type -AssemblyName System.Windows.Forms; \
         $n = New-Object System.Windows.Forms.NotifyIcon; \
         $n.Icon = [System.Drawing.SystemIcons]::Information; \
         $n.Visible = $true; \
         $n.ShowBalloonTip(10000, '{}', '{}', [System.Windows.Forms.ToolTipIcon]::Info); \
         Start-Sleep -Seconds 11; $n.Dispose()",
        title.replace('\'', "''"),
        body.replace('\'', "''")
    );
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    let _ = Command::new("powershell")
        .args(["-NoProfile", "-WindowStyle", "Hidden", "-Command", &script])
        .creation_flags(CREATE_NO_WINDOW)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn();
}

#[cfg(not(windows))]
fn show_windows_balloon(_title: &str, _body: &str) {}
