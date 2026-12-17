//! In-WoW panel bridge (`wc-dev orch panel-push` / `panel-watch`).
//! Pushes live Kanban cards from `S:\wc-orch\` into the configured conversation panel
//! (default slot `c2`, Sean's `Orch` tab) via `wow-companion panel-draft` at 0 tokens.
//! Lives strictly in `crates/wc-dev` (never in shipped `wow-companion`).
use crate::orch::state::{StatusSnapshot, Store};
use anyhow::{Context, Result, bail};
use serde_json::{Value, json};
use std::{
    collections::BTreeMap,
    fs,
    path::Path,
    process::Command,
    thread,
    time::{Duration, Instant},
};

pub fn push_once(store: &Store, repo_root: &Path, slot: &str, dry_run: bool) -> Result<()> {
    let snap = store.snapshot(Some(repo_root), 3)?;
    let payload = build_panel_payload(&snap);
    if dry_run {
        println!("{}", serde_json::to_string_pretty(&payload)?);
        return Ok(());
    }
    send_panel(repo_root, slot, &payload)?;
    println!("Pushed Kanban snapshot to panel `{slot}`");
    Ok(())
}

pub fn watch(store: &Store, repo_root: &Path, slot: &str) -> Result<()> {
    println!(
        "Watching {} -> WoW panel `{slot}` (Ctrl+C to stop)",
        store.root.display()
    );
    let mut last_fp: u64 = 0;
    let mut last_push = Instant::now() - Duration::from_secs(10);
    loop {
        let fp = store.fingerprint();
        if fp != last_fp && last_push.elapsed() >= Duration::from_secs(2) {
            if let Ok(snap) = store.snapshot(Some(repo_root), 3) {
                let payload = build_panel_payload(&snap);
                if let Err(e) = send_panel(repo_root, slot, &payload) {
                    eprintln!("panel-watch push error: {e:#}");
                } else {
                    last_fp = fp;
                    last_push = Instant::now();
                }
            }
        }
        thread::sleep(Duration::from_millis(500));
    }
}

fn send_panel(repo_root: &Path, slot: &str, payload: &Value) -> Result<()> {
    let companion = std::env::var_os("WOW_COMPANION_EXE")
        .map(std::path::PathBuf::from)
        .unwrap_or_else(|| repo_root.join("target").join("companion").join("wow-companion.exe"));
    if !companion.exists() {
        bail!("missing companion binary at {}", companion.display());
    }
    let tmp = std::env::temp_dir().join(format!("wc-orch-panel-{}-{slot}.json", std::process::id()));
    fs::write(&tmp, serde_json::to_vec(payload)?)
        .with_context(|| format!("writing {}", tmp.display()))?;
    let res = Command::new(&companion)
        .args(["panel-draft", slot, "--file"])
        .arg(&tmp)
        .output()
        .with_context(|| format!("running {} panel-draft {slot}", companion.display()));
    let _ = fs::remove_file(&tmp);
    let out = res?;
    if !out.status.success() {
        bail!(
            "wow-companion panel-draft {slot} failed: {}{}",
            String::from_utf8_lossy(&out.stdout),
            String::from_utf8_lossy(&out.stderr)
        );
    }
    Ok(())
}

