//! Deterministic guardrails:
//! - Claude Code `PreToolUse` hook (`wc-dev guard-hook`, <2 ms startup, 0 Python):
//!   1. Blocks sleep/poll loops inside agent turns.
//!   2. Directs tests to verify and other Cargo commands to the build wrapper.
//!   3. Blocks destructive recursive deletes targeting `player/` or checkout roots.
//! - Repository git `pre-commit` hook (`wc-dev install-hooks`), installed into
//!   `<git-common-dir>/hooks/pre-commit` so it is shared by every worktree and enforced for every
//!   agent and shell: refuses `git commit` when the worktree where the commit lands is on the base
//!   branch (`suites::SHARED_BASE`).
use crate::source;
use anyhow::{Result, ensure};
use std::{
    fs,
    io::{self, Read},
    path::{Path, PathBuf},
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

fn pre_commit_script(base: &str) -> Result<String> {
    ensure!(
        !base.is_empty() && !base.contains(['\'', '\n', '\r']),
        "invalid base branch name: {base:?}"
    );
    Ok(format!(
        "#!/bin/sh\n\
         # Managed by wc-dev (`wc-dev install-hooks`).\n\
         branch=$(git symbolic-ref -q --short HEAD 2>/dev/null || true)\n\
         if [ \"$branch\" = '{base}' ]; then\n\
           echo \"Refused: never commit directly to $branch.\" >&2\n\
           echo \"Work on an isolated branch or worktree, pass 'wc-dev verify --changed', then fast-forward or enqueue via wc-orch.\" >&2\n\
           exit 1\n\
         fi\n"
    ))
}

/// Install the repository's `pre-commit` hook into `<git-common-dir>/hooks/pre-commit` so every
/// worktree refuses direct commits on `base` while allowing commits on any other branch or
/// detached HEAD. Idempotent and atomic (temp file + rename).
pub fn install_git_hook(repo: &Path, base: &str) -> Result<PathBuf> {
    let script = pre_commit_script(base)?;
    let common = source::git_at(repo, &["rev-parse", "--path-format=absolute", "--git-common-dir"])?
        .trim()
        .to_string();
    let hooks_dir = PathBuf::from(common).join("hooks");
    fs::create_dir_all(&hooks_dir)?;
    let hook = hooks_dir.join("pre-commit");
    if fs::read(&hook).ok().as_deref() != Some(script.as_bytes()) {
        let tmp = hooks_dir.join(format!("pre-commit.tmp-{}", std::process::id()));
        fs::write(&tmp, script.as_bytes())?;
        if let Err(err) = fs::rename(&tmp, &hook) {
            let _ = fs::remove_file(&tmp);
            if fs::read(&hook).ok().as_deref() != Some(script.as_bytes()) {
                return Err(err.into());
            }
        }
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
    use crate::suites::SHARED_BASE;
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
        // Direct commits on base are refused by the git pre-commit hook in the target worktree,
        // never by matching `git commit` command strings against the session's checkout.
        assert!(check_command("git commit -m fix").is_none());
        assert!(check_command("git -C ../other-worktree commit -m fix").is_none());
    }

    #[test]
    fn pre_commit_hook_decides_by_target_worktree_branch_and_keeps_ff_merges_working() {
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

        let hook = install_git_hook(&main, SHARED_BASE).unwrap();
        assert!(hook.is_file());
        // Idempotent second install leaves the same hook intact.
        assert_eq!(install_git_hook(&main, SHARED_BASE).unwrap(), hook);

        // Linked worktree on its own branch while the main checkout remains on SHARED_BASE.
        git_ok(&main, &["worktree", "add", "-q", "-b", "orch/card", wt_branch.to_str().unwrap(), SHARED_BASE]);

        // 1. Direct commit on base in the main checkout is refused.
        fs::write(main.join("bad.txt"), "bad\n").unwrap();
        git_ok(&main, &["add", "bad.txt"]);
        let refused_main = git_out(&main, &["commit", "-m", "direct on base"]);
        assert!(!refused_main.status.success(), "commit on base in main checkout must be refused");
        assert!(
            String::from_utf8_lossy(&refused_main.stderr).contains(SHARED_BASE),
            "{}",
            String::from_utf8_lossy(&refused_main.stderr)
        );
        // Same refusal when invoked from another worktree targeting the main checkout via -C.
        let refused_via_c = git_out(&wt_branch, &["-C", main.to_str().unwrap(), "commit", "-m", "via -C"]);
        assert!(!refused_via_c.status.success(), "git -C <main> commit on base must be refused");
        git_ok(&main, &["reset", "--hard", "-q"]);

        // 2. Commit on a branch in another worktree succeeds even when invoked from the main
        // checkout (which sits on base) via `git -C` or directly inside that worktree.
        fs::write(wt_branch.join("card.txt"), "v1\n").unwrap();
        git_ok(&main, &["-C", wt_branch.to_str().unwrap(), "add", "card.txt"]);
        let ok_via_c = git_out(&main, &["-C", wt_branch.to_str().unwrap(), "commit", "-q", "-m", "work via -C"]);
        assert!(ok_via_c.status.success(), "{ok_via_c:?}");

        fs::write(wt_branch.join("card2.txt"), "v2\n").unwrap();
        git_ok(&wt_branch, &["add", "card2.txt"]);
        let ok_direct = git_out(&wt_branch, &["commit", "-q", "-m", "work direct"]);
        assert!(ok_direct.status.success(), "{ok_direct:?}");

        // 3. wc-orch's merge flow (detached `--no-ff` merge in a worktree, then `--ff-only`
        // landing onto base in the main checkout) succeeds with the hook installed.
        let wt_merge = tmp.path().join("wt-merge");
        git_ok(&main, &["worktree", "add", "-q", "--detach", wt_merge.to_str().unwrap(), SHARED_BASE]);
        git_ok(&wt_merge, &["merge", "--no-ff", "-q", "-m", "Merge orch/card", "orch/card"]);
        let merged = String::from_utf8(git_out(&wt_merge, &["rev-parse", "HEAD"]).stdout).unwrap();
        git_ok(&main, &["merge", "--ff-only", "-q", merged.trim()]);

        // 4. Detaching main and checking out base in another worktree still refuses commits on
        // base there, while detached HEAD allows commits.
        git_ok(&main, &["checkout", "-q", "--detach"]);
        fs::write(main.join("detached.txt"), "detached\n").unwrap();
        git_ok(&main, &["add", "detached.txt"]);
        let ok_detached = git_out(&main, &["commit", "-q", "-m", "detached"]);
        assert!(ok_detached.status.success(), "{ok_detached:?}");

        git_ok(&main, &["worktree", "add", "-q", wt_base.to_str().unwrap(), SHARED_BASE]);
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
