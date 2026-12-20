//! Direct Lua 5.1.5 C API bindings and safe stack/JSON/error helpers.
//!
//! No `mlua` wrapper, no `ExtraData`, no `ref_thread`, and no Rust heap allocations
//! inside Lua userdata: every byte of Lua state lives inside `Arena`.

#![allow(non_camel_case_types)]

use serde_json::{Map as JsonMap, Number as JsonNumber, Value as JsonValue};
use std::{
    any::Any,
    collections::HashSet,
    ffi::{CStr, CString, c_char, c_int, c_void},
    fmt,
    panic::{AssertUnwindSafe, catch_unwind},
    slice,
};

#[repr(C)]
pub struct lua_State {
    _private: [u8; 0],
}

pub type lua_Number = f64;
pub type lua_Integer = isize;
pub type lua_CFunction = unsafe extern "C-unwind" fn(*mut lua_State) -> c_int;
pub type lua_Alloc =
    unsafe extern "C" fn(*mut c_void, *mut c_void, usize, usize) -> *mut c_void;

pub const LUA_REGISTRYINDEX: c_int = -10000;
pub const LUA_GLOBALSINDEX: c_int = -10002;
pub const LUA_MULTRET: c_int = -1;

pub const LUA_TNONE: c_int = -1;
pub const LUA_TNIL: c_int = 0;
pub const LUA_TBOOLEAN: c_int = 1;
pub const LUA_TLIGHTUSERDATA: c_int = 2;
pub const LUA_TNUMBER: c_int = 3;
pub const LUA_TSTRING: c_int = 4;
pub const LUA_TTABLE: c_int = 5;
pub const LUA_TFUNCTION: c_int = 6;
pub const LUA_TUSERDATA: c_int = 7;
pub const LUA_TTHREAD: c_int = 8;

pub const LUA_OK: c_int = 0;
pub const LUA_GCCOLLECT: c_int = 2;
pub const LUA_IDSIZE: usize = 60;

#[repr(C)]
pub struct lua_Debug {
    pub event: c_int,
    pub name: *const c_char,
    pub namewhat: *const c_char,
    pub what: *const c_char,
    pub source: *const c_char,
    pub currentline: c_int,
    pub nups: c_int,
    pub linedefined: c_int,
    pub lastlinedefined: c_int,
    pub short_src: [c_char; LUA_IDSIZE],
    pub i_ci: c_int,
}

#[derive(Debug, Clone)]
pub struct Error(pub String);

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

impl std::error::Error for Error {}

impl From<std::io::Error> for Error {
    fn from(e: std::io::Error) -> Self {
        Self(e.to_string())
    }
}

pub type Result<T> = std::result::Result<T, Error>;

