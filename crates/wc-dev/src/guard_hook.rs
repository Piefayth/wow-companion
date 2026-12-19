//! Deterministic Claude Code `PreToolUse` hook (`wc-dev guard-hook`).
//! Compiled Rust replacement for `.claude/hooks/guard_tool.py` (<2 ms startup, 0 Python):
//!   1. Blocks sleep/poll loops inside agent turns.
//!   2. Blocks bare `cargo` outside `wc-dev cargo`.
//!   3. Blocks destructive recursive deletes targeting `player/` or checkout roots.
//!   4. Blocks direct `git commit` onto `probe-windows-findings` (protects base from unverified commits).
use anyhow::Result;
use std::{
    io::{self, Read},
    process::Command,
};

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
    if let Some(reason) = check_command_on_branch(cmd, current_branch().as_deref()) {
        eprintln!("{reason}");
        return Ok(2);
    }
    Ok(0)
}

fn current_branch() -> Option<String> {
    let out = Command::new("git").args(["symbolic-ref", "--short", "HEAD"]).output().ok()?;
    out.status.success().then(|| String::from_utf8_lossy(&out.stdout).trim().to_string())
}

pub fn check_command_on_branch(cmd: &str, branch: Option<&str>) -> Option<&'static str> {
    if re!(r"(?i)\b(?:Start-Sleep|sleep\s+\d+|timeout\s+/t\s+\d+)\b").is_match(cmd) {
        return Some(
            "Blocked by PreToolUse hook: do not sleep/poll inside an agent turn. Run checks synchronously, or let wc-orch manage execution.",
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
    if branch == Some("probe-windows-findings")
        && re!(r"(?i)(?:^|[;&|(\s])git(?:\.exe)?\s+commit\b").is_match(cmd)
    {
        return Some(
            "Blocked by PreToolUse hook: never commit directly to probe-windows-findings. Work on an isolated branch/worktree, pass `wc-dev verify --changed`, then fast-forward or enqueue a card.",
        );
    }
    None
}

#[cfg(test)]
mod tests {
    use super::check_command_on_branch;

    #[test]
    fn blocks_sleep_bare_cargo_and_player_rm_and_allows_wc_dev_cargo() {
        let check = |cmd| check_command_on_branch(cmd, None);
        assert!(check("sleep 60").is_some());
        assert!(check("Start-Sleep -Seconds 30").is_some());
        assert!(check("cargo test --workspace").is_some());
        assert!(check("Remove-Item -Recurse -Force player/").is_some());
        assert!(check("wc-dev cargo test --workspace").is_none());
        assert!(check("./crates/wc-dev/target/bin/wc-dev.exe cargo test").is_none());
        assert!(check("git status").is_none());
        assert!(check_command_on_branch("git commit -m fix", Some("probe-windows-findings")).is_some());
        assert!(check_command_on_branch("git commit -m fix", Some("orch/my-card")).is_none());
    }
}
