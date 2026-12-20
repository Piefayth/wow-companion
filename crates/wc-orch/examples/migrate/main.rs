//! One-shot conversion for the approved journal upgrade. This example is never linked
//! into wc-orch. The old executor must append its own Apply result before publication.
#[cfg(test)]
#[macro_use]
extern crate wc_tickets;
#[cfg(test)]
mod tests;

use anyhow::{Context, Result, bail, ensure};
use clap::{Parser, Subcommand};
use serde_json::{Value, json};
use std::{collections::BTreeMap, fs, path::{Path, PathBuf}, process::Command};
use wc_orch::{
    git,
    machine::{APPLY_SCRIPT, Event, JobKind, Outcome, Requirements, Reviewer, Stage},
    model::{CardId, Policy, Task},
    store::{Entry, Store, Writer, now},
};

fn commit(repo: &Path, name: &str) -> Result<String> {
    // Completed imports may explicitly lack git history. Preserve that fact.
    if name == "unknown" {
        return Ok(name.into());
    }
    ensure!(!name.is_empty() && name.bytes().all(|b| b.is_ascii_hexdigit()), "bad commit {name}");
    if name.len() == 40 { return Ok(name.into()); }
    git::rev(repo, &format!("{name}^{{commit}}"))
}

fn job_card(store: &Store, task: &Task, job: &str) -> Result<Option<(Value, usize)>> {
    if job.starts_with("import-") { return Ok(None); }
    ensure!(job.bytes().all(|c| c.is_ascii_hexdigit() || c == b'-'), "invalid job {job}");
    let spec: Value = serde_json::from_slice(&fs::read(store.job_path(job))?)?;
    let cards = spec["cards"].as_array().context("missing legacy job cards")?;
    let card = cards.iter().find(|c| c["id"] == task.id.as_str()).context("missing job member")?;
    Ok(Some((card.clone(), cards.len())))
}

fn contribution(store: &Store, repo: &Path, task: &Task, job: &str, tip: &str) -> Result<String> {
    let Some((card, count)) = job_card(store, task, job)? else { return Ok(tip.into()) };
    if count == 1 { return Ok(tip.into()); }
    let branch = card["branch"].as_str().context("missing merge branch")?;
    let title = card["title"].as_str().context("missing merge title")?;
    let subject = format!("Merge {branch} ({}): {title}", task.id);
    let log = git::git(repo, &["log", "--first-parent", "-n", &count.to_string(), "--format=%H %s", tip])?;
    let found: Vec<_> = log.lines().filter_map(|s| s.split_once(' '))
        .filter(|(_, s)| *s == subject).collect();
    ensure!(found.len() == 1, "no unique merge in batch {tip}");
    Ok(found[0].0.into())
}

fn revision(store: &Writer<'_>, task: &Task, repo: &Path, base: &str, job: &str, o: &mut Value, later: &[Value]) -> Result<()> {
    ensure!(o.get("requirements").is_none(), "already converted revision");
    let mut requirements = Requirements::from(task);
    let mut judged_base = None;
    for next in later.iter().take_while(|n| n["outcome"]["outcome"] != "revision") {
        let v = &next["outcome"];
        if v["revision"] == job && v["gate"] == "checks" {
            judged_base = judged_base.or(v["verdict"]["judged"]["base"].as_str());
        }
        if next["event"] == "launched" && next["kind"] == "review"
            && let Some((c, _)) = job_card(store, task, next["job"].as_str().context("review job")?)?
        {
            requirements.reviewer = Some(Reviewer {
                agent: c["worker"].as_str().context("reviewer")?.into(),
                model: serde_json::from_value(c["model"].clone())?,
                effort: serde_json::from_value(c["effort"].clone())?,
            });
        }
    }
    let branch = match job_card(store, task, job)? {
        Some((c, _)) => c["branch"].as_str().context("work branch")?.to_owned(),
        None => task.branch_name(),
    };
    let head = commit(repo, o["head"].as_str().context("missing head")?)?;
    o["branch"] = branch.into();
    o["requirements"] = serde_json::to_value(requirements)?;
    // Without a vote the old board used the current base for its diff.
    o["base"] = commit(repo, judged_base.unwrap_or(if o["ahead"] == 0 { &head } else { base }))?.into();
    o["head"] = head.into();
    let Some(old) = o.as_object_mut().context("revision")?.remove("outputs") else {
        ensure!(o["plan"].is_null(), "action without outputs");
        return Ok(());
    };
    let mut names: Vec<String> = serde_json::from_value(old)?;
    names.sort();
    let (outputs, plan) = store.capture_outputs(&task.id, job, o["summary"].as_str().unwrap_or(""))?;
    ensure!(outputs.keys().eq(names.iter()), "{job}: scratch files differ from publication");
    if let Some(plan) = o.get_mut("plan").and_then(Value::as_object_mut) {
        ensure!(plan.remove("script") == Some(json!(APPLY_SCRIPT)), "unexpected script");
    }
    ensure!(serde_json::to_value(plan)? == o["plan"], "{job}: action changed");
    o["outputs"] = serde_json::to_value(outputs)?;
    Ok(())
}

