//! Native Lua 5.1 widget bindings backed by 8-byte inline `NodeId` userdata.
//!
//! Widget handles store only `NodeId::data().as_ffi()` (`u64`) inside Lua's arena
//! with zero Rust heap allocations and no `__gc` finalizers.

use crate::{
    host::host_ptr,
    lua_ffi::{
        self as ffi, LUA_REGISTRYINDEX, LUA_TTABLE, LUA_TUSERDATA, lua_State,
    },
    tree::{Anchor, Backdrop, Kind, LAYERS, NodeId, Point, STRATA, Tree},
};
use slotmap::{Key, KeyData};
use std::ffi::{CStr, c_int};

const HANDLE_MT_KEY: &CStr = c"handle_mt";
const WIDGET_MT_KEY: &CStr = c"widget_mt";
const HANDLES_KEY: &CStr = c"handles";

/// Borrow the host `Tree` strictly within `f` (never held across any Lua C API call).
#[inline]
unsafe fn with_tree<R>(l: *mut lua_State, f: impl FnOnce(&Tree) -> R) -> R {
    unsafe { f(&*(&raw const (*host_ptr(l)).tree)) }
}

/// Mutably borrow the host `Tree` strictly within `f` (never held across any Lua C API call).
#[inline]
unsafe fn with_tree_mut<R>(l: *mut lua_State, f: impl FnOnce(&mut Tree) -> R) -> R {
    unsafe { f(&mut *(&raw mut (*host_ptr(l)).tree)) }
}

pub(crate) unsafe fn push_node(l: *mut lua_State, id: NodeId) {
    unsafe {
        ffi::lua_getfield(l, LUA_REGISTRYINDEX, HANDLES_KEY.as_ptr());
        ffi::lua_pushnumber(l, id.data().as_ffi() as f64);
        ffi::lua_rawget(l, -2);
        ffi::lua_remove(l, -2);
    }
}

pub(crate) unsafe fn push_opt_node(l: *mut lua_State, id: Option<NodeId>) {
    match id {
        Some(n) => unsafe { push_node(l, n) },
        None => unsafe { ffi::lua_pushnil(l) },
    }
}

pub(crate) unsafe fn arg_node(l: *mut lua_State, idx: c_int) -> Result<NodeId, String> {
    unsafe {
        let abs = ffi::abs_index(l, idx);
        if ffi::lua_type(l, abs) != LUA_TUSERDATA
            || ffi::lua_objlen(l, abs) != std::mem::size_of::<u64>()
        {
            return Err(format!("expected widget handle at arg {idx}"));
        }
        if ffi::lua_getmetatable(l, abs) == 0 {
            return Err(format!("expected widget handle at arg {idx}"));
        }
        ffi::lua_getfield(l, LUA_REGISTRYINDEX, HANDLE_MT_KEY.as_ptr());
        let same_mt = ffi::lua_rawequal(l, -1, -2) != 0;
        ffi::lua_pop(l, 2);
        if !same_mt {
            return Err(format!("expected widget handle at arg {idx}"));
        }
        let raw = *(ffi::lua_touserdata(l, abs) as *const u64);
        ffi::lua_getfield(l, LUA_REGISTRYINDEX, HANDLES_KEY.as_ptr());
        ffi::lua_pushnumber(l, raw as f64);
        ffi::lua_rawget(l, -2);
        let registered = ffi::lua_rawequal(l, -1, abs) != 0;
        ffi::lua_pop(l, 2);
        if !registered {
            return Err(format!("expected widget handle at arg {idx}"));
        }
        let id = NodeId::from(KeyData::from_ffi(raw));
        if !with_tree(l, |t| t.nodes.contains_key(id)) {
            return Err(format!("invalid widget handle at arg {idx}"));
        }
        Ok(id)
    }
}

pub(crate) unsafe fn opt_node(l: *mut lua_State, idx: c_int) -> Result<Option<NodeId>, String> {
    if unsafe { ffi::is_none_or_nil(l, idx) } {
        Ok(None)
    } else {
        unsafe { arg_node(l, idx) }.map(Some)
    }
}

unsafe extern "C-unwind" fn handle_index(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            ffi::lua_getfenv(l, 1);
            ffi::lua_pushvalue(l, 2);
            ffi::lua_gettable(l, -2);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn handle_newindex(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            ffi::lua_getfenv(l, 1);
            ffi::lua_pushvalue(l, 2);
            ffi::lua_pushvalue(l, 3);
            ffi::lua_rawset(l, -3);
            Ok(0)
        })
    }
}

unsafe fn create_handle(l: *mut lua_State, id: NodeId) {
    unsafe {
        let ud = ffi::lua_newuserdata(l, std::mem::size_of::<u64>()) as *mut u64;
        *ud = id.data().as_ffi();
        ffi::lua_getfield(l, LUA_REGISTRYINDEX, HANDLE_MT_KEY.as_ptr());
        ffi::lua_setmetatable(l, -2);

        ffi::lua_newtable(l);
        ffi::lua_getfield(l, LUA_REGISTRYINDEX, WIDGET_MT_KEY.as_ptr());
        ffi::lua_setmetatable(l, -2);
        ffi::lua_setfenv(l, -2);

        ffi::lua_getfield(l, LUA_REGISTRYINDEX, HANDLES_KEY.as_ptr());
        ffi::lua_pushnumber(l, id.data().as_ffi() as f64);
        ffi::lua_pushvalue(l, -3);
        ffi::lua_rawset(l, -3);
        ffi::lua_pop(l, 1);
    }
}

