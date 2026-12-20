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

/// The worker's prompt: explains what each kind of produced output does so the worker decides
/// directly from the card's text without asking the player. A fresh session gets the full spec;
/// a resumed one gets only what changed.
#[allow(clippy::too_many_arguments)]
pub fn work(
    task: &Task,
    spec: &str,
    state: &TaskState,
    base: &str,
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
             what it will do in your closing message without running it yourself). Run lint and only your changed tests by name. Leave full verification and base comparisons to Checks. End your turn with a short summary of what changed.\n",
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
         Run `wc-dev lint` and only the tests you wrote or changed, by name (`wc-dev verify --suite <name> -- <test filter> --exact`). `wc-dev verify --help` lists suites. \
         The orchestrator runs full verification in Checks and reports each failing test against base. Do not rerun verification or test base.\n\
         \x20 - **Files for the player to view** (reports, designs, research, screenshots, benchmarks, interactive HTML): write them into `${OUTPUTS_ENV}` (`{out_path}`). \
         They are shown on the board; if you make no commits on the branch, nothing is checked or merged.\n\
         \x20 - **Action to run for the player** (migrations, installs, cleanup, machine or repo side effects): write an executable PowerShell script `${OUTPUTS_ENV}\\{APPLY_SCRIPT}` (`{out_path}\\{APPLY_SCRIPT}`) and describe in plain language what it will do in your closing message. Reference companion files in this output directory via `$PSScriptRoot`. \
         **Do NOT perform the action yourself** — the card waits for the player's OK, then the engine runs `{APPLY_SCRIPT}` from the main checkout.\n",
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

/// Session continuity controls what context to send. Only a vote establishes a diff baseline.
pub fn review(
    task: &Task,
    spec: &str,
    state: &TaskState,
    attachments: &[PathBuf],
    base: &str,
    resumed: bool,
    spec_hash: &str,
) -> String {
    let answers = answers_section(state.review_answers_for(resumed));
    let images = attachments_section(attachments, resumed);
    let intro = format!("You review card `{}` ({}). The checked commit is at detached HEAD. Do not edit anything.", task.id, task.title);
    let brief = if !resumed {
        format!("\n## Spec\n{}\n", spec.trim())
    } else if state.review_spec_changed(spec_hash, resumed) {
        format!("\n## Updated spec\n{}\n", spec.trim())
    } else {
        String::new()
    };
    let reply = ReviewDecision::instructions();
    if resumed && let Some(reason) = state.review_rejection() {
        return format!(
            "{intro}\nYour previous reply was rejected. The reported error was `{reason}`.\n\
             No worker ran and HEAD has not changed. Return only a valid verdict for this revision.\n\
             {brief}{images}{answers}{reply}"
        );
    }
    let instruction = if resumed && let Some(j) = state.last_review_vote().and_then(|v| v.judged()) {
        format!("Inspect the new changes with `git diff {}..HEAD` (and any file you need).", j.head)
    } else {
        format!("Read the change yourself with `git diff {base}...HEAD` (and any file you need).")
    };
    let prior = prior_review_section(state);
    let bar = if resumed { String::new() } else {
        format!("\n## The bar\n\
                 Judge the diff against the spec, the player's answers above, and the repository's CLAUDE.md rules. \
                 Everything in the diff that breaks them is `must_fix`: {BAR}. \
                 `backlog` is only for problems outside this diff.\n")
    };
    format!("{intro}\n{instruction}\n{brief}{images}{answers}{prior}{bar}{reply}")
}

pub const REVIEW_SCHEMA: &str = r#"{
    "type":"object",
    "properties":{
        "verdict":{"type":"string","enum":["approve","must_fix"]},
        "summary":{"type":"string"},
        "must_fix":{"type":"array","items":{"type":"string"}},
        "backlog":{"type":"array","items":{"type":"string"}}
    },
    "required":["verdict","summary","must_fix","backlog"],
    "additionalProperties":false
}"#;

