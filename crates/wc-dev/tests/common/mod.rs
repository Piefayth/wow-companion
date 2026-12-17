#![allow(dead_code)]
use std::{
    ffi::c_void,
    io,
    mem::size_of,
    os::windows::io::{AsRawHandle, FromRawHandle, OwnedHandle, RawHandle},
    ptr::{null, null_mut},
};

pub const SYNCHRONIZE: u32 = 0x0010_0000;
pub const MUTEX_MODIFY_STATE: u32 = 0x0000_0001;
pub const SEMAPHORE_MODIFY_STATE: u32 = 0x0000_0002;
pub const DELETE: u32 = 0x0001_0000;
pub const READ_CONTROL: u32 = 0x0002_0000;
pub const WRITE_DAC: u32 = 0x0004_0000;
pub const WRITE_OWNER: u32 = 0x0008_0000;
pub const WAIT_OBJECT_0: u32 = 0;
pub const WAIT_TIMEOUT: u32 = 258;
const ERROR_ACCESS_DENIED: i32 = 5;
const TOKEN_DUPLICATE: u32 = 0x0002;
const TOKEN_IMPERSONATE: u32 = 0x0004;
const TOKEN_QUERY: u32 = 0x0008;
const TOKEN_ADJUST_DEFAULT: u32 = 0x0080;
const DISABLE_MAX_PRIVILEGE: u32 = 0x1;
const SECURITY_IMPERSONATION: u32 = 2;
const TOKEN_IMPERSONATION: u32 = 2;
const TOKEN_USER_CLASS: u32 = 1;
const TOKEN_INTEGRITY_LEVEL_CLASS: u32 = 25;
const SE_GROUP_INTEGRITY: u32 = 0x0000_0020;
const SECURITY_MANDATORY_LOW_RID: u32 = 0x0000_1000;
const SECURITY_MANDATORY_MEDIUM_RID: u32 = 0x0000_2000;

#[repr(C)]
pub struct SidIdentifierAuthority {
    pub value: [u8; 6],
}

pub const SECURITY_NT_AUTHORITY: SidIdentifierAuthority = SidIdentifierAuthority {
    value: [0, 0, 0, 0, 0, 5],
};
const SECURITY_MANDATORY_LABEL_AUTHORITY: SidIdentifierAuthority = SidIdentifierAuthority {
    value: [0, 0, 0, 0, 0, 16],
};

#[repr(C)]
struct SidAndAttributes {
    sid: *mut c_void,
    attributes: u32,
}

#[repr(C)]
struct TokenMandatoryLabel {
    label: SidAndAttributes,
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn GetCurrentProcess() -> RawHandle;
    fn OpenMutexW(desired_access: u32, inherit: i32, name: *const u16) -> RawHandle;
    fn OpenSemaphoreW(desired_access: u32, inherit: i32, name: *const u16) -> RawHandle;
    fn ReleaseSemaphore(handle: RawHandle, release_count: i32, previous_count: *mut i32) -> i32;
    fn WaitForSingleObject(handle: RawHandle, milliseconds: u32) -> u32;
}

#[link(name = "advapi32")]
unsafe extern "system" {
    fn OpenProcessToken(process: RawHandle, desired_access: u32, token: *mut RawHandle) -> i32;
    fn DuplicateTokenEx(
        existing: RawHandle,
        desired_access: u32,
        attributes: *const c_void,
        impersonation_level: u32,
        token_type: u32,
        new_token: *mut RawHandle,
    ) -> i32;
    fn CreateRestrictedToken(
        existing: RawHandle,
        flags: u32,
        disable_sid_count: u32,
        sids_to_disable: *const SidAndAttributes,
        delete_privilege_count: u32,
        privileges_to_delete: *const c_void,
        restricted_sid_count: u32,
        sids_to_restrict: *const SidAndAttributes,
        new_token: *mut RawHandle,
    ) -> i32;
    fn GetTokenInformation(
        token: RawHandle,
        class: u32,
        info: *mut c_void,
        length: u32,
        return_length: *mut u32,
    ) -> i32;
    fn SetTokenInformation(token: RawHandle, class: u32, info: *const c_void, length: u32) -> i32;
    fn ImpersonateLoggedOnUser(token: RawHandle) -> i32;
    fn RevertToSelf() -> i32;
    fn AllocateAndInitializeSid(
        authority: *const SidIdentifierAuthority,
        sub_authority_count: u8,
        sa0: u32,
        sa1: u32,
        sa2: u32,
        sa3: u32,
        sa4: u32,
        sa5: u32,
        sa6: u32,
        sa7: u32,
        sid: *mut *mut c_void,
    ) -> i32;
    fn FreeSid(sid: *mut c_void) -> *mut c_void;
    fn GetLengthSid(sid: *mut c_void) -> u32;
}

