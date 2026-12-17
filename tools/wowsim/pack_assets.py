"""Prepare the native WoWSim pack from the installed client's extracted assets."""
from __future__ import annotations

from pathlib import Path
import csv
from dataclasses import dataclass
import json
import os
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from typing import Any, Dict, List, Optional, Tuple

from PIL import Image

_TOOLS_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _TOOLS_DIR not in sys.path:
    sys.path.insert(0, _TOOLS_DIR)

import game  # noqa: E402
import guard  # noqa: E402

from wowsim.blizzard_data import atlases, client_data, executable, font_globals, font_xml  # noqa: E402


BLIZZARD_TEXTURES = [
    r"Interface\Tooltips\UI-Tooltip-Background",
    r"Interface\DialogFrame\UI-DialogBox-Background-Dark",
    r"Interface\DialogFrame\UI-DialogBox-Border",
    r"Interface\MoneyFrame\UI-GoldIcon",
    r"Interface\MoneyFrame\UI-SilverIcon",
    r"Interface\MoneyFrame\UI-CopperIcon",
    r"Interface\Icons\UI_Chat",
    r"Interface\Icons\INV_Misc_QuestionMark",
    r"Interface\Buttons\CheckButtonHilight",
    r"Interface\Common\spacer",
    r"Interface\Minimap\MinimapArrow",
    r"Interface\Minimap\UI-Minimap-Background",
    r"Interface\Minimap\MiniMap-TrackingBorder",
]

# Standard Blizzard GlobalColor definitions (matching Forever 1.60.1 GlobalColor.db2 / SharedColorConstants)
NAMED_COLORS: Dict[str, Tuple[float, float, float, float]] = {
    "NORMAL_FONT_COLOR": (1.0, 0.82, 0.0, 1.0),
    "WHITE_FONT_COLOR": (1.0, 1.0, 1.0, 1.0),
    "HIGHLIGHT_FONT_COLOR": (1.0, 1.0, 1.0, 1.0),
    "BLACK_FONT_COLOR": (0.0, 0.0, 0.0, 1.0),
    "DISABLED_FONT_COLOR": (0.498, 0.498, 0.498, 1.0),
    "GRAY_FONT_COLOR": (0.502, 0.502, 0.502, 1.0),
    "LIGHTGRAY_FONT_COLOR": (0.6, 0.6, 0.6, 1.0),
    "RED_FONT_COLOR": (1.0, 0.1, 0.1, 1.0),
    "GREEN_FONT_COLOR": (0.1, 1.0, 0.1, 1.0),
    "YELLOW_FONT_COLOR": (1.0, 1.0, 0.0, 1.0),
    "DARKYELLOW_FONT_COLOR": (1.0, 0.82, 0.0, 1.0),
    "ORANGE_FONT_COLOR": (1.0, 0.5, 0.25, 1.0),
    "LIGHTBLUE_FONT_COLOR": (0.533, 0.8, 1.0, 1.0),
    "GOLD_FONT_COLOR": (0.949, 0.902, 0.6, 1.0),
    "DIM_RED_FONT_COLOR": (0.8, 0.1, 0.1, 1.0),
    "PASSIVE_SPELL_FONT_COLOR": (0.77, 0.64, 0.0, 1.0),
    "BATTLENET_FONT_COLOR": (0.510, 0.773, 1.0, 1.0),
    "TRANSMOGRIFY_FONT_COLOR": (1.0, 0.5, 1.0, 1.0),
    "TRIVIAL_DIFFICULTY_COLOR": (0.5, 0.5, 0.5, 1.0),
    "EASY_DIFFICULTY_COLOR": (0.25, 0.75, 0.25, 1.0),
    "FAIR_DIFFICULTY_COLOR": (1.0, 1.0, 0.0, 1.0),
    "DIFFICULT_DIFFICULTY_COLOR": (1.0, 0.5, 0.25, 1.0),
    "IMPOSSIBLE_DIFFICULTY_COLOR": (1.0, 0.1, 0.1, 1.0),
    "ITEM_POOR_COLOR": (0.62, 0.62, 0.62, 1.0),
    "ITEM_STANDARD_COLOR": (1.0, 1.0, 1.0, 1.0),
    "ITEM_GOOD_COLOR": (0.12, 1.0, 0.0, 1.0),
    "ITEM_SUPERIOR_COLOR": (0.0, 0.44, 0.87, 1.0),
    "ITEM_EPIC_COLOR": (0.64, 0.21, 0.93, 1.0),
    "ITEM_LEGENDARY_COLOR": (1.0, 0.5, 0.0, 1.0),
    "ITEM_ARTIFACT_COLOR": (0.9, 0.8, 0.5, 1.0),
    "ITEM_WOW_TOKEN_COLOR": (0.0, 0.8, 1.0, 1.0),
    "PURE_WHITE_COLOR": (1.0, 1.0, 1.0, 1.0),
    "PURE_GREEN_COLOR": (0.0, 1.0, 0.0, 1.0),
    "PURE_RED_COLOR": (1.0, 0.0, 0.0, 1.0),
    "BRIGHTBLUE_FONT_COLOR": (0.0, 0.57, 1.0, 1.0),
    "AREA_DESCRIPTION_FONT_COLOR": (1.0, 0.96, 0.72, 1.0),
    "QUEST_OBJECTIVE_FONT_COLOR": (0.8, 0.8, 0.8, 1.0),
}

