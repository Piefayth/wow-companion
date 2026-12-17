//! An allocation trace: while armed, every change to the Lua heap (`lmem.cpp`'s `luaM_realloc_`,
//! before the allocator runs, so the stack it reads is still whole) is added to its site, the Lua
//! stack that made it. Sites are kept per-Simulator on `Host`, outside the Lua heap, so tracing
//! creates no Lua object and moves no creation serial: a traced run allocates exactly what an
//! untraced one does. The armed flag and VM resize tag live inside `global_State` (in the VM arena),
//! and `Host::alloc_trace` is snapshotted/restored with `Simulator::snapshot`/`restore`.
//! Lua arms it per run and label (`debug.allocrun`, `debug.alloctrace`) and reads it once at the end
//! (`debug.allocreport`).

use crate::{
    host::{Host, host_ptr},
    lua_ffi as ffi,
};
use std::{
    ffi::{CStr, c_char, c_int, c_void},
    mem::MaybeUninit,
};

/// Frames of a site, innermost first.
const DEPTH: c_int = 12;

fn text(p: *const c_char) -> String {
    if p.is_null() {
        return String::new();
    }
    // SAFETY: lua_getinfo's strings are NUL-terminated and live while the frame does.
    unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
}

/// The running stack of `l`, innermost first: "source:function+line within it" for a named Lua
/// function, "source:line" for an unnamed one, "[C] name" for C.
/// SAFETY: `l` is the thread allocating; `lua_getstack` and `lua_getinfo` with `"Sln"` read the
/// `CallInfo` chain and constants without allocating.
unsafe fn stack(l: *mut ffi::lua_State) -> String {
    let mut out = Vec::new();
    for level in 0..DEPTH {
        let mut ar = MaybeUninit::<ffi::lua_Debug>::zeroed();
        if unsafe { ffi::lua_getstack(l, level, ar.as_mut_ptr()) } == 0 {
            break;
        }
        unsafe { ffi::lua_getinfo(l, c"Sln".as_ptr(), ar.as_mut_ptr()) };
        let ar = unsafe { ar.assume_init_ref() };
        let src = text(ar.short_src.as_ptr());
        let name = text(ar.name);
        // the function by its name where its caller gives one, and the line within it, so a site
        // keeps its key when lines above its function move (comparing two trees of the addon)
        out.push(if ar.currentline < 0 {
            format!("{src} {name}")
        } else if name.is_empty() {
            format!("{src}:{}", ar.currentline)
        } else {
            format!("{src}:{name}+{}", ar.currentline - ar.linedefined)
        });
    }
    out.join(" < ")
}

/// What the VM was resizing (`build.rs`'s `global_State::alloc_trace.what`), as the site's first frame.
const WHAT: [&str; 5] = [
    "",
    "[thread stack] < ",
    "[call records] < ",
    "[string table] < ",
    "[table resize] < ",
];

/// Called by `lmem.cpp` with the bytes an allocator call is about to add (negative: free) and what
/// the VM was resizing, if anything.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn wowsim_alloc_trace(
    l: *mut ffi::lua_State,
    ud: *mut c_void,
    delta: i64,
    what: c_int,
) {
    if unsafe { (*(&raw const (*ud.cast::<Host>()).alloc_trace)).label.is_none() } {
        return;
    }
    let frames = unsafe { stack(l) };
    let trace = unsafe { &mut *(&raw mut (*ud.cast::<Host>()).alloc_trace) };
    let Some(label) = trace.label.clone() else {
        return;
    };
    let kind = WHAT.get(what as usize).copied().unwrap_or("");
    let key = (trace.run, label, format!("{kind}{frames}"));
    let site = trace.sites.entry(key).or_default();
    site.0 += delta;
    site.1 += 1;
}

unsafe extern "C-unwind" fn alloc_run(l: *mut ffi::lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let trace = &mut *(&raw mut (*host_ptr(l)).alloc_trace);
            trace.run += 1;
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn alloc_trace(l: *mut ffi::lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let label = ffi::opt_string(l, 1)?;
            let armed = label.is_some() as c_int;
            (*(&raw mut (*host_ptr(l)).alloc_trace)).label = label;
            ffi::wowsim_alloc_set_armed(l, armed);
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn alloc_report(l: *mut ffi::lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            ffi::wowsim_alloc_set_armed(l, 0);
            let trace = std::mem::take(&mut *(&raw mut (*host_ptr(l)).alloc_trace));
            let mut sites: Vec<_> = trace.sites.into_iter().collect();
            sites.sort_by(|a, b| b.1.0.abs().cmp(&a.1.0.abs()).then_with(|| a.0.cmp(&b.0)));
            ffi::lua_createtable(l, sites.len() as c_int, 0);
            for (i, ((run, label, stack), (bytes, calls))) in sites.into_iter().enumerate() {
                ffi::lua_createtable(l, 0, 5);
                ffi::lua_pushnumber(l, run as f64);
                ffi::lua_setfield(l, -2, c"run".as_ptr());
                ffi::push_str(l, &label);
                ffi::lua_setfield(l, -2, c"label".as_ptr());
                ffi::lua_pushnumber(l, bytes as f64);
                ffi::lua_setfield(l, -2, c"bytes".as_ptr());
                ffi::lua_pushnumber(l, calls as f64);
                ffi::lua_setfield(l, -2, c"calls".as_ptr());
                ffi::push_str(l, &stack);
                ffi::lua_setfield(l, -2, c"stack".as_ptr());
                ffi::lua_rawseti(l, -2, (i + 1) as c_int);
            }
            Ok(1)
        })
    }
}

/// Install `debug.allocrun`, `debug.alloctrace`, and `debug.allocreport`.
pub unsafe fn install(l: *mut ffi::lua_State) {
    unsafe {
        ffi::lua_getfield(l, ffi::LUA_GLOBALSINDEX, c"debug".as_ptr());
        ffi::set_field_cfunc(l, -1, c"allocrun", alloc_run);
        ffi::set_field_cfunc(l, -1, c"alloctrace", alloc_trace);
        ffi::set_field_cfunc(l, -1, c"allocreport", alloc_report);
        ffi::lua_pop(l, 1);
    }
}
