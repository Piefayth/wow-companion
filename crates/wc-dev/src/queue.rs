//! Cross-process command queue using Windows `Global\` named mutexes: zero polling, OS-enforced release on crash.
//! Heavy lane allows 1 job at a time machine-wide (builds, full suites; CLAUDE.md forbids parallel Cargo).
//! Light lane (`--light`) bounds concurrent quick checks to 5 (policy choice) without waiting behind heavy jobs.
//! Queue admission is outermost: both lanes export `WC_DEV_QUEUE_HELD` and refuse any nested queue before waiting.
use crate::contain::{self, Run, Stats};
use anyhow::{Context, Result, bail, ensure};
use std::{
    ffi::c_void,
    io,
    marker::PhantomData,
    mem::size_of,
    os::windows::io::{AsRawHandle, FromRawHandle, OwnedHandle, RawHandle},
    ptr::null_mut,
};

const HEAVY_SLOTS: usize = 1;
// Policy bound for concurrent quick checks alongside the single heavy slot.
const LIGHT_SLOTS: usize = 5;
const LIGHT_TIMEOUT: u32 = 120;
const WAIT_ABANDONED_0: u32 = 0x80;
const INFINITE: u32 = u32::MAX;
const SDDL_REVISION_1: u32 = 1;
const SYNCHRONIZE: u32 = 0x0010_0000;
const MUTEX_MODIFY_STATE: u32 = 0x0000_0001;
const MUTEX_ACCESS: u32 = SYNCHRONIZE | MUTEX_MODIFY_STATE;
// Grant wait/release (0x00100001) to Authenticated Users and full access to SYSTEM/Admins,
// with a Low mandatory label so callers across Windows sessions and integrity levels share the lock.
const MUTEX_SDDL: &str = "D:(A;;0x00100001;;;AU)(A;;GA;;;SY)(A;;GA;;;BA)S:(ML;;NW;;;LW)";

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

#[derive(clap::Args)]
pub struct Queue {
    /// Run in the light lane (quick checks, up to 5 concurrent, 120 s default timeout).
    #[arg(long)]
    light: bool,
    #[command(flatten)]
    run: Run,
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

struct Slot {
    handle: OwnedHandle,
    // Win32 mutexes have thread affinity: ReleaseMutex must run on the acquiring thread.
    _unsend: PhantomData<*mut ()>,
}

impl Drop for Slot {
    fn drop(&mut self) {
        // SAFETY: this thread acquired the mutex and owns the handle until field drop closes it.
        unsafe {
            let _ = ReleaseMutex(self.handle.as_raw_handle());
        }
    }
}

fn namespace() -> Result<String> {
    let ns = match std::env::var("WC_DEV_QUEUE") {
        Ok(v) => v,
        Err(std::env::VarError::NotPresent) => "wc-dev-queue".into(),
        Err(std::env::VarError::NotUnicode(_)) => bail!("WC_DEV_QUEUE is not valid Unicode"),
    };
    ensure!(
        !ns.is_empty() && !ns.contains(['\\', '\0']),
        "invalid WC_DEV_QUEUE namespace: {ns:?}"
    );
    Ok(ns)
}

fn mutex_name(namespace: &str, lane: &str, index: usize) -> Vec<u16> {
    format!("Global\\{namespace}-{lane}-{index}")
        .encode_utf16()
        .chain([0])
        .collect()
}

fn acquire(namespace: &str, lane: &str, slots: usize) -> Result<Slot> {
    let sd = SecurityDescriptor::new(MUTEX_SDDL)?;
    let sa = sd.attributes();
    let mut handles = Vec::with_capacity(slots);
    for i in 0..slots {
        let name = mutex_name(namespace, lane, i);
        // SAFETY: sa points to a valid security descriptor and name is NUL-terminated;
        // non-null return is a newly owned kernel handle.
        let raw = unsafe { CreateMutexExW(&sa, name.as_ptr(), 0, MUTEX_ACCESS) };
        if raw.is_null() {
            return Err(io::Error::last_os_error()).with_context(|| format!("create queue mutex {lane}-{i}"));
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
        _unsend: PhantomData,
    })
}

impl Queue {
    pub fn execute(mut self) -> Result<Stats> {
        self.run.validate()?;
        if let Some(held) = std::env::var_os("WC_DEV_QUEUE_HELD").filter(|v| !v.is_empty()) {
            bail!(
                "already inside wc-dev queue ({}); nesting is refused — run the inner command directly (or via wc-dev run, cargo, or verify)",
                held.to_string_lossy()
            );
        }
        let ns = namespace()?;
        let (lane, slots, default_timeout) = if self.light {
            ("light", LIGHT_SLOTS, LIGHT_TIMEOUT)
        } else {
            ("heavy", HEAVY_SLOTS, contain::DEFAULT_TIMEOUT)
        };
        let tag = format!("{ns}:{lane}");
        self.run.set_default_timeout(default_timeout);
        let _slot = acquire(&ns, lane, slots)?;
        self.run.execute_with_env(&[("WC_DEV_QUEUE_HELD", &tag)])
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::mpsc;

    const READ_CONTROL: u32 = 0x0002_0000;
    const CREATE_MUTEX_INITIAL_OWNER: u32 = 1;
    const SE_KERNEL_OBJECT: u32 = 6;
    const DACL_SECURITY_INFORMATION: u32 = 4;
    const LABEL_SECURITY_INFORMATION: u32 = 16;
    const WAIT_OBJECT_0: u32 = 0;
    const WAIT_TIMEOUT: u32 = 258;

    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn OpenMutexW(desired_access: u32, inherit: i32, name: *const u16) -> RawHandle;
        fn WaitForSingleObject(handle: RawHandle, milliseconds: u32) -> u32;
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
        fn ConvertSecurityDescriptorToStringSecurityDescriptorW(
            sd: *mut c_void,
            revision: u32,
            security_info: u32,
            string_sd: *mut *mut u16,
            string_sd_len: *mut u32,
        ) -> i32;
    }

