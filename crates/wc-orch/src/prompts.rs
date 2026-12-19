//! What the agents are told. Pure, so every prompt is testable text.
use crate::{
    machine::{Outcome, TaskState},
    model::Task,
};
use std::path::PathBuf;

fn answers_section(answers: &[String]) -> String {
    if answers.is_empty() {
        return String::new();
    }
    let mut s = String::from("\n## The player's answers on this card (binding)\n");
    for a in answers {
        s.push_str(&format!("- {a}\n"));
    }
    s
}

fn attachments_section(attachments: &[PathBuf], resumed: bool) -> String {
    if attachments.is_empty() {
        return String::new();
    }
    let heading = if resumed { "New attached images" } else { "Attached images" };
    let mut s = format!("\n## {heading}\nInspect these image(s) attached to this card:\n");
    for path in attachments {
        s.push_str(&format!("- `{}`\n", path.display()));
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
    state: &TaskState,
    base: &str,
    checks: &[Vec<String>],
    attachments: &[PathBuf],
    resumed: bool,
) -> String {
    let news = if state.feedback.is_empty() {
        String::new()
    } else {
        format!("\n## Since your last run\n{}\n", state.feedback.join("\n\n"))
    };
    let answers = answers_section(state.answers_for(resumed));
    let images = attachments_section(attachments, resumed);
    if resumed {
        return format!(
            "{images}{answers}{news}\nContinue card `{id}` on this branch: act on what is above, commit, and end your turn with a short summary: what you just changed and the current state of the branch.\n",
            id = task.id
        );
    }
    format!(
        "You are the worker for card `{id}` ({title}) in a git worktree on its own branch, which merges onto `{base}` when done.\n\
         \n## Spec\n{spec}\n{images}{answers}{news}\
         \n## How this works\n\
         - Stay inside the spec. The repository's CLAUDE.md rules apply in full.\n\
         - Commit your work on this branch. Anything left uncommitted is committed for you when you end your turn.\n\
         - Run `wc-dev lint` and the specific tests for what you change. Do not run `wc-dev verify` itself: when you end your turn, \
         the orchestrator merges `{base}` into the branch and runs {checks}, and any failure comes back to you in this same session.\n\
         - End your turn with a short summary: what changed, what was deleted, what you ran.\n",
        id = task.id,
        title = task.title,
        spec = spec.trim(),
        checks = checks_line(checks),
    )
}

pub fn review(task: &Task, spec: &str, answers: &[String], attachments: &[PathBuf], base: &str) -> String {
    format!(
        "You review card `{id}` ({title}). Its branch is checked out here and has passed its checks.\n\
         Read the change yourself with `git diff {base}...HEAD` (and any file you need). Do not edit anything.\n\
         \n## Spec\n{spec}\n{images}{answers}\
         \n## The bar\n\
         Judge the diff against the spec, the player's answers above, and the repository's CLAUDE.md rules. \
         Everything in the diff that breaks them is `must_fix`: bugs, weakened tests, kept old versions or shims, \
         second owners of one fact, stale comments beside touched code, missing deletions or proof. \
         `backlog` is only for problems outside this diff.\n\
         \nEnd your reply with exactly one JSON object:\n\
         {{\"verdict\": \"approve\" | \"must_fix\", \"summary\": \"one sentence\", \"must_fix\": [\"...\"], \"backlog\": [\"...\"]}}\n",
        id = task.id,
        title = task.title,
        spec = spec.trim(),
        images = attachments_section(attachments, false),
        answers = answers_section(answers),
    )
}

#[derive(serde::Deserialize)]
struct Verdict {
    verdict: String,
    #[serde(default)]
    summary: String,
    #[serde(default)]
    must_fix: Vec<String>,
    #[serde(default)]
    backlog: Vec<String>,
}

/// The reviewer's verdict: the last JSON object in its reply that parses as one, whatever follows it.
pub fn verdict(text: &str) -> Outcome {
    let parsed = text
        .match_indices('{')
        .rev()
        .find_map(|(start, _)| serde_json::Deserializer::from_str(&text[start..]).into_iter::<Verdict>().next()?.ok());
    match parsed {
        Some(v) if v.verdict == "approve" => {
            Outcome::Approved { summary: crate::agent::clip(v.summary.trim(), 2000), backlog: v.backlog }
        }
        Some(v) if v.verdict == "must_fix" && !v.must_fix.is_empty() => {
            Outcome::MustFix { summary: crate::agent::clip(v.summary.trim(), 2000), items: v.must_fix, backlog: v.backlog }
        }
        _ => Outcome::NoVerdict { text: crate::agent::clip(text, 2000) },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn task() -> Task {
        Task { id: "c1".into(), title: "Card".into(), ..Default::default() }
    }

    fn state(feedback: &[&str], answers: &[&str]) -> TaskState {
        let mut s = TaskState::new(crate::machine::Rules { tries: 1, max_batch: 1, review: false });
        s.feedback = feedback.iter().map(|f| f.to_string()).collect();
        s.answers = answers.iter().map(|a| a.to_string()).collect();
        s
    }

    #[test]
    fn a_resumed_worker_hears_only_what_changed() {
        let s = state(&["The checks failed:\nFAIL x"], &[]);
        let p = work(&task(), "SPEC", &s, "main", &[vec!["wc-dev".into(), "lint".into()]], &[], true);
        assert!(p.contains("FAIL x") && !p.contains("SPEC"));
        let p = work(&task(), "SPEC", &s, "main", &[vec!["wc-dev".into(), "lint".into()]], &[], false);
        assert!(p.contains("SPEC") && p.contains("FAIL x") && p.contains("`wc-dev lint`"));
    }

    #[test]
    fn answers_and_attachments_reach_both_prompts() {
        let s = state(&[], &["Keep the pack tests"]);
        let img = vec![PathBuf::from(r"S:\wc-orch\attachments\c1\01-bug-abcdef.png")];
        let fresh = work(&task(), "", &s, "main", &[], &img, false);
        let resumed = work(&task(), "", &s, "main", &[], &img, true);
        let rev = review(&task(), "", &s.answers, &img, "main");
        for p in [&fresh, &resumed, &rev] {
            assert!(p.contains("Keep the pack tests"), "{p}");
            assert!(p.contains("01-bug-abcdef.png"), "{p}");
        }
        assert!(fresh.contains("## Attached images"));
        assert!(resumed.contains("## New attached images"));
        assert!(rev.contains("## Attached images"));
    }

    #[test]
    fn verdicts_parse_strictly() {
        assert_eq!(
            verdict("ok\n```json\n{\"verdict\":\"approve\",\"summary\":\"Clean port.\",\"backlog\":[\"later\"]}\n```"),
            Outcome::Approved { summary: "Clean port.".into(), backlog: vec!["later".into()] }
        );
        assert_eq!(
            verdict("{\"verdict\":\"must_fix\",\"must_fix\":[\"a {b}\"]}"),
            Outcome::MustFix { summary: String::new(), items: vec!["a {b}".into()], backlog: vec![] }
        );
        assert_eq!(
            verdict("```json\n{\"verdict\":\"approve\"}\n```\n(Checked `fn helper() {}` too.)"),
            Outcome::Approved { summary: String::new(), backlog: vec![] },
            "braces after the verdict"
        );
        assert!(matches!(verdict("{\"verdict\":\"must_fix\",\"must_fix\":[]}"), Outcome::NoVerdict { .. }));
        assert!(matches!(verdict("looks fine to me"), Outcome::NoVerdict { .. }));
    }
}
