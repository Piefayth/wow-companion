//! Each orchestrator authorizes one exact Git reference transaction.
use std::process::Command;

pub const SHARED_BASE: &str = "probe-windows-findings";

const ACTION: &str = "GIT_REFLOG_ACTION";
const WC_ORCH: &str = "wc-orch";
const ORCH: &str = "orch";

fn action(who: &str, reference: &str, from: &str, to: &str) -> String {
    format!("{who} land {from} {to} {reference}")
}

/// Shell body for Git's reference-transaction hook.
pub fn hook() -> String {
    let [wc_orch, orch] = [WC_ORCH, ORCH].map(|who| action(who, "$ref", "$old", "$new"));
    format!(r#"[ "$1" = prepared ] || exit 0
while read -r old new ref; do
    [ "$ref" = 'refs/heads/{SHARED_BASE}' ] || continue
    [ "$old" = "$new" ] && continue
    case "${ACTION}" in
        "{wc_orch}"|"{orch}") continue ;;
    esac
    echo "Refused: only {ORCH} and {WC_ORCH} may update $ref. Use {WC_ORCH} enqueue." >&2
    exit 1
done
"#)
}

fn authorized(who: &str, reference: &str, from: &str, to: &str) -> Command {
    let mut git = Command::new("git");
    git.env(ACTION, action(who, reference, from, to));
    git
}

/// orch advances the player's checked-out branch without stashing or overwriting ignored files.
pub fn orch(reference: &str, from: &str, to: &str) -> Command {
    let mut git = authorized(ORCH, reference, from, to);
    git.args(["merge", "--ff-only", "--no-autostash", "--no-overwrite-ignore", "-q", to]);
    git
}

/// wc-orch also lands on a base that isn't checked out.
pub fn command(reference: &str, from: &str, to: &str, checked_out: bool) -> Command {
    let mut git = authorized(WC_ORCH, reference, from, to);
    if checked_out {
        git.args(["merge", "--ff-only", "-q", to]);
    } else {
        git.args(["update-ref", reference, to, from]);
    }
    git
}