pub fn build_panel_payload(st: &StatusSnapshot) -> Value {
    let mut by_col: BTreeMap<&str, Vec<&crate::orch::state::TaskSnapshot>> = BTreeMap::new();
    for item in &st.tasks {
        by_col.entry(item.column.as_str()).or_default().push(item);
    }
    let slot_by_task: BTreeMap<&str, &crate::orch::state::SlotSnapshot> = st
        .slots
        .iter()
        .filter_map(|s| s.task_id.as_deref().map(|id| (id, s)))
        .collect();

    let blocked = by_col.get("blocked").map(Vec::as_slice).unwrap_or(&[]);
    let in_flight = by_col.get("in_flight").map(Vec::as_slice).unwrap_or(&[]);
    let queued = by_col.get("queued").map(Vec::as_slice).unwrap_or(&[]);
    let merged = by_col.get("merged").map(Vec::as_slice).unwrap_or(&[]);

    let disk = st
        .free_gb
        .map(|g| format!("{g:.0} GB"))
        .unwrap_or_else(|| "?".into());
    let mode = if st.paused {
        "PAUSED"
    } else if st.p0_lock_active {
        "P0 LOCK"
    } else {
        "RUNNING"
    };

    let mut sections = vec![json!({
        "kind": "summary",
        "id": "orch-summary",
        "weight": "lead",
        "items": [
            {"id": "k-state", "label": "State", "value": mode, "tone": if st.paused { "warn" } else { "good" }},
            {"id": "k-active", "label": "In Flight", "value": in_flight.len().to_string()},
            {"id": "k-blocked", "label": "Blocked", "value": blocked.len().to_string(), "tone": if blocked.is_empty() { "good" } else { "bad" }},
            {"id": "k-queued", "label": "Queued", "value": queued.len().to_string()},
            {"id": "k-merged", "label": "Merged", "value": merged.len().to_string()},
            {"id": "k-disk", "label": "S: Free", "value": disk}
        ]
    })];

    if !blocked.is_empty() {
        let rows: Vec<Value> = blocked
            .iter()
            .take(5)
            .map(|it| {
                let t = &it.task;
                let why = t
                    .decision_prompt
                    .as_deref()
                    .or_else(|| it.feed.last().map(|e| e.msg.as_str()))
                    .unwrap_or(&t.status);
                json!({"id": t.id, "cells": [t.id, t.priority, clip(why, 70)]})
            })
            .collect();
        sections.push(json!({
            "kind": "table",
            "id": "orch-blocked",
            "label": "Blocked / Decisions",
            "columns": [{"title": "Card"}, {"title": "Pri"}, {"title": "Needs Decision"}],
            "rows": rows
        }));
    }

    if !in_flight.is_empty() {
        let rows: Vec<Value> = in_flight
            .iter()
            .take(4)
            .map(|it| {
                let t = &it.task;
                let sl = slot_by_task.get(t.id.as_str());
                let phase = match sl {
                    Some(s) => format!("{} ({}t)", s.phase, s.turns),
                    None => t.status.clone(),
                };
                let last = it
                    .feed
                    .last()
                    .map(|e| e.msg.as_str())
                    .or_else(|| sl.map(|s| s.last_line.as_str()))
                    .unwrap_or("");
                json!({"id": t.id, "cells": [t.id, phase, clip(last, 65)]})
            })
            .collect();
        sections.push(json!({
            "kind": "table",
            "id": "orch-active",
            "label": "In Flight",
            "columns": [{"title": "Card"}, {"title": "Phase"}, {"title": "Live Feed"}],
            "rows": rows
        }));
    }

    if !queued.is_empty() {
        let rows: Vec<Value> = queued
            .iter()
            .take(6)
            .map(|it| {
                let t = &it.task;
                let tag = if t.status == "queued" && it.held_by.is_none() {
                    "ready"
                } else {
                    it.held_by.as_deref().unwrap_or(t.status.as_str())
                };
                json!({"id": t.id, "cells": [t.id, t.priority, clip(&t.title, 55), tag]})
            })
            .collect();
        sections.push(json!({
            "kind": "table",
            "id": "orch-queued",
            "label": format!("Queued ({})", queued.len()),
            "columns": [{"title": "Card"}, {"title": "Pri"}, {"title": "Title"}, {"title": "State"}],
            "rows": rows
        }));
    }

    if !merged.is_empty() {
        let mut recent: Vec<_> = merged.to_vec();
        recent.sort_by_key(|it| std::cmp::Reverse(it.task.merged_at.unwrap_or(0)));
        let lines: Vec<String> = recent
            .iter()
            .take(3)
            .map(|it| {
                let c = it.task.commit.as_deref().unwrap_or("done");
                format!("- {} ({c}): {}", it.task.id, clip(&it.task.title, 55))
            })
            .collect();
        sections.push(json!({
            "kind": "text",
            "id": "orch-merged",
            "label": "Recently Merged",
            "body": lines.join("\n")
        }));
    }

    json!({
        "title": "WC Orch — Live Kanban",
        "lead": format!(
            "{} @ {} · {} turns",
            st.base_branch,
            st.head_commit.as_deref().unwrap_or("?"),
            st.totals.total_turns
        ),
        "sections": sections
    })
}

fn clip(s: &str, limit: usize) -> String {
    let flat = s.split_whitespace().collect::<Vec<_>>().join(" ");
    if flat.chars().count() <= limit {
        flat
    } else {
        let mut out: String = flat.chars().take(limit.saturating_sub(3)).collect();
        out.push_str("...");
        out
    }
}
