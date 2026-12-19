//! What the agents are told. Pure, so every prompt is testable text.
use crate::{
    machine::{Outcome, Session, TaskState},
    model::{Deliver, Task},
    store::OUTPUTS_ENV,
};
use std::path::{Path, PathBuf};

/// Single source of truth for the diff quality bar shared by both worker and reviewer prompts.
const BAR: &str = "bugs, out-of-scope additions (features, refactors, or test suites outside the \
spec), weakened tests or mocked-out core logic, kept old versions or shims, borrowed flags or \
special-case patches, second owners of one fact or constant, stale comments beside touched code, \
missing deletions or proof";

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

fn prior_review_section(state: &TaskState) -> String {
    if state.reviewed_head.is_none() && state.last_must_fix.is_empty() && state.backlog.is_empty() {
        return String::new();
    }
    let mut s = String::from("\n## Previous review\n");
    if let Some(head) = &state.reviewed_head {
        s.push_str(&format!("Last reviewed commit: `{head}`.\n"));
    }
    if !state.last_must_fix.is_empty() {
        s.push_str("Prior `must_fix` items to verify:\n");
        for item in &state.last_must_fix {
            s.push_str(&format!("- {item}\n"));
        }
    }
    if !state.backlog.is_empty() {
        s.push_str("Prior `backlog` items (already accepted as non-blocking — do NOT promote to `must_fix`):\n");
        for item in &state.backlog {
            s.push_str(&format!("- {item}\n"));
        }
    }
    s.push_str(
        "Scope rule: verify each prior `must_fix` item and judge the new changes since the last review. \
         Do not promote prior `backlog` items to `must_fix`, and do not reopen untouched code that already \
         passed earlier review unless the new changes broke it.\n",
    );
    s
}

fn checks_line(checks: &[Vec<String>]) -> String {
    checks.iter().map(|c| format!("`{}`", c.join(" "))).collect::<Vec<_>>().join(", ")
}

/// The worker's prompt: the whole card for a new session, only what changed for a resumed one.
#[allow(clippy::too_many_arguments)]
pub fn work(
    task: &Task,
    spec: &str,
    state: &TaskState,
    base: &str,
    checks: &[Vec<String>],
    attachments: &[PathBuf],
    outputs_dir: &Path,
    resumed: bool,
) -> String {
    let news = if state.feedback.is_empty() {
        String::new()
    } else {
        format!("\n## Since your last run\n{}\n", state.feedback.join("\n\n"))
    };
    let answers = answers_section(state.answers_for(resumed));
    let images = attachments_section(attachments, resumed);
    let out_path = outputs_dir.display();
    if task.deliver == Deliver::Player {
        if resumed {
            return format!(
                "{images}{answers}{news}\nContinue card `{id}`: update your deliverable in this job's outputs directory `${OUTPUTS_ENV}` (`{out_path}`, seeded with a copy of your previous outputs — write only here, not to earlier job directories). \
                 Commits on this branch do not land on `{base}`. End your turn with a short summary of what changed.\n",
                id = task.id,
            );
        }
        return format!(
            "You are the worker for card `{id}` ({title}) in a git worktree on its own branch (based on `{base}`). \
             This card delivers to the player, not to `{base}`: commits on this branch are never checked or merged.\n\
             \n## Spec\n{spec}\n{images}{answers}{news}\
             \n## How this works\n\
             - Write your deliverable files (Markdown reports, images, interactive HTML, etc.) into `${OUTPUTS_ENV}` (`{out_path}`). \
             The player reads those files on the board; your closing message is not saved as a file, and ending your turn with an empty `${OUTPUTS_ENV}` rejects the turn.\n\
             - Stay inside the spec. Read the repository and run read-only commands as needed; do not expect commits on this branch to land on `{base}`.\n\
             - End your turn with a short summary of what you delivered in `${OUTPUTS_ENV}`.\n",
            id = task.id,
            title = task.title,
            spec = spec.trim(),
        );
    }
    if resumed {
        return format!(
            "{images}{answers}{news}\nContinue card `{id}` on this branch: act on what is above, commit, and end your turn with a short summary: what changed and the overall outcome on this branch. \
             If you write supporting evidence (screenshots, benchmarks), put it in this job's `${OUTPUTS_ENV}` (`{out_path}`).\n",
            id = task.id
        );
    }
    format!(
        "You are the worker for card `{id}` ({title}) in a git worktree on its own branch, which merges onto `{base}` when done.\n\
         \n## Spec\n{spec}\n{images}{answers}{news}\
         \n## How this works\n\
         - Stay inside the spec. Apply the repository's CLAUDE.md rules in full to files and behavior this card owns. \
         If you spot an unrelated bug, missing test suite, or cleanup outside this card's spec, do NOT implement it on \
         this branch — list it under `Follow-ups:` in your closing summary instead.\n\
         - The reviewer will reject any diff containing: {BAR}. Self-check your diff against that bar before finishing.\n\
         - Commit your work on this branch. Anything left uncommitted is committed for you when you end your turn.\n\
         - You may put supporting evidence (screenshots, benchmarks) in `${OUTPUTS_ENV}` (`{out_path}`) for the player to view on the board.\n\
         - Run `wc-dev lint`, `wc-dev verify --plan --changed --base {base}` (to see which suites your edits affect), and targeted tests for those suites (pass `--release --locked` on `wc-dev cargo test` to reuse warm release artifacts). \
         Do not run `wc-dev verify` itself: when you end your turn, the orchestrator merges `{base}` into the branch and runs {checks}, and any failure comes back to you in this same session.\n\
         - End your turn with a short summary: what changed, what was deleted, what you ran (and `Follow-ups:` only if you found unrelated issues outside this spec).\n",
        id = task.id,
        title = task.title,
        spec = spec.trim(),
        checks = checks_line(checks),
    )
}

