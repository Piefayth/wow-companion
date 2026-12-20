//! `wc-orch up | down | startup`: keep the board, the runner, the in-game panel and the tunnel
//! running. The supervisor and its children run from a copy of this exe under `<dir>\bin`, so the
//! build output is never locked and a rebuild can always land; the supervisor pre-flights every
//! new build against the live store before handing over and refuses any build that fails, keeping
//! the working stack up. Jobs are their own processes: no restart touches them.
use crate::{atomic_file::write_atomic, os::{Process, terminate}, store::{Store, now}};
use anyhow::{Context, Result, bail};
use serde::{Deserialize, Serialize};
use std::{
    fs::{self, OpenOptions},
    io::{Read as _, Write as _},
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    sync::atomic::{AtomicU64, Ordering},
    thread,
    time::{Duration, Instant, SystemTime},
};

const RUN_KEY: &str = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Run";
const STARTUP_NAME: &str = "WC-Orch";
const IDLE_NUDGE_DAYS: u64 = 7;
const PREFLIGHT_TIMEOUT: Duration = Duration::from_secs(15);
const MAX_LOG_BYTES: u64 = 512 * 1024;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Options {
    pub port: u16,
    /// The companion panel the cards are pushed to.
    pub slot: String,
}

#[derive(Serialize, Deserialize)]
struct StackState {
    supervisor: Process,
    children: Vec<(String, Process)>,
}

fn state_path(store: &Store) -> PathBuf {
    store.root.join("stack.json")
}

fn build_stamp(path: &Path) -> Option<(SystemTime, u64)> {
    let m = fs::metadata(path).ok()?;
    Some((m.modified().ok()?, m.len()))
}

fn log_path(store: &Store, name: &str) -> PathBuf {
    store.root.join("logs").join(name)
}

fn open_log(store: &Store, name: &str) -> Option<fs::File> {
    let path = log_path(store, name);
    let _ = fs::create_dir_all(path.parent()?);
    let truncate = fs::metadata(&path).is_ok_and(|m| m.len() >= MAX_LOG_BYTES);
    OpenOptions::new().create(true).write(true).append(!truncate).truncate(truncate).open(path).ok()
}

fn log_line(store: &Store, msg: &str) {
    if let Some(mut f) = open_log(store, "stack.log") {
        let _ = writeln!(f, "[{} pid={}] {msg}", now(), std::process::id());
    }
}

/// Copy `build` into a unique path under `<dir>\bin` so running jobs can never block it (`os error 32`),
/// while opportunistically sweeping retired copies that no process holds anymore.
fn stage_copy(store: &Store, build: &Path) -> Result<PathBuf> {
    static SEQ: AtomicU64 = AtomicU64::new(0);
    let bin = store.root.join("bin");
    fs::create_dir_all(&bin)?;
    let me = std::env::current_exe().ok();
    for e in fs::read_dir(&bin)?.flatten() {
        let p = e.path();
        if me.as_ref().is_none_or(|cur| cur != &p) {
            let _ = fs::remove_file(&p);
        }
    }
    let stamp = build_stamp(build).and_then(|(t, _)| t.duration_since(SystemTime::UNIX_EPOCH).ok()).map_or(0, |d| d.as_nanos());
    let copy = bin.join(format!("wc-orch-{stamp:x}-{}-{}.exe", std::process::id(), SEQ.fetch_add(1, Ordering::Relaxed)));
    fs::copy(build, &copy).with_context(|| format!("copying {} to {}", build.display(), copy.display()))?;
    Ok(copy)
}

