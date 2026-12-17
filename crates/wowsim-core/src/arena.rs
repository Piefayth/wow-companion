//! Fixed-base virtual memory arena and `lua_Alloc` implementation.
//!
//! Every allocation made by the Lua 5.1.5 VM (including `lua_State`, `global_State`,
//! tables, strings, closures, upvalues, stacks, CallInfo arrays, userdata, and coroutines)
//! lives inside one reserved virtual address range `[base, base + reserved)`.
//!
//! Snapshotting copies the allocator metadata and the active prefix `[0 .. bump + SENTINEL_BYTES)`.
//! Restoring copies those exact bytes back to the exact same virtual addresses, so every
//! internal Lua pointer, table layout, hash chain, string table, registry slot, metatable,
//! RNG state, GC counter, and coroutine is restored byte-for-byte.

use std::{ffi::c_void, mem::size_of, ptr};

/// Header, footer, and free-list link word width (8 bytes on 64-bit).
const WORD: usize = size_of::<u64>();
/// Block alignment (16 bytes): matches x64 Windows ABI alignment (>= Lua 5.1's 8-byte
/// `L_Umaxalign`) and leaves 4 zero low bits in every block size for header flags.
const ALIGN: usize = 2 * WORD;
/// Header offset within a block: word 0 is the previous block's footer (or payload tail
/// while the previous block is in use); word 1 is this block's header.
const HEADER_OFF: usize = WORD;
/// Payload / free-list `next` link offset within a block (word 2).
const PAYLOAD_OFF: usize = 2 * WORD;
/// Free-list `prev` link offset within a free block (word 3).
const PREV_OFF: usize = 3 * WORD;
/// Smallest allocatable block (32 bytes): prev-footer slot + header + next + prev links.
const MIN_BLOCK: usize = 4 * WORD;
/// End-of-arena sentinel size (16 bytes): trailing footer slot + sentinel header word.
const SENTINEL_BYTES: usize = 2 * WORD;

const IN_USE: u64 = 1 << 0;
const PREV_IN_USE: u64 = 1 << 1;
const SIZE_MASK: u64 = !(ALIGN as u64 - 1);
const NONE: u64 = u64::MAX;

/// Exact `ALIGN`-byte bins cover `[MIN_BLOCK ..= SMALL_MAX]` (32..=512 B, covering Lua 5.1's
/// fixed-size GC objects: Table, TString, Closure, Proto, CallInfo). Larger blocks use
/// `LARGE_SUBBINS_PER_POW2` half-power bins per power of two up to `1 << MAX_RESERVE_LOG2`
/// (128 TiB, the Windows x64 user-mode virtual address ceiling).
const SMALL_MAX_LOG2: usize = 9;
const SMALL_MAX: usize = 1 << SMALL_MAX_LOG2;
const SMALL_BINS: usize = (SMALL_MAX - MIN_BLOCK) / ALIGN + 1;
const MAX_RESERVE_LOG2: usize = 47;
const MAX_RESERVE: usize = 1usize << MAX_RESERVE_LOG2;
const LARGE_SUBBINS_PER_POW2: usize = 2;
const NUM_BINS: usize =
    SMALL_BINS + (MAX_RESERVE_LOG2 - SMALL_MAX_LOG2) * LARGE_SUBBINS_PER_POW2 + 1;
const _: () = assert!(NUM_BINS <= u128::BITS as usize);

#[cfg(windows)]
mod os {
    use std::{ffi::c_void, mem::size_of, ptr};

    const MEM_COMMIT: u32 = 0x1000;
    const MEM_RESERVE: u32 = 0x2000;
    const MEM_RELEASE: u32 = 0x8000;
    const PAGE_NOACCESS: u32 = 0x01;
    const PAGE_READWRITE: u32 = 0x04;

    const JOB_OBJECT_EXTENDED_LIMIT_INFORMATION: u32 = 9;
    const JOB_OBJECT_LIMIT_PROCESS_MEMORY: u32 = 0x100;
    const JOB_OBJECT_LIMIT_JOB_MEMORY: u32 = 0x200;

