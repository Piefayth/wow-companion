//! Claude Code's tool, stop and compaction hooks (agent/engine/claude.rs). Each refusal tells the agent what to do instead; everything else
//! passes untouched.
//! - `background`: nothing is started in the background. An agent's turn is one
//!   process that ends with its answer, so a background helper or command dies
//!   with it and its work is lost.
//! - `stop`: an answer is held while the conversation's notes are over
//!   `hook::NOTES_CAP`, and the agent told to rewrite them shorter first (once per
//!   answer: a second stop goes through, and the next answer is held again).
//! - `precompact`: what a compaction's summary must keep (the player's corrections,
//!   what is pending), its stdout being the summary's instructions.
//! Both measured in `claude -p` with `--json-schema` (2026-11-29).
//! - `fetch`: a web page whose site sends nothing in FETCH_PROBE is not fetched.
//!   WebFetch waits 60 s on a silent site, with no setting to shorten it, and a
//!   retry waits again: two tries of one hung site were 120 s of a 208 s answer
//!   (2026-11-22).
//! - `follow-ups` (a player's round only): after each of the parent model's tool
//!   calls, tells it a queued follow-up waits (`turn::followups::notice`).

use std::io::{self, Read};
use std::process::Command;

const REFUSED: &str = "Refused: nothing runs in the background here. Your turn is one process \
that ends when you answer, so a background helper or command is killed with it and its work \
is lost. Run it in the foreground (several helpers in one message still run side by side); \
work that must outlive your turn goes to a detached process (agent/rules.md).";

/// How long a site has to send its first byte before WebFetch is let at it.
const FETCH_PROBE: &str = "10";

fn tool_call() -> io::Result<serde_json::Value> {
    let mut input = String::new();
    io::stdin().read_to_string(&mut input)?;
    Ok(serde_json::from_str(&input).unwrap_or_default())
}

/// Exit 2 with `reason`: Claude Code refuses the call and shows the reason to the agent.
fn refuse(reason: &str) -> ! {
    eprintln!("{reason}");
    crate::logfile::exit(2);
}

/// `hook background`: reads the tool call Claude Code hands a PreToolUse hook on
/// stdin and refuses one that would run in the background.
pub(crate) fn background() -> io::Result<()> {
    if tool_call()?.pointer("/tool_input/run_in_background").and_then(serde_json::Value::as_bool) == Some(true) {
        refuse(REFUSED);
    }
    Ok(())
}

/// `hook fetch`: asks the WebFetch's site for its first byte (curl, which Windows
/// ships), and refuses the fetch when none comes in FETCH_PROBE seconds. A site
/// that answers at all, with any status, is left to WebFetch; so is a probe that
/// could not run.
pub(crate) fn fetch() -> io::Result<()> {
    let call = tool_call()?;
    let Some(url) = call.pointer("/tool_input/url").and_then(serde_json::Value::as_str) else { return Ok(()) };
    let mut cmd = Command::new("curl");
    cmd.args(["-s", "-o", "NUL", "-L", "--ssl-no-revoke", "-r", "0-0", "--max-time", FETCH_PROBE])
        .args(["-A", "Claude-User (+https://support.anthropic.com/)", "-w", "%{http_code}", url]);
    let Ok(probe) = wow_companion_settings::platform::hide_window(&mut cmd).output()
    else {
        return Ok(());
    };
    if String::from_utf8_lossy(&probe.stdout).trim() == "000" {
        refuse(&format!(
            "Refused: {url} sent nothing in {FETCH_PROBE} s (curl exit {}), and WebFetch would wait a full minute on it. \
             Take another source; don't fetch this site again in this request.",
            probe.status.code().unwrap_or(-1)
        ));
    }
    Ok(())
}

/// Notify only the parent model, before it chooses another tool or its answer.
pub(crate) fn followups() -> io::Result<()> {
    let call = tool_call()?;
    if call.get("agent_id").is_none() && call["tool_name"] != "StructuredOutput" {
        if let Some((_, text)) = crate::turn::followups::notice() {
            println!("{}", serde_json::json!({"hookSpecificOutput":{
                "hookEventName":"PostToolUse", "additionalContext":text
            }}));
        }
    }
    Ok(())
}

