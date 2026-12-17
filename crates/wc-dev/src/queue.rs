//! Cross-process slot locks using Windows `Global\` named mutexes: zero polling, OS-enforced release on crash.
//! Two disjoint lock classes with strict acyclic order `queue -> cargo`:
//! - Queue slots (`QUEUE_SLOTS` concurrent jobs machine-wide, `Global\<ns>-slot-<0..N-1>`).
//! - Cargo slot (1 Cargo invocation at a time machine-wide, `Global\<ns>-cargo-0`).
//! Queue admission exports `WC_DEV_QUEUE_HELD` and refuses nested `wc-dev queue` or entering while
//! `WC_DEV_CARGO_HELD` is set. Cargo admission exports `WC_DEV_CARGO_HELD` and refuses nested Cargo.
//! Thus the Cargo slot is never held while waiting for a queue slot (no deadlock).
use anyhow::{Context, Result, bail, ensure};
use std::{
    ffi::{OsString, c_void},
    io,
    marker::PhantomData,
    mem::size_of,
    os::windows::io::{AsRawHandle, FromRawHandle, OwnedHandle, RawHandle},
    ptr::null_mut,
};

// 5 concurrent queued jobs: measured 2026-12-15 with 3 slots busy, the swarm running, and the game open
// (24 logical CPUs at 35% busy, 10.3 of 32 GiB free, 13 jobs waiting 1-4 minutes; tests are mostly
// single-threaded, and each job runs below normal priority under wc-dev's memory caps).
pub const QUEUE_SLOTS: usize = 5;
// CLAUDE.md forbids parallel Cargo invocations machine-wide.
const CARGO_SLOTS: usize = 1;
pub const QUEUE_HELD_ENV: &str = "WC_DEV_QUEUE_HELD";
pub const CARGO_HELD_ENV: &str = "WC_DEV_CARGO_HELD";
const WAIT_ABANDONED_0: u32 = 0x80;
const INFINITE: u32 = u32::MAX;
const SDDL_REVISION_1: u32 = 1;
const SYNCHRONIZE: u32 = 0x0010_0000;
// Grant SYNCHRONIZE (0x00100000) to Authenticated Users with a Medium mandatory label
// (NO_WRITE_UP) so Medium+ callers across sessions share the lock without exposing WRITE_DAC to Low.
const MUTEX_SDDL: &str = "D:(A;;0x00100000;;;AU)S:(ML;;NW;;;ME)";

#[repr(C)]
struct SecurityAttributes {
    length: u32,
    descriptor: *mut c_void,
    inherit: i32,
}

#[link(name = "advapi32")]
unsafe extern "system" {
    fn ConvertStringSecurityDescriptorToSecurityDescriptorW(
        string_sd: *const u16,
        revision: u32,
        sd: *mut *mut c_void,
        sd_size: *mut u32,
    ) -> i32;
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn CreateMutexExW(
        attributes: *const SecurityAttributes,
        name: *const u16,
        flags: u32,
        desired_access: u32,
    ) -> RawHandle;
    fn WaitForMultipleObjects(count: u32, handles: *const RawHandle, wait_all: i32, milliseconds: u32) -> u32;
    fn ReleaseMutex(mutex: RawHandle) -> i32;
    fn LocalFree(mem: *mut c_void) -> *mut c_void;
}

struct SecurityDescriptor(*mut c_void);

impl SecurityDescriptor {
    fn new(sddl: &str) -> Result<Self> {
        let wide: Vec<u16> = sddl.encode_utf16().chain([0]).collect();
        let mut ptr = null_mut();
        // SAFETY: wide is NUL-terminated; on non-zero return ptr is LocalAlloc-owned.
        let ok = unsafe {
            ConvertStringSecurityDescriptorToSecurityDescriptorW(
                wide.as_ptr(),
                SDDL_REVISION_1,
                &mut ptr,
                null_mut(),
            )
        };
        if ok == 0 {
            return Err(io::Error::last_os_error()).context("build queue mutex security descriptor");
        }
        Ok(Self(ptr))
    }

    fn attributes(&self) -> SecurityAttributes {
        SecurityAttributes {
            length: size_of::<SecurityAttributes>() as u32,
            descriptor: self.0,
            inherit: 0,
        }
    }
}

