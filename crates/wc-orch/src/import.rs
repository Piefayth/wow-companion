//! One-time move of the old orchestrator's directory onto this one (`wc-orch import`); deleted
//! once it has run. Each card's old `status` becomes its journal, told with the engine's own
//! events: a landed card's history is worked, checked, reviewed if it has a reviewer, merged and
//! landed at its commit; anything else that was not queued is parked. `queue.toml` keeps only
//! what the player writes, decisions lose their tags (D011 and D012, answers to single cards, go),
//! and the old engine's own state files are removed.
use crate::{
    machine::{Event, JobKind, Outcome},
    model::{Decision, DecisionsFile, Policy, QueueFile, Task},
    store::Store,
};
use anyhow::{Context, Result, bail};
use std::fs;
use toml::Value;

/// What happened to each card, for the record.
pub struct Report {
    pub landed: Vec<(String, String)>,
    pub parked: Vec<(String, String)>,
    pub queued: Vec<String>,
}

pub fn run(store: &Store) -> Result<Report> {
    if fs::read_dir(store.root.join("journal"))?.next().is_some() {
        bail!("{} already has journals: the import has run", store.root.display());
    }
    let old: Value = toml::from_str(&fs::read_to_string(store.root.join("queue.toml"))?).context("reading the old queue.toml")?;
    let s = |v: &Value, k: &str| v.get(k).and_then(Value::as_str).map(String::from);
    let p = &old["policy"];
    let mut policy = Policy::default();
    if let Some(n) = p.get("max_wip").and_then(Value::as_integer) {
        policy.max_wip = n as usize;
    }
    if let Some(b) = s(p, "base_branch") {
        policy.base_branch = b;
    }
    if let Some(b) = p.get("p0_starvation_lock").and_then(Value::as_bool) {
        policy.p0_lock = b;
    }
    if let Some(b) = p.get("p0_backfill_disjoint").and_then(Value::as_bool) {
        policy.p0_backfill_disjoint = b;
    }

    let mut queue = QueueFile { policy, tasks: Vec::new() };
    let mut report = Report { landed: Vec::new(), parked: Vec::new(), queued: Vec::new() };
    for t in old.get("tasks").and_then(Value::as_array).into_iter().flatten() {
        let id = s(t, "id").context("a card without an id")?;
        let branch = s(t, "branch").filter(|b| *b != format!("orch/{id}"));
        // Lines the old engine appended to the player's notes.
        let notes = s(t, "notes")
            .map(|n| n.lines().filter(|l| !l.starts_with("Review backlog (non-blocking):")).collect::<Vec<_>>().join("\n").trim().to_string())
            .filter(|n| !n.is_empty());
        let task = Task {
            id: id.clone(),
            title: s(t, "title").unwrap_or_else(|| id.clone()),
            priority: s(t, "priority").unwrap_or_else(|| "P1".into()),
            depends_on: t.get("depends_on").and_then(Value::as_array).into_iter().flatten().filter_map(|d| d.as_str().map(String::from)).collect(),
            worker: s(t, "worker"),
            model: None,
            reviewer: s(t, "reviewer").map(|r| if r == "opus-diff-only" { "opus".into() } else { r }),
            branch,
            lane: s(t, "lane"),
            design_ref: s(t, "design_ref"),
            deletes: s(t, "deletes"),
            proof: s(t, "proof"),
            notes,
        };
        let status = s(t, "status").unwrap_or_else(|| "queued".into());
        let job = |n: u32| format!("import-{id}-{n}");
        let record = |e: Event| store.record(&id, e);
        match status.as_str() {
            "queued" => report.queued.push(id.clone()),
            "done" | "merged" => {
                let commit = s(t, "commit").unwrap_or_else(|| "unknown".into());
                let head = || commit.clone();
                record(Event::Launched { job: job(1), kind: JobKind::Work, slot: "import".into() })?;
                record(Event::Finished { job: job(1), outcome: Outcome::Worked { session: None, head: head() } })?;
                record(Event::Launched { job: job(2), kind: JobKind::Check, slot: "import".into() })?;
                record(Event::Finished { job: job(2), outcome: Outcome::Passed { base: head(), head: head() } })?;
                if task.reviewer.is_some() {
                    record(Event::Launched { job: job(3), kind: JobKind::Review, slot: "import".into() })?;
                    record(Event::Finished { job: job(3), outcome: Outcome::Approved { backlog: vec![] } })?;
                }
                record(Event::Launched { job: job(4), kind: JobKind::Merge, slot: "merge".into() })?;
                record(Event::Finished { job: job(4), outcome: Outcome::Landed { commit: commit.clone() } })?;
                store.feed(&id, "info", format!("Imported from the old orchestrator: landed at {commit}"));
                report.landed.push((id.clone(), commit));
            }
            other => {
                record(Event::Stopped)?;
                let answer = s(t, "decision_answer").map(|a| format!("; its last answer was: {a}")).unwrap_or_default();
                store.feed(&id, "info", format!("Imported from the old orchestrator ({other}): parked{answer}"));
                report.parked.push((id.clone(), other.to_string()));
            }
        }
        queue.tasks.push(task);
    }
    store.edit_queue(|q| {
        *q = queue;
        Ok(())
    })?;

    let old: Value = toml::from_str(&fs::read_to_string(store.root.join("decisions.toml")).unwrap_or_default())?;
    let decisions = old
        .get("decision")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|d| Some(Decision { id: s(d, "id")?, date: s(d, "date").unwrap_or_default(), quote: s(d, "quote")?, rule: s(d, "rule")? }))
        .filter(|d| d.id != "D011" && d.id != "D012")
        .collect();
    store.edit_decisions(|d| {
        *d = DecisionsFile { decision: decisions };
        Ok(())
    })?;

    // The old engine's own state; the journals replace it.
    for file in ["runtime.json", "metrics.jsonl", "stack.json", ".state.lock", ".merge.lock", ".rebuild.lock"] {
        let _ = fs::remove_file(store.root.join(file));
    }
    let _ = fs::remove_dir_all(store.root.join("cancel"));
    for e in fs::read_dir(&store.root)?.flatten() {
        if e.file_name().to_string_lossy().starts_with(".verify-") {
            let _ = fs::remove_file(e.path());
        }
    }
    Ok(report)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{machine::Stage, runner::View};

    const OLD_QUEUE: &str = r#"
