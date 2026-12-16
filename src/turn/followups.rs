//! All rounds of an attempt share its pickups. The ledger rechecks the
//! acknowledged prefix against the queue when it commits the answer.
use std::{fs, io::{self, Write}, path::PathBuf};
use crate::runs;

struct Batch {
    lead: u64,
    attempt: u32,
    messages: Vec<(u64, String)>,
}

fn path(lead: u64, attempt: u32, ticket: u64) -> io::Result<PathBuf> {
    Ok(runs::folder(lead)?.join(format!("offer-{attempt}-{ticket}")))
}

impl Batch {
    fn current() -> io::Result<Self> {
        let (book, slot, lead, attempt) = super::live_turn()?;
        Ok(Self { lead, attempt, messages: book.followups(&slot, lead, attempt) })
    }
}

pub(crate) fn notice() -> Option<(u64, String)> {
    let b = Batch::current().ok()?;
    let id = b.messages.last()?.0;
    if path(b.lead, b.attempt, id).ok()?.try_exists().ok()? { return None }
    Some((id, format!("The player has a queued follow-up. Call pickup_followups once with ticket \"{id}\". Include the received messages in this answer and return the supplied followups receipt.")))
}

pub(crate) fn pickup(ticket: &str) -> io::Result<String> {
    let mut b = Batch::current()?;
    let Some(last) = b.messages.iter().position(|(id, _)| id.to_string() == ticket) else {
        return Err(io::Error::other("That ticket is no longer queued."))
    };
    b.messages.truncate(last + 1);
    let ids: Vec<_> = b.messages.iter().map(|m| m.0).collect();
    // Exclusive creation deduplicates parallel hooks without any waiting.
    let mut file = fs::File::create_new(path(b.lead, b.attempt, ids[last])?)?;
    file.write_all(&serde_json::to_vec(&ids)?)?;
    let mut text = String::new();
    for (_, words) in b.messages { text.push_str(&words); text.push('\n'); }
    Ok(format!("{text}This batch includes earlier pickups. If answering it, set \"followups\" to \"{}:{}:{ticket}\" in your final answer.\nRECEIVED\n", b.lead, b.attempt))
}

pub(crate) fn command(ticket: &str) -> io::Result<()> {
    io::stdout().write_all(pickup(ticket)?.as_bytes())
}

pub(crate) fn acknowledged(lead: u64, attempt: u32, receipt: Option<&str>) -> Option<Vec<u64>> {
    let prefix = format!("{lead}:{attempt}:");
    let ticket = receipt?.strip_prefix(&prefix)?.parse().ok()?;
    let data = fs::read(path(lead, attempt, ticket).ok()?).ok()?;
    let ids: Vec<u64> = serde_json::from_slice(&data).ok()?;
    (ids.last() == Some(&ticket)).then_some(ids)
}
