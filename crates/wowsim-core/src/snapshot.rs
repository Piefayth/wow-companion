//! Exact snapshot and restore of the native Lua 5.1 VM and Rust widget tree.
use crate::{tree::{Tree, TreeSnapshot}, vm::Simulator};
use mlua::{Error, RegistryKey, Result, Table};
use mlua_sys::lua51 as ffi;
use std::{
    collections::{HashMap, VecDeque},
    ffi::{CStr, c_int, c_void},
};

#[repr(C)]
#[derive(Clone, Copy)]
struct WowsimVmState {
    serial: u32,
    clock: ffi::lua_Number,
    ours: ffi::lua_Number,
    api: ffi::lua_Number,
    active: c_int,
    profile: c_int,
    hook: Option<ffi::lua_Hook>,
    hookmask: c_int,
    hookcount: c_int,
    main_stacksize: c_int,
    main_size_ci: c_int,
    cur_stacksize: c_int,
    cur_size_ci: c_int,
    strt_size: c_int,
}

unsafe extern "C" {
    fn wowsim_vm_state_get(L: *mut ffi::lua_State, out: *mut WowsimVmState);
    fn wowsim_vm_state_set(L: *mut ffi::lua_State, state: *const WowsimVmState);
    fn wowsim_is_lua_closure(L: *mut ffi::lua_State, idx: c_int) -> c_int;
    fn wowsim_gc_ptr(L: *mut ffi::lua_State, idx: c_int) -> *const c_void;
    fn wowsim_thread_is_dead(L: *mut ffi::lua_State, idx: c_int) -> c_int;
    fn wowsim_table_mut_seq(L: *mut ffi::lua_State, idx: c_int) -> u64;
    fn wowsim_table_set_mut_seq(L: *mut ffi::lua_State, idx: c_int, seq: u64);
    fn wowsim_table_caps(L: *mut ffi::lua_State, idx: c_int, nasize: *mut c_int, nhsize: *mut c_int);
    fn wowsim_table_resize(L: *mut ffi::lua_State, idx: c_int, nasize: c_int, nhsize: c_int);
}

const REGISTRY_KEYS: &[&CStr] = &[
    c"dispatch",
    c"handles",
    c"widget_mt",
    c"counter.profile",
    c"counter.library",
];

#[derive(Clone, Copy, PartialEq, Eq, Hash)]
enum SnapKey {
    Bool(bool),
    Num(u64),
    LightUserData(usize),
    Ref(u32),
}

#[derive(Clone, Copy)]
enum SnapVal {
    Nil,
    Bool(bool),
    Num(f64),
    LightUserData(usize),
    Ref(u32),
}

struct TableSnap {
    id: u32,
    mut_seq: u64,
    mt: Option<u32>,
    nasize: c_int,
    nhsize: c_int,
    entries: HashMap<SnapKey, SnapVal>,
}

struct ClosureSnap {
    id: u32,
    env: u32,
    upvals: Vec<SnapVal>,
}

struct UserDataSnap {
    id: u32,
    env: Option<u32>,
    mt: Option<u32>,
}

pub struct Snapshot {
    tree: TreeSnapshot,
    vm_state: WowsimVmState,
    anchor: RegistryKey,
    ptrs: Vec<usize>,
    ptr_to_id: HashMap<usize, u32>,
    tables: Vec<TableSnap>,
    closures: Vec<ClosureSnap>,
    userdata: Vec<UserDataSnap>,
    registry: Vec<(&'static CStr, SnapVal)>,
    string_mt: Option<u32>,
}

fn norm_num_bits(n: f64) -> u64 {
    if n == 0.0 {
        0.0f64.to_bits()
    } else {
        n.to_bits()
    }
}

struct Collector {
    ptrs: Vec<usize>,
    ptr_to_id: HashMap<usize, u32>,
    queue: VecDeque<(u32, c_int)>,
    live_thread: Option<String>,
}

impl Collector {
    fn new() -> Self {
        Self {
            ptrs: vec![0], // 1-based indexing matches Lua array anchor[id]
            ptr_to_id: HashMap::new(),
            queue: VecDeque::new(),
            live_thread: None,
        }
    }