unsafe extern "C-unwind" {
    pub fn wowsim_record(l: *mut lua_State);
    pub fn lua_newstate(f: lua_Alloc, ud: *mut c_void) -> *mut lua_State;
    pub fn lua_close(l: *mut lua_State);
    pub fn lua_getallocf(l: *mut lua_State, ud: *mut *mut c_void) -> lua_Alloc;

    pub fn lua_gettop(l: *mut lua_State) -> c_int;
    pub fn lua_settop(l: *mut lua_State, idx: c_int);
    pub fn lua_pushvalue(l: *mut lua_State, idx: c_int);
    pub fn lua_remove(l: *mut lua_State, idx: c_int);
    pub fn lua_insert(l: *mut lua_State, idx: c_int);
    pub fn lua_replace(l: *mut lua_State, idx: c_int);
    pub fn lua_checkstack(l: *mut lua_State, sz: c_int) -> c_int;

    pub fn lua_isnumber(l: *mut lua_State, idx: c_int) -> c_int;
    pub fn lua_isstring(l: *mut lua_State, idx: c_int) -> c_int;
    pub fn lua_type(l: *mut lua_State, idx: c_int) -> c_int;
    pub fn lua_typename(l: *mut lua_State, tp: c_int) -> *const c_char;
    pub fn lua_rawequal(l: *mut lua_State, idx1: c_int, idx2: c_int) -> c_int;

    pub fn lua_tonumber(l: *mut lua_State, idx: c_int) -> lua_Number;
    pub fn lua_tointeger(l: *mut lua_State, idx: c_int) -> lua_Integer;
    pub fn lua_toboolean(l: *mut lua_State, idx: c_int) -> c_int;
    pub fn lua_tolstring(l: *mut lua_State, idx: c_int, len: *mut usize) -> *const c_char;
    pub fn lua_objlen(l: *mut lua_State, idx: c_int) -> usize;
    pub fn lua_touserdata(l: *mut lua_State, idx: c_int) -> *mut c_void;
    pub fn lua_topointer(l: *mut lua_State, idx: c_int) -> *const c_void;

    pub fn lua_pushnil(l: *mut lua_State);
    pub fn lua_pushnumber(l: *mut lua_State, n: lua_Number);
    pub fn lua_pushinteger(l: *mut lua_State, n: lua_Integer);
    pub fn lua_pushlstring(l: *mut lua_State, s: *const c_char, len: usize);
    pub fn lua_pushstring(l: *mut lua_State, s: *const c_char);
    pub fn lua_pushboolean(l: *mut lua_State, b: c_int);
    pub fn lua_pushcclosure(l: *mut lua_State, f: lua_CFunction, n: c_int);
    pub fn lua_pushlightuserdata(l: *mut lua_State, p: *mut c_void);

    pub fn lua_gettable(l: *mut lua_State, idx: c_int);
    pub fn lua_getfield(l: *mut lua_State, idx: c_int, k: *const c_char);
    pub fn lua_rawget(l: *mut lua_State, idx: c_int);
    pub fn lua_rawgeti(l: *mut lua_State, idx: c_int, n: c_int);
    pub fn lua_createtable(l: *mut lua_State, narr: c_int, nrec: c_int);
    pub fn lua_newuserdata(l: *mut lua_State, sz: usize) -> *mut c_void;
    pub fn lua_getmetatable(l: *mut lua_State, objindex: c_int) -> c_int;
    pub fn lua_getfenv(l: *mut lua_State, idx: c_int);

    pub fn lua_settable(l: *mut lua_State, idx: c_int);
    pub fn lua_setfield(l: *mut lua_State, idx: c_int, k: *const c_char);
    pub fn lua_rawset(l: *mut lua_State, idx: c_int);
    pub fn lua_rawseti(l: *mut lua_State, idx: c_int, n: c_int);
    pub fn lua_setmetatable(l: *mut lua_State, objindex: c_int) -> c_int;
    pub fn lua_setfenv(l: *mut lua_State, idx: c_int) -> c_int;

    pub fn lua_call(l: *mut lua_State, nargs: c_int, nresults: c_int);
    pub fn lua_pcall(l: *mut lua_State, nargs: c_int, nresults: c_int, errfunc: c_int) -> c_int;
    pub fn lua_cpcall(l: *mut lua_State, func: lua_CFunction, ud: *mut c_void) -> c_int;
    pub fn lua_error(l: *mut lua_State) -> !;
    pub fn lua_next(l: *mut lua_State, idx: c_int) -> c_int;
    pub fn lua_gc(l: *mut lua_State, what: c_int, data: c_int) -> c_int;
    pub fn lua_getstack(l: *mut lua_State, level: c_int, ar: *mut lua_Debug) -> c_int;
    pub fn lua_getinfo(l: *mut lua_State, what: *const c_char, ar: *mut lua_Debug) -> c_int;

    pub fn luaL_loadbuffer(
        l: *mut lua_State,
        buff: *const c_char,
        sz: usize,
        name: *const c_char,
    ) -> c_int;

    pub fn luaopen_base(l: *mut lua_State) -> c_int;
    pub fn luaopen_table(l: *mut lua_State) -> c_int;
    pub fn luaopen_math(l: *mut lua_State) -> c_int;
    pub fn luaopen_string(l: *mut lua_State) -> c_int;
    pub fn luaopen_debug(l: *mut lua_State) -> c_int;
    pub fn luaopen_os(l: *mut lua_State) -> c_int;
    pub fn luaopen_package(l: *mut lua_State) -> c_int;

    fn wowsim_lua_try(
        l: *mut lua_State,
        f: unsafe extern "C-unwind" fn(*mut lua_State, *mut c_void),
        ud: *mut c_void,
    ) -> *mut c_void;
    fn wowsim_lua_rethrow(e: *mut c_void) -> !;
    pub fn wowsim_host(l: *mut lua_State) -> c_int;
    pub fn wowsim_alloc_set_armed(l: *mut lua_State, armed: c_int);
    pub fn wowsim_coverage_set(l: *mut lua_State, seen: *mut u8, size: u32);
}