    #[repr(C)]
    struct SystemInfo {
        oem_id: u32,
        page_size: u32,
        min_app_addr: *mut c_void,
        max_app_addr: *mut c_void,
        active_processor_mask: usize,
        number_of_processors: u32,
        processor_type: u32,
        allocation_granularity: u32,
        processor_level: u16,
        processor_revision: u16,
    }

    #[repr(C)]
    #[derive(Default)]
    struct JobObjectBasicLimitInformation {
        per_process_user_time_limit: i64,
        per_job_user_time_limit: i64,
        limit_flags: u32,
        minimum_working_set_size: usize,
        maximum_working_set_size: usize,
        active_process_limit: u32,
        affinity: usize,
        priority_class: u32,
        scheduling_class: u32,
    }

    #[repr(C)]
    #[derive(Default)]
    struct JobObjectExtendedLimitInformation {
        basic: JobObjectBasicLimitInformation,
        io_counters: [u64; 6],
        process_memory_limit: usize,
        job_memory_limit: usize,
        peak_process_memory_used: usize,
        peak_job_memory_used: usize,
    }

    #[repr(C)]
    #[derive(Default)]
    struct MemoryStatusEx {
        length: u32,
        memory_load: u32,
        total_phys: u64,
        avail_phys: u64,
        total_page_file: u64,
        avail_page_file: u64,
        total_virtual: u64,
        avail_virtual: u64,
        avail_extended_virtual: u64,
    }

    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn VirtualAlloc(
            address: *mut c_void,
            size: usize,
            alloc_type: u32,
            protect: u32,
        ) -> *mut c_void;
        fn VirtualFree(address: *mut c_void, size: usize, free_type: u32) -> i32;
        fn GetSystemInfo(info: *mut SystemInfo);
        fn QueryInformationJobObject(
            job: *mut c_void,
            class: u32,
            info: *mut c_void,
            length: u32,
            return_length: *mut u32,
        ) -> i32;
        fn GlobalMemoryStatusEx(status: *mut MemoryStatusEx) -> i32;
    }

    pub fn commit_granularity() -> usize {
        let mut info = SystemInfo {
            oem_id: 0,
            page_size: 0,
            min_app_addr: ptr::null_mut(),
            max_app_addr: ptr::null_mut(),
            active_processor_mask: 0,
            number_of_processors: 0,
            processor_type: 0,
            allocation_granularity: 0,
            processor_level: 0,
            processor_revision: 0,
        };
        unsafe { GetSystemInfo(&mut info) };
        info.allocation_granularity as usize
    }

    /// Query the current process's Job Object commit limit (`ProcessMemoryLimit` /
    /// `JobMemoryLimit`). When not constrained by a Job Object, fall back to installed
    /// physical memory (`GlobalMemoryStatusEx::ullTotalPhys`). `MEM_RESERVE` consumes zero
    /// commit charge and zero physical RAM until pages are committed.
    pub fn reserve_limit() -> usize {
        let mut info = JobObjectExtendedLimitInformation::default();
        let ok = unsafe {
            QueryInformationJobObject(
                ptr::null_mut(),
                JOB_OBJECT_EXTENDED_LIMIT_INFORMATION,
                (&raw mut info).cast(),
                size_of::<JobObjectExtendedLimitInformation>() as u32,
                ptr::null_mut(),
            )
        };
        if ok != 0 {
            let flags = info.basic.limit_flags;
            let mut limit = None;
            if (flags & JOB_OBJECT_LIMIT_PROCESS_MEMORY) != 0 && info.process_memory_limit > 0 {
                limit = Some(info.process_memory_limit);
            }
            if (flags & JOB_OBJECT_LIMIT_JOB_MEMORY) != 0 && info.job_memory_limit > 0 {
                limit = Some(limit.map_or(info.job_memory_limit, |a: usize| a.min(info.job_memory_limit)));
            }
            if let Some(bytes) = limit {
                return bytes;
            }
        }
        let mut mem = MemoryStatusEx {
            length: size_of::<MemoryStatusEx>() as u32,
            ..MemoryStatusEx::default()
        };
        let ok = unsafe { GlobalMemoryStatusEx(&mut mem) };
        assert!(ok != 0 && mem.total_phys > 0, "GlobalMemoryStatusEx failed");
        mem.total_phys as usize
    }

    pub fn reserve(size: usize) -> *mut u8 {
        let p = unsafe { VirtualAlloc(ptr::null_mut(), size, MEM_RESERVE, PAGE_NOACCESS) };
        assert!(!p.is_null(), "VirtualAlloc(MEM_RESERVE, {size}) failed");
        p.cast()
    }

    pub fn commit(ptr: *mut u8, size: usize) -> bool {
        let p = unsafe { VirtualAlloc(ptr.cast(), size, MEM_COMMIT, PAGE_READWRITE) };
        !p.is_null()
    }

    pub fn release(base: *mut u8) {
        let ok = unsafe { VirtualFree(base.cast(), 0, MEM_RELEASE) };
        debug_assert!(ok != 0, "VirtualFree(MEM_RELEASE) failed");
    }
}

