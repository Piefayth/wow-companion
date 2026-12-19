//! The board in game: pushes the cards to a conversation panel (default `c2`, the Orch tab)
//! through `wow-companion panel-draft`, costing no tokens. Lives here, never in the shipped
//! companion.
use crate::{
    commands::{self, CardStatus, Column, Status},
    machine::{EffectKind, Stage},
    model::{Deliverable, Gate},
    store::Store,
};
use anyhow::{Context, Result, bail};
use serde_json::{Value, json};
use std::{
    fs,
    path::Path,
    process::Command,
    thread,
    time::{Duration, Instant},
};

const POLL: Duration = Duration::from_secs(2);
const STRUCTURAL_MIN: Duration = Duration::from_secs(2);
const CHATTER_MIN: Duration = Duration::from_secs(30);

#[derive(Debug, Clone, PartialEq)]
struct Snapshot {
    payload: Value,
    structural: Value,
}

fn snapshot(st: &Status) -> Snapshot {
    let payload = payload(st);
    let mut structural = payload.clone();
    if let Some(sections) = structural.get_mut("sections").and_then(Value::as_array_mut) {
        for sec in sections {
            match sec.get("id").and_then(Value::as_str) {
                Some("orch-summary") => {
                    if let Some(items) = sec.get_mut("items").and_then(Value::as_array_mut) {
                        items.retain(|it| it.get("id").and_then(Value::as_str) != Some("k-cpu"));
                    }
                }
                Some("orch-active") => {
                    if let Some(rows) = sec.get_mut("rows").and_then(Value::as_array_mut) {
                        for row in rows {
                            if let Some(cells) = row.get_mut("cells").and_then(Value::as_array_mut)
                                && cells.len() >= 3
                            {
                                cells[2] = Value::Null;
                            }
                        }
                    }
                }
                _ => {}
            }
        }
    }
    Snapshot { payload, structural }
}

fn should_push(last: Option<&Snapshot>, now: &Snapshot, since_push: Duration) -> bool {
    match last {
        None => true,
        Some(prev) if prev.payload == now.payload => false,
        Some(prev) if prev.structural != now.structural => since_push >= STRUCTURAL_MIN,
        Some(_) => since_push >= CHATTER_MIN,
    }
}

pub fn push_once(store: &Store, repo: &Path, slot: &str, dry_run: bool) -> Result<()> {
    let payload = payload(&commands::status(store, None)?);
    if dry_run {
        println!("{}", serde_json::to_string_pretty(&payload)?);
        return Ok(());
    }
    send(repo, slot, &payload)
}

/// Push while the companion is running: structural board transitions at most every 2 s,
/// and ephemeral CPU-ticket / live-line chatter at most every 30 s.
pub fn watch(store: &Store, repo: &Path, slot: &str) -> Result<()> {
    let (mut last, mut pushed): (Option<Snapshot>, Instant) = (None, Instant::now() - CHATTER_MIN);
    loop {
        if wow_companion_settings::platform::lock_exists(wow_companion_settings::platform::COMPANION_LOCK)
            && let Ok(status) = commands::status(store, None)
        {
            let now = snapshot(&status);
            if should_push(last.as_ref(), &now, pushed.elapsed()) {
                match send(repo, slot, &now.payload) {
                    Ok(()) => {
                        last = Some(now);
                        pushed = Instant::now();
                    }
                    Err(e) => eprintln!("panel push: {e:#}"),
                }
            }
        }
        thread::sleep(POLL);
    }
}