[policy]
max_wip = 8
max_verify = 6
base_branch = "probe-windows-findings"
max_ci_rounds = 2
p0_starvation_lock = true
p0_backfill_disjoint = false

[[tasks]]
id = "msg-step-4"
priority = "P0"
status = "done"
title = "Message Model Step 4/8"
worker = "astra"
reviewer = "opus-diff-only"
branch = "orch/msg-step-4"
commit = "0ef937010"
merged_at = 1797545192
notes = "Keep it small.\nReview backlog (non-blocking): rename things"
decision_answer = "Resume from autosaved WIP"
attempts = 2
review_backlog = ["x"]

[[tasks]]
id = "perf-worst-frame"
priority = "P1"
status = "parked"
title = "Worst frame"
branch = "perf/worst-frame"
decision_answer = "Fresh attempt with a 210-step cap"
depends_on = ["msg-step-4"]

[[tasks]]
id = "next"
priority = "P2"
status = "queued"
title = "Next"
tags = ["orchestration"]
"#;

    const OLD_DECISIONS: &str = r#"
[[decision]]
id = "D004"
date = "2026-12-16"
tags = ["orchestration"]
quote = "never say gates"
rule = "Never use the word 'gates'."

[[decision]]
id = "D011"
date = "2026-12-17"
tags = ["orchestration", "parked-saves-errors-ab"]
quote = "measure and take faster"
rule = "measure and take faster"

[[decision]]
id = "D012"
date = "2026-12-17"
tags = ["orchestration"]
quote = "closes the companion"
rule = "closes the companion"
"#;

    #[test]
    fn the_old_directory_becomes_journals_and_player_files() -> Result<()> {
        let root = std::env::temp_dir().join(format!("wc-orch-import-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(root.join("cancel"))?;
        fs::write(root.join("queue.toml"), OLD_QUEUE)?;
        fs::write(root.join("decisions.toml"), OLD_DECISIONS)?;
        fs::write(root.join("runtime.json"), "{}")?;
        fs::write(root.join("stack.json"), r#"{"supervisor_pid":1}"#)?;
        fs::write(root.join(".verify-0.lock"), "")?;
        let store = Store::open(root.clone())?;

        let report = run(&store)?;
        assert_eq!(report.landed, vec![("msg-step-4".to_string(), "0ef937010".to_string())]);
        assert_eq!(report.parked, vec![("perf-worst-frame".to_string(), "parked".to_string())]);
        assert_eq!(report.queued, vec!["next".to_string()]);

        let view = View::read(&store)?;
        let stage = |id: &str| view.states[view.queue.tasks.iter().position(|t| t.id == id).unwrap()].stage.clone();
        assert_eq!(stage("msg-step-4"), Stage::Landed { commit: "0ef937010".into() });
        assert_eq!(stage("perf-worst-frame"), Stage::Parked);
        assert_eq!(stage("next"), Stage::Work);

        let q = &view.queue;
        assert_eq!((q.policy.max_wip, q.policy.base_branch.as_str(), q.policy.p0_lock), (8, "probe-windows-findings", true));
        let step4 = &q.tasks[0];
        assert_eq!((step4.reviewer.as_deref(), step4.branch.as_deref()), (Some("opus"), None), "default branch dropped");
        assert_eq!(step4.notes.as_deref(), Some("Keep it small."), "the engine's backlog line is gone");
        assert_eq!(q.tasks[1].branch.as_deref(), Some("perf/worst-frame"));
        let text = fs::read_to_string(root.join("queue.toml"))?;
        for gone in ["status", "commit", "merged_at", "decision_answer", "attempts", "review_backlog", "tags", "max_verify", "max_ci_rounds"] {
            assert!(!text.contains(&format!("{gone} =")), "{gone} left in queue.toml");
        }
        let decisions = store.decisions()?.decision;
        assert_eq!(decisions.iter().map(|d| d.id.as_str()).collect::<Vec<_>>(), ["D004"]);
        assert!(!fs::read_to_string(root.join("decisions.toml"))?.contains("tags"));
        assert!(store.feed_tail("perf-worst-frame", 1)[0].msg.contains("210-step cap"), "the old answer is kept in its feed");
        for gone in ["runtime.json", "stack.json", ".verify-0.lock", "cancel"] {
            assert!(!root.join(gone).exists(), "{gone} left behind");
        }
        assert!(run(&store).is_err(), "it runs once");
        Ok(())
    }
}
