"""Real Blizzard FrameXML (.xml) parser & instantiator for WoWSim.

Supports real Blizzard & third-party `.xml` files in exact document order:
  - `<Include file="..."/>` (recursive `.xml` and `.lua` includes)
  - `<Script file="..."/>` and inline `<Script>...</Script>`
  - `<ScopedModifier>` transparent wrapper
  - `<Font>` and `<FontFamily>` (with `<FontHeight>`, `<Color>`, `<Shadow>`, `inherits`)
  - `virtual="true"` templates for frames, textures, font strings, lines, masks, fonts & animations
  - `intrinsic="true"` widget definitions (`EventFrame`, `EventButton`, etc.)
  - Concrete frames & nested `<Frames>`, `<ScrollChild>`, `<Layers>` (`<Texture>`, `<MaskTexture>`,
    `<Line>`, `<FontString>`), button/slider/statusbar child textures & fonts, `<Size>`, `<Anchors>`
    (`relativeTo`, `relativeKey`, `<Offset>`), `<KeyValues>`, `<Attributes>`, `<Backdrop>`,
    `<HitRectInsets>`, `<TextInsets>`, `<ClampRectInsets>`, `<ResizeBounds>`, `<PushedTextOffset>`,
    `<TexCoords>`, `<Color>`, `<Animations>` (`<AnimationGroup>`, `<Alpha>`, `<Translation>`,
    `<Scale>`, `<Rotation>`, etc.), `<Scripts>` (`method`, `function`, inline body,
    `inherit="prepend|append"`, `intrinsicOrder="precall|postcall"`), recursive `inherits`,
    `mixin`, `$parent` ancestor resolution, `parentKey`, and 1-based Lua `parentArray`.
"""
from __future__ import annotations

import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any, Dict, List, Optional, Set, Tuple

WIDGET_TAGS: Set[str] = {
    "Frame", "Button", "CheckButton", "EditBox", "ScrollFrame", "Slider",
    "StatusBar", "Cooldown", "GameTooltip", "Model", "PlayerModel",
    "DressUpModel", "CinematicModel", "TabardModel", "ModelScene",
    "CharacterModelScene", "MessageFrame", "ScrollingMessageFrame",
    "SimpleHTML", "ColorSelect", "Minimap", "UnitPositionFrame",
    "TaxiRouteFrame", "QuestPOIFrame", "ScenarioPOIFrame",
    "ArchaeologyDigSiteFrame", "FogOfWarFrame", "OffScreenFrame",
    "Browser", "Checkout", "MovieFrame", "ItemButton", "DropdownButton",
    "DropDownToggleButton", "AuraContainer", "ContainedAlertFrame",
    "EventFrame", "EventButton", "EventScrollFrame", "EventEditBox",
}

REGION_TAGS: Set[str] = {"Texture", "FontString", "Line", "MaskTexture"}

ANIMATION_TAGS: Set[str] = {
    "Animation", "Alpha", "Translation", "Scale", "Rotation",
    "FlipBook", "Path", "LineTranslation", "LineScale",
    "TextureCoordTranslation", "VertexColor",
}

SCRIPT_SIGNATURES: Dict[str, str] = {
    "OnLoad": "self",
    "OnShow": "self",
    "OnHide": "self",
    "OnEvent": "self, event, ...",
    "OnUpdate": "self, elapsed",
    "OnClick": "self, button, down",
    "PreClick": "self, button, down",
    "PostClick": "self, button, down",
    "OnDoubleClick": "self, button",
    "OnEnter": "self, motion",
    "OnLeave": "self, motion",
    "OnMouseDown": "self, button",
    "OnMouseUp": "self, button",
    "OnMouseWheel": "self, delta",
    "OnDragStart": "self, button",
    "OnDragStop": "self",
    "OnReceiveDrag": "self",
    "OnValueChanged": "self, value, userInput",
    "OnMinMaxChanged": "self, min, max",
    "OnTextChanged": "self, userInput",
    "OnEnterPressed": "self",
    "OnEscapePressed": "self",
    "OnTabPressed": "self",
    "OnSpacePressed": "self",
    "OnEditFocusGained": "self",
    "OnEditFocusLost": "self",
    "OnSizeChanged": "self, width, height",
    "OnAttributeChanged": "self, name, value",
    "OnVerticalScroll": "self, offset",
    "OnHorizontalScroll": "self, offset",
    "OnScrollRangeChanged": "self, xrange, yrange",
    "OnKeyDown": "self, key",
    "OnKeyUp": "self, key",
    "OnChar": "self, text",
    "OnEnable": "self",
    "OnDisable": "self",
    "OnPlay": "self",
    "OnFinished": "self, requested",
    "OnStop": "self, requested",
    "OnPause": "self",
    "OnLoop": "self, loopState",
    "OnHyperlinkClick": "self, link, text, button",
    "OnHyperlinkEnter": "self, link, text",
    "OnHyperlinkLeave": "self",
}

_BUTTON_TEXTURE_SETTERS: Dict[str, str] = {
    "NormalTexture": "SetNormalTexture",
    "PushedTexture": "SetPushedTexture",
    "HighlightTexture": "SetHighlightTexture",
    "DisabledTexture": "SetDisabledTexture",
    "CheckedTexture": "SetCheckedTexture",
    "DisabledCheckedTexture": "SetDisabledCheckedTexture",
    "ThumbTexture": "SetThumbTexture",
    "BarTexture": "SetStatusBarTexture",
}

_BUTTON_FONT_SETTERS: Dict[str, str] = {
    "NormalFont": "SetNormalFontObject",
    "HighlightFont": "SetHighlightFontObject",
    "DisabledFont": "SetDisabledFontObject",
}

# Parsed XML cache: resolved Path -> (mtime_ns, size, root Element)
_XML_TREE_CACHE: Dict[Path, Tuple[int, int, ET.Element]] = {}


def _first(val: Any) -> Any:
    """In Lua, `local x = f()` discards extra return values; Lupa wraps multi-returns in a Python tuple."""
    return val[0] if isinstance(val, tuple) else val


def _tag(elem: ET.Element) -> str:
    t = elem.tag
    return t.split("}", 1)[1] if "}" in t else t


def _named_ancestor(obj: Any) -> Optional[str]:
    """Walk parent chain to nearest named ancestor, matching WoW FrameXML `$parent` substitution."""
    cur = obj
    while cur is not None:
        nm = cur.GetName(cur) if hasattr(cur, "GetName") else None
        if nm:
            return str(nm)
        cur = cur.parent if hasattr(cur, "parent") else None
    return None


def _sub_parent(raw: Optional[str], parent_name: Optional[str]) -> Optional[str]:
    if not raw:
        return None
    if "$parent" in raw:
        return raw.replace("$parent", parent_name or "")
    return raw


def _bool_attr(elem: ET.Element, key: str, default: bool = False) -> bool:
    v = elem.attrib.get(key)
    if v is None:
        return default
    return v.strip().lower() in ("true", "1", "yes")


