//! Pickup only offers a queued prefix. The root's answer acknowledges the offer,
//! and the ledger validates that prefix again in the answer transaction.
use std::{fs, io::{self, Write}, path::PathBuf};
use crate::runs;

pub(crate) const ROUND: &str = "WOW_COMPANION_ROUND_NUMBER";

struct Batch {
    lead: u64,
    attempt: u32,
    round: u32,
    messages: Vec<(u64, String)>,
}

fn path(lead: u64, attempt: u32, round: u32, ticket: u64) -> io::Result<PathBuf> {
    Ok(runs::folder(lead)?.join(format!("offer-{attempt}-{round}-{ticket}")))
}

impl Batch {
    fn current() -> io::Result<Self> {
        let (book, slot, lead, attempt) = super::live_turn()?;
        let round = std::env::var(ROUND).map_err(io::Error::other)?.parse().map_err(io::Error::other)?;
        Ok(Self { lead, attempt, round, messages: book.followups(&slot, lead, attempt) })
    }
}

pub(crate) fn notice() -> Option<(u64, String)> {
    let b = Batch::current().ok()?;
    let id = b.messages.last()?.0;
    if path(b.lead, b.attempt, b.round, id).ok()?.try_exists().ok()? { return None }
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
    let mut file = fs::File::create_new(path(b.lead, b.attempt, b.round, ids[last])?)?;
    file.write_all(&serde_json::to_vec(&ids)?)?;
    let mut text = String::new();
    for (_, words) in b.messages { text.push_str(&words); text.push('\n'); }
    Ok(format!("{text}This batch includes earlier pickups. If answering it, set \"followups\" to \"{}:{}:{}:{ticket}\" in your final answer.\nRECEIVED\n", b.lead, b.attempt, b.round))
}

pub(crate) fn command(ticket: &str) -> io::Result<()> {
    io::stdout().write_all(pickup(ticket)?.as_bytes())
}

pub(crate) fn acknowledged(lead: u64, attempt: u32, round: u32, receipt: Option<&str>) -> Option<Vec<u64>> {
    let prefix = format!("{lead}:{attempt}:{round}:");
    let ticket = receipt?.strip_prefix(&prefix)?.parse().ok()?;
    let data = fs::read(path(lead, attempt, round, ticket).ok()?).ok()?;
    let ids: Vec<u64> = serde_json::from_slice(&data).ok()?;
    (ids.last() == Some(&ticket)).then_some(ids)
}