static TRACEBACK_KEY: u8 = 0;

#[inline]
pub unsafe fn abs_index(l: *mut lua_State, idx: c_int) -> c_int {
    if idx < 0 && idx > LUA_REGISTRYINDEX {
        unsafe { lua_gettop(l) + idx + 1 }
    } else {
        idx
    }
}

#[inline]
pub unsafe fn lua_pop(l: *mut lua_State, n: c_int) {
    unsafe { lua_settop(l, -n - 1) };
}

#[inline]
pub unsafe fn lua_newtable(l: *mut lua_State) {
    unsafe { lua_createtable(l, 0, 0) };
}

#[inline]
pub unsafe fn lua_pushcfunction(l: *mut lua_State, f: lua_CFunction) {
    unsafe { lua_pushcclosure(l, f, 0) };
}

#[inline]
pub unsafe fn lua_upvalueindex(i: c_int) -> c_int {
    LUA_GLOBALSINDEX - i
}

#[inline]
pub unsafe fn is_none_or_nil(l: *mut lua_State, idx: c_int) -> bool {
    unsafe { lua_type(l, idx) <= LUA_TNIL }
}

#[inline]
pub unsafe fn push_str(l: *mut lua_State, s: &str) {
    unsafe { lua_pushlstring(l, s.as_ptr().cast(), s.len()) };
}

#[inline]
pub unsafe fn push_bytes(l: *mut lua_State, b: &[u8]) {
    unsafe { lua_pushlstring(l, b.as_ptr().cast(), b.len()) };
}

#[inline]
pub unsafe fn set_field_cfunc(l: *mut lua_State, tbl: c_int, name: &CStr, f: lua_CFunction) {
    unsafe {
        lua_pushcfunction(l, f);
        let t = if tbl < 0 && tbl > LUA_REGISTRYINDEX {
            tbl - 1
        } else {
            tbl
        };
        lua_setfield(l, t, name.as_ptr());
    }
}

/// Convert stack value at `idx` to raw bytes without mutating numbers to strings in-place.
pub unsafe fn read_bytes<'a>(l: *mut lua_State, idx: c_int) -> Option<&'a [u8]> {
    unsafe {
        if lua_type(l, idx) != LUA_TSTRING {
            return None;
        }
        let mut len = 0usize;
        let ptr = lua_tolstring(l, idx, &mut len);
        if ptr.is_null() {
            return None;
        }
        Some(slice::from_raw_parts(ptr.cast::<u8>(), len))
    }
}

/// Read a Lua string (or coerce a number, matching Lua/mlua string argument semantics).
pub unsafe fn arg_string(l: *mut lua_State, idx: c_int) -> std::result::Result<String, String> {
    unsafe {
        match lua_type(l, idx) {
            LUA_TSTRING => {
                let mut len = 0usize;
                let ptr = lua_tolstring(l, idx, &mut len);
                let bytes = slice::from_raw_parts(ptr.cast::<u8>(), len);
                Ok(String::from_utf8_lossy(bytes).into_owned())
            }
            LUA_TNUMBER => {
                lua_pushvalue(l, idx);
                let mut len = 0usize;
                let ptr = lua_tolstring(l, -1, &mut len);
                let s =
                    String::from_utf8_lossy(slice::from_raw_parts(ptr.cast::<u8>(), len))
                        .into_owned();
                lua_pop(l, 1);
                Ok(s)
            }
            t => {
                let name = CStr::from_ptr(lua_typename(l, t)).to_string_lossy();
                Err(format!("expected string at arg {idx}, got {name}"))
            }
        }
    }
}

pub unsafe fn opt_string(
    l: *mut lua_State,
    idx: c_int,
) -> std::result::Result<Option<String>, String> {
    if unsafe { is_none_or_nil(l, idx) } {
        Ok(None)
    } else {
        unsafe { arg_string(l, idx) }.map(Some)
    }
}

