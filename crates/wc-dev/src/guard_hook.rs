//! Deterministic guardrails:
//! - Claude Code `PreToolUse` hook (`wc-dev guard-hook`, <2 ms startup, 0 Python):
//!   1. Blocks sleep/poll loops inside agent turns.
//!   2. Directs tests to verify and other Cargo commands to the build wrapper.
//!   3. Blocks destructive recursive deletes targeting `player/` or checkout roots.
//! - Git's shared reference-transaction hook guards base in every worktree.
//!   orch installs the landed hook before advancing the player's checkout.
use crate::source;
use anyhow::{Context, Result, bail, ensure};
use std::{
    fs,
    io::{self, Read},
    path::{Path, PathBuf},
    process::Command,
};
use wc_landing::SHARED_BASE;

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
            "Blocked by PreToolUse hook: do not sleep/poll inside an agent turn. Run checks synchronously, or let wc-orch manage execution.",
        );
    }
    if re!(r"(?i)(?:^|[;&|(\s])cargo(?:\.exe)?\s+(?:test|t)(?:\s|$|[;&|])").is_match(cmd) {
        return Some(crate::contain::TEST_GUIDANCE);
    }
    let stripped = re!(r"(?i)\bwc-dev(?:\.exe)?\s+cargo\b").replace_all(cmd, "");
    if re!(r"(?i)(?:^|[;&|(\s])cargo(?:\.exe)?\s+(?:build|check|run|clippy|bench)\b")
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

const HEADER: &str = "#!/bin/sh\n# Managed by wc-dev (`wc-dev install-hooks`).\n";

pub fn land(landed: &Path, player: &Path) -> Result<()> {
    let git = |args: &[&str]| source::git_at(player, args);
    let reference = format!("refs/heads/{SHARED_BASE}");
    ensure!(player.join(".git").exists() && git(&["symbolic-ref", "-q", "HEAD"]).is_ok_and(|r| r.trim() == reference),
        "expected the player's checkout at {} on {SHARED_BASE}", player.display());
    let from = git(&["rev-parse", "HEAD"])?;
    let to = source::git_at(landed, &["rev-parse", "HEAD"])?;
    let (from, to) = (from.trim(), to.trim());
    if from == to {
        return Ok(());
    }

    // Borrow the landed objects until the fast-forward checks pass.
    let objects = source::git_at(landed, &["rev-parse", "--path-format=absolute", "--git-path", "objects"])?;
    let check = |args: &[&str]| Command::new("git").current_dir(player)
        .env("GIT_ALTERNATE_OBJECT_DIRECTORIES", objects.trim()).args(args).output();
    let ancestry = check(&["merge-base", "--is-ancestor", from, to])?;
    match ancestry.status.code() {
        Some(0) => {}
        Some(1) => bail!("{SHARED_BASE} has commits of its own and cannot fast-forward to {to}"),
        _ => bail!("cannot check ancestry: {}", String::from_utf8_lossy(&ancestry.stderr)),
    }
    // Refresh stale timestamps. Exit 1 means local changes, which read-tree checks for conflicts.
    let refresh = check(&["update-index", "--refresh"])?;
    ensure!(matches!(refresh.status.code(), Some(0 | 1)), "cannot refresh index: {}", String::from_utf8_lossy(&refresh.stderr));
    let tree = check(&["read-tree", "--dry-run", "-m", "-u", from, to])?;
    ensure!(tree.status.success(), "fast-forward would overwrite uncommitted edits: {}", String::from_utf8_lossy(&tree.stderr));

    git(&["fetch", "--no-tags", "--no-write-fetch-head", "--no-recurse-submodules",
        landed.to_str().context("invalid landed checkout path")?, to])?;
    install_git_hook(player)?;
    let out = wc_landing::orch(&reference, from, to).current_dir(player).output()?;
    ensure!(out.status.success(), "fast-forward failed: {}", String::from_utf8_lossy(&out.stderr));
    ensure!(git(&["rev-parse", "HEAD"])?.trim() == to, "{SHARED_BASE} did not advance to {to}");
    Ok(())
}