def _float_attr(elem: ET.Element, key: str, default: float = 0.0) -> float:
    v = elem.attrib.get(key)
    if v is None:
        return default
    try:
        return float(v)
    except ValueError:
        return default


def _ensure_xml_helpers(sim: Any) -> None:
    g = sim.lua.globals()
    if g._SIM_XML_APPEND_ARRAY is not None:
        return
    sim.lua.execute(r"""
        function _SIM_XML_APPEND_ARRAY(parent, key, obj)
            local arr = parent[key]
            if type(arr) ~= "table" then
                arr = {}
                parent[key] = arr
            end
            for i = 1, #arr do
                if arr[i] == obj then return end
            end
            arr[#arr + 1] = obj
        end
        function _SIM_XML_RESOLVE_GLOBAL(path)
            local cur = _G
            for seg in tostring(path):gmatch("[^%.]+") do
                if type(cur) ~= "table" then return nil end
                cur = cur[seg]
            end
            return cur
        end
        function _SIM_XML_METHOD_HANDLER(methodName)
            return function(self, ...)
                local fn = self[methodName]
                if type(fn) == "function" then
                    return fn(self, ...)
                end
            end
        end
        function _SIM_XML_CHAIN_SCRIPT(prev, cur, mode)
            if not prev then return cur end
            if not cur then return prev end
            if mode == "prepend" then
                return function(self, ...)
                    cur(self, ...)
                    return prev(self, ...)
                end
            end
            return function(self, ...)
                prev(self, ...)
                return cur(self, ...)
            end
        end
        function _SIM_XML_SET_SCRIPT(obj, sname, handler, isIntrinsic, mode)
            if not obj.SetScript then return end
            if isIntrinsic then
                if mode == "postcall" then
                    obj._xmlPost = obj._xmlPost or {}
                    obj._xmlPost[sname] = _SIM_XML_CHAIN_SCRIPT(obj._xmlPost[sname], handler, "append")
                else
                    obj._xmlPre = obj._xmlPre or {}
                    obj._xmlPre[sname] = _SIM_XML_CHAIN_SCRIPT(obj._xmlPre[sname], handler, "append")
                end
            else
                obj._xmlUser = obj._xmlUser or {}
                if mode == "append" or mode == "prepend" then
                    obj._xmlUser[sname] = _SIM_XML_CHAIN_SCRIPT(obj._xmlUser[sname], handler, mode)
                else
                    obj._xmlUser[sname] = handler
                end
            end
            local pre = obj._xmlPre and obj._xmlPre[sname]
            local usr = obj._xmlUser and obj._xmlUser[sname]
            local post = obj._xmlPost and obj._xmlPost[sname]
            local combined = usr
            if pre then combined = _SIM_XML_CHAIN_SCRIPT(pre, combined, "append") end
            if post then combined = _SIM_XML_CHAIN_SCRIPT(combined, post, "append") end
            if combined then
                obj:SetScript(sname, combined)
            end
        end
        function _SIM_XML_CALL_ONLOAD(frame)
            local wasVis = frame.IsVisible and frame:IsVisible()
            local fn = frame.GetScript and frame:GetScript("OnLoad")
            if type(fn) == "function" then
                fn(frame)
            end
            return wasVis and frame.IsVisible and frame:IsVisible() or false
        end
        function _SIM_XML_CALL_ONSHOW(frame)
            local onShow = frame.GetScript and frame:GetScript("OnShow")
            if type(onShow) == "function" then
                onShow(frame)
            end
        end
    """, name="@sim_framexml_helpers.lua")


def _parse_typed_value(sim: Any, raw_val: Optional[str], vtype: Optional[str]) -> Any:
    t = (vtype or "string").strip().lower()
    if t == "nil":
        return None
    if raw_val is None:
        return None
    if t == "boolean":
        return raw_val.strip().lower() in ("true", "1", "yes")
    if t == "number":
        try:
            f = float(raw_val)
            return int(f) if f.is_integer() and "." not in raw_val else f
        except ValueError:
            return 0
    if t == "global":
        _ensure_xml_helpers(sim)
        return sim.lua.globals()._SIM_XML_RESOLVE_GLOBAL(raw_val.strip())
    return raw_val


def _resolve_color(sim: Any, elem: ET.Element) -> Tuple[float, float, float, float]:
    g = sim.lua.globals()
    cname = elem.attrib.get("color")
    if cname:
        cobj = g[cname]
        if cobj is not None:
            r = float(cobj["r"] if cobj["r"] is not None else 1.0)
            gr = float(cobj["g"] if cobj["g"] is not None else 1.0)
            b = float(cobj["b"] if cobj["b"] is not None else 1.0)
            a_default = float(cobj["a"] if cobj["a"] is not None else 1.0)
            a = _float_attr(elem, "a", a_default)
            return r, gr, b, a
    return (
        _float_attr(elem, "r", 1.0),
        _float_attr(elem, "g", 1.0),
        _float_attr(elem, "b", 1.0),
        _float_attr(elem, "a", 1.0),
    )


def _read_xy(elem: ET.Element, default_x: Optional[float] = None, default_y: Optional[float] = None) -> Tuple[Optional[float], Optional[float]]:
    x = float(elem.attrib["x"]) if "x" in elem.attrib else default_x
    y = float(elem.attrib["y"]) if "y" in elem.attrib else default_y
    for ch in elem:
        if _tag(ch) == "AbsDimension":
            if "x" in ch.attrib:
                x = float(ch.attrib["x"])
            if "y" in ch.attrib:
                y = float(ch.attrib["y"])
    return x, y


def _read_insets(elem: ET.Element) -> Tuple[float, float, float, float]:
    left = _float_attr(elem, "left", 0.0)
    right = _float_attr(elem, "right", 0.0)
    top = _float_attr(elem, "top", 0.0)
    bottom = _float_attr(elem, "bottom", 0.0)
    for ch in elem:
        if _tag(ch) == "AbsInset":
            left = _float_attr(ch, "left", left)
            right = _float_attr(ch, "right", right)
            top = _float_attr(ch, "top", top)
            bottom = _float_attr(ch, "bottom", bottom)
    return left, right, top, bottom


def _read_abs_val(elem: ET.Element) -> Optional[float]:
    if "val" in elem.attrib:
        try:
            return float(elem.attrib["val"])
        except ValueError:
            return None
    for ch in elem:
        if _tag(ch) == "AbsValue" and "val" in ch.attrib:
            try:
                return float(ch.attrib["val"])
            except ValueError:
                return None
    return None


def _apply_size(frame: Any, elem: ET.Element) -> None:
    w, h = _read_xy(elem)
    if w is not None and h is not None:
        frame.SetSize(frame, w, h)
    elif w is not None:
        frame.SetWidth(frame, w)
    elif h is not None:
        frame.SetHeight(frame, h)


def _resolve_relative_key(obj: Any, rel_key: str) -> Any:
    cur = obj.parent if hasattr(obj, "parent") else None
    segs = rel_key.split(".")
    first_parent_consumed = False
    for seg in segs:
        if cur is None:
            return None
        if seg == "$parent":
            if first_parent_consumed:
                cur = cur.parent if hasattr(cur, "parent") else None
            else:
                first_parent_consumed = True
        elif seg:
            cur = cur[seg]
    return cur