pub unsafe fn arg_bytes(l: *mut lua_State, idx: c_int) -> std::result::Result<Vec<u8>, String> {
    unsafe {
        if lua_type(l, idx) == LUA_TSTRING {
            let mut len = 0usize;
            let ptr = lua_tolstring(l, idx, &mut len);
            Ok(slice::from_raw_parts(ptr.cast::<u8>(), len).to_vec())
        } else {
            let t = lua_type(l, idx);
            let name = CStr::from_ptr(lua_typename(l, t)).to_string_lossy();
            Err(format!("expected string at arg {idx}, got {name}"))
        }
    }
}

pub unsafe fn arg_f64(l: *mut lua_State, idx: c_int) -> std::result::Result<f64, String> {
    unsafe {
        if lua_isnumber(l, idx) == 0 {
            let t = lua_type(l, idx);
            let name = CStr::from_ptr(lua_typename(l, t)).to_string_lossy();
            return Err(format!("expected number at arg {idx}, got {name}"));
        }
        Ok(lua_tonumber(l, idx))
    }
}

pub unsafe fn arg_f32(l: *mut lua_State, idx: c_int) -> std::result::Result<f32, String> {
    unsafe { arg_f64(l, idx) }.map(|v| v as f32)
}

pub unsafe fn opt_f32(
    l: *mut lua_State,
    idx: c_int,
) -> std::result::Result<Option<f32>, String> {
    if unsafe { is_none_or_nil(l, idx) } {
        Ok(None)
    } else {
        unsafe { arg_f32(l, idx) }.map(Some)
    }
}

pub unsafe fn arg_i32(l: *mut lua_State, idx: c_int) -> std::result::Result<i32, String> {
    unsafe { arg_f64(l, idx) }.map(|v| v as i32)
}

pub unsafe fn arg_i64(l: *mut lua_State, idx: c_int) -> std::result::Result<i64, String> {
    unsafe { arg_f64(l, idx) }.map(|v| v as i64)
}

pub unsafe fn arg_usize(l: *mut lua_State, idx: c_int) -> std::result::Result<usize, String> {
    unsafe { arg_f64(l, idx) }.map(|v| v as usize)
}

pub unsafe fn opt_i32(
    l: *mut lua_State,
    idx: c_int,
) -> std::result::Result<Option<i32>, String> {
    if unsafe { is_none_or_nil(l, idx) } {
        Ok(None)
    } else {
        unsafe { arg_i32(l, idx) }.map(Some)
    }
}

pub unsafe fn opt_usize(
    l: *mut lua_State,
    idx: c_int,
) -> std::result::Result<Option<usize>, String> {
    if unsafe { is_none_or_nil(l, idx) } {
        Ok(None)
    } else {
        unsafe { arg_usize(l, idx) }.map(Some)
    }
}

pub unsafe fn arg_bool(l: *mut lua_State, idx: c_int) -> bool {
    unsafe { lua_toboolean(l, idx) != 0 }
}

fn panic_message(payload: Box<dyn Any + Send>) -> String {
    if let Some(s) = payload.downcast_ref::<&str>() {
        format!("host panic: {s}")
    } else if let Some(s) = payload.downcast_ref::<String>() {
        format!("host panic: {s}")
    } else {
        "host panic".into()
    }
}

/// Run `f` so Rust panics are caught as `Err(payload)` and Lua C++ exceptions
/// (`struct lua_longjmp *`) are caught before reaching `catch_unwind`, then rethrown
/// outside `catch_unwind` so Rust destructors run once and Lua unwinds to `LUAI_TRY`.
#[inline]
unsafe fn run_catching_both<R, F>(
    l: *mut lua_State,
    f: F,
) -> std::result::Result<R, Box<dyn Any + Send>>
where
    F: FnOnce(*mut lua_State) -> R,
{
    struct Frame<R, F> {
        f: Option<F>,
        out: Option<R>,
    }
    unsafe extern "C-unwind" fn invoke<R, F>(l: *mut lua_State, ud: *mut c_void)
    where
        F: FnOnce(*mut lua_State) -> R,
    {
        unsafe {
            let frame = &mut *ud.cast::<Frame<R, F>>();
            let f = frame.f.take().unwrap();
            frame.out = Some(f(l));
        }
    }
    let mut frame = Frame {
        f: Some(f),
        out: None,
    };
    let lua_err = match catch_unwind(AssertUnwindSafe(|| unsafe {
        wowsim_lua_try(l, invoke::<R, F>, (&raw mut frame).cast())
    })) {
        Ok(err) => err,
        Err(payload) => return Err(payload),
    };
    if !lua_err.is_null() {
        unsafe { wowsim_lua_rethrow(lua_err) }
    }
    Ok(frame.out.unwrap())
}

