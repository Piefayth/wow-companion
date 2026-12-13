//! Checkpoint hooks announce a ticket, never player text. Only the main model
//! calling the pickup tool can consume it. The companion remains the sole
//! ledger writer; a missed hook, a late steer or an unused ticket costs no job.
use std::{fs, io::{self, Write}, path::Path, thread, time::{Duration, Instant}};
use crate::{ledger, message::{Msg, State}, runs};

struct Batch {
    slot: String,
    lead: u64,
    attempt: u32,
    messages: Vec<(u64, String)>,
}

impl Batch {
    fn current() -> Option<Self> {
        let (book, slot, lead, attempt) = super::live_turn().ok()?;
        let messages = book.followups(&slot, lead, attempt);
        (!messages.is_empty()).then_some(Self { slot, lead, attempt, messages })
    }
}

pub(crate) fn notice() -> Option<(u64, String)> {
    let batch = Batch::current()?;
    let id = batch.messages.last()?.0;
    Some((id, format!("The player has a queued follow-up. Before continuing, call pickup_followups once with ticket \"{id}\".\nInclude the received messages in this answer. Do not interrupt or restart.")))
}

fn lock(path: &Path) -> io::Result<fs::File> {
    let file = fs::File::options().create(true).write(true).truncate(false).open(path)?;
    file.lock()?;
    Ok(file)
}

pub(crate) fn pickup(ticket: &str) -> io::Result<String> {
    let mut text = Vec::new();
    if let Some(why) = receive(ticket, &mut text)? { return Err(io::Error::other(why)) }
    String::from_utf8(text).map_err(io::Error::other)
}

pub(crate) fn command(ticket: &str) -> io::Result<()> {
    let mut out = io::stdout().lock();
    if let Some(why) = receive(ticket, &mut out)? { writeln!(out, "{why}")? }
    Ok(())
}

fn receive(ticket: &str, out: &mut impl Write) -> io::Result<Option<&'static str>> {
    let Some(launch) = Batch::current() else { return Ok(Some("No pending follow-up for this run.")) };
    let path = runs::folder(launch.lead)?.join(format!("pickup-{}", launch.attempt));
    // Hooks from parallel tool calls can announce the same ticket. Serialize
    // callers before the final read, not just when publishing their file.
    let _caller = lock(&path.with_extension("caller"))?;
    let Some(mut b) = Batch::current() else { return Ok(Some("No pending follow-up for this run.")) };
    let Some(last) = b.messages.iter().position(|(id, _)| id.to_string() == ticket) else {
        return Ok(Some("That ticket is no longer queued."))
    };
    b.messages.truncate(last + 1);
    let ids: Vec<_> = b.messages.iter().map(|m| m.0).collect();
    // No receipt if writing to the tool fails. A cancelled or stale batch
    // gets no authorization; neither the hook nor a preview can claim it.
    writeln!(out, "Pending follow-ups. Act only if the final line is RECEIVED:")?;
    for (_, text) in &b.messages { writeln!(out, "{text}")?; }
    out.flush()?;
    {
        let _decision = lock(&path.with_extension("decision"))?;
        if path.try_exists()? { return Ok(Some("IGNORE this batch. A pickup is pending.")) }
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
    if !received { return Ok(Some("IGNORE this batch. It was not accepted.")) }
    writeln!(out, "RECEIVED")?;
    Ok(None)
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