pub fn install_git_hook(repo: &Path) -> Result<PathBuf> {
    let script = format!("{HEADER}{}", wc_landing::hook());
    let common = source::git_at(repo, &["rev-parse", "--path-format=absolute", "--git-common-dir"])?
        .trim()
        .to_string();
    let hooks_dir = PathBuf::from(common).join("hooks");
    fs::create_dir_all(&hooks_dir)?;
    let hook = hooks_dir.join("reference-transaction");
    if fs::read(&hook).ok().as_deref() != Some(script.as_bytes()) {
        let tmp = hooks_dir.join(format!("reference-transaction.tmp-{}", std::process::id()));
        fs::write(&tmp, script.as_bytes())?;
        if let Err(err) = fs::rename(&tmp, &hook) {
            let _ = fs::remove_file(&tmp);
            if fs::read(&hook).ok().as_deref() != Some(script.as_bytes()) {
                return Err(err.into());
            }
        }
    }
    let obsolete = hooks_dir.join("pre-commit");
    if fs::read(&obsolete).is_ok_and(|bytes| bytes.starts_with(HEADER.as_bytes())) {
        fs::remove_file(obsolete)?;
    }
    if let Ok(custom) = source::git_at(repo, &["config", "--get", "core.hooksPath"]) {
        let custom = custom.trim();
        if !custom.is_empty() {
            eprintln!(
                "wc-dev: warning: git config core.hooksPath is set to `{custom}`, so {} will not run",
                hook.display()
            );
        }
    }
    Ok(hook)
}

#[cfg(test)]
mod tests {
    use super::{check_command, install_git_hook};
    use wc_landing::SHARED_BASE;
    use std::{fs, path::Path, process::Command};

    fn git_out(cwd: &Path, args: &[&str]) -> std::process::Output {
        Command::new("git").args(args).current_dir(cwd).output().unwrap()
    }

    fn git_ok(cwd: &Path, args: &[&str]) {
        let out = git_out(cwd, args);
        assert!(
            out.status.success(),
            "git {} failed in {}:\n{}{}",
            args.join(" "),
            cwd.display(),
            String::from_utf8_lossy(&out.stdout),
            String::from_utf8_lossy(&out.stderr)
        );
    }

    #[test]
    fn blocks_sleep_bare_cargo_and_player_rm_and_allows_wc_dev_cargo() {
        assert!(check_command("sleep 60").is_some());
        assert!(check_command("Start-Sleep -Seconds 30").is_some());
        for test in ["cargo test --workspace", "wc-dev cargo test", "./crates/wc-dev/target/bin/wc-dev.exe cargo t"] {
            assert!(check_command(test).unwrap().contains("wc-dev verify --suite"));
        }
        assert!(check_command("cargo build").is_some());
        assert!(check_command("Remove-Item -Recurse -Force player/").is_some());
        assert!(check_command("wc-dev verify --suite workspace").is_none());
        assert!(check_command("./crates/wc-dev/target/bin/wc-dev.exe cargo build").is_none());
        assert!(check_command("git status").is_none());
        assert!(check_command("git commit -m fix").is_none());
        assert!(check_command("git -C ../other-worktree commit -m fix").is_none());
    }

