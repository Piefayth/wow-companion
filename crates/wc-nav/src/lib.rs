//! Standalone walking-map pipeline: CASC geometry extraction, vendored Recast in-process bake,
//! mesh join, ALT bound, addon pack, travel facts, fieldlap, passages, and Lua 5.1 nav test harness.

#[cfg(test)]
#[macro_use]
extern crate wc_tickets;

pub mod bake;
pub mod bound;
pub mod cost;
pub mod env;
pub mod fieldlap;
pub mod gamedata;
pub mod geometry;
pub mod harness;
pub mod mesh;
pub mod pack;
pub mod passages;
pub mod places;
pub mod travel;
pub mod walkedpath;