fn rank(names: &[&str], name: &str) -> Result<usize, String> {
    names
        .iter()
        .position(|v| v.eq_ignore_ascii_case(name))
        .ok_or_else(|| format!("unknown {name}"))
}

fn point(s: &str) -> Result<Point, String> {
    Point::ALL
        .into_iter()
        .find(|p| p.name().eq_ignore_ascii_case(s))
        .ok_or_else(|| format!("bad point {s}"))
}

// Register each constructible widget with its base and the interface it adds.
const WIDGETS: &[(Kind, &str, Option<&str>)] = {
    use Kind::*;
    &[
        (Frame, "ScriptRegion", Some("SimpleFrameAPI")),
        (Button, "Frame", Some("SimpleButtonAPI")),
        (CheckButton, "Button", Some("SimpleCheckboxAPI")),
        (ItemButton, "Button", None),
        (EditBox, "Frame", Some("SimpleEditBoxAPI")),
        (ScrollFrame, "Frame", Some("SimpleScrollFrameAPI")),
        (Slider, "Frame", Some("SimpleSliderAPI")),
        (StatusBar, "Frame", Some("SimpleStatusBarAPI")),
        (Cooldown, "Frame", Some("FrameAPICooldown")),
        (GameTooltip, "Frame", Some("FrameAPITooltip")),
        (Texture, "TextureBase", Some("SimpleTextureAPI")),
        (FontString, "Region", Some("SimpleFontStringAPI")),
        (Line, "TextureBase", Some("SimpleLineAPI")),
    ]
};

