//! Live turn identity, drafts (chat previews and slot panels), panel schema/wire
//! encoding, and queued follow-up pickup. Shared by the agent runner, MCP tools,
//! hooks, strip requests and CLI commands without pulling in engine execution.

use std::io;

pub(crate) mod draft;
pub(crate) mod followups;
pub(crate) mod panel;

/// Which round of a request a run is and its model ("thinking <model>", "turn <model>"):
/// tools/journal.py records it with each prediction, so each is scored by who made it.
pub(crate) const ROUND_ENV: &str = "WOW_COMPANION_ROUND";

/// The inherited identity is valid only for the current, uninterrupted player turn.
pub(crate) fn live_turn() -> io::Result<(crate::ledger::Book, String, u64, u32)> {
    if !std::env::var(ROUND_ENV).is_ok_and(|s| s.starts_with("turn ")) {
        return Err(io::Error::other("Requires the running launch of a live turn"))
    }
    leading_launch()
}

/// The caller's launch, while it leads its conversation: any round of it (a
/// thinking round is its job's as much as its turn is).
pub(crate) fn leading_launch() -> io::Result<(crate::ledger::Book, String, u64, u32)> {
    let denied = || io::Error::other("Requires the running launch of a live turn");
    let slot = std::env::var(wow_companion_settings::AGENT_SLOT).map_err(|_| denied())?;
    let owner = std::env::var(draft::LAUNCH).map_err(|_| denied())?;
    let book = crate::ledger::on_disk()?;
    let (lead, attempt) = book.leader(&slot).ok_or_else(denied)?;
    if owner != draft::launch(&slot, lead, attempt) { return Err(denied()) }
    Ok((book, slot, lead, attempt))
}