def _apply_anchors(sim: Any, obj: Any, anchors_elem: ET.Element, parent_name: Optional[str]) -> None:
    g = sim.lua.globals()
    for ch in anchors_elem:
        if _tag(ch) != "Anchor":
            continue
        point = ch.attrib.get("point", "CENTER")
        rel_point = ch.attrib.get("relativePoint", point)
        rel_name = _sub_parent(ch.attrib.get("relativeTo"), parent_name)
        rel_key = ch.attrib.get("relativeKey")
        rel = None
        if rel_name:
            rel = g[rel_name]
        elif rel_key:
            rel = _resolve_relative_key(obj, rel_key)
        x = _float_attr(ch, "x", 0.0)
        y = _float_attr(ch, "y", 0.0)
        for off in ch:
            if _tag(off) == "Offset":
                ox, oy = _read_xy(off, x, y)
                if ox is not None:
                    x = ox
                if oy is not None:
                    y = oy
        if rel is not None:
            obj.SetPoint(obj, point, rel, rel_point, x, y)
        else:
            obj.SetPoint(obj, point, x, y)


def _bind_parent_key(sim: Any, parent: Any, obj: Any, elem: ET.Element) -> None:
    if parent is None:
        return
    pkey = elem.attrib.get("parentKey")
    if pkey:
        parent[pkey] = obj
    parr = elem.attrib.get("parentArray")
    if parr:
        _ensure_xml_helpers(sim)
        sim.lua.globals()._SIM_XML_APPEND_ARRAY(parent, parr, obj)


def _apply_mixins(sim: Any, obj: Any, elem: ET.Element) -> None:
    g = sim.lua.globals()
    mixin_attr = elem.attrib.get("mixin")
    if not mixin_attr or g.Mixin is None:
        return
    for mname in (m.strip() for m in mixin_attr.split(",") if m.strip()):
        mtbl = g[mname]
        if mtbl is not None:
            g.Mixin(obj, mtbl)


def _apply_key_values(sim: Any, obj: Any, kv_elem: ET.Element) -> None:
    for kv in kv_elem:
        if _tag(kv) != "KeyValue":
            continue
        key = kv.attrib.get("key")
        if not key:
            continue
        val = _parse_typed_value(sim, kv.attrib.get("value"), kv.attrib.get("type"))
        obj[key] = val


def _apply_attributes(sim: Any, obj: Any, attrs_elem: ET.Element) -> None:
    if not hasattr(obj, "SetAttribute"):
        return
    for at in attrs_elem:
        if _tag(at) != "Attribute":
            continue
        aname = at.attrib.get("name")
        if not aname:
            continue
        val = _parse_typed_value(sim, at.attrib.get("value"), at.attrib.get("type"))
        obj.SetAttribute(obj, aname, val)


def _apply_scripts(
    sim: Any,
    obj: Any,
    scripts_elem: ET.Element,
    xml_path: Path,
    addon_name: str,
    is_intrinsic: bool = False,
) -> None:
    _ensure_xml_helpers(sim)
    g = sim.lua.globals()
    for sc in scripts_elem:
        sname = _tag(sc)
        method = sc.attrib.get("method")
        fn_name = sc.attrib.get("function")
        body = (sc.text or "").strip()
        handler = None
        if method:
            handler = g._SIM_XML_METHOD_HANDLER(method)
        elif fn_name:
            handler = g[fn_name]
        elif body:
            sig = SCRIPT_SIGNATURES.get(sname, "self, ...")
            try:
                handler = sim.lua.eval(f"function({sig})\n{body}\nend")
            except Exception as exc:
                g.SIM_LUA_ERRORS[len(g.SIM_LUA_ERRORS) + 1] = f"{addon_name}/{xml_path.name}:{sname}: {exc}"
        if handler is None:
            continue

        inherit_mode = (sc.attrib.get("inherit") or "").strip().lower()
        intrinsic_order = (sc.attrib.get("intrinsicOrder") or "").strip().lower()
        if is_intrinsic:
            mode = intrinsic_order or "precall"
        elif intrinsic_order == "postcall":
            mode = "append"
        elif intrinsic_order == "precall":
            mode = "prepend"
        else:
            mode = inherit_mode
        g._SIM_XML_SET_SCRIPT(obj, sname, handler, is_intrinsic, mode)


def _apply_font_props(sim: Any, font_obj: Any, elem: ET.Element, templates: Dict[str, ET.Element]) -> None:
    """Apply `<Font>` or `<FontString>` typography attributes & child elements."""
    g = sim.lua.globals()
    inh = elem.attrib.get("inherits")
    if inh:
        for tname in (t.strip() for t in inh.split(",") if t.strip()):
            if tname in templates:
                _apply_font_props(sim, font_obj, templates[tname], templates)
            elif g[tname] is not None:
                if hasattr(font_obj, "CopyFontObject") and font_obj.GetObjectType(font_obj) == "Font":
                    font_obj.CopyFontObject(font_obj, g[tname])
                elif hasattr(font_obj, "SetFontObject"):
                    font_obj.SetFontObject(font_obj, g[tname])

    font_path = elem.attrib.get("font")
    height = float(elem.attrib["height"]) if "height" in elem.attrib else None
    flags = ""
    if "outline" in elem.attrib:
        ov = elem.attrib["outline"].upper()
        if ov == "NORMAL":
            flags = "OUTLINE"
        elif ov == "THICK":
            flags = "THICKOUTLINE"
    if _bool_attr(elem, "monochrome", False):
        flags = (flags + ", MONOCHROME").lstrip(", ")

    for sub in elem:
        st = _tag(sub)
        if st == "FontHeight":
            hv = _read_abs_val(sub)
            if hv is not None:
                height = hv
        elif st == "Color":
            r, gr, b, a = _resolve_color(sim, sub)
            if hasattr(font_obj, "SetTextColor"):
                font_obj.SetTextColor(font_obj, r, gr, b, a)
        elif st == "Shadow":
            sx, sy = _read_xy(sub, 0.0, 0.0)
            sc = (0.0, 0.0, 0.0, 1.0)
            for sh_sub in sub:
                sht = _tag(sh_sub)
                if sht == "Offset":
                    ox, oy = _read_xy(sh_sub, sx, sy)
                    if ox is not None:
                        sx = ox
                    if oy is not None:
                        sy = oy
                elif sht == "Color":
                    sc = _resolve_color(sim, sh_sub)
            if hasattr(font_obj, "SetShadowOffset"):
                font_obj.SetShadowOffset(font_obj, sx or 0.0, sy or 0.0)
            if hasattr(font_obj, "SetShadowColor"):
                font_obj.SetShadowColor(font_obj, sc[0], sc[1], sc[2], sc[3])

    if font_path is not None or height is not None or flags:
        cur_f, cur_h, cur_fl = ("Fonts\\FRIZQT__.TTF", 12.0, "")
        if hasattr(font_obj, "GetFont"):
            res = font_obj.GetFont(font_obj)
            if isinstance(res, tuple) and len(res) >= 2 and res[0]:
                cur_f = res[0]
                cur_h = res[1] or 12.0
                cur_fl = res[2] if len(res) >= 3 and res[2] else ""
        font_obj.SetFont(font_obj, font_path or cur_f, height if height is not None else cur_h, flags or cur_fl)

    if "spacing" in elem.attrib and hasattr(font_obj, "SetSpacing"):
        font_obj.SetSpacing(font_obj, _float_attr(elem, "spacing", 0.0))
    if "justifyH" in elem.attrib and hasattr(font_obj, "SetJustifyH"):
        font_obj.SetJustifyH(font_obj, elem.attrib["justifyH"].upper())
    if "justifyV" in elem.attrib and hasattr(font_obj, "SetJustifyV"):
        font_obj.SetJustifyV(font_obj, elem.attrib["justifyV"].upper())
    if "maxLines" in elem.attrib and hasattr(font_obj, "SetMaxLines"):
        try:
            font_obj.SetMaxLines(font_obj, int(elem.attrib["maxLines"]))
        except ValueError:
            pass
    if "wordwrap" in elem.attrib and hasattr(font_obj, "SetWordWrap"):
        font_obj.SetWordWrap(font_obj, _bool_attr(elem, "wordwrap", True))


