//! WoW Companion's orchestrator: cards in `queue.toml` produce code changes, player outputs,
//! and/or player-approved actions — derived from what each run produced — through revisions, votes
//! and effects, each card's progress a pure fold over its own journal.
//!
//! Layers, each using only those above it:
//! `atomic_file` (filename limits and writes) → `model` (what the player writes)
//! → `machine` (revisions, votes, effects) → `schedule` (what starts)
//! → `git` → `store` (the directory and recovery) → `agent`, `os`, `prompts` → `exec` (one job)
//! → `runner` (the loop) → `commands` (the player's actions and view) → `serve`, `panel`, `shot`
//! (the board, in a browser and in game) → `stack` (keeping it all running).

#[cfg(test)]
#[macro_use]
extern crate wc_tickets;

pub mod agent;
mod atomic_file;
pub mod commands;
pub mod exec;
pub mod git;
pub mod machine;
pub mod model;
pub mod os;
pub mod panel;
pub mod prompts;
pub mod runner;
pub mod schedule;
pub mod serve;
pub mod shot;
pub mod stack;
pub mod store;
