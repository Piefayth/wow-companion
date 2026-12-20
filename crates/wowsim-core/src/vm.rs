//! Native Lua 5.1.5 simulator owning a fixed-base virtual-memory arena and Rust host state.

use crate::{
    api,
    arena::{Arena, ArenaSnapshot},
    assets::Assets,
    host::{Addon, AllocTrace, Host, arena_alloc, host_ptr},
    lua_ffi::{self as ffi, Error, LUA_GLOBALSINDEX, LUA_REGISTRYINDEX, Result, lua_State},
    tree::{NodeId, Tree, TreeSnapshot},
};
use serde_json::Value as JsonValue;
use std::{
    collections::BTreeMap,
    ffi::{CStr, CString, c_int, c_void},
    path::Path,
    rc::Rc,
    time::Instant,
};

/// Complete, exact-by-construction snapshot of the Lua 5.1.5 VM arena and all Rust host state.
pub struct Snapshot {
    inputs: crate::record::evidence::Evidence,
    arena: ArenaSnapshot,
    tree: TreeSnapshot,
    addons: Rc<BTreeMap<String, Addon>>,
    alloc_trace: AllocTrace,
}

impl Snapshot {
    pub fn arena_bytes(&self) -> usize {
        self.arena.byte_len()
    }
}

pub trait PushArgs {
    unsafe fn push(self, l: *mut lua_State) -> c_int;
}

impl PushArgs for () {
    unsafe fn push(self, _l: *mut lua_State) -> c_int {
        0
    }
}

impl PushArgs for i32 {
    unsafe fn push(self, l: *mut lua_State) -> c_int {
        unsafe { ffi::lua_pushnumber(l, self as f64) };
        1
    }
}

impl PushArgs for f64 {
    unsafe fn push(self, l: *mut lua_State) -> c_int {
        unsafe { ffi::lua_pushnumber(l, self) };
        1
    }
}

impl PushArgs for bool {
    unsafe fn push(self, l: *mut lua_State) -> c_int {
        unsafe { ffi::lua_pushboolean(l, self as c_int) };
        1
    }
}

impl PushArgs for &str {
    unsafe fn push(self, l: *mut lua_State) -> c_int {
        unsafe { ffi::push_str(l, self) };
        1
    }
}

impl PushArgs for (bool, bool) {
    unsafe fn push(self, l: *mut lua_State) -> c_int {
        unsafe {
            ffi::lua_pushboolean(l, self.0 as c_int);
            ffi::lua_pushboolean(l, self.1 as c_int);
        }
        2
    }
}

impl PushArgs for (NodeId, &str) {
    unsafe fn push(self, l: *mut lua_State) -> c_int {
        unsafe {
            api::push_node(l, self.0);
            ffi::push_str(l, self.1);
        }
        2
    }
}

impl PushArgs for (NodeId, &str, bool) {
    unsafe fn push(self, l: *mut lua_State) -> c_int {
        unsafe {
            api::push_node(l, self.0);
            ffi::push_str(l, self.1);
            ffi::lua_pushboolean(l, self.2 as c_int);
        }
        3
    }
}

impl PushArgs for (Option<NodeId>, &str, &str, i32) {
    unsafe fn push(self, l: *mut lua_State) -> c_int {
        unsafe {
            api::push_opt_node(l, self.0);
            ffi::push_str(l, self.1);
            ffi::push_str(l, self.2);
            ffi::lua_pushnumber(l, self.3 as f64);
        }
        4
    }
}

impl PushArgs for (String, &str) {
    unsafe fn push(self, l: *mut lua_State) -> c_int {
        unsafe {
            ffi::push_str(l, &self.0);
            ffi::push_str(l, self.1);
        }
        2
    }
}

pub struct Simulator {
    l: *mut lua_State,
    /// Sole owner of `Host` (allocated via `Box::into_raw`, freed in `Drop` after
    /// `lua_close`). Owned as a raw pointer rather than `Box<Host>` so Lua callbacks
    /// projecting disjoint fields via `host_ptr(l)` never alias a live `Box` reference.
    host: *mut Host,
}
impl Drop for Simulator {
    fn drop(&mut self) {
        // Flush any recorded line-coverage bitmap and close the Lua state before freeing
        // `self.host` (which releases both the arena and the bitmap).
        unsafe {
            ffi::wowsim_coverage_set(self.l, std::ptr::null_mut(), 0);
            if let Some((path, seen)) = (*(&raw mut (*self.host).coverage_hits)).take() {
                let mut bytes = Vec::new();
                for (id, &hit) in seen.iter().enumerate().skip(1) {
                    if hit != 0 {
                        bytes.extend_from_slice(&(id as u32).to_le_bytes());
                    }
                }
                if !bytes.is_empty()
                    && let Ok(mut file) = std::fs::File::options().create(true).append(true).open(path)
                {
                    let _ = std::io::Write::write_all(&mut file, &bytes);
                }
            }
            ffi::lua_close(self.l);
            drop(Box::from_raw(self.host));
        }
    }
}

unsafe fn open_lib(l: *mut lua_State, name: &CStr, open: ffi::lua_CFunction) -> Result<()> {
    unsafe {
        ffi::lua_pushcfunction(l, open);
        ffi::lua_pushstring(l, name.as_ptr());
        ffi::pcall(l, 1, 0)
    }
}

unsafe extern "C-unwind" fn player_position(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let (map, x, y) = (*(&raw const (*host_ptr(l)).tree)).world.position;
            ffi::lua_pushnumber(l, map as f64);
            ffi::lua_pushnumber(l, x);
            ffi::lua_pushnumber(l, y);
            Ok(3)
        })
    }
}

unsafe extern "C-unwind" fn wowsim_wall_ms(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let ms = (*(&raw const (*host_ptr(l)).start)).elapsed().as_secs_f64() * 1000.;
            ffi::lua_pushnumber(l, ms);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn in_combat_lockdown(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let combat = (*(&raw const (*host_ptr(l)).tree)).world.combat;
            ffi::lua_pushboolean(l, combat as c_int);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn is_hardware_event(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let hw = (*(&raw const (*host_ptr(l)).tree)).world.hardware;
            ffi::lua_pushboolean(l, hw as c_int);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn get_cursor_position(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let (x, y) = {
                let t = &*(&raw const (*host_ptr(l)).tree);
                (
                    (t.world.cursor[0] / t.pixel_ratio) as f64,
                    (t.world.cursor[1] / t.pixel_ratio) as f64,
                )
            };
            ffi::lua_pushnumber(l, x);
            ffi::lua_pushnumber(l, y);
            Ok(2)
        })
    }
}

unsafe extern "C-unwind" fn get_mouse_focus(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let hover = (*(&raw const (*host_ptr(l)).tree)).world.hover;
            api::push_opt_node(l, hover);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn get_physical_screen_size(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let [w, h] = {
                let t = &*(&raw const (*host_ptr(l)).tree);
                t[t.root()].spec().size
            };
            ffi::lua_pushnumber(l, w as f64);
            ffi::lua_pushnumber(l, h as f64);
            Ok(2)
        })
    }
}