def _apply_texcoords(tex: Any, tc_elem: ET.Element) -> None:
    for ch in tc_elem:
        if _tag(ch) == "Rect":
            tex.SetTexCoord(
                tex,
                _float_attr(ch, "ULx", 0.0), _float_attr(ch, "ULy", 0.0),
                _float_attr(ch, "LLx", 0.0), _float_attr(ch, "LLy", 1.0),
                _float_attr(ch, "URx", 1.0), _float_attr(ch, "URy", 0.0),
                _float_attr(ch, "LRx", 1.0), _float_attr(ch, "LRy", 1.0),
            )
            return
    tex.SetTexCoord(
        tex,
        _float_attr(tc_elem, "left", 0.0),
        _float_attr(tc_elem, "right", 1.0),
        _float_attr(tc_elem, "top", 0.0),
        _float_attr(tc_elem, "bottom", 1.0),
    )


def _apply_backdrop(sim: Any, frame: Any, bd_elem: ET.Element) -> None:
    bd: Dict[str, Any] = {}
    if "bgFile" in bd_elem.attrib:
        bd["bgFile"] = bd_elem.attrib["bgFile"]
    if "edgeFile" in bd_elem.attrib:
        bd["edgeFile"] = bd_elem.attrib["edgeFile"]
    if "tile" in bd_elem.attrib:
        bd["tile"] = _bool_attr(bd_elem, "tile", False)
    color = None
    border_color = None
    for ch in bd_elem:
        ct = _tag(ch)
        if ct == "EdgeSize":
            v = _read_abs_val(ch)
            if v is not None:
                bd["edgeSize"] = v
        elif ct == "TileSize":
            v = _read_abs_val(ch)
            if v is not None:
                bd["tileSize"] = v
        elif ct == "BackgroundInsets":
            l, r, t, b = _read_insets(ch)
            bd["insets"] = sim.lua.table_from({"left": l, "right": r, "top": t, "bottom": b})
        elif ct == "Color":
            color = _resolve_color(sim, ch)
        elif ct == "BorderColor":
            border_color = _resolve_color(sim, ch)
    if frame["SetBackdrop"] is None:
        g = sim.lua.globals()
        if g.Mixin is not None and g.BackdropTemplateMixin is not None:
            g.Mixin(frame, g.BackdropTemplateMixin)
    if callable(frame["SetBackdrop"]):
        frame.SetBackdrop(frame, sim.lua.table_from(bd))
    if color is not None and callable(frame["SetBackdropColor"]):
        frame.SetBackdropColor(frame, *color)
    if border_color is not None and callable(frame["SetBackdropBorderColor"]):
        frame.SetBackdropBorderColor(frame, *border_color)


def _apply_texture_body(
    sim: Any,
    tex: Any,
    elem: ET.Element,
    parent_name: Optional[str],
    xml_path: Path,
    addon_name: str,
    templates: Dict[str, ET.Element],
) -> None:
    tparent = _first(tex.GetParent(tex)) if hasattr(tex, "GetParent") else None
    if tparent is not None:
        _bind_parent_key(sim, tparent, tex, elem)
    _apply_mixins(sim, tex, elem)
    has_asset = False
    if "file" in elem.attrib:
        tex.SetTexture(tex, elem.attrib["file"])
        has_asset = True
    if "atlas" in elem.attrib:
        tex.SetAtlas(tex, elem.attrib["atlas"], _bool_attr(elem, "useAtlasSize", False))
        has_asset = True
    if "alpha" in elem.attrib:
        tex.SetAlpha(tex, _float_attr(elem, "alpha", 1.0))
    if "alphaMode" in elem.attrib and hasattr(tex, "SetBlendMode"):
        tex.SetBlendMode(tex, elem.attrib["alphaMode"])
    if _bool_attr(elem, "horizTile", False) and hasattr(tex, "SetHorizTile"):
        tex.SetHorizTile(tex, True)
    if _bool_attr(elem, "vertTile", False) and hasattr(tex, "SetVertTile"):
        tex.SetVertTile(tex, True)
    if _bool_attr(elem, "setAllPoints", False):
        tex.SetAllPoints(tex)
    if _bool_attr(elem, "hidden", False):
        tex.Hide(tex)

    for sub in elem:
        st = _tag(sub)
        if st == "Size":
            _apply_size(tex, sub)
        elif st == "Anchors":
            _apply_anchors(sim, tex, sub, parent_name)
        elif st == "TexCoords":
            _apply_texcoords(tex, sub)
        elif st == "Color":
            r, gr, b, a = _resolve_color(sim, sub)
            if has_asset:
                tex.SetVertexColor(tex, r, gr, b, a)
            else:
                tex.SetColorTexture(tex, r, gr, b, a)
        elif st == "KeyValues":
            _apply_key_values(sim, tex, sub)
        elif st == "Animations":
            _apply_animations(sim, tex, sub, xml_path, addon_name, templates)


def _create_texture_from_elem(
    sim: Any,
    frame: Any,
    reg_el: ET.Element,
    level: str,
    sub_level: int,
    parent_name: Optional[str],
    xml_path: Path,
    addon_name: str,
    templates: Dict[str, ET.Element],
    is_mask: bool = False,
) -> Any:
    rname = _sub_parent(reg_el.attrib.get("name"), parent_name)
    inh = reg_el.attrib.get("inherits")
    if is_mask and hasattr(frame, "CreateMaskTexture"):
        tex = _first(frame.CreateMaskTexture(frame, rname, level, inh, sub_level))
    else:
        tex = _first(frame.CreateTexture(frame, rname, level, inh, sub_level))
    _apply_texture_body(sim, tex, reg_el, parent_name, xml_path, addon_name, templates)
    return tex


