//! The checks every agent run carries (Claude Code PreToolUse hooks, set by
//! agent.rs). Each refusal tells the agent what to do instead; everything else
//! passes untouched.
//! - `background`: nothing is started in the background. An agent's turn is one
//!   process that ends with its answer, so a background helper or command dies
//!   with it and its work is lost (R1's art helper, 2026-11-12).
//! - `fetch`: a web page whose site sends nothing in FETCH_PROBE is not fetched.
//!   WebFetch waits 60 s on a silent site, with no setting to shorten it, and a
//!   retry waits again: two tries of one hung site were 120 s of a 208 s answer
//!   (2026-11-22).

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
    std::process::exit(2);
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
    let Ok(probe) = Command::new("curl")
        .args(["-s", "-o", "NUL", "-L", "--ssl-no-revoke", "-r", "0-0", "--max-time", FETCH_PROBE])
        .args(["-A", "Claude-User (+https://support.anthropic.com/)", "-w", "%{http_code}", url])
        .output()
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

/// The settings an agent run is started with: the hooks above, and no
/// auto-memory (the memory in this project's folder is the developers' notes;
/// the agent's are the profile and the rules).
pub(crate) fn settings(exe: &std::path::Path) -> String {
    let hook = |name: &str| serde_json::json!([ { "type": "command", "command": format!("\"{}\" hook {name}", exe.display()) } ]);
    serde_json::json!({
        "autoMemoryEnabled": false,
        "hooks": { "PreToolUse": [
            { "matcher": "Agent|Task|Bash|PowerShell", "hooks": hook("background") },
            { "matcher": "WebFetch", "hooks": hook("fetch") }
        ] }
    })
    .to_string()
}