#[derive(serde::Serialize, serde::Deserialize)]
#[serde(tag = "verdict", rename_all = "snake_case", deny_unknown_fields)]
enum ReviewDecision {
    Approve { summary: String, must_fix: [String; 0], backlog: Vec<String> },
    MustFix { summary: String, must_fix: Vec<String>, backlog: Vec<String> },
}

impl ReviewDecision {
    fn parse(text: &str) -> Result<Self, String> {
        let decision = serde_json::from_str(text).map_err(|e| e.to_string())?;
        if let Self::MustFix { must_fix, .. } = &decision {
            if must_fix.is_empty() {
                return Err("must_fix requires at least one fix".into());
            }
            if must_fix.iter().any(|item| item.trim().is_empty()) {
                return Err("must_fix entries must be nonblank".into());
            }
        }
        Ok(decision)
    }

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
            "\nUse `approve` with an empty `must_fix` list or `must_fix` with at least one nonblank fix and no blank entries. \
             Reserve `backlog` for unrelated issues.\n{}\n{}\n",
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
    let verdict = match ReviewDecision::parse(text) {
        Ok(ReviewDecision::Approve { summary, backlog, .. }) => Verdict::Pass {
            judged,
            summary: crate::agent::clip(summary.trim(), 2000),
            backlog,
        },
        Ok(ReviewDecision::MustFix { summary, must_fix, backlog }) => Verdict::Fail {
            judged: Some(judged),
            summary: crate::agent::clip(summary.trim(), 2000),
            items: must_fix,
            report: String::new(),
            log: String::new(),
            backlog,
        },
        Err(reason) => return Outcome::NoVerdict {
            session, text: crate::agent::clip(text, 2000), reason, attachments, spec_hash,
        },
    };
    Outcome::Vote { gate: Gate::Review, revision: revision.into(), verdict, session, attachments, spec_hash }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::machine::{Event, JobKind, Revision};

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
        let p = work(&t, "SPEC", &s, "main", &[], out, true, false);
        assert!(p.contains("FAIL x") && !p.contains("SPEC") && p.contains(OUTPUTS_ENV) && p.contains(r"outputs\c1\j1") && p.contains(APPLY_SCRIPT));
        let p_changed = work(&t, "UPDATED SPEC", &s, "main", &[], out, true, true);
        assert!(p_changed.contains("## Updated spec\nUPDATED SPEC") && p_changed.contains("FAIL x"));
        let p = work(&t, "SPEC", &s, "main", &[], out, false, false);
        assert!(
            p.contains("SPEC")
                && p.contains("FAIL x")
                && p.contains("`wc-dev lint`")
                && p.contains("wc-dev verify --suite <name> -- <test filter>")
                && !p.contains("verify --changed") && p.contains("Do not rerun")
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
        let without = work(&task(false), "SPEC", &s, "main", &[], out, false, false);
        let with = work(&task(true), "SPEC", &s, "main", &[], out, false, false);
        assert!(!without.contains("asked to review and OK"));
        assert!(with.contains("asked to review and OK"));
    }

    #[test]
    fn answers_and_attachments_reach_both_prompts() {
        let s = state(&[], &["Keep the pack tests"]);
        let img = vec![PathBuf::from(r"S:\wc-orch\attachments\c1\01-bug-abcdef.png")];
        let out = Path::new(r"S:\wc-orch\outputs\c1\j1");
        let t = task(false);
        let fresh = work(&t, "", &s, "main", &img, out, false, false);
        let resumed = work(&t, "", &s, "main", &img, out, true, false);
        let rev = review(&t, "", &s, &img, "main", false, "hash");
        for p in [&fresh, &resumed, &rev] {
            assert!(p.contains("Keep the pack tests"), "{p}");
            assert!(p.contains("01-bug-abcdef.png"), "{p}");
        }
        assert!(fresh.contains("## Attached images"));
        assert!(resumed.contains("## New attached images"));
        assert!(rev.contains("## Attached images"));
    }

