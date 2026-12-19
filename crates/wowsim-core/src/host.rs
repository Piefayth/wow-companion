//! Rust-side host state owned by a `Simulator` at a fixed address for `lua_Alloc` and C callbacks.
//!
//! Kept in its own bottom-layer module so `api`, `vm`, and `boot` form a strict acyclic DAG.

use crate::{
    arena::Arena,
    assets::Assets,
    lua_ffi::{self as ffi, lua_State},
    tree::Tree,
};
use std::{
    collections::{BTreeMap, HashMap},
    ffi::c_void,
    fs::File,
    path::PathBuf,
    ptr,
    rc::Rc,
    time::Instant,
};

#[derive(Default, Clone)]
pub struct Toc {
    pub required: Vec<String>,
    pub optional: Vec<String>,
    pub files: Vec<String>,
    pub metadata: BTreeMap<String, String>,
}

#[derive(Clone)]
pub(crate) struct Addon {
    pub dir: PathBuf,
    pub toc: Toc,
    /// Its SavedVariables file, run as the game does: after its files, before its ADDON_LOADED.
    pub saved: Option<Vec<u8>>,
}

#[derive(Default, Clone)]
pub(crate) struct AllocTrace {
    pub run: u32,
    pub label: Option<String>,
    /// (run, label, stack) -> (net bytes, allocator calls)
    pub sites: HashMap<(u32, String, String), (i64, u64)>,
}

pub(crate) struct Host {
    pub arena: Arena,
    pub tree: Tree,
    pub assets: Rc<Assets>,
    pub start: Instant,
    pub addons: Rc<BTreeMap<String, Addon>>,
    pub alloc_trace: AllocTrace,
    /// Append-only coverage evidence state (only populated when `WC_COVERAGE` is set;
    /// external to the VM and intentionally not rewound on restore).
    pub coverage_chunks: Option<PathBuf>,
    pub coverage_file: Option<File>,
    pub coverage_hits: Option<(PathBuf, Box<[u8]>)>,
}

pub(crate) unsafe extern "C" fn arena_alloc(
    ud: *mut c_void,
    ptr: *mut c_void,
    osize: usize,
    nsize: usize,
) -> *mut c_void {
    // Project directly to the disjoint `arena` field via raw pointer so this never
    // creates `&mut Host` that could alias sibling fields (`tree`, `assets`, etc.).
    unsafe { (*(&raw mut (*ud.cast::<Host>()).arena)).realloc(ptr, osize, nsize) }
}

#[inline]
pub(crate) unsafe fn host_ptr(l: *mut lua_State) -> *mut Host {
    let mut ud = ptr::null_mut();
    unsafe { ffi::lua_getallocf(l, &mut ud) };
    ud.cast()
}
