//! A window request must supply a visible, nonempty rectangle to the capture process.
//! A server's shots are its own folder, `shots\mcp\<pid>-<start>\`: its agent (one turn,
//! the server's parent process) reads them, and the folder goes when the server ends
//! (`forget`); one a killed server left goes at the next capture, which removes every
//! folder whose process is gone.
use super::{Call, run_tool};
use crate::strip;
use serde_json::{Map, Value, json};
use std::{fs, io, path::PathBuf, process::Command, time::{Duration, SystemTime, UNIX_EPOCH}};
use wow_companion_settings as settings;

const NAME: &str = "^[A-Za-z0-9_-]{1,48}$";

pub(super) fn definition() -> (&'static str, Value) {
    ("Capture a PNG screenshot of the WoW window and return its file path for inspection. Use only to inspect our own addon UI/frames or when the player explicitly asks you to look at their screen. Looking never becomes acting.",
        json!({"type":"object","additionalProperties":false,"properties":{
            "crop":{"type":"string","enum":["window","full"],"default":"full",
                "description":"window requires a visible Companion frame out of combat. full captures the WoW client."},
            "name":{"type":"string","pattern":NAME}
        }}))
}

pub(super) fn prepare(mut args: Map<String, Value>) -> io::Result<Call> {
    let crop = match args.remove("crop") {
        None => false,
        Some(Value::String(s)) if s == "full" || s == "window" => s == "window",
        _ => return Err(io::Error::other("crop must be full or window")),
    };
    let name = match args.remove("name") {
        None => "wow".into(),
        Some(Value::String(s)) if regex::Regex::new(NAME).unwrap().is_match(&s) => s,
        _ => return Err(io::Error::other("name must be 1-48 ASCII letters, digits, underscores or hyphens")),
    };
    if let Some(key) = args.keys().next() { return Err(io::Error::other(format!("Unknown field {key}"))) }
    Ok(Box::new(move || capture(&name, crop)))
}

const BOUNDS: &str = r#"
local w = WowCompanionLog
if InCombatLockdown() or not (w and w:IsVisible()) then return WowCompanion_Strip.Send("hidden") end
local pw, ph = GetPhysicalScreenSize()
local k = w:GetEffectiveScale() * ph / 768
WowCompanion_Strip.Send(("%d,%d,%d,%d,%d,%d"):format(
    math.max(0, math.floor(w:GetLeft()*k)), math.max(0, math.floor(ph-w:GetTop()*k)),
    math.ceil(w:GetRight()*k), math.ceil(ph-w:GetBottom()*k), pw, ph))"#;

fn bounds(bytes: &[u8]) -> io::Result<&str> {
    let unavailable = || io::Error::other("window bounds unavailable (hidden or in combat); retry when visible out of combat, or pass crop:'full' if full-client capture is appropriate");
    let rect = std::str::from_utf8(bytes).map_err(|_| unavailable())?;
    let mut parts = rect.split(',');
    let numbers: [_; 6] = std::array::from_fn(|_| {
        parts.next().filter(|s| s.bytes().all(|b| b.is_ascii_digit())).and_then(|s| s.parse::<i32>().ok())
    });
    if let [Some(x), Some(y), Some(r), Some(b), Some(w), Some(h)] = numbers
        && parts.next().is_none() && x < r.min(w) && y < b.min(h)
    {
        return Ok(rect);
    }
    Err(unavailable())
}

#[test]
fn window_never_falls_back_to_the_client() {
    for bad in ["full","hidden","WAITING: combat","", "0,0,1,1,2","1,2,1,4,8,8","4,2,6,4,4,8","0,0,5,5,8,8,8"] {
        assert!(bounds(bad.as_bytes()).unwrap_err().to_string().contains("retry"));
    }
    assert_eq!(bounds(b"0,0,5,5,4,8").unwrap(), "0,0,5,5,4,8");
}

fn servers() -> io::Result<PathBuf> {
    std::path::absolute(settings::made_dir()?.join("shots").join("mcp"))
}

/// This server's folder name: its process, told from a later one given the same id.
fn own() -> io::Result<String> {
    let pid = std::process::id();
    let process = settings::platform::Process::open(pid).ok_or_else(|| io::Error::other("this process cannot be opened"))?;
    Ok(format!("{pid}-{}", process.started()))
}

fn live(name: &str) -> bool {
    name.split_once('-')
        .and_then(|(pid, started)| Some((pid.parse().ok()?, started.parse::<u64>().ok()?)))
        .and_then(|(pid, started)| settings::platform::Process::open(pid).filter(|p| p.running() && p.started() == started))
        .is_some()
}

/// The server ends: its shots go with it.
pub(super) fn forget() {
    if let (Some(local), Ok(own)) = (settings::dir(), own()) {
        let _ = fs::remove_dir_all(local.join("shots").join("mcp").join(own));
    }
}

/// What every capture left in `shots\` before servers had folders: `<name>-<unix ns>.png`.
/// The folder's other files (shot.ps1's default `now.png`, the art tools' inputs) stay.
const LOOSE: &str = r"^[A-Za-z0-9_-]{1,48}-[0-9]{19}\.png$";

fn capture(name: &str, crop: bool) -> io::Result<String> {
    let servers = servers()?;
    if let Some(Ok(entries)) = servers.parent().map(fs::read_dir) {
        let loose = regex::Regex::new(LOOSE).unwrap();
        for entry in entries.flatten() {
            if entry.file_type().is_ok_and(|t| t.is_file()) && entry.file_name().to_str().is_some_and(|n| loose.is_match(n)) {
                let _ = fs::remove_file(entry.path());
            }
        }
    }
    if let Ok(entries) = fs::read_dir(&servers) {
        for entry in entries.flatten() {
            if !entry.file_name().to_str().is_some_and(live) { let _ = fs::remove_dir_all(entry.path()); }
        }
    }
    let dir = servers.join(own()?);
    let time = SystemTime::now().duration_since(UNIX_EPOCH).map_err(io::Error::other)?.as_nanos();
    let path = dir.join(format!("{name}-{time}.png"));
    let mut cmd = Command::new("powershell.exe");
    cmd.args(["-NoProfile", "-NonInteractive", "-File"])
        .arg(settings::home().join("tools/shot.ps1")).arg("-OutFile").arg(&path);
    if crop {
        let reply = strip::ask(crate::wire::Ask::Lua(BOUNDS.into()), 2.0, None)?;
        cmd.arg("-Crop").arg(bounds(&reply)?);
    }
    if let Err(e) = run_tool(&cmd, Duration::from_secs(5)) {
        let _ = fs::remove_file(&path);
        return Err(e);
    }
    Ok(path.display().to_string())
}