#[derive(Clone, Copy)]
struct AllocMeta {
    bump: usize,
    bitmap: u128,
    bins: [u64; NUM_BINS],
}

pub struct ArenaSnapshot {
    base: usize,
    meta: AllocMeta,
    bytes: Vec<u8>,
}

impl ArenaSnapshot {
    pub fn byte_len(&self) -> usize {
        self.bytes.len()
    }
}

pub struct Arena {
    base: *mut u8,
    reserved: usize,
    committed: usize,
    granularity: usize,
    meta: AllocMeta,
}

impl Arena {
    pub fn new() -> Self {
        let granularity = os::commit_granularity();
        let reserved = Self::align_up(os::reserve_limit().min(MAX_RESERVE), granularity)
            .max(granularity);
        let base = os::reserve(reserved);
        assert!(
            os::commit(base, granularity),
            "VirtualAlloc(MEM_COMMIT) initial chunk failed"
        );
        let mut arena = Self {
            base,
            reserved,
            committed: granularity,
            granularity,
            meta: AllocMeta {
                bump: 0,
                bitmap: 0,
                bins: [NONE; NUM_BINS],
            },
        };
        unsafe {
            arena.write_sentinel(0);
        }
        arena
    }

    pub fn base_addr(&self) -> usize {
        self.base as usize
    }

    pub fn reserved_bytes(&self) -> usize {
        self.reserved
    }

    pub fn committed_bytes(&self) -> usize {
        self.committed
    }

    pub fn active_bytes(&self) -> usize {
        self.meta.bump + SENTINEL_BYTES
    }

    pub fn snapshot(&self) -> ArenaSnapshot {
        let len = self.meta.bump + SENTINEL_BYTES;
        let mut bytes = Vec::with_capacity(len);
        unsafe {
            ptr::copy_nonoverlapping(self.base, bytes.as_mut_ptr(), len);
            bytes.set_len(len);
        }
        ArenaSnapshot {
            base: self.base as usize,
            meta: self.meta,
            bytes,
        }
    }

    pub fn restore(&mut self, snap: &ArenaSnapshot) {
        assert_eq!(
            snap.base, self.base as usize,
            "cannot restore arena snapshot taken from a different Simulator"
        );
        assert!(
            self.committed >= snap.bytes.len(),
            "arena committed size {} smaller than snapshot {}",
            self.committed,
            snap.bytes.len()
        );
        unsafe {
            ptr::copy_nonoverlapping(snap.bytes.as_ptr(), self.base, snap.bytes.len());
        }
        self.meta = snap.meta;
    }

    #[inline]
    fn align_up(n: usize, align: usize) -> usize {
        (n + (align - 1)) & !(align - 1)
    }

    #[inline]
    fn block_size(nsize: usize) -> usize {
        Self::align_up(nsize.saturating_add(WORD), ALIGN).max(MIN_BLOCK)
    }

    #[inline]
    fn bin_of(size: usize) -> usize {
        debug_assert!(size >= MIN_BLOCK && size % ALIGN == 0);
        if size <= SMALL_MAX {
            (size - MIN_BLOCK) / ALIGN
        } else {
            let log = size.ilog2() as usize;
            let sub = (size >> (log - 1)) & 1;
            (SMALL_BINS + (log - SMALL_MAX_LOG2) * LARGE_SUBBINS_PER_POW2 + sub).min(NUM_BINS - 1)
        }
    }

