//! The addon reports its own pixel bounds. The capture process only receives
//! a managed path and, when the frame is visible, six unsigned coordinates.
use super::{Call, run_tool};
use crate::strip;
use serde_json::{Map, Value, json};
use std::{io, process::Command, time::{Duration, SystemTime, UNIX_EPOCH}};
use wow_companion_settings as settings;

const NAME: &str = "^[A-Za-z0-9_-]{1,48}$";

pub(super) fn definition() -> (&'static str, Value) {
    ("Capture a PNG screenshot of the WoW window and return its file path for Read/read_file. Use only to inspect our own addon UI/frames or when the player explicitly asks you to look at their screen. Looking never becomes acting.",
        json!({"type":"object","additionalProperties":false,"properties":{
            "crop":{"type":"string","enum":["window","full"],"default":"full",
                "description":"window crops to the Companion frame when open, otherwise the full WoW client."},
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
if not (w and w:IsVisible()) then return WowCompanion_Strip.Send("full") end
local pw, ph = GetPhysicalScreenSize()
local k = w:GetEffectiveScale() * ph / 768
WowCompanion_Strip.Send(("%d,%d,%d,%d,%d,%d"):format(
    math.max(0, math.floor(w:GetLeft()*k)), math.max(0, math.floor(ph-w:GetTop()*k)),
    math.ceil(w:GetRight()*k), math.ceil(ph-w:GetBottom()*k), pw, ph))"#;

fn capture(name: &str, crop: bool) -> io::Result<String> {
    let dir = std::path::absolute(settings::made_dir()?.join("shots"))?;
    let time = SystemTime::now().duration_since(UNIX_EPOCH).map_err(io::Error::other)?.as_nanos();
    let path = dir.join(format!("{name}-{time}.png"));
    let mut cmd = Command::new("powershell.exe");
    cmd.args(["-NoProfile", "-NonInteractive", "-File"])
        .arg(settings::home().join("tools/shot.ps1")).arg("-OutFile").arg(&path);
    if crop {
        let reply = strip::ask(strip::Ask::Lua(BOUNDS.into(), None), 2.0)?;
        if reply != b"full" {
            let rect = std::str::from_utf8(&reply).map_err(io::Error::other)?;
            if rect.split(',').count() != 6 || !rect.split(',').all(|s| s.parse::<u32>().is_ok()) {
                return Err(io::Error::other("Cannot read Companion window bounds"));
            }
            cmd.arg("-Crop").arg(rect);
        }
    }
    run_tool(&cmd, Duration::from_secs(5))?;
    Ok(path.display().to_string())
}
