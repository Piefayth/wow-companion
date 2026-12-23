//! An orch landing authorizes one exact Git reference transaction.
use std::process::Command;

pub const SHARED_BASE: &str = "probe-windows-findings";

const ACTION: &str = "GIT_REFLOG_ACTION";

fn action(reference: &str, from: &str, to: &str) -> String {
    format!("orch land {from} {to} {reference}")
}

/// Shell body for Git's reference-transaction hook.
pub fn hook() -> String {
    let expected = action("$ref", "$old", "$new");
    format!(r#"[ "$1" = prepared ] || exit 0
while read -r old new ref; do
    [ "$ref" = 'refs/heads/{SHARED_BASE}' ] || continue
    [ "$old" = "$new" ] && continue
    [ "${ACTION}" = "{expected}" ] && continue
    echo "Refused: only orch may update $ref." >&2
    exit 1
done
"#)
}

/// orch advances the player's checked-out branch without stashing or overwriting ignored files.
pub fn orch(reference: &str, from: &str, to: &str) -> Command {
    let mut git = Command::new("git");
    git.env(ACTION, action(reference, from, to));
    git.args(["merge", "--ff-only", "--no-autostash", "--no-overwrite-ignore", "-q", to]);
    git
}