    unsafe fn intern_gc(&mut self, l: *mut ffi::lua_State, anchor_idx: c_int, idx: c_int) -> u32 {
        unsafe {
            let ty = ffi::lua_type(l, idx);
            let ptr = wowsim_gc_ptr(l, idx) as usize;
            if let Some(&id) = self.ptr_to_id.get(&ptr) {
                return id;
            }
            let id = self.ptrs.len() as u32;
            self.ptrs.push(ptr);
            self.ptr_to_id.insert(ptr, id);
            ffi::lua_pushvalue(l, idx);
            ffi::lua_rawseti(l, anchor_idx, id as ffi::lua_Integer);
            match ty {
                ffi::LUA_TTABLE | ffi::LUA_TUSERDATA => self.queue.push_back((id, ty)),
                ffi::LUA_TFUNCTION if wowsim_is_lua_closure(l, idx) != 0 => {
                    self.queue.push_back((id, ty));
                }
                ffi::LUA_TTHREAD => {
                    if wowsim_thread_is_dead(l, idx) == 0 && self.live_thread.is_none() {
                        self.live_thread = Some(format!(
                            "cannot snapshot live coroutine (thread 0x{ptr:x})"
                        ));
                    }
                }
                _ => {}
            }
            id
        }
    }

    unsafe fn capture_val(
        &mut self,
        l: *mut ffi::lua_State,
        anchor_idx: c_int,
        idx: c_int,
    ) -> SnapVal {
        unsafe {
            match ffi::lua_type(l, idx) {
                ffi::LUA_TNIL | ffi::LUA_TNONE => SnapVal::Nil,
                ffi::LUA_TBOOLEAN => SnapVal::Bool(ffi::lua_toboolean(l, idx) != 0),
                ffi::LUA_TNUMBER => SnapVal::Num(ffi::lua_tonumber(l, idx)),
                ffi::LUA_TLIGHTUSERDATA => {
                    SnapVal::LightUserData(ffi::lua_touserdata(l, idx) as usize)
                }
                _ => SnapVal::Ref(self.intern_gc(l, anchor_idx, idx)),
            }
        }
    }