impl Drop for SecurityDescriptor {
    fn drop(&mut self) {
        // SAFETY: self.0 was allocated by ConvertStringSecurityDescriptorToSecurityDescriptorW.
        unsafe {
            let _ = LocalFree(self.0);
        }
    }
}

pub struct Slot {
    handle: OwnedHandle,
    namespace: String,
    // Win32 mutexes have thread affinity: ReleaseMutex must run on the acquiring thread.
    _unsend: PhantomData<*mut ()>,
}

impl Slot {
    pub fn namespace(&self) -> &str {
        &self.namespace
    }
}

impl Drop for Slot {
    fn drop(&mut self) {
        // SAFETY: this thread acquired the mutex and owns the handle until field drop closes it.
        unsafe {
            let _ = ReleaseMutex(self.handle.as_raw_handle());
        }
    }
}

fn namespace_from(env: &impl Fn(&str) -> Option<OsString>) -> Result<String> {
    let ns = match env("WC_DEV_QUEUE") {
        Some(v) => v
            .into_string()
            .map_err(|_| anyhow::anyhow!("WC_DEV_QUEUE is not valid Unicode"))?,
        None => "wc-dev-queue".into(),
    };
    ensure!(
        !ns.is_empty() && !ns.contains(['\\', '\0']),
        "invalid WC_DEV_QUEUE namespace: {ns:?}"
    );
    Ok(ns)
}

fn mutex_name(namespace: &str, kind: &str, index: usize) -> Vec<u16> {
    format!("Global\\{namespace}-{kind}-{index}")
        .encode_utf16()
        .chain([0])
        .collect()
}

fn acquire(namespace: &str, kind: &str, slots: usize) -> Result<Slot> {
    let sd = SecurityDescriptor::new(MUTEX_SDDL)?;
    let sa = sd.attributes();
    let mut handles = Vec::with_capacity(slots);
    for i in 0..slots {
        let name = mutex_name(namespace, kind, i);
        // SAFETY: sa points to a valid security descriptor and name is NUL-terminated;
        // non-null return is a newly owned kernel handle.
        let raw = unsafe { CreateMutexExW(&sa, name.as_ptr(), 0, SYNCHRONIZE) };
        if raw.is_null() {
            return Err(io::Error::last_os_error()).with_context(|| format!("create queue mutex {kind}-{i}"));
        }
        handles.push(unsafe { OwnedHandle::from_raw_handle(raw) });
    }
    let raw: Vec<RawHandle> = handles.iter().map(AsRawHandle::as_raw_handle).collect();
    let count = raw.len() as u32;
    // SAFETY: all handles stay alive across the wait.
    let waited = unsafe { WaitForMultipleObjects(count, raw.as_ptr(), 0, INFINITE) };
    let index = if waited < count {
        waited as usize
    } else if waited >= WAIT_ABANDONED_0 && waited < WAIT_ABANDONED_0 + count {
        (waited - WAIT_ABANDONED_0) as usize
    } else {
        return Err(io::Error::last_os_error()).context("wait for queue slot");
    };
    let handle = handles.swap_remove(index);
    drop(handles);
    Ok(Slot {
        handle,
        namespace: namespace.to_owned(),
        _unsend: PhantomData,
    })
}

pub fn enter_queue() -> Result<Slot> {
    enter_queue_with_env(|k| std::env::var_os(k))
}

fn enter_queue_with_env(env: impl Fn(&str) -> Option<OsString>) -> Result<Slot> {
    if let Some(held) = env(QUEUE_HELD_ENV).filter(|v| !v.is_empty()) {
        bail!(
            "already inside wc-dev queue ({}); nesting is refused — run the inner command directly (or via wc-dev run, cargo, or verify)",
            held.to_string_lossy()
        );
    }
    if let Some(held) = env(CARGO_HELD_ENV).filter(|v| !v.is_empty()) {
        bail!(
            "already inside a Cargo invocation ({}); waiting for wc-dev queue while holding the Cargo slot would deadlock",
            held.to_string_lossy()
        );
    }
    let ns = namespace_from(&env)?;
    acquire(&ns, "slot", QUEUE_SLOTS)
}

