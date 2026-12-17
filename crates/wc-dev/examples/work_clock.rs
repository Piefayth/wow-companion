//! The measured Lua 5.1 VM for Lupa: its instruction clock and its heap.
//!
//! This library carries its own copy of Lua (mlua's), which is not Lupa's: its tables' empty
//! node and its nil object are other statics, so its collector frees Lupa's static empty node and
//! its VM writes into it. On Lupa's state it therefore only reads and writes fields and pushes
//! values that allocate nothing (numbers, booleans): no strings, tables, closures or userdata,
//! nothing that may step the collector, no errors raised. Lupa's own `package.loadlib` makes
//! the functions below Lua functions.
//!
//! The clock is a count hook. Threads inherit the hook; the clock lives with the VM's heap.
//!
//! The heap makes the VM's behaviour independent of where the process put it. Stock Lua 5.1
//! hashes a table, function, userdata or thread key by the low 32 bits of its address, so
//! `pairs` over such keys, and any work that stops early in that order, changed from run to
//! run with the system heap's layout. Every block of a measured VM comes from its own arena
//! reserved on a 4 GiB boundary and allocated deterministically, so a key's hash is its offset
//! in the arena; `offset` gives that offset to name a reference (work_budget.runtime's tostring).
//! The arena exists before the VM: `wc_heap_begin` routes Lupa's CRT realloc/free on this
//! thread into a new arena while `lua51.LuaRuntime()` builds the state, and `adopt` then makes
//! the arena the state's own allocator. Only that state allocates in the window: other threads
//! keep the CRT (the window is per thread), and work_budget.runtime turns Python's cyclic
//! collector off for it, so no finalizer runs another state's Lua; construction runs only the
//! new state's Lua.
use mlua::ffi::*;
use std::{
    cell::Cell,
    ffi::{CStr, c_char, c_int, c_void},
    ptr::null_mut,
    sync::{
        Mutex, OnceLock,
        atomic::{AtomicBool, Ordering},
    },
};

struct Clock {
    ticks: u64,
    period: u64,
    previous: Option<lua_Hook>,
}

/// The adopted VM's arena, or none.
/// SAFETY: l is a live state; lua_getallocf only reads its global state.
unsafe fn arena_of(l: *mut lua_State) -> Option<&'static mut Arena> {
    let mut ud = null_mut();
    let f = unsafe { lua_getallocf(l, &mut ud) };
    (f as usize == arena_alloc as *const () as usize).then(|| unsafe { &mut *ud.cast::<Arena>() })
}

unsafe extern "C-unwind" fn count(l: *mut lua_State, event: *mut lua_Debug) {
    // SAFETY: install set this hook only on an adopted VM with a clock.
    unsafe {
        let clock = arena_of(l)
            .and_then(|a| a.clock.as_mut())
            .unwrap_unchecked();
        if (*event).event == LUA_HOOKCOUNT {
            clock.ticks += 1;
            if clock.period == 0 || clock.ticks % clock.period != 0 {
                return;
            }
        }
        if let Some(hook) = clock.previous {
            hook(l, event);
        }
    }
}

/// The instructions run so far (WORK_INSTRUCTIONS).
///
/// # Safety
/// package.loadlib entry, called on a VM whose clock is installed.
#[unsafe(no_mangle)]
pub unsafe extern "C-unwind" fn read(l: *mut lua_State) -> c_int {
    unsafe {
        let ticks = arena_of(l)
            .and_then(|a| a.clock.as_ref())
            .map_or(-1.0, |c| c.ticks as f64);
        lua_pushnumber(l, ticks);
    }
    1
}

/// Count this thread's instructions; the first call keeps the hook already set as the clock's
/// previous. Returns false on a VM not made in its heap (luagame.runtime).
///
/// # Safety
/// package.loadlib entry.
#[unsafe(no_mangle)]
pub unsafe extern "C-unwind" fn install(l: *mut lua_State) -> c_int {
    unsafe {
        let Some(arena) = arena_of(l) else {
            lua_pushboolean(l, 0);
            return 1;
        };
        arena.clock.get_or_insert_with(|| Clock {
            ticks: 0,
            period: lua_gethookcount(l) as u64,
            previous: lua_gethook(l),
        });
        lua_sethook(l, Some(count), lua_gethookmask(l) | LUA_MASKCOUNT, 1);
        lua_pushboolean(l, 1);
    }
    1
}