    unsafe fn capture_key(
        &mut self,
        l: *mut ffi::lua_State,
        anchor_idx: c_int,
        idx: c_int,
    ) -> SnapKey {
        unsafe {
            match ffi::lua_type(l, idx) {
                ffi::LUA_TBOOLEAN => SnapKey::Bool(ffi::lua_toboolean(l, idx) != 0),
                ffi::LUA_TNUMBER => SnapKey::Num(norm_num_bits(ffi::lua_tonumber(l, idx))),
                ffi::LUA_TLIGHTUSERDATA => {
                    SnapKey::LightUserData(ffi::lua_touserdata(l, idx) as usize)
                }
                _ => SnapKey::Ref(self.intern_gc(l, anchor_idx, idx)),
            }
        }
    }
}

unsafe fn read_key(
    l: *mut ffi::lua_State,
    idx: c_int,
    ptr_to_id: &HashMap<usize, u32>,
) -> Option<SnapKey> {
    unsafe {
        match ffi::lua_type(l, idx) {
            ffi::LUA_TBOOLEAN => Some(SnapKey::Bool(ffi::lua_toboolean(l, idx) != 0)),
            ffi::LUA_TNUMBER => Some(SnapKey::Num(norm_num_bits(ffi::lua_tonumber(l, idx)))),
            ffi::LUA_TLIGHTUSERDATA => {
                Some(SnapKey::LightUserData(ffi::lua_touserdata(l, idx) as usize))
            }
            _ => {
                let ptr = wowsim_gc_ptr(l, idx) as usize;
                ptr_to_id.get(&ptr).copied().map(SnapKey::Ref)
            }
        }
    }
}

unsafe fn val_matches(l: *mut ffi::lua_State, idx: c_int, expected: SnapVal, ptrs: &[usize]) -> bool {
    unsafe {
        match expected {
            SnapVal::Nil => ffi::lua_type(l, idx) == ffi::LUA_TNIL,
            SnapVal::Bool(b) => {
                ffi::lua_type(l, idx) == ffi::LUA_TBOOLEAN && (ffi::lua_toboolean(l, idx) != 0) == b
            }
            SnapVal::Num(n) => {
                if ffi::lua_type(l, idx) != ffi::LUA_TNUMBER {
                    return false;
                }
                let cur = ffi::lua_tonumber(l, idx);
                cur.to_bits() == n.to_bits() || (cur.is_nan() && n.is_nan())
            }
            SnapVal::LightUserData(p) => {
                ffi::lua_type(l, idx) == ffi::LUA_TLIGHTUSERDATA
                    && (ffi::lua_touserdata(l, idx) as usize) == p
            }
            SnapVal::Ref(id) => (wowsim_gc_ptr(l, idx) as usize) == ptrs[id as usize],
        }
    }
}

unsafe fn push_ref(l: *mut ffi::lua_State, anchor_idx: c_int, id: u32) {
    unsafe {
        ffi::lua_rawgeti(l, anchor_idx, id as ffi::lua_Integer);
    }
}

unsafe fn push_key(l: *mut ffi::lua_State, anchor_idx: c_int, key: SnapKey) {
    unsafe {
        match key {
            SnapKey::Bool(b) => ffi::lua_pushboolean(l, b as c_int),
            SnapKey::Num(bits) => ffi::lua_pushnumber(l, f64::from_bits(bits)),
            SnapKey::LightUserData(p) => ffi::lua_pushlightuserdata(l, p as *mut c_void),
            SnapKey::Ref(id) => push_ref(l, anchor_idx, id),
        }
    }
}

unsafe fn push_val(l: *mut ffi::lua_State, anchor_idx: c_int, val: SnapVal) {
    unsafe {
        match val {
            SnapVal::Nil => ffi::lua_pushnil(l),
            SnapVal::Bool(b) => ffi::lua_pushboolean(l, b as c_int),
            SnapVal::Num(n) => ffi::lua_pushnumber(l, n),
            SnapVal::LightUserData(p) => ffi::lua_pushlightuserdata(l, p as *mut c_void),
            SnapVal::Ref(id) => push_ref(l, anchor_idx, id),
        }
    }
}

impl Simulator {
    /// Capture the full mutable state of the widget tree and Lua 5.1 VM.
    pub fn snapshot(&self) -> Result<Snapshot> {
        let tree = self.lua.app_data_ref::<Tree>().unwrap().snapshot();
        let anchor_table = self.lua.create_table()?;
        let anchor = self.lua.create_registry_value(anchor_table.clone())?;

        let mut vm_state = WowsimVmState {
            serial: 0,
            clock: 0.0,
            ours: 0.0,
            api: 0.0,
            active: 0,
            profile: 0,
            hook: None,
            hookmask: 0,
            hookcount: 0,
            main_stacksize: 0,
            main_size_ci: 0,
            cur_stacksize: 0,
            cur_size_ci: 0,
            strt_size: 0,
        };
        let mut tables = Vec::new();
        let mut closures = Vec::new();
        let mut userdata = Vec::new();
        let mut registry = Vec::with_capacity(REGISTRY_KEYS.len());
        let mut string_mt = None;
        let mut collector = Collector::new();

        unsafe {
            self.lua.exec_raw::<()>(anchor_table, |l| {
                ffi::lua_checkstack(l, 16);
                let anchor_idx = ffi::lua_gettop(l);
                let top0 = anchor_idx;

                wowsim_vm_state_get(l, &mut vm_state);
                ffi::lua_sethook(l, None, 0, 0);
                // Reclaim unreachable objects (2 cycles to free __gc userdata) so weak tables capture only live state.
                ffi::lua_gc(l, ffi::LUA_GCCOLLECT, 0);
                ffi::lua_gc(l, ffi::LUA_GCCOLLECT, 0);
                // Re-capture stack/CallInfo/string-table capacities after GC so restore matches them byte-for-byte.
                let mut post_gc = vm_state;
                wowsim_vm_state_get(l, &mut post_gc);
                vm_state.main_stacksize = post_gc.main_stacksize;
                vm_state.main_size_ci = post_gc.main_size_ci;
                vm_state.cur_stacksize = post_gc.cur_stacksize;
                vm_state.cur_size_ci = post_gc.cur_size_ci;
                vm_state.strt_size = post_gc.strt_size;

                // Root 1: _G
                ffi::lua_pushvalue(l, ffi::LUA_GLOBALSINDEX);
                collector.intern_gc(l, anchor_idx, ffi::lua_gettop(l));
                ffi::lua_pop(l, 1);

                // Root 2: simulator-owned named registry entries
                for &key in REGISTRY_KEYS {
                    ffi::lua_getfield(l, ffi::LUA_REGISTRYINDEX, key.as_ptr());
                    let v = collector.capture_val(l, anchor_idx, ffi::lua_gettop(l));
                    ffi::lua_pop(l, 1);
                    registry.push((key, v));
                }

                // Root 3: string metatable
                ffi::lua_pushlstring(l, c"".as_ptr(), 0);
                if ffi::lua_getmetatable(l, -1) != 0 {
                    string_mt = Some(collector.intern_gc(l, anchor_idx, ffi::lua_gettop(l)));
                    ffi::lua_pop(l, 1);
                }
                ffi::lua_pop(l, 1);

                // BFS over all reachable tables, Lua closures, and userdata
                while let Some((id, ty)) = collector.queue.pop_front() {
                    push_ref(l, anchor_idx, id);
                    let obj_idx = ffi::lua_gettop(l);
                    match ty {
                        ffi::LUA_TTABLE => {
                            let mut_seq = wowsim_table_mut_seq(l, obj_idx);
                            let mut nasize = 0;
                            let mut nhsize = 0;
                            wowsim_table_caps(l, obj_idx, &mut nasize, &mut nhsize);
                            let mt = if ffi::lua_getmetatable(l, obj_idx) != 0 {
                                let mid = collector.intern_gc(l, anchor_idx, ffi::lua_gettop(l));
                                ffi::lua_pop(l, 1);
                                Some(mid)
                            } else {
                                None
                            };
                            let mut entries = HashMap::new();
                            ffi::lua_pushnil(l);
                            while ffi::lua_next(l, obj_idx) != 0 {
                                let k = collector.capture_key(l, anchor_idx, obj_idx + 1);
                                let v = collector.capture_val(l, anchor_idx, obj_idx + 2);
                                entries.insert(k, v);
                                ffi::lua_pop(l, 1);
                            }
                            tables.push(TableSnap {
                                id,
                                mut_seq,
                                mt,
                                nasize,
                                nhsize,
                                entries,
                            });
                        }
                        ffi::LUA_TFUNCTION => {
                            ffi::lua_getfenv(l, obj_idx);
                            let env = collector.intern_gc(l, anchor_idx, ffi::lua_gettop(l));
                            ffi::lua_pop(l, 1);
                            let mut upvals = Vec::new();
                            let mut n = 1;
                            while !ffi::lua_getupvalue(l, obj_idx, n).is_null() {
                                let v = collector.capture_val(l, anchor_idx, ffi::lua_gettop(l));
                                upvals.push(v);
                                ffi::lua_pop(l, 1);
                                n += 1;
                            }
                            closures.push(ClosureSnap { id, env, upvals });
                        }
                        ffi::LUA_TUSERDATA => {
                            ffi::lua_getfenv(l, obj_idx);
                            let env = if ffi::lua_type(l, -1) == ffi::LUA_TTABLE {
                                Some(collector.intern_gc(l, anchor_idx, ffi::lua_gettop(l)))
                            } else {
                                None
                            };
                            ffi::lua_pop(l, 1);
                            let mt = if ffi::lua_getmetatable(l, obj_idx) != 0 {
                                let mid = collector.intern_gc(l, anchor_idx, ffi::lua_gettop(l));
                                ffi::lua_pop(l, 1);
                                Some(mid)
                            } else {
                                None
                            };
                            userdata.push(UserDataSnap { id, env, mt });
                        }
                        _ => {}
                    }
                    ffi::lua_settop(l, top0);
                }

                wowsim_vm_state_set(l, &vm_state);
            })?;
        }

        if let Some(msg) = collector.live_thread {
            let _ = self.lua.remove_registry_value(anchor);
            return Err(Error::runtime(msg));
        }

        Ok(Snapshot {
            tree,
            vm_state,
            anchor,
            ptrs: collector.ptrs,
            ptr_to_id: collector.ptr_to_id,
            tables,
            closures,
            userdata,
            registry,
            string_mt,
        })
    }

