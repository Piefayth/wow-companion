//! One-shot migration (`wc-orch migrate`) from the old pipeline journals (`worked`, `passed`,
//! `failed`, `approved`, `must_fix`, `landed`) and `policy.after_land` onto revisions, votes and
//! effects. Deleted in a follow-up card once it has run.
//!
//! All or nothing: every journal is parsed, validated against git, and converted in memory before
//! any file on disk is touched.
use crate::{
    git,
    machine::{Event, JobKind, Judged, Outcome, Session, Verdict},
    model::{Deliverable, Deliverables, Gate, QueueFile},
    store::{Entry, Store},
};
use anyhow::{Context, Result, bail};
use serde::Deserialize;
use std::{
    fs,
    path::{Path, PathBuf},
};

#[derive(Debug)]
pub struct Report {
    pub journals: usize,
    pub events: usize,
    pub queue_updated: bool,
}

#[derive(Deserialize)]
struct OldEntry {
    ts: u64,
    #[serde(flatten)]
    event: OldEvent,
}

#[derive(Deserialize)]
#[serde(tag = "event", rename_all = "snake_case")]
enum OldEvent {
    Granted { answer: Option<String> },
    Stopped {
        #[serde(default)]
        tokens: u64,
    },
    Archived,
    Launched { job: String, kind: JobKind, slot: String },
    Finished {
        job: String,
        outcome: OldOutcome,
        #[serde(default)]
        tokens: u64,
    },
    Lost {
        job: String,
        #[serde(default)]
        tokens: u64,
    },
    Released { job: String },
}

#[derive(Deserialize)]
#[serde(tag = "outcome", rename_all = "snake_case")]
enum OldOutcome {
    Worked {
        session: Option<Session>,
        head: String,
        #[serde(default)]
        summary: String,
        #[serde(default)]
        attachments: Vec<String>,
        #[serde(default)]
        outputs: Vec<String>,
    },
    AgentFailed {
        session: Option<Session>,
        reason: String,
    },
    Passed {
        base: String,
        head: String,
    },
    Failed {
        report: String,
        log: String,
    },
    BaseBroken {
        base: String,
        report: String,
        log: String,
    },
    Approved {
        #[serde(default)]
        session: Option<Session>,
        #[serde(default)]
        summary: String,
        #[serde(default)]
        backlog: Vec<String>,
        #[serde(default)]
        attachments: Vec<String>,
    },
    MustFix {
        #[serde(default)]
        session: Option<Session>,
        #[serde(default)]
        summary: String,
        items: Vec<String>,
        #[serde(default)]
        backlog: Vec<String>,
        #[serde(default)]
        attachments: Vec<String>,
    },
    NoVerdict {
        #[serde(default)]
        session: Option<Session>,
        text: String,
        #[serde(default)]
        attachments: Vec<String>,
    },
    Landed {
        commit: String,
    },
    MergeFailed {
        size: usize,
        report: String,
        log: String,
    },
}

