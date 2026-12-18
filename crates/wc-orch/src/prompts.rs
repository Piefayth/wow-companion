//! What the agents are told. Pure, so every prompt is testable text.
use crate::{
    machine::Outcome,
    model::{Decision, Task},
};

fn decisions_section(decisions: &[&Decision]) -> String {
    if decisions.is_empty() {
        return String::new();
    }
    let mut s = String::from("\n## The player's binding decisions\n");
    for d in decisions {
        s.push_str(&format!("- {}: {}\n", d.id, d.rule));
    }
    s
}

fn checks_line(checks: &[Vec<String>]) -> String {
    checks.iter().map(|c| format!("`{}`", c.join(" "))).collect::<Vec<_>>().join(", ")
}

/// The worker's prompt: the whole card for a new session, only what changed for a resumed one.
pub fn work(
    task: &Task,
    spec: &str,
    decisions: &[&Decision],
    feedback: &[String],
    base: &str,
    checks: &[Vec<String>],
    resumed: bool,
) -> String {
    let news = if feedback.is_empty() {
        String::new()
    } else {
        format!("\n## Since your last run\n{}\n", feedback.join("\n\n"))
    };
    if resumed {
        return format!(
            "{news}\nContinue card `{id}` on this branch: fix what is reported above, commit, and end your turn with a short summary.\n",
            id = task.id
        );
    }
    format!(
        "You are the worker for card `{id}` ({title}) in a git worktree on its own branch, which merges onto `{base}` when done.\n\
         \n## Spec\n{spec}\n{decisions}{news}\
         \n## How this works\n\
         - Stay inside the spec. The repository's CLAUDE.md rules apply in full.\n\
         - Commit your work on this branch. Anything left uncommitted is committed for you when you end your turn.\n\
         - Run `wc-dev lint` and the specific tests for what you change. Do not run `wc-dev verify` itself: when you end your turn, \
         the orchestrator merges `{base}` into the branch and runs {checks}, and any failure comes back to you in this same session.\n\
         - End your turn with a short summary: what changed, what was deleted, what you ran.\n",
        id = task.id,
        title = task.title,
        spec = spec.trim(),
        decisions = decisions_section(decisions),
        checks = checks_line(checks),
    )
}

pub fn review(task: &Task, spec: &str, decisions: &[&Decision], base: &str) -> String {
    format!(
        "You review card `{id}` ({title}). Its branch is checked out here and has passed its checks.\n\
         Read the change yourself with `git diff {base}...HEAD` (and any file you need). Do not edit anything.\n\
         \n## Spec\n{spec}\n{decisions}\
         \n## The bar\n\
         Judge the diff against the spec, the decisions above, and the repository's CLAUDE.md rules. \
         Everything in the diff that breaks them is `must_fix`: bugs, weakened tests, kept old versions or shims, \
         second owners of one fact, stale comments beside touched code, missing deletions or proof. \
         `backlog` is only for problems outside this diff.\n\
         \nEnd your reply with exactly one JSON object:\n\
         {{\"verdict\": \"approve\" | \"must_fix\", \"must_fix\": [\"...\"], \"backlog\": [\"...\"]}}\n",
        id = task.id,
        title = task.title,
        spec = spec.trim(),
        decisions = decisions_section(decisions),
    )
}

#[derive(serde::Deserialize)]
struct Verdict {
    verdict: String,
    #[serde(default)]
    must_fix: Vec<String>,
    #[serde(default)]
    backlog: Vec<String>,
}

/// The reviewer's verdict: the last JSON object in its reply that parses as one.
pub fn verdict(text: &str) -> Outcome {
    let parsed = text
        .match_indices('{')
        .rev()
        .find_map(|(start, _)| {
            let end = text.rfind('}')?;
            (end > start).then(|| serde_json::from_str::<Verdict>(&text[start..=end]).ok()).flatten()
        });
    match parsed {
        Some(v) if v.verdict == "approve" => Outcome::Approved { backlog: v.backlog },
        Some(v) if v.verdict == "must_fix" && !v.must_fix.is_empty() => Outcome::MustFix { items: v.must_fix, backlog: v.backlog },
        _ => Outcome::NoVerdict { text: crate::agent::clip(text, 2000) },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn task() -> Task {
        Task { id: "c1".into(), title: "Card".into(), ..Default::default() }
    }

    #[test]
    fn a_resumed_worker_hears_only_what_changed() {
        let fb = vec!["The checks failed:\nFAIL x".to_string()];
        let p = work(&task(), "SPEC", &[], &fb, "main", &[vec!["wc-dev".into(), "lint".into()]], true);
        assert!(p.contains("FAIL x") && !p.contains("SPEC"));
        let p = work(&task(), "SPEC", &[], &fb, "main", &[vec!["wc-dev".into(), "lint".into()]], false);
        assert!(p.contains("SPEC") && p.contains("FAIL x") && p.contains("`wc-dev lint`"));
    }

    #[test]
    fn decisions_reach_both_prompts() {
        let d = Decision { id: "D1".into(), date: String::new(), tags: vec![], quote: String::new(), rule: "No gates".into() };
        assert!(work(&task(), "", &[&d], &[], "main", &[], false).contains("D1: No gates"));
        assert!(review(&task(), "", &[&d], "main").contains("D1: No gates"));
    }

    #[test]
    fn verdicts_parse_strictly() {
        assert_eq!(
            verdict("ok\n```json\n{\"verdict\":\"approve\",\"backlog\":[\"later\"]}\n```"),
            Outcome::Approved { backlog: vec!["later".into()] }
        );
        assert_eq!(
            verdict("{\"verdict\":\"must_fix\",\"must_fix\":[\"a {b}\"]}"),
            Outcome::MustFix { items: vec!["a {b}".into()], backlog: vec![] }
        );
        assert!(matches!(verdict("{\"verdict\":\"must_fix\",\"must_fix\":[]}"), Outcome::NoVerdict { .. }));
        assert!(matches!(verdict("looks fine to me"), Outcome::NoVerdict { .. }));
    }
}