def _create_fontstring_from_elem(
    sim: Any,
    frame: Any,
    reg_el: ET.Element,
    level: str,
    parent_name: Optional[str],
    xml_path: Path,
    addon_name: str,
    templates: Dict[str, ET.Element],
) -> Any:
    g = sim.lua.globals()
    rname = _sub_parent(reg_el.attrib.get("name"), parent_name)
    inherits_font = reg_el.attrib.get("inherits")
    fs = _first(frame.CreateFontString(frame, rname, level, inherits_font))
    _apply_mixins(sim, fs, reg_el)
    _apply_font_props(sim, fs, reg_el, templates)
    if "text" in reg_el.attrib:
        txt = reg_el.attrib["text"]
        gv = g[txt]
        fs.SetText(fs, gv if isinstance(gv, str) else txt)
    if "alpha" in reg_el.attrib:
        fs.SetAlpha(fs, _float_attr(reg_el, "alpha", 1.0))
    if _bool_attr(reg_el, "setAllPoints", False):
        fs.SetAllPoints(fs)
    if _bool_attr(reg_el, "hidden", False):
        fs.Hide(fs)
    for sub in reg_el:
        st = _tag(sub)
        if st == "Size":
            _apply_size(fs, sub)
        elif st == "Anchors":
            _apply_anchors(sim, fs, sub, parent_name)
        elif st == "KeyValues":
            _apply_key_values(sim, fs, sub)
        elif st == "Animations":
            _apply_animations(sim, fs, sub, xml_path, addon_name, templates)
    _bind_parent_key(sim, frame, fs, reg_el)
    return fs


def _apply_animation_group_body(
    sim: Any,
    grp: Any,
    ag_el: ET.Element,
    parent_name: Optional[str],
    xml_path: Path,
    addon_name: str,
    templates: Dict[str, ET.Element],
) -> None:
    _apply_mixins(sim, grp, ag_el)
    if "looping" in ag_el.attrib and hasattr(grp, "SetLooping"):
        grp.SetLooping(grp, ag_el.attrib["looping"])
    if "setToFinalAlpha" in ag_el.attrib and hasattr(grp, "SetToFinalAlpha"):
        grp.SetToFinalAlpha(grp, _bool_attr(ag_el, "setToFinalAlpha", False))
    for sub in ag_el:
        st = _tag(sub)
        if st == "KeyValues":
            _apply_key_values(sim, grp, sub)
        elif st == "Scripts":
            _apply_scripts(sim, grp, sub, xml_path, addon_name)
        elif st in ANIMATION_TAGS:
            aname = _sub_parent(sub.attrib.get("name"), parent_name)
            ainh = sub.attrib.get("inherits")
            anim = _first(grp.CreateAnimation(grp, st, aname, ainh))
            _apply_mixins(sim, anim, sub)
            if "duration" in sub.attrib and hasattr(anim, "SetDuration"):
                anim.SetDuration(anim, _float_attr(sub, "duration", 0.0))
            if "startDelay" in sub.attrib and hasattr(anim, "SetStartDelay"):
                anim.SetStartDelay(anim, _float_attr(sub, "startDelay", 0.0))
            if "endDelay" in sub.attrib and hasattr(anim, "SetEndDelay"):
                anim.SetEndDelay(anim, _float_attr(sub, "endDelay", 0.0))
            if "order" in sub.attrib and hasattr(anim, "SetOrder"):
                anim.SetOrder(anim, int(_float_attr(sub, "order", 1.0)))
            if "smoothing" in sub.attrib and hasattr(anim, "SetSmoothing"):
                anim.SetSmoothing(anim, sub.attrib["smoothing"])
            if "fromAlpha" in sub.attrib and hasattr(anim, "SetFromAlpha"):
                anim.SetFromAlpha(anim, _float_attr(sub, "fromAlpha", 0.0))
            if "toAlpha" in sub.attrib and hasattr(anim, "SetToAlpha"):
                anim.SetToAlpha(anim, _float_attr(sub, "toAlpha", 1.0))
            if ("offsetX" in sub.attrib or "offsetY" in sub.attrib) and hasattr(anim, "SetOffset"):
                anim.SetOffset(anim, _float_attr(sub, "offsetX", 0.0), _float_attr(sub, "offsetY", 0.0))
            if ("fromScaleX" in sub.attrib or "fromScaleY" in sub.attrib) and hasattr(anim, "SetScaleFrom"):
                anim.SetScaleFrom(anim, _float_attr(sub, "fromScaleX", 1.0), _float_attr(sub, "fromScaleY", 1.0))
            if ("toScaleX" in sub.attrib or "toScaleY" in sub.attrib) and hasattr(anim, "SetScaleTo"):
                anim.SetScaleTo(anim, _float_attr(sub, "toScaleX", 1.0), _float_attr(sub, "toScaleY", 1.0))
            if ("scaleX" in sub.attrib or "scaleY" in sub.attrib) and hasattr(anim, "SetScaleTo"):
                anim.SetScaleTo(anim, _float_attr(sub, "scaleX", 1.0), _float_attr(sub, "scaleY", 1.0))
            if "degrees" in sub.attrib and hasattr(anim, "SetDegrees"):
                anim.SetDegrees(anim, _float_attr(sub, "degrees", 0.0))
            if "radians" in sub.attrib and hasattr(anim, "SetRadians"):
                anim.SetRadians(anim, _float_attr(sub, "radians", 0.0))
            if "childKey" in sub.attrib and hasattr(anim, "SetChildKey"):
                anim.SetChildKey(anim, sub.attrib["childKey"])
            if "targetKey" in sub.attrib and hasattr(anim, "SetTargetKey"):
                anim.SetTargetKey(anim, sub.attrib["targetKey"])
            for asub in sub:
                ast = _tag(asub)
                if ast == "Origin" and hasattr(anim, "SetOrigin"):
                    ox, oy = _read_xy(asub, 0.0, 0.0)
                    anim.SetOrigin(anim, asub.attrib.get("point", "CENTER"), ox or 0.0, oy or 0.0)
                elif ast == "KeyValues":
                    _apply_key_values(sim, anim, asub)
                elif ast == "Scripts":
                    _apply_scripts(sim, anim, asub, xml_path, addon_name)
            _bind_parent_key(sim, grp, anim, sub)


def _apply_animations(
    sim: Any,
    frame: Any,
    anims_elem: ET.Element,
    xml_path: Path,
    addon_name: str,
    templates: Dict[str, ET.Element],
) -> None:
    parent_name = _named_ancestor(frame)
    for ch in anims_elem:
        if _tag(ch) != "AnimationGroup":
            continue
        aname = _sub_parent(ch.attrib.get("name"), parent_name)
        inh = ch.attrib.get("inherits")
        prev_defer = getattr(sim, "_defer_xml_onload", False)
        sim._defer_xml_onload = True
        try:
            grp = _first(frame.CreateAnimationGroup(frame, aname, inh))
        finally:
            sim._defer_xml_onload = prev_defer
        _bind_parent_key(sim, frame, grp, ch)
        _apply_animation_group_body(sim, grp, ch, parent_name, xml_path, addon_name, templates)
        _fire_onload(sim, grp, xml_path, addon_name)