const GIB: usize = 1 << 30;
/// Address space per arena, past any process limit tools/guard.py sets; only what is used is committed.
const RESERVE: usize = 8 * GIB;
/// The arena's base has zero low 32 bits, which are all Lua 5.1 hashes of an address.
const BOUNDARY: usize = 4 * GIB;
/// Commit step: a test may hold hundreds of small VMs.
const COMMIT: usize = 1 << 20;
/// Each block's class, before its 16-byte aligned payload.
const HEADER: usize = 16;
const CLASSES: usize = 16 + (36 - 8) * 4;

/// Size classes: 16-byte steps to 256, then four per power of two.
fn class(n: usize) -> usize {
    if n <= 256 {
        return (n.max(1) + 15) / 16 - 1;
    }
    let k = (usize::BITS - 1 - (n - 1).leading_zeros()) as usize;
    let step = 1 << (k - 2);
    16 + (k - 8) * 4 + (n.div_ceil(step) - 5)
}

fn class_size(c: usize) -> usize {
    if c < 16 {
        return (c + 1) * 16;
    }
    let (k, m) = ((c - 16) / 4 + 8, (c - 16) % 4 + 5);
    m << (k - 2)
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn VirtualAlloc(address: *mut c_void, size: usize, kind: u32, protect: u32) -> *mut c_void;
    fn VirtualFree(address: *mut c_void, size: usize, kind: u32) -> i32;
    fn VirtualProtect(address: *mut c_void, size: usize, protect: u32, old: *mut u32) -> i32;
    fn GetModuleHandleW(name: *const u16) -> *mut c_void;
}
const MEM_COMMIT: u32 = 0x1000;
const MEM_RESERVE: u32 = 0x2000;
const MEM_RELEASE: u32 = 0x8000;
const PAGE_NOACCESS: u32 = 0x01;
const PAGE_READWRITE: u32 = 0x04;

/// One VM's memory: the same sequence of requests always gives the same offsets.
struct Arena {
    reservation: *mut c_void,
    base: *mut u8,
    top: usize,
    committed: usize,
    live: usize,
    free: [*mut u8; CLASSES],
    clock: Option<Clock>,
}

impl Arena {
    fn new() -> Option<Box<Arena>> {
        // SAFETY: a fresh reservation of address space, never accessed outside what is committed.
        let reservation =
            unsafe { VirtualAlloc(null_mut(), RESERVE + BOUNDARY, MEM_RESERVE, PAGE_NOACCESS) };
        if reservation.is_null() {
            return None;
        }
        let base = (reservation as usize).next_multiple_of(BOUNDARY) as *mut u8;
        Some(Box::new(Arena {
            reservation,
            base,
            top: 0,
            committed: 0,
            live: 0,
            free: [null_mut(); CLASSES],
            clock: None,
        }))
    }

    fn owns(&self, p: *mut c_void) -> bool {
        (p as usize).wrapping_sub(self.base as usize) < self.top
    }

    unsafe fn alloc(&mut self, n: usize) -> *mut c_void {
        let c = class(n);
        if c >= CLASSES {
            return null_mut();
        }
        let head = self.free[c];
        // SAFETY: a free block's payload holds the next free block of its class.
        unsafe {
            if !head.is_null() {
                self.free[c] = *head.cast::<*mut u8>();
                self.live += 1;
                return head.cast();
            }
            let end = self.top + HEADER + class_size(c);
            if end > RESERVE {
                return null_mut();
            }
            if end > self.committed {
                let to = end.next_multiple_of(COMMIT).min(RESERVE);
                let at = self.base.add(self.committed).cast();
                if VirtualAlloc(at, to - self.committed, MEM_COMMIT, PAGE_READWRITE).is_null() {
                    return null_mut();
                }
                self.committed = to;
            }
            let block = self.base.add(self.top);
            *block.cast::<usize>() = c;
            self.top = end;
            self.live += 1;
            block.add(HEADER).cast()
        }
    }

    unsafe fn release(&mut self, p: *mut c_void) {
        // SAFETY: p is a payload this arena returned; its class is in the header before it.
        unsafe {
            let p = p.cast::<u8>();
            let c = *p.sub(HEADER).cast::<usize>();
            *p.cast::<*mut u8>() = self.free[c];
            self.free[c] = p;
        }
        self.live -= 1;
    }

