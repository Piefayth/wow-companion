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
    fs,
    path::Path,
    rc::Rc,
    time::Instant,
};

/// Complete, exact-by-construction snapshot of the Lua 5.1.5 VM arena and all Rust host state.
pub struct Snapshot {
    arena: ArenaSnapshot,
    tree: TreeSnapshot,
    addons: BTreeMap<String, Addon>,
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
        // Close the Lua state before freeing `self.host` (which releases the arena).
        unsafe {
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
            crate::record::nondet("wowsim-core.wall_ms");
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
            let dims = (*(&raw const (*host_ptr(l)).assets))
                .get(&k)
                .map(|p| (p.width(), p.height()));
            let Some((w, h)) = dims else {
                ffi::lua_pushnil(l);
                return Ok(1);
            };
            ffi::lua_createtable(l, 0, 7);
            ffi::lua_pushnumber(l, w as f64);
            ffi::lua_setfield(l, -2, c"width".as_ptr());
            ffi::lua_pushnumber(l, h as f64);
            ffi::lua_setfield(l, -2, c"height".as_ptr());
            ffi::push_str(l, &k);
            ffi::lua_setfield(l, -2, c"file".as_ptr());
            for (key, val) in [
                (c"leftTexCoord", 0.0),
                (c"rightTexCoord", 1.0),
                (c"topTexCoord", 0.0),
                (c"bottomTexCoord", 1.0),
            ] {
                ffi::lua_pushnumber(l, val);
                ffi::lua_setfield(l, -2, key.as_ptr());
            }
            Ok(1)
        })
    }
}

