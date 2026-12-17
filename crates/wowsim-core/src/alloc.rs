//! An allocation trace: while armed, every change to the Lua heap (lmem.c's luaM_realloc_, before the
//! allocator runs, so the stack it reads is still whole) is added to its site, the Lua stack that made
//! it. Sites are kept here, outside the Lua heap, so tracing creates no Lua object and moves no
//! creation serial: a traced run allocates exactly what an untraced one does. Lua arms it per run and
//! label (debug.allocrun, debug.alloctrace) and reads it once at the end (debug.allocreport).
use mlua::{Lua, Result, Table, ffi};
use std::{
    collections::HashMap,
    ffi::{CStr, c_char, c_int},
    mem::MaybeUninit,
    sync::{
        Mutex,
        atomic::{AtomicI32, Ordering},
    },
};

/// lmem.c reads this before each allocation; nonzero while a label is armed.
#[unsafe(no_mangle)]
#[allow(non_upper_case_globals)]
pub static wowsim_alloc_armed: AtomicI32 = AtomicI32::new(0);

/// Frames of a site, innermost first.
const DEPTH: c_int = 12;

#[derive(Default)]
struct Trace {
    run: u32,
    label: Option<String>,
    /// (run, label, stack) -> (net bytes, allocator calls)
    sites: HashMap<(u32, String, String), (i64, u64)>,
}

static TRACE: Mutex<Option<Trace>> = Mutex::new(None);

fn text(p: *const c_char) -> String {
    if p.is_null() {
        return String::new();
    }
    // SAFETY: lua_getinfo's strings are NUL-terminated and live while the frame does.
    unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
}

/// The running stack of `l`, innermost first: "source:function+line within it" for a named Lua
/// function, "source:line" for an unnamed one, "[C] name" for C.
/// SAFETY: `l` is the thread allocating; lua_getstack and lua_getinfo with "Sln" read the
/// CallInfo chain and constants without allocating.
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

/// What the VM was resizing (build.rs's wowsim_alloc_what), as the site's first frame.
const WHAT: [&str; 5] = [
    "",
    "[thread stack] < ",
    "[call records] < ",
    "[string table] < ",
    "[table resize] < ",
];

/// Called by lmem.c with the bytes an allocator call is about to add (negative: free) and what
/// the VM was resizing, if anything.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn wowsim_alloc_trace(l: *mut ffi::lua_State, delta: i64, what: c_int) {
    let mut guard = TRACE.lock().unwrap();
    let Some(t) = guard.as_mut() else { return };
    let Some(label) = t.label.clone() else { return };
    let kind = WHAT.get(what as usize).copied().unwrap_or("");
    let key = (t.run, label, format!("{kind}{}", unsafe { stack(l) }));
    let site = t.sites.entry(key).or_default();
    site.0 += delta;
    site.1 += 1;
}

/// debug.allocrun(): a new measured run (the cold press, then the warm); debug.alloctrace(label):
/// record under label, or stop with no label; debug.allocreport(): every site, then forget them,
/// { { run, label, bytes, calls, stack }, ... } with the largest net bytes first.
pub fn install(lua: &Lua) -> Result<()> {
    let debug: Table = lua.globals().get("debug")?;
    debug.set(
        "allocrun",
        lua.create_function(|_, ()| {
            let mut guard = TRACE.lock().unwrap();
            guard.get_or_insert_with(Trace::default).run += 1;
            Ok(())
        })?,
    )?;
    debug.set(
        "alloctrace",
        lua.create_function(|_, label: Option<String>| {
            let mut guard = TRACE.lock().unwrap();
            let t = guard.get_or_insert_with(Trace::default);
            wowsim_alloc_armed.store(label.is_some() as i32, Ordering::SeqCst);
            t.label = label;
            Ok(())
        })?,
    )?;
    debug.set(
        "allocreport",
        lua.create_function(|l, ()| {
            let trace = TRACE.lock().unwrap().take().unwrap_or_default();
            wowsim_alloc_armed.store(0, Ordering::SeqCst);
            let mut sites: Vec<_> = trace.sites.into_iter().collect();
            sites.sort_by(|a, b| b.1.0.abs().cmp(&a.1.0.abs()).then_with(|| a.0.cmp(&b.0)));
            let out = l.create_table()?;
            for (i, ((run, label, stack), (bytes, calls))) in sites.into_iter().enumerate() {
                let row = l.create_table()?;
                row.set("run", run)?;
                row.set("label", label)?;
                row.set("bytes", bytes)?;
                row.set("calls", calls)?;
                row.set("stack", stack)?;
                out.set(i + 1, row)?;
            }
            Ok(out)
        })?,
    )
}