def _fire_onload(sim: Any, obj: Any, xml_path: Path, addon_name: str) -> None:
    _ensure_xml_helpers(sim)
    g = sim.lua.globals()
    fire_show = False
    try:
        fire_show = bool(g._SIM_XML_CALL_ONLOAD(obj))
    except Exception as exc:
        g.SIM_LUA_ERRORS[len(g.SIM_LUA_ERRORS) + 1] = f"{addon_name}/{xml_path.name}:OnLoad: {exc}"
    if fire_show:
        try:
            g._SIM_XML_CALL_ONSHOW(obj)
        except Exception as exc:
            g.SIM_LUA_ERRORS[len(g.SIM_LUA_ERRORS) + 1] = f"{addon_name}/{xml_path.name}:OnShow: {exc}"


def _apply_element_body(
    sim: Any,
    frame: Any,
    elem: ET.Element,
    xml_path: Path,
    addon_name: str,
    addon_ns: Any,
    templates: Dict[str, ET.Element],
    run_onload: bool = False,
    is_intrinsic: bool = False,
) -> None:
    """Apply attributes, mixins, KeyValues, Attributes, size, anchors, layers, child frames,
    animations, and scripts to `frame`. Fires `OnLoad` only when `run_onload=True`."""
    g = sim.lua.globals()
    etag = _tag(elem)
    if etag == "Texture" or etag == "MaskTexture":
        _apply_texture_body(sim, frame, elem, _named_ancestor(frame), xml_path, addon_name, templates)
        return
    if etag == "FontString":
        _apply_mixins(sim, frame, elem)
        _apply_font_props(sim, frame, elem, templates)
        return
    if etag == "AnimationGroup":
        _apply_animation_group_body(sim, frame, elem, _named_ancestor(frame), xml_path, addon_name, templates)
        if run_onload:
            _fire_onload(sim, frame, xml_path, addon_name)
        return

    parent_name = _named_ancestor(frame)
    fparent = _first(frame.GetParent(frame)) if hasattr(frame, "GetParent") else None
    if fparent is not None:
        _bind_parent_key(sim, fparent, frame, elem)
    _apply_mixins(sim, frame, elem)

    # Frame & widget scalar attributes
    if _bool_attr(elem, "hidden", False):
        frame.Hide(frame)
    if "alpha" in elem.attrib:
        frame.SetAlpha(frame, _float_attr(elem, "alpha", 1.0))
    if "scale" in elem.attrib:
        frame.SetScale(frame, _float_attr(elem, "scale", 1.0))
    if "frameStrata" in elem.attrib:
        frame.SetFrameStrata(frame, elem.attrib["frameStrata"])
    if "frameLevel" in elem.attrib:
        try:
            frame.SetFrameLevel(frame, int(elem.attrib["frameLevel"]))
        except ValueError:
            pass
    if "id" in elem.attrib:
        try:
            frame.SetID(frame, int(elem.attrib["id"]))
        except ValueError:
            pass
    if _bool_attr(elem, "setAllPoints", False):
        frame.SetAllPoints(frame)
    if "enableMouse" in elem.attrib:
        frame.EnableMouse(frame, _bool_attr(elem, "enableMouse", False))
    if "enableMouseWheel" in elem.attrib and hasattr(frame, "EnableMouseWheel"):
        frame.EnableMouseWheel(frame, _bool_attr(elem, "enableMouseWheel", False))
    if "enableKeyboard" in elem.attrib and hasattr(frame, "EnableKeyboard"):
        frame.EnableKeyboard(frame, _bool_attr(elem, "enableKeyboard", False))
    if _bool_attr(elem, "movable", False) and hasattr(frame, "SetMovable"):
        frame.SetMovable(frame, True)
    if _bool_attr(elem, "resizable", False) and hasattr(frame, "SetResizable"):
        frame.SetResizable(frame, True)
    if _bool_attr(elem, "clampedToScreen", False) and hasattr(frame, "SetClampedToScreen"):
        frame.SetClampedToScreen(frame, True)
    if _bool_attr(elem, "toplevel", False) and hasattr(frame, "SetToplevel"):
        frame.SetToplevel(frame, True)
    if _bool_attr(elem, "clipChildren", False) and hasattr(frame, "SetClipsChildren"):
        frame.SetClipsChildren(frame, True)
    if _bool_attr(elem, "ignoreParentAlpha", False) and hasattr(frame, "SetIgnoreParentAlpha"):
        frame.SetIgnoreParentAlpha(frame, True)
    if _bool_attr(elem, "ignoreParentScale", False) and hasattr(frame, "SetIgnoreParentScale"):
        frame.SetIgnoreParentScale(frame, True)
    if "registerForClicks" in elem.attrib and hasattr(frame, "RegisterForClicks"):
        clicks = [c.strip() for c in elem.attrib["registerForClicks"].split(",") if c.strip()]
        if clicks:
            frame.RegisterForClicks(frame, *clicks)
    if "registerForDrag" in elem.attrib and hasattr(frame, "RegisterForDrag"):
        drags = [c.strip() for c in elem.attrib["registerForDrag"].split(",") if c.strip()]
        if drags:
            frame.RegisterForDrag(frame, *drags)
    if "text" in elem.attrib and hasattr(frame, "SetText"):
        txt = elem.attrib["text"]
        gv = g[txt]
        frame.SetText(frame, gv if isinstance(gv, str) else txt)

    # Slider / StatusBar / EditBox scalar attributes
    if ("minValue" in elem.attrib or "maxValue" in elem.attrib) and hasattr(frame, "SetMinMaxValues"):
        frame.SetMinMaxValues(frame, _float_attr(elem, "minValue", 0.0), _float_attr(elem, "maxValue", 1.0))
    if "defaultValue" in elem.attrib and hasattr(frame, "SetValue"):
        frame.SetValue(frame, _float_attr(elem, "defaultValue", 0.0))
    if "valueStep" in elem.attrib and hasattr(frame, "SetValueStep"):
        frame.SetValueStep(frame, _float_attr(elem, "valueStep", 0.0))
    if "orientation" in elem.attrib and hasattr(frame, "SetOrientation"):
        frame.SetOrientation(frame, elem.attrib["orientation"])
    if "autoFocus" in elem.attrib and hasattr(frame, "SetAutoFocus"):
        frame.SetAutoFocus(frame, _bool_attr(elem, "autoFocus", True))
    if "multiLine" in elem.attrib and hasattr(frame, "SetMultiLine"):
        frame.SetMultiLine(frame, _bool_attr(elem, "multiLine", False))
    if "numeric" in elem.attrib and hasattr(frame, "SetNumeric"):
        frame.SetNumeric(frame, _bool_attr(elem, "numeric", False))
    if "letters" in elem.attrib and hasattr(frame, "SetMaxLetters"):
        try:
            frame.SetMaxLetters(frame, int(elem.attrib["letters"]))
        except ValueError:
            pass
    if "historyLines" in elem.attrib and hasattr(frame, "SetHistoryLines"):
        try:
            frame.SetHistoryLines(frame, int(elem.attrib["historyLines"]))
        except ValueError:
            pass

    intrinsics: Dict[str, Tuple[str, ET.Element]] = getattr(sim, "_xml_intrinsics", {})

    # Apply KeyValues & Attributes first so child elements / OnLoad observe them immediately
    for ch in elem:
        ct = _tag(ch)
        if ct == "KeyValues":
            _apply_key_values(sim, frame, ch)
        elif ct == "Attributes":
            _apply_attributes(sim, frame, ch)

    for ch in elem:
        ct = _tag(ch)
        if ct in ("KeyValues", "Attributes"):
            continue
        elif ct == "Size":
            _apply_size(frame, ch)
        elif ct == "Anchors":
            _apply_anchors(sim, frame, ch, parent_name)
        elif ct == "Backdrop":
            _apply_backdrop(sim, frame, ch)
        elif ct == "HitRectInsets" and hasattr(frame, "SetHitRectInsets"):
            frame.SetHitRectInsets(frame, *_read_insets(ch))
        elif ct == "TextInsets" and hasattr(frame, "SetTextInsets"):
            frame.SetTextInsets(frame, *_read_insets(ch))
        elif ct == "ClampRectInsets" and hasattr(frame, "SetClampRectInsets"):
            frame.SetClampRectInsets(frame, *_read_insets(ch))
        elif ct == "PushedTextOffset" and hasattr(frame, "SetPushedTextOffset"):
            px, py = _read_xy(ch, 0.0, 0.0)
            frame.SetPushedTextOffset(frame, px or 0.0, py or 0.0)
        elif ct == "ResizeBounds" and hasattr(frame, "SetResizeBounds"):
            min_w, min_h, max_w, max_h = 0.0, 0.0, None, None
            for sub in ch:
                st = _tag(sub)
                if st == "minResize":
                    mw, mh = _read_xy(sub, 0.0, 0.0)
                    min_w, min_h = mw or 0.0, mh or 0.0
                elif st == "maxResize":
                    max_w, max_h = _read_xy(sub)
            if max_w is not None and max_h is not None:
                frame.SetResizeBounds(frame, min_w, min_h, max_w, max_h)
            else:
                frame.SetResizeBounds(frame, min_w, min_h)
        elif ct == "BarColor" and hasattr(frame, "SetStatusBarColor"):
            frame.SetStatusBarColor(frame, *_resolve_color(sim, ch))
        elif ct in _BUTTON_TEXTURE_SETTERS:
            tex = _create_texture_from_elem(sim, frame, ch, "ARTWORK", 0, parent_name, xml_path, addon_name, templates)
            setter = getattr(frame, _BUTTON_TEXTURE_SETTERS[ct], None)
            if setter is not None:
                setter(frame, tex)
        elif ct in _BUTTON_FONT_SETTERS:
            style = ch.attrib.get("style")
            if style:
                setter = getattr(frame, _BUTTON_FONT_SETTERS[ct], None)
                if setter is not None:
                    fobj = g[style] if g[style] is not None else style
                    setter(frame, fobj)
        elif ct == "ButtonText":
            fs = _create_fontstring_from_elem(sim, frame, ch, "OVERLAY", parent_name, xml_path, addon_name, templates)
            if hasattr(frame, "SetFontString"):
                frame.SetFontString(frame, fs)
            if "parentKey" not in ch.attrib and frame["Text"] is None:
                frame["Text"] = fs
        elif ct == "FontString":
            # Direct <FontString> child of <EditBox>
            _apply_font_props(sim, frame, ch, templates)
        elif ct == "Layers":
            for layer_el in ch:
                if _tag(layer_el) != "Layer":
                    continue
                level = layer_el.attrib.get("level", "ARTWORK")
                try:
                    sub_level = int(layer_el.attrib.get("textureSubLevel", "0"))
                except ValueError:
                    sub_level = 0
                for reg_el in layer_el:
                    rt = _tag(reg_el)
                    if rt == "Texture":
                        _create_texture_from_elem(sim, frame, reg_el, level, sub_level, parent_name, xml_path, addon_name, templates)
                    elif rt == "MaskTexture":
                        _create_texture_from_elem(sim, frame, reg_el, level, sub_level, parent_name, xml_path, addon_name, templates, is_mask=True)
                    elif rt == "Line":
                        rname = _sub_parent(reg_el.attrib.get("name"), parent_name)
                        line = _first(frame.CreateLine(frame, rname, level, reg_el.attrib.get("inherits"), sub_level))
                        if "thickness" in reg_el.attrib and hasattr(line, "SetThickness"):
                            line.SetThickness(line, _float_attr(reg_el, "thickness", 1.0))
                        _apply_texture_body(sim, line, reg_el, parent_name, xml_path, addon_name, templates)
                        _bind_parent_key(sim, frame, line, reg_el)
                    elif rt == "FontString":
                        _create_fontstring_from_elem(sim, frame, reg_el, level, parent_name, xml_path, addon_name, templates)
        elif ct == "Frames":
            for child_el in ch:
                child_tag = _tag(child_el)
                if child_tag in WIDGET_TAGS or child_tag in intrinsics:
                    instantiate_widget(sim, child_el, frame, xml_path, addon_name, addon_ns, templates)
        elif ct == "ScrollChild":
            for child_el in ch:
                child_tag = _tag(child_el)
                if child_tag in WIDGET_TAGS or child_tag in intrinsics:
                    sc = instantiate_widget(sim, child_el, frame, xml_path, addon_name, addon_ns, templates)
                    if hasattr(frame, "SetScrollChild"):
                        frame.SetScrollChild(frame, sc)
        elif ct == "Animations":
            _apply_animations(sim, frame, ch, xml_path, addon_name, templates)
        elif ct == "Scripts":
            _apply_scripts(sim, frame, ch, xml_path, addon_name, is_intrinsic=is_intrinsic)

    if run_onload:
        _fire_onload(sim, frame, xml_path, addon_name)