unsafe extern "C-unwind" fn bit_op(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let op = ffi::lua_tointeger(l, ffi::lua_upvalueindex(1));
            let top = ffi::lua_gettop(l);
            let n = ffi::arg_i64(l, 1)? as u32;
            let shift = if top >= 2 {
                ffi::arg_i64(l, 2)? as u32
            } else {
                0
            };
            let res: u32 = match op {
                0 => {
                    let mut acc = n;
                    for i in 2..=top {
                        acc &= ffi::arg_i64(l, i)? as u32;
                    }
                    acc
                }
                1 => {
                    let mut acc = n;
                    for i in 2..=top {
                        acc |= ffi::arg_i64(l, i)? as u32;
                    }
                    acc
                }
                2 => {
                    let mut acc = n;
                    for i in 2..=top {
                        acc ^= ffi::arg_i64(l, i)? as u32;
                    }
                    acc
                }
                3 => !n,
                4 => n.wrapping_shl(shift),
                5 => n.wrapping_shr(shift),
                _ => (n as i32).wrapping_shr(shift) as u32,
            };
            ffi::lua_pushnumber(l, res as f64);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn encode_base64(l: *mut lua_State) -> c_int {
    use base64::{Engine, engine::general_purpose::STANDARD};
    unsafe {
        ffi::callback(l, |l| {
            let bytes = ffi::arg_bytes(l, 1)?;
            let encoded = STANDARD.encode(&bytes);
            ffi::push_str(l, &encoded);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn decode_base64(l: *mut lua_State) -> c_int {
    use base64::{Engine, engine::general_purpose::STANDARD};
    unsafe {
        ffi::callback(l, |l| {
            let bytes = ffi::arg_bytes(l, 1)?;
            let decoded = STANDARD.decode(&bytes).map_err(|e| e.to_string())?;
            ffi::push_bytes(l, &decoded);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn compress_op(l: *mut lua_State) -> c_int {
    use flate2::{Compression, read::*};
    use std::io::Read;
    unsafe {
        ffi::callback(l, |l| {
            let encode = ffi::lua_toboolean(l, ffi::lua_upvalueindex(1)) != 0;
            let input = ffi::arg_bytes(l, 1)?;
            let kind = ffi::arg_i32(l, 2)? as u8;
            let bytes = &input[..];
            let c = Compression::fast();
            let mut reader: Box<dyn Read> = match (encode, kind) {
                (true, 0) => Box::new(DeflateEncoder::new(bytes, c)),
                (true, 1) => Box::new(ZlibEncoder::new(bytes, c)),
                (true, 2) => Box::new(GzEncoder::new(bytes, c)),
                (false, 0) => Box::new(DeflateDecoder::new(bytes)),
                (false, 1) => Box::new(ZlibDecoder::new(bytes)),
                (false, 2) => Box::new(GzDecoder::new(bytes)),
                _ => return Err("unknown compression".into()),
            };
            let mut out = Vec::new();
            reader.read_to_end(&mut out).map_err(|e| e.to_string())?;
            ffi::push_bytes(l, &out);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn get_atlas_info(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let k = ffi::arg_string(l, 1)?;
            let Some(atlas) = (*(&raw const (*host_ptr(l)).assets)).atlas(&k) else {
                ffi::lua_pushnil(l);
                return Ok(1);
            };
            ffi::lua_createtable(l, 0, 9);
            for (field, value) in [
                (c"file", atlas.file as f64),
                (c"width", atlas.width.into()),
                (c"height", atlas.height.into()),
                (c"leftTexCoord", atlas.left_tex_coord.into()),
                (c"rightTexCoord", atlas.right_tex_coord.into()),
                (c"topTexCoord", atlas.top_tex_coord.into()),
                (c"bottomTexCoord", atlas.bottom_tex_coord.into()),
            ] {
                ffi::lua_pushnumber(l, value);
                ffi::lua_setfield(l, -2, field.as_ptr());
            }
            for (field, value) in [
                (c"tilesHorizontally", atlas.tiles_horizontally),
                (c"tilesVertically", atlas.tiles_vertically),
            ] {
                ffi::lua_pushboolean(l, value.into());
                ffi::lua_setfield(l, -2, field.as_ptr());
            }
            Ok(1)
        })
    }
}

unsafe fn install_encoding(l: *mut lua_State) -> Result<()> {
    unsafe {
        ffi::lua_newtable(l);
        ffi::set_field_cfunc(l, -1, c"SerializeCBOR", crate::cbor::serialize);
        ffi::set_field_cfunc(l, -1, c"DeserializeCBOR", crate::cbor::deserialize);
        ffi::set_field_cfunc(l, -1, c"EncodeBase64", encode_base64);
        ffi::set_field_cfunc(l, -1, c"DecodeBase64", decode_base64);
        for (name, encode) in [(c"CompressString", 1), (c"DecompressString", 0)] {
            ffi::lua_pushboolean(l, encode);
            ffi::lua_pushcclosure(l, compress_op, 1);
            ffi::lua_setfield(l, -2, name.as_ptr());
        }
        ffi::lua_setfield(l, LUA_GLOBALSINDEX, c"C_EncodingUtil".as_ptr());
        Ok(())
    }
}

impl Simulator {
    /// Only run trusted local addon code. The Lua 5.1 debug library exposes VM internals.
    pub(crate) fn runtime(tree: Tree, assets: Assets) -> Result<Self> {
        let host = Box::into_raw(Box::new(Host {
            arena: Arena::new(),
            tree,
            assets: Rc::new(assets),
            start: Instant::now(),
            addons: Rc::default(),
            alloc_trace: AllocTrace::default(),
            coverage_chunks: None,
            coverage_file: None,
            coverage_hits: None,
        }));
        let l = unsafe { ffi::lua_newstate(arena_alloc, host.cast::<c_void>()) };
        if l.is_null() {
            unsafe { drop(Box::from_raw(host)) };
            return Err(Error("lua_newstate failed".into()));
        }
        let sim = Self { l, host };
        if crate::record::active() {
            unsafe { ffi::wowsim_record(l) };
        }
        unsafe {
            ffi::protect(l, |l| {
                open_lib(l, c"", ffi::luaopen_base)?;
                open_lib(l, c"table", ffi::luaopen_table)?;
                open_lib(l, c"math", ffi::luaopen_math)?;
                open_lib(l, c"string", ffi::luaopen_string)?;
                open_lib(l, c"debug", ffi::luaopen_debug)?;
                open_lib(l, c"os", ffi::luaopen_os)?;
                ffi::init_traceback(l);
                crate::alloc::install(l);

                ffi::set_field_cfunc(l, LUA_GLOBALSINDEX, c"WOWSIM_WALL_MS", wowsim_wall_ms);
                ffi::load_host_chunk(
                    l,
                    b"debug.counter() local instr = debug.instructions function debugprofilestop() return instr() / 131072 end",
                    "@clock.lua",
                )?;
                ffi::pcall(l, 0, 0)?;
                install_encoding(l)?;
                ffi::load_host_chunk(l, include_bytes!("settle.lua"), "@settle.lua")?;
                ffi::pcall(l, 0, 1)?;
                ffi::lua_setfield(l, LUA_REGISTRYINDEX, c"settle".as_ptr());
                Ok(())
            })?;
        }
        Ok(sim)
    }

    pub fn new(tree: Tree, assets: Assets, items: &[JsonValue]) -> Result<Self> {
        let sim = Self::runtime(tree, assets)?;
        let l = sim.l;
        unsafe {
            ffi::protect(l, |l| {
                // Expose only os.date; remove os, dofile, loadfile, loadlib.
                ffi::lua_getfield(l, LUA_GLOBALSINDEX, c"os".as_ptr());
                ffi::lua_getfield(l, -1, c"date".as_ptr());
                ffi::lua_setfield(l, LUA_GLOBALSINDEX, c"date".as_ptr());
                ffi::lua_pop(l, 1);
                for name in [c"os", c"dofile", c"loadfile", c"loadlib"] {
                    ffi::lua_pushnil(l);
                    ffi::lua_setfield(l, LUA_GLOBALSINDEX, name.as_ptr());
                }

                ffi::set_field_cfunc(l, LUA_GLOBALSINDEX, c"PlayerPosition", player_position);
                ffi::set_field_cfunc(l, LUA_GLOBALSINDEX, c"InCombatLockdown", in_combat_lockdown);
                ffi::set_field_cfunc(l, LUA_GLOBALSINDEX, c"IsHardwareEvent", is_hardware_event);
                ffi::set_field_cfunc(l, LUA_GLOBALSINDEX, c"GetCursorPosition", get_cursor_position);
                ffi::set_field_cfunc(l, LUA_GLOBALSINDEX, c"GetMouseFocus", get_mouse_focus);
                ffi::set_field_cfunc(
                    l,
                    LUA_GLOBALSINDEX,
                    c"GetPhysicalScreenSize",
                    get_physical_screen_size,
                );

                // bit library.
                ffi::lua_createtable(l, 0, 7);
                for (name, op) in [
                    (c"band", 0),
                    (c"bor", 1),
                    (c"bxor", 2),
                    (c"bnot", 3),
                    (c"lshift", 4),
                    (c"rshift", 5),
                    (c"arshift", 6),
                ] {
                    ffi::lua_pushinteger(l, op);
                    ffi::lua_pushcclosure(l, bit_op, 1);
                    ffi::lua_setfield(l, -2, name.as_ptr());
                }
                ffi::lua_setfield(l, LUA_GLOBALSINDEX, c"bit".as_ptr());

                // Install the combat model on the widget methods before creating Blizzard frames.
                ffi::load_host_chunk(l, include_bytes!("security.lua"), "@security.lua")?;
                ffi::lua_setfield(l, LUA_GLOBALSINDEX, c"SIM_INSTALL_SECURITY".as_ptr());
                ffi::load_host_chunk(l, include_bytes!("widgets.lua"), "@widgets.lua")?;
                api::install(l);
                ffi::load_host_chunk(l, include_bytes!("secure.lua"), "@secure.lua")?;
                ffi::lua_pushcfunction(l, api::protected_frames);
                ffi::lua_pushcfunction(l, api::all_frames);
                ffi::pcall(l, 4, 1)?;
                ffi::lua_getfield(l, -1, c"event".as_ptr());
                ffi::lua_setfield(l, LUA_GLOBALSINDEX, c"FIRE".as_ptr());
                ffi::lua_getfield(l, -1, c"trigger".as_ptr());
                ffi::lua_setfield(l, LUA_GLOBALSINDEX, c"TRIGGER".as_ptr());
                ffi::lua_setfield(l, LUA_REGISTRYINDEX, c"dispatch".as_ptr());

                // world.lua(maps)
                ffi::load_host_chunk(l, include_bytes!("world.lua"), "@world.lua")?;
                ffi::lua_newtable(l);
                for (&id, m) in &(*(&raw const (*host_ptr(l)).tree)).world.maps {
                    ffi::lua_createtable(l, 0, 11);
                    ffi::lua_pushnumber(l, id as f64);
                    ffi::lua_setfield(l, -2, c"mapID".as_ptr());
                    ffi::lua_pushnumber(l, m.kind as f64);
                    ffi::lua_setfield(l, -2, c"mapType".as_ptr());
                    ffi::push_str(l, &m.name);
                    ffi::lua_setfield(l, -2, c"name".as_ptr());
                    ffi::lua_pushnumber(l, m.parent as f64);
                    ffi::lua_setfield(l, -2, c"parentMapID".as_ptr());
                    if let Some((instance, bounds)) = m.bounds {
                        ffi::lua_pushnumber(l, instance as f64);
                        ffi::lua_setfield(l, -2, c"instance".as_ptr());
                        for (k, v) in [c"left", c"right", c"bottom", c"top"]
                            .into_iter()
                            .zip(bounds)
                        {
                            ffi::lua_pushnumber(l, v as f64);
                            ffi::lua_setfield(l, -2, k.as_ptr());
                        }
                        // the client's world size is a float difference of its float bounds
                        let [left, right, bottom, top] = bounds;
                        for (k, v) in [(c"width", left - right), (c"height", top - bottom)] {
                            ffi::lua_pushnumber(l, v as f64);
                            ffi::lua_setfield(l, -2, k.as_ptr());
                        }
                    }
                    ffi::lua_pushnumber(l, id as f64);
                    ffi::lua_insert(l, -2);
                    ffi::lua_rawset(l, -3);
                }
                ffi::pcall(l, 1, 0)?;

                // inventory.lua(items)
                ffi::load_host_chunk(l, include_bytes!("inventory.lua"), "@inventory.lua")?;
                ffi::lua_createtable(l, items.len() as c_int, 0);
                for (idx, item) in items.iter().enumerate() {
                    ffi::push_json(l, item);
                    ffi::lua_rawseti(l, -2, (idx + 1) as c_int);
                }
                ffi::pcall(l, 1, 0)?;

                // menu.lua
                ffi::load_host_chunk(l, include_bytes!("menu.lua"), "@menu.lua")?;
                ffi::pcall(l, 0, 0)?;

                // Guard the world APIs once all stand-ins exist. Boot takes the taint snapshot.
                ffi::lua_getfield(l, LUA_REGISTRYINDEX, c"dispatch".as_ptr());
                ffi::lua_getfield(l, -1, c"guard".as_ptr());
                ffi::pcall(l, 0, 0)?;
                ffi::lua_pop(l, 1);

                // C_Texture.GetAtlasInfo
                ffi::lua_getfield(l, LUA_GLOBALSINDEX, c"C_Texture".as_ptr());
                ffi::set_field_cfunc(l, -1, c"GetAtlasInfo", get_atlas_info);
                ffi::lua_pop(l, 1);

                Ok(())
            })?;
            debug_assert_eq!(ffi::lua_gettop(l), 0);
        }
        Ok(sim)
    }

    pub fn raw_state(&self) -> *mut lua_State {
        self.l
    }

    pub(crate) fn host_ptr(&self) -> *mut Host {
        self.host
    }

    pub fn tree(&self) -> &Tree {
        unsafe { &*(&raw const (*self.host).tree) }
    }

    pub fn tree_mut(&mut self) -> &mut Tree {
        unsafe { &mut *(&raw mut (*self.host).tree) }
    }

    pub fn assets(&self) -> &Assets {
        unsafe { &*(&raw const (*self.host).assets) }
    }

    pub fn assets_rc(&self) -> Rc<Assets> {
        unsafe { (*(&raw const (*self.host).assets)).clone() }
    }

    pub fn arena_bytes(&self) -> (usize, usize) {
        unsafe {
            let arena = &*(&raw const (*self.host).arena);
            (arena.active_bytes(), arena.committed_bytes())
        }
    }

    /// Capture an exact byte-for-byte snapshot of the Lua arena and all Rust host state.
    pub fn snapshot(&self) -> Snapshot {
        // Exhaustiveness guard: any new field on `Host` must be snapshotted/restored or
        // explicitly classified here as immutable or external to the VM.
        let _exhaustive = |h: &Host| {
            let Host {
                arena: _,
                tree: _,
                assets: _,
                start: _,
                addons: _,
                alloc_trace: _,
                coverage_chunks: _,
                coverage_file: _,
                coverage_hits: _,
            } = h;
        };
        unsafe {
            Snapshot {
                inputs: crate::record::snapshot(),
                arena: (*(&raw const (*self.host).arena)).snapshot(),
                tree: (*(&raw const (*self.host).tree)).snapshot(),
                addons: (*(&raw const (*self.host).addons)).clone(),
                alloc_trace: (*(&raw const (*self.host).alloc_trace)).clone(),
            }
        }
    }

    /// Restore the Lua arena and all Rust host state byte-for-byte to `snap`.
    pub fn restore(&mut self, snap: &Snapshot) {
        crate::record::inherit(&snap.inputs);
        unsafe {
            (*(&raw mut (*self.host).arena)).restore(&snap.arena);
            (*(&raw mut (*self.host).tree)).restore(&snap.tree);
            *(&raw mut (*self.host).addons) = snap.addons.clone();
            *(&raw mut (*self.host).alloc_trace) = snap.alloc_trace.clone();
            if let Some((_, ref mut seen)) = *(&raw mut (*self.host).coverage_hits) {
                ffi::wowsim_coverage_set(self.l, seen.as_mut_ptr(), seen.len().saturating_sub(1) as u32);
            }
        }
    }

    pub fn exec(&mut self, code: &str) -> Result<()> {
        self.exec_named(code, "@chunk")
    }

    pub fn exec_named(&mut self, code: &str, name: &str) -> Result<()> {
        unsafe {
            ffi::protect(self.l, |l| {
                ffi::load_chunk(l, code.as_bytes(), name)?;
                ffi::pcall(l, 0, 0)
            })
        }
    }

    /// Load and run a chunk marked as simulator/host code (excluded from addon instruction counts).
    pub fn exec_host(&mut self, code: &str, name: &str) -> Result<()> {
        unsafe {
            ffi::protect(self.l, |l| {
                ffi::load_host_chunk(l, code.as_bytes(), name)?;
                ffi::pcall(l, 0, 0)
            })
        }
    }

    pub fn exec_file(&mut self, path: &Path) -> Result<()> {
        let name = format!("@{}", path.display());
        self.exec_file_named(path, &name)
    }

    pub fn exec_file_named(&mut self, path: &Path, name: &str) -> Result<()> {
        self.call_file(path, name, ())
    }

    pub fn call_file(&mut self, path: &Path, name: &str, args: impl PushArgs) -> Result<()> {
        let bytes = crate::record::lua(path, name)?;
        let bytes = bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&bytes);
        unsafe {
            ffi::protect(self.l, |l| {
                ffi::load_chunk(l, bytes, name)?;
                let count = args.push(l);
                ffi::pcall(l, count, 0)
            })
        }
    }

    pub fn call_chunk_json(&mut self, code: &str, name: &str, arg: &JsonValue) -> Result<()> {
        unsafe {
            ffi::protect(self.l, |l| {
                ffi::load_chunk(l, code.as_bytes(), name)?;
                ffi::push_json(l, arg);
                ffi::pcall(l, 1, 0)
            })
        }
    }

    pub fn call_host_chunk_json(&mut self, code: &str, name: &str, arg: &JsonValue) -> Result<()> {
        unsafe {
            ffi::protect(self.l, |l| {
                ffi::load_host_chunk(l, code.as_bytes(), name)?;
                ffi::push_json(l, arg);
                ffi::pcall(l, 1, 0)
            })
        }
    }

    pub fn eval_json(
        &mut self,
        code: &str,
        name: &str,
        args: &JsonValue,
    ) -> Result<JsonValue> {
        unsafe {
            ffi::protect(self.l, |l| {
                ffi::load_chunk(l, code.as_bytes(), name)?;
                ffi::push_json(l, args);
                ffi::pcall(l, 1, 1)?;
                ffi::to_json(l, -1)
            })
        }
    }

    pub fn call_global_noargs(&mut self, name: &str) -> Result<()> {
        let cname = CString::new(name).map_err(|_| Error("invalid global name".into()))?;
        unsafe {
            ffi::protect(self.l, |l| {
                ffi::lua_getfield(l, LUA_GLOBALSINDEX, cname.as_ptr());
                ffi::pcall(l, 0, 0)
            })
        }
    }

    pub fn call_global_str(&mut self, name: &str, arg: &str) -> Result<()> {
        let cname = CString::new(name).map_err(|_| Error("invalid global name".into()))?;
        unsafe {
            ffi::protect(self.l, |l| {
                ffi::lua_getfield(l, LUA_GLOBALSINDEX, cname.as_ptr());
                ffi::push_str(l, arg);
                ffi::pcall(l, 1, 0)
            })
        }
    }

    pub fn call_global_str2(&mut self, name: &str, a: &str, b: &str) -> Result<()> {
        let cname = CString::new(name).map_err(|_| Error("invalid global name".into()))?;
        unsafe {
            ffi::protect(self.l, |l| {
                ffi::lua_getfield(l, LUA_GLOBALSINDEX, cname.as_ptr());
                ffi::push_str(l, a);
                ffi::push_str(l, b);
                ffi::pcall(l, 2, 0)
            })
        }
    }

    pub fn call_global_bool(&mut self, name: &str, arg: bool) -> Result<()> {
        let cname = CString::new(name).map_err(|_| Error("invalid global name".into()))?;
        unsafe {
            ffi::protect(self.l, |l| {
                ffi::lua_getfield(l, LUA_GLOBALSINDEX, cname.as_ptr());
                ffi::lua_pushboolean(l, arg as c_int);
                ffi::pcall(l, 1, 0)
            })
        }
    }

    pub fn call_global_bool3(&mut self, name: &str, a: bool, b: bool, c: bool) -> Result<()> {
        let cname = CString::new(name).map_err(|_| Error("invalid global name".into()))?;
        unsafe {
            ffi::protect(self.l, |l| {
                ffi::lua_getfield(l, LUA_GLOBALSINDEX, cname.as_ptr());
                ffi::lua_pushboolean(l, a as c_int);
                ffi::lua_pushboolean(l, b as c_int);
                ffi::lua_pushboolean(l, c as c_int);
                ffi::pcall(l, 3, 0)
            })
        }
    }

    pub fn call_global_str_opt_u64(
        &mut self,
        name: &str,
        s: &str,
        arg: Option<u64>,
    ) -> Result<()> {
        let cname = CString::new(name).map_err(|_| Error("invalid global name".into()))?;
        unsafe {
            ffi::protect(self.l, |l| {
                ffi::lua_getfield(l, LUA_GLOBALSINDEX, cname.as_ptr());
                ffi::push_str(l, s);
                match arg {
                    Some(n) => ffi::lua_pushnumber(l, n as f64),
                    None => ffi::lua_pushnil(l),
                }
                ffi::pcall(l, 2, 0)
            })
        }
    }

    pub fn global_node(&self, name: &str) -> Result<NodeId> {
        let cname = CString::new(name).map_err(|_| Error("invalid global name".into()))?;
        unsafe {
            ffi::protect(self.l, |l| {
                ffi::lua_getfield(l, LUA_GLOBALSINDEX, cname.as_ptr());
                api::arg_node(l, -1).map_err(Error)
            })
        }
    }

    fn dispatch(&mut self, name: &CStr, args: impl PushArgs) -> Result<()> {
        unsafe {
            ffi::protect(self.l, |l| {
                ffi::lua_getfield(l, LUA_REGISTRYINDEX, c"dispatch".as_ptr());
                ffi::lua_getfield(l, -1, name.as_ptr());
                ffi::lua_remove(l, -2);
                let nargs = args.push(l);
                ffi::pcall(l, nargs, 0)
            })
        }
    }

    pub fn event(&mut self, event: &str, args: impl PushArgs) -> Result<()> {
        unsafe {
            ffi::protect(self.l, |l| {
                ffi::lua_getfield(l, LUA_REGISTRYINDEX, c"dispatch".as_ptr());
                ffi::lua_getfield(l, -1, c"event".as_ptr());
                ffi::lua_remove(l, -2);
                ffi::push_str(l, event);
                let nargs = 1 + args.push(l);
                ffi::pcall(l, nargs, 0)
            })
        }
    }

    pub fn tick(&mut self, dt: f64) -> Result<()> {
        self.dispatch(c"tick", dt)?;
        self.tree_mut().solve();
        Ok(())
    }

    pub fn combat(&mut self, active: bool) -> Result<()> {
        self.tree_mut().world.combat = active;
        self.dispatch(c"combat", ())?;
        self.event(
            if active {
                "PLAYER_REGEN_DISABLED"
            } else {
                "PLAYER_REGEN_ENABLED"
            },
            (),
        )
    }

    pub fn pointer(&mut self, x: f32, y: f32) -> Result<Option<NodeId>> {
        let (old, id) = {
            let t = self.tree_mut();
            let id = t.hit(x, y);
            t.world.cursor = [x, y];
            (std::mem::replace(&mut t.world.hover, id), id)
        };
        if old != id {
            if let Some(i) = old {
                self.dispatch(c"trigger", (i, "OnLeave"))?;
            }
            if let Some(i) = id {
                self.dispatch(c"trigger", (i, "OnEnter"))?;
            }
        }
        Ok(id)
    }

    fn hardware(&mut self, name: &CStr, args: impl PushArgs) -> Result<()> {
        self.tree_mut().world.hardware = true;
        let result = self.dispatch(name, args);
        self.tree_mut().world.hardware = false;
        result
    }

    pub fn mouse(&mut self, x: f32, y: f32, button: &str, action: &str, delta: i32) -> Result<()> {
        let id = self.pointer(x, y)?;
        self.hardware(c"mouse", (id, action, button, delta))
    }

    pub fn click(&mut self, x: f32, y: f32, button: &str) -> Result<()> {
        self.mouse(x, y, button, "down", 0)?;
        self.mouse(x, y, button, "up", 0)
    }

    pub fn key(&mut self, key: &str, text: &str) -> Result<()> {
        self.hardware(c"keyboard", (key.to_uppercase(), text))
    }

    pub fn pad(&mut self, button: &str, down: bool) -> Result<()> {
        let f = self.global_node(button)?;
        self.hardware(c"click", (f, "LeftButton", down))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::text::Fonts;
    use serde_json::json;

    fn fresh_sim() -> Simulator {
        Simulator::new(Tree::new(0, 0, Fonts::default()), Assets::default(), &[]).unwrap()
    }

    #[test]
    fn atlas_tiling_tracks_the_selected_member() {
        let mut art = Assets::default();
        art.load_atlases(br#"{"banner":{"file":1,"width":16,"height":8,
            "leftTexCoord":0,"rightTexCoord":1,"topTexCoord":0,"bottomTexCoord":1,
            "tilesHorizontally":true,"tilesVertically":false}}"#).unwrap();
        let mut sim = Simulator::new(Tree::new(0, 0, Fonts::default()), art, &[]).unwrap();
        sim.exec("T = UIParent:CreateTexture() T:SetAtlas('banner', false)").unwrap();
        let id = sim.global_node("T").unwrap();
        assert_eq!(sim.tree()[id].paint.tile, [true, false]);
        sim.exec("T:SetTexture('strip', 'CLAMP', 'REPEAT')").unwrap();
        assert_eq!(sim.tree()[id].paint.tile, [false, true]);
        sim.exec("T:SetAtlas(nil)").unwrap();
        assert_eq!(sim.tree()[id].paint.tile, [false; 2]);
    }

    // What a workload allocates after a collection, with collection stopped, in a
    // VM that first made calls `deep` deep, a concatenation `long` characters
    // long, `strings` strings and `objects` tables, all dropped.
    fn grown(deep: u32, long: u32, strings: u32, objects: u32) -> f64 {
        let mut sim = fresh_sim();
        sim.call_chunk_json(
            r#"
            function deep(n) local a, b, c, d, e, f, g, h if n > 0 then return 1 + deep(n - 1) end return 0 end
            local args = ...
            deep(args[1])
            local s = string.rep("x", args[2]) .. "y"
            for i = 1, args[3] do s = "s" .. i end
            for i = 1, args[4] do s = {} end
            collectgarbage("collect")
            collectgarbage("stop")
            "#,
            "@setup",
            &json!([deep, long, strings, objects]),
        )
        .unwrap();
        sim.eval_json(
            r#"
            local was = collectgarbage("count")
            deep(200)
            local s = string.rep("z", 300) .. "y"
            for i = 1, 5000 do s = "t" .. i end
            return (collectgarbage("count") - was) * 1024
            "#,
            "@measure",
            &JsonValue::Null,
        )
        .unwrap()
        .as_f64()
        .unwrap()
    }

    #[test]
    fn what_a_workload_allocates_does_not_depend_on_what_ran_before() {
        let fresh = grown(0, 0, 0, 0);
        for (deep, long, strings, objects) in [
            (50, 0, 0, 0),
            (2000, 0, 0, 0),
            (0, 200, 0, 0),
            (0, 5000, 0, 0),
            (0, 0, 100_000, 0),
            (0, 0, 0, 1000),
        ] {
            assert_eq!(
                grown(deep, long, strings, objects),
                fresh,
                "after calls {deep} deep, a concatenation {long} long, {strings} strings, {objects} tables"
            );
        }
    }

    // What a cache keyed by tables grows by at each key put in, when `gap(i)`
    // other tables are made before the i-th key: where the keys hash differs;
    // the keys put in and taken out do not.
    fn cache(gap: &str) -> String {
        let mut sim = fresh_sim();
        sim.eval_json(
            &format!(
                r#"
                local function gap(i) return {gap} end
                collectgarbage("stop")
                local kept, steps, n = {{}}, {{}}, 0
                for round = 1, 300 do
                    local last
                    for _ = 1, round * 5 % 7 + 1 do
                        n = n + 1
                        for _ = 1, gap(n) do local _ = {{}} end
                        local key = {{}}
                        local was = collectgarbage("count")
                        kept[key] = round
                        steps[#steps + 1] = collectgarbage("count") - was
                        last = key
                    end
                    for key in pairs(kept) do
                        if key ~= last then kept[key] = nil end
                    end
                end
                return table.concat(steps, " ")
                "#
            ),
            "@cache",
            &JsonValue::Null,
        )
        .unwrap()
        .as_str()
        .unwrap()
        .to_owned()
    }

    #[test]
    fn a_table_grows_by_the_keys_put_in_not_where_they_hash() {
        let none = cache("0");
        for gap in ["1", "i % 3", "i * 7 % 5", "i % 11 == 0 and 4 or 0"] {
            assert_eq!(cache(gap), none, "{gap} tables between keys");
        }
    }

    // `next` visits a table's keys in the order they were placed: a removed key is left out, and growing (a resize)
    // keeps the order, whatever the keys are and wherever they hash.
    #[test]
    fn next_visits_keys_in_the_order_they_were_placed() {
        let mut sim = fresh_sim();
        sim.exec(
            r#"
            local t, want = {}, {}
            for i = 1, 300 do
                local k = i % 3 == 0 and {} or i % 3 == 1 and ("k" .. i) or (i + 0.5)
                t[k] = true
                want[#want + 1] = k
                if i % 7 == 0 then t[want[#want - 3]] = nil table.remove(want, #want - 3) end
            end
            -- (clearing a field while traversing, as Lua allows)
            local seen = {}
            for k in pairs(t) do
                seen[#seen + 1] = k
                t[k] = nil
            end
            assert(#seen == #want, #seen .. " visited, " .. #want .. " held")
            for i = 1, #want do assert(seen[i] == want[i], "key " .. i .. " out of order") end
            assert(next(t) == nil)
            "#,
        )
        .unwrap();
    }

    // What putting ten keys into a table allocates, after it held 64 keys,
    // lost all but one, then had `churn` keys put in and taken out.
    fn refill(churn: u32) -> f64 {
        let mut sim = fresh_sim();
        sim.eval_json(
            r#"
            local churn = ...
            local t = {}
            for i = 1, 64 do t["k" .. i] = true end
            for i = 2, 64 do t["k" .. i] = nil end
            for j = 1, churn do t["c" .. j] = true t["c" .. j] = nil end
            local names = {}
            for i = 1, 10 do names[i] = "n" .. i end
            collectgarbage("collect")
            collectgarbage("stop")
            local was = collectgarbage("count")
            for i = 1, 10 do t[names[i]] = true end
            return (collectgarbage("count") - was) * 1024
            "#,
            "@refill",
            &json!(churn),
        )
        .unwrap()
        .as_f64()
        .unwrap()
    }

    #[test]
    fn a_tables_size_follows_the_most_keys_it_held_not_when_its_inserts_came() {
        let none = refill(0);
        for churn in [1, 3, 70, 200] {
            assert_eq!(refill(churn), none, "after {churn} keys put in and out");
        }
    }

    #[test]
    fn alloc_trace_matches_measured_bytes_and_tags_vm_resizes() {
        let mut sim = fresh_sim();
        let out = sim
            .eval_json(
                r#"
                local function deep(n)
                    local a, b, c, d, e, f, g, h = n, n, n, n, n, n, n, n
                    if n > 0 then return a + deep(n - 1) end
                    return b + c + d + e + f + g + h
                end
                collectgarbage("collect")
                collectgarbage("stop")
                debug.allocrun()
                debug.alloctrace("work")
                local before = collectgarbage("count")
                deep(80)
                local t = {}
                for i = 1, 200 do t["k" .. i] = { i } end
                -- more new strings than the string table has slots, whatever the boot left in it,
                -- so it grows inside the trace
                local s = {}
                for i = 1, 131072 do s[i] = "s" .. i end
                local measured = (collectgarbage("count") - before) * 1024
                debug.alloctrace()
                collectgarbage("restart")
                return { measured = measured, sites = debug.allocreport() }
                "#,
                "@alloc_test",
                &JsonValue::Null,
            )
            .unwrap();
        let measured = out["measured"].as_f64().unwrap() as i64;
        let sites = out["sites"].as_array().unwrap();
        let traced: i64 = sites.iter().map(|s| s["bytes"].as_i64().unwrap()).sum();
        assert_eq!(traced, measured);
        let stacks: Vec<&str> = sites
            .iter()
            .map(|s| s["stack"].as_str().unwrap())
            .collect();
        for tag in [
            "[thread stack] < ",
            "[call records] < ",
            "[string table] < ",
            "[table resize] < ",
        ] {
            assert!(
                stacks.iter().any(|s| s.starts_with(tag)),
                "missing resize tag {tag} in {stacks:?}"
            );
        }
    }

    #[test]
    fn alloc_trace_isolated_per_simulator_and_restored_by_snapshot() {
        let mut a = fresh_sim();
        let mut b = fresh_sim();

        // Clean snapshot of `a` before any tracing.
        let clean = a.snapshot();

        // Arm `a` while `b` remains unarmed; allocations in `b` must not show up in `a` or `b`.
        a.exec("debug.allocrun() debug.alloctrace('only_a') local x = {1,2,3}")
            .unwrap();
        b.exec("local y = {}; for i = 1, 50 do y[i] = 'b' .. i end")
            .unwrap();
        assert_eq!(
            b.eval_json("return #debug.allocreport()", "@b", &JsonValue::Null)
                .unwrap(),
            json!(0)
        );

        // Snapshot `a` while armed with recorded sites.
        let armed = a.snapshot();
        a.exec("local more = {4,5,6} debug.alloctrace() local _ = debug.allocreport()")
            .unwrap();

        // Restoring `clean` must disarm `global_State::alloc_trace` and wipe `Host::alloc_trace`.
        a.restore(&clean);
        a.exec("local after_clean = {7,8,9}").unwrap();
        assert_eq!(
            a.eval_json("return #debug.allocreport()", "@clean", &JsonValue::Null)
                .unwrap(),
            json!(0)
        );

        // Restoring `armed` must re-arm `global_State::alloc_trace` and restore prior sites.
        a.restore(&armed);
        let sites = a
            .eval_json(
                "local extra = {10,11,12} return debug.allocreport()",
                "@armed",
                &JsonValue::Null,
            )
            .unwrap();
        let sites = sites.as_array().unwrap();
        assert!(!sites.is_empty());
        assert!(sites.iter().all(|s| s["label"] == "only_a" && s["run"] == 1));
        assert!(
            sites
                .iter()
                .any(|s| s["stack"].as_str().unwrap().contains("armed"))
        );
    }

    /// Direct proof of `Simulator::snapshot`/`restore` (covering `Arena::restore`, `Tree::restore`,
    /// `Host::addons`, and `Host::alloc_trace`): a restored VM after heavy mutation across every
    /// Lua and Rust state class must match an identically built fresh VM byte-for-byte.
    #[test]
    fn snapshot_restore_matches_fresh_vm_across_all_state() {
        use crate::tree::{Kind, Map};
        use std::{env, fs, path::PathBuf};

        struct TempDir(PathBuf);
        impl Drop for TempDir {
            fn drop(&mut self) {
                let _ = fs::remove_dir_all(&self.0);
            }
        }

        let tmp = TempDir(env::temp_dir().join(format!(
            "wowsim-restore-proof-{}",
            std::process::id()
        )));
        let _ = fs::remove_dir_all(&tmp.0);
        let eager_dir = tmp.0.join("EagerMod");
        let lazy_dir = tmp.0.join("LazyMod");
        fs::create_dir_all(&eager_dir).unwrap();
        fs::create_dir_all(&lazy_dir).unwrap();
        fs::write(
            eager_dir.join("EagerMod.toc"),
            "## SavedVariables: EagerDB\nEagerMod.lua\n",
        )
        .unwrap();
        fs::write(
            eager_dir.join("EagerMod.lua"),
            r#"
            local f = CreateFrame("Frame")
            f:RegisterEvent("ADDON_LOADED")
            f:SetScript("OnEvent", function(_, _, name)
                if name == "EagerMod" then EAGER_LOADED = EagerDB.tag end
            end)
            "#,
        )
        .unwrap();
        fs::write(
            lazy_dir.join("LazyMod.toc"),
            "## LoadOnDemand: 1\n## SavedVariables: LazyDB\nLazyMod.lua\n",
        )
        .unwrap();
        fs::write(lazy_dir.join("LazyMod.lua"), "LAZY_FILE_RAN = true").unwrap();

        let make_sim = || {
            let bytes = crate::record::read(
                &crate::offline::addon().join("WowCompanion_Fonts/Fonts/BarlowSemiCondensed.ttf"),
            )
            .unwrap();
            let font = ab_glyph::FontArc::try_from_vec(bytes).unwrap();
            let mut tree = Tree::new(1280, 800, Fonts::new(font));
            tree.world.maps.insert(
                1454,
                Map {
                    name: "Orgrimmar".into(),
                    kind: 3,
                    parent: 1414,
                    bounds: Some((1, [-3680., -5083., 1338., 2274.])),
                },
            );
            Simulator::new(tree, Assets::default(), &[]).unwrap()
        };

        let setup_state = |sim: &mut Simulator, addons_root: &Path| {
            sim.manage_addons(
                addons_root,
                &[],
                BTreeMap::from([
                    (
                        "EagerMod".into(),
                        b"EagerDB = { count = 3, tag = 'saved' }".to_vec(),
                    ),
                    (
                        "LazyMod".into(),
                        b"LazyDB = { from = 'snap', items = { 10, 20 } }".to_vec(),
                    ),
                ]),
            )
            .unwrap();
            sim.load_addon("EagerMod").unwrap();
            sim.tree_mut().display(1280, 800, 1.0, false);
            sim.tree_mut().world.position = (1454, 0.50, 0.65);

            sim.exec(
                r#"
                math.randomseed(42)
                for _ = 1, 3 do math.random() end
                SetBuildInfo("1.60.1", "71427")
                EagerDB.count = EagerDB.count + 1

                local shared = 10
                local box = { a = 1, b = { nested = "clean" } }
                function get_state() return shared, box.a, box.b.nested end
                function set_shared(v) shared = v end
                function mutate_box(a, n) box.a, box.b.nested, box.extra = a, n, "leak" end

                local env = { tag = "orig" }
                function read_env() return tag end
                setfenv(read_env, env)

                -- Live suspended coroutine with an open upvalue on its stack.
                local co_acc = 100
                PRE_CO = coroutine.create(function()
                    local step = 1
                    co_acc = co_acc + step
                    coroutine.yield("first:" .. co_acc)
                    step = step + 1
                    co_acc = co_acc + step
                    coroutine.yield("second:" .. co_acc)
                    return "done:" .. co_acc
                end)
                local ok, first = coroutine.resume(PRE_CO)
                assert(ok and first == "first:101")

                -- Hash table with known placement / iteration order.
                LAYOUT_T = {}
                for i = 1, 20 do LAYOUT_T["k" .. i] = i end
                function layout_order(t)
                    local out = {}
                    for k in pairs(t) do out[#out + 1] = tostring(k) end
                    return table.concat(out, ",")
                end

                -- Frames, regions, scripts, hooks, events, paint, and focus.
                local frame = CreateFrame("Frame", "SnapFrame", UIParent)
                frame:SetSize(100, 40)
                frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 10, -20)
                frame.custom = "before"
                local fired, hooked = 0, 0
                frame:RegisterEvent("SNAP_TEST")
                frame:SetScript("OnEvent", function() fired = fired + 1 end)
                frame:HookScript("OnEvent", function() hooked = hooked + 1 end)
                function get_fired() return fired, hooked end

                local btn = CreateFrame("Button", "SnapBtn", UIParent)
                btn:SetSize(80, 40)
                btn:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
                btn:EnableMouse(true)

                local tex = frame:CreateTexture("SnapTex")
                tex:SetAllPoints(frame)
                tex:SetColorTexture(0.2, 0.4, 0.6, 1.0)

                local label = frame:CreateFontString("SnapLabel")
                label:SetPoint("CENTER", frame, "CENTER", 0, 0)
                label:SetText("before")

                local edit = CreateFrame("EditBox", "SnapEdit", UIParent)
                edit:SetSize(120, 24)
                edit:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 10, 10)
                edit:SetFocus()
                "#,
            )
            .unwrap();

            // Advance elapsed clock so pre-snapshot timers sit on a non-zero timeline.
            sim.tick(0.25).unwrap();
            sim.exec(
                r#"
                TIMER_LOG = {}
                C_Timer.After(0.5, function()
                    TIMER_LOG[#TIMER_LOG + 1] = { "after", GetTime() }
                end)
                PRE_CANCEL = C_Timer.NewTimer(0.5, function()
                    TIMER_LOG[#TIMER_LOG + 1] = { "kept", GetTime() }
                end)
                local dead = C_Timer.NewTimer(0.2, function()
                    TIMER_LOG[#TIMER_LOG + 1] = { "dead", GetTime() }
                end)
                dead:Cancel()
                local ticks = 0
                C_Timer.NewTicker(0.3, function()
                    ticks = ticks + 1
                    TIMER_LOG[#TIMER_LOG + 1] = { "tick" .. ticks, GetTime() }
                end, 2)

                debug.counter()
                debug.allocrun()
                debug.alloctrace("pre")
                PRE_ALLOC = { 1, 2, 3 }
                "#,
            )
            .unwrap();
            sim.tree_mut().solve();
            assert_eq!(
                sim.pointer(640., 400.).unwrap(),
                Some(sim.global_node("SnapBtn").unwrap())
            );
            // Warm the paint fingerprint cache before snapshotting.
            sim.eval_json("return ScreenFingerprint()", "@fp0", &JsonValue::Null)
                .unwrap();
        };

        let workload = |sim: &mut Simulator| -> JsonValue {
            // Layout is already solved at snapshot time: `solve()` must report clean.
            assert!(!sim.tree_mut().solve(), "epoch/complete drifted across restore");

            let pre = sim
                .eval_json(
                    r#"
                    assert(LEAKED_GLOBAL == nil, "leaked global")
                    assert(LEAKED_TIMER == nil, "leaked timer")
                    assert(C_Sound.probe == nil, "leaked blizzard table write")
                    assert(RogueFrame == nil, "leaked named frame")
                    assert(POST_CO == nil, "leaked post-snapshot coroutine")
                    assert(not InCombatLockdown(), "leaked combat state")
                    assert(not IsHardwareEvent(), "leaked hardware state")
                    assert(GetMouseFocus() == SnapBtn, "hover not restored")
                    assert(GetCurrentKeyBoardFocus() == SnapEdit, "focus not restored")
                    assert(SnapFrame:IsShown() and SnapFrame:GetWidth() == 100 and SnapFrame:GetHeight() == 40)
                    assert(SnapFrame.custom == "before" and SnapFrame.leakedField == nil)
                    assert(SnapLabel:GetText() == "before", "fontstring text drifted")
                    assert(read_env() == "orig", "fenv leaked")
                    assert(debug.getmetatable(0) == nil, "number metatable leaked")
                    assert(debug.getmetatable(nil) == nil, "nil metatable leaked")
                    assert(debug.getmetatable(true) == nil, "boolean metatable leaked")
                    assert(debug.getmetatable(function() end) == nil, "function metatable leaked")
                    assert(getmetatable("").poison_str == nil, "string metatable leaked")
                    local reg = debug.getregistry()
                    assert(reg.PLANTED_REG_KEY == nil, "named registry key leaked")
                    assert(reg[987654] == nil, "integer registry ref leaked")
                    assert(reg.PLANTED_REG_CO == nil, "registry coroutine leaked")
                    assert(coroutine.status(PRE_CO) == "suspended", "PRE_CO not suspended")

                    local s, a, n = get_state()
                    local fired, hooked = get_fired()
                    local m, px, py = PlayerPosition()
                    local cx, cy = GetCursorPosition()
                    local sw, sh = GetPhysicalScreenSize()
                    local ver, build = GetBuildInfo()
                    local rand = {}
                    for i = 1, 8 do rand[i] = math.random(1, 100000) end
                    return {
                        gc = collectgarbage("count"),
                        serial = tostring({}),
                        instr = debug.instructions(),
                        prof = debugprofilestop(),
                        now = GetTime(),
                        build = { ver, build },
                        eager = { EagerDB.count, EagerDB.tag, EagerDB.poison, EAGER_LOADED },
                        upvalues = { s, a, n, fired, hooked },
                        pos = { m, px, py },
                        cursor = { cx, cy },
                        screen = { sw, sh, UIParent:GetEffectiveScale() },
                        fp = ScreenFingerprint(),
                        rand = rand,
                        g_order = layout_order(_G),
                        t_order = layout_order(LAYOUT_T),
                    }
                    "#,
                    "@pre",
                    &JsonValue::Null,
                )
                .unwrap();

            // Exercise timers, events, coroutines, lazy SavedVariables (Host::addons),
            // arena allocations, and Host::alloc_trace after restore.
            sim.load_addon("LazyMod").unwrap();
            sim.event("SNAP_TEST", ()).unwrap();
            for _ in 0..4 {
                sim.tick(0.25).unwrap();
            }
            let post = sim
                .eval_json(
                    r#"
                    assert(LEAKED_TIMER == nil, "stale post-snapshot timer fired")
                    local ok2, v2 = coroutine.resume(PRE_CO)
                    local ok3, v3 = coroutine.resume(PRE_CO)
                    assert(ok2 and ok3 and coroutine.status(PRE_CO) == "dead")
                    -- Allocate after restore to exercise restored Arena free lists & bump.
                    local churn = {}
                    for i = 1, 200 do churn[i] = { k = "post_" .. i, v = i * 2 } end
                    local fired, hooked = get_fired()
                    return {
                        co = { v2, v3 },
                        timers = TIMER_LOG,
                        fired = { fired, hooked },
                        lazy = LazyDB,
                        lazy_ran = LAZY_FILE_RAN,
                        churn_tail = churn[200].k,
                        alloc = debug.allocreport(),
                        now = GetTime(),
                    }
                    "#,
                    "@post",
                    &JsonValue::Null,
                )
                .unwrap();

            let map_names: BTreeMap<u32, String> = sim
                .tree()
                .world
                .maps
                .iter()
                .map(|(&id, m)| (id, m.name.clone()))
                .collect();
            json!({
                "pre": pre,
                "post": post,
                "widgets": sim.tree().widgets().count(),
                "maps": map_names,
            })
        };

        let mut fresh = make_sim();
        setup_state(&mut fresh, &tmp.0);
        let expected = workload(&mut fresh);

        let mut restored = make_sim();
        setup_state(&mut restored, &tmp.0);
        let snap = restored.snapshot();
        assert_eq!(restored.arena_bytes().0, snap.arena_bytes());

        // 1. Paint-only mutation (does not bump `Tree::epoch` or change `hover`) + fingerprint
        //    cache fill: catches forgetting `Tree::invalidate_paint()` in `Tree::restore`.
        let fp_clean = restored
            .eval_json("return ScreenFingerprint()", "@fp_clean", &JsonValue::Null)
            .unwrap();
        restored
            .exec("SnapTex:SetColorTexture(1.0, 0.0, 0.0, 1.0)")
            .unwrap();
        let fp_dirty = restored
            .eval_json("return ScreenFingerprint()", "@fp_dirty", &JsonValue::Null)
            .unwrap();
        assert_ne!(fp_dirty, fp_clean);
        restored.restore(&snap);
        assert_eq!(
            restored
                .eval_json("return ScreenFingerprint()", "@fp_after", &JsonValue::Null)
                .unwrap(),
            fp_clean,
            "stale paint fingerprint survived restore"
        );
        restored.restore(&snap);

        // 2. Heavily mutate EVERY Lua, Arena, Tree, World, Host::addons, and Host::alloc_trace
        //    field after snapshot.
        restored
            .manage_addons(
                &tmp.0,
                &[],
                BTreeMap::from([(
                    "LazyMod".into(),
                    b"LazyDB = { from = 'dirty', items = { 99 } }".to_vec(),
                )]),
            )
            .unwrap();
        restored.tree_mut().display(1280, 1536, 1.0, true);
        restored.tree_mut().world.maps.insert(
            9999,
            Map {
                name: "LeakedZone".into(),
                kind: 3,
                parent: 0,
                bounds: None,
            },
        );
        restored.tree_mut().world.maps.get_mut(&1454).unwrap().name = "Corrupted".into();
        restored.tree_mut().world.position = (1411, 0.12, 0.34);
        restored.tree_mut().world.hardware = true;
        restored.combat(true).unwrap();
        restored.pointer(10., 10.).unwrap();

        restored
            .exec(
                r#"
                LEAKED_GLOBAL = { poison = true }
                SetBuildInfo("9.9.9", "99999")
                EagerDB.count = 999
                EagerDB.poison = true
                set_shared(999)
                mutate_box(77, "dirty")
                setfenv(read_env, { tag = "mutated" })
                SnapFrame:SetSize(500, 500)
                SnapFrame.custom = "after"
                SnapFrame.leakedField = true
                SnapFrame:Hide()
                SnapLabel:SetText("after")
                SnapEdit:ClearFocus()
                local rogue = CreateFrame("Frame", "RogueFrame", UIParent)
                rogue:SetSize(20, 20)
                rogue:Show()
                PRE_CANCEL:Cancel()
                C_Timer.After(0.01, function() LEAKED_TIMER = true end)
                C_Sound.probe = 123

                for i = 1, 500 do _G["__GROW_" .. i] = i end
                for i = 1, 500 do _G["__GROW_" .. i] = nil end
                for i = 1, 200 do LAYOUT_T["extra_" .. i] = i end
                for i = 1, 200 do LAYOUT_T["extra_" .. i] = nil end

                debug.setmetatable(0, { __index = { poison_num = true } })
                debug.setmetatable(nil, { __index = { poison_nil = true } })
                debug.setmetatable(true, { __index = { poison_bool = true } })
                debug.setmetatable(function() end, { __index = { poison_fn = true } })
                getmetatable("").poison_str = true

                local reg = debug.getregistry()
                reg.PLANTED_REG_KEY = "survive?"
                reg[987654] = "int_ref_leak"
                local reg_co = coroutine.create(function() coroutine.yield("reg_alive") end)
                coroutine.resume(reg_co)
                reg.PLANTED_REG_CO = reg_co

                math.randomseed(999999)
                for _ = 1, 50 do math.random() end
                debug.counter(true)
                debug.alloctrace()
                local _ = debug.allocreport()
                debug.allocrun()
                debug.alloctrace("dirty")
                local dirty_alloc = { 99, 100 }

                local ok2, v2 = coroutine.resume(PRE_CO)
                assert(ok2 and v2 == "second:103")
                local ok3, v3 = coroutine.resume(PRE_CO)
                assert(ok3 and v3 == "done:103" and coroutine.status(PRE_CO) == "dead")
                POST_CO = coroutine.create(function() coroutine.yield("post") end)
                coroutine.resume(POST_CO)

                -- Grow and fragment the arena well beyond snapshot bump, then free and re-grow.
                local big = {}
                for i = 1, 4000 do big[i] = { s = string.rep("x", (i % 64) + 8), n = i } end
                big = nil
                collectgarbage("collect")
                collectgarbage("stop")
                local junk = {}
                for i = 1, 2000 do junk[i] = { s = "junk_" .. i } end
                "#,
            )
            .unwrap();
        restored.event("SNAP_TEST", ()).unwrap();
        restored.tick(0.6).unwrap();

        // Restore and prove exact equivalence with the fresh VM.
        restored.restore(&snap);
        assert_eq!(restored.arena_bytes().0, snap.arena_bytes());
        assert_eq!(workload(&mut restored), expected);

        // Repeat restore (non-destructive snapshot) must produce the exact same result again.
        restored.restore(&snap);
        assert_eq!(workload(&mut restored), expected);

        // 3. Unsolved-layout snapshot: catches forgetting `Tree::complete = snap.complete`.
        //    Create a new widget without solving (`complete = 0`), snapshot, solve (`complete = epoch`),
        //    restore, then verify `solve()` actually lays out the widget instead of skipping it.
        restored.restore(&snap);
        let unsolved = {
            let root = restored.tree().root();
            let id = restored
                .tree_mut()
                .create(Kind::Frame, Some("Unsolved".into()), Some(root));
            restored.tree_mut().edit(id, |s| {
                s.size = [42., 18.];
                s.point(crate::tree::Anchor::new(
                    crate::tree::Point::BottomLeft,
                    None,
                    crate::tree::Point::BottomLeft,
                    5.,
                    7.,
                ));
            });
            id
        };
        let snap_unsolved = restored.snapshot();
        assert!(restored.tree_mut().solve());
        let expected_rect = restored.tree()[unsolved].solved().rect;
        assert_eq!(expected_rect.width(), 42.);

        restored.restore(&snap_unsolved);
        assert!(
            restored.tree_mut().solve(),
            "Tree::complete not restored: solve() skipped unsolved widget"
        );
        assert_eq!(restored.tree()[unsolved].solved().rect, expected_rect);
    }
}