unsafe fn install_encoding(l: *mut lua_State) -> Result<()> {
    unsafe {
        let src = concat!(
            include_str!("cbor.lua"),
            "\nreturn {SerializeCBOR=serialize,DeserializeCBOR=decode}"
        );
        ffi::load_host_chunk(l, src.as_bytes(), "@cbor.lua")?;
        ffi::pcall(l, 0, 1)?;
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
    pub fn new(tree: Tree, assets: Assets, items: &[JsonValue]) -> Result<Self> {
        let host = Box::into_raw(Box::new(Host {
            arena: Arena::new(),
            tree,
            assets: Rc::new(assets),
            start: Instant::now(),
            addons: BTreeMap::new(),
            alloc_trace: AllocTrace::default(),
            coverage_chunks: None,
            coverage_file: None,
        }));
        let l = unsafe { ffi::lua_newstate(arena_alloc, host.cast::<c_void>()) };
        if l.is_null() {
            unsafe { drop(Box::from_raw(host)) };
            return Err(Error("lua_newstate failed".into()));
        }
        let sim = Self { l, host };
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

                // Expose only os.date; remove os, dofile, loadfile, loadlib.
                ffi::lua_getfield(l, LUA_GLOBALSINDEX, c"os".as_ptr());
                ffi::lua_getfield(l, -1, c"date".as_ptr());
                ffi::lua_setfield(l, LUA_GLOBALSINDEX, c"date".as_ptr());
                ffi::lua_pop(l, 1);
                for name in [c"os", c"dofile", c"loadfile", c"loadlib"] {
                    ffi::lua_pushnil(l);
                    ffi::lua_setfield(l, LUA_GLOBALSINDEX, name.as_ptr());
                }

                // Host globals.
                // Frozen Lua 5.1 instruction clock calibration shared with tools/work_budget.py (1 << 17 instr/ms).
                ffi::set_field_cfunc(l, LUA_GLOBALSINDEX, c"PlayerPosition", player_position);
                ffi::set_field_cfunc(l, LUA_GLOBALSINDEX, c"WOWSIM_WALL_MS", wowsim_wall_ms);
                ffi::load_host_chunk(
                    l,
                    b"debug.counter() local instr = debug.instructions function debugprofilestop() return instr() / 131072 end",
                    "@clock.lua",
                )?;
                ffi::pcall(l, 0, 0)?;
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

                install_encoding(l)?;

                // Widgets API + secure.lua + widgets.lua -> dispatch table.
                ffi::load_host_chunk(l, include_bytes!("widgets.lua"), "@widgets.lua")?;
                api::install(l);
                ffi::load_host_chunk(l, include_bytes!("secure.lua"), "@secure.lua")?;
                ffi::pcall(l, 2, 1)?;
                ffi::lua_getfield(l, -1, c"event".as_ptr());
                ffi::lua_setfield(l, LUA_GLOBALSINDEX, c"FIRE".as_ptr());
                ffi::lua_getfield(l, -1, c"trigger".as_ptr());
                ffi::lua_setfield(l, LUA_GLOBALSINDEX, c"TRIGGER".as_ptr());
                ffi::lua_setfield(l, LUA_REGISTRYINDEX, c"dispatch".as_ptr());

                // world.lua(maps)
                ffi::load_host_chunk(l, include_bytes!("world.lua"), "@world.lua")?;
                ffi::lua_newtable(l);
                for (&id, m) in &(*(&raw const (*host_ptr(l)).tree)).world.maps {
                    ffi::lua_createtable(l, 0, 9);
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
                            ffi::lua_pushnumber(l, v);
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
        unsafe {
            Snapshot {
                arena: (*(&raw const (*self.host).arena)).snapshot(),
                tree: (*(&raw const (*self.host).tree)).snapshot(),
                addons: (*(&raw const (*self.host).addons)).clone(),
                alloc_trace: (*(&raw const (*self.host).alloc_trace)).clone(),
            }
        }
    }

    /// Restore the Lua arena and all Rust host state byte-for-byte to `snap`.
    pub fn restore(&mut self, snap: &Snapshot) {
        unsafe {
            (*(&raw mut (*self.host).arena)).restore(&snap.arena);
            (*(&raw mut (*self.host).tree)).restore(&snap.tree);
            *(&raw mut (*self.host).addons) = snap.addons.clone();
            *(&raw mut (*self.host).alloc_trace) = snap.alloc_trace.clone();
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
        crate::record::file(path);
        let bytes = fs::read(path)?;
        let bytes = bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&bytes);
        unsafe {
            ffi::protect(self.l, |l| {
                ffi::load_chunk(l, bytes, name)?;
                ffi::pcall(l, 0, 0)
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
                -- Enough new strings to cross Lua 5.1's string-table doubling threshold.
                for i = 1, 2048 do t["k" .. i] = { i } end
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

    #[test]
    fn blizzard_api_fidelity() {
        let mut tree = Tree::new(1280, 800, Fonts::default());
        tree.world.maps.insert(
            1454,
            crate::tree::Map {
                name: "Orgrimmar".into(),
                kind: 3,
                parent: 1414,
                bounds: Some((1, [-3800.0, -5202.0, 1000.0, 1935.0])),
            },
        );
        let items = vec![json!({
            "id": 8170, "name": "Rugged Leather", "quality": 1, "ilvl": 50,
            "req": 0, "cls": "Trade Goods", "sub": "Leather", "stack": 20,
            "icon": 134256, "vendor": 500, "classID": 7, "subclassID": 6
        })];
        let mut sim = Simulator::new(tree, Assets::default(), &items).unwrap();
        sim.exec(
            r#"
            -- CopyTable deep and shallow
            local orig = { a = 1, nested = { x = 2 } }
            local deep = CopyTable(orig)
            deep.nested.x = 99
            assert(orig.nested.x == 2)
            local shallow = CopyTable(orig, true)
            assert(shallow.nested == orig.nested)

            -- CreateAnchor
            local f = CreateFrame("Frame", "AnchorTarget", UIParent)
            local anc = CreateAnchor("TOPLEFT", UIParent, "BOTTOMRIGHT", 4, -8)
            anc:SetPoint(f, true)
            local p, rel, rp, x, y = f:GetPoint(1)
            assert(p == "TOPLEFT" and rel == UIParent and rp == "BOTTOMRIGHT" and x == 4 and y == -8)

            -- Formatting & table helpers
            assert(BreakUpLargeNumbers(1234567) == "1,234,567")
            assert(BreakUpLargeNumbers(-1000) == "-1,000")
            assert(FormatPercentage(0.456, true) == "46%")
            assert(CreateAtlasMarkup("TestAtlas", 16, 20, 1, 2) == "|A:TestAtlas:20:16:1:2|a")
            assert(GetMoneyString(123456) == "12|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t 34|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t 56|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t")
            assert(GetMoneyString(1234500005, true) == "123,450|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t 5|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t")
            assert(tIndexOf({"a", "b", "c"}, "b") == 2)
            assert(tContains({"a", "b"}, "b") and not tContains({"a", "b"}, "z"))
            assert(strlenutf8("caf\195\169") == 4)
            assert(securecall(function(v) return v + 1 end, 41) == 42)

            -- EnumerateFrames includes UIParent and newly created frame
            local seenUIParent, seenTarget = false, false
            local cur = EnumerateFrames()
            while cur do
                if cur == UIParent then seenUIParent = true end
                if cur == f then seenTarget = true end
                cur = EnumerateFrames(cur)
            end
            assert(seenUIParent and seenTarget)

            -- SmartNavigation markers
            SmartNavigation_MarkFrameFocusable(f)
            assert(f.smartNavigationCanFocus == true)
            SmartNavigation_MarkFrameIgnored(f)
            assert(f.smartNavigationIgnored == true)
            SmartNavigation_ClearIgnoreStatus(f)
            assert(f.smartNavigationIgnored == nil)
            SmartNavigation_AddIgnoreInputNavigationOverride(f, SMART_NAV_INPUT_DIRECTION.LEFT)
            assert(f["smartNavigationOverride-left"] == true)
            SmartNavigation_ClearJumpNavigationOverridesInDirection(f, SMART_NAV_INPUT_DIRECTION.LEFT)
            assert(f["smartNavigationOverride-left"] == nil)

            -- C_Map world<->map roundtrip
            local inst, wpos = C_Map.GetWorldPosFromMapPos(1454, CreateVector2D(0.5, 0.25))
            assert(inst == 1)
            local mid, mpos = C_Map.GetMapPosFromWorldPos(inst, wpos, 1454)
            assert(mid == 1454 and math.abs(mpos.x - 0.5) < 1e-6 and math.abs(mpos.y - 0.25) < 1e-6)
            assert(C_Map.GetFallbackWorldMapID() == 947)

            -- C_Spell.GetSchoolString & C_CreatureInfo
            assert(C_Spell.GetSchoolString(1) == "Physical")
            assert(C_Spell.GetSchoolString(4 + 16) == "Fire, Frost")
            assert(C_CreatureInfo.GetClassInfo(1).className == "Warrior")
            assert(C_CreatureInfo.GetCreatureTypeInfo(1).name == "Beast")

            -- C_Container, C_Item, Cursor, AuctionHouse, Mail
            assert(C_Container.ContainerIDToInventoryID(0) == nil)
            assert(C_Container.ContainerIDToInventoryID(1) == 31)
            assert(C_Item.GetItemClassInfo(7) == "Trade Goods")
            assert(C_Item.GetItemSubClassInfo(7, 6) == "Leather")
            local subs = C_AuctionHouse.GetAuctionItemSubClasses(7)
            assert(tContains(subs, 6))
            local lo, hi = C_AuctionHouse.GetTimeLeftBandInfo(2)
            assert(lo == 7200 and hi == 43200)
            Populate()
            local loc = ItemLocation:CreateFromBagAndSlot(0, 1)
            assert(not C_Item.IsLocked(loc))
            C_Item.LockItem(loc)
            assert(C_Item.IsLocked(loc))
            C_Item.UnlockItem(loc)
            assert(not C_Item.IsLocked(loc))
            C_Container.PickupContainerItem(0, 1)
            assert(CursorHasItem())
            local kind, cid = GetCursorInfo()
            assert(kind == "item" and cid == 8170)
            ClickSendMailItemButton(1)
            assert(not CursorHasItem() and HasSendMailItem(1))
            local startGold = GetMoney()
            TakeInboxMoney(1)
            assert(GetMoney() == startGold + 27550)
            local beforeCount = GetInboxNumItems()
            DeleteInboxItem(1)
            assert(GetInboxNumItems() == beforeCount - 1)

            -- Bindings & SuperTrack
            assert(SetBinding("F9", "TOGGLEBAG1"))
            assert(GetBindingAction("F9") == "TOGGLEBAG1")
            assert(GetBindingKey("TOGGLEBAG1") == "F9")
            C_SuperTrack.SetSuperTrackedQuestID(8318)
            assert(C_SuperTrack.IsSuperTrackingAnything() and C_SuperTrack.GetSuperTrackedQuestID() == 8318)
            C_SuperTrack.SetSuperTrackedMapPin(Enum.SuperTrackingMapPinType.AreaPOI, 42)
            local pt, pid = C_SuperTrack.GetSuperTrackedMapPin()
            assert(pt == Enum.SuperTrackingMapPinType.AreaPOI and pid == 42)
            C_SuperTrack.ClearSuperTrackedMapPin()
            assert(not C_SuperTrack.IsSuperTrackingAnything())

            -- C_AddOnProfiler.MeasureCall
            local metrics, res = C_AddOnProfiler.MeasureCall(function(a, b) return a * b end, 6, 7)
            assert(res == 42 and type(metrics.elapsedMilliseconds) == "number")
            "#,
        )
        .unwrap();
    }
}