def apply_template(
    sim: Any,
    frame: Any,
    template_names: str,
    templates: Dict[str, ET.Element],
    visited: Optional[Set[str]] = None,
    run_onload: bool = True,
) -> None:
    """Apply comma-separated virtual XML templates recursively (base -> derived),
    firing `OnLoad` ONCE at the outermost level unless deferred by `instantiate_widget`."""
    if not template_names:
        return
    is_root = visited is None
    if visited is None:
        visited = set()
    intrinsics: Dict[str, Tuple[str, ET.Element]] = getattr(sim, "_xml_intrinsics", {})
    for raw in template_names.split(","):
        tname = raw.strip()
        if not tname or tname in visited:
            continue
        el = templates.get(tname)
        if el is None:
            continue
        visited.add(tname)
        el_tag = _tag(el)
        if el_tag in intrinsics and f"__intr:{el_tag}" not in visited:
            visited.add(f"__intr:{el_tag}")
            _apply_element_body(
                sim, frame, intrinsics[el_tag][1], Path(f"<{el_tag}>"), "", None, templates,
                run_onload=False, is_intrinsic=True,
            )
        inh = el.attrib.get("inherits")
        if inh:
            apply_template(sim, frame, inh, templates, visited, run_onload=False)
        _apply_element_body(sim, frame, el, Path(f"<{tname}>"), "", None, templates, run_onload=False)
    if is_root and run_onload and not getattr(sim, "_defer_xml_onload", False):
        _fire_onload(sim, frame, Path(f"<{template_names}>"), "")


