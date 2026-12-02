//! The keyboard and the mouse's buttons, read with `GetAsyncKeyState`: the state
//! of the keys themselves, whichever window has the focus, as the pad's is.

#[link(name = "user32")]
unsafe extern "system" {
    fn GetAsyncKeyState(key: i32) -> i16;
}

/// Whether the key or mouse button with virtual-key code `vk` is down now.
pub fn held(vk: u8) -> bool {
    // SAFETY: a plain read; any code is accepted
    unsafe { GetAsyncKeyState(i32::from(vk)) < 0 }
}

/// Whether `vk` is a modifier key: left or right Shift, Ctrl or Alt (0xa0 to
/// 0xa5), each as WoW names it (`LCTRL`), which a key can be held with.
pub fn modifier(vk: u8) -> bool {
    (0xa0..=0xa5).contains(&vk)
}

/// Every key and mouse button down now. Shift, Ctrl and Alt are each down twice,
/// as the generic key (0x10 to 0x12) and as the left or right one; only the left
/// or right one is a key, as WoW names it (`LSHIFT`), so the generic three are
/// left out.
pub fn down() -> Vec<u8> {
    (1..=0xfe).filter(|vk| !(0x10..=0x12).contains(vk) && held(*vk)).collect()
}