    unsafe fn realloc(&mut self, p: *mut c_void, n: usize) -> *mut c_void {
        unsafe {
            // Lua frees a block it never made (an empty array) as a null of size 0.
            if n == 0 {
                if !p.is_null() {
                    self.release(p);
                }
                return null_mut();
            }
            if p.is_null() {
                return self.alloc(n);
            }
            let old = *p.cast::<u8>().sub(HEADER).cast::<usize>();
            // Lua 5.1 assumes a block that does not grow never fails to move: it keeps its class.
            if n <= class_size(old) {
                return p;
            }
            let q = self.alloc(n);
            if !q.is_null() {
                std::ptr::copy_nonoverlapping(p.cast::<u8>(), q.cast::<u8>(), class_size(old));
                self.release(p);
            }
            q
        }
    }
}

/// The adopted VM's allocator. The arena goes when the VM's last block does (lua_close).
unsafe extern "C" fn arena_alloc(
    ud: *mut c_void,
    p: *mut c_void,
    _old: usize,
    n: usize,
) -> *mut c_void {
    let arena = ud.cast::<Arena>();
    // SAFETY: ud is the Box adopt leaked for this VM, used by one thread at a time.
    unsafe {
        let q = (*arena).realloc(p, n);
        if (*arena).live == 0 {
            release_arena(arena);
        }
        q
    }
}

/// SAFETY: arena is a leaked Box no VM or hook will use again.
unsafe fn release_arena(arena: *mut Arena) {
    unsafe {
        VirtualFree((*arena).reservation, 0, MEM_RELEASE);
        drop(Box::from_raw(arena));
    }
}

/// Arenas whose VM was never adopted but still holds blocks (a construction that failed and left
/// its state alive): their blocks come back through the CRT hooks, and each goes with its last.
static ABANDONED: Mutex<Vec<usize>> = Mutex::new(Vec::new());
static ANY_ABANDONED: AtomicBool = AtomicBool::new(false);

/// p's abandoned arena, if any, and the result of running op on it.
fn in_abandoned<R>(p: *mut c_void, op: impl FnOnce(&mut Arena) -> R) -> Option<R> {
    if p.is_null() || !ANY_ABANDONED.load(Ordering::Acquire) {
        return None;
    }
    let mut list = ABANDONED.lock().unwrap();
    let at = list
        .iter()
        .position(|&a| unsafe { (*(a as *mut Arena)).owns(p) })?;
    let arena = list[at] as *mut Arena;
    // SAFETY: the list owns these leaked Boxes; the lock serializes their use.
    let result = op(unsafe { &mut *arena });
    if unsafe { (*arena).live } == 0 {
        list.swap_remove(at);
        ANY_ABANDONED.store(!list.is_empty(), Ordering::Release);
        unsafe { release_arena(arena) };
    }
    Some(result)
}

type Realloc = unsafe extern "C" fn(*mut c_void, usize) -> *mut c_void;
type Free = unsafe extern "C" fn(*mut c_void);
static CRT: OnceLock<(Realloc, Free)> = OnceLock::new();
static PATCHED: Mutex<Vec<usize>> = Mutex::new(Vec::new());

thread_local! {
    /// The arena a VM being built on this thread allocates from, until adopt.
    static BUILDING: Cell<*mut Arena> = const { Cell::new(null_mut()) };
}

fn crt() -> (Realloc, Free) {
    *CRT.get()
        .expect("the CRT's functions are read before any hook is set")
}

unsafe extern "C" fn hook_realloc(p: *mut c_void, n: usize) -> *mut c_void {
    let arena = BUILDING.get();
    // SAFETY: arena is this thread's live Box; other pointers belong to the CRT.
    unsafe {
        if !arena.is_null() && (p.is_null() || (*arena).owns(p)) {
            return (*arena).realloc(p, n);
        }
        if let Some(q) = in_abandoned(p, |a| a.realloc(p, n)) {
            return q;
        }
        (crt().0)(p, n)
    }
}

unsafe extern "C" fn hook_free(p: *mut c_void) {
    let arena = BUILDING.get();
    unsafe {
        if !arena.is_null() && !p.is_null() && (*arena).owns(p) {
            return (*arena).release(p);
        }
        if in_abandoned(p, |a| a.release(p)).is_none() {
            (crt().1)(p)
        }
    }
}

