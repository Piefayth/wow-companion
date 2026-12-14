"""Real Blizzard FrameXML (.xml) loader for WoWSim.

Supports `.toc`-referenced `.xml` files in exact document order:
  - `<Include file="..."/>` (recursive relative `.xml` includes)
  - `<Script file="..."/>` and inline `<Script>...</Script>`
  - `<Font name="..." .../>`
  - Virtual templates (`virtual="true"`) registered for `CreateFrame(..., template)`
  - Concrete frames & nested `<Frames>`, `<Layers>` (`<Texture>`, `<FontString>`),
    `<Size>`, `<Anchors>`, `<Scripts>` (with `OnLoad` execution), `inherits`,
    `mixin`, `parentKey`, `parentArray`, `hidden`, `frameStrata`, `frameLevel`,
    `setAllPoints`, and `$parent` name substitution.
"""
from __future__ import annotations

import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any, Dict, List, Optional, Set

WIDGET_TAGS: Set[str] = {
    "Frame", "Button", "CheckButton", "EditBox", "ScrollFrame", "Slider",
    "StatusBar", "Cooldown", "GameTooltip", "Model", "PlayerModel",
    "DressUpModel", "MessageFrame", "ScrollingMessageFrame", "SimpleHTML",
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
    "OnEnter": "self, motion",
    "OnLeave": "self, motion",
    "OnMouseDown": "self, button",
    "OnMouseUp": "self, button",
    "OnMouseWheel": "self, delta",
    "OnValueChanged": "self, value, userInput",
    "OnTextChanged": "self, userInput",
    "OnSizeChanged": "self, width, height",
    "OnAttributeChanged": "self, name, value",
    "OnVerticalScroll": "self, offset",
    "OnKeyDown": "self, key",
    "OnKeyUp": "self, key",
}


def _tag(elem: ET.Element) -> str:
    t = elem.tag
    return t.split("}", 1)[1] if "}" in t else t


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


def _apply_size(frame: Any, elem: ET.Element) -> None:
    w = elem.attrib.get("x")
    h = elem.attrib.get("y")
    for ch in elem:
        if _tag(ch) == "AbsDimension":
            w = ch.attrib.get("x", w)
            h = ch.attrib.get("y", h)
    if w is not None and h is not None:
        frame.SetSize(frame, float(w), float(h))
    elif w is not None:
        frame.SetWidth(frame, float(w))
    elif h is not None:
        frame.SetHeight(frame, float(h))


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
        elif rel_key and obj.parent is not None:
            cur = obj.parent
            for seg in rel_key.split("."):
                if seg == "$parent":
                    continue
                cur = cur[seg] if cur is not None else None
            rel = cur
        x = _float_attr(ch, "x", 0.0)
        y = _float_attr(ch, "y", 0.0)
        for off in ch:
            if _tag(off) == "Offset":
                for d in off:
                    if _tag(d) == "AbsDimension":
                        x = _float_attr(d, "x", x)
                        y = _float_attr(d, "y", y)
        if rel is not None:
            obj.SetPoint(obj, point, rel, rel_point, x, y)
        else:
            obj.SetPoint(obj, point, x, y)


def _bind_parent_key(parent: Any, obj: Any, elem: ET.Element) -> None:
    if parent is None:
        return
    pkey = elem.attrib.get("parentKey")
    if pkey:
        parent[pkey] = obj
    parr = elem.attrib.get("parentArray")
    if parr:
        arr = parent[parr]
        if arr is None:
            arr = parent._lua_table if hasattr(parent, "_lua_table") else None
        # Allocate via Lua so array semantics stay 1-based
        if arr is None:
            parent[parr] = obj