    fn ensure_committed(&mut self, needed: usize) -> bool {
        if needed <= self.committed {
            return true;
        }
        if needed > self.reserved {
            return false;
        }
        let target = Self::align_up(needed, self.granularity).min(self.reserved);
        let delta = target - self.committed;
        if !os::commit(unsafe { self.base.add(self.committed) }, delta) {
            return false;
        }
        self.committed = target;
        true
    }

    #[inline]
    unsafe fn read_u64(&self, off: usize) -> u64 {
        unsafe { ptr::read(self.base.add(off).cast::<u64>()) }
    }

    #[inline]
    unsafe fn write_u64(&mut self, off: usize, val: u64) {
        unsafe { ptr::write(self.base.add(off).cast::<u64>(), val) }
    }

    #[inline]
    unsafe fn read_header(&self, b: usize) -> u64 {
        unsafe { self.read_u64(b + HEADER_OFF) }
    }

    #[inline]
    unsafe fn write_header(&mut self, b: usize, val: u64) {
        unsafe { self.write_u64(b + HEADER_OFF, val) }
    }

    #[inline]
    unsafe fn write_sentinel(&mut self, bump: usize) {
        unsafe { self.write_header(bump, IN_USE | PREV_IN_USE) }
    }

    #[inline]
    unsafe fn unlink(&mut self, b: usize, size: usize) {
        let bin = Self::bin_of(size);
        let next = unsafe { self.read_u64(b + PAYLOAD_OFF) };
        let prev = unsafe { self.read_u64(b + PREV_OFF) };
        if prev == NONE {
            self.meta.bins[bin] = next;
            if next == NONE {
                self.meta.bitmap &= !(1u128 << bin);
            }
        } else {
            unsafe { self.write_u64(prev as usize + PAYLOAD_OFF, next) };
        }
        if next != NONE {
            unsafe { self.write_u64(next as usize + PREV_OFF, prev) };
        }
    }

    #[inline]
    unsafe fn insert_free(&mut self, b: usize, size: usize) {
        let bin = Self::bin_of(size);
        let head = self.meta.bins[bin];
        unsafe {
            self.write_header(b, size as u64 | PREV_IN_USE);
            self.write_u64(b + PAYLOAD_OFF, head);
            self.write_u64(b + PREV_OFF, NONE);
            self.write_u64(b + size, size as u64);
            let next_hdr = self.read_header(b + size);
            self.write_header(b + size, next_hdr & !PREV_IN_USE);
        }
        if head != NONE {
            unsafe { self.write_u64(head as usize + PREV_OFF, b as u64) };
        }
        self.meta.bins[bin] = b as u64;
        self.meta.bitmap |= 1u128 << bin;
    }

    unsafe fn find_free(&self, need: usize) -> Option<(usize, usize)> {
        let start = Self::bin_of(need);
        if start >= SMALL_BINS && ((self.meta.bitmap >> start) & 1) != 0 {
            let mut cur = self.meta.bins[start];
            while cur != NONE {
                let b = cur as usize;
                let size = (unsafe { self.read_header(b) } & SIZE_MASK) as usize;
                if size >= need {
                    return Some((b, size));
                }
                cur = unsafe { self.read_u64(b + PAYLOAD_OFF) };
            }
            if start + 1 >= NUM_BINS {
                return None;
            }
            let mask = self.meta.bitmap & (!0u128 << (start + 1));
            if mask == 0 {
                return None;
            }
            let bin = mask.trailing_zeros() as usize;
            let b = self.meta.bins[bin] as usize;
            let size = (unsafe { self.read_header(b) } & SIZE_MASK) as usize;
            return Some((b, size));
        }
        let mask = self.meta.bitmap & (!0u128 << start);
        if mask == 0 {
            return None;
        }
        let bin = mask.trailing_zeros() as usize;
        let b = self.meta.bins[bin] as usize;
        let size = (unsafe { self.read_header(b) } & SIZE_MASK) as usize;
        Some((b, size))
    }

