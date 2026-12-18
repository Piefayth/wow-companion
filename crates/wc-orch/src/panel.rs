//! The board in game: pushes the cards to a conversation panel (default `c2`, the Orch tab)
//! through `wow-companion panel-draft`, costing no tokens. Lives here, never in the shipped
//! companion.
use crate::{
    commands::{self, CardStatus, Column, Status},
    machine::Stage,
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

pub fn push_once(store: &Store, repo: &Path, slot: &str, dry_run: bool) -> Result<()> {
    let payload = payload(&commands::status(store, None, 1)?);
    if dry_run {
        println!("{}", serde_json::to_string_pretty(&payload)?);
        return Ok(());
    }
    send(repo, slot, &payload)
}

/// Push whenever the cards change, at most every two seconds.
pub fn watch(store: &Store, repo: &Path, slot: &str) -> Result<()> {
    let (mut last, mut pushed) = (Value::Null, Instant::now() - Duration::from_secs(10));
    loop {
        if pushed.elapsed() >= Duration::from_secs(2)
            && let Ok(status) = commands::status(store, None, 1)
        {
            let now = payload(&status);
            if now != last {
                match send(repo, slot, &now) {
                    Ok(()) => {
                        last = now;
                        pushed = Instant::now();
                    }
                    Err(e) => eprintln!("panel push: {e:#}"),
                }
            }
        }
        thread::sleep(Duration::from_millis(500));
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
    let out = Command::new(&companion).args(["panel-draft", slot, "--file"]).arg(&tmp).output();
    let _ = fs::remove_file(&tmp);
    let out = out.with_context(|| format!("running {} panel-draft {slot}", companion.display()))?;
    if !out.status.success() {
        bail!("panel-draft {slot} failed: {}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
    }
    Ok(())
}

pub fn payload(st: &Status) -> Value {
    let of = |c: Column| st.cards.iter().filter(|x| x.column == c).collect::<Vec<_>>();
    let (you, flight, queued, mut landed) = (of(Column::You), of(Column::InFlight), of(Column::Queued), of(Column::Landed));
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
            {"id": "k-landed", "label": "Landed", "value": landed.len().to_string()},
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
    if !landed.is_empty() {
        landed.sort_by_key(|c| std::cmp::Reverse(c.since));
        let lines: Vec<String> = landed
            .iter()
            .take(3)
            .map(|c| {
                let commit = match &c.state.stage {
                    Stage::Landed { commit } => commit.as_str(),
                    _ => "",
                };
                format!("- {} ({commit}): {}", c.task.id, clip(&c.task.title, 55))
            })
            .collect();
        sections.push(json!({"kind": "text", "id": "orch-landed", "label": "Recently Landed", "body": lines.join("\n")}));
    }
    json!({"title": "WC Orch", "lead": st.base_branch, "sections": sections})
}

fn stage_name(c: &CardStatus) -> String {
    match c.state.stage {
        Stage::Work => "work",
        Stage::Check => "check",
        Stage::Review => "review",
        Stage::Ready => "ready to merge",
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
        let mut state = TaskState::new(Rules { tries: 3, max_batch: 4, review: false });
        state.stage = stage;
        state.slot = slot.map(String::from);
        CardStatus {
            task: Task { id: id.into(), title: format!("Title of {id}"), priority: "P1".into(), ..Default::default() },
            column: commands::column(&state),
            state,
            since,
            waiting: None,
            spent: commands::Spent::default(),
            live: None,
            feed: vec![],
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
            new_cards: Default::default(),
            paused: false,
            hold: None,
            tickets: Some(commands::Tickets { held: 3, budget: 20, waiting: 0, admit: true }),
            cards: vec![
                card("decide", Stage::Decide { reason: "checks failed".into() }, None, 1),
                card("parked", Stage::Parked, None, 1),
                card("working", Stage::Work, Some("slot-1"), 1),
                card("queued", Stage::Work, None, 1),
                card("old", Stage::Landed { commit: "aaa".into() }, None, 10),
                card("new", Stage::Landed { commit: "bbb".into() }, None, 20),
            ],
        };
        let p = payload(&st);
        let items = &p["sections"][0]["items"];
        assert_eq!(items[2]["value"], "2", "decide and parked wait on you");
        assert_eq!(items[1]["value"], "1");
        assert_eq!(items[3]["value"], "1");
        assert_eq!(items[5]["value"], "3 of 20");
        let landed = p["sections"].as_array().unwrap().iter().find(|s| s["id"] == "orch-landed").unwrap();
        assert!(landed["body"].as_str().unwrap().starts_with("- new (bbb)"), "most recent first");
    }
}