def _apply_element_body(
    sim: Any,
    frame: Any,
    elem: ET.Element,
    xml_path: Path,
    addon_name: str,
    addon_ns: Any,
    templates: Dict[str, ET.Element],
    run_onload: bool = True,
) -> None:
    """Apply attributes, mixins, size, anchors, layers, child frames, and scripts to `frame`."""
    g = sim.lua.globals()
    parent_name = frame.GetName(frame) if hasattr(frame, "GetName") else None

    # Mixins (comma-separated global mixin table names)
    mixin_attr = elem.attrib.get("mixin")
    if mixin_attr and g.Mixin is not None:
        for mname in [m.strip() for m in mixin_attr.split(",") if m.strip()]:
            mtbl = g[mname]
            if mtbl is not None:
                g.Mixin(frame, mtbl)

    if _bool_attr(elem, "hidden", False):
        frame.Hide(frame)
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
    if _bool_attr(elem, "enableMouse", False):
        frame.EnableMouse(frame, True)

    onload_fn = None
    for ch in elem:
        ct = _tag(ch)
        if ct == "Size":
            _apply_size(frame, ch)
        elif ct == "Anchors":
            _apply_anchors(sim, frame, ch, parent_name)
        elif ct == "Layers":
            for layer_el in ch:
                if _tag(layer_el) != "Layer":
                    continue
                level = layer_el.attrib.get("level", "ARTWORK")
                for reg_el in layer_el:
                    rt = _tag(reg_el)
                    rname = _sub_parent(reg_el.attrib.get("name"), parent_name)
                    if rt == "Texture":
                        tex = frame.CreateTexture(frame, rname, level)
                        if "file" in reg_el.attrib:
                            tex.SetTexture(tex, reg_el.attrib["file"])
                        if "atlas" in reg_el.attrib:
                            tex.SetAtlas(tex, reg_el.attrib["atlas"])
                        if _bool_attr(reg_el, "setAllPoints", False):
                            tex.SetAllPoints(tex)
                        if _bool_attr(reg_el, "hidden", False):
                            tex.Hide(tex)
                        for sub in reg_el:
                            st = _tag(sub)
                            if st == "Size":
                                _apply_size(tex, sub)
                            elif st == "Anchors":
                                _apply_anchors(sim, tex, sub, parent_name)
                            elif st == "Color":
                                tex.SetColorTexture(
                                    tex,
                                    _float_attr(sub, "r", 1.0),
                                    _float_attr(sub, "g", 1.0),
                                    _float_attr(sub, "b", 1.0),
                                    _float_attr(sub, "a", 1.0),
                                )
                        _bind_parent_key(frame, tex, reg_el)
                    elif rt == "FontString":
                        inherits_font = reg_el.attrib.get("inherits")
                        fs = frame.CreateFontString(frame, rname, level, inherits_font)
                        if "text" in reg_el.attrib:
                            txt = reg_el.attrib["text"]
                            fs.SetText(fs, g[txt] if g[txt] is not None else txt)
                        if _bool_attr(reg_el, "hidden", False):
                            fs.Hide(fs)
                        for sub in reg_el:
                            st = _tag(sub)
                            if st == "Size":
                                _apply_size(fs, sub)
                            elif st == "Anchors":
                                _apply_anchors(sim, fs, sub, parent_name)
                        _bind_parent_key(frame, fs, reg_el)
        elif ct == "Frames":
            for child_el in ch:
                if _tag(child_el) in WIDGET_TAGS:
                    instantiate_widget(sim, child_el, frame, xml_path, addon_name, addon_ns, templates)
        elif ct == "Scripts":
            for sc in ch:
                sname = _tag(sc)
                method = sc.attrib.get("method")
                fn_name = sc.attrib.get("function")
                body = (sc.text or "").strip()
                handler = None
                if method:
                    handler = sim.lua.eval(f"function(self, ...) if self[{method!r}] then return self[{method!r}](self, ...) end end")
                elif fn_name:
                    handler = g[fn_name]
                elif body:
                    sig = SCRIPT_SIGNATURES.get(sname, "self, ...")
                    try:
                        handler = sim.lua.eval(f"function({sig})\n{body}\nend")
                    except Exception as exc:
                        g.SIM_LUA_ERRORS[len(g.SIM_LUA_ERRORS) + 1] = f"{addon_name}/{xml_path.name}:{sname}: {exc}"
                if handler is not None:
                    frame.SetScript(frame, sname, handler)
                    if sname == "OnLoad":
                        onload_fn = handler

    if run_onload and onload_fn is not None:
        try:
            onload_fn(frame)
        except Exception as exc:
            g.SIM_LUA_ERRORS[len(g.SIM_LUA_ERRORS) + 1] = f"{addon_name}/{xml_path.name}:OnLoad: {exc}"


def apply_template(
    sim: Any,
    frame: Any,
    template_names: str,
    templates: Dict[str, ET.Element],
    visited: Optional[Set[str]] = None,
) -> None:
    """Apply comma-separated virtual XML templates onto an already-created frame."""
    if not template_names:
        return
    if visited is None:
        visited = set()
    for raw in template_names.split(","):
        tname = raw.strip()
        if not tname or tname in visited:
            continue
        el = templates.get(tname)
        if el is None:
            continue
        visited.add(tname)
        inh = el.attrib.get("inherits")
        if inh:
            apply_template(sim, frame, inh, templates, visited)
        _apply_element_body(sim, frame, el, Path(f"<{tname}>"), "", None, templates, run_onload=True)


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
    parent_name = parent.GetName(parent) if (parent is not None and hasattr(parent, "GetName")) else None
    name = _sub_parent(elem.attrib.get("name"), parent_name)
    if parent is None:
        p_attr = elem.attrib.get("parent")
        parent = g[p_attr] if p_attr else g.UIParent
    inherits = elem.attrib.get("inherits")
    frame = g.CreateFrame(kind, name, parent, inherits)
    _bind_parent_key(parent, frame, elem)
    _apply_element_body(sim, frame, elem, xml_path, addon_name, addon_ns, templates, run_onload=True)
    return frame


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

    text = xml_path.read_text(encoding="utf-8-sig", errors="replace").lstrip()
    if not text:
        return
    root = ET.fromstring(text)
    g = sim.lua.globals()

    for child in root:
        ct = _tag(child)
        if ct == "Include":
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
            fname = child.attrib.get("name")
            if fname and g.CreateFont is not None:
                fobj = g.CreateFont(fname)
                g[fname] = fobj
        elif ct in WIDGET_TAGS:
            if _bool_attr(child, "virtual", False):
                tname = child.attrib.get("name")
                if tname:
                    templates[tname] = child
            else:
                instantiate_widget(sim, child, None, xml_path, addon_name, addon_ns, templates)
