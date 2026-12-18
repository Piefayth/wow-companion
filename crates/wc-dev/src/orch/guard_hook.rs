//! Deterministic Claude Code `PreToolUse` hook (`wc-dev orch guard-hook`).
//! Compiled Rust replacement for `.claude/hooks/guard_tool.py` (<2 ms startup, 0 Python):
//!   1. Blocks sleep/poll loops inside agent turns.
//!   2. Blocks bare `cargo` outside `wc-dev cargo`.
//!   3. Blocks destructive recursive deletes targeting `player/` or checkout roots.
use anyhow::Result;
use std::io::{self, Read};

pub fn run() -> Result<i32> {
    let mut raw = String::new();
    io::stdin().read_to_string(&mut raw)?;
    let trimmed = raw.trim_start_matches('\u{feff}').trim();
    if trimmed.is_empty() {
        return Ok(0);
    }
    let Ok(payload) = serde_json::from_str::<serde_json::Value>(trimmed) else {
        return Ok(0);
    };
    let tool = payload.get("tool_name").and_then(|s| s.as_str()).unwrap_or("");
    if !matches!(tool, "Bash" | "PowerShell") {
        return Ok(0);
    }
    let cmd = payload
        .get("tool_input")
        .and_then(|i| i.get("command"))
        .and_then(|s| s.as_str())
        .unwrap_or("");
    if let Some(reason) = check_command(cmd) {
        eprintln!("{reason}");
        return Ok(2);
    }
    Ok(0)
}

pub fn check_command(cmd: &str) -> Option<&'static str> {
    if re!(r"(?i)\b(?:Start-Sleep|sleep\s+\d+|timeout\s+/t\s+\d+)\b").is_match(cmd) {
        return Some(
            "Blocked by PreToolUse hook: do not sleep/poll inside an agent turn. Run checks synchronously or let wc-dev orch manage execution.",
        );
    }
    let stripped = re!(r"(?i)\bwc-dev(?:\.exe)?\s+cargo\b").replace_all(cmd, "");
    if re!(r"(?i)(?:^|[;&|(\s])cargo(?:\.exe)?\s+(?:build|test|check|run|clippy|bench)\b")
        .is_match(&stripped)
    {
        return Some(
            "Blocked by PreToolUse hook: use `wc-dev cargo ...` (runs on the machine's CPU tickets with the shared compile cache and timeout).",
        );
    }
    if re!(r#"(?i)(?:rm\s+-[a-z]*r[a-z]*f|Remove-Item[^\n]*-Recurse)[^\n]*(?:player[\\/]|S:[\\/]github[\\/]wow-companion["'\s]*$)"#)
        .is_match(cmd)
    {
        return Some(
            "Blocked by PreToolUse hook: destructive recursive delete targeting player/ or repo root refused.",
        );
    }
    None
}

#[cfg(test)]
mod tests {
    use super::check_command;

    #[test]
    fn blocks_sleep_bare_cargo_and_player_rm_and_allows_wc_dev_cargo() {
        assert!(check_command("sleep 60").is_some());
        assert!(check_command("Start-Sleep -Seconds 30").is_some());
        assert!(check_command("cargo test --workspace").is_some());
        assert!(check_command("Remove-Item -Recurse -Force player/").is_some());
        assert!(check_command("wc-dev cargo test --workspace").is_none());
        assert!(check_command("./crates/wc-dev/target/release/wc-dev.exe cargo test").is_none());
        assert!(check_command("git status").is_none());
    }
}