/// Invoke a Rust host callback from Lua across the `extern "C-unwind"` boundary.
///
/// - `Ok(n)` returns `n` Lua values.
/// - `Err(msg)` and caught Rust panics are raised as Lua errors via `lua_error`.
/// - Lua errors thrown from Lua C API calls inside `f` (metamethods, OOM) unwind
///   `f`'s Rust destructors once, bypass `catch_unwind`, and resume unwinding to Lua.
#[inline]
pub unsafe fn callback<F>(l: *mut lua_State, f: F) -> c_int
where
    F: FnOnce(*mut lua_State) -> std::result::Result<c_int, String>,
{
    match unsafe { run_catching_both(l, f) } {
        Ok(Ok(n)) => n,
        Ok(Err(msg)) => {
            unsafe { push_str(l, &msg) };
            drop(msg);
            unsafe { lua_error(l) }
        }
        Err(payload) => {
            let msg = panic_message(payload);
            unsafe { push_str(l, &msg) };
            drop(msg);
            unsafe { lua_error(l) }
        }
    }
}

/// Run `f` inside `lua_cpcall` so any Lua error (such as arena OOM during stack
/// setup or JSON conversion) returns `Err(Error)` instead of invoking Lua's panic exit.
pub unsafe fn protect<R, F>(l: *mut lua_State, f: F) -> Result<R>
where
    F: FnOnce(*mut lua_State) -> Result<R>,
{
    struct State<R, F> {
        f: Option<F>,
        out: Option<Result<R>>,
    }
    unsafe extern "C-unwind" fn trampoline<R, F>(l: *mut lua_State) -> c_int
    where
        F: FnOnce(*mut lua_State) -> Result<R>,
    {
        unsafe {
            let state = &mut *(lua_touserdata(l, 1) as *mut State<R, F>);
            let f = state.f.take().unwrap();
            let top = lua_gettop(l);
            match run_catching_both(l, f) {
                Ok(res) => {
                    lua_settop(l, top);
                    state.out = Some(res);
                }
                Err(payload) => {
                    lua_settop(l, top);
                    state.out = Some(Err(Error(panic_message(payload))));
                }
            }
            0
        }
    }
    let mut state = State {
        f: Some(f),
        out: None,
    };
    unsafe {
        let status = lua_cpcall(l, trampoline::<R, F>, (&raw mut state).cast());
        if status == LUA_OK {
            return state
                .out
                .unwrap_or_else(|| Err(Error("protected call produced no result".into())));
        }
        let msg = if let Some(b) = read_bytes(l, -1) {
            String::from_utf8_lossy(b).into_owned()
        } else {
            format!("Lua error (status {status})")
        };
        lua_pop(l, 1);
        Err(Error(msg))
    }
}

/// Save `debug.traceback` in the registry under a lightuserdata key so error tracebacks
/// survive even if Lua code mutates `_G.debug`.
pub unsafe fn init_traceback(l: *mut lua_State) {
    unsafe {
        lua_getfield(l, LUA_GLOBALSINDEX, c"debug".as_ptr());
        if lua_type(l, -1) == LUA_TTABLE {
            lua_getfield(l, -1, c"traceback".as_ptr());
            if lua_type(l, -1) == LUA_TFUNCTION {
                lua_pushlightuserdata(l, (&raw const TRACEBACK_KEY as *const u8) as *mut c_void);
                lua_pushvalue(l, -2);
                lua_rawset(l, LUA_REGISTRYINDEX);
            }
            lua_pop(l, 1);
        }
        lua_pop(l, 1);
    }
}