def instantiate_widget(
    sim: Any,
    elem: ET.Element,
    parent: Any,
    xml_path: Path,
    addon_name: str,
    addon_ns: Any,
    templates: Dict[str, ET.Element],
) -> Any:
    g = sim.lua.globals()
    kind = _tag(elem)

    parent_name = _named_ancestor(parent)
    name = _sub_parent(elem.attrib.get("name"), parent_name)
    if parent is None:
        p_attr = elem.attrib.get("parent")
        parent = g[p_attr] if p_attr else g.UIParent
    inherits = elem.attrib.get("inherits")

    # Defer template/intrinsic OnLoad until the concrete element's KeyValues, mixins, children & Scripts are applied
    prev_defer = getattr(sim, "_defer_xml_onload", False)
    sim._defer_xml_onload = True
    try:
        frame = _first(g.CreateFrame(kind, name, parent, inherits))
    finally:
        sim._defer_xml_onload = prev_defer

    _apply_element_body(sim, frame, elem, xml_path, addon_name, addon_ns, templates, run_onload=True)
    return frame


def _instantiate_font(sim: Any, elem: ET.Element, templates: Dict[str, ET.Element]) -> None:
    g = sim.lua.globals()
    fname = elem.attrib.get("name")
    if not fname:
        return
    if _bool_attr(elem, "virtual", False):
        templates[fname] = elem
        return
    if g.CreateFont is not None:
        fobj = g[fname] if g[fname] is not None else _first(g.CreateFont(fname))
        g[fname] = fobj
        _apply_font_props(sim, fobj, elem, templates)


def _instantiate_font_family(sim: Any, elem: ET.Element, templates: Dict[str, ET.Element]) -> None:
    g = sim.lua.globals()
    fname = elem.attrib.get("name")
    if not fname:
        return
    if _bool_attr(elem, "virtual", False):
        templates[fname] = elem
        return
    if g.CreateFont is not None:
        fobj = g[fname] if g[fname] is not None else _first(g.CreateFont(fname))
        g[fname] = fobj
        roman_font = None
        fallback_font = None
        for member in elem:
            if _tag(member) != "Member":
                continue
            for fnode in member:
                if _tag(fnode) == "Font":
                    if fallback_font is None:
                        fallback_font = fnode
                    if member.attrib.get("alphabet") == "roman":
                        roman_font = fnode
        chosen = roman_font if roman_font is not None else fallback_font
        if chosen is not None:
            _apply_font_props(sim, fobj, chosen, templates)


def _parse_xml_cached(xml_path: Path) -> Optional[ET.Element]:
    resolved = xml_path.resolve()
    st = resolved.stat()
    cached = _XML_TREE_CACHE.get(resolved)
    if cached is not None and cached[0] == st.st_mtime_ns and cached[1] == st.st_size:
        return cached[2]
    text = resolved.read_text(encoding="utf-8-sig", errors="replace").lstrip()
    if not text:
        return None
    root = ET.fromstring(text)
    _XML_TREE_CACHE[resolved] = (st.st_mtime_ns, st.st_size, root)
    return root


def _process_top_level(
    sim: Any,
    parent_elem: ET.Element,
    xml_path: Path,
    addon_name: str,
    addon_ns: Any,
    templates: Dict[str, ET.Element],
    seen: Set[Path],
) -> None:
    g = sim.lua.globals()
    intrinsics: Dict[str, Tuple[str, ET.Element]] = getattr(sim, "_xml_intrinsics", {})

    for child in parent_elem:
        ct = _tag(child)
        if ct == "ScopedModifier":
            _process_top_level(sim, child, xml_path, addon_name, addon_ns, templates, seen)
        elif ct == "Include":
            rel = child.attrib.get("file", "").replace("\\", "/")
            if rel:
                inc_path = xml_path.parent / rel
                if inc_path.is_file():
                    if inc_path.suffix.lower() == ".lua":
                        try:
                            sim._execute_lua_file(inc_path, addon_name, addon_ns)
                        except Exception as exc:
                            g.SIM_LUA_ERRORS[len(g.SIM_LUA_ERRORS) + 1] = f"{addon_name}/{inc_path.name}: {exc}"
                    else:
                        try:
                            load_xml_file(sim, inc_path, addon_name, addon_ns, templates, seen)
                        except Exception as exc:
                            g.SIM_LUA_ERRORS[len(g.SIM_LUA_ERRORS) + 1] = f"{addon_name}/{inc_path.name}: {exc}"
        elif ct == "Script":
            rel = child.attrib.get("file", "").replace("\\", "/")
            if rel:
                lua_path = xml_path.parent / rel
                if lua_path.is_file():
                    try:
                        sim._execute_lua_file(lua_path, addon_name, addon_ns)
                    except Exception as exc:
                        g.SIM_LUA_ERRORS[len(g.SIM_LUA_ERRORS) + 1] = f"{addon_name}/{lua_path.name}: {exc}"
            elif child.text and child.text.strip():
                try:
                    sim.lua.execute(child.text)
                except Exception as exc:
                    g.SIM_LUA_ERRORS[len(g.SIM_LUA_ERRORS) + 1] = f"{addon_name}/{xml_path.name}: {exc}"
        elif ct == "Font":
            _instantiate_font(sim, child, templates)
        elif ct == "FontFamily":
            _instantiate_font_family(sim, child, templates)
        elif ct in REGION_TAGS or ct == "AnimationGroup":
            if _bool_attr(child, "virtual", False):
                tname = child.attrib.get("name")
                if tname:
                    templates[tname] = child
        elif ct in WIDGET_TAGS or ct in intrinsics:
            if _bool_attr(child, "intrinsic", False):
                iname = child.attrib.get("name")
                if iname:
                    base_tag = intrinsics[ct][0] if ct in intrinsics else ct
                    intrinsics[iname] = (base_tag, child)
            elif _bool_attr(child, "virtual", False):
                tname = child.attrib.get("name")
                if tname:
                    templates[tname] = child
            else:
                instantiate_widget(sim, child, None, xml_path, addon_name, addon_ns, templates)


def load_xml_file(
    sim: Any,
    xml_path: Path,
    addon_name: str,
    addon_ns: Any,
    templates: Dict[str, ET.Element],
    seen: Optional[Set[Path]] = None,
) -> None:
    """Parse and execute a FrameXML `.xml` file in exact document order."""
    resolved = xml_path.resolve()
    if seen is None:
        seen = set()
    if resolved in seen or not xml_path.is_file():
        return
    seen.add(resolved)

    root = _parse_xml_cached(xml_path)
    if root is None:
        return
    _process_top_level(sim, root, xml_path, addon_name, addon_ns, templates, seen)
