//! Checkpoint hooks announce a ticket, never player text. Only the main model
//! calling the pickup tool can consume it. The companion remains the sole
//! ledger writer; a missed hook, a late steer or an unused ticket costs no job.
use std::{env, fs, io::{self, Write}, path::Path, thread, time::{Duration, Instant}};
use crate::{ledger, message::{Msg, State}, runs};
use super::draft;

struct Batch {
    slot: String,
    lead: u64,
    attempt: u32,
    messages: Vec<(u64, String)>,
}

impl Batch {
    fn current() -> Option<Self> {
        if !env::var(super::ROUND_ENV).ok()?.starts_with("turn ") { return None }
        let owner = env::var(draft::LAUNCH).ok()?;
        let slot = env::var(wow_companion_settings::AGENT_SLOT).unwrap_or_default();
        let book = ledger::on_disk().ok()?;
        let (lead, attempt) = book.leader(&slot)?;
        if owner != draft::launch(&slot, lead, attempt) { return None }
        let messages = book.followups(&slot, lead, attempt);
        (!messages.is_empty()).then_some(Self { slot, lead, attempt, messages })
    }
}

pub(crate) fn notice() -> Option<(u64, String)> {
    let batch = Batch::current()?;
    let id = batch.messages.last()?.0;
    Some((id, format!("The player has a queued follow-up. Before continuing, run this PowerShell command once: & $env:WOW_COMPANION_EXE follow-ups {id}\nInclude the received messages in this answer. Do not interrupt or restart.")))
}

fn lock(path: &Path) -> io::Result<fs::File> {
    let file = fs::File::options().create(true).write(true).truncate(false).open(path)?;
    file.lock()?;
    Ok(file)
}

pub(crate) fn pickup(ticket: &str) -> io::Result<()> {
    let Some(launch) = Batch::current() else { println!("No pending follow-up for this run."); return Ok(()) };
    let path = runs::folder(launch.lead)?.join(format!("pickup-{}", launch.attempt));
    // Hooks from parallel tool calls can announce the same ticket. Serialize
    // callers before the final read, not just when publishing their file.
    let _caller = lock(&path.with_extension("caller"))?;
    let Some(mut b) = Batch::current() else { println!("No pending follow-up for this run."); return Ok(()) };
    let Some(last) = b.messages.iter().position(|(id, _)| id.to_string() == ticket) else {
        println!("That ticket is no longer queued."); return Ok(())
    };
    b.messages.truncate(last + 1);
    let ids: Vec<_> = b.messages.iter().map(|m| m.0).collect();
    // No receipt if writing to the tool fails. A cancelled or stale batch
    // gets no authorization; neither the hook nor a preview can claim it.
    let mut out = io::stdout().lock();
    writeln!(out, "Pending follow-ups. Act only if the final line is RECEIVED:")?;
    for (_, text) in &b.messages { writeln!(out, "{text}")?; }
    out.flush()?;
    {
        let _decision = lock(&path.with_extension("decision"))?;
        if path.try_exists()? { return writeln!(out, "IGNORE this batch. A pickup is pending.") }
        wow_companion_settings::replace_file(&path, serde_json::to_vec(&ids)?)?;
    }
    let start = Instant::now();
    while path.try_exists()? {
        if start.elapsed() >= Duration::from_secs(3) {
            // If the owner is already committing, read its verdict. Otherwise
            // withdraw before it can claim a tool invocation that timed out.
            let _decision = lock(&path.with_extension("decision"))?;
            if path.try_exists()? { fs::remove_file(&path)?; }
            break;
        }
        thread::sleep(Duration::from_millis(25));
    }
    let book = ledger::on_disk()?;
    let received = book.leader(&b.slot) == Some((b.lead, b.attempt))
        && ids.iter().all(|id| book.jobs().contains(&(*id, b.slot.clone(), State::Running)));
    writeln!(out, "{}", if received { "RECEIVED" } else { "IGNORE this batch. It was not accepted." })
}

pub(super) fn poll(dir: &Path, slot: &str, lead: u64, attempt: u32) {
    let path = dir.join(format!("pickup-{attempt}"));
    if !path.exists() { return }
    let Ok(_decision) = lock(&path.with_extension("decision")) else { return };
    let Ok(data) = fs::read(&path) else { return };
    if let Ok(ids) = serde_json::from_slice::<Vec<u64>>(&data) {
        if matches!(ledger::join(slot, lead, attempt, &ids), Ok(true)) {
            for id in ids {
                crate::channel::send(&Msg::new("progress").flag("started", true).text("text", "received")
                    .text("slot", slot).int("job", id).text("state", "running").launch(lead, attempt));
            }
        }
    }
    let _ = fs::remove_file(path);
}