@dataclass
class FontSpec:
    name: str
    font: str = r"Fonts\FRIZQT__.TTF"
    height: float = 12.0
    flags: str = ""
    color: Tuple[float, float, float, float] = (1.0, 1.0, 1.0, 1.0)
    shadow_offset: Tuple[float, float] = (0.0, 0.0)
    shadow_color: Tuple[float, float, float, float] = (0.0, 0.0, 0.0, 0.0)
    spacing: float = 0.0
    justify_h: str = "CENTER"
    justify_v: str = "MIDDLE"


def _parse_color_elem(elem: ET.Element) -> Tuple[float, float, float, float]:
    cname = elem.attrib.get("color")
    if cname and cname in NAMED_COLORS:
        c = NAMED_COLORS[cname]
        a = float(elem.attrib.get("a", c[3]))
        return (c[0], c[1], c[2], a)
    r = float(elem.attrib.get("r", 1.0))
    g = float(elem.attrib.get("g", 1.0))
    b = float(elem.attrib.get("b", 1.0))
    a = float(elem.attrib.get("a", 1.0))
    return (r, g, b, a)


def _strip_ns(tag: str) -> str:
    return tag.split("}", 1)[-1] if "}" in tag else tag


def _font_objects() -> Dict[str, FontSpec]:
    raw_defs: Dict[str, Dict[str, Any]] = {}

    def apply_font_node(node: ET.Element, target: Dict[str, Any]) -> None:
        if "font" in node.attrib:
            target["font"] = node.attrib["font"]
        if "height" in node.attrib:
            target["height"] = float(node.attrib["height"])
        if "outline" in node.attrib:
            ov = node.attrib["outline"].upper()
            if ov == "NORMAL":
                target["flags"] = "OUTLINE"
            elif ov == "THICK":
                target["flags"] = "THICKOUTLINE"
            elif ov == "NONE":
                target["flags"] = ""
        if node.attrib.get("monochrome", "").lower() == "true":
            target["flags"] = (target.get("flags", "") + ", MONOCHROME").lstrip(", ")
        if "spacing" in node.attrib:
            target["spacing"] = float(node.attrib["spacing"])
        if "justifyH" in node.attrib:
            target["justify_h"] = node.attrib["justifyH"].upper()
        if "justifyV" in node.attrib:
            target["justify_v"] = node.attrib["justifyV"].upper()
        for child in node:
            ctag = _strip_ns(child.tag)
            if ctag == "Color":
                target["color"] = _parse_color_elem(child)
            elif ctag == "FontHeight":
                for sub in child:
                    if _strip_ns(sub.tag) == "AbsValue" and "val" in sub.attrib:
                        target["height"] = float(sub.attrib["val"])
            elif ctag == "Shadow":
                sx = float(child.attrib.get("x", 0.0))
                sy = float(child.attrib.get("y", 0.0))
                sc = (0.0, 0.0, 0.0, 1.0)
                for sub in child:
                    stag = _strip_ns(sub.tag)
                    if stag == "Offset":
                        for dim in sub:
                            if _strip_ns(dim.tag) == "AbsDimension":
                                sx = float(dim.attrib.get("x", sx))
                                sy = float(dim.attrib.get("y", sy))
                    elif stag == "Color":
                        sc = _parse_color_elem(sub)
                target["shadow_offset"] = (sx, sy)
                target["shadow_color"] = sc

    for root in font_xml():
        for elem in root:
            tag = _strip_ns(elem.tag)
            name = elem.attrib.get("name")
            if not name:
                continue
            if tag == "FontFamily":
                entry: Dict[str, Any] = {"inherits": elem.attrib.get("inherits")}
                for member in elem:
                    if _strip_ns(member.tag) == "Member" and member.attrib.get("alphabet") == "roman":
                        for fnode in member:
                            if _strip_ns(fnode.tag) == "Font":
                                apply_font_node(fnode, entry)
                raw_defs[name] = entry
            elif tag == "Font":
                entry = {"inherits": elem.attrib.get("inherits")}
                apply_font_node(elem, entry)
                raw_defs[name] = entry

    resolved: Dict[str, FontSpec] = {}

    def resolve(name: str, seen: Optional[set] = None) -> FontSpec:
        if name in resolved:
            return resolved[name]
        if seen is None:
            seen = set()
        if name in seen or name not in raw_defs:
            return FontSpec(name=name)
        seen.add(name)
        raw = raw_defs[name]
        parent_name = raw.get("inherits")
        if parent_name and parent_name in raw_defs:
            base_spec = resolve(parent_name, seen)
            spec = FontSpec(
                name=name,
                font=base_spec.font,
                height=base_spec.height,
                flags=base_spec.flags,
                color=base_spec.color,
                shadow_offset=base_spec.shadow_offset,
                shadow_color=base_spec.shadow_color,
                spacing=base_spec.spacing,
                justify_h=base_spec.justify_h,
                justify_v=base_spec.justify_v,
            )
        else:
            spec = FontSpec(name=name)
        if "font" in raw:
            spec.font = raw["font"]
        if "height" in raw:
            spec.height = raw["height"]
        if "flags" in raw:
            spec.flags = raw["flags"]
        if "color" in raw:
            spec.color = raw["color"]
        if "shadow_offset" in raw:
            spec.shadow_offset = raw["shadow_offset"]
        if "shadow_color" in raw:
            spec.shadow_color = raw["shadow_color"]
        if "spacing" in raw:
            spec.spacing = raw["spacing"]
        if "justify_h" in raw:
            spec.justify_h = raw["justify_h"]
        if "justify_v" in raw:
            spec.justify_v = raw["justify_v"]
        resolved[name] = spec
        return spec

    for n in raw_defs:
        resolve(n)

    return resolved


