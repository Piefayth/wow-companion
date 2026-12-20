use std::process::Command;

/// Scope the reference-transaction hook's authorization to this Git child and
/// the exact old object, new object and full ref Git must prepare.
pub fn command(reference: &str, from: &str, to: &str, checked_out: bool) -> Command {
    let mut git = Command::new("git");
    git.env("GIT_REFLOG_ACTION", format!("wc-orch land {from} {to} {reference}"));
    if checked_out {
        git.args(["merge", "--ff-only", "-q", to]);
    } else {
        git.args(["update-ref", reference, to, from]);
    }
    git
}
