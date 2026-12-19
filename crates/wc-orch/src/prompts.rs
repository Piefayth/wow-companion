//! What the agents are told. Pure, so every prompt is testable text.
use crate::{
    machine::{APPLY_SCRIPT, Judged, Outcome, Session, TaskState, Verdict},
    model::{Deliverable, Gate, Task},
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
    let prev = state.last_review_vote();
    let prev_head = prev.and_then(|v| v.judged()).map(|j| j.head.as_str());
    let prev_must_fix = prev.map_or(&[][..], |v| v.fail_items());
    if prev_head.is_none() && prev_must_fix.is_empty() && state.backlog.is_empty() {
        return String::new();
    }
    let mut s = String::from("\n## Previous review\n");
    if let Some(head) = prev_head {
        s.push_str(&format!("Last reviewed commit: `{head}`.\n"));
    }
    if !prev_must_fix.is_empty() {
        s.push_str("Prior `must_fix` items to verify:\n");
        for item in prev_must_fix {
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

/// The worker's prompt: one clause per deliverable (composed, never hand-written per combination).
/// A fresh session gets the full spec and clauses; a resumed one gets only what changed plus the
/// deliverables reminder.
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
    let d = &task.deliverables;
    let has_change = d.has(Deliverable::Change);
    let has_outputs = d.has(Deliverable::Outputs);
    let has_action = d.has(Deliverable::Action);
    let news = if state.feedback.is_empty() {
        String::new()
    } else {
        format!("\n## Since your last run\n{}\n", state.feedback.join("\n\n"))
    };
    let answers = answers_section(state.answers_for(resumed));
    let images = attachments_section(attachments, resumed);
    let out_path = outputs_dir.display();

    if resumed {
        let mut clauses: Vec<String> = Vec::new();
        if has_change {
            clauses.push("commit your updated change on this branch".into());
        } else {
            clauses.push(format!("commits on this branch never land on `{base}`"));
        }
        if has_outputs {
            clauses.push(format!(
                "update what the player should see in this job's `${OUTPUTS_ENV}` (`{out_path}`, seeded with a copy of your previous outputs — write only here, not to earlier job directories)"
            ));
        }
        if has_action {
            clauses.push(format!(
                "update `${OUTPUTS_ENV}\\{APPLY_SCRIPT}` (`{out_path}\\{APPLY_SCRIPT}`) plus a plain-language description of what it will do (in `plan.md` or your closing message); do NOT perform the action yourself"
            ));
        }
        if !has_outputs && !has_action {
            clauses.push(format!(
                "if you write supporting evidence (screenshots, benchmarks), put it in this job's `${OUTPUTS_ENV}` (`{out_path}`)"
            ));
        }
        return format!(
            "{images}{answers}{news}\nContinue card `{id}`: act on what is above ({}). End your turn with a short summary of what changed.\n",
            clauses.join("; "),
            id = task.id,
        );
    }

    let mut how = String::new();
    how.push_str(
        "- Stay inside the spec. Apply the repository's CLAUDE.md rules in full to files and behavior this card owns. \
         If you spot an unrelated bug, missing test suite, or cleanup outside this card's spec, do NOT implement it on \
         this branch — list it under `Follow-ups:` in your closing summary instead.\n",
    );
    if has_change {
        how.push_str(&format!(
            "- **Code change:** commit your work on this branch (anything left uncommitted is committed for you when you end your turn). \
             The reviewer will reject any diff containing: {BAR}. Self-check your diff against that bar before finishing.\n\
             - Run `wc-dev lint`, `wc-dev verify --plan --changed --base {base}` (to see which suites your edits affect), and targeted tests for those suites (pass `--release --locked` on `wc-dev cargo test` to reuse warm release artifacts). \
             Do not run `wc-dev verify` itself: when you end your turn, the orchestrator merges `{base}` into the branch and runs {checks}, and any failure comes back to you in this same session.\n",
            checks = checks_line(checks),
        ));
    } else {
        how.push_str(&format!(
            "- Commits on this branch never land on `{base}` and are never checked or merged.\n"
        ));
    }
    if has_outputs {
        how.push_str(&format!(
            "- **Player delivery:** put what the player should see (Markdown reports, images, interactive HTML, etc.) into `${OUTPUTS_ENV}` (`{out_path}`). \
             The player reads those files on the board; ending your turn with no output files rejects the turn.\n"
        ));
    }
    if has_action {
        how.push_str(&format!(
            "- **Action plan:** write an executable PowerShell script `${OUTPUTS_ENV}\\{APPLY_SCRIPT}` (`{out_path}\\{APPLY_SCRIPT}`) plus a plain-language description of what it will do (in `${OUTPUTS_ENV}\\plan.md` or your closing message). \
             **You must NOT perform the action yourself** — the engine runs `{APPLY_SCRIPT}` from the main checkout after the player reviews your description and OKs it.\n"
        ));
    }
    if !has_outputs {
        how.push_str(&format!(
            "- You may put supporting evidence (screenshots, benchmarks) in `${OUTPUTS_ENV}` (`{out_path}`) for the player to view on the board.\n"
        ));
    }
    if d.player() && !has_action {
        how.push_str("- The player will review and OK your revision before this card finishes.\n");
    }
    how.push_str(
        "- End your turn with a short summary: what changed, what was deleted, what you ran (and `Follow-ups:` only if you found unrelated issues outside this spec).\n",
    );

    let intro = if has_change {
        format!(
            "You are the worker for card `{id}` ({title}) in a git worktree on its own branch, which merges onto `{base}` when done.",
            id = task.id,
            title = task.title,
        )
    } else {
        format!(
            "You are the worker for card `{id}` ({title}) in a git worktree on its own branch (based on `{base}`).",
            id = task.id,
            title = task.title,
        )
    };
    format!("{intro}\n\n## Spec\n{}\n{images}{answers}{news}\n## How this works\n{how}", spec.trim())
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
    let diff_cmd = match state.last_review_vote().and_then(|v| v.judged()) {
        Some(j) => format!("git diff {}..HEAD", j.head),
        None => format!("git diff {base}...HEAD"),
    };
    const VERDICT_REPLY: &str = "\nEnd your reply with exactly one JSON object:\n\
         {\"verdict\": \"approve\" | \"must_fix\", \"summary\": \"when approving: 1-2 sentences on what the whole card fixed or shipped end-to-end (for the done card view, not just the last review round); when must_fix: one sentence on what blocks approval\", \"must_fix\": [\"...\"], \"backlog\": [\"...\"]}\n";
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
struct RawVerdict {
    verdict: String,
    #[serde(default)]
    summary: String,
    #[serde(default)]
    must_fix: Vec<String>,
    #[serde(default)]
    backlog: Vec<String>,
}

/// The reviewer's verdict: the last JSON object in its reply that parses as one, whatever follows it.
pub fn verdict(
    text: &str,
    revision: &str,
    judged: Judged,
    session: Option<Session>,
    attachments: Vec<String>,
) -> Outcome {
    let parsed = text
        .match_indices('{')
        .rev()
        .find_map(|(start, _)| serde_json::Deserializer::from_str(&text[start..]).into_iter::<RawVerdict>().next()?.ok());
    match parsed {
        Some(v) if v.verdict == "approve" => Outcome::Vote {
            gate: Gate::Review,
            revision: revision.to_string(),
            verdict: Verdict::Pass {
                judged,
                summary: crate::agent::clip(v.summary.trim(), 2000),
                backlog: v.backlog,
            },
            session,
            attachments,
        },
        Some(v) if v.verdict == "must_fix" && !v.must_fix.is_empty() => Outcome::Vote {
            gate: Gate::Review,
            revision: revision.to_string(),
            verdict: Verdict::Fail {
                judged: Some(judged),
                summary: crate::agent::clip(v.summary.trim(), 2000),
                items: v.must_fix,
                report: String::new(),
                log: String::new(),
                backlog: v.backlog,
            },
            session,
            attachments,
        },
        _ => Outcome::NoVerdict { session, text: crate::agent::clip(text, 2000), attachments },
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        machine::{GateVote, Revision, RevisionState, Rules},
        model::{Deliverables, Policy},
    };

    fn task_with(items: &[Deliverable], player: bool) -> Task {
        Task {
            id: "c1".into(),
            title: "Card".into(),
            deliverables: Deliverables::new(items.iter().copied(), player).unwrap(),
            ..Default::default()
        }
    }

    fn state(feedback: &[&str], answers: &[&str]) -> TaskState {
        let d = Deliverables::default();
        let r = Rules { tries: 1, max_batch: 1, gates: Policy::default().gates_for(&d, false), deliverables: d };
        let mut s = TaskState::new(&r);
        s.feedback = feedback.iter().map(|f| f.to_string()).collect();
        s.answers = answers.iter().map(|a| a.to_string()).collect();
        s
    }

    #[test]
    fn a_resumed_worker_hears_only_what_changed() {
        let s = state(&["The checks failed:\nFAIL x"], &[]);
        let out = Path::new(r"S:\wc-orch\outputs\c1\j1");
        let t = task_with(&[Deliverable::Change], false);
        let p = work(&t, "SPEC", &s, "main", &[vec!["wc-dev".into(), "lint".into()]], &[], out, true);
        assert!(p.contains("FAIL x") && !p.contains("SPEC") && p.contains(OUTPUTS_ENV) && p.contains(r"outputs\c1\j1"));
        let p = work(&t, "SPEC", &s, "main", &[vec!["wc-dev".into(), "lint".into()]], &[], out, false);
        assert!(
            p.contains("SPEC")
                && p.contains("FAIL x")
                && p.contains("`wc-dev lint`")
                && p.contains("verify --plan --changed")
                && p.contains("Follow-ups:")
                && p.contains(BAR)
                && p.contains(OUTPUTS_ENV)
        );
    }

    #[test]
    fn prompts_compose_one_clause_per_deliverable() {
        let s = state(&[], &["Include a chart"]);
        let out = Path::new(r"S:\wc-orch\outputs\c1\j1");

        // outputs only: commits never land, put what player should see into outputs
        let t_out = task_with(&[Deliverable::Outputs], false);
        let p = work(&t_out, "SPEC", &s, "main", &[vec!["wc-dev".into(), "lint".into()]], &[], out, false);
        assert!(p.contains("never land") && p.contains(OUTPUTS_ENV) && !p.contains("wc-dev lint") && !p.contains(APPLY_SCRIPT));

        // action only: commits never land, write apply.ps1 and do NOT perform it yourself
        let t_act = task_with(&[Deliverable::Action], true);
        let p = work(&t_act, "SPEC", &s, "main", &[], &[], out, false);
        assert!(p.contains("never land") && p.contains(APPLY_SCRIPT) && p.contains("NOT perform the action yourself"));

        // change + outputs + action: has all three clauses and does NOT say commits never land
        let t_all = task_with(&[Deliverable::Change, Deliverable::Outputs, Deliverable::Action], true);
        let p = work(&t_all, "SPEC", &s, "main", &[vec!["wc-dev".into(), "lint".into()]], &[], out, false);
        assert!(p.contains("`wc-dev lint`") && p.contains("Player delivery") && p.contains(APPLY_SCRIPT) && !p.contains("never land"));
    }

    #[test]
    fn answers_and_attachments_reach_both_prompts() {
        let s = state(&[], &["Keep the pack tests"]);
        let img = vec![PathBuf::from(r"S:\wc-orch\attachments\c1\01-bug-abcdef.png")];
        let out = Path::new(r"S:\wc-orch\outputs\c1\j1");
        let t = task_with(&[Deliverable::Change], false);
        let fresh = work(&t, "", &s, "main", &[], &img, out, false);
        let resumed = work(&t, "", &s, "main", &[], &img, out, true);
        let rev = review(&t, "", &s, &img, "main", false);
        for p in [&fresh, &resumed, &rev] {
            assert!(p.contains("Keep the pack tests"), "{p}");
            assert!(p.contains("01-bug-abcdef.png"), "{p}");
        }
        assert!(fresh.contains("## Attached images"));
        assert!(resumed.contains("## New attached images"));
        assert!(rev.contains("## Attached images"));
    }

    #[test]
    fn follow_up_review_derives_incremental_diff_from_prior_vote() {
        let mut s = state(&[], &["Only touch Path.lua"]);
        let mut r1 = RevisionState::new(Revision {
            id: "rev1".into(),
            session: None,
            head: "abc1234".into(),
            ahead: 1,
            summary: String::new(),
            attachments: vec![],
            outputs: vec![],
            plan: None,
        });
        r1.votes.insert(
            Gate::Review,
            GateVote::Machine(Verdict::Fail {
                judged: Some(Judged { base: "b0".into(), head: "abc1234".into() }),
                summary: "needs fix".into(),
                items: vec!["Hold one record instead of writing twice".into()],
                report: String::new(),
                log: String::new(),
                backlog: vec![],
            }),
        );
        s.revisions.push(r1);
        s.backlog = vec!["Pre-existing Journal seam".into()];
        s.review_session.told = 1;

        let t = task_with(&[Deliverable::Change], false);
        let resumed = review(&t, "SPEC", &s, &[], "main", true);
        assert!(resumed.starts_with("You review"));
        assert!(resumed.contains("git diff abc1234..HEAD"), "{resumed}");
        assert!(resumed.contains("Hold one record instead of writing twice"));
        assert!(resumed.contains("Pre-existing Journal seam"));
        assert!(!resumed.contains("SPEC"));
        assert!(!resumed.contains("Only touch Path.lua"));

        let fresh = review(&t, "SPEC", &s, &[], "main", false);
        assert!(fresh.contains("SPEC") && fresh.contains("Only touch Path.lua"));
        assert!(fresh.contains("abc1234") && fresh.contains("Hold one record") && fresh.contains("Pre-existing Journal seam"));
    }

    #[test]
    fn verdicts_parse_strictly() {
        let j = || Judged { base: "b0".into(), head: "h1".into() };
        assert_eq!(
            verdict("ok\n```json\n{\"verdict\":\"approve\",\"summary\":\"Clean port.\",\"backlog\":[\"later\"]}\n```", "rev1", j(), None, vec![]),
            Outcome::Vote {
                gate: Gate::Review,
                revision: "rev1".into(),
                verdict: Verdict::Pass { judged: j(), summary: "Clean port.".into(), backlog: vec!["later".into()] },
                session: None,
                attachments: vec![],
            }
        );
        assert_eq!(
            verdict("{\"verdict\":\"must_fix\",\"must_fix\":[\"a {b}\"]}", "rev1", j(), None, vec![]),
            Outcome::Vote {
                gate: Gate::Review,
                revision: "rev1".into(),
                verdict: Verdict::Fail {
                    judged: Some(j()),
                    summary: String::new(),
                    items: vec!["a {b}".into()],
                    report: String::new(),
                    log: String::new(),
                    backlog: vec![],
                },
                session: None,
                attachments: vec![],
            }
        );
        assert!(matches!(verdict("{\"verdict\":\"must_fix\",\"must_fix\":[]}", "rev1", j(), None, vec![]), Outcome::NoVerdict { .. }));
        assert!(matches!(verdict("looks fine to me", "rev1", j(), None, vec![]), Outcome::NoVerdict { .. }));
    }
}