    fn wide(s: &str) -> Vec<u16> {
        s.encode_utf16().chain([0]).collect()
    }

    fn sddl_for(handle: RawHandle) -> String {
        let info = DACL_SECURITY_INFORMATION | LABEL_SECURITY_INFORMATION;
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
        let mut out = null_mut();
        let ok = unsafe {
            ConvertSecurityDescriptorToStringSecurityDescriptorW(sd, SDDL_REVISION_1, info, &mut out, null_mut())
        };
        assert_ne!(ok, 0, "ConvertSecurityDescriptorToStringSecurityDescriptorW failed");
        let mut len = 0;
        while unsafe { *out.add(len) } != 0 {
            len += 1;
        }
        let s = String::from_utf16_lossy(unsafe { std::slice::from_raw_parts(out, len) });
        unsafe {
            let _ = LocalFree(out.cast());
            let _ = LocalFree(sd);
        }
        s
    }

    #[test]
    fn acquire_uses_global_namespace_with_cross_session_access() {
        let ns = format!("wc-dev-unit-{}-global", std::process::id());
        let slot = acquire(&ns, "heavy", 1).unwrap();

        let global_name = wide(&format!("Global\\{ns}-heavy-0"));
        let raw = unsafe { OpenMutexW(MUTEX_ACCESS | READ_CONTROL, 0, global_name.as_ptr()) };
        assert!(!raw.is_null(), "Global mutex was not created");
        let handle = unsafe { OwnedHandle::from_raw_handle(raw) };

        let local_name = wide(&format!("Local\\{ns}-heavy-0"));
        let local = unsafe { OpenMutexW(SYNCHRONIZE, 0, local_name.as_ptr()) };
        assert!(local.is_null(), "Local mutex should not exist");

        let sddl = sddl_for(handle.as_raw_handle());
        assert!(sddl.contains("(A;;0x100001;;;AU)"), "missing AU wait/release ACE: {sddl}");
        assert!(sddl.contains("(ML;;NW;;;LW)"), "missing Low mandatory label: {sddl}");

        drop(slot);
        assert_eq!(unsafe { WaitForSingleObject(handle.as_raw_handle(), 0) }, WAIT_OBJECT_0);
        assert_ne!(unsafe { ReleaseMutex(handle.as_raw_handle()) }, 0);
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
            let raw = unsafe { CreateMutexExW(&sa, name.as_ptr(), CREATE_MUTEX_INITIAL_OWNER, MUTEX_ACCESS) };
            assert!(!raw.is_null());
            let _owned = unsafe { OwnedHandle::from_raw_handle(raw) };
            tx.send(()).unwrap();
            done_rx.recv().unwrap();
            // Exit thread without releasing the mutex: Windows marks it abandoned.
        });
        rx.recv().unwrap();
        let name1 = mutex_name(&ns, "multi", 1);
        let kept_raw = unsafe { OpenMutexW(MUTEX_ACCESS, 0, name1.as_ptr()) };
        assert!(!kept_raw.is_null());
        let kept = unsafe { OwnedHandle::from_raw_handle(kept_raw) };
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
        assert_eq!(unsafe { WaitForSingleObject(kept.as_raw_handle(), 0) }, WAIT_TIMEOUT);
        release_tx.send(()).unwrap();
        waiter.join().unwrap();
        assert_eq!(unsafe { WaitForSingleObject(kept.as_raw_handle(), 0) }, WAIT_OBJECT_0);
        assert_ne!(unsafe { ReleaseMutex(kept.as_raw_handle()) }, 0);
    }
}