def _parse_gamepad_atlases(ui_source: str) -> Dict[str, Dict[str, str]]:
    """Parse InputIconTexture.lua for Normal gamepad button atlas names per label style."""
    path = os.path.join(
        ui_source, "Interface", "AddOns", "Blizzard_SharedXML", "Shared", "InputIcons", "InputIconTexture.lua"
    )
    out: Dict[str, Dict[str, str]] = {"Shapes": {}, "Letters": {}, "Reverse": {}, "Generic": {}}
    if not os.path.isfile(path):
        return out
    text = open(path, encoding="utf-8", errors="replace").read()

    # Map Blizzard GAMEPAD_* constants to WoW key names (PAD1..PAD4, PADLSHOULDER, etc.)
    const_to_key = {
        "GAMEPAD_FACE_BOTTOM": "PAD1",
        "GAMEPAD_FACE_RIGHT": "PAD2",
        "GAMEPAD_FACE_LEFT": "PAD3",
        "GAMEPAD_FACE_TOP": "PAD4",
        "GAMEPAD_SHOULDER_LEFT": "PADLSHOULDER",
        "GAMEPAD_SHOULDER_RIGHT": "PADRSHOULDER",
        "GAMEPAD_TRIGGER_LEFT": "PADLTRIGGER",
        "GAMEPAD_TRIGGER_RIGHT": "PADRTRIGGER",
        "GAMEPAD_DPAD": "DIRPAD",
        "GAMEPAD_DPAD_HORIZONTAL": "DIRPADHORIZONTAL",
        "GAMEPAD_DPAD_VERTICAL": "DIRPADVERTICAL",
        "GAMEPAD_DPAD_TOP": "PADDUP",
        "GAMEPAD_DPAD_BOTTOM": "PADDDOWN",
        "GAMEPAD_DPAD_LEFT": "PADDLEFT",
        "GAMEPAD_DPAD_RIGHT": "PADDRIGHT",
        "GAMEPAD_STICK_LEFT": "PADLSTICK",
        "GAMEPAD_STICK_RIGHT": "PADRSTICK",
        "GAMEPAD_STICK_LEFT_PRESS": "PADLSTICK",
        "GAMEPAD_STICK_RIGHT_PRESS": "PADRSTICK",
        "GAMEPAD_MENU_LEFT": "PADBACK",
        "GAMEPAD_MENU_RIGHT": "PADFORWARD",
        "GAMEPAD_MENU_CENTER": "PADSYSTEM",
    }

    # Parse sections by target variable name (iconSet -> Generic/Letters, shapes -> Shapes, reverse -> Reverse)
    pat = re.compile(
        r'(\w+):SetInputIconTextureForKey\(\s*([A-Z0-9_]+)\s*,\s*InputIconTextureState\.Normal\s*,\s*"([^"]+)"\s*\)'
    )
    for var, const, atlas in pat.findall(text):
        key = const_to_key.get(const)
        if not key:
            continue
        if var == "shapes":
            out["Shapes"][key] = atlas
        elif var == "reverse":
            out["Reverse"][key] = atlas
        elif var == "iconSet":
            out["Letters"][key] = atlas
            out["Generic"][key] = atlas
    return out