/// Prove `candidate` can load the live store (`--dir <dir> status`) before replacing a running stack.
fn preflight(candidate: &Path, store: &Store) -> Result<()> {
    let mut cmd = Command::new(candidate);
    cmd.args(["--dir"]).arg(&store.root).arg("status").stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::piped());
    crate::exec::detach(&mut cmd);
    let mut child = cmd.spawn().with_context(|| format!("spawning preflight for {}", candidate.display()))?;
    let mut stderr = child.stderr.take();
    let deadline = Instant::now() + PREFLIGHT_TIMEOUT;
    loop {
        match child.try_wait().context("polling preflight")? {
            Some(status) if status.success() => return Ok(()),
            Some(status) => {
                let mut err = String::new();
                if let Some(mut s) = stderr.take() {
                    let _ = s.read_to_string(&mut err);
                }
                let tail = err.trim();
                bail!("preflight exited with {status}{}", if tail.is_empty() { String::new() } else { format!(": {tail}") });
            }
            None if Instant::now() >= deadline => {
                terminate(&child)?;
                bail!("preflight timed out after {}s", PREFLIGHT_TIMEOUT.as_secs());
            }
            None => thread::sleep(Duration::from_millis(50)),
        }
    }
}

fn launch_supervisor(store: &Store, copy: &Path, build: &Path, opts: &Options) -> Result<()> {
    let dir = store.root.to_string_lossy().into_owned();
    let (port, build_arg) = (opts.port.to_string(), build.to_string_lossy().into_owned());
    wc_tickets::start_detached(copy, &["--dir", &dir, "supervise", "--from", &build_arg, "--port", &port, "--slot", &opts.slot], &[])
        .map_err(|e| match e {
            wc_tickets::DetachError::CannotBreakAway => anyhow::anyhow!(
                "cannot start wc-orch: the supervisor could not leave this shell's job object \
                 (run wc-orch up from a normal shell, or sign in again: the Run entry starts it)"
            ),
            wc_tickets::DetachError::Io(e) => anyhow::Error::new(e).context("starting supervisor"),
        })
}

/// Copy the build at `build` into `<dir>\bin`, pre-flight it against the store, and start the
/// supervisor from the copy.
pub fn up(store: &Store, build: &Path, opts: &Options) -> Result<()> {
    let copy = stage_copy(store, build)?;
    if let Err(e) = preflight(&copy, store).and_then(|()| launch_supervisor(store, &copy, build, opts)) {
        let _ = fs::remove_file(&copy);
        log_line(store, &format!("up refused {}: {e:#}", build.display()));
        return Err(e);
    }
    println!("wc-orch stack starting from {} (board on port {})", copy.display(), opts.port);
    Ok(())
}

/// The supervisor itself (`wc-orch supervise`), running from a copy.
pub fn supervise(store: &Store, build: &Path, opts: &Options) -> Result<()> {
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
    log_line(store, &format!("supervisor starting from {} (watching {})", me.display(), build.display()));
    let mut children: Vec<_> = specs.iter().map(|(name, _, _)| (*name, None)).collect();
    {
        let _lock = stack_lock(store)?;
        stop_stack(store)?;
        refresh(store, &specs, &mut children)?;
    }
    let started_build = build_stamp(build);
    let mut rejected_build: Option<(SystemTime, u64)> = None;
    let mut nudged = SystemTime::UNIX_EPOCH;
    loop {
        thread::sleep(Duration::from_secs(3));
        // Stage and preflight the new build before touching any running child.
        if let Some(t) = build_stamp(build)
            && Some(t) != started_build
            && rejected_build != Some(t)
        {
            match stage_copy(store, build) {
                Err(e) => {
                    // Build may still be linking; retry on the next tick without rejecting `t`.
                    log_line(store, &format!("handover stage retry ({}): {e:#}", build.display()));
                }
                Ok(copy) => match preflight(&copy, store) {
                    Err(e) => {
                        let _ = fs::remove_file(&copy);
                        rejected_build = Some(t);
                        log_line(store, &format!("handover REFUSED (keeping current stack alive): {e:#}"));
                    }
                    Ok(()) => {
                        // The replacement takes the stack lock and retires this generation.
                        match launch_supervisor(store, &copy, build, opts) {
                            Ok(()) => {
                                log_line(store, &format!("handover succeeded to {}", copy.display()));
                                return Ok(());
                            }
                            Err(e) => {
                                let _ = fs::remove_file(&copy);
                                rejected_build = Some(t);
                                log_line(store, &format!("handover launch failed (keeping current stack): {e:#}"));
                            }
                        }
                    }
                },
            }
        }
        {
            let _lock = stack_lock(store)?;
            refresh(store, &specs, &mut children)?;
        }
        if nudged.elapsed().map_or(true, |e| e >= Duration::from_secs(6 * 3600)) {
            nudged = SystemTime::now();
            let _ = maybe_idle_nudge(store);
        }
    }
}

