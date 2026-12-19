"""Load the Blizzard SharedXML and FrameXML libraries into a WoWSim VM."""
from __future__ import annotations

from collections import defaultdict
import sys
from pathlib import Path
from typing import Any, Dict, Optional, Tuple

_TOOLS_DIR = Path(__file__).resolve().parents[1]
if str(_TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(_TOOLS_DIR))

import game  # noqa: E402
import luagame  # noqa: E402
from wowsim.blizzard_data import install_ui_colors  # noqa: E402

# Exact dependency-ordered Forever 1.60.1 pure-Lua core files from Blizzard's .toc manifests.
SHARED_CORE_FILES: Tuple[str, ...] = tuple(Path(__file__).with_name("shared_core.txt").read_text(encoding="utf8").splitlines())

_SHARED_XML_CACHE: Dict[str, Tuple[Dict[str, Any], Dict[str, Tuple[str, Any]]]] = {}

# Blizzard virtual templates, parsed once per process.
SHARED_VIRTUAL_XML_FILES: Tuple[str, ...] = tuple(Path(__file__).with_name("shared_templates.txt").read_text(encoding="utf8").splitlines())


def install_shared_xml_templates(sim: Any, ui_source: Optional[str] = None) -> int:
    """Register Blizzard's virtual XML templates and intrinsics for this VM."""
    import xml.etree.ElementTree as ET
    src = ui_source or game.UI_SOURCE
    if not src:
        return 0
    addons_dir = Path(src) / "Interface" / "AddOns"
    key = str(addons_dir)
    cached = _SHARED_XML_CACHE.get(key)
    if cached is None:
        tmpls: Dict[str, Any] = {}
        intrs: Dict[str, Tuple[str, Any]] = {}
        if addons_dir.is_dir():
            for rel in SHARED_VIRTUAL_XML_FILES:
                p = addons_dir / rel
                if not p.is_file():
                    continue
                try:
                    root = ET.fromstring(p.read_text(encoding="utf-8-sig", errors="replace").lstrip())
                except ET.ParseError:
                    continue
                for ch in root:
                    tname = ch.attrib.get("name")
                    if not tname:
                        continue
                    if ch.attrib.get("intrinsic", "").lower() == "true":
                        ct = ch.tag.split("}", 1)[-1]
                        base = intrs[ct][0] if ct in intrs else ct
                        intrs[tname] = (base, ch)
                    elif ch.attrib.get("virtual", "").lower() == "true":
                        tmpls[tname] = ch
        cached = (tmpls, intrs)
        _SHARED_XML_CACHE[key] = cached
    tmpls, intrs = cached
    if tmpls:
        sim._xml_templates.update(tmpls)
    if intrs:
        sim._xml_intrinsics.update(intrs)
    return len(tmpls)


def boot_blizzard_shared(
    lua: Any,
    ui_source: Optional[str] = None,
) -> int:
    """Return the number of Blizzard library files executed."""
    install_ui_colors(lua)
    luagame.execute_file(lua, Path(__file__).with_name("pre_shared.lua"), "sim_pre_shared.lua")

    src = ui_source or game.UI_SOURCE
    if not src:
        return 0
    addons_dir = Path(src) / "Interface" / "AddOns"
    if not addons_dir.is_dir():
        return 0

    namespaces = defaultdict(lua.table)
    loaded = 0
    for rel in SHARED_CORE_FILES:
        path = addons_dir / rel
        if path.is_file():
            addon = rel.split("/", 1)[0]
            luagame.execute_file(lua, path, rel, addon, namespaces[addon])
            loaded += 1

    # Only frames inheriting BackdropTemplateMixin have these methods.
    lua.execute(r"""
        if BackdropTemplateMixin and REGION_METHODS then
            REGION_METHODS.SetBackdrop = nil
            REGION_METHODS.GetBackdrop = nil
            REGION_METHODS.SetBackdropColor = nil
            REGION_METHODS.GetBackdropColor = nil
            REGION_METHODS.SetBackdropBorderColor = nil
            REGION_METHODS.GetBackdropBorderColor = nil
        end
    """)
    return loaded