    fn reviewed(reply: &str) -> TaskState {
        let mut t = task(false);
        t.roles.reviewer = Some("claude".into());
        let mut events = vec![Event::Granted { tries: 4, answer: Some("Only touch Path.lua".into()) }];
        let mut run = |job: &str, kind, outcome| {
            events.push(Event::Launched { job: job.into(), kind, slot: "slot".into() });
            events.push(Event::Finished { job: job.into(), outcome, tokens: 0 });
        };
        let checked = |id: &str, head: &str| {
            let judged = Judged { base: "b0".into(), head: head.into() };
            let revision = Revision {
                branch: "orch/c1".into(), base: judged.base.clone(), head: head.into(), ahead: 1,
                requirements: (&t).into(), session: None, spec_hash: None, diff: Default::default(),
                summary: String::new(), attachments: vec![], outputs: Default::default(), plan: None,
            };
            let checks = Outcome::Vote {
                gate: Gate::Checks, revision: id.into(), session: None, attachments: vec![], spec_hash: None,
                verdict: Verdict::Pass { judged: judged.clone(), summary: String::new(), backlog: vec![] },
            };
            (Outcome::Revision(revision), checks, judged)
        };
        let (work, checks, judged) = checked("rev1", "abc1234");
        run("rev1", JobKind::Work, work);
        run("check1", JobKind::Check, checks);
        let session = Some(Session { worker: "claude".into(), id: "reviewer".into() });
        let outcome = verdict(reply, "rev1", judged, session, vec![], Some("hash".into()));
        let needs_work = matches!(outcome, Outcome::Vote { verdict: Verdict::Fail { .. }, .. });
        run("review", JobKind::Review, outcome);
        if needs_work {
            let (work, checks, _) = checked("rev2", "def5678");
            run("rev2", JobKind::Work, work);
            run("check2", JobKind::Check, checks);
        }
        TaskState::fold(&events)
    }

