//! Cross-process command queue using Windows named mutexes: zero polling, OS-enforced release on crash.
//! Heavy lane allows 1 job at a time machine-wide (builds, full suites; CLAUDE.md forbids parallel Cargo).
//! Light lane (`--light`) allows 5 concurrent quick checks (measured 2026-12-15 on 24 logical CPUs / 32 GB
//! with the game open) without waiting behind heavy jobs.
use crate::contain::{self, Run, Stats};
use anyhow::{Context, Result, bail, ensure};
use std::{
    ffi::c_void,
    io,
    marker::PhantomData,
    os::windows::io::{AsRawHandle, FromRawHandle, OwnedHandle, RawHandle},
    ptr::null,
};

const HEAVY_SLOTS: usize = 1;
// Measured 2026-12-15 with 3 slots busy, swarm running and WoW open: 24 logical CPUs at 35% busy, 10.3/32 GB free.
const LIGHT_SLOTS: usize = 5;
const LIGHT_TIMEOUT: u32 = 120;
const WAIT_ABANDONED_0: u32 = 0x80;
const INFINITE: u32 = u32::MAX;

#[link(name = "kernel32")]
unsafe extern "system" {
    fn CreateMutexW(attributes: *const c_void, initial_owner: i32, name: *const u16) -> RawHandle;
    fn WaitForMultipleObjects(count: u32, handles: *const RawHandle, wait_all: i32, milliseconds: u32) -> u32;
    fn ReleaseMutex(mutex: RawHandle) -> i32;
}

#[derive(clap::Args)]
pub struct Queue {
    /// Run in the light lane (quick checks, up to 5 concurrent, 120 s default timeout).
    #[arg(long)]
    light: bool,
    #[command(flatten)]
    run: Run,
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
    let ns = std::env::var("WC_DEV_QUEUE").unwrap_or_else(|_| "wc-dev-queue".into());
    ensure!(
        !ns.is_empty() && !ns.contains(['\\', '\0']),
        "invalid WC_DEV_QUEUE namespace: {ns:?}"
    );
    Ok(ns)
}

fn acquire(namespace: &str, lane: &str, slots: usize) -> Result<Slot> {
    let mut handles = Vec::with_capacity(slots);
    for i in 0..slots {
        let name: Vec<u16> = format!("Local\\{namespace}-{lane}-{i}")
            .encode_utf16()
            .chain([0])
            .collect();
        // SAFETY: name is NUL-terminated; non-null return is a newly owned kernel handle.
        let raw = unsafe { CreateMutexW(null(), 0, name.as_ptr()) };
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
        let ns = namespace()?;
        let (lane, slots, default_timeout) = if self.light {
            ("light", LIGHT_SLOTS, LIGHT_TIMEOUT)
        } else {
            ("heavy", HEAVY_SLOTS, contain::DEFAULT_TIMEOUT)
        };
        let tag = format!("{ns}:{lane}");
        if !self.light && std::env::var("WC_DEV_QUEUE_HELD").is_ok_and(|v| v == tag) {
            bail!("already inside wc-dev queue heavy lane ({ns}); nesting would deadlock");
        }
        self.run.set_default_timeout(default_timeout);
        let _slot = acquire(&ns, lane, slots)?;
        if self.light {
            self.run.execute()
        } else {
            self.run.execute_with_env(&[("WC_DEV_QUEUE_HELD", &tag)])
        }
    }
}