class AssetStore:
    def __init__(self):
        if not game.UI_SOURCE:
            raise RuntimeError(game.UI_SOURCE_MISSING)
        directory, self.client_version = client_data()
        self.cache_dir = directory
        self.fonts = {path.name.lower(): path.name for path in (directory / "fonts").iterdir()}
        self.font_objects = _font_objects()
        self.gamepad_atlases = _parse_gamepad_atlases(game.UI_SOURCE)
        self.manifest = json.loads((directory / "manifest.json").read_bytes())
        self.map_art = self._load_map_art()
        with guard.produce(directory / "native.json") as out:
            if out:
                out.write(_pack(self))

    def _load_map_art(self) -> Dict[int, Dict[str, Any]]:
        gd = os.path.join(game.HOME, "gamedata", self.client_version)
        style_layers: Dict[int, List[Dict[str, Any]]] = {}
        with open(os.path.join(gd, "UiMapArtStyleLayer.csv"), encoding="utf-8", newline="") as fh:
            for row in csv.DictReader(fh):
                sid = int(row["UiMapArtStyleID"])
                style_layers.setdefault(sid, []).append(
                    {
                        "layerIndex": int(row["LayerIndex"]),
                        "layerWidth": int(row["LayerWidth"]),
                        "layerHeight": int(row["LayerHeight"]),
                        "tileWidth": int(row["TileWidth"]),
                        "tileHeight": int(row["TileHeight"]),
                        "minScale": float(row.get("MinScale", 1.0) or 1.0),
                        "maxScale": float(row.get("MaxScale", 1.0) or 1.0),
                    }
                )
        for lst in style_layers.values():
            lst.sort(key=lambda d: d["layerIndex"])

        art_style: Dict[int, int] = {}
        with open(os.path.join(gd, "UiMapArt.csv"), encoding="utf-8", newline="") as fh:
            for row in csv.DictReader(fh):
                art_style[int(row["ID"])] = int(row["UiMapArtStyleID"])

        art_tiles: Dict[Tuple[int, int], List[Tuple[int, int, int]]] = {}
        with open(os.path.join(gd, "UiMapArtTile.csv"), encoding="utf-8", newline="") as fh:
            for row in csv.DictReader(fh):
                aid = int(row["UiMapArtID"])
                li = int(row["LayerIndex"])
                art_tiles.setdefault((aid, li), []).append(
                    (
                        int(row["RowIndex"]),
                        int(row["ColIndex"]),
                        int(row["FileDataID"]),
                    )
                )
        for lst in art_tiles.values():
            lst.sort()

        map_art: Dict[int, Dict[str, Any]] = {}
        with open(os.path.join(gd, "UiMapXMapArt.csv"), encoding="utf-8", newline="") as fh:
            for row in csv.DictReader(fh):
                mid = int(row["UiMapID"])
                aid = int(row["UiMapArtID"])
                if mid in map_art:
                    continue
                sid = art_style.get(aid)
                layers = style_layers.get(sid, [])
                tiles_by_layer = {}
                for idx, _layer in enumerate(layers, start=1):
                    # WoW Lua uses 1-based layerIndex in GetMapArtLayerTextures
                    raw_tiles = art_tiles.get((aid, idx - 1), [])
                    tiles_by_layer[idx] = [fdid for _, _, fdid in raw_tiles]
                map_art[mid] = {"art_id": aid, "layers": layers, "tiles": tiles_by_layer}

        return map_art

    def get_font_spec(self, name: str) -> FontSpec:
        return self.font_objects[name]

    def get_gamepad_atlas(self, key: str, style: str = "Shapes") -> Optional[str]:
        table = self.gamepad_atlases.get(style) or self.gamepad_atlases.get("Shapes", {})
        return table.get(key)

    def load_atlas_image(self, name: str):
        key = name.lower()
        path = self.cache_dir / "atlases" / f"{key}.png"
        if not path.is_file():
            return None, None
        with Image.open(path) as image:
            return image.convert("RGBA"), atlases().get(key)

    def audit_companion_assets(self) -> Dict[str, Any]:
        """Check the packed client assets and the checkout's addon art."""
        root = Path(_TOOLS_DIR).parent / "addon"
        art_files = [
            file for name in ("WowCompanion", "WowCompanion_Window") for file in (root / name / "Art").glob("*.tga")
        ]
        art_bad = []
        for file in art_files:
            try:
                with Image.open(file) as image:
                    image.load()
            except OSError:
                art_bad.append(str(file))
        art_ok = len(art_files) - len(art_bad)

        # Core WoW fonts & Companion FontObjects
        companion_fonts = [
            "GameFontNormal",
            "GameFontNormalSmall",
            "GameFontNormalLarge",
            "GameFontHighlight",
            "GameFontHighlightSmall",
            "GameFontHighlightLarge",
            "GameFontHighlightMed2",
            "GameFontDisableSmall",
            "ChatFontNormal",
            "NumberFontNormal",
        ]
        fonts_ok = 0
        fonts_missing = []
        for fn in companion_fonts:
            spec = self.font_objects.get(fn)
            if spec and spec.font.replace("\\", "/").split("/")[-1].lower() in self.fonts:
                fonts_ok += 1
            else:
                fonts_missing.append(fn)

        # Blizzard textures used across Companion UI
        blizz_tex_ok = 0
        blizz_tex_missing = []
        for t in BLIZZARD_TEXTURES:
            if (fd := self.manifest.get(t.lower() + ".blp")) and (self.cache_dir / "textures" / f"{fd}.png").is_file():
                blizz_tex_ok += 1
            else:
                blizz_tex_missing.append(t)

        # Blizzard atlases used across Companion UI + Shapes gamepad glyphs
        blizz_atlases = [
            "CircleMask",
            "FlightMaster",
            "UI-QuestTracker-Secondary-Objective-Header",
            "Waypoint-MapPin-Untracked",
            "common-icon-backarrow",
            "common-icon-checkmark",
            "common-icon-forwardarrow",
            "common-icon-redx",
            "common-search-clearbutton",
            "common-search-magnifyingglass",
            "communities-icon-notification",
            "uitools-icon-chevron-right",
            "voicechat-icon-mic",
        ]
        for key in (
            "PAD1",
            "PAD2",
            "PAD3",
            "PAD4",
            "PADLSHOULDER",
            "PADRSHOULDER",
            "PADLTRIGGER",
            "PADRTRIGGER",
            "DIRPADVERTICAL",
            "DIRPADHORIZONTAL",
        ):
            a = self.get_gamepad_atlas(key, "Shapes")
            if a:
                blizz_atlases.append(a)

        atlases_ok = 0
        atlases_missing = []
        for a in blizz_atlases:
            img, info = self.load_atlas_image(a)
            if img is not None and info is not None:
                atlases_ok += 1
            else:
                atlases_missing.append(a)

        return {
            "client_version": self.client_version,
            "build_key": self.cache_dir.name,
            "cache_dir": str(self.cache_dir),
            "extracted_ttf_count": len(self.fonts),
            "extracted_ttfs": sorted(self.fonts.values()),
            "font_objects_total": len(self.font_objects),
            "manifest_entries": len(self.manifest),
            "atlas_entries": len(atlases()),
            "map_art_maps": len(self.map_art),
            "companion_tga_resolved": art_ok,
            "companion_tga_total": len(art_files),
            "companion_tga_missing": art_bad,
            "companion_fonts_resolved": fonts_ok,
            "companion_fonts_total": len(companion_fonts),
            "companion_fonts_missing": fonts_missing,
            "blizzard_textures_resolved": blizz_tex_ok,
            "blizzard_textures_total": len(BLIZZARD_TEXTURES),
            "blizzard_textures_missing": blizz_tex_missing,
            "blizzard_atlases_resolved": atlases_ok,
            "blizzard_atlases_total": len(blizz_atlases),
            "blizzard_atlases_missing": atlases_missing,
            "total_missing": len(art_bad) + len(fonts_missing) + len(blizz_tex_missing) + len(atlases_missing),
        }