    #[test]
    fn rejected_review_retries_only_the_verdict_on_the_same_head() {
        for (reply, reason) in [
            ("{}", "missing field `verdict`"),
            (r#"{"verdict":"must_fix","summary":"","must_fix":[],"backlog":[]}"#, "must_fix requires at least one fix"),
        ] {
            let s = reviewed(reply);
            let p = review(&task(false), "UPDATED", &s, &[], "main", true, "changed");
            assert!(p.contains("previous reply was rejected") && p.contains(reason), "{p}");
            assert!(p.contains("No worker ran") && p.contains("HEAD has not changed") && p.contains("only a valid verdict"), "{p}");
            assert!(!p.contains("worker's fixes") && !p.contains("git diff") && !p.contains("new changes"), "{p}");
            assert!(p.contains("UPDATED") && !p.contains("Only touch Path.lua"), "{p}");
            let fresh = review(&task(false), "SPEC", &s, &[], "base123", false, "hash");
            assert!(fresh.contains("git diff base123...HEAD") && fresh.contains("## Spec\nSPEC") && fresh.contains("Only touch Path.lua"), "{fresh}");
            assert!(!fresh.contains(reason) && !fresh.contains("previous reply") && !fresh.contains("HEAD has not changed"), "{fresh}");
        }
    }

    #[test]
    fn follow_up_review_derives_incremental_diff_from_prior_vote() {
        let s = reviewed(r#"{"verdict":"must_fix","summary":"needs fix","must_fix":["Hold one record instead of writing twice"],"backlog":["Pre-existing Journal seam"]}"#);
        assert_eq!(s.current_revision().unwrap().id, "rev2");
        let t = task(false);
        let resumed = review(&t, "SPEC", &s, &[], "main", true, "hash");
        assert!(resumed.starts_with("You review"));
        assert!(resumed.contains("git diff abc1234..HEAD"), "{resumed}");
        assert!(resumed.contains("Hold one record instead of writing twice"));
        assert!(resumed.contains("Pre-existing Journal seam"));
        assert!(resumed.contains("Do not promote prior `backlog` items to `must_fix`"));
        assert!(!resumed.contains("SPEC"));
        assert!(!resumed.contains("Only touch Path.lua"));

        let resumed_changed = review(&t, "UPDATED SPEC", &s, &[], "main", true, "changed");
        assert!(resumed_changed.contains("## Updated spec\nUPDATED SPEC"));

        let fresh = review(&t, "SPEC", &s, &[], "main", false, "hash");
        assert!(fresh.contains("SPEC") && fresh.contains("Only touch Path.lua"));
        assert!(fresh.contains("abc1234") && fresh.contains("Hold one record") && fresh.contains("Pre-existing Journal seam"));
    }

    #[test]
    fn review_prompts_show_both_valid_decisions() {
        let schema: serde_json::Value = serde_json::from_str(REVIEW_SCHEMA).unwrap();
        assert_eq!(schema["type"], "object");
        assert_eq!(schema["additionalProperties"], false);
        let properties = schema["properties"].as_object().unwrap();
        let required = schema["required"].as_array().unwrap();
        assert_eq!(properties.len(), required.len());
        for resumed in [false, true] {
            let prompt = review(&task(false), "", &state(&[], &[]), &[], "main", resumed, "hash");
            let decisions: Vec<_> = prompt.lines().filter(|line| line.starts_with('{')).map(|line| {
                let example: serde_json::Value = serde_json::from_str(line).unwrap();
                assert_eq!(example.as_object().unwrap().len(), properties.len());
                assert!(properties["verdict"]["enum"].as_array().unwrap().contains(&example["verdict"]));
                for key in required {
                    let name = key.as_str().unwrap();
                    let field = &properties[name];
                    match field["type"].as_str().unwrap() {
                        "string" => assert!(example[name].is_string()),
                        "array" => {
                            assert_eq!(field["items"]["type"], "string");
                            assert!(example[name].as_array().unwrap().iter().all(serde_json::Value::is_string));
                        }
                        _ => panic!("unsupported field {field}"),
                    }
                }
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
            verdict(r#"{"verdict":"approve","summary":"Clean port.","must_fix":[],"backlog":["later"]}"#, "rev1", j(), None, vec![], None),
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
            verdict(r#"{"verdict":"must_fix","summary":"","must_fix":["a {b}"],"backlog":[]}"#, "rev1", j(), None, vec![], None),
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
            "```json\n{\"verdict\":\"approve\",\"summary\":\"\",\"must_fix\":[],\"backlog\":[]}\n```",
            r#"Example: {"verdict":"approve","summary":"","must_fix":[],"backlog":[]}"#,
            r#"{"verdict":"approve","summary":"","must_fix":[],"backlog":[]} {"verdict":"must_fix"}"#,
            r#"{"verdict":"approve","summary":"","must_fix":["broken"],"backlog":[]}"#,
            r#"{"verdict":"approve","verdict":"must_fix","summary":"","must_fix":[],"backlog":[]}"#,
            r#"{"verdict":"approve","summary":"","must_fix":[],"backlog":[],"blockers":["broken"]}"#,
            r#"{"verdict":"must_fix","summary":"","must_fix":[],"backlog":[]}"#,
            r#"{"verdict":"must_fix","summary":"","must_fix":["fix"," "],"backlog":[]}"#,
            r#"{"verdict":"approve","summary":"","backlog":[]}"#,
            r#"{"summary":"","must_fix":[],"backlog":[]}"#,
            r#"["approve",{}]"#,
        ] {
            assert!(matches!(verdict(reply, "rev1", j(), None, vec![], None), Outcome::NoVerdict { .. }), "{reply}");
        }
    }
}