/// Migrate every `journal/*.jsonl` (and `policy.after_land` / legacy `deliver` in `queue.toml`)
/// all-or-nothing under the store lock.
pub fn run(store: &Store) -> Result<Report> {
    store.locked(|| {
        let queue_path = store.root.join("queue.toml");
        let raw_queue_text = match fs::read_to_string(&queue_path) {
            Ok(t) => Some(t),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => None,
            Err(e) => return Err(e).with_context(|| format!("reading {}", queue_path.display())),
        };
        let mut queue = store.queue()?;
        let queue_updated = migrate_queue_value(&mut queue, raw_queue_text.as_deref())?;

        let repo = PathBuf::from(&queue.policy.repo);
        let base_branch = queue.policy.base_branch.clone();
        let base_tip = git::rev(&repo, &base_branch)
            .with_context(|| format!("resolving base branch {base_branch:?} in {}", repo.display()))?;

        let journal_dir = store.root.join("journal");
        let mut files: Vec<PathBuf> = fs::read_dir(&journal_dir)
            .with_context(|| format!("reading {}", journal_dir.display()))?
            .flatten()
            .map(|e| e.path())
            .filter(|p| p.extension().is_some_and(|e| e == "jsonl"))
            .collect();
        files.sort();

        // Phase 1: parse, verify, and convert every journal completely in memory.
        let mut planned: Vec<(PathBuf, String, usize)> = Vec::with_capacity(files.len());
        let mut total_events = 0usize;
        for path in files {
            let card = path.file_stem().and_then(|s| s.to_str()).unwrap_or("unknown").to_string();
            let text = fs::read_to_string(&path).with_context(|| format!("reading {}", path.display()))?;
            let converted = convert_journal(&card, &text, &repo, &base_tip)?;
            let count = converted.len();
            let mut body = String::new();
            for entry in &converted {
                body.push_str(&serde_json::to_string(entry)?);
                body.push('\n');
            }
            total_events += count;
            planned.push((path, body, count));
        }

        // Phase 2: commit all files only after every journal succeeded.
        for (path, body, _) in &planned {
            let tmp = path.with_extension(format!("jsonl.tmp{}", std::process::id()));
            fs::write(&tmp, body.as_bytes()).with_context(|| format!("writing {}", tmp.display()))?;
            fs::rename(&tmp, path).with_context(|| format!("replacing {}", path.display()))?;
        }
        if queue_updated {
            store.write_queue_holding_lock(&queue)?;
        }
        Ok(Report { journals: planned.len(), events: total_events, queue_updated })
    })
}

/// Move legacy `policy.after_land` into `policy.after_merge` and convert any legacy task
/// `deliver = "player"` into `deliverables = ["outputs"]` (existing code cards default to `{change}`).
fn migrate_queue_value(queue: &mut QueueFile, raw_text: Option<&str>) -> Result<bool> {
    let Some(text) = raw_text else {
        return Ok(false);
    };
    let raw: toml::Value = toml::from_str(text).context("parsing queue.toml")?;
    let mut changed = false;
    if let Some(policy_tbl) = raw.get("policy").and_then(toml::Value::as_table)
        && let Some(after_land_val) = policy_tbl.get("after_land")
    {
        if !policy_tbl.contains_key("after_merge") {
            queue.policy.after_merge = after_land_val.clone().try_into().context("parsing policy.after_land")?;
        }
        changed = true;
    }
    if let Some(tasks) = raw.get("tasks").and_then(toml::Value::as_array) {
        for (idx, t) in tasks.iter().enumerate() {
            if let Some(d) = t.get("deliver").and_then(toml::Value::as_str) {
                if d == "player"
                    && let Some(task) = queue.tasks.get_mut(idx)
                {
                    task.deliverables = Deliverables::new([Deliverable::Outputs], false)?;
                }
                changed = true;
            }
        }
    }
    Ok(changed)
}

/// For a landed card, find the exact base commit `B` immediately before the merge that brought
/// `landed_head` onto base. In a batched merge, `exec::merge` records the batch's final commit on
/// every card in the batch, so walking first-parent from `landed_commit` while `cur^1` still
/// contains `landed_head` locates this card's own merge commit `cur` and returns `cur^1`.
fn resolve_landed_base(repo: &Path, card: &str, landed_commit: &str, landed_head: Option<(&str, &str)>) -> Result<String> {
    if !git::git_ok(repo, &["cat-file", "-e", &format!("{landed_commit}^{{commit}}")]) {
        bail!("card {card}: missing landed git commit {landed_commit}");
    }
    let mut cur = git::rev(repo, landed_commit)
        .with_context(|| format!("card {card}: resolving landed commit {landed_commit}"))?;
    let Some((head_job, landed_head)) = landed_head else {
        return git::rev(repo, &format!("{cur}^1"))
            .with_context(|| format!("card {card}: could not resolve first parent of landed commit {landed_commit}"));
    };
    if !git::git_ok(repo, &["cat-file", "-e", &format!("{landed_head}^{{commit}}")]) {
        bail!("card {card} job {head_job}: missing git commit {landed_head}");
    }
    if !git::git_ok(repo, &["merge-base", "--is-ancestor", landed_head, &cur]) {
        bail!("card {card} job {head_job}: commit {landed_head} is not an ancestor of landed commit {landed_commit}");
    }
    loop {
        let Ok(parent) = git::rev(repo, &format!("{cur}^1")) else {
            bail!("card {card}: could not resolve first parent of {cur}");
        };
        if git::git_ok(repo, &["merge-base", "--is-ancestor", landed_head, &parent]) {
            cur = parent;
            continue;
        }
        return Ok(parent);
    }
}

