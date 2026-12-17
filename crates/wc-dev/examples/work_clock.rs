//! Lua 5.1 count hook for Lupa. Threads inherit the hook and share the registry.
use mlua::ffi::*;

struct Clock {
    ticks: u64,
    period: u64,
    previous: Option<lua_Hook>,
}

unsafe extern "C-unwind" fn count(l: *mut lua_State, event: *mut lua_Debug) {
    // SAFETY: install roots one Clock per VM under this module's private key.
    unsafe {
        lua_pushlightuserdata(l, count as *mut _);
        lua_rawget(l, LUA_REGISTRYINDEX);
        let clock = lua_touserdata(l, -1).cast::<Clock>();
        lua_pop(l, 1);
        if (*event).event == LUA_HOOKCOUNT {
            (*clock).ticks += 1;
            let period = (*clock).period;
            if period == 0 || (*clock).ticks % period != 0 {
                return;
            }
        }
        if let Some(hook) = (*clock).previous {
            hook(l, event);
        }
    }
}

unsafe extern "C-unwind" fn read(l: *mut lua_State) -> i32 {
    unsafe {
        let clock = lua_touserdata(l, lua_upvalueindex(1)).cast::<Clock>();
        lua_pushnumber(l, (*clock).ticks as f64);
    }
    1
}

/// # Safety
/// Entry point for package.loadlib in the tools' Lua 5.1 runtime.
#[unsafe(no_mangle)]
pub unsafe extern "C-unwind" fn install(l: *mut lua_State) -> i32 {
    unsafe {
        lua_pushlightuserdata(l, count as *mut _);
        lua_rawget(l, LUA_REGISTRYINDEX);
        if lua_isnil(l, -1) != 0 {
            lua_pop(l, 1);
            let clock = lua_newuserdata(l, size_of::<Clock>()).cast::<Clock>();
            clock.write(Clock {
                ticks: 0,
                period: lua_gethookcount(l) as u64,
                previous: lua_gethook(l),
            });
            lua_pushlightuserdata(l, count as *mut _);
            lua_pushvalue(l, -2);
            lua_rawset(l, LUA_REGISTRYINDEX);
        }
        lua_sethook(l, Some(count), lua_gethookmask(l) | LUA_MASKCOUNT, 1);
        lua_pushcclosure(l, read, 1);
    }
    1
}