pub struct OwnedSid(pub *mut c_void);

impl OwnedSid {
    pub fn new(authority: &SidIdentifierAuthority, sub_authorities: &[u32]) -> Self {
        assert!((1..=8).contains(&sub_authorities.len()));
        let mut sa = [0u32; 8];
        sa[..sub_authorities.len()].copy_from_slice(sub_authorities);
        let mut ptr = null_mut();
        let ok = unsafe {
            AllocateAndInitializeSid(
                authority,
                sub_authorities.len() as u8,
                sa[0],
                sa[1],
                sa[2],
                sa[3],
                sa[4],
                sa[5],
                sa[6],
                sa[7],
                &mut ptr,
            )
        };
        assert_ne!(ok, 0, "AllocateAndInitializeSid failed: {}", io::Error::last_os_error());
        Self(ptr)
    }
}

impl Drop for OwnedSid {
    fn drop(&mut self) {
        unsafe {
            let _ = FreeSid(self.0);
        }
    }
}

pub struct ImpersonationGuard;

impl Drop for ImpersonationGuard {
    fn drop(&mut self) {
        let ok = unsafe { RevertToSelf() };
        assert_ne!(ok, 0, "RevertToSelf failed: {}", io::Error::last_os_error());
    }
}

pub fn impersonate(token: &OwnedHandle) -> ImpersonationGuard {
    let ok = unsafe { ImpersonateLoggedOnUser(token.as_raw_handle()) };
    assert_ne!(ok, 0, "ImpersonateLoggedOnUser failed: {}", io::Error::last_os_error());
    ImpersonationGuard
}

pub fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain([0]).collect()
}

pub fn open_mutex(access: u32, name: &[u16]) -> Option<OwnedHandle> {
    let raw = unsafe { OpenMutexW(access, 0, name.as_ptr()) };
    if raw.is_null() {
        None
    } else {
        Some(unsafe { OwnedHandle::from_raw_handle(raw) })
    }
}

pub fn open_semaphore(access: u32, name: &[u16]) -> Option<OwnedHandle> {
    let raw = unsafe { OpenSemaphoreW(access, 0, name.as_ptr()) };
    if raw.is_null() {
        None
    } else {
        Some(unsafe { OwnedHandle::from_raw_handle(raw) })
    }
}

pub fn release_semaphore(handle: RawHandle, count: i32) -> i32 {
    let mut prev = 0i32;
    let ok = unsafe { ReleaseSemaphore(handle, count, &mut prev) };
    assert_ne!(ok, 0, "ReleaseSemaphore failed: {}", io::Error::last_os_error());
    prev
}

pub fn wait_single(handle: RawHandle, milliseconds: u32) -> u32 {
    unsafe { WaitForSingleObject(handle, milliseconds) }
}

pub fn assert_open_denied(name: &[u16], access: u32, label: &str) {
    if open_mutex(access, name).is_some() {
        panic!("expected {label} (access {access:#x}) to be denied");
    }
    assert_eq!(
        io::Error::last_os_error().raw_os_error(),
        Some(ERROR_ACCESS_DENIED),
        "expected ERROR_ACCESS_DENIED for {label}"
    );
}

