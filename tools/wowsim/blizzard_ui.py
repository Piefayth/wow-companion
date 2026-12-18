"""Opt-in Forever 1.60.1 Blizzard UI frame/panel hierarchy (`WoWSim(..., blizzard_ui=True)`).

Instantiates the standard Blizzard HUD, action bar, chat, unit frame, minimap,
cast bar, tooltip, and panel globals expected by full UI-replacement & skinner
addons (e.g., ElvUI, EllesmereUIBlizzardSkin) with zero overhead when
`blizzard_ui=False` (default). Bytecode-compiled once per process.
"""
from __future__ import annotations

from pathlib import Path
from typing import Any, Optional

import luagame

_BLIZZARD_UI_LUA = Path(__file__).with_name("blizzard_ui.lua").read_text(encoding="utf-8")

_UI_NS = "{http://www.blizzard.com/wow/ui/}"
_ANCHORS: Optional[dict] = None


def _xml_anchors() -> dict:
    """Every named frame's own anchors in Blizzard's XML for this build (`game.UI_SOURCE`)."""
    global _ANCHORS
    if _ANCHORS is not None:
        return _ANCHORS
    import xml.etree.ElementTree as ET

    import game

    if not game.UI_SOURCE:
        raise RuntimeError(game.UI_SOURCE_MISSING)
    out: dict = {}
    for path in sorted((Path(game.UI_SOURCE) / "Interface").rglob("*.xml")):
        try:
            root = ET.parse(path).getroot()
        except ET.ParseError:
            continue
        for el in root.iter():
            name = el.get("name")
            if not name or "$" in name or name in out:
                continue
            anchors = el.find(_UI_NS + "Anchors")
            if anchors is None:
                continue
            spec = []
            for a in anchors.findall(_UI_NS + "Anchor"):
                x, y = float(a.get("x", 0)), float(a.get("y", 0))
                offset = a.find(_UI_NS + "Offset")
                if offset is not None:
                    dim = offset.find(_UI_NS + "AbsDimension")
                    at = dim if dim is not None else offset
                    x, y = float(at.get("x", x)), float(at.get("y", y))
                spec.append({"point": a.get("point"), "to": a.get("relativeTo"), "key": a.get("relativeKey"),
                             "relativePoint": a.get("relativePoint"), "x": x, "y": y})
            out[name] = spec
    _ANCHORS = out
    return out


_BLIZZARD_UI_BC: Optional[bytes] = None


def boot_blizzard_ui(lua: Any) -> None:
    """Install the opt-in Forever 1.60.1 Blizzard UI frame/panel hierarchy into `lua`."""
    global _BLIZZARD_UI_BC
    if _BLIZZARD_UI_BC is None:
        _BLIZZARD_UI_BC = luagame.bytecode(_BLIZZARD_UI_LUA, "@sim_blizzard_ui.lua")
    lua.execute(_BLIZZARD_UI_BC, lua.table_from({k: lua.table_from([lua.table_from({f: v for f, v in a.items() if v is not None}) for a in spec]) for k, spec in _xml_anchors().items()}))