unsafe extern "C-unwind" fn err_handler(l: *mut lua_State) -> c_int {
    unsafe {
        if lua_type(l, 1) != LUA_TSTRING {
            // Convert non-string error objects via tostring if possible.
            lua_getfield(l, LUA_GLOBALSINDEX, c"tostring".as_ptr());
            if lua_type(l, -1) == LUA_TFUNCTION {
                lua_pushvalue(l, 1);
                if lua_pcall(l, 1, 1, 0) == LUA_OK {
                    lua_remove(l, 1);
                } else {
                    lua_pop(l, 1);
                }
            } else {
                lua_pop(l, 1);
            }
        }
        lua_pushlightuserdata(l, (&raw const TRACEBACK_KEY as *const u8) as *mut c_void);
        lua_rawget(l, LUA_REGISTRYINDEX);
        if lua_type(l, -1) == LUA_TFUNCTION {
            lua_pushvalue(l, 1);
            lua_pushinteger(l, 2);
            if lua_pcall(l, 2, 1, 0) == LUA_OK {
                return 1;
            }
            lua_pop(l, 1);
        } else {
            lua_pop(l, 1);
        }
        1
    }
}

/// Call function at stack index `top - nargs` with `nargs` arguments and `nresults` returns.
pub unsafe fn pcall(l: *mut lua_State, nargs: c_int, nresults: c_int) -> Result<()> {
    unsafe {
        let func_idx = lua_gettop(l) - nargs;
        lua_pushcfunction(l, err_handler);
        lua_insert(l, func_idx);
        let status = lua_pcall(l, nargs, nresults, func_idx);
        lua_remove(l, func_idx);
        if status == LUA_OK {
            return Ok(());
        }
        let msg = if let Some(b) = read_bytes(l, -1) {
            String::from_utf8_lossy(b).into_owned()
        } else {
            let t = lua_type(l, -1);
            let name = CStr::from_ptr(lua_typename(l, t)).to_string_lossy();
            format!("Lua error ({name})")
        };
        lua_pop(l, 1);
        Err(Error(msg))
    }
}

pub unsafe fn load_chunk(l: *mut lua_State, bytes: &[u8], name: &str) -> Result<()> {
    let cname = CString::new(name).unwrap_or_else(|_| CString::new("@chunk").unwrap());
    unsafe {
        let status = luaL_loadbuffer(l, bytes.as_ptr().cast(), bytes.len(), cname.as_ptr());
        if status == LUA_OK {
            return Ok(());
        }
        let msg = read_bytes(l, -1)
            .map(|b| String::from_utf8_lossy(b).into_owned())
            .unwrap_or_else(|| "Lua syntax error".into());
        lua_pop(l, 1);
        Err(Error(msg))
    }
}

/// Load a Lua chunk onto the stack and mark it (and all nested prototypes) as simulator/host code.
pub unsafe fn load_host_chunk(l: *mut lua_State, bytes: &[u8], name: &str) -> Result<()> {
    unsafe {
        load_chunk(l, bytes, name)?;
        lua_pushcfunction(l, wowsim_host);
        lua_insert(l, -2);
        pcall(l, 1, 1)
    }
}

pub unsafe fn push_json(l: *mut lua_State, v: &JsonValue) {
    unsafe {
        lua_checkstack(l, 6);
        match v {
            JsonValue::Null => lua_pushnil(l),
            JsonValue::Bool(b) => lua_pushboolean(l, *b as c_int),
            JsonValue::Number(n) => {
                lua_pushnumber(l, n.as_f64().unwrap_or(0.0));
            }
            JsonValue::String(s) => push_str(l, s),
            JsonValue::Array(arr) => {
                lua_createtable(l, arr.len() as c_int, 0);
                for (i, item) in arr.iter().enumerate() {
                    push_json(l, item);
                    lua_rawseti(l, -2, (i + 1) as c_int);
                }
            }
            JsonValue::Object(map) => {
                lua_createtable(l, 0, map.len() as c_int);
                for (k, val) in map {
                    push_str(l, k);
                    push_json(l, val);
                    lua_rawset(l, -3);
                }
            }
        }
    }
}

pub unsafe fn to_json(l: *mut lua_State, idx: c_int) -> Result<JsonValue> {
    let mut visited = HashSet::new();
    unsafe { to_json_inner(l, idx, &mut visited) }
}

