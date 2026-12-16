//! Lua 5.1 runs a Lua hook's own bytecode against the next count interval.
//! Keep the counter native. New coroutines inherit the hook and share the registry.
use mlua::{Lua, Result, Table, ffi::*};
use std::ffi::CStr;

static KEY: u8 = 0;

// The registry holds the probe's array. The hook has LUA_MINSTACK free slots
// and Lua restores its stack on return. Only the profile callback runs Lua.
const CLOCK: lua_Integer = 1;
const OURS: lua_Integer = 2;
const API: lua_Integer = 3;
const LIBRARY: lua_Integer = 4;
const PROFILE: lua_Integer = 5;

unsafe fn increment(l: *mut lua_State, index: lua_Integer) -> lua_Integer {
    unsafe {
        lua_rawgeti(l, -1, index);
        let value = lua_tointeger(l, -1) + 1;
        lua_pop(l, 1);
        lua_pushinteger(l, value);
        lua_rawseti(l, -2, index);
        value
    }
}

unsafe fn addon(l: *mut lua_State, ar: *mut lua_Debug) -> bool {
    unsafe {
        lua_getinfo(l, c"S".as_ptr(), ar);
        let source = CStr::from_ptr((*ar).source).to_bytes();
        source.starts_with(b"@") && source.contains(&b'/')
    }
}

unsafe extern "C-unwind" fn hook(l: *mut lua_State, ar: *mut lua_Debug) {
    unsafe {
        lua_rawgetp(l, LUA_REGISTRYINDEX, (&raw const KEY).cast());
        let instruction = (*ar).event == LUA_HOOKCOUNT;
        if instruction {
            increment(l, CLOCK);
        }
        lua_rawgeti(l, -1, LIBRARY);
        if lua_isnil(l, -1) != 0 {
            return;
        }
        if instruction {
            lua_pop(l, 1);
            if !addon(l, ar) || increment(l, OURS) % 100 != 0 {
                return;
            }
        } else {
            lua_getinfo(l, c"f".as_ptr(), ar);
            lua_rawget(l, -2);
            if lua_toboolean(l, -1) != 0 || addon(l, ar) {
                return;
            }
            lua_pop(l, 2);
            let mut caller = std::mem::MaybeUninit::uninit();
            if lua_getstack(l, 1, caller.as_mut_ptr()) == 0 || !addon(l, caller.as_mut_ptr()) {
                return;
            }
            lua_getinfo(l, c"n".as_ptr(), ar);
            if (*ar).linedefined < 0 && !(*ar).name.is_null()
                && CStr::from_ptr((*ar).name) == c"(for generator)"
            {
                return;
            }
            increment(l, API);
        }
        lua_rawgeti(l, -1, PROFILE);
        if lua_isfunction(l, -1) != 0 {
            if instruction {
                lua_pushinteger(l, 100);
            } else {
                lua_pushstring(l, (*ar).name);
            }
            lua_call(l, 1, 0);
        }
    }
}

pub(super) fn install(lua: &Lua) -> Result<()> {
    let debug: Table = lua.globals().get("debug")?;
    debug.set("counter", lua.create_function(|lua, counters: Table| {
        // SAFETY: the registry roots the counters for the lifetime of this VM.
        unsafe {
            lua.exec_raw::<()>(counters, |l| {
                lua_rawsetp(l, LUA_REGISTRYINDEX, (&raw const KEY).cast());
                lua_sethook(l, Some(hook), LUA_MASKCOUNT | LUA_MASKCALL, 1);
            })
        }
    })?)
}
