//! What the agents are told. Pure, so every prompt is testable text.
use crate::{
    machine::{APPLY_SCRIPT, Judged, Outcome, Session, TaskState, Verdict},
    model::{Gate, Task},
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

/// The worker's prompt: explains what each kind of produced output does so the worker decides
/// directly from the card's text without asking the player. A fresh session gets the full spec;
/// a resumed one gets only what changed.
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
    spec_changed: bool,
) -> String {
    let news = if state.feedback.is_empty() {
        String::new()
    } else {
        format!("\n## Since your last run\n{}\n", state.feedback.join("\n\n"))
    };
    let answers = answers_section(state.answers_for(resumed));
    let images = attachments_section(attachments, resumed);
    let out_path = outputs_dir.display();

    if resumed {
        let updated_spec = if spec_changed {
            format!("\n## Updated spec\n{}\n", spec.trim())
        } else {
            String::new()
        };
        return format!(
            "{updated_spec}{images}{answers}{news}\nContinue card `{id}` ({title}): act on what is above (commit code changes on this branch; \
             put files for the player in this job's `${OUTPUTS_ENV}` (`{out_path}`, seeded with a copy of your previous outputs — \
             write only here, not to earlier job directories); for an action, update `${OUTPUTS_ENV}\\{APPLY_SCRIPT}` and describe \
             what it will do in your closing message without running it yourself). End your turn with a short summary of what changed.\n",
            id = task.id,
            title = task.title,
        );
    }

    let mut how = String::new();
    how.push_str(
        "- Stay inside the spec. Apply the repository's CLAUDE.md rules in full to files and behavior this card owns. \
         If you spot an unrelated bug, missing test suite, or cleanup outside this card's spec, do NOT implement it on \
         this branch — list it under `Follow-ups:` in your closing summary instead.\n",
    );
    how.push_str(&format!(
        "- Decide what to produce from the card's text — never ask the player which kind of delivery they want. \
         What this card delivers is derived directly from what your run produces (a run may produce more than one when the spec asks for it):\n\
         \x20 - **Code change** (commits on this branch): checked, reviewed, and merged onto `{base}` (anything left uncommitted is committed for you when you end your turn). \
         Do NOT edit or commit repository files unless the card asks for a code change. \
         The reviewer will reject any diff containing: {BAR}. Self-check your diff against that bar before finishing. \
         While iterating, run only the tests you wrote or changed, by name (`wc-dev verify --suite <name> -- <test filter>`). `wc-dev verify --help` lists suites. Filtered runs are uncached. \
         Before ending a code-change turn, run `wc-dev lint` and `wc-dev verify --changed --base {base}`. After merging `{base}`, the orchestrator runs {checks} and reuses recorded passes whose inputs are unchanged. Any failure comes back to you in this same session.\n\
         \x20 - **Files for the player to view** (reports, designs, research, screenshots, benchmarks, interactive HTML): write them into `${OUTPUTS_ENV}` (`{out_path}`). \
         They are shown on the board; if you make no commits on the branch, nothing is checked or merged.\n\
         \x20 - **Action to run for the player** (migrations, installs, cleanup, machine or repo side effects): write an executable PowerShell script `${OUTPUTS_ENV}\\{APPLY_SCRIPT}` (`{out_path}\\{APPLY_SCRIPT}`) and describe in plain language what it will do in your closing message. Reference companion files in this output directory via `$PSScriptRoot`. \
         **Do NOT perform the action yourself** — the card waits for the player's OK, then the engine runs `{APPLY_SCRIPT}` from the main checkout.\n",
        checks = checks_line(checks),
    ));
    if task.player {
        how.push_str("- The player asked to review and OK your revision before this card finishes.\n");
    }
    how.push_str(
        "- End your turn with a short summary: what changed or was produced, what was deleted, what you ran (and `Follow-ups:` only if you found unrelated issues outside this spec).\n",
    );

    let intro = format!(
        "You are the worker for card `{id}` ({title}) in a git worktree on its own branch (based on `{base}`).",
        id = task.id,
        title = task.title,
    );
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
    spec_changed: bool,
) -> String {
    let answers = answers_section(state.review_answers_for(resumed));
    let images = attachments_section(attachments, resumed);
    let prior = prior_review_section(state);
    let diff_cmd = match state.last_review_vote().and_then(|v| v.judged()) {
        Some(j) => format!("git diff {}..HEAD", j.head),
        None => format!("git diff {base}...HEAD"),
    };
    let reply = ReviewDecision::instructions();
    if resumed {
        let updated_spec = if spec_changed {
            format!("\n## Updated spec\n{}\n", spec.trim())
        } else {
            String::new()
        };
        return format!(
            "You review card `{id}` ({title}) again after the worker's fixes. The checked commit is here at detached HEAD.\n\
             Inspect the new changes with `{diff_cmd}` (and any file you need). Do not edit anything.\n\
             {updated_spec}{images}{answers}{prior}{reply}",
            id = task.id,
            title = task.title,
        );
    }
    format!(
        "You review card `{id}` ({title}). The checked commit is here at detached HEAD.\n\
         Read the change yourself with `git diff {base}...HEAD` (and any file you need). Do not edit anything.\n\
         \n## Spec\n{spec}\n{images}{answers}{prior}\
         \n## The bar\n\
         Judge the diff against the spec, the player's answers above, and the repository's CLAUDE.md rules. \
         Everything in the diff that breaks them is `must_fix`: {BAR}. \
         `backlog` is only for problems outside this diff.\n\
         {reply}",
        id = task.id,
        title = task.title,
        spec = spec.trim(),
    )
}