/// The reviewer's prompt: full diff and spec on a fresh session, incremental follow-up on a resumed
/// session (and persisted prior `must_fix`/`backlog` context in both cases so reviewers never move
/// goalposts across rounds).
pub fn review(
    task: &Task,
    spec: &str,
    state: &TaskState,
    attachments: &[PathBuf],
    base: &str,
    resumed: bool,
) -> String {
    let answers = answers_section(state.review_answers_for(resumed));
    let images = attachments_section(attachments, resumed);
    let prior = prior_review_section(state);
    let diff_cmd = match &state.reviewed_head {
        Some(head) => format!("git diff {head}..HEAD"),
        None => format!("git diff {base}...HEAD"),
    };
    const VERDICT_REPLY: &str = "\nEnd your reply with exactly one JSON object:\n\
         {\"verdict\": \"approve\" | \"must_fix\", \"summary\": \"when approving: 1-2 sentences on what the whole card fixed or shipped end-to-end (for the landed card view, not just the last review round); when must_fix: one sentence on what blocks approval\", \"must_fix\": [\"...\"], \"backlog\": [\"...\"]}\n";
    if resumed {
        return format!(
            "You review card `{id}` ({title}) again after the worker's fixes. Its branch is checked out here and has passed its checks.\n\
             Inspect the new changes with `{diff_cmd}` (and any file you need). Do not edit anything.\n\
             {images}{answers}{prior}{VERDICT_REPLY}",
            id = task.id,
            title = task.title,
        );
    }
    format!(
        "You review card `{id}` ({title}). Its branch is checked out here and has passed its checks.\n\
         Read the change yourself with `git diff {base}...HEAD` (and any file you need). Do not edit anything.\n\
         \n## Spec\n{spec}\n{images}{answers}{prior}\
         \n## The bar\n\
         Judge the diff against the spec, the player's answers above, and the repository's CLAUDE.md rules. \
         Everything in the diff that breaks them is `must_fix`: {BAR}. \
         `backlog` is only for problems outside this diff.\n\
         {VERDICT_REPLY}",
        id = task.id,
        title = task.title,
        spec = spec.trim(),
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
pub fn verdict(text: &str, session: Option<Session>, attachments: Vec<String>) -> Outcome {
    let parsed = text
        .match_indices('{')
        .rev()
        .find_map(|(start, _)| serde_json::Deserializer::from_str(&text[start..]).into_iter::<Verdict>().next()?.ok());
    match parsed {
        Some(v) if v.verdict == "approve" => {
            Outcome::Approved { session, summary: crate::agent::clip(v.summary.trim(), 2000), backlog: v.backlog, attachments }
        }
        Some(v) if v.verdict == "must_fix" && !v.must_fix.is_empty() => {
            Outcome::MustFix { session, summary: crate::agent::clip(v.summary.trim(), 2000), items: v.must_fix, backlog: v.backlog, attachments }
        }
        _ => Outcome::NoVerdict { session, text: crate::agent::clip(text, 2000), attachments },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn task() -> Task {
        Task { id: "c1".into(), title: "Card".into(), ..Default::default() }
    }

    fn state(feedback: &[&str], answers: &[&str]) -> TaskState {
        let mut s = TaskState::new(crate::machine::Rules { tries: 1, max_batch: 1, review: false, deliver: Deliver::Base });
        s.feedback = feedback.iter().map(|f| f.to_string()).collect();
        s.answers = answers.iter().map(|a| a.to_string()).collect();
        s
    }

    #[test]
    fn a_resumed_worker_hears_only_what_changed() {
        let s = state(&["The checks failed:\nFAIL x"], &[]);
        let out = Path::new(r"S:\wc-orch\outputs\c1\j1");
        let p = work(&task(), "SPEC", &s, "main", &[vec!["wc-dev".into(), "lint".into()]], &[], out, true);
        assert!(p.contains("FAIL x") && !p.contains("SPEC") && p.contains(OUTPUTS_ENV) && p.contains(r"outputs\c1\j1"));
        let p = work(&task(), "SPEC", &s, "main", &[vec!["wc-dev".into(), "lint".into()]], &[], out, false);
        assert!(p.contains("SPEC") && p.contains("FAIL x") && p.contains("`wc-dev lint`") && p.contains("verify --plan --changed") && p.contains("Follow-ups:") && p.contains(BAR) && p.contains(OUTPUTS_ENV));
    }

    #[test]
    fn player_delivery_prompt_names_outputs_and_says_commits_do_not_land() {
        let mut t = task();
        t.deliver = Deliver::Player;
        let s = state(&[], &["Include a chart"]);
        let out1 = Path::new(r"S:\wc-orch\outputs\c1\j1");
        let fresh = work(&t, "SPEC", &s, "main", &[vec!["wc-dev".into(), "lint".into()]], &[], out1, false);
        assert!(fresh.contains(OUTPUTS_ENV) && fresh.contains(r"outputs\c1\j1"));
        assert!(fresh.contains("never checked or merged") && !fresh.contains("wc-dev lint"));
        assert!(fresh.contains("Include a chart") && fresh.contains("SPEC"));

        let out2 = Path::new(r"S:\wc-orch\outputs\c1\j2");
        let resumed = work(&t, "SPEC", &s, "main", &[], &[], out2, true);
        assert!(resumed.contains(OUTPUTS_ENV) && resumed.contains(r"outputs\c1\j2") && !resumed.contains("SPEC"));
        assert!(resumed.contains("seeded with a copy") && resumed.contains("do not land"));
    }

    #[test]
    fn answers_and_attachments_reach_both_prompts() {
        let s = state(&[], &["Keep the pack tests"]);
        let img = vec![PathBuf::from(r"S:\wc-orch\attachments\c1\01-bug-abcdef.png")];
        let out = Path::new(r"S:\wc-orch\outputs\c1\j1");
        let fresh = work(&task(), "", &s, "main", &[], &img, out, false);
        let resumed = work(&task(), "", &s, "main", &[], &img, out, true);
        let rev = review(&task(), "", &s, &img, "main", false);
        for p in [&fresh, &resumed, &rev] {
            assert!(p.contains("Keep the pack tests"), "{p}");
            assert!(p.contains("01-bug-abcdef.png"), "{p}");
        }
        assert!(fresh.contains("## Attached images"));
        assert!(resumed.contains("## New attached images"));
        assert!(rev.contains("## Attached images"));
    }

    #[test]
    fn follow_up_review_carries_prior_verdict_and_incremental_diff() {
        let mut s = state(&[], &["Only touch Path.lua"]);
        s.reviewed_head = Some("abc1234".into());
        s.last_must_fix = vec!["Hold one record instead of writing twice".into()];
        s.backlog = vec!["Pre-existing Journal seam".into()];
        s.review_session.told = 1;

        let resumed = review(&task(), "SPEC", &s, &[], "main", true);
        assert!(resumed.starts_with("You review"));
        assert!(resumed.contains("git diff abc1234..HEAD"), "{resumed}");
        assert!(resumed.contains("Hold one record instead of writing twice"));
        assert!(resumed.contains("Pre-existing Journal seam"));
        assert!(!resumed.contains("SPEC"), "resumed review does not repeat full spec");
        assert!(!resumed.contains("Only touch Path.lua"), "resumed review does not repeat heard answers");

        let fresh = review(&task(), "SPEC", &s, &[], "main", false);
        assert!(fresh.contains("SPEC") && fresh.contains("Only touch Path.lua"));
        assert!(fresh.contains("abc1234") && fresh.contains("Hold one record") && fresh.contains("Pre-existing Journal seam"));
    }

    #[test]
    fn verdicts_parse_strictly() {
        assert_eq!(
            verdict("ok\n```json\n{\"verdict\":\"approve\",\"summary\":\"Clean port.\",\"backlog\":[\"later\"]}\n```", None, vec![]),
            Outcome::Approved { session: None, summary: "Clean port.".into(), backlog: vec!["later".into()], attachments: vec![] }
        );
        assert_eq!(
            verdict("{\"verdict\":\"must_fix\",\"must_fix\":[\"a {b}\"]}", None, vec![]),
            Outcome::MustFix { session: None, summary: String::new(), items: vec!["a {b}".into()], backlog: vec![], attachments: vec![] }
        );
        assert_eq!(
            verdict("```json\n{\"verdict\":\"approve\"}\n```\n(Checked `fn helper() {}` too.)", None, vec![]),
            Outcome::Approved { session: None, summary: String::new(), backlog: vec![], attachments: vec![] },
            "braces after the verdict"
        );
        assert!(matches!(verdict("{\"verdict\":\"must_fix\",\"must_fix\":[]}", None, vec![]), Outcome::NoVerdict { .. }));
        assert!(matches!(verdict("looks fine to me", None, vec![]), Outcome::NoVerdict { .. }));
    }
}
