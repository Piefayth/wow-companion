//! Portable scene, text and software renderer. Only the lua feature embeds a native VM.
//! Supply fonts and images as bytes. All positions are bottom-left UI coordinates.

#[cfg(test)]
#[macro_use]
extern crate wowsim_harness;
#[cfg(test)]
extern crate self as wowsim_core;

#[cfg(feature = "lua")]
mod alloc;
#[cfg(feature = "lua")]
mod api;
#[cfg(feature = "lua")]
pub mod arena;
pub mod assets;
#[cfg(feature = "lua")]
pub mod boot;
#[cfg(feature = "lua")]
mod cbor;
#[cfg(feature = "lua")]
mod host;
#[cfg(feature = "lua")]
pub mod inspect;
#[cfg(feature = "lua")]
pub mod installation;
mod layout;
#[cfg(feature = "lua")]
pub use wowsim_lua as lua_ffi;
#[cfg(feature = "lua")]
pub mod pack;
pub mod record;
pub mod render;
pub mod text;
pub mod tree;
#[cfg(feature = "lua")]
pub mod vm;
#[cfg(feature = "lua")]
pub mod offline;