fn spawn(store: &Store, name: &str, prog: &Path, args: &[String]) -> Result<Child> {
    let mut cmd = Command::new(prog);
    let stderr = open_log(store, &format!("stack-{name}.log")).map_or_else(Stdio::null, Stdio::from);
    cmd.args(args).stdin(Stdio::null()).stdout(Stdio::null()).stderr(stderr);
    crate::exec::detach(&mut cmd);
    cmd.spawn().with_context(|| format!("starting {}", prog.display()))
}

/// Serialize state publication with down, including respawns during handover.
fn stack_lock(store: &Store) -> Result<fs::File> {
    let lock = OpenOptions::new().create(true).truncate(false).write(true).open(store.root.join("stack.lock"))?;
    lock.lock()?;
    Ok(lock)
}

fn refresh(store: &Store, specs: &[(&str, PathBuf, Vec<String>)], children: &mut [(&str, Option<Child>)]) -> Result<()> {
    let mut started = Vec::new();
    for (i, ((name, prog, args), (_, child))) in specs.iter().zip(children.iter_mut()).enumerate() {
        if let Some(c) = child && c.try_wait()?.is_none() {
            continue;
        }
        match spawn(store, name, prog, args) {
            Ok(c) => {
                *child = Some(c);
                started.push(i);
            }
            Err(e) => log_line(store, &format!("starting {name}: {e:#}")),
        }
    }
    if started.is_empty() && state_path(store).try_exists()? {
        return Ok(());
    }
    let publish = || -> Result<()> {
        let state = StackState {
            supervisor: Process::current()?,
            children: children.iter().filter_map(|(name, c)| c.as_ref().map(|c| {
                Process::child(c).map(|p| (name.to_string(), p))
            })).collect::<std::io::Result<_>>()?,
        };
        write_atomic(&state_path(store), &serde_json::to_vec_pretty(&state)?)
    };
    if let Err(e) = publish() {
        for i in started {
            terminate(children[i].1.as_ref().unwrap())?;
        }
        return Err(e);
    }
    Ok(())
}

fn read_state(store: &Store) -> Result<Option<StackState>> {
    match fs::read(state_path(store)) {
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        bytes => Ok(Some(serde_json::from_slice(&bytes?)?)),
    }
}

/// Stop stack processes singly. Executors belong to their jobs and survive runner handover.
pub fn down(store: &Store) -> Result<bool> {
    let _lock = stack_lock(store)?;
    stop_stack(store)
}

fn stop_stack(store: &Store) -> Result<bool> {
    let Some(st) = read_state(store)? else { return Ok(false) };
    st.supervisor.stop()?;
    for (_, process) in st.children {
        process.stop()?;
    }
    fs::remove_file(state_path(store))?;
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
    down(store)?;
    let removed = Command::new("reg").args(["delete", RUN_KEY, "/v", STARTUP_NAME, "/f"]).output()?.status.success();
    println!("{}", if removed { "Removed the sign-in start and stopped the stack." } else { "No sign-in start was registered; stopped any running stack." });
    Ok(())
}

pub fn startup_status(store: &Store) -> Result<()> {
    let registered = Command::new("reg").args(["query", RUN_KEY, "/v", STARTUP_NAME]).output().is_ok_and(|o| o.status.success());
    let st = read_state(store)?;
    let running = st.as_ref().map(|s| s.supervisor.alive()).transpose()?.unwrap_or(false);
    println!("sign-in start: {registered} | stack running: {running} | idle days: {}", idle_days(store));
    for (name, process) in st.into_iter().filter(|_| running).flat_map(|s| s.children) {
        println!("  {name:<8} pid {} alive {}", process.pid(), process.alive()?);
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

