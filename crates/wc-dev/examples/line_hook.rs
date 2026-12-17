//! On-demand wc-dev coverage only. Lua 5.1 module for both Lupa and native WoWSim.
//! New threads inherit the VM's C hook (including coroutine.wrap). Only first hits do I/O.
use mlua::ffi::*;
use std::{
    env,
    ffi::c_void,
    fs::File,
    io::Write,
    path::PathBuf,
    process,
    sync::{
        OnceLock,
        atomic::{AtomicBool, AtomicPtr, Ordering::Relaxed},
    },
};

struct Trace {
    seen: Vec<AtomicBool>,
    file: File,
}

static TRACE: OnceLock<Trace> = OnceLock::new();
static DEBUG: AtomicPtr<c_void> = AtomicPtr::new(std::ptr::null_mut());

unsafe extern "C-unwind" fn record(state: *mut lua_State, event: *mut lua_Debug) {
    // SAFETY: Lua owns both pointers for the duration of this callback. The VM's
    // active debug hook (`debug.sethook` or `debug.counter`) still receives all
    // non-line events.
    unsafe {
        if (*event).event != LUA_HOOKLINE {
            let ptr = DEBUG.load(Relaxed);
            if !ptr.is_null() {
                let hook: lua_Hook = std::mem::transmute(ptr);
                hook(state, event);
            }
        } else if (*event).currentline < 0 {
            let id = (*event).currentline.unsigned_abs();
            let trace = TRACE.get().unwrap();
            let seen = &trace.seen[id as usize];
            if !seen.load(Relaxed) && !seen.swap(true, Relaxed) {
                (&trace.file).write_all(&id.to_le_bytes()).unwrap();
            }
        }
    }
}

/// # Safety
/// Called by package.loadlib in the repository's x64 Lua 5.1 VMs only.
#[unsafe(no_mangle)]
pub unsafe extern "C-unwind" fn install(state: *mut lua_State) -> i32 {
    TRACE.get_or_init(|| {
        let path = PathBuf::from(env::var_os("WC_COVERAGE").unwrap()).join(format!("{}.hits", process::id()));
        let count: usize = env::var("WC_COVERAGE_SIZE").unwrap().parse().unwrap();
        Trace {
            seen: (0..=count).map(|_| AtomicBool::new(false)).collect(),
            file: File::options().create(true).append(true).open(path).unwrap(),
        }
    });
    unsafe {
        let thread = lua_tothread(state, 1);
        let target = if thread.is_null() { state } else { thread };
        if let Some(hook) = lua_gethook(target) {
            if !std::ptr::fn_addr_eq(hook, record as lua_Hook) {
                DEBUG.store(hook as *mut c_void, Relaxed);
            }
        }
        lua_sethook(
            target,
            Some(record),
            lua_gethookmask(target) | LUA_MASKLINE,
            lua_gethookcount(target),
        );
    }
    0
}