def maps(version) -> Any:
    gd = os.path.join(game.HOME, "gamedata", version)
    uimap_csv = os.path.join(gd, "UiMap.csv")
    assign_csv = os.path.join(gd, "UiMapAssignment.csv")
    out: Dict[int, Dict[str, Any]] = {}
    if os.path.isfile(uimap_csv):
        with open(uimap_csv, encoding="utf-8", newline="") as fh:
            for r in csv.DictReader(fh):
                out[int(r["ID"])] = {
                    "name": r["Name_lang"],
                    "parent": int(r["ParentUiMapID"]),
                    "type": int(r["Type"]),
                }
    if os.path.isfile(assign_csv):
        spans: Dict[int, List[Dict[str, str]]] = {}
        with open(assign_csv, encoding="utf-8", newline="") as fh:
            for a in csv.DictReader(fh):
                if (float(a["UiMin_0"]), float(a["UiMin_1"]), float(a["UiMax_0"]), float(a["UiMax_1"])) == (0, 0, 1, 1):
                    spans.setdefault(int(a["UiMapID"]), []).append(a)
        for mid, rows in spans.items():
            a = min(rows, key=lambda r: int(r["OrderIndex"]))
            if mid in out:
                out[mid].update(
                    inst=int(a["MapID"]),
                    bottom=float(a["Region_0"]),
                    right=float(a["Region_1"]),
                    top=float(a["Region_3"]),
                    left=float(a["Region_4"]),
                )
    return out