unsafe fn to_json_inner(
    l: *mut lua_State,
    idx: c_int,
    visited: &mut HashSet<*const c_void>,
) -> Result<JsonValue> {
    unsafe {
        lua_checkstack(l, 6);
        let abs = if idx < 0 && idx > LUA_REGISTRYINDEX {
            lua_gettop(l) + idx + 1
        } else {
            idx
        };
        match lua_type(l, abs) {
            LUA_TNONE | LUA_TNIL => Ok(JsonValue::Null),
            LUA_TBOOLEAN => Ok(JsonValue::Bool(lua_toboolean(l, abs) != 0)),
            LUA_TNUMBER => {
                let n = lua_tonumber(l, abs);
                if !n.is_finite() {
                    return Ok(JsonValue::Null);
                }
                if n.fract() == 0.0
                    && n >= i64::MIN as f64
                    && n <= 9_007_199_254_740_992.0
                    && (n as i64) as f64 == n
                {
                    Ok(JsonValue::Number(JsonNumber::from(n as i64)))
                } else {
                    Ok(JsonNumber::from_f64(n)
                        .map(JsonValue::Number)
                        .unwrap_or(JsonValue::Null))
                }
            }
            LUA_TSTRING => {
                let b = read_bytes(l, abs).unwrap_or_default();
                Ok(JsonValue::String(String::from_utf8_lossy(b).into_owned()))
            }
            LUA_TTABLE => {
                let ptr = lua_topointer(l, abs);
                if !visited.insert(ptr) {
                    return Err(Error("recursive table cannot be serialized to JSON".into()));
                }
                // Check if table is a dense 1..=len sequence (non-empty) with no non-sequence keys.
                let mut count = 0usize;
                let mut max_idx = 0usize;
                let mut all_pos_int = true;
                lua_pushnil(l);
                while lua_next(l, abs) != 0 {
                    lua_pop(l, 1);
                    count += 1;
                    if all_pos_int {
                        if lua_type(l, -1) == LUA_TNUMBER {
                            let k = lua_tonumber(l, -1);
                            if k >= 1.0 && k.fract() == 0.0 && k <= usize::MAX as f64 {
                                let ki = k as usize;
                                if ki > max_idx {
                                    max_idx = ki;
                                }
                            } else {
                                all_pos_int = false;
                            }
                        } else {
                            all_pos_int = false;
                        }
                    }
                }
                let result = if count > 0 && all_pos_int && max_idx == count {
                    let mut arr = Vec::with_capacity(count);
                    for i in 1..=count {
                        lua_rawgeti(l, abs, i as c_int);
                        let item = to_json_inner(l, -1, visited)?;
                        lua_pop(l, 1);
                        arr.push(item);
                    }
                    Ok(JsonValue::Array(arr))
                } else {
                    let mut map = JsonMap::new();
                    lua_pushnil(l);
                    while lua_next(l, abs) != 0 {
                        let key = match lua_type(l, -2) {
                            LUA_TSTRING => {
                                let b = read_bytes(l, -2).unwrap_or_default();
                                String::from_utf8_lossy(b).into_owned()
                            }
                            LUA_TNUMBER => {
                                let k = lua_tonumber(l, -2);
                                if k.fract() == 0.0 && (k as i64) as f64 == k {
                                    (k as i64).to_string()
                                } else {
                                    k.to_string()
                                }
                            }
                            LUA_TBOOLEAN => (lua_toboolean(l, -2) != 0).to_string(),
                            t => {
                                let name = CStr::from_ptr(lua_typename(l, t)).to_string_lossy();
                                lua_pop(l, 2);
                                visited.remove(&ptr);
                                return Err(Error(format!("unsupported JSON table key ({name})")));
                            }
                        };
                        let val = to_json_inner(l, -1, visited)?;
                        lua_pop(l, 1);
                        map.insert(key, val);
                    }
                    Ok(JsonValue::Object(map))
                };
                visited.remove(&ptr);
                result
            }
            t => {
                let name = CStr::from_ptr(lua_typename(l, t)).to_string_lossy();
                Err(Error(format!("cannot convert Lua {name} to JSON")))
            }
        }
    }
}