unsafe extern "C-unwind" fn new_widget(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let kind = ffi::arg_string(l, 1)?;
            let name = ffi::opt_string(l, 2)?;
            let parent = opt_node(l, 3)?;
            let protected = ffi::arg_bool(l, 4);
            let &(k, _, _) = WIDGETS
                .iter()
                .find(|(k, _, _)| format!("{k:?}").eq_ignore_ascii_case(&kind))
                .ok_or_else(|| format!("unknown widget {kind}"))?;
            let id = with_tree_mut(l, |t| {
                let id = t.create(k, name, parent);
                t.nodes[id].protected = protected;
                id
            });
            create_handle(l, id);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn get_current_keyboard_focus(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let focus = with_tree(l, |t| t.world.focus);
            push_opt_node(l, focus);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn screen_fingerprint(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let digest = with_tree_mut(l, crate::inspect::fingerprint);
            ffi::push_str(l, &digest);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn set_width_raw(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_f32(l, 2)?;
            with_tree_mut(l, |t| t.set(i, |s| &mut s.size[0], v));
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn set_height_raw(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_f32(l, 2)?;
            with_tree_mut(l, |t| t.set(i, |s| &mut s.size[1], v));
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn set_alpha(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let a = ffi::arg_f32(l, 2)?;
            with_tree_mut(l, |t| t.style(i, |s| s.alpha = a));
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn get_alpha(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = with_tree(l, |t| t[i].style.alpha as f64);
            ffi::lua_pushnumber(l, v);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn set_ignore_parent_alpha(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_bool(l, 2);
            with_tree_mut(l, |t| t.style(i, |s| s.ignore_alpha = v));
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn get_ignore_parent_alpha(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = with_tree(l, |t| t[i].style.ignore_alpha as c_int);
            ffi::lua_pushboolean(l, v);
            Ok(1)
        })
    }
}

macro_rules! prop_number {
    ($set:ident, $get:ident, $($field:tt)+) => {
        unsafe extern "C-unwind" fn $set(l: *mut lua_State) -> c_int {
            unsafe {
                ffi::callback(l, |l| {
                    let i = arg_node(l, 1)?;
                    let v = ffi::arg_f64(l, 2)?;
                    with_tree_mut(l, |t| t.set(i, |s| &mut s.$($field)+, v as _));
                    Ok(0)
                })
            }
        }
        unsafe extern "C-unwind" fn $get(l: *mut lua_State) -> c_int {
            unsafe {
                ffi::callback(l, |l| {
                    let i = arg_node(l, 1)?;
                    let v = with_tree(l, |t| t[i].spec.$($field)+ as f64);
                    ffi::lua_pushnumber(l, v);
                    Ok(1)
                })
            }
        }
    };
}

macro_rules! prop_bool {
    ($set:ident, $get:ident, $($field:tt)+) => {
        unsafe extern "C-unwind" fn $set(l: *mut lua_State) -> c_int {
            unsafe {
                ffi::callback(l, |l| {
                    let i = arg_node(l, 1)?;
                    let v = ffi::arg_bool(l, 2);
                    with_tree_mut(l, |t| t.set(i, |s| &mut s.$($field)+, v));
                    Ok(0)
                })
            }
        }
        unsafe extern "C-unwind" fn $get(l: *mut lua_State) -> c_int {
            unsafe {
                ffi::callback(l, |l| {
                    let i = arg_node(l, 1)?;
                    let v = with_tree(l, |t| t[i].spec.$($field)+ as c_int);
                    ffi::lua_pushboolean(l, v);
                    Ok(1)
                })
            }
        }
    };
}

prop_bool!(set_ignore_parent_scale, is_ignoring_parent_scale, ignore_parent_scale);
prop_number!(set_scale, get_scale, scale);
prop_bool!(set_clips_children, get_clips_children, clip);
prop_number!(set_vertical_scroll, get_vertical_scroll, scroll[1]);
prop_number!(set_horizontal_scroll, get_horizontal_scroll, scroll[0]);
prop_number!(set_value, get_value, range[2]);
prop_bool!(set_word_wrap, get_word_wrap, text.wrap);
prop_bool!(set_non_space_wrap, get_non_space_wrap, text.split);
prop_number!(set_spacing, get_spacing, text.spacing);
prop_number!(set_text_scale, get_text_scale, text.scale);

unsafe extern "C-unwind" fn set_max_lines(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_usize(l, 2)?;
            with_tree_mut(l, |t| t.set(i, |s| &mut s.text.max_lines, v));
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn get_max_lines(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = with_tree(l, |t| t[i].spec.text.max_lines as f64);
            ffi::lua_pushnumber(l, v);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn set_text_raw(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_string(l, 2)?;
            with_tree_mut(l, |t| t.set(i, |s| &mut s.text.value, v));
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn get_text_raw(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let s = with_tree(l, |t| t[i].spec.text.value.clone());
            ffi::push_str(l, &s);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn set_size_raw(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let x = ffi::arg_f32(l, 2)?;
            let y = ffi::arg_f32(l, 3)?;
            with_tree_mut(l, |t| t.set(i, |s| &mut s.size, [x, y]));
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn get_name(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            match with_tree(l, |t| t[i].name.clone()) {
                Some(n) => ffi::push_str(l, &n),
                None => ffi::lua_pushnil(l),
            }
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn get_object_type(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let s = with_tree(l, |t| format!("{:?}", t[i].kind));
            ffi::push_str(l, &s);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn protect(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            with_tree_mut(l, |t| t.nodes[i].protected = true);
            Ok(0)
        })
    }
}

/// The frames made protected explicitly (a protected template, a state driver), for security.lua.
pub(crate) unsafe extern "C-unwind" fn protected_frames(l: *mut lua_State) -> c_int {
    unsafe { push_frames(l, |n| n.protected) }
}

/// Every frame, for security.lua's taint snapshot of their Lua fields.
pub(crate) unsafe extern "C-unwind" fn all_frames(l: *mut lua_State) -> c_int {
    unsafe { push_frames(l, |_| true) }
}

unsafe fn push_frames(l: *mut lua_State, keep: fn(&crate::tree::Widget) -> bool) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let ids: Vec<NodeId> = with_tree(l, |t| {
                t.nodes.iter().filter(|(_, n)| keep(n)).map(|(id, _)| id).collect()
            });
            ffi::lua_createtable(l, ids.len() as c_int, 0);
            for (i, id) in ids.into_iter().enumerate() {
                push_node(l, id);
                ffi::lua_rawseti(l, -2, i as c_int + 1);
            }
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn is_protected(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = with_tree(l, |t| t[i].protected as c_int);
            ffi::lua_pushboolean(l, v);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn get_parent(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let p = with_tree(l, |t| t[i].parent);
            push_opt_node(l, p);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn set_parent(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let p = opt_node(l, 2)?;
            with_tree_mut(l, |t| t.reparent(i, p)).map_err(str::to_owned)?;
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn is_shown(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = with_tree(l, |t| t[i].spec.shown as c_int);
            ffi::lua_pushboolean(l, v);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn is_visible(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = with_tree(l, |t| t.visible(i) as c_int);
            ffi::lua_pushboolean(l, v);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn show_raw(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let on = ffi::arg_bool(l, 2);
            let changed = with_tree_mut(l, |t| t.set(i, |s| &mut s.shown, on));
            ffi::lua_pushboolean(l, changed as c_int);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn children(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let regions = ffi::arg_bool(l, 2);
            let kids: Vec<NodeId> = with_tree(l, |t| {
                t[i].children
                    .iter()
                    .copied()
                    .filter(|&k| t[k].kind.region() == regions)
                    .collect()
            });
            ffi::lua_checkstack(l, kids.len() as c_int + 4);
            for k in &kids {
                push_node(l, *k);
            }
            Ok(kids.len() as c_int)
        })
    }
}

unsafe extern "C-unwind" fn get_num_points(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = with_tree(l, |t| t[i].spec.anchors.len() as f64);
            ffi::lua_pushnumber(l, v);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn get_point(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let n = ffi::opt_usize(l, 2)?;
            let anchor = with_tree(l, |t| {
                t[i].spec
                    .anchors
                    .get(n.unwrap_or(1).wrapping_sub(1))
                    .copied()
            });
            if let Some(a) = anchor {
                ffi::push_str(l, a.point.name());
                push_opt_node(l, a.target);
                ffi::push_str(l, a.relative.name());
                ffi::lua_pushnumber(l, a.offset[0]);
                ffi::lua_pushnumber(l, a.offset[1]);
                Ok(5)
            } else {
                ffi::lua_pushnil(l);
                ffi::lua_pushnil(l);
                ffi::lua_pushnil(l);
                ffi::lua_pushnumber(l, 0.0);
                ffi::lua_pushnumber(l, 0.0);
                Ok(5)
            }
        })
    }
}

unsafe extern "C-unwind" fn point_raw(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let p = ffi::arg_string(l, 2)?;
            let target = opt_node(l, 3)?;
            let r = ffi::arg_string(l, 4)?;
            let x = ffi::arg_f64(l, 5)?;
            let y = ffi::arg_f64(l, 6)?;
            let a = Anchor::new(point(&p)?, target, point(&r)?, x, y);
            with_tree_mut(l, |t| t.edit(i, |s| s.point(a)));
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn clear_all_points(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            with_tree_mut(l, |t| t.set(i, |s| &mut s.anchors, vec![]));
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn all_raw(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let target = opt_node(l, 2)?;
            with_tree_mut(l, |t| t.edit(i, |s| s.all(target)));
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn get_rect(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let s = with_tree_mut(l, |t| t.geometry(i));
            for value in [s.rect.l / s.scale, s.rect.b / s.scale, s.ui_size[0], s.ui_size[1]] {
                ffi::lua_pushnumber(l, value.into());
            }
            Ok(4)
        })
    }
}

unsafe extern "C-unwind" fn get_effective_scale(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = with_tree_mut(l, |t| t.geometry(i).scale / t.pixel_ratio);
            ffi::lua_pushnumber(l, v as f64);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn get_effective_alpha(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = with_tree(l, |t| t[i].solved.alpha as f64);
            ffi::lua_pushnumber(l, v);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn get_frame_strata(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let s = with_tree(l, |t| STRATA[t[i].solved.strata]);
            ffi::push_str(l, s);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn set_frame_strata(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_string(l, 2)?;
            let r = rank(&STRATA, &v)?;
            with_tree_mut(l, |t| t.style(i, |s| s.strata = Some(r)));
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn get_frame_level(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = with_tree(l, |t| t[i].solved.level as f64);
            ffi::lua_pushnumber(l, v);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn set_frame_level(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_i32(l, 2)?;
            with_tree_mut(l, |t| {
                let parent = t[i].parent.map_or(0, |id| t[id].solved.level);
                t.style(i, |s| s.level = Some(v.max(0) - parent));
            });
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn set_scroll_child(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = opt_node(l, 2)?;
            with_tree_mut(l, |t| -> Result<(), &'static str> {
                if let Some(c) = v {
                    t.reparent(c, Some(i))?;
                }
                t.set(i, |s| &mut s.scroll_child, v);
                Ok(())
            })
            .map_err(str::to_owned)?;
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn get_scroll_child(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let c = with_tree(l, |t| t[i].spec.scroll_child);
            push_opt_node(l, c);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn set_min_max_values(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let a = ffi::arg_f32(l, 2)?;
            let b = ffi::arg_f32(l, 3)?;
            with_tree_mut(l, |t| {
                t.edit(i, |s| {
                    s.range[0] = a;
                    s.range[1] = b;
                });
            });
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn get_min_max_values(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let r = with_tree(l, |t| t[i].spec.range);
            ffi::lua_pushnumber(l, r[0] as f64);
            ffi::lua_pushnumber(l, r[1] as f64);
            Ok(2)
        })
    }
}

unsafe extern "C-unwind" fn set_orientation(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let o = ffi::arg_string(l, 2)?;
            with_tree_mut(l, |t| t.set(i, |s| &mut s.vertical, o == "VERTICAL"));
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn fill_raw(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = arg_node(l, 2)?;
            with_tree_mut(l, |t| -> Result<(), &'static str> {
                t.reparent(v, Some(i))?;
                t.set(i, |s| &mut s.fill, Some(v));
                Ok(())
            })
            .map_err(str::to_owned)?;
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn get_status_bar_texture(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let f = with_tree(l, |t| t[i].spec.fill);
            push_opt_node(l, f);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn enable_mouse(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_bool(l, 2);
            with_tree_mut(l, |t| t.nodes[i].mouse = v);
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn is_mouse_over(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let over = with_tree(l, |t| t.world.hover == Some(i));
            ffi::lua_pushboolean(l, over as c_int);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn set_hit_rect_insets(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let a = ffi::arg_f32(l, 2)?;
            let b = ffi::arg_f32(l, 3)?;
            let c = ffi::arg_f32(l, 4)?;
            let d = ffi::arg_f32(l, 5)?;
            with_tree_mut(l, |t| t.nodes[i].hit_insets = [a, b, c, d]);
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn focus_raw(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let on = ffi::arg_bool(l, 2);
            let prev = with_tree_mut(l, |t| {
                let prev = t.world.focus;
                t.world.focus = on.then_some(i);
                prev
            });
            push_opt_node(l, prev);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn has_focus(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let focused = with_tree(l, |t| t.world.focus == Some(i));
            ffi::lua_pushboolean(l, focused as c_int);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn set_draw_layer(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_string(l, 2)?;
            let sub = ffi::opt_i32(l, 3)?;
            let layer = rank(&LAYERS, &v)?;
            with_tree_mut(l, |t| {
                let p = t.paint(i);
                p.layer = layer;
                p.sub = sub.unwrap_or(0);
            });
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn set_font(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let face = ffi::arg_string(l, 2)?;
            let size = ffi::arg_f32(l, 3)?;
            let flags = ffi::opt_string(l, 4)?;
            if size <= 0. {
                ffi::lua_pushboolean(l, 0);
                return Ok(1);
            }
            with_tree_mut(l, |t| {
                t.edit(i, |s| {
                    s.text.face = face;
                    s.text.size = size;
                    s.text.flags = flags.unwrap_or_default();
                });
            });
            ffi::lua_pushboolean(l, 1);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn get_font(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let (face, size, flags) = with_tree(l, |t| {
                let f = &t[i].spec.text;
                (f.face.clone(), f.size, f.flags.clone())
            });
            ffi::push_str(l, &face);
            ffi::lua_pushnumber(l, size as f64);
            ffi::push_str(l, &flags);
            Ok(3)
        })
    }
}

unsafe extern "C-unwind" fn set_justify_h(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_string(l, 2)?;
            let a = rank(&["LEFT", "CENTER", "RIGHT"], &v)? as f32 * 0.5;
            with_tree_mut(l, |t| t.paint(i).align[0] = a);
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn set_justify_v(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_string(l, 2)?;
            let a = rank(&["TOP", "MIDDLE", "BOTTOM"], &v)? as f32 * 0.5;
            with_tree_mut(l, |t| t.paint(i).align[1] = a);
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn measure(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::opt_string(l, 2)?;
            let (w, h, u, rows, truncated) = with_tree_mut(l, |t| {
                let scale = t.geometry(i).scale;
                let lines = if let Some(value) = v {
                    let mut text = t[i].spec.text.clone();
                    text.value = value;
                    std::rc::Rc::new(t.fonts.shape(&text, scale, 0.))
                } else if let Some(lines) = &t[i].lines {
                    lines.clone()
                } else {
                    let text = t[i].spec.text.clone();
                    std::rc::Rc::new(t.fonts.shape(&text, scale, 0.))
                };
                (
                    lines.width / scale,
                    lines.height / scale,
                    lines.unbounded / scale,
                    lines.rows.len(),
                    lines.truncated,
                )
            });
            ffi::lua_pushnumber(l, w as f64);
            ffi::lua_pushnumber(l, h as f64);
            ffi::lua_pushnumber(l, u as f64);
            ffi::lua_pushnumber(l, rows as f64);
            ffi::lua_pushboolean(l, truncated as c_int);
            Ok(5)
        })
    }
}

unsafe extern "C-unwind" fn set_vertex_color(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let r = ffi::arg_f32(l, 2)?;
            let g = ffi::arg_f32(l, 3)?;
            let b = ffi::arg_f32(l, 4)?;
            let a = ffi::opt_f32(l, 5)?;
            with_tree_mut(l, |t| t.paint(i).tint = [r, g, b, a.unwrap_or(1.)]);
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn get_vertex_color(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let [r, g, b, a] = with_tree(l, |t| t[i].paint.tint);
            ffi::lua_pushnumber(l, r as f64);
            ffi::lua_pushnumber(l, g as f64);
            ffi::lua_pushnumber(l, b as f64);
            ffi::lua_pushnumber(l, a as f64);
            Ok(4)
        })
    }
}

unsafe extern "C-unwind" fn set_shadow_color(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let r = ffi::arg_f32(l, 2)?;
            let g = ffi::arg_f32(l, 3)?;
            let b = ffi::arg_f32(l, 4)?;
            let a = ffi::opt_f32(l, 5)?;
            with_tree_mut(l, |t| t.paint(i).shadow = [r, g, b, a.unwrap_or(1.)]);
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn set_shadow_offset(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let x = ffi::arg_f32(l, 2)?;
            let y = ffi::arg_f32(l, 3)?;
            with_tree_mut(l, |t| t.paint(i).shadow_offset = [x, y]);
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn set_color_texture(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let r = ffi::arg_f32(l, 2)?;
            let g = ffi::arg_f32(l, 3)?;
            let b = ffi::arg_f32(l, 4)?;
            let a = ffi::opt_f32(l, 5)?;
            with_tree_mut(l, |t| {
                let p = t.paint(i);
                p.texture = None;
                p.solid = Some([r, g, b, a.unwrap_or(1.)]);
                t.set(i, |s| &mut s.atlas_size, [0.; 2]);
            });
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn texture_raw(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::opt_string(l, 2)?;
            let atlas = ffi::arg_bool(l, 3);
            let use_size = atlas && ffi::arg_bool(l, 4);
            let (size, tile) = if atlas {
                let info = v.as_deref().and_then(|k| (*(&raw const (*host_ptr(l)).assets)).atlas(k));
                (
                    info.map(|a| [a.width, a.height]),
                    info.map_or([false; 2], |a| [a.tiles_horizontally, a.tiles_vertically]),
                )
            } else {
                let wrap = [ffi::opt_string(l, 4)?, ffi::opt_string(l, 5)?];
                (None, wrap.map(|s| s.as_deref() == Some("REPEAT")))
            };
            with_tree_mut(l, |t| {
                if let Some(size) = size.filter(|_| use_size) {
                    t.set(i, |s| &mut s.size, size);
                }
                t.set(i, |s| &mut s.atlas_size, size.unwrap_or_default());
                let p = t.paint(i);
                p.texture = v;
                p.solid = None;
                p.tile = tile;
            });
            ffi::lua_pushboolean(l, 1);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn set_rotation(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_f32(l, 2)?;
            with_tree_mut(l, |t| t.paint(i).rotation = v);
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn get_rotation(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = with_tree(l, |t| t[i].paint.rotation as f64);
            ffi::lua_pushnumber(l, v);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn mask_only(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            with_tree_mut(l, |t| t.paint(i).mask_only = true);
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn add_mask_texture(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = arg_node(l, 2)?;
            with_tree_mut(l, |t| {
                if !t[i].paint.masks.contains(&v) {
                    t.paint(i).masks.push(v);
                }
            });
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn remove_mask_texture(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = arg_node(l, 2)?;
            with_tree_mut(l, |t| t.paint(i).masks.retain(|k| *k != v));
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn set_desaturation(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_f32(l, 2)?;
            with_tree_mut(l, |t| t.paint(i).desaturation = v.clamp(0., 1.));
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn get_desaturation(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = with_tree(l, |t| t[i].paint.desaturation as f64);
            ffi::lua_pushnumber(l, v);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn get_texture(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            match with_tree(l, |t| t[i].paint.texture.clone()) {
                Some(s) => ffi::push_str(l, &s),
                None => ffi::lua_pushnil(l),
            }
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn set_horiz_tile(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_bool(l, 2);
            with_tree_mut(l, |t| t.paint(i).tile[0] = v);
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn set_vert_tile(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_bool(l, 2);
            with_tree_mut(l, |t| t.paint(i).tile[1] = v);
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn set_blend_mode(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_string(l, 2)?;
            with_tree_mut(l, |t| t.paint(i).add = v == "ADD");
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn highlight_raw(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_bool(l, 2);
            with_tree_mut(l, |t| t.paint(i).highlight = v);
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn is_highlight_locked(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = with_tree(l, |t| t[i].paint.highlight as c_int);
            ffi::lua_pushboolean(l, v);
            Ok(1)
        })
    }
}

unsafe extern "C-unwind" fn set_tex_coord(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let top = ffi::lua_gettop(l);
            let n = (top - 1).max(0);
            let mut vals = Vec::with_capacity(n as usize);
            for k in 2..=top {
                vals.push(ffi::arg_f32(l, k)?);
            }
            let uv = match vals[..] {
                [left, r, a, b] => [[left, a], [left, b], [r, a], [r, b]],
                [a, b, c, d, e, f, g, h] => [[a, b], [c, d], [e, f], [g, h]],
                _ => return Err("expected four or eight texture coordinates".into()),
            };
            with_tree_mut(l, |t| t.paint(i).uv = Some(uv));
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn set_vertex_offset(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let k = ffi::arg_usize(l, 2)?;
            let x = ffi::arg_f32(l, 3)?;
            let y = ffi::arg_f32(l, 4)?;
            with_tree_mut(l, |t| -> Result<(), String> {
                let slot = t
                    .paint(i)
                    .offsets
                    .get_mut(k.wrapping_sub(1))
                    .ok_or_else(|| "bad vertex".to_owned())?;
                *slot = [x, y];
                Ok(())
            })?;
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn set_thickness(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_f32(l, 2)?;
            with_tree_mut(l, |t| t.paint(i).thickness = v);
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn line_raw(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let end = ffi::arg_bool(l, 2);
            let p = ffi::arg_string(l, 3)?;
            let target = opt_node(l, 4)?;
            let x = ffi::arg_f64(l, 5)?;
            let y = ffi::arg_f64(l, 6)?;
            let a = Anchor::new(Point::Center, target, point(&p)?, x, y);
            with_tree_mut(l, |t| t.paint(i).ends[end as usize] = Some(a));
            Ok(0)
        })
    }
}

/// Read backdrop fields via Lua `__index` without holding `&mut Tree` across
/// metamethod calls (re-entrant `__index` can call widget methods).
unsafe extern "C-unwind" fn set_backdrop(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            if ffi::is_none_or_nil(l, 2) {
                with_tree_mut(l, |t| t.paint(i).backdrop = None);
                return Ok(0);
            }
            if ffi::lua_type(l, 2) != LUA_TTABLE {
                return Err("expected backdrop table or nil".into());
            }
            let mut insets = [0.0f32; 4];
            ffi::lua_getfield(l, 2, c"insets".as_ptr());
            if ffi::lua_type(l, -1) == LUA_TTABLE {
                let inset_idx = ffi::lua_gettop(l);
                for (slot, k) in insets
                    .iter_mut()
                    .zip([c"left", c"right", c"top", c"bottom"])
                {
                    ffi::lua_getfield(l, inset_idx, k.as_ptr());
                    if ffi::lua_isnumber(l, -1) != 0 {
                        *slot = ffi::lua_tonumber(l, -1) as f32;
                    }
                    ffi::lua_pop(l, 1);
                }
            }
            ffi::lua_pop(l, 1);

            ffi::lua_getfield(l, 2, c"bgFile".as_ptr());
            let bg_idx = ffi::lua_gettop(l);
            ffi::lua_getfield(l, 2, c"edgeFile".as_ptr());
            let edge_idx = ffi::lua_gettop(l);
            ffi::lua_getfield(l, 2, c"edgeSize".as_ptr());
            let thickness = if ffi::lua_isnumber(l, -1) != 0 {
                ffi::lua_tonumber(l, -1) as f32
            } else {
                0.0
            };
            ffi::lua_pop(l, 1);

            let bg = ffi::opt_string(l, bg_idx)?;
            let edge = ffi::opt_string(l, edge_idx)?;
            ffi::lua_pop(l, 2);

            with_tree_mut(l, |t| {
                t.paint(i).backdrop = Some(Backdrop {
                    bg,
                    edge,
                    insets,
                    thickness,
                    color: [1.; 4],
                    border: [1.; 4],
                });
            });
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn set_backdrop_color(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let r = ffi::arg_f32(l, 2)?;
            let g = ffi::arg_f32(l, 3)?;
            let b = ffi::arg_f32(l, 4)?;
            let a = ffi::opt_f32(l, 5)?;
            with_tree_mut(l, |t| {
                if let Some(bg) = &mut t.paint(i).backdrop {
                    bg.color = [r, g, b, a.unwrap_or(1.)];
                }
            });
            Ok(0)
        })
    }
}

unsafe extern "C-unwind" fn set_backdrop_border_color(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let r = ffi::arg_f32(l, 2)?;
            let g = ffi::arg_f32(l, 3)?;
            let b = ffi::arg_f32(l, 4)?;
            let a = ffi::opt_f32(l, 5)?;
            with_tree_mut(l, |t| {
                if let Some(bg) = &mut t.paint(i).backdrop {
                    bg.border = [r, g, b, a.unwrap_or(1.)];
                }
            });
            Ok(0)
        })
    }
}

unsafe fn read_color_array(l: *mut lua_State, idx: c_int) -> Result<[f32; 4], String> {
    unsafe {
        if ffi::lua_type(l, idx) != LUA_TTABLE {
            return Err(format!("expected color table at arg {idx}"));
        }
        let mut out = [0.0f32; 4];
        for k in 0..4 {
            ffi::lua_rawgeti(l, idx, (k + 1) as c_int);
            let v = ffi::arg_f32(l, -1)?;
            ffi::lua_pop(l, 1);
            out[k] = v;
        }
        Ok(out)
    }
}

unsafe extern "C-unwind" fn gradient_raw(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let i = arg_node(l, 1)?;
            let v = ffi::arg_bool(l, 2);
            let a = read_color_array(l, 3)?;
            let b = read_color_array(l, 4)?;
            with_tree_mut(l, |t| t.paint(i).gradient = Some((v, a, b)));
            Ok(0)
        })
    }
}

/// Install widget metatables and globals, leaving methods and classes for widgets.lua.
pub(crate) unsafe fn install(l: *mut lua_State) {
    unsafe {
        // Handle metatable: forwards __index/__newindex to per-handle fenv table.
        ffi::lua_newtable(l);
        ffi::set_field_cfunc(l, -1, c"__index", handle_index);
        ffi::set_field_cfunc(l, -1, c"__newindex", handle_newindex);
        ffi::lua_setfield(l, LUA_REGISTRYINDEX, HANDLE_MT_KEY.as_ptr());

        // Handles table: NodeId ffi bits -> Handle userdata.
        ffi::lua_newtable(l);
        ffi::lua_setfield(l, LUA_REGISTRYINDEX, HANDLES_KEY.as_ptr());

        ffi::lua_newtable(l);
        let m = ffi::lua_gettop(l);

        // widget_mt = { __index = methods }
        ffi::lua_newtable(l);
        ffi::lua_pushvalue(l, m);
        ffi::lua_setfield(l, -2, c"__index".as_ptr());
        ffi::lua_setfield(l, LUA_REGISTRYINDEX, WIDGET_MT_KEY.as_ptr());

        let root = with_tree(l, Tree::root);
        create_handle(l, root);
        ffi::lua_setfield(l, ffi::LUA_GLOBALSINDEX, c"UIParent".as_ptr());
        ffi::set_field_cfunc(l, ffi::LUA_GLOBALSINDEX, c"NewWidget", new_widget);
        ffi::set_field_cfunc(
            l,
            ffi::LUA_GLOBALSINDEX,
            c"GetCurrentKeyBoardFocus",
            get_current_keyboard_focus,
        );
        ffi::set_field_cfunc(
            l,
            ffi::LUA_GLOBALSINDEX,
            c"ScreenFingerprint",
            screen_fingerprint,
        );

        let methods: &[(&CStr, ffi::lua_CFunction)] = &[
            (c"SetWidthRaw", set_width_raw),
            (c"SetHeightRaw", set_height_raw),
            (c"SetAlpha", set_alpha),
            (c"GetAlpha", get_alpha),
            (c"SetIgnoreParentAlpha", set_ignore_parent_alpha),
            (c"GetIgnoreParentAlpha", get_ignore_parent_alpha),
            (c"SetScale", set_scale),
            (c"GetScale", get_scale),
            (c"SetIgnoreParentScale", set_ignore_parent_scale),
            (c"IsIgnoringParentScale", is_ignoring_parent_scale),
            (c"SetClipsChildren", set_clips_children),
            (c"GetClipsChildren", get_clips_children),
            (c"SetVerticalScroll", set_vertical_scroll),
            (c"GetVerticalScroll", get_vertical_scroll),
            (c"SetHorizontalScroll", set_horizontal_scroll),
            (c"GetHorizontalScroll", get_horizontal_scroll),
            (c"SetValue", set_value),
            (c"GetValue", get_value),
            (c"SetWordWrap", set_word_wrap),
            (c"GetWordWrap", get_word_wrap),
            (c"SetNonSpaceWrap", set_non_space_wrap),
            (c"GetNonSpaceWrap", get_non_space_wrap),
            (c"SetMaxLines", set_max_lines),
            (c"GetMaxLines", get_max_lines),
            (c"SetSpacing", set_spacing),
            (c"GetSpacing", get_spacing),
            (c"SetTextRaw", set_text_raw),
            (c"GetTextRaw", get_text_raw),
            (c"SetTextScale", set_text_scale),
            (c"GetTextScale", get_text_scale),
            (c"SetSizeRaw", set_size_raw),
            (c"GetName", get_name),
            (c"GetObjectType", get_object_type),
            (c"Protect", protect),
            (c"IsProtected", is_protected),
            (c"GetParent", get_parent),
            (c"SetParent", set_parent),
            (c"IsShown", is_shown),
            (c"IsVisible", is_visible),
            (c"ShowRaw", show_raw),
            (c"Children", children),
            (c"GetNumPoints", get_num_points),
            (c"GetPoint", get_point),
            (c"PointRaw", point_raw),
            (c"ClearAllPoints", clear_all_points),
            (c"AllRaw", all_raw),
            (c"GetRect", get_rect),
            (c"GetEffectiveScale", get_effective_scale),
            (c"GetEffectiveAlpha", get_effective_alpha),
            (c"GetFrameStrata", get_frame_strata),
            (c"SetFrameStrata", set_frame_strata),
            (c"GetFrameLevel", get_frame_level),
            (c"SetFrameLevel", set_frame_level),
            (c"SetScrollChild", set_scroll_child),
            (c"GetScrollChild", get_scroll_child),
            (c"SetMinMaxValues", set_min_max_values),
            (c"GetMinMaxValues", get_min_max_values),
            (c"SetOrientation", set_orientation),
            (c"FillRaw", fill_raw),
            (c"GetStatusBarTexture", get_status_bar_texture),
            (c"EnableMouse", enable_mouse),
            (c"IsMouseOver", is_mouse_over),
            (c"SetHitRectInsets", set_hit_rect_insets),
            (c"FocusRaw", focus_raw),
            (c"HasFocus", has_focus),
            (c"SetDrawLayer", set_draw_layer),
            (c"SetFont", set_font),
            (c"GetFont", get_font),
            (c"SetJustifyH", set_justify_h),
            (c"SetJustifyV", set_justify_v),
            (c"Measure", measure),
            (c"SetVertexColor", set_vertex_color),
            (c"GetVertexColor", get_vertex_color),
            (c"SetTextColor", set_vertex_color),
            (c"GetTextColor", get_vertex_color),
            (c"SetShadowColor", set_shadow_color),
            (c"SetShadowOffset", set_shadow_offset),
            (c"SetColorTexture", set_color_texture),
            (c"TextureRaw", texture_raw),
            (c"SetRotation", set_rotation),
            (c"GetRotation", get_rotation),
            (c"MaskOnly", mask_only),
            (c"AddMaskTexture", add_mask_texture),
            (c"RemoveMaskTexture", remove_mask_texture),
            (c"SetDesaturation", set_desaturation),
            (c"GetDesaturation", get_desaturation),
            (c"GetTexture", get_texture),
            (c"SetHorizTile", set_horiz_tile),
            (c"SetVertTile", set_vert_tile),
            (c"SetBlendMode", set_blend_mode),
            (c"HighlightRaw", highlight_raw),
            (c"IsHighlightLocked", is_highlight_locked),
            (c"SetTexCoord", set_tex_coord),
            (c"SetVertexOffset", set_vertex_offset),
            (c"SetThickness", set_thickness),
            (c"LineRaw", line_raw),
            (c"SetBackdrop", set_backdrop),
            (c"SetBackdropColor", set_backdrop_color),
            (c"SetBackdropBorderColor", set_backdrop_border_color),
            (c"GradientRaw", gradient_raw),
        ];
        for &(name, func) in methods {
            ffi::set_field_cfunc(l, m, name, func);
        }
        ffi::push_json(l, &serde_json::json!(WIDGETS));
    }
}