fn convert(src: &Writer<'_>, dest: &Store, task: &Task, policy: &Policy, base: &str, source: Option<&[u8]>) -> Result<usize> {
    let id = &task.id;
    let repo = Path::new(&policy.repo);
    let mut lines: Vec<Value> = Vec::new();
    if let Some(data) = source {
        ensure!(data.ends_with(b"\n"), "empty or truncated journal");
        for line in std::str::from_utf8(data)?.lines() {
            lines.push(serde_json::from_str(line)?);
        }
    }
    // The old fold began with a grant even on cards with no journal. Freeze the
    // budget it used at cutover for that grant and every subsequent one.
    let ts = lines.first().and_then(|e| e["ts"].as_u64()).unwrap_or_else(now);
    lines.insert(0, json!({"ts":ts, "event":"granted"}));
    let mut bytes = vec![];
    for i in 0..lines.len() {
        let (through, later) = lines.split_at_mut(i + 1);
        let e = &mut through[i];
        if e["event"] == "granted" {
            ensure!(e.get("tries").is_none(), "already converted grant");
            e["tries"] = policy.tries.into();
        }
        if e["event"] == "finished" {
            let job = e["job"].as_str().context("missing job")?.to_owned();
            let o = &mut e["outcome"];
            match o["outcome"].as_str() {
                Some("revision") => revision(src, task, repo, base, &job, o, later)?,
                Some("merged") => {
                    let tip = commit(repo, o["commit"].as_str().context("missing landing")?)?;
                    o["contribution"] = contribution(src, repo, task, &job, &tip)?.into();
                    o["commit"] = tip.into();
                }
                Some("applied") => o["at"] = commit(repo, o["at"].as_str().context("missing target")?)?.into(),
                _ => {}
            }
        }
        let entry: Entry = serde_json::from_value(e.take()).with_context(|| format!("record {i}"))?;
        serde_json::to_writer(&mut bytes, &entry)?;
        bytes.push(b'\n');
    }
    fs::write(dest.journal_path(id), bytes)?;
    // Objects are additive. Only the journal switch makes them visible. Verify
    // the staged manifest through the board reader against each original file.
    let mut count = 0;
    for entry in dest.journal(id)? {
        if let Event::Finished { job, outcome: Outcome::Revision(r), .. } = entry.event {
            for (name, digest) in r.outputs {
                let objects = dest.outputs_card_dir(id).join(".objects");
                fs::create_dir_all(&objects)?;
                let path = objects.join(&digest);
                if !path.exists() {
                    fs::hard_link(src.outputs_card_dir(id).join(".objects").join(digest), path)?;
                }
                let (published, _) = dest.read_output(id, &job, &name)?;
                ensure!(published == fs::read(src.outputs_dir(id, &job).join(&name))?, "{job}/{name} changed");
                count += 1;
            }
        }
    }
    Ok(count)
}

fn sources(store: &Store) -> Result<BTreeMap<CardId, Vec<u8>>> {
    let mut map = BTreeMap::new();
    for entry in fs::read_dir(store.root.join("journal"))? {
        let path = entry?.path();
        ensure!(path.extension().is_some_and(|e| e == "jsonl"), "unexpected file {}", path.display());
        let id = path.file_stem().and_then(|s| s.to_str()).context("journal name")?.parse()?;
        map.insert(id, fs::read(path)?);
    }
    Ok(map)
}

const BACKUP: &str = "journal-before-revisions";

fn stage(src: &Writer<'_>, dir: &Path) -> Result<Store> {
    ensure!(!src.root.join(BACKUP).try_exists()?, "backup already exists");
    let dir_new = dir.join("new");
    fs::create_dir(&dir_new)?;
    let dest = Store::open(dir_new)?;
    fs::copy(src.root.join("queue.toml"), dest.root.join("queue.toml"))?;
    let queue = dest.queue()?;
    let policy = &queue.policy;
    let base = git::rev(Path::new(&policy.repo), &format!("refs/heads/{}", policy.base_branch))?;
    let source = sources(src)?;
    ensure!(source.keys().all(|id| queue.tasks.iter().any(|t| t.id == *id)), "orphan journal");
    let mut count = 0;
    for task in &queue.tasks {
        count += convert(src, &dest, task, policy, &base, source.get(&task.id).map(Vec::as_slice))
            .with_context(|| format!("converting {}", task.id))?;
        if let Some(running) = dest.state(&task.id)?.running {
            ensure!(running.kind == JobKind::Apply, "{} still running {}", task.id, running.job);
        }
    }
    fs::create_dir_all(dir.join("old/journal"))?;
    for (id, bytes) in &source {
        fs::write(dir.join("old/journal").join(format!("{id}.jsonl")), bytes)?;
    }
    println!("Validated {} cards, {} journals and {count} published paths.", queue.tasks.len(), source.len());
    Ok(dest)
}

