//! The Git reference transaction that wc-dev guards and wc-orch prepares.
use anyhow::{Result, ensure};
use std::process::Command;

const ACTION: &str = "GIT_REFLOG_ACTION";

fn action(reference: &str, from: &str, to: &str) -> String {
    format!("wc-orch land {from} {to} {reference}")
}

/// Shell body for Git's reference-transaction hook.
pub fn hook(base: &str) -> Result<String> {
    ensure!(
        !base.is_empty() && !base.contains(['\'', '\n', '\r']),
        "invalid base branch name: {base:?}"
    );
    let expected = action("$ref", "$old", "$new");
    Ok(format!(r#"[ "$1" = prepared ] || exit 0
while read -r old new ref; do
    [ "$ref" = 'refs/heads/{base}' ] || continue
    [ "$old" = "$new" ] && continue
    [ "${ACTION}" = "{expected}" ] && continue
    echo "Refused: only wc-orch may update $ref. Use wc-orch enqueue." >&2
    exit 1
done
"#))
}

/// Authorize exactly this ref update in the landing child.
pub fn command(reference: &str, from: &str, to: &str, checked_out: bool) -> Command {
    let mut git = Command::new("git");
    git.env(ACTION, action(reference, from, to));
    if checked_out {
        git.args(["merge", "--ff-only", "-q", to]);
    } else {
        git.args(["update-ref", reference, to, from]);
    }
    git
}