    pub unsafe fn alloc(&mut self, nsize: usize) -> *mut c_void {
        let need = Self::block_size(nsize);
        if let Some((b, bsize)) = unsafe { self.find_free(need) } {
            unsafe {
                self.unlink(b, bsize);
                let rem = bsize - need;
                if rem >= MIN_BLOCK {
                    self.write_header(b, need as u64 | IN_USE | PREV_IN_USE);
                    self.insert_free(b + need, rem);
                } else {
                    self.write_header(b, bsize as u64 | IN_USE | PREV_IN_USE);
                    let next_hdr = self.read_header(b + bsize);
                    self.write_header(b + bsize, next_hdr | PREV_IN_USE);
                }
                return self.base.add(b + PAYLOAD_OFF).cast();
            }
        }
        let b = self.meta.bump;
        let new_bump = match b.checked_add(need) {
            Some(v) => v,
            None => return ptr::null_mut(),
        };
        let end = match new_bump.checked_add(SENTINEL_BYTES) {
            Some(v) => v,
            None => return ptr::null_mut(),
        };
        if !self.ensure_committed(end) {
            return ptr::null_mut();
        }
        unsafe {
            self.write_header(b, need as u64 | IN_USE | PREV_IN_USE);
            self.write_sentinel(new_bump);
            self.meta.bump = new_bump;
            self.base.add(b + PAYLOAD_OFF).cast()
        }
    }

    pub unsafe fn free(&mut self, ptr: *mut c_void) {
        if ptr.is_null() {
            return;
        }
        let mut b = (ptr as usize - self.base as usize) - PAYLOAD_OFF;
        let hdr = unsafe { self.read_header(b) };
        debug_assert!((hdr & IN_USE) != 0, "double free in Lua arena");
        let mut size = (hdr & SIZE_MASK) as usize;
        if (hdr & PREV_IN_USE) == 0 {
            let prev_size = unsafe { self.read_u64(b) } as usize;
            let prev = b - prev_size;
            unsafe { self.unlink(prev, prev_size) };
            b = prev;
            size += prev_size;
        }
        let next = b + size;
        let next_hdr = unsafe { self.read_header(next) };
        if (next_hdr & IN_USE) == 0 {
            let next_size = (next_hdr & SIZE_MASK) as usize;
            unsafe { self.unlink(next, next_size) };
            size += next_size;
        }
        if b + size == self.meta.bump {
            self.meta.bump = b;
            unsafe { self.write_sentinel(b) };
        } else {
            unsafe { self.insert_free(b, size) };
        }
    }

    pub unsafe fn realloc(
        &mut self,
        ptr: *mut c_void,
        osize: usize,
        nsize: usize,
    ) -> *mut c_void {
        if nsize == 0 {
            unsafe { self.free(ptr) };
            return ptr::null_mut();
        }
        if ptr.is_null() {
            return unsafe { self.alloc(nsize) };
        }
        let b = (ptr as usize - self.base as usize) - PAYLOAD_OFF;
        let hdr = unsafe { self.read_header(b) };
        debug_assert!((hdr & IN_USE) != 0, "realloc on freed arena block");
        let cur_size = (hdr & SIZE_MASK) as usize;
        let prev_flag = hdr & PREV_IN_USE;
        let need = Self::block_size(nsize);

        if need <= cur_size {
            let rem = cur_size - need;
            if rem >= MIN_BLOCK {
                unsafe {
                    self.write_header(b, need as u64 | IN_USE | prev_flag);
                    let r = b + need;
                    let mut rsize = rem;
                    let next = b + cur_size;
                    let next_hdr = self.read_header(next);
                    if (next_hdr & IN_USE) == 0 {
                        let next_size = (next_hdr & SIZE_MASK) as usize;
                        self.unlink(next, next_size);
                        rsize += next_size;
                    }
                    if r + rsize == self.meta.bump {
                        self.meta.bump = r;
                        self.write_sentinel(r);
                    } else {
                        self.insert_free(r, rsize);
                    }
                }
            }
            return ptr;
        }

        if b + cur_size == self.meta.bump {
            let new_bump = match b.checked_add(need) {
                Some(v) => v,
                None => return ptr::null_mut(),
            };
            let end = match new_bump.checked_add(SENTINEL_BYTES) {
                Some(v) => v,
                None => return ptr::null_mut(),
            };
            if !self.ensure_committed(end) {
                return ptr::null_mut();
            }
            unsafe {
                self.write_header(b, need as u64 | IN_USE | prev_flag);
                self.write_sentinel(new_bump);
            }
            self.meta.bump = new_bump;
            return ptr;
        }

        let next = b + cur_size;
        let next_hdr = unsafe { self.read_header(next) };
        if (next_hdr & IN_USE) == 0 {
            let next_size = (next_hdr & SIZE_MASK) as usize;
            let combined = cur_size + next_size;
            if combined >= need {
                unsafe {
                    self.unlink(next, next_size);
                    let rem = combined - need;
                    if rem >= MIN_BLOCK {
                        self.write_header(b, need as u64 | IN_USE | prev_flag);
                        self.insert_free(b + need, rem);
                    } else {
                        self.write_header(b, combined as u64 | IN_USE | prev_flag);
                        let after = b + combined;
                        let after_hdr = self.read_header(after);
                        self.write_header(after, after_hdr | PREV_IN_USE);
                    }
                }
                return ptr;
            }
        }

        let new_ptr = unsafe { self.alloc(nsize) };
        if new_ptr.is_null() {
            return ptr::null_mut();
        }
        unsafe {
            ptr::copy_nonoverlapping(ptr.cast::<u8>(), new_ptr.cast::<u8>(), osize.min(nsize));
            self.free(ptr);
        }
        new_ptr
    }
}