fn send(repo: &Path, slot: &str, payload: &Value) -> Result<()> {
    let companion = std::env::var_os("WOW_COMPANION_EXE")
        .map(std::path::PathBuf::from)
        .unwrap_or_else(|| repo.join("target").join("companion").join("wow-companion.exe"));
    if !companion.exists() {
        bail!("missing companion binary at {}", companion.display());
    }
    let tmp = std::env::temp_dir().join(format!("wc-orch-panel-{}-{slot}.json", std::process::id()));
    fs::write(&tmp, serde_json::to_vec(payload)?).with_context(|| format!("writing {}", tmp.display()))?;
    let mut cmd = Command::new(&companion);
    cmd.args(["panel-draft", slot, "--update", "--file"]).arg(&tmp);
    crate::exec::detach(&mut cmd);
    let out = cmd.output();
    let _ = fs::remove_file(&tmp);
    let out = out.with_context(|| format!("running {} panel-draft {slot}", companion.display()))?;
    if !out.status.success() {
        bail!("panel-draft {slot} failed: {}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
    }
    Ok(())
}

pub fn payload(st: &Status) -> Value {
    let of = |c: Column| st.cards.iter().filter(|x| x.column == c).collect::<Vec<_>>();
    let (you, flight, queued, mut done) = (of(Column::You), of(Column::InFlight), of(Column::Queued), of(Column::Done));
    let mode = if st.paused {
        "PAUSED"
    } else if st.hold.is_some() {
        "HELD"
    } else {
        "RUNNING"
    };
    let tickets = st.tickets.as_ref().map_or_else(|| "idle".to_string(), |t| format!("{} of {}", t.held, t.budget));
    let mut sections = vec![json!({
        "kind": "summary",
        "id": "orch-summary",
        "weight": "lead",
        "items": [
            {"id": "k-state", "label": "State", "value": mode, "tone": if mode == "RUNNING" { "good" } else { "warn" }},
            {"id": "k-active", "label": "In Flight", "value": flight.len().to_string()},
            {"id": "k-you", "label": "Waiting on You", "value": you.len().to_string(), "tone": if you.is_empty() { "good" } else { "bad" }},
            {"id": "k-queued", "label": "Queued", "value": queued.len().to_string()},
            {"id": "k-done", "label": "Done", "value": done.len().to_string()},
            {"id": "k-cpu", "label": "CPU", "value": tickets}
        ]
    })];
    let table = |id: &str, label: String, columns: &[&str], rows: Vec<Value>| {
        json!({"kind": "table", "id": id, "label": label, "columns": columns.iter().map(|t| json!({"title": t})).collect::<Vec<_>>(), "rows": rows})
    };
    if !you.is_empty() {
        let rows = you
            .iter()
            .take(5)
            .map(|c| {
                let why = match &c.state.stage {
                    Stage::Gate { gate: Gate::Player } => {
                        if c.task.deliverables.has(Deliverable::Action) {
                            "Read plan and OK to run"
                        } else if c.task.deliverables.has(Deliverable::Outputs) {
                            "Review delivery and OK"
                        } else {
                            "Review and OK to merge"
                        }
                    }
                    Stage::Decide { reason } => reason.as_str(),
                    Stage::BaseBroken { report, .. } => report.as_str(),
                    _ => "parked",
                };
                json!({"id": c.task.id, "cells": [c.task.id, c.task.priority, clip(why, 70)]})
            })
            .collect();
        sections.push(table("orch-you", "Waiting on You".into(), &["Card", "Pri", "Why"], rows));
    }
    if !flight.is_empty() {
        let rows = flight
            .iter()
            .take(4)
            .map(|c| {
                let doing = c.state.running.as_ref().map_or_else(|| stage_name(c), |r| format!("{:?}", r.kind).to_lowercase());
                let line = c.live.as_ref().map(|l| l.last_line.as_str()).or(c.waiting.as_deref()).unwrap_or("");
                json!({"id": c.task.id, "cells": [c.task.id, doing, clip(line, 65)]})
            })
            .collect();
        sections.push(table("orch-active", "In Flight".into(), &["Card", "Doing", "Live"], rows));
    }
    if !queued.is_empty() {
        let rows = queued
            .iter()
            .take(6)
            .map(|c| json!({"id": c.task.id, "cells": [c.task.id, c.task.priority, clip(&c.task.title, 55), c.waiting.as_deref().unwrap_or("next")]}))
            .collect();
        sections.push(table("orch-queued", format!("Queued ({})", queued.len()), &["Card", "Pri", "Title", "State"], rows));
    }
    if !done.is_empty() {
        done.sort_by_key(|c| std::cmp::Reverse(c.since));
        let lines: Vec<String> = done
            .iter()
            .take(3)
            .map(|c| {
                let tag = match &c.state.stage {
                    Stage::Done { landed: Some(commit), applied: Some(_) } => format!("{commit} + applied"),
                    Stage::Done { landed: Some(commit), applied: None } => commit.clone(),
                    Stage::Done { landed: None, applied: Some(_) } => "applied".into(),
                    Stage::Done { landed: None, applied: None } => "delivered".into(),
                    _ => String::new(),
                };
                format!("- {} ({tag}): {}", c.task.id, clip(&c.task.title, 55))
            })
            .collect();
        sections.push(json!({"kind": "text", "id": "orch-done", "label": "Recently Done", "body": lines.join("\n")}));
    }
    json!({"title": "WC Orch", "lead": st.base_branch, "sections": sections})
}

fn stage_name(c: &CardStatus) -> String {
    match c.state.stage {
        Stage::Work => "work",
        Stage::Gate { gate: Gate::Checks } => "checks",
        Stage::Gate { gate: Gate::Review } => "review",
        Stage::Gate { gate: Gate::Player } => "your OK",
        Stage::Effect { effect: EffectKind::Merge } => "ready to merge",
        Stage::Effect { effect: EffectKind::AfterMerge } => "after-merge",
        Stage::Effect { effect: EffectKind::Apply } => "ready to run",
        _ => "",
    }
    .to_string()
}

fn clip(s: &str, limit: usize) -> String {
    let flat = s.split_whitespace().collect::<Vec<_>>().join(" ");
    if flat.chars().count() <= limit {
        return flat;
    }
    let mut out: String = flat.chars().take(limit.saturating_sub(1)).collect();
    out.push('…');
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        machine::{Rules, TaskState},
        model::Task,
    };

    fn card(id: &str, stage: Stage, slot: Option<&str>, since: u64) -> CardStatus {
        let d = crate::model::Deliverables::default();
        let gates = std::collections::BTreeSet::from([Gate::Checks]);
        let r = Rules { tries: 3, max_batch: 4, deliverables: d, gates, has_after_merge: false };
        let mut state = TaskState::new(&r);
        state.stage = stage;
        state.slot = slot.map(String::from);
        CardStatus {
            task: Task { id: id.into(), title: format!("Title of {id}"), priority: "P1".into(), ..Default::default() },
            gates: vec![Gate::Checks],
            column: commands::column(&state),
            state,
            since,
            waiting: None,
            spent: commands::Spent::default(),
            live: None,
            said: None,
            attachments: 0,
        }
    }

    #[test]
    fn the_panel_groups_cards_by_the_one_column_rule() {
        let st = Status {
            base_branch: "main".into(),
            slots: 4,
            archive_days: 14,
            agents: commands::agents(),
            default_worker: crate::model::DEFAULT_WORKER,
            priorities: crate::model::PRIORITIES,
            attachment_mimes: crate::store::attachment_mimes(),
            new_cards: Default::default(),
            default_deliverables: Default::default(),
            paused: false,
            hold: None,
            tickets: Some(commands::Tickets { held: 3, budget: 20, waiting: 0, admit: true }),
            valid_blockers: vec![],
            cards: vec![
                card("decide", Stage::Decide { reason: "checks failed".into() }, None, 1),
                card("parked", Stage::Parked, None, 1),
                card("working", Stage::Work, Some("slot-1"), 1),
                card("queued", Stage::Work, None, 1),
                card("old", Stage::Done { landed: Some("aaa".into()), applied: None }, None, 10),
                card("new", Stage::Done { landed: Some("bbb".into()), applied: None }, None, 20),
            ],
        };
        let p = payload(&st);
        let items = &p["sections"][0]["items"];
        assert_eq!(items[2]["value"], "2", "decide and parked wait on you");
        assert_eq!(items[1]["value"], "1");
        assert_eq!(items[3]["value"], "1");
        assert_eq!(items[5]["value"], "3 of 20");
        let done = p["sections"].as_array().unwrap().iter().find(|s| s["id"] == "orch-done").unwrap();
        assert!(done["body"].as_str().unwrap().starts_with("- new (bbb)"), "most recent first");
    }

    #[test]
    fn structural_changes_push_promptly_while_cpu_and_live_chatter_pace_slowly() {
        let make = |held: u32, live: &str, stage: Stage| {
            let mut c = card("working", stage, Some("slot-1"), 1);
            c.live = Some(crate::store::SlotLive { job: "j1".into(), last_line: live.into(), ..Default::default() });
            Status {
                base_branch: "main".into(),
                slots: 4,
                archive_days: 14,
                agents: commands::agents(),
                default_worker: crate::model::DEFAULT_WORKER,
                priorities: crate::model::PRIORITIES,
                attachment_mimes: crate::store::attachment_mimes(),
                new_cards: Default::default(),
                default_deliverables: Default::default(),
                paused: false,
                hold: None,
                tickets: Some(commands::Tickets { held, budget: 5, waiting: 0, admit: true }),
                valid_blockers: vec![],
                cards: vec![c],
            }
        };
        let s1 = snapshot(&make(3, "$ git grep foo", Stage::Work));
        assert!(should_push(None, &s1, Duration::ZERO), "first snapshot pushes immediately");
        assert!(!should_push(Some(&s1), &s1, Duration::from_secs(60)), "identical snapshot never pushes");

        // CPU tickets and live tool lines are chatter: deferred until CHATTER_MIN.
        let s_chatter = snapshot(&make(5, "$ cargo test", Stage::Work));
        assert_eq!(s1.structural, s_chatter.structural);
        assert!(!should_push(Some(&s1), &s_chatter, Duration::from_secs(2)));
        assert!(!should_push(Some(&s1), &s_chatter, Duration::from_secs(29)));
        assert!(should_push(Some(&s1), &s_chatter, Duration::from_secs(30)));

        // Stage change is structural: pushes after STRUCTURAL_MIN.
        let s_stage = snapshot(&make(5, "$ cargo test", Stage::Gate { gate: Gate::Checks }));
        assert_ne!(s1.structural, s_stage.structural);
        assert!(!should_push(Some(&s1), &s_stage, Duration::from_secs(1)));
        assert!(should_push(Some(&s1), &s_stage, Duration::from_secs(2)));
    }
}