#[derive(serde::Serialize, serde::Deserialize)]
#[serde(tag = "verdict", rename_all = "snake_case", deny_unknown_fields)]
enum ReviewDecision {
    Approve {
        #[serde(default)]
        summary: String,
        #[serde(default)]
        must_fix: [String; 0],
        #[serde(default)]
        backlog: Vec<String>,
    },
    MustFix {
        #[serde(default)]
        summary: String,
        must_fix: Vec<String>,
        #[serde(default)]
        backlog: Vec<String>,
    },
}

impl ReviewDecision {
    fn instructions() -> String {
        let approve = Self::Approve {
            summary: "What the whole card fixed or shipped in 1-2 sentences".into(),
            must_fix: [],
            backlog: vec![],
        };
        let reject = Self::MustFix {
            summary: "What blocks approval in one sentence".into(),
            must_fix: vec!["Describe each required fix".into()],
            backlog: vec!["Describe any unrelated problem".into()],
        };
        format!(
            "\nYour entire final reply must be one JSON object. No prose, fences or extra fields.\n{}\n{}\n\
             Include a summary when possible. Empty lists may be omitted. Approval allows no blockers. \
             A must_fix verdict requires at least one fix and every fix must be nonblank.\n",
            serde_json::json!(approve), serde_json::json!(reject),
        )
    }
}