    /// Restore the widget tree and Lua 5.1 VM to an exact prior snapshot.
    pub fn restore(&self, snap: &Snapshot) -> Result<()> {
        self.restore_with_gc(snap, false)
    }

    /// Restore the widget tree and Lua 5.1 VM, optionally running a full GC before restoring counters.
    pub fn restore_with_gc(&self, snap: &Snapshot, gc: bool) -> Result<()> {
        self.lua.app_data_mut::<Tree>().unwrap().restore(&snap.tree);
        let anchor_table: Table = self.lua.registry_value(&snap.anchor)?;

        unsafe {
            self.lua.exec_raw::<()>(anchor_table, |l| {
                ffi::lua_checkstack(l, 16);
                let anchor_idx = ffi::lua_gettop(l);
                let top0 = anchor_idx;

                ffi::lua_sethook(l, None, 0, 0);

                // 1. Restore simulator-owned named registry entries
                for &(key, expected) in &snap.registry {
                    ffi::lua_getfield(l, ffi::LUA_REGISTRYINDEX, key.as_ptr());
                    let same = val_matches(l, ffi::lua_gettop(l), expected, &snap.ptrs);
                    ffi::lua_pop(l, 1);
                    if !same {
                        push_val(l, anchor_idx, expected);
                        ffi::lua_setfield(l, ffi::LUA_REGISTRYINDEX, key.as_ptr());
                    }
                }

                // 2. Restore string metatable
                ffi::lua_pushlstring(l, c"".as_ptr(), 0);
                let str_idx = ffi::lua_gettop(l);
                let cur_mt = if ffi::lua_getmetatable(l, str_idx) != 0 {
                    let p = wowsim_gc_ptr(l, ffi::lua_gettop(l)) as usize;
                    ffi::lua_pop(l, 1);
                    Some(p)
                } else {
                    None
                };
                let exp_mt = snap.string_mt.map(|id| snap.ptrs[id as usize]);
                if cur_mt != exp_mt {
                    match snap.string_mt {
                        Some(id) => push_ref(l, anchor_idx, id),
                        None => ffi::lua_pushnil(l),
                    }
                    ffi::lua_setmetatable(l, str_idx);
                }
                ffi::lua_pop(l, 1);

                // 3. Restore mutated snapshotted tables (untouched tables skipped in O(1) via mut_seq)
                let mut to_set: Vec<(SnapKey, SnapVal)> = Vec::new();
                for ts in &snap.tables {
                    push_ref(l, anchor_idx, ts.id);
                    let t_idx = ffi::lua_gettop(l);
                    if wowsim_table_mut_seq(l, t_idx) == ts.mut_seq {
                        ffi::lua_settop(l, top0);
                        continue;
                    }

                    let cur_mt = if ffi::lua_getmetatable(l, t_idx) != 0 {
                        let p = wowsim_gc_ptr(l, ffi::lua_gettop(l)) as usize;
                        ffi::lua_pop(l, 1);
                        Some(p)
                    } else {
                        None
                    };
                    let exp_mt = ts.mt.map(|id| snap.ptrs[id as usize]);
                    if cur_mt != exp_mt {
                        match ts.mt {
                            Some(id) => push_ref(l, anchor_idx, id),
                            None => ffi::lua_pushnil(l),
                        }
                        ffi::lua_setmetatable(l, t_idx);
                    }

                    to_set.clear();
                    let mut matched = 0usize;
                    ffi::lua_pushnil(l);
                    while ffi::lua_next(l, t_idx) != 0 {
                        let key = read_key(l, t_idx + 1, &snap.ptr_to_id);
                        match key.and_then(|k| ts.entries.get(&k).map(|&v| (k, v))) {
                            Some((k, expected)) => {
                                if !val_matches(l, t_idx + 2, expected, &snap.ptrs) {
                                    to_set.push((k, expected));
                                }
                                matched += 1;
                            }
                            None => {
                                ffi::lua_pushvalue(l, t_idx + 1);
                                ffi::lua_pushnil(l);
                                ffi::lua_rawset(l, t_idx);
                            }
                        }
                        ffi::lua_pop(l, 1);
                    }
                    for &(k, v) in &to_set {
                        push_key(l, anchor_idx, k);
                        push_val(l, anchor_idx, v);
                        ffi::lua_rawset(l, t_idx);
                    }
                    if matched < ts.entries.len() {
                        for (&k, &v) in &ts.entries {
                            push_key(l, anchor_idx, k);
                            ffi::lua_rawget(l, t_idx);
                            let missing = ffi::lua_type(l, -1) == ffi::LUA_TNIL;
                            ffi::lua_pop(l, 1);
                            if missing {
                                push_key(l, anchor_idx, k);
                                push_val(l, anchor_idx, v);
                                ffi::lua_rawset(l, t_idx);
                            }
                        }
                    }
                    wowsim_table_resize(l, t_idx, ts.nasize, ts.nhsize);
                    wowsim_table_set_mut_seq(l, t_idx, ts.mut_seq);
                    ffi::lua_settop(l, top0);
                }

                // 4. Restore all snapshotted Lua closures (environment and upvalues)
                for cs in &snap.closures {
                    push_ref(l, anchor_idx, cs.id);
                    let f_idx = ffi::lua_gettop(l);

                    ffi::lua_getfenv(l, f_idx);
                    let cur_env = wowsim_gc_ptr(l, ffi::lua_gettop(l)) as usize;
                    ffi::lua_pop(l, 1);
                    if cur_env != snap.ptrs[cs.env as usize] {
                        push_ref(l, anchor_idx, cs.env);
                        ffi::lua_setfenv(l, f_idx);
                    }

                    for (i, &expected) in cs.upvals.iter().enumerate() {
                        let n = (i + 1) as c_int;
                        if !ffi::lua_getupvalue(l, f_idx, n).is_null() {
                            let same = val_matches(l, ffi::lua_gettop(l), expected, &snap.ptrs);
                            ffi::lua_pop(l, 1);
                            if !same {
                                push_val(l, anchor_idx, expected);
                                ffi::lua_setupvalue(l, f_idx, n);
                            }
                        }
                    }
                    ffi::lua_settop(l, top0);
                }

                // 5. Restore userdata environments and metatables
                for us in &snap.userdata {
                    push_ref(l, anchor_idx, us.id);
                    let u_idx = ffi::lua_gettop(l);

                    if let Some(env_id) = us.env {
                        ffi::lua_getfenv(l, u_idx);
                        let cur_env = wowsim_gc_ptr(l, ffi::lua_gettop(l)) as usize;
                        ffi::lua_pop(l, 1);
                        if cur_env != snap.ptrs[env_id as usize] {
                            push_ref(l, anchor_idx, env_id);
                            ffi::lua_setfenv(l, u_idx);
                        }
                    }

                    let cur_mt = if ffi::lua_getmetatable(l, u_idx) != 0 {
                        let p = wowsim_gc_ptr(l, ffi::lua_gettop(l)) as usize;
                        ffi::lua_pop(l, 1);
                        Some(p)
                    } else {
                        None
                    };
                    let exp_mt = us.mt.map(|id| snap.ptrs[id as usize]);
                    if cur_mt != exp_mt {
                        match us.mt {
                            Some(id) => push_ref(l, anchor_idx, id),
                            None => ffi::lua_pushnil(l),
                        }
                        ffi::lua_setmetatable(l, u_idx);
                    }
                    ffi::lua_settop(l, top0);
                }

                // 6. Restart GC in case a test stopped it, and optionally collect (2 cycles for __gc userdata)
                ffi::lua_gc(l, ffi::LUA_GCRESTART, 0);
                if gc {
                    ffi::lua_gc(l, ffi::LUA_GCCOLLECT, 0);
                    ffi::lua_gc(l, ffi::LUA_GCCOLLECT, 0);
                }

                // 7. Restore VM serial, instruction/API counters, and debug hook
                wowsim_vm_state_set(l, &snap.vm_state);
            })?;
        }
        Ok(())
    }
}
