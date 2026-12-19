//! WoW Companion's orchestrator: cards in `queue.toml` become merged branches through agent runs,
//! checks, reviews and batched merges, each card's progress a pure fold over its own journal.
//!
//! Layers, each using only those above it:
//! `model` (what the player writes) → `machine` (a card's lifecycle) → `schedule` (what starts)
//! → `store` (the directory) → `git`, `agent`, `os`, `prompts` → `exec` (one job)
//! → `runner` (the loop) → `commands` (the player's actions and view) → `serve`, `panel`, `shot`
//! (the board, in a browser and in game) → `stack` (keeping it all running) and `import` (once).
pub mod agent;
pub mod commands;
pub mod exec;
pub mod git;
pub mod import;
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