/// `hook stop`: holds the answer while this conversation's notes are over the cap.
pub(crate) fn stop() -> io::Result<()> {
    let call = tool_call()?;
    if call.get("stop_hook_active").and_then(serde_json::Value::as_bool) == Some(true) {
        return Ok(());
    }
    let slot = std::env::var(wow_companion_settings::AGENT_SLOT).unwrap_or_default();
    if let Some(reason) = notes_over(&slot) {
        println!("{}", serde_json::json!({ "decision": "block", "reason": reason }));
    }
    Ok(())
}

/// What the agent is told while conversation `slot`'s notes are over the cap; None under it.
pub(crate) fn notes_over(slot: &str) -> Option<String> {
    let notes = crate::data::notes_file(slot).ok()?;
    let size = std::fs::metadata(&notes).map(|meta| meta.len()).unwrap_or(0);
    (size > NOTES_CAP).then(|| {
        format!(
            "Your notes ({}) are {:.1} KB, over the {} KB cap. Rewrite them under it now, then give the \
             same answer: keep what is true now and still needed (the plan, what is pending, the \
             player's corrections), drop what is done, wrong or stale, and point to where details live \
             (the trade record, the errands, the repo) instead of copying them.",
            notes.display(),
            size as f64 / 1024.0,
            NOTES_CAP / 1024
        )
    })
}

/// What a compaction's summary keeps, beyond the CLI's own summary prompt.
const COMPACT_KEEP: &str = "This conversation is a player's companion in World of Warcraft, and its \
notes file is sent with every request, so the summary need not repeat the notes. Keep, verbatim and \
dated: every correction or rule the player gave (what they said was wrong, what they banned or asked \
for), every promise made to them, and work begun but not finished. Under a heading \"Not yet in the \
notes\", list each decision, plan change or pending item from the conversation that the notes file \
does not hold, so the next turn writes it there.";

/// `hook precompact`: its stdout is the compaction summary's instructions.
pub(crate) fn precompact() -> io::Result<()> {
    let _ = tool_call()?;
    println!("{COMPACT_KEEP}");
    Ok(())
}

/// The settings an agent run is started with: the hooks above, and no
/// auto-memory (the memory in this project's folder is the developers' notes;
/// the agent's are the profile and the rules).
pub(crate) fn settings(exe: &std::path::Path, followups: bool) -> String {
    let hook = |name: &str| serde_json::json!([ { "type": "command", "command": format!("\"{}\" hook {name}", exe.display()) } ]);
    let mut settings = serde_json::json!({
        "autoMemoryEnabled": false,
        "hooks": { "PreToolUse": [
            { "matcher": "Agent|Task|Bash|PowerShell", "hooks": hook("background") },
            { "matcher": "WebFetch", "hooks": hook("fetch") }
        ],
        "Stop": [ { "hooks": hook("stop") } ],
        "PreCompact": [ { "hooks": hook("precompact") } ] }
    });
    if followups {
        settings["hooks"]["PostToolUse"] = serde_json::json!([{ "hooks": hook("follow-ups") }]);
    }
    settings.to_string()
}

#[cfg(test)]
#[test]
fn pickup_hook_only_for_player_rounds() {
    let config = |live| serde_json::from_str::<serde_json::Value>(&settings(std::path::Path::new("agent.exe"), live)).unwrap();
    assert!(config(false)["hooks"]["PostToolUse"].is_null());
    assert_eq!(config(true)["hooks"]["PostToolUse"][0]["hooks"][0]["command"], "\"agent.exe\" hook follow-ups");
}

/// The most a conversation's notes may hold (about a page): an answer is held
/// until they are rewritten under it (hook.rs `stop`).
pub(crate) const NOTES_CAP: u64 = 4096;