def _pack(store: AssetStore) -> bytes:
    cache = store.cache_dir
    art = {mid: store.map_art[mid] for mid in (1454, 1451) if mid in store.map_art}
    ids = {fd for data in art.values() for layer in data["tiles"].values() for fd in layer}

    items = []
    classes = {0: "Consumable", 4: "Armor", 7: "Trade Goods"}
    subclasses = {
        0: {1: "Potion", 2: "Elixir", 3: "Flask"},
        4: {0: "Miscellaneous", 2: "Leather"},
        7: {5: "Cloth", 6: "Leather", 7: "Metal & Stone", 9: "Herb", 11: "Other", 12: "Enchanting"},
    }
    # Inventory, mail, auction lots, and the products and reagents in the recipe previews.
    for i in (2318, 4234, 8170, 14047, 13452, 13468, 13444, 13446, 10620, 12363, 12811, 15417, 13510,
              14344, 11815, 8345, 4304, 8368, 8146, 8343, 8172, 13463, 13467, 8925, 13511, 13512):
        it = game.item(i)
        ids.add(it.icon)
        items.append(dict(id=i, name=it.name, quality=it.quality, ilvl=it.level, req=it.required_level,
                          classID=it.cls, subclassID=it.sub, cls=classes[it.cls],
                          sub=subclasses[it.cls][it.sub],
                          stack=it.stack, icon=it.icon, vendor=it.sell))
    # Journal, map overlays and chrome.
    ids.update({
        130718, 130841, 130862, 130863, 130871, 130924, 131072, 132161, 132164, 132261, 132268, 132794, 132882,
        132903, 133134, 133471, 133473, 133628, 133633, 133639, 133741, 133743, 133784, 133785, 133787, 133849,
        133971, 134109, 134207, 134248, 134252, 134256, 134269, 134327, 134366, 134376, 134400, 134414, 134441,
        134578, 134812, 134834, 134842, 134856, 134909, 134939, 135215, 135966, 136041, 136078, 136096, 136240,
        136241, 136243, 136244, 136245, 136246, 136247, 136248, 136249, 136430, 136431, 136467, 136810, 137008,
        137056, 237381, 237617, 237618, 237620, 312922, 374155, 423809, 423811, 423813, 1319037, 2056011,
        8093548, 8093549, 8093550, 8093586, 8093679, 8093771, 8093873, 8093939, 8093940, 8093941, 8093942,
        8093943, 8093956, 8093957, 8093958, 8093960, 8093961, 8093962, 8093963, 8093964, 8093965, 8093966,
        8093967
    })
    names = """
        ammunition auctioneer auctionhouse-icon-clock auctionhouse-nav-button
        auctionhouse-nav-button-tertiary-filterline auctionhouse-ui-loadingspinner background banker
        battlemaster chatballon checkbox-minimal checkmark-minimal checkmark-minimal-disabled circlemask class
        common-dropdown-c-button common-dropdown-c-button-open common-icon-backarrow common-icon-checkmark
        common-icon-forwardarrow common-icon-redx common-search-clearbutton common-search-magnifyingglass
        communities-icon-notification crosshair_buy_32 crosshair_repairnpc_32 crosshair_trainer_32 flightmaster
        focus food gamepad-ps-buttoncircle-normal gamepad-ps-buttoncrox-normal gamepad-ps-buttonsquare-normal
        gamepad-ps-buttontriangle-normal gamepad-ps-dpadleftright-normal gamepad-ps-dpadup-normal
        gamepad-ps-dpadupdown-normal gamepad-ps-triggerl1-normal gamepad-ps-triggerl2-normal
        gamepad-ps-triggerr1-normal gamepad-ps-triggerr2-normal gear housefinder_neighborhood-friends-icon
        innkeeper mailbox map-filter-button map-filter-button-down minimal-scrollbar-track-bottom
        minimal-scrollbar-track-top none object poi-town profession professions_tracking_herb
        professions_tracking_ore questnormal questsharing-padlock questturnin raidframe-icon-rez reagents repair
        stablemaster talents-node-circle-gray talents-node-circle-yellow target ui-dialogbox-background-dark
        ui-diamonddialogbox-border ui-frame-innerbotleftcorner ui-frame-innerbotright ui-frame-innertopleft
        ui-frame-innertopright ui-hud-actionbar-pagedownarrow-up ui-hud-actionbar-pageuparrow-up
        ui-hud-calendar-14-up ui-hud-minimap-tracking-up ui-lfg-declinemark ui-lfg-pendingmark ui-lfg-readymark
        ui-questtracker-secondary-objective-header ui-scrollbar-endcap-bottom ui-scrollbar-endcap-top
        uiframe-activetab-left uiframe-activetab-right uiframe-tab-left uiframe-tab-right
        uitools-icon-chevron-right uitools-icon-close vignettekill vignetteloot voicechat-icon-mic
        waypoint-mappin-tracked waypoint-mappin-untracked
    """.split()
    ids.update(store.manifest[t.lower() + ".blp"] for t in BLIZZARD_TEXTURES)
    subprocess.run([executable(), "images", Path(game.need()).parent, cache],
                   input=json.dumps([sorted(ids), names]).encode(), check=True)
    audit = store.audit_companion_assets()
    if audit["total_missing"]:
        raise RuntimeError(audit)
    aliases = {k.removesuffix(".blp"): v for k, v in store.manifest.items() if v in ids}
    with (cache / "maps.tsv").open("w", encoding="utf8") as f:
        for mid, v in maps(store.client_version).items():
            print(
                mid,
                v["name"],
                v["type"],
                v["parent"],
                *(v[n] for n in ("inst", "left", "right", "bottom", "top") if n in v),
                sep="\t",
                file=f,
            )
    payload = dict(art=art, aliases=aliases, items=items, fonts=font_globals())
    return json.dumps(payload).encode()


def pack() -> Path:
    directory, _ = client_data()
    if not (directory / "native.json").is_file():
        AssetStore()
    return directory


if __name__ == "__main__":
    print(pack())
