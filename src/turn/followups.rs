//! The ledger owner commits the pickup before returning the player's words.
use std::{io::{self, Write}, time::Instant};

#[derive(serde::Serialize, serde::Deserialize)]
struct Pickup {
    slot: String,
    lead: u64,
    attempt: u32,
    ticket: u64,
}

const PICKUPS: crate::typed::Service<Pickup> = crate::typed::Service {
    name: "pickups",
    run: |p| crate::ledger::pickup(&p.slot, p.lead, p.attempt, p.ticket).map_err(|e| e.to_string()),
};

pub(crate) fn serve() -> io::Result<()> {
    PICKUPS.serve()
}

pub(crate) fn notice() -> Option<(u64, String)> {
    let (book, slot, lead, attempt) = super::live_turn().ok()?;
    let id = book.ticket(&slot, lead, attempt)?;
    Some((id, format!("The player has a queued follow-up. Call pickup_followups once with ticket \"{id}\". Include the received messages in this answer and return the supplied followups receipt.")))
}

pub(crate) fn pickup(ticket: &str) -> io::Result<String> {
    let (_, slot, lead, attempt) = super::live_turn()?;
    let ticket = ticket.parse::<u64>().map_err(io::Error::other)?;
    let text = PICKUPS.ask(&Pickup { slot, lead, attempt, ticket }, Instant::now() + crate::typed::QUEUE_WAIT)?;
    Ok(format!("{text}This batch includes earlier pickups. If answering it, set \"followups\" to \"{lead}:{attempt}:{ticket}\" in your final answer.\nRECEIVED\n"))
}

pub(crate) fn command(ticket: &str) -> io::Result<()> {
    io::stdout().write_all(pickup(ticket)?.as_bytes())
}