pub fn enter_cargo_with_env(env: impl Fn(&str) -> Option<OsString>) -> Result<Slot> {
    if let Some(held) = env(CARGO_HELD_ENV).filter(|v| !v.is_empty()) {
        bail!(
            "already inside a Cargo invocation ({}); nesting Cargo is refused because the machine-wide Cargo slot is non-reentrant",
            held.to_string_lossy()
        );
    }
    let ns = namespace_from(&env)?;
    acquire(&ns, "cargo", CARGO_SLOTS)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::mpsc;

    #[path = "../../../tests/common/mod.rs"]
    mod win;

    const MAXIMUM_ALLOWED: u32 = 0x0200_0000;
    const CREATE_MUTEX_INITIAL_OWNER: u32 = 1;
    const SE_KERNEL_OBJECT: u32 = 6;
    const OWNER_SECURITY_INFORMATION: u32 = 0x0000_0001;
    const GROUP_SECURITY_INFORMATION: u32 = 0x0000_0002;
    const DACL_SECURITY_INFORMATION: u32 = 0x0000_0004;
    const OBJECT_BASIC_INFORMATION_CLASS: u32 = 0;
    const SECURITY_AUTHENTICATED_USER_RID: u32 = 11;
    const SECURITY_LOCAL_SYSTEM_RID: u32 = 18;
    const SECURITY_BUILTIN_DOMAIN_RID: u32 = 32;
    const DOMAIN_ALIAS_RID_ADMINS: u32 = 544;
    const AUTHZ_RM_FLAG_NO_AUDIT: u32 = 0x1;
    const AUTHZ_SKIP_TOKEN_GROUPS: u32 = 0x2;

    #[repr(C)]
    #[derive(Default)]
    struct PublicObjectBasicInformation {
        attributes: u32,
        granted_access: u32,
        handle_count: u32,
        pointer_count: u32,
        reserved: [u32; 10],
    }

    #[repr(C)]
    #[derive(Default)]
    struct Luid {
        low_part: u32,
        high_part: i32,
    }

    #[repr(C)]
    struct AuthzAccessRequest {
        desired_access: u32,
        principal_self_sid: *mut c_void,
        object_type_list: *mut c_void,
        object_type_list_length: u32,
        optional_arguments: *mut c_void,
    }

    #[repr(C)]
    struct AuthzAccessReply {
        result_list_length: u32,
        granted_access_mask: *mut u32,
        sacl_evaluation_results: *mut u32,
        error: *mut u32,
    }

    #[link(name = "ntdll")]
    unsafe extern "system" {
        fn NtQueryObject(
            handle: RawHandle,
            class: u32,
            info: *mut c_void,
            length: u32,
            return_length: *mut u32,
        ) -> i32;
    }

    #[link(name = "advapi32")]
    unsafe extern "system" {
        fn GetSecurityInfo(
            handle: RawHandle,
            object_type: u32,
            security_info: u32,
            owner: *mut *mut c_void,
            group: *mut *mut c_void,
            dacl: *mut *mut c_void,
            sacl: *mut *mut c_void,
            sd: *mut *mut c_void,
        ) -> u32;
    }

    #[link(name = "authz")]
    unsafe extern "system" {
        fn AuthzInitializeResourceManager(
            flags: u32,
            access_check: *const c_void,
            compute_groups: *const c_void,
            free_groups: *const c_void,
            name: *const u16,
            resource_manager: *mut *mut c_void,
        ) -> i32;
        fn AuthzFreeResourceManager(resource_manager: *mut c_void) -> i32;
        fn AuthzInitializeContextFromSid(
            flags: u32,
            user_sid: *mut c_void,
            resource_manager: *mut c_void,
            expiration_time: *const i64,
            identifier: Luid,
            dynamic_group_args: *mut c_void,
            client_context: *mut *mut c_void,
        ) -> i32;
        fn AuthzFreeContext(client_context: *mut c_void) -> i32;
        fn AuthzAccessCheck(
            flags: u32,
            client_context: *mut c_void,
            request: *mut AuthzAccessRequest,
            audit_event: *mut c_void,
            security_descriptor: *mut c_void,
            optional_sds: *mut *mut c_void,
            optional_sd_count: u32,
            reply: *mut AuthzAccessReply,
            access_check_results: *mut *mut c_void,
        ) -> i32;
    }

    fn granted_access_of(handle: RawHandle) -> u32 {
        let mut info = PublicObjectBasicInformation::default();
        let status = unsafe {
            NtQueryObject(
                handle,
                OBJECT_BASIC_INFORMATION_CLASS,
                (&raw mut info).cast(),
                size_of::<PublicObjectBasicInformation>() as u32,
                null_mut(),
            )
        };
        assert!(status >= 0, "NtQueryObject failed: NTSTATUS {status:#x}");
        info.granted_access
    }

    fn effective_dacl_rights_for_sid(handle: RawHandle, sid: &win::OwnedSid) -> u32 {
        let info = OWNER_SECURITY_INFORMATION | GROUP_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION;
        let mut sd = null_mut();
        let rc = unsafe {
            GetSecurityInfo(
                handle,
                SE_KERNEL_OBJECT,
                info,
                null_mut(),
                null_mut(),
                null_mut(),
                null_mut(),
                &mut sd,
            )
        };
        assert_eq!(rc, 0, "GetSecurityInfo failed: {rc}");
        let mut rm = null_mut();
        let ok = unsafe {
            AuthzInitializeResourceManager(
                AUTHZ_RM_FLAG_NO_AUDIT,
                std::ptr::null(),
                std::ptr::null(),
                std::ptr::null(),
                std::ptr::null(),
                &mut rm,
            )
        };
        assert_ne!(ok, 0, "AuthzInitializeResourceManager failed: {}", io::Error::last_os_error());
        let mut ctx = null_mut();
        let ok = unsafe {
            AuthzInitializeContextFromSid(
                AUTHZ_SKIP_TOKEN_GROUPS,
                sid.0,
                rm,
                std::ptr::null(),
                Luid::default(),
                null_mut(),
                &mut ctx,
            )
        };
        assert_ne!(ok, 0, "AuthzInitializeContextFromSid failed: {}", io::Error::last_os_error());
        let mut request = AuthzAccessRequest {
            desired_access: MAXIMUM_ALLOWED,
            principal_self_sid: null_mut(),
            object_type_list: null_mut(),
            object_type_list_length: 0,
            optional_arguments: null_mut(),
        };
        let mut granted = 0u32;
        let mut error = 0u32;
        let mut reply = AuthzAccessReply {
            result_list_length: 1,
            granted_access_mask: &mut granted,
            sacl_evaluation_results: null_mut(),
            error: &mut error,
        };
        let ok = unsafe {
            AuthzAccessCheck(0, ctx, &mut request, null_mut(), sd, null_mut(), 0, &mut reply, null_mut())
        };
        let last_err = io::Error::last_os_error();
        unsafe {
            let _ = AuthzFreeContext(ctx);
            let _ = AuthzFreeResourceManager(rm);
            let _ = LocalFree(sd);
        }
        assert_ne!(ok, 0, "AuthzAccessCheck failed: {last_err}");
        granted
    }

    #[test]
    fn acquire_uses_global_namespace_with_medium_synchronize_only_effective_access() {
        let ns = format!("wc-dev-unit-{}-global", std::process::id());
        let slot = acquire(&ns, "cargo", CARGO_SLOTS).unwrap();
        assert_eq!(
            granted_access_of(slot.handle.as_raw_handle()),
            SYNCHRONIZE,
            "acquire must request only SYNCHRONIZE"
        );

        let global_name = win::wide(&format!("Global\\{ns}-cargo-0"));
        let local_name = win::wide(&format!("Local\\{ns}-cargo-0"));
        assert!(win::open_mutex(SYNCHRONIZE, &local_name).is_none(), "Local mutex should not exist");

        // Owner at Low integrity must be denied WRITE_DAC by the Medium mandatory label.
        let low_owner = win::low_owner_token();
        {
            let _guard = win::impersonate(&low_owner);
            win::assert_open_denied(&global_name, win::WRITE_DAC, "Low-integrity owner WRITE_DAC");
        }

        // Non-owner Medium caller (creator SID disabled) can open with SYNCHRONIZE alone,
        // wait and release, and is denied every elevated or reserved right.
        let non_owner = win::non_owner_medium_token();
        let non_owner_handle = {
            let _guard = win::impersonate(&non_owner);
            let handle = win::open_mutex(SYNCHRONIZE, &global_name).unwrap_or_else(|| {
                panic!(
                    "non-owner Medium caller could not open Global mutex with SYNCHRONIZE: {}",
                    io::Error::last_os_error()
                )
            });
            for (access, name) in [
                (win::MUTEX_MODIFY_STATE, "MUTEX_MODIFY_STATE"),
                (win::READ_CONTROL, "READ_CONTROL"),
                (win::WRITE_DAC, "WRITE_DAC"),
                (win::WRITE_OWNER, "WRITE_OWNER"),
                (win::DELETE, "DELETE"),
            ] {
                win::assert_open_denied(&global_name, access, name);
            }
            handle
        };

        // Effective DACL grants: Authenticated Users gets only SYNCHRONIZE; no explicit BA or SY grants.
        let owner_read = win::open_mutex(win::READ_CONTROL, &global_name).expect("owner READ_CONTROL failed");
        let au = win::OwnedSid::new(&win::SECURITY_NT_AUTHORITY, &[SECURITY_AUTHENTICATED_USER_RID]);
        let ba = win::OwnedSid::new(
            &win::SECURITY_NT_AUTHORITY,
            &[SECURITY_BUILTIN_DOMAIN_RID, DOMAIN_ALIAS_RID_ADMINS],
        );
        let sy = win::OwnedSid::new(&win::SECURITY_NT_AUTHORITY, &[SECURITY_LOCAL_SYSTEM_RID]);
        assert_eq!(
            effective_dacl_rights_for_sid(owner_read.as_raw_handle(), &au),
            SYNCHRONIZE,
            "Authenticated Users must receive only SYNCHRONIZE"
        );
        assert_eq!(
            effective_dacl_rights_for_sid(owner_read.as_raw_handle(), &ba),
            0,
            "Administrators must not have an explicit DACL grant"
        );
        assert_eq!(
            effective_dacl_rights_for_sid(owner_read.as_raw_handle(), &sy),
            SYNCHRONIZE,
            "SYSTEM inherits only SYNCHRONIZE via Authenticated Users, never an explicit full-control grant"
        );
        drop(owner_read);

        // Verify wait and release work using only the SYNCHRONIZE handle from the non-owner caller.
        drop(slot);
        assert_eq!(win::wait_single(non_owner_handle.as_raw_handle(), 0), win::WAIT_OBJECT_0);
        assert_ne!(unsafe { ReleaseMutex(non_owner_handle.as_raw_handle()) }, 0);
    }

    #[test]
    fn acquire_recovers_abandoned_slot_by_index() {
        let ns = format!("wc-dev-unit-{}-abandon", std::process::id());
        // Hold slot 0 on the main thread so the waiter must choose slot 1.
        let _slot0 = acquire(&ns, "multi", 1).unwrap();

        // Abandon slot 1 while keeping a handle open on the main thread so the kernel keeps it abandoned.
        let (tx, rx) = mpsc::channel();
        let (done_tx, done_rx) = mpsc::channel();
        let ns_clone = ns.clone();
        let abandoner = std::thread::spawn(move || {
            let sd = SecurityDescriptor::new(MUTEX_SDDL).unwrap();
            let sa = sd.attributes();
            let name = mutex_name(&ns_clone, "multi", 1);
            let raw = unsafe { CreateMutexExW(&sa, name.as_ptr(), CREATE_MUTEX_INITIAL_OWNER, SYNCHRONIZE) };
            assert!(!raw.is_null());
            let _owned = unsafe { OwnedHandle::from_raw_handle(raw) };
            tx.send(()).unwrap();
            done_rx.recv().unwrap();
            // Exit thread without releasing the mutex: Windows marks it abandoned.
        });
        rx.recv().unwrap();
        let name1 = mutex_name(&ns, "multi", 1);
        let kept = win::open_mutex(SYNCHRONIZE, &name1).expect("open slot 1 mutex");
        done_tx.send(()).unwrap();
        abandoner.join().unwrap();

        // Acquire across 2 slots from another thread: slot 0 is busy, slot 1 is abandoned -> WAIT_ABANDONED_0 + 1.
        let (acquired_tx, acquired_rx) = mpsc::channel();
        let (release_tx, release_rx) = mpsc::channel();
        let ns_clone = ns.clone();
        let waiter = std::thread::spawn(move || {
            let slot = acquire(&ns_clone, "multi", 2).unwrap();
            acquired_tx.send(()).unwrap();
            release_rx.recv().unwrap();
            drop(slot);
        });
        acquired_rx.recv().unwrap();
        assert_eq!(win::wait_single(kept.as_raw_handle(), 0), win::WAIT_TIMEOUT);
        release_tx.send(()).unwrap();
        waiter.join().unwrap();
        assert_eq!(win::wait_single(kept.as_raw_handle(), 0), win::WAIT_OBJECT_0);
        assert_ne!(unsafe { ReleaseMutex(kept.as_raw_handle()) }, 0);
    }

    #[test]
    fn lock_order_enforces_queue_to_cargo_and_refuses_cycles_before_waiting() {
        let ns = format!("wc-dev-unit-{}-order", std::process::id());
        let env_map = |pairs: &[(&str, &str)]| {
            let map: std::collections::HashMap<String, OsString> = pairs
                .iter()
                .map(|(k, v)| ((*k).to_owned(), OsString::from(v)))
                .collect();
            move |k: &str| map.get(k).cloned()
        };

        // Hold all QUEUE_SLOTS and the single Cargo slot on background threads so any attempt
        // that waited instead of refusing up-front would block.
        let (ready_tx, ready_rx) = mpsc::channel();
        let (done_tx, done_rx) = mpsc::channel();
        let mut holders = Vec::new();
        for kind in (0..QUEUE_SLOTS).map(|_| ("slot", QUEUE_SLOTS)).chain([("cargo", CARGO_SLOTS)]) {
            let ns_clone = ns.clone();
            let ready = ready_tx.clone();
            let (stop_tx, stop_rx) = mpsc::channel();
            done_tx.send(stop_tx).unwrap();
            holders.push(std::thread::spawn(move || {
                let _slot = acquire(&ns_clone, kind.0, kind.1).unwrap();
                ready.send(()).unwrap();
                stop_rx.recv().unwrap();
            }));
        }
        for _ in 0..=QUEUE_SLOTS {
            ready_rx.recv().unwrap();
        }

        // queue -> queue is refused before waiting.
        let err = enter_queue_with_env(env_map(&[("WC_DEV_QUEUE", &ns), (QUEUE_HELD_ENV, &ns)]))
            .err()
            .expect("nested queue must fail")
            .to_string();
        assert!(err.contains("already inside wc-dev queue"), "{err}");

        // cargo -> queue is refused before waiting (proves Cargo slot is never held while waiting for queue).
        let err = enter_queue_with_env(env_map(&[("WC_DEV_QUEUE", &ns), (CARGO_HELD_ENV, &ns)]))
            .err()
            .expect("cargo -> queue must fail")
            .to_string();
        assert!(err.contains("holding the Cargo slot would deadlock"), "{err}");

        // cargo -> cargo is refused before waiting.
        let err = enter_cargo_with_env(env_map(&[("WC_DEV_QUEUE", &ns), (CARGO_HELD_ENV, &ns)]))
            .err()
            .expect("nested cargo must fail")
            .to_string();
        assert!(err.contains("already inside a Cargo invocation"), "{err}");

        while let Ok(stop) = done_rx.try_recv() {
            stop.send(()).unwrap();
        }
        for h in holders {
            h.join().unwrap();
        }

        // queue -> cargo is the allowed lock order.
        let q = enter_queue_with_env(env_map(&[("WC_DEV_QUEUE", &ns)])).unwrap();
        let c = enter_cargo_with_env(env_map(&[("WC_DEV_QUEUE", &ns), (QUEUE_HELD_ENV, q.namespace())])).unwrap();
        assert_eq!(q.namespace(), ns);
        assert_eq!(c.namespace(), ns);
    }
}
