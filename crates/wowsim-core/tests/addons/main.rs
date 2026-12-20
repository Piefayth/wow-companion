#![cfg(feature = "lua")]

#[macro_use]
extern crate wowsim_harness;

mod addon_load;
mod arrow;
mod channel_replay;
use wowsim_core::offline as fixtures;
