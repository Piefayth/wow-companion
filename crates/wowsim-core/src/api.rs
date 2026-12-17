use crate::{
    assets::Assets,
    tree::{Anchor, Backdrop, Kind, LAYERS, NodeId, Point, STRATA, Tree},
};
use mlua::{
    AnyUserData, Error, FromLua, IntoLua, Lua, MetaMethod, Result, Table, UserData,
    UserDataMethods, Value, Variadic,
};
use slotmap::Key;

impl FromLua for NodeId {
    fn from_lua(v: Value, l: &Lua) -> Result<Self> {
        Ok(AnyUserData::from_lua(v, l)?.borrow::<Handle>()?.0)
    }
}
impl IntoLua for NodeId {
    fn into_lua(self, l: &Lua) -> Result<Value> {
        l.named_registry_value::<Table>("handles")?
            .raw_get(self.data().as_ffi())
    }
}
struct Handle(NodeId);
impl UserData for Handle {
    fn add_methods<M: UserDataMethods<Self>>(m: &mut M) {
        m.add_meta_function(MetaMethod::Index, |_, (u, k): (AnyUserData, Value)| {
            u.user_value::<Table>()?.get::<Value>(k)
        });
        m.add_meta_function(
            MetaMethod::NewIndex,
            |_, (u, k, v): (AnyUserData, Value, Value)| u.user_value::<Table>()?.raw_set(k, v),
        );
    }
}
fn handle(l: &Lua, id: NodeId) -> Result<AnyUserData> {
    let u = l.create_userdata(Handle(id))?;
    let fields = l.create_table()?;
    fields.set_metatable(Some(l.named_registry_value("widget_mt")?))?;
    u.set_user_value(fields)?;
    l.named_registry_value::<Table>("handles")?
        .raw_set(id.data().as_ffi(), u.clone())?;
    Ok(u)
}
fn rank(names: &[&str], name: &str) -> Result<usize> {
    names
        .iter()
        .position(|v| v.eq_ignore_ascii_case(name))
        .ok_or_else(|| Error::runtime(format!("unknown {name}")))
}
fn point(s: &str) -> Result<Point> {
    Point::ALL
        .into_iter()
        .find(|p| p.name().eq_ignore_ascii_case(s))
        .ok_or_else(|| Error::runtime(format!("bad point {s}")))
}
pub fn install(lua: &Lua) -> Result<Table> {
    let m = lua.create_table()?;
    let mt = lua.create_table()?;
    mt.set("__index", m.clone())?;
    lua.set_named_registry_value("widget_mt", mt)?;
    lua.set_named_registry_value("handles", lua.create_table()?)?;
    let root = lua.app_data_ref::<Tree>().unwrap().root();
    lua.globals().set("UIParent", handle(lua, root)?)?;
    lua.globals().set(
        "NewWidget",
        lua.create_function(
            |l, (kind, name, parent, protected): (String, Option<String>, Option<NodeId>, bool)| {
                let mut t = l.app_data_mut::<Tree>().unwrap();
                use Kind::*;
                let k = [
                    Frame,
                    Button,
                    CheckButton,
                    EditBox,
                    ScrollFrame,
                    Slider,
                    StatusBar,
                    GameTooltip,
                    Texture,
                    FontString,
                    Line,
                ]
                .into_iter()
                .find(|k| format!("{k:?}").eq_ignore_ascii_case(&kind))
                .ok_or_else(|| Error::runtime(format!("unknown widget {kind}")))?;
                let id = t.create(k, name, parent);
                t.nodes[id].protected = protected;
                drop(t);
                handle(l, id)
            },
        )?,
    )?;
    macro_rules! method {
        ($name:expr, |$t:ident, $i:ident $(, $a:ident: $ty:ty)*| $body:expr) => {
            m.set($name, lua.create_function(move |l, ($i, $($a,)*): (NodeId, $($ty,)*)| {
                let $t = &mut *l.app_data_mut::<Tree>().unwrap();
                Ok($body)
            })?)?
        }
    }
    macro_rules! prop {
        ($name:literal, $ty:ty, $($field:tt)+) => {
            method!(concat!("Set", $name), |t, i, v: $ty| {
                t.set(i, |s| &mut s.$($field)+, v);
            });
            method!(concat!("Get", $name), |t, i| t[i].spec.$($field)+.clone())
        }
    }
    method!("SetWidthRaw", |t, i, v: f32| {
        t.set(i, |s| &mut s.size[0], v);
    });
    method!("SetHeightRaw", |t, i, v: f32| {
        t.set(i, |s| &mut s.size[1], v);
    });
    method!("SetAlpha", |t, i, a: f32| t.style(i, |s| s.alpha = a));
    method!("GetAlpha", |t, i| t[i].style.alpha);
    method!("SetIgnoreParentAlpha", |t, i, v: bool| t
        .style(i, |s| s.ignore_alpha = v));
    method!("GetIgnoreParentAlpha", |t, i| t[i].style.ignore_alpha);
    prop!("Scale", f32, scale);
    prop!("ClipsChildren", bool, clip);
    prop!("VerticalScroll", f32, scroll[1]);
    prop!("HorizontalScroll", f32, scroll[0]);
    prop!("Value", f32, range[2]);
    prop!("WordWrap", bool, text.wrap);
    prop!("NonSpaceWrap", bool, text.split);
    prop!("MaxLines", usize, text.max_lines);
    prop!("Spacing", f32, text.spacing);
    prop!("TextRaw", String, text.value);
    prop!("TextScale", f32, text.scale);
    method!("SetSizeRaw", |t, i, x: f32, y: f32| {
        t.set(i, |s| &mut s.size, [x, y]);
    });
    method!("GetName", |t, i| t[i].name.clone());
    method!("GetObjectType", |t, i| format!("{:?}", t[i].kind));
    method!("Protect", |t, i| t.nodes[i].protected = true);
    method!("IsProtected", |t, i| t[i].protected);
    method!("GetParent", |t, i| t[i].parent);
    method!("SetParent", |t, i, p: Option<NodeId>| t
        .reparent(i, p)
        .map_err(Error::runtime)?);
    method!("IsShown", |t, i| t[i].spec.shown);
    method!("IsVisible", |t, i| t.visible(i));
    method!("ShowRaw", |t, i, on: bool| t.set(i, |s| &mut s.shown, on));
    method!("Children", |t, i, regions: bool| Variadic::from_iter(
        t[i].children
            .iter()
            .copied()
            .filter(|&k| t[k].kind.region() == regions)
    ));
    method!("GetNumPoints", |t, i| t[i].spec.anchors.len());
    method!("GetPoint", |t, i, n: Option<usize>| t[i]
        .spec
        .anchors
        .get(n.unwrap_or(1).wrapping_sub(1))
        .map(|a| (
            Some(a.point.name()),
            a.target,
            Some(a.relative.name()),
            a.offset[0],
            a.offset[1]
        ))
        .unwrap_or_default());
    method!("PointRaw", |t,
                         i,
                         p: String,
                         target: Option<NodeId>,
                         r: String,
                         x: f32,
                         y: f32| {
        let a = Anchor::new(point(&p)?, target, point(&r)?, x, y);
        t.edit(i, |s| s.point(a))
    });
    method!("ClearAllPoints", |t, i| {
        t.set(i, |s| &mut s.anchors, vec![]);
    });
    method!("AllRaw", |t, i, target: Option<NodeId>| t
        .edit(i, |s| s.all(target)));
    method!("GetRect", |t, i| {
        let s = t.geometry(i);
        let r = s.rect;
        (
            r.l / s.scale,
            r.b / s.scale,
            r.width() / s.scale,
            r.height() / s.scale,
        )
    });
    method!("GetEffectiveScale", |t, i| t.geometry(i).scale
        / t.pixel_ratio);
    method!("GetEffectiveAlpha", |t, i| t[i].solved.alpha);
    method!("GetFrameStrata", |t, i| STRATA[t[i].solved.strata]);
    method!("SetFrameStrata", |t, i, v: String| {
        let rank = rank(&STRATA, &v)?;
        t.style(i, |s| s.strata = Some(rank));
    });
    method!("GetFrameLevel", |t, i| t[i].solved.level);
    method!("SetFrameLevel", |t, i, v: i32| {
        let parent = t[i].parent.map_or(0, |id| t[id].solved.level);
        t.style(i, |s| s.level = Some(v.max(0) - parent));
    });
    method!("SetScrollChild", |t, i, v: Option<NodeId>| {
        if let Some(c) = v {
            t.reparent(c, Some(i)).map_err(Error::runtime)?
        }
        t.set(i, |s| &mut s.scroll_child, v);
    });
    method!("GetScrollChild", |t, i| t[i].spec.scroll_child);
    method!("SetMinMaxValues", |t, i, a: f32, b: f32| t.edit(i, |s| {
        s.range[0] = a;
        s.range[1] = b
    }));
    method!("GetMinMaxValues", |t, i| (
        t[i].spec.range[0],
        t[i].spec.range[1]
    ));
    method!("SetOrientation", |t, i, o: String| {
        t.set(i, |s| &mut s.vertical, o == "VERTICAL");
    });
    method!("FillRaw", |t, i, v: NodeId| {
        t.reparent(v, Some(i)).map_err(Error::runtime)?;
        t.set(i, |s| &mut s.fill, Some(v));
    });
    method!("GetStatusBarTexture", |t, i| t[i].spec.fill);
    method!("EnableMouse", |t, i, v: bool| t.nodes[i].mouse = v);
    method!("IsMouseOver", |t, i| t.world.hover == Some(i));
    method!(
        "SetHitRectInsets",
        |t, i, a: f32, b: f32, c: f32, d: f32| t.nodes[i].hit_insets = [a, b, c, d]
    );
    method!("FocusRaw", |t, i, on: bool| {
        let prev = t.world.focus;
        t.world.focus = on.then_some(i);
        prev
    });
    method!("HasFocus", |t, i| t.world.focus == Some(i));
    lua.globals().set(
        "GetCurrentKeyBoardFocus",
        lua.create_function(|l, ()| Ok(l.app_data_ref::<Tree>().unwrap().world.focus))?,
    )?;
    lua.globals().set(
        "ScreenFingerprint",
        lua.create_function(|l, ()| {
            let mut t = l.app_data_mut::<Tree>().unwrap();
            Ok(crate::inspect::fingerprint(&mut t))
        })?,
    )?;
    method!("SetDrawLayer", |t, i, v: String, sub: Option<i32>| {
        let p = t.paint(i);
        p.layer = rank(&LAYERS, &v)?;
        p.sub = sub.unwrap_or(0)
    });
    method!("SetFont", |t,
                        i,
                        face: Option<String>,
                        size: Option<f32>,
                        flags: Option<String>| {
        let (Some(face), Some(size)) = (face, size) else {
            return Ok(false);
        };
        if size <= 0. {
            return Ok(false);
        }
        t.edit(i, |s| {
            s.text.face = face;
            s.text.size = size;
            s.text.flags = flags.unwrap_or_default()
        });
        true
    });
    method!("GetFont", |t, i| {
        let f = &t[i].spec.text;
        (f.face.clone(), f.size, f.flags.clone())
    });
    method!("SetJustifyH", |t, i, v: String| t.paint(i).align[0] =
        rank(&["LEFT", "CENTER", "RIGHT"], &v)? as f32 * 0.5);
    method!("SetJustifyV", |t, i, v: String| t.paint(i).align[1] =
        rank(&["TOP", "MIDDLE", "BOTTOM"], &v)? as f32 * 0.5);
    method!("Measure", |t, i, v: Option<String>| {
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
    method!(
        "SetVertexColor",
        |t, i, r: Option<f32>, g: Option<f32>, b: Option<f32>, a: Option<f32>| {
            t.paint(i).tint = [
                r.unwrap_or(1.),
                g.unwrap_or(1.),
                b.unwrap_or(1.),
                a.unwrap_or(1.),
            ]
        }
    );
    method!("GetVertexColor", |t, i| {
        let [r, g, b, a] = t[i].paint.tint;
        (r, g, b, a)
    });
    for op in ["Set", "Get"] {
        m.set(
            format!("{op}TextColor"),
            m.get::<mlua::Function>(format!("{op}VertexColor"))?,
        )?;
    }
    method!(
        "SetShadowColor",
        |t, i, r: Option<f32>, g: Option<f32>, b: Option<f32>, a: Option<f32>| {
            t.paint(i).shadow = [
                r.unwrap_or(0.),
                g.unwrap_or(0.),
                b.unwrap_or(0.),
                a.unwrap_or(1.),
            ]
        }
    );
    method!("SetShadowOffset", |t, i, x: f32, y: f32| t
        .paint(i)
        .shadow_offset =
        [x, y]);
    method!(
        "SetColorTexture",
        |t, i, r: f32, g: f32, b: f32, a: Option<f32>| {
            let p = t.paint(i);
            p.texture = None;
            p.solid = Some([r, g, b, a.unwrap_or(1.)]);
            t.set(i, |s| &mut s.atlas_size, [0.; 2]);
        }
    );
    m.set(
        "TextureRaw",
        lua.create_function(
            |l,
             (i, v, atlas, x, y): (
                NodeId,
                Option<String>,
                bool,
                Option<String>,
                Option<String>,
            )| {
                let mut t = l.app_data_mut::<Tree>().unwrap();
                let assets = l.app_data_ref::<Assets>().unwrap();
                let size = v
                    .as_ref()
                    .filter(|_| atlas)
                    .and_then(|k| assets.get(k))
                    .map_or([0.; 2], |p| [p.width() as f32, p.height() as f32]);
                t.set(i, |s| &mut s.atlas_size, size);
                let p = t.paint(i);
                p.texture = v;
                p.solid = None;
                p.tile = [x, y].map(|s| s.as_deref() == Some("REPEAT"));
                Ok(true)
            },
        )?,
    )?;
    method!("SetRotation", |t, i, v: f32| t.paint(i).rotation = v);
    method!("GetRotation", |t, i| t[i].paint.rotation);
    method!("MaskOnly", |t, i| t.paint(i).mask_only = true);
    method!("AddMaskTexture", |t, i, v: NodeId| {
        if !t[i].paint.masks.contains(&v) {
            t.paint(i).masks.push(v)
        }
    });
    method!("RemoveMaskTexture", |t, i, v: NodeId| t
        .paint(i)
        .masks
        .retain(|k| *k != v));
    method!("SetDesaturation", |t, i, v: f32| t.paint(i).desaturation =
        v.clamp(0., 1.));
    method!("GetDesaturation", |t, i| t[i].paint.desaturation);
    method!("GetTexture", |t, i| t[i].paint.texture.clone());
    method!("SetHorizTile", |t, i, v: bool| t.paint(i).tile[0] = v);
    method!("SetVertTile", |t, i, v: bool| t.paint(i).tile[1] = v);
    method!("SetBlendMode", |t, i, v: String| t.paint(i).add =
        v == "ADD");
    method!("HighlightRaw", |t, i, v: bool| t.paint(i).highlight = v);
    method!("IsHighlightLocked", |t, i| t[i].paint.highlight);
    method!("SetTexCoord", |t, i, v: Variadic<f32>| t.paint(i).uv =
        Some(match v[..] {
            [l, r, a, b] => [[l, a], [l, b], [r, a], [r, b]],
            [a, b, c, d, e, f, g, h] => [[a, b], [c, d], [e, f], [g, h]],
            _ => return Err(Error::runtime("expected four or eight texture coordinates")),
        }));
    method!("SetVertexOffset", |t, i, k: usize, x: f32, y: f32| *t
        .paint(i)
        .offsets
        .get_mut(k.wrapping_sub(1))
        .ok_or_else(|| Error::runtime("bad vertex"))? =
        [x, y]);
    method!("SetThickness", |t, i, v: f32| t.paint(i).thickness = v);
    method!("LineRaw", |t,
                        i,
                        end: bool,
                        p: String,
                        target: Option<NodeId>,
                        x: f32,
                        y: f32| t.paint(i).ends
        [end as usize] =
        Some(Anchor::new(Point::Center, target, point(&p)?, x, y)));
    m.set(
        "SetBackdrop",
        lua.create_function(|l, (i, v): (NodeId, Option<Table>)| {
            let backdrop = if let Some(b) = v {
                let mut insets = [0.; 4];
                if let Some(a) = b.get::<Option<Table>>("insets")? {
                    for (slot, k) in insets.iter_mut().zip(["left", "right", "top", "bottom"]) {
                        *slot = a.get::<Option<f32>>(k)?.unwrap_or_default()
                    }
                }
                Some(Backdrop {
                    bg: b.get("bgFile")?,
                    edge: b.get("edgeFile")?,
                    insets,
                    thickness: b.get::<Option<f32>>("edgeSize")?.unwrap_or(0.),
                    color: [1.; 4],
                    border: [1.; 4],
                })
            } else {
                None
            };
            l.app_data_mut::<Tree>().unwrap().paint(i).backdrop = backdrop;
            Ok(())
        })?,
    )?;
    for (name, border) in [
        ("SetBackdropColor", false),
        ("SetBackdropBorderColor", true),
    ] {
        method!(
            name,
            |t, i, r: f32, g: f32, b: f32, a: Option<f32>| if let Some(bg) =
                &mut t.paint(i).backdrop
            {
                let c = [r, g, b, a.unwrap_or(1.)];
                if border { bg.border = c } else { bg.color = c }
            }
        );
    }
    method!("GradientRaw", |t, i, v: bool, a: [f32; 4], b: [f32; 4]| t
        .paint(i)
        .gradient =
        Some((v, a, b)));
    Ok(m)
}