/// Point the module's imports of the CRT's realloc and free at the hooks.
/// SAFETY: module is a loaded PE32+ image; its import table is read as the loader wrote it.
unsafe fn patch(module: *const u8) -> Result<(), &'static str> {
    unsafe {
        let nt = module.add(*module.add(0x3c).cast::<u32>() as usize);
        if *nt.cast::<u32>() != 0x4550 || *nt.add(24).cast::<u16>() != 0x20b {
            return Err("not a PE32+ image");
        }
        // the optional header's data directories; the second is the import table
        let imports = *nt.add(24 + 112 + 8).cast::<u32>() as usize;
        let (mut realloc, mut free) = (None, None);
        let mut desc = module.add(imports).cast::<[u32; 5]>();
        while (*desc)[3] != 0 {
            let [lookup, _, _, _, thunks] = *desc;
            let names = module
                .add(if lookup != 0 { lookup } else { thunks } as usize)
                .cast::<u64>();
            let slots = module.add(thunks as usize).cast::<usize>().cast_mut();
            for i in 0.. {
                let entry = *names.add(i);
                if entry == 0 {
                    break;
                }
                if entry >> 63 == 0 {
                    let name = CStr::from_ptr(module.add(entry as usize + 2).cast::<c_char>());
                    match name.to_bytes() {
                        b"realloc" => realloc = Some(slots.add(i)),
                        b"free" => free = Some(slots.add(i)),
                        _ => {}
                    }
                }
            }
            desc = desc.add(1);
        }
        let (Some(realloc), Some(free)) = (realloc, free) else {
            return Err("the module imports no realloc and free");
        };
        CRT.get_or_init(|| {
            (
                std::mem::transmute::<usize, Realloc>(*realloc),
                std::mem::transmute::<usize, Free>(*free),
            )
        });
        for (slot, hook) in [
            (realloc, hook_realloc as *const () as usize),
            (free, hook_free as *const () as usize),
        ] {
            let mut old = 0;
            if VirtualProtect(slot.cast(), 8, PAGE_READWRITE, &mut old) == 0 {
                return Err("the import table cannot be written");
            }
            *slot = hook;
            VirtualProtect(slot.cast(), 8, old, &mut old);
        }
        Ok(())
    }
}

/// Before a VM is made on this thread: its allocations go to a new arena until adopt.
/// `module` is the Lupa extension that makes the VM. 0 on success.
///
/// # Safety
/// `module` is a NUL-terminated UTF-16 path of a loaded module.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn wc_heap_begin(module: *const u16) -> c_int {
    unsafe {
        let handle = GetModuleHandleW(module);
        if handle.is_null() {
            return 1;
        }
        let mut patched = PATCHED.lock().unwrap();
        if !patched.contains(&(handle as usize)) {
            if patch(handle.cast()).is_err() {
                return 2;
            }
            patched.push(handle as usize);
        }
        let Some(arena) = Arena::new() else { return 3 };
        BUILDING.set(Box::into_raw(arena));
    }
    0
}

/// A table's, function's, userdata's or thread's offset in its VM's arena; nil for any other value.
///
/// # Safety
/// package.loadlib entry, called on an adopted VM.
#[unsafe(no_mangle)]
pub unsafe extern "C-unwind" fn offset(l: *mut lua_State) -> c_int {
    unsafe {
        match (arena_of(l), lua_type(l, 1)) {
            (Some(arena), LUA_TTABLE | LUA_TFUNCTION | LUA_TUSERDATA | LUA_TTHREAD) => {
                let at = (lua_topointer(l, 1) as usize).wrapping_sub(arena.base as usize);
                lua_pushnumber(l, at as f64);
            }
            _ => lua_pushnil(l),
        }
    }
    1
}

/// Make the arena wc_heap_begin made on this thread the VM's allocator. False when the VM was
/// not built in it.
///
/// # Safety
/// package.loadlib entry, called once by the VM made after wc_heap_begin.
#[unsafe(no_mangle)]
pub unsafe extern "C-unwind" fn adopt(l: *mut lua_State) -> c_int {
    let arena = BUILDING.get();
    unsafe {
        let built = !arena.is_null() && (*arena).owns(l.cast());
        if built {
            BUILDING.set(null_mut());
            lua_setallocf(l, arena_alloc, arena.cast());
        }
        lua_pushboolean(l, built as c_int);
    }
    1
}

/// After a VM is made, adopted or not: this thread's allocations go to the CRT again. An arena
/// whose VM was not adopted goes now when empty, else with its last block.
#[unsafe(no_mangle)]
pub extern "C" fn wc_heap_end() {
    let arena = BUILDING.replace(null_mut());
    if arena.is_null() {
        return;
    }
    // SAFETY: no VM was adopted onto it; only the CRT hooks reach its blocks from here on.
    unsafe {
        if (*arena).live == 0 {
            release_arena(arena);
        } else {
            ABANDONED.lock().unwrap().push(arena as usize);
            ANY_ABANDONED.store(true, Ordering::Release);
        }
    }
}