pub fn verdict(
    text: &str,
    revision: &str,
    judged: Judged,
    session: Option<Session>,
    attachments: Vec<String>,
    spec_hash: Option<String>,
) -> Outcome {
    let verdict = match serde_json::from_str(text) {
        Ok(ReviewDecision::Approve { summary, backlog, .. }) => Verdict::Pass {
            judged,
            summary: crate::agent::clip(summary.trim(), 2000),
            backlog,
        },
        Ok(ReviewDecision::MustFix { summary, must_fix, backlog })
            if !must_fix.is_empty() && must_fix.iter().all(|s| !s.trim().is_empty()) => Verdict::Fail {
                judged: Some(judged),
                summary: crate::agent::clip(summary.trim(), 2000),
                items: must_fix,
                report: String::new(),
                log: String::new(),
                backlog,
            },
        _ => return Outcome::NoVerdict { session, text: crate::agent::clip(text, 2000), attachments, spec_hash },
    };
    Outcome::Vote { gate: Gate::Review, revision: revision.into(), verdict, session, attachments, spec_hash }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::machine::{GateVote, Revision, RevisionState};

    fn task(player: bool) -> Task {
        Task { player, ..Task::new("c1".parse().unwrap(), "Card") }
    }

    fn state(feedback: &[&str], answers: &[&str]) -> TaskState {
        let mut s = TaskState::granted(1);
        s.feedback = feedback.iter().map(|f| f.to_string()).collect();
        s.answers = answers.iter().map(|a| a.to_string()).collect();
        s
    }

    #[test]
    fn a_resumed_worker_hears_only_what_changed() {
        let s = state(&["The checks failed:\nFAIL x"], &[]);
        let out = Path::new(r"S:\wc-orch\outputs\c1\j1");
        let t = task(false);
        let p = work(&t, "SPEC", &s, "main", &[vec!["wc-dev".into(), "lint".into()]], &[], out, true, false);
        assert!(p.contains("FAIL x") && !p.contains("SPEC") && p.contains(OUTPUTS_ENV) && p.contains(r"outputs\c1\j1") && p.contains(APPLY_SCRIPT));
        let p_changed = work(&t, "UPDATED SPEC", &s, "main", &[], &[], out, true, true);
        assert!(p_changed.contains("## Updated spec\nUPDATED SPEC") && p_changed.contains("FAIL x"));
        let p = work(&t, "SPEC", &s, "main", &[vec!["wc-dev".into(), "lint".into()]], &[], out, false, false);
        assert!(
            p.contains("SPEC")
                && p.contains("FAIL x")
                && p.contains("`wc-dev lint`")
                && p.contains("wc-dev verify --suite <name> -- <test filter>")
                && p.contains("wc-dev verify --changed --base main")
                && p.contains("Follow-ups:")
                && p.contains(BAR)
                && p.contains(OUTPUTS_ENV)
                && p.contains(APPLY_SCRIPT)
                && p.contains("Do NOT perform the action yourself")
                && p.contains("never ask the player")
        );
    }

    #[test]
    fn player_flag_adds_ok_note_only_when_set() {
        let s = state(&[], &[]);
        let out = Path::new(r"S:\wc-orch\outputs\c1\j1");
        let without = work(&task(false), "SPEC", &s, "main", &[], &[], out, false, false);
        let with = work(&task(true), "SPEC", &s, "main", &[], &[], out, false, false);
        assert!(!without.contains("asked to review and OK"));
        assert!(with.contains("asked to review and OK"));
    }

    #[test]
    fn answers_and_attachments_reach_both_prompts() {
        let s = state(&[], &["Keep the pack tests"]);
        let img = vec![PathBuf::from(r"S:\wc-orch\attachments\c1\01-bug-abcdef.png")];
        let out = Path::new(r"S:\wc-orch\outputs\c1\j1");
        let t = task(false);
        let fresh = work(&t, "", &s, "main", &[], &img, out, false, false);
        let resumed = work(&t, "", &s, "main", &[], &img, out, true, false);
        let rev = review(&t, "", &s, &img, "main", false, false);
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
        let mut r1 = RevisionState::new("rev1".into(), Revision {
            branch: "orch/c1".into(), base: "b0".into(), spec_hash: None, requirements: Default::default(),
            session: None,
            head: "abc1234".into(),
            ahead: 1,
            diff: Default::default(),
            summary: String::new(),
            attachments: vec![],
            outputs: Default::default(),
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

        let t = task(false);
        let resumed = review(&t, "SPEC", &s, &[], "main", true, false);
        assert!(resumed.starts_with("You review"));
        assert!(resumed.contains("git diff abc1234..HEAD"), "{resumed}");
        assert!(resumed.contains("Hold one record instead of writing twice"));
        assert!(resumed.contains("Pre-existing Journal seam"));
        assert!(!resumed.contains("SPEC"));
        assert!(!resumed.contains("Only touch Path.lua"));

        let resumed_changed = review(&t, "UPDATED SPEC", &s, &[], "main", true, true);
        assert!(resumed_changed.contains("## Updated spec\nUPDATED SPEC"));

        let fresh = review(&t, "SPEC", &s, &[], "main", false, false);
        assert!(fresh.contains("SPEC") && fresh.contains("Only touch Path.lua"));
        assert!(fresh.contains("abc1234") && fresh.contains("Hold one record") && fresh.contains("Pre-existing Journal seam"));
    }

    #[test]
    fn review_prompts_show_both_valid_decisions() {
        for resumed in [false, true] {
            let prompt = review(&task(false), "", &state(&[], &[]), &[], "main", resumed, false);
            let decisions: Vec<_> = prompt.lines().filter(|line| line.starts_with('{')).map(|line| {
                let judged = Judged { base: "b".into(), head: "h".into() };
                let Outcome::Vote { verdict, .. } = verdict(line, "rev", judged, None, vec![], None) else {
                    panic!("invalid prompt example: {line}");
                };
                verdict.is_pass()
            }).collect();
            assert_eq!(decisions, [true, false]);
        }
    }

    #[test]
    fn verdicts_parse_strictly() {
        let j = || Judged { base: "b0".into(), head: "h1".into() };
        assert_eq!(
            verdict(r#"{"verdict":"approve","summary":"Clean port.","backlog":["later"]}"#, "rev1", j(), None, vec![], None),
            Outcome::Vote {
                gate: Gate::Review,
                revision: "rev1".into(),
                verdict: Verdict::Pass { judged: j(), summary: "Clean port.".into(), backlog: vec!["later".into()] },
                session: None,
                attachments: vec![],
                spec_hash: None,
            }
        );
        assert_eq!(
            verdict("{\"verdict\":\"must_fix\",\"must_fix\":[\"a {b}\"]}", "rev1", j(), None, vec![], None),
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
                spec_hash: None,
            }
        );
        for reply in [
            "looks fine to me",
            "ok\n```json\n{\"verdict\":\"approve\"}\n```",
            r#"Example: {"verdict":"approve"} Final: {"verdict":"must_fix","must_fix":["broken"]"#,
            r#"{"verdict":"approve"} {"verdict":"must_fix","must_fix":["broken"]}"#,
            r#"{"verdict":"approve","must_fix":["broken"]}"#,
            r#"{"verdict":"approve","verdict":"must_fix"}"#,
            r#"{"verdict":"approve","blockers":["broken"]}"#,
            r#"{"verdict":"must_fix","must_fix":[]}"#,
            r#"{"verdict":"must_fix","must_fix":[" "]}"#,
            r#"["approve",{}]"#,
        ] {
            assert!(matches!(verdict(reply, "rev1", j(), None, vec![], None), Outcome::NoVerdict { .. }), "{reply}");
        }
    }
}