fn prepare(src: &Writer<'_>, dir: &Path, old: &Path) -> Result<()> {
    let output = Command::new(old).arg("--dir").arg(&src.root).args(["status", "--json"]).output()?;
    ensure!(output.status.success(), "legacy status failed: {}", String::from_utf8_lossy(&output.stderr));
    let status: Value = serde_json::from_slice(&output.stdout)?;
    let cards = status["cards"].as_array().context("legacy cards")?;
    let dest = stage(src, dir)?;
    for task in dest.queue()?.tasks {
        let before = &cards.iter().find(|c| c["task"]["id"] == task.id.as_str()).context("legacy card")?["state"];
        let after = serde_json::to_value(dest.state(&task.id)?)?;
        for key in ["stage", "gate", "effect", "remaining", "running", "slot", "answers", "tally", "last_work_job", "work_reason"] {
            ensure!(before[key] == after[key], "{} {key} changed during replay", task.id);
        }
    }
    Ok(())
}

fn publish(src: &Writer<'_>, dir: &Path) -> Result<()> {
    let dest = Store { root: dir.join("new") };
    ensure!(fs::read(src.root.join("queue.toml"))? == fs::read(dest.root.join("queue.toml"))?, "queue changed");
    let mut expected = sources(&Store { root: dir.join("old") })?;
    let actual = sources(src)?;
    let queue = dest.queue()?;
    // The sole permitted change is the final legacy Apply result. Require the
    // actual executor's success and replay it at the full landing commit.
    for task in &queue.tasks {
        let id = &task.id;
        let Some(running) = dest.state(id)?.running else { continue };
        let bytes = actual.get(id).context("missing Apply journal")?;
        let prefix = expected.get_mut(id).context("new Apply journal")?;
        let tail = bytes.strip_prefix(prefix.as_slice()).context("Apply prefix changed")?;
        ensure!(tail.ends_with(b"\n"), "missing Apply result");
        let mut entry: Entry = serde_json::from_slice(tail)?;
        let Event::Finished { job, outcome: Outcome::Applied(result), .. } = &mut entry.event
            else { bail!("expected Apply result") };
        ensure!(job == &running.job && result.ok, "Apply did not complete successfully");
        result.at = commit(Path::new(&queue.policy.repo), &result.at)?;
        let path = dest.journal_path(id);
        let mut journal = fs::read(&path)?;
        serde_json::to_writer(&mut journal, &entry)?;
        journal.push(b'\n');
        fs::write(path, journal)?;
        ensure!(matches!(dest.state(id)?.stage, Stage::Done { applied: Some(_), .. }), "Apply did not finish the approved revision");
        prefix.extend_from_slice(tail);
    }
    ensure!(expected == actual, "journals changed while waiting for Apply");
    let journals = src.root.join("journal");
    let backup = src.root.join(BACKUP);
    ensure!(!backup.try_exists()?, "backup already exists");
    fs::rename(&journals, &backup)?;
    if let Err(e) = fs::rename(dest.root.join("journal"), &journals) {
        // A concurrent board reader can create an empty journal directory.
        if journals.try_exists()? { fs::remove_dir(&journals)?; }
        fs::rename(&backup, &journals).context("restore journal-before-revisions to journal")?;
        return Err(e.into());
    }
    println!("Published. Original journals saved at {}", backup.display());
    Ok(())
}

#[derive(Parser)]
struct Args {
    root: PathBuf,
    staging: PathBuf,
    #[command(subcommand)]
    step: Step,
}

#[derive(Subcommand)]
enum Step {
    Prepare { legacy: PathBuf },
    Publish,
}

fn main() -> Result<()> {
    let Args { root, staging, step } = Args::parse();
    let store = Store { root };
    store.locked(|store| {
        ensure!(store.paused(), "pause scheduling before conversion");
        match step {
            Step::Prepare { legacy } => prepare(store, &staging, &legacy),
            Step::Publish => publish(store, &staging),
        }
    })
}