impl Drop for Arena {
    fn drop(&mut self) {
        os::release(self.base);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn verify_invariants(arena: &Arena) {
        let mut off = 0usize;
        let mut prev_in_use = true;
        let mut free_count = 0usize;
        while off < arena.meta.bump {
            let hdr = unsafe { arena.read_header(off) };
            let size = (hdr & SIZE_MASK) as usize;
            let in_use = (hdr & IN_USE) != 0;
            let flag_prev = (hdr & PREV_IN_USE) != 0;
            assert!(size >= MIN_BLOCK && size % ALIGN == 0, "bad size {size} at {off}");
            assert_eq!(flag_prev, prev_in_use, "PREV_IN_USE mismatch at {off}");
            assert!(in_use || prev_in_use, "uncoalesced adjacent free blocks at {off}");
            if !in_use {
                let footer = unsafe { arena.read_u64(off + size) } as usize;
                assert_eq!(footer, size, "footer mismatch at {off}");
                free_count += 1;
            }
            prev_in_use = in_use;
            off += size;
        }
        assert_eq!(off, arena.meta.bump);
        assert!(prev_in_use, "top block before bump must not be free");
        let sentinel = unsafe { arena.read_header(arena.meta.bump) };
        assert_eq!(sentinel, IN_USE | PREV_IN_USE);

        // Verify free lists match bitmap and contain exactly `free_count` blocks.
        let mut listed = 0usize;
        for bin in 0..NUM_BINS {
            let bit = ((arena.meta.bitmap >> bin) & 1) != 0;
            let mut cur = arena.meta.bins[bin];
            assert_eq!(bit, cur != NONE, "bitmap mismatch at bin {bin}");
            let mut prev = NONE;
            while cur != NONE {
                let b = cur as usize;
                let hdr = unsafe { arena.read_header(b) };
                assert_eq!(hdr & IN_USE, 0);
                let size = (hdr & SIZE_MASK) as usize;
                assert_eq!(Arena::bin_of(size), bin);
                assert_eq!(unsafe { arena.read_u64(b + PREV_OFF) }, prev);
                prev = cur;
                cur = unsafe { arena.read_u64(b + PAYLOAD_OFF) };
                listed += 1;
            }
        }
        assert_eq!(listed, free_count);
    }

    #[test]
    fn arena_oom_preserves_live_blocks_and_runtime_reserve() {
        let mut arena = Arena::new();
        assert!(arena.reserved_bytes() >= arena.granularity);
        assert_eq!(arena.reserved_bytes() % arena.granularity, 0);
        assert_eq!(arena.active_bytes(), SENTINEL_BYTES);

        let p = unsafe { arena.alloc(128) } as *mut u8;
        assert!(!p.is_null());
        unsafe { ptr::write_bytes(p, 0x5A, 128) };

        let over = arena.reserved_bytes() + 1;
        assert!(unsafe { arena.alloc(over) }.is_null());
        assert!(unsafe { arena.realloc(p.cast(), 128, over) }.is_null());
        assert!(unsafe { std::slice::from_raw_parts(p, 128) }.iter().all(|&b| b == 0x5A));
        verify_invariants(&arena);

        unsafe { arena.free(p.cast()) };
        assert_eq!(arena.active_bytes(), SENTINEL_BYTES);
        verify_invariants(&arena);
    }

    #[test]
    fn arena_alloc_realloc_coalesce_and_snapshot_restore() {
        let mut arena = Arena::new();
        let mut live: Vec<(*mut u8, usize, u8)> = Vec::new();
        let mut rng: u64 = 0x1234_5678_9abc_def0;
        let mut next = || {
            rng = rng.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            rng
        };

        for step in 0..400 {
            let op = next() % 3;
            if op == 0 || live.is_empty() {
                let sz = match next() % 5 {
                    0 => ((next() % 24) + 1) as usize,
                    1 => ((next() % 500) + 1) as usize,
                    2 => ((next() % 4096) + 512) as usize,
                    3 => ((next() % 32768) + 4096) as usize,
                    _ => 100_000,
                };
                let p = unsafe { arena.realloc(ptr::null_mut(), 0, sz) } as *mut u8;
                assert!(!p.is_null());
                assert_eq!(p as usize % ALIGN, 0);
                let tag = (step & 0xff) as u8;
                unsafe { ptr::write_bytes(p, tag, sz) };
                live.push((p, sz, tag));
            } else if op == 1 {
                let idx = (next() as usize) % live.len();
                let (p, sz, tag) = live.swap_remove(idx);
                let slice = unsafe { std::slice::from_raw_parts(p, sz) };
                assert!(slice.iter().all(|&b| b == tag));
                unsafe { arena.realloc(p.cast(), sz, 0) };
            } else {
                let idx = (next() as usize) % live.len();
                let (p, old_sz, tag) = live[idx];
                let new_sz = ((next() % 8192) + 1) as usize;
                let np = unsafe { arena.realloc(p.cast(), old_sz, new_sz) } as *mut u8;
                assert!(!np.is_null());
                assert_eq!(np as usize % ALIGN, 0);
                let keep = old_sz.min(new_sz);
                let slice = unsafe { std::slice::from_raw_parts(np, keep) };
                assert!(slice.iter().all(|&b| b == tag));
                unsafe { ptr::write_bytes(np, tag, new_sz) };
                live[idx] = (np, new_sz, tag);
            }
            verify_invariants(&arena);
        }

        let snap = arena.snapshot();
        let saved_live = live.clone();

        // Heavily mutate and grow the arena after snapshot.
        for _ in 0..200 {
            let sz = ((next() % 16384) + 16) as usize;
            let p = unsafe { arena.realloc(ptr::null_mut(), 0, sz) } as *mut u8;
            unsafe { ptr::write_bytes(p, 0xAA, sz) };
            live.push((p, sz, 0xAA));
        }
        for (p, sz, _) in live.drain(..) {
            unsafe { arena.realloc(p.cast(), sz, 0) };
        }
        verify_invariants(&arena);
        assert_eq!(arena.meta.bump, 0);

        // Restore snapshot: every prior pointer and byte must be back at the exact same address.
        arena.restore(&snap);
        verify_invariants(&arena);
        for (p, sz, tag) in &saved_live {
            let slice = unsafe { std::slice::from_raw_parts(*p, *sz) };
            assert!(slice.iter().all(|&b| b == *tag));
        }
        // Free everything from restored state and confirm bump returns to 0.
        for (p, sz, _) in saved_live {
            unsafe { arena.realloc(p.cast(), sz, 0) };
        }
        verify_invariants(&arena);
        assert_eq!(arena.meta.bump, 0);
    }
}