    #[test]
    fn only_orch_can_move_base_across_worktrees() {
        let tmp = tempfile::tempdir().unwrap();
        let main = tmp.path().join("main");
        let wt_branch = tmp.path().join("wt-branch");
        let wt_base = tmp.path().join("wt-base");
        fs::create_dir_all(&main).unwrap();

        git_ok(&main, &["init", "-q", "-b", SHARED_BASE]);
        git_ok(&main, &["config", "user.email", "test@example.org"]);
        git_ok(&main, &["config", "user.name", "test"]);
        git_ok(&main, &["config", "core.autocrlf", "false"]);
        fs::write(main.join("base.txt"), "base\n").unwrap();
        git_ok(&main, &["add", "-A"]);
        git_ok(&main, &["commit", "-q", "-m", "initial"]);

        let old_hook = main.join(".git/hooks/pre-commit");
        fs::write(&old_hook, super::HEADER).unwrap();
        let hook = install_git_hook(&main).unwrap();
        assert!(!old_hook.exists());
        assert!(hook.is_file());
        fs::write(&old_hook, "#!/bin/sh\nexit 0\n").unwrap();
        assert_eq!(install_git_hook(&main).unwrap(), hook);
        assert!(old_hook.exists());

        // Linked worktree on its own branch while the main checkout remains on SHARED_BASE.
        git_ok(&main, &["worktree", "add", "-q", "-b", "orch/card", wt_branch.to_str().unwrap(), SHARED_BASE]);

        // A direct commit on base is refused even from another worktree.
        fs::write(main.join("bad.txt"), "bad\n").unwrap();
        git_ok(&main, &["add", "bad.txt"]);
        let refused_main = git_out(&main, &["commit", "-m", "direct on base"]);
        assert!(!refused_main.status.success(), "commit on base in main checkout must be refused");
        let message = String::from_utf8_lossy(&refused_main.stderr);
        assert!(message.contains(SHARED_BASE) && message.contains("orch and wc-orch"), "{message}");
        let refused_via_c = git_out(&wt_branch, &["-C", main.to_str().unwrap(), "commit", "-m", "via -C"]);
        assert!(!refused_via_c.status.success(), "git -C <main> commit on base must be refused");
        git_ok(&main, &["reset", "--hard", "-q"]);

        // A different branch stays writable, directly or via `git -C`.
        fs::write(wt_branch.join("card.txt"), "v1\n").unwrap();
        git_ok(&main, &["-C", wt_branch.to_str().unwrap(), "add", "card.txt"]);
        let ok_via_c = git_out(&main, &["-C", wt_branch.to_str().unwrap(), "commit", "-q", "-m", "work via -C"]);
        assert!(ok_via_c.status.success(), "{ok_via_c:?}");

        fs::write(wt_branch.join("card2.txt"), "v2\n").unwrap();
        git_ok(&wt_branch, &["add", "card2.txt"]);
        let ok_direct = git_out(&wt_branch, &["commit", "-q", "-m", "work direct"]);
        assert!(ok_direct.status.success(), "{ok_direct:?}");

        // Even the exact detached merge commit cannot be landed by hand.
        let wt_merge = tmp.path().join("wt-merge");
        git_ok(&main, &["worktree", "add", "-q", "--detach", wt_merge.to_str().unwrap(), SHARED_BASE]);
        git_ok(&wt_merge, &["merge", "--no-ff", "-q", "-m", "Merge orch/card", "orch/card"]);
        let head = |dir: &Path| String::from_utf8(git_out(dir, &["rev-parse", "HEAD"]).stdout).unwrap().trim().to_owned();
        let from = head(&main);
        let merged = head(&wt_merge);
        let reference = format!("refs/heads/{SHARED_BASE}");
        let refuse = |out: std::process::Output| {
            assert!(!out.status.success());
            assert!(String::from_utf8_lossy(&out.stderr).contains("wc-orch enqueue"), "{out:?}");
            assert_eq!(head(&main), from);
            git_ok(&main, &["reset", "--hard", "-q"]);
        };
        refuse(git_out(&main, &["merge", "--ff-only", "-q", &merged]));
        // Neither orchestrator can use an authorization from a different base.
        refuse(wc_landing::command(&reference, &head(&wt_branch), &merged, true).current_dir(&main).output().unwrap());
        refuse(wc_landing::orch(&reference, &head(&wt_branch), &merged).current_dir(&main).output().unwrap());
        let land = |from, to, checked_out| {
            let out = wc_landing::command(&reference, from, to, checked_out).current_dir(&main).output().unwrap();
            assert!(out.status.success(), "{out:?}");
        };
        let card = head(&wt_branch);
        let out = wc_landing::orch(&reference, &from, &card).current_dir(&main).output().unwrap();
        assert!(out.status.success(), "{out:?}");
        assert_eq!(head(&main), card);
        land(&card, &merged, true);
        assert_eq!(head(&main), merged);

        // Detached HEAD stays writable. The base ref remains protected.
        git_ok(&main, &["checkout", "-q", "--detach"]);
        fs::write(main.join("detached.txt"), "detached\n").unwrap();
        git_ok(&main, &["add", "detached.txt"]);
        let ok_detached = git_out(&main, &["commit", "-q", "-m", "detached"]);
        assert!(ok_detached.status.success(), "{ok_detached:?}");
        let detached = head(&main);
        let refused = git_out(&main, &["update-ref", &reference, &detached, &merged]);
        assert!(!refused.status.success());
        land(&merged, &detached, false);

        git_ok(&main, &["worktree", "add", "-q", wt_base.to_str().unwrap(), SHARED_BASE]);
        assert_eq!(head(&wt_base), detached);
        fs::write(wt_base.join("bad2.txt"), "bad2\n").unwrap();
        git_ok(&wt_base, &["add", "bad2.txt"]);
        let refused_wt = git_out(&wt_base, &["commit", "-m", "direct on base in worktree"]);
        assert!(!refused_wt.status.success(), "commit on base in any worktree must be refused");
        assert!(
            String::from_utf8_lossy(&refused_wt.stderr).contains(SHARED_BASE),
            "{}",
            String::from_utf8_lossy(&refused_wt.stderr)
        );
    }
}