fn convert_journal(card: &str, text: &str, repo: &Path, base_tip: &str) -> Result<Vec<Entry>> {
    let mut old_entries: Vec<OldEntry> = Vec::new();
    for (line_no, raw) in text.lines().enumerate() {
        let line = raw.trim();
        if line.is_empty() {
            continue;
        }
        if let Ok(v) = serde_json::from_str::<serde_json::Value>(line) {
            let already = v.get("event").and_then(|e| e.as_str()) == Some("approved")
                || matches!(
                    v.pointer("/outcome/outcome").and_then(|o| o.as_str()),
                    Some("revision" | "vote" | "merged" | "after_merged" | "applied")
                );
            if already {
                bail!("card {card} line {}: journal is already migrated", line_no + 1);
            }
        }
        let parsed: OldEntry = serde_json::from_str(line)
            .with_context(|| format!("card {card} line {}: could not parse legacy event: {line}", line_no + 1))?;
        old_entries.push(parsed);
    }

    // For a landed card, resolve the first parent of this card's own merge commit (handling
    // multi-card merge batches where every card recorded the batch's final commit). Otherwise use
    // the current base tip.
    let landed_commit = old_entries.iter().rev().find_map(|e| match &e.event {
        OldEvent::Finished { outcome: OldOutcome::Landed { commit }, .. } => Some(commit.as_str()),
        _ => None,
    });
    let landed_head = old_entries.iter().rev().find_map(|e| match &e.event {
        OldEvent::Finished { job, outcome: OldOutcome::Passed { head, .. }, .. }
        | OldEvent::Finished { job, outcome: OldOutcome::Worked { head, .. }, .. } => {
            Some((job.as_str(), head.as_str()))
        }
        _ => None,
    });
    let imported_unknown = landed_commit == Some("unknown");
    let base_ref = match landed_commit {
        None => base_tip.to_string(),
        Some("unknown") => "unknown".to_string(),
        Some(commit) => resolve_landed_base(repo, card, commit, landed_head)?,
    };

    let mut out = Vec::with_capacity(old_entries.len());
    let mut current_rev: Option<String> = None;
    let mut last_passed: Option<Judged> = None;
    for entry in old_entries {
        let ts = entry.ts;
        match entry.event {
            OldEvent::Granted { answer } => out.push(Entry { ts, event: Event::Granted { answer } }),
            OldEvent::Stopped { tokens } => out.push(Entry { ts, event: Event::Stopped { tokens } }),
            OldEvent::Archived => out.push(Entry { ts, event: Event::Archived }),
            OldEvent::Launched { job, kind, slot } => out.push(Entry { ts, event: Event::Launched { job, kind, slot } }),
            OldEvent::Lost { job, tokens } => out.push(Entry { ts, event: Event::Lost { job, tokens } }),
            OldEvent::Released { job } => out.push(Entry { ts, event: Event::Released { job } }),
            OldEvent::Finished { job, outcome, tokens } => {
                let new_outcome = match outcome {
                    OldOutcome::Worked { session, head, summary, attachments, outputs } => {
                        let ahead = if imported_unknown && head == "unknown" {
                            // Pre-v2 imported landed cards recorded synthetic "unknown" SHAs.
                            1
                        } else {
                            if !git::git_ok(repo, &["cat-file", "-e", &format!("{head}^{{commit}}")]) {
                                bail!("card {card} job {job}: missing git commit {head}");
                            }
                            let count = git::git(repo, &["rev-list", "--count", &format!("{base_ref}..{head}")])
                                .with_context(|| format!("card {card} job {job}: git rev-list {base_ref}..{head}"))?;
                            count
                                .parse::<u32>()
                                .with_context(|| format!("card {card} job {job}: invalid rev-list count {count:?}"))?
                        };
                        current_rev = Some(job.clone());
                        Outcome::Revision { session, head, ahead, summary, attachments, outputs, plan: None }
                    }
                    OldOutcome::AgentFailed { session, reason } => Outcome::AgentFailed { session, reason },
                    OldOutcome::Passed { base, head } => {
                        let revision = current_rev
                            .clone()
                            .with_context(|| format!("card {card} job {job}: passed without preceding worked"))?;
                        let judged = Judged { base, head };
                        last_passed = Some(judged.clone());
                        Outcome::Vote {
                            gate: Gate::Checks,
                            revision,
                            verdict: Verdict::Pass { judged, summary: String::new(), backlog: vec![] },
                            session: None,
                            attachments: vec![],
                        }
                    }
                    OldOutcome::Failed { report, log } => {
                        let revision = current_rev
                            .clone()
                            .with_context(|| format!("card {card} job {job}: failed without preceding worked"))?;
                        Outcome::Vote {
                            gate: Gate::Checks,
                            revision,
                            verdict: Verdict::Fail {
                                judged: None,
                                summary: String::new(),
                                items: vec![],
                                report,
                                log,
                                backlog: vec![],
                            },
                            session: None,
                            attachments: vec![],
                        }
                    }
                    OldOutcome::BaseBroken { base, report, log } => Outcome::BaseBroken { base, report, log },
                    OldOutcome::Approved { session, summary, backlog, attachments } => {
                        let revision = current_rev
                            .clone()
                            .with_context(|| format!("card {card} job {job}: approved without preceding worked"))?;
                        let judged = last_passed
                            .clone()
                            .with_context(|| format!("card {card} job {job}: approved without preceding passed"))?;
                        Outcome::Vote {
                            gate: Gate::Review,
                            revision,
                            verdict: Verdict::Pass { judged, summary, backlog },
                            session,
                            attachments,
                        }
                    }
                    OldOutcome::MustFix { session, summary, items, backlog, attachments } => {
                        let revision = current_rev
                            .clone()
                            .with_context(|| format!("card {card} job {job}: must_fix without preceding worked"))?;
                        let judged = last_passed
                            .clone()
                            .with_context(|| format!("card {card} job {job}: must_fix without preceding passed"))?;
                        Outcome::Vote {
                            gate: Gate::Review,
                            revision,
                            verdict: Verdict::Fail {
                                judged: Some(judged),
                                summary,
                                items,
                                report: String::new(),
                                log: String::new(),
                                backlog,
                            },
                            session,
                            attachments,
                        }
                    }
                    OldOutcome::NoVerdict { session, text, attachments } => Outcome::NoVerdict { session, text, attachments },
                    OldOutcome::Landed { commit } => Outcome::Merged { commit, after_merge: false },
                    OldOutcome::MergeFailed { size, report, log } => Outcome::MergeFailed { size, report, log },
                };
                out.push(Entry { ts, event: Event::Finished { job, outcome: new_outcome, tokens } });
            }
        }
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{machine::Stage, runner::View};

    fn init_repo(path: &Path) {
        fs::create_dir_all(path).unwrap();
        for args in [
            &["init", "-q", "-b", "main"][..],
            &["config", "user.email", "t@t"],
            &["config", "user.name", "t"],
        ] {
            git::git(path, args).unwrap();
        }
        fs::write(path.join("a.txt"), "base\n").unwrap();
        git::git(path, &["add", "-A"]).unwrap();
        git::git(path, &["commit", "-q", "-m", "base"]).unwrap();
    }

    fn commit(path: &Path, file: &str, body: &str) -> String {
        fs::write(path.join(file), body).unwrap();
        git::git(path, &["add", "-A"]).unwrap();
        git::git(path, &["commit", "-q", "-m", file]).unwrap();
        git::rev(path, "HEAD").unwrap()
    }

    #[test]
    fn migrates_real_shaped_journals_and_queue_all_or_nothing() -> Result<()> {
        let root = std::env::temp_dir().join(format!("wc-orch-migrate-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let repo = root.join("repo");
        init_repo(&repo);
        let base0 = git::rev(&repo, "HEAD")?;

        // Card 1: landed card that bounced once (0 commits -> failed check -> 1 commit -> must_fix -> 2nd commit -> approved -> landed).
        git::git(&repo, &["checkout", "-q", "-b", "orch/c1"])?;
        let c1_work1 = commit(&repo, "c1.txt", "v1\n");
        let c1_work2 = commit(&repo, "c1.txt", "v2\n");
        git::git(&repo, &["checkout", "-q", "main"])?;
        git::git(&repo, &["merge", "--no-ff", "-q", "-m", "Merge orch/c1", "orch/c1"])?;
        let c1_landed = git::git(&repo, &["rev-parse", "--short", "HEAD"])?;

        // Card 2: in-flight card with a branch ahead of current base.
        git::git(&repo, &["checkout", "-q", "-b", "orch/c2"])?;
        let c2_head = commit(&repo, "c2.txt", "wip\n");
        git::git(&repo, &["checkout", "-q", "main"])?;

        // Cards b1 and b2: landed together in ONE merge batch, so both recorded the batch's final
        // commit `batch_landed` even though b1 merged first and is already in `batch_landed^1`.
        let batch_base = git::rev(&repo, "main")?;
        git::git(&repo, &["checkout", "-q", "-b", "orch/b1"])?;
        let b1_head = commit(&repo, "b1.txt", "batch-1\n");
        git::git(&repo, &["checkout", "-q", "main"])?;
        git::git(&repo, &["checkout", "-q", "-b", "orch/b2"])?;
        let _b2_c1 = commit(&repo, "b2.txt", "batch-2a\n");
        let b2_head = commit(&repo, "b2.txt", "batch-2b\n");
        git::git(&repo, &["checkout", "-q", "main"])?;
        git::git(&repo, &["merge", "--no-ff", "-q", "-m", "Merge orch/b1 (b1): Batch 1", "orch/b1"])?;
        git::git(&repo, &["merge", "--no-ff", "-q", "-m", "Merge orch/b2 (b2): Batch 2", "orch/b2"])?;
        let batch_landed = git::git(&repo, &["rev-parse", "--short", "HEAD"])?;
        let base_now = git::rev(&repo, "main")?;

        let store = Store::open(root.join("orch"))?;
        let queue_toml = format!(
            r#"[policy]
base_branch = "main"
repo = '{}'
pool = '{}'
after_land = [["echo", "after-land-ran"]]

[[tasks]]
id = "c1"
title = "Landed card"
priority = "P0"
reviewer = "claude"

[[tasks]]
id = "c2"
title = "In-flight card"
priority = "P1"
reviewer = "claude"

[[tasks]]
id = "b1"
title = "Batched card 1"
priority = "P1"

[[tasks]]
id = "b2"
title = "Batched card 2"
priority = "P1"
"#,
            repo.display(),
            root.join("pool").display(),
        );
        fs::write(store.root.join("queue.toml"), queue_toml)?;

        let c1_journal = [
            serde_json::json!({"ts": 1, "event": "launched", "job": "w0", "kind": "work", "slot": "slot-1"}),
            serde_json::json!({"ts": 2, "event": "finished", "job": "w0", "outcome": {"outcome": "worked", "session": null, "head": base0}}),
            serde_json::json!({"ts": 3, "event": "launched", "job": "ch0", "kind": "check", "slot": "slot-1"}),
            serde_json::json!({"ts": 4, "event": "finished", "job": "ch0", "outcome": {"outcome": "failed", "report": "no commits", "log": "ch0.log"}}),
            serde_json::json!({"ts": 5, "event": "launched", "job": "w1", "kind": "work", "slot": "slot-1"}),
            serde_json::json!({"ts": 6, "event": "finished", "job": "w1", "outcome": {"outcome": "worked", "session": null, "head": c1_work1, "summary": "v1"}}),
            serde_json::json!({"ts": 7, "event": "launched", "job": "ch1", "kind": "check", "slot": "slot-1"}),
            serde_json::json!({"ts": 8, "event": "finished", "job": "ch1", "outcome": {"outcome": "passed", "base": base0, "head": c1_work1}}),
            serde_json::json!({"ts": 9, "event": "launched", "job": "r1", "kind": "review", "slot": "slot-1"}),
            serde_json::json!({"ts": 10, "event": "finished", "job": "r1", "outcome": {"outcome": "must_fix", "summary": "fix", "items": ["polish"], "backlog": []}}),
            serde_json::json!({"ts": 11, "event": "launched", "job": "w2", "kind": "work", "slot": "slot-1"}),
            serde_json::json!({"ts": 12, "event": "finished", "job": "w2", "outcome": {"outcome": "worked", "session": null, "head": c1_work2, "summary": "v2"}}),
            serde_json::json!({"ts": 13, "event": "launched", "job": "ch2", "kind": "check", "slot": "slot-1"}),
            serde_json::json!({"ts": 14, "event": "finished", "job": "ch2", "outcome": {"outcome": "passed", "base": base0, "head": c1_work2}}),
            serde_json::json!({"ts": 15, "event": "launched", "job": "r2", "kind": "review", "slot": "slot-1"}),
            serde_json::json!({"ts": 16, "event": "finished", "job": "r2", "outcome": {"outcome": "approved", "summary": "ship it", "backlog": []}}),
            serde_json::json!({"ts": 17, "event": "launched", "job": "m1", "kind": "merge", "slot": "merge"}),
            serde_json::json!({"ts": 18, "event": "finished", "job": "m1", "outcome": {"outcome": "landed", "commit": c1_landed}}),
        ]
        .iter()
        .map(|v| v.to_string())
        .collect::<Vec<_>>()
        .join("\n")
            + "\n";
        let c2_journal = [
            serde_json::json!({"ts": 20, "event": "launched", "job": "w1", "kind": "work", "slot": "slot-2"}),
            serde_json::json!({"ts": 21, "event": "finished", "job": "w1", "outcome": {"outcome": "worked", "session": null, "head": c2_head}}),
            serde_json::json!({"ts": 22, "event": "launched", "job": "ch1", "kind": "check", "slot": "slot-2"}),
            serde_json::json!({"ts": 23, "event": "finished", "job": "ch1", "outcome": {"outcome": "passed", "base": base_now, "head": c2_head}}),
        ]
        .iter()
        .map(|v| v.to_string())
        .collect::<Vec<_>>()
        .join("\n")
            + "\n";
        let batch_journal = |head: &str| {
            [
                serde_json::json!({"ts": 30, "event": "launched", "job": "w1", "kind": "work", "slot": "slot-1"}),
                serde_json::json!({"ts": 31, "event": "finished", "job": "w1", "outcome": {"outcome": "worked", "session": null, "head": head}}),
                serde_json::json!({"ts": 32, "event": "launched", "job": "ch1", "kind": "check", "slot": "slot-1"}),
                serde_json::json!({"ts": 33, "event": "finished", "job": "ch1", "outcome": {"outcome": "passed", "base": batch_base, "head": head}}),
                serde_json::json!({"ts": 34, "event": "launched", "job": "m-batch", "kind": "merge", "slot": "merge"}),
                serde_json::json!({"ts": 35, "event": "finished", "job": "m-batch", "outcome": {"outcome": "landed", "commit": batch_landed}}),
            ]
            .iter()
            .map(|v| v.to_string())
            .collect::<Vec<_>>()
            .join("\n")
                + "\n"
        };
        fs::write(store.root.join("journal/c1.jsonl"), &c1_journal)?;
        fs::write(store.root.join("journal/c2.jsonl"), &c2_journal)?;
        fs::write(store.root.join("journal/b1.jsonl"), batch_journal(&b1_head))?;
        fs::write(store.root.join("journal/b2.jsonl"), batch_journal(&b2_head))?;

        // Missing head (including synthetic "unknown" from old import.rs) aborts all-or-nothing
        // and names the card and job before touching any file on disk.
        let bad_path = store.root.join("journal/c3.jsonl");
        for (job, head) in [("bad-job", "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef"), ("import-w", "unknown")] {
            fs::write(
                &bad_path,
                format!(
                    "{}\n{}\n",
                    serde_json::json!({"ts": 1, "event": "launched", "job": job, "kind": "work", "slot": "slot-1"}),
                    serde_json::json!({"ts": 2, "event": "finished", "job": job, "outcome": {"outcome": "worked", "session": null, "head": head}}),
                ),
            )?;
            let err = run(&store).unwrap_err();
            let msg = format!("{err:#}");
            assert!(msg.contains("c3") && msg.contains(job), "abort must name card and job: {msg}");
            assert_eq!(fs::read_to_string(store.root.join("journal/c1.jsonl"))?, c1_journal);
        }
        fs::remove_file(&bad_path)?;

        // Now run succeeds: pure event-for-event rewrite (18 + 4 + 6 + 6 = 34 events), and every
        // landed card folds straight to Done even though `policy.after_merge` is non-empty.
        let report = run(&store)?;
        assert_eq!((report.journals, report.events, report.queue_updated), (4, 34, true));

        let view = View::read(&store)?;
        assert_eq!(view.queue.policy.after_merge, vec![vec!["echo".to_string(), "after-land-ran".to_string()]]);
        assert_eq!(view.states[0].stage, Stage::Done { landed: Some(c1_landed), applied: None });
        assert_eq!(view.states[0].revisions[0].revision.ahead, 0, "empty first work run got ahead=0");
        assert_eq!(view.states[0].revisions[1].revision.ahead, 1);
        assert_eq!(view.states[0].revisions[2].revision.ahead, 2);
        assert_eq!(
            view.states[0].revisions[1].vote(Gate::Review).and_then(|v| v.judged()),
            Some(&Judged { base: base0.clone(), head: c1_work1 })
        );
        assert_eq!(view.states[1].stage, Stage::Gate { gate: Gate::Review });
        assert_eq!(view.states[1].checks_judged(), Some(&Judged { base: base_now.clone(), head: c2_head }));

        // Both cards from the merge batch fold straight to Done with exact ahead counts.
        assert_eq!(view.states[2].revisions[0].revision.ahead, 1, "earlier batched card must not get ahead=0");
        assert_eq!(view.states[2].stage, Stage::Done { landed: Some(batch_landed.clone()), applied: None });
        assert_eq!(view.states[3].revisions[0].revision.ahead, 2);
        assert_eq!(view.states[3].stage, Stage::Done { landed: Some(batch_landed), applied: None });

        // Running migrate a second time refuses.
        assert!(run(&store).is_err());

        // Pre-v2 imported landed cards with synthetic "unknown" SHAs migrate cleanly to Done.
        let imported = format!(
            "{}\n{}\n{}\n{}\n{}\n{}\n",
            serde_json::json!({"ts": 1, "event": "launched", "job": "import-w", "kind": "work", "slot": "import"}),
            serde_json::json!({"ts": 1, "event": "finished", "job": "import-w", "outcome": {"outcome": "worked", "session": null, "head": "unknown"}}),
            serde_json::json!({"ts": 1, "event": "launched", "job": "import-c", "kind": "check", "slot": "import"}),
            serde_json::json!({"ts": 1, "event": "finished", "job": "import-c", "outcome": {"outcome": "passed", "base": "unknown", "head": "unknown"}}),
            serde_json::json!({"ts": 1, "event": "launched", "job": "import-m", "kind": "merge", "slot": "merge"}),
            serde_json::json!({"ts": 1, "event": "finished", "job": "import-m", "outcome": {"outcome": "landed", "commit": "unknown"}}),
        );
        let converted = convert_journal("imported-card", &imported, &repo, &base_now)?;
        let rules = crate::machine::Rules {
            tries: 3,
            max_batch: 4,
            deliverables: Deliverables::default(),
            gates: [Gate::Checks].into_iter().collect(),
        };
        let folded = crate::machine::TaskState::fold(
            &rules,
            &converted.iter().map(|e| e.event.clone()).collect::<Vec<_>>(),
        );
        assert_eq!(folded.stage, Stage::Done { landed: Some("unknown".into()), applied: None });

        let _ = fs::remove_dir_all(&root);
        Ok(())
    }
}