pub fn assert_semaphore_open_denied(name: &[u16], access: u32, label: &str) {
    if open_semaphore(access, name).is_some() {
        panic!("expected {label} (access {access:#x}) to be denied");
    }
    assert_eq!(
        io::Error::last_os_error().raw_os_error(),
        Some(ERROR_ACCESS_DENIED),
        "expected ERROR_ACCESS_DENIED for {label}"
    );
}

fn current_process_token() -> OwnedHandle {
    let mut raw = null_mut();
    let ok = unsafe { OpenProcessToken(GetCurrentProcess(), TOKEN_DUPLICATE | TOKEN_QUERY, &mut raw) };
    assert_ne!(ok, 0, "OpenProcessToken failed: {}", io::Error::last_os_error());
    unsafe { OwnedHandle::from_raw_handle(raw) }
}

fn duplicate_impersonation_token(base: &OwnedHandle, integrity_rid: u32) -> OwnedHandle {
    let mut raw = null_mut();
    let ok = unsafe {
        DuplicateTokenEx(
            base.as_raw_handle(),
            TOKEN_IMPERSONATE | TOKEN_ADJUST_DEFAULT | TOKEN_QUERY,
            null(),
            SECURITY_IMPERSONATION,
            TOKEN_IMPERSONATION,
            &mut raw,
        )
    };
    assert_ne!(ok, 0, "DuplicateTokenEx failed: {}", io::Error::last_os_error());
    let token = unsafe { OwnedHandle::from_raw_handle(raw) };
    let sid = OwnedSid::new(&SECURITY_MANDATORY_LABEL_AUTHORITY, &[integrity_rid]);
    let label = TokenMandatoryLabel {
        label: SidAndAttributes {
            sid: sid.0,
            attributes: SE_GROUP_INTEGRITY,
        },
    };
    let size = size_of::<TokenMandatoryLabel>() as u32 + unsafe { GetLengthSid(sid.0) };
    let ok = unsafe {
        SetTokenInformation(
            token.as_raw_handle(),
            TOKEN_INTEGRITY_LEVEL_CLASS,
            (&raw const label).cast(),
            size,
        )
    };
    assert_ne!(
        ok,
        0,
        "SetTokenInformation(TokenIntegrityLevel) failed: {}",
        io::Error::last_os_error()
    );
    token
}

pub fn low_owner_token() -> OwnedHandle {
    duplicate_impersonation_token(&current_process_token(), SECURITY_MANDATORY_LOW_RID)
}

pub fn non_owner_medium_token() -> OwnedHandle {
    let process_token = current_process_token();
    let mut needed = 0u32;
    unsafe {
        let _ = GetTokenInformation(
            process_token.as_raw_handle(),
            TOKEN_USER_CLASS,
            null_mut(),
            0,
            &mut needed,
        );
    }
    assert!(needed > 0);
    let mut buf = vec![0u8; needed as usize];
    let ok = unsafe {
        GetTokenInformation(
            process_token.as_raw_handle(),
            TOKEN_USER_CLASS,
            buf.as_mut_ptr().cast(),
            needed,
            &mut needed,
        )
    };
    assert_ne!(ok, 0, "GetTokenInformation(TokenUser) failed: {}", io::Error::last_os_error());
    let disable = [SidAndAttributes {
        sid: unsafe { (*(buf.as_ptr() as *const SidAndAttributes)).sid },
        attributes: 0,
    }];
    let mut restricted_raw = null_mut();
    let ok = unsafe {
        CreateRestrictedToken(
            process_token.as_raw_handle(),
            DISABLE_MAX_PRIVILEGE,
            disable.len() as u32,
            disable.as_ptr(),
            0,
            null(),
            0,
            null(),
            &mut restricted_raw,
        )
    };
    assert_ne!(ok, 0, "CreateRestrictedToken failed: {}", io::Error::last_os_error());
    let restricted = unsafe { OwnedHandle::from_raw_handle(restricted_raw) };
    duplicate_impersonation_token(&restricted, SECURITY_MANDATORY_MEDIUM_RID)
}
