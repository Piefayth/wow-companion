"""Read-only CASC + Blizzard UI source asset, font, texture, atlas, and map-tile loader.

Extracts and caches WoW TrueType fonts, ManifestInterfaceData path->FDID mappings,
UiTextureAtlas/UiTextureAtlasMember tables, BLP textures, and Blizzard FontObject XML
definitions strictly into S:\\wc-think\\offline-ui-goal\\cache (or WC_UI_CACHE).
Item metadata comes from the Rust item census (wow-companion items).
"""

from __future__ import annotations

from pathlib import Path
import csv
from dataclasses import dataclass, asdict, replace
from io import BytesIO
import json
import os
import pickle
import re
import struct
import sys
import xml.etree.ElementTree as ET
from typing import Any, Dict, List, Optional, Tuple

import numpy as np
from PIL import Image

_TOOLS_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
_NAV_DIR = os.path.join(_TOOLS_DIR, "nav")
for _p in (_TOOLS_DIR, _NAV_DIR):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import game  # noqa: E402
import casc  # noqa: E402

MAP_BUILD = "1.60.1.71346"
DEFAULT_CACHE_DIR = os.environ.get("WC_UI_CACHE", r"S:\wc-think\offline-ui-goal\cache")
WORKTREE_ROOT = os.path.dirname(_TOOLS_DIR)

# Verified local Forever client (1.60.1.71346) WDC5 DB2 FileDataIDs and table hashes
_DB2_UI_TEXTURE_ATLAS = (897470, 0x894D3B63)
_DB2_UI_TEXTURE_ATLAS_MEMBER = (897532, 0xB5307A56)
_DB2_MANIFEST_INTERFACE_DATA = (1375801, 0xFEBBA57C)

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

# Standard WoW roman TTF font paths inside CASC
CORE_WOW_FONTS = [
    r"Fonts\FRIZQT__.TTF",
    r"Fonts\ARIALN.TTF",
    r"Fonts\MORPHEUS.TTF",
    r"Fonts\skurri.ttf",
]


def _rot(x: int, k: int) -> int:
    return ((x << k) | (x >> (32 - k))) & 0xFFFFFFFF


def _jenkins_hashlittle2(data: bytes) -> Tuple[int, int]:
    """Jenkins lookup3 hashlittle2 used by WoW CASC TSFM root namehashes."""
    length = len(data)
    a = b = c = (0xDEADBEEF + length) & 0xFFFFFFFF
    offset = 0
    while length > 12:
        k0, k1, k2 = struct.unpack_from("<3I", data, offset)
        a = (a + k0) & 0xFFFFFFFF
        b = (b + k1) & 0xFFFFFFFF
        c = (c + k2) & 0xFFFFFFFF
        a = (a - c) & 0xFFFFFFFF
        a ^= _rot(c, 4)
        c = (c + b) & 0xFFFFFFFF
        b = (b - a) & 0xFFFFFFFF
        b ^= _rot(a, 6)
        a = (a + c) & 0xFFFFFFFF
        c = (c - b) & 0xFFFFFFFF
        c ^= _rot(b, 8)
        b = (b + a) & 0xFFFFFFFF
        a = (a - c) & 0xFFFFFFFF
        a ^= _rot(c, 16)
        c = (c + b) & 0xFFFFFFFF
        b = (b - a) & 0xFFFFFFFF
        b ^= _rot(a, 19)
        a = (a + c) & 0xFFFFFFFF
        c = (c - b) & 0xFFFFFFFF
        c ^= _rot(b, 4)
        b = (b + a) & 0xFFFFFFFF
        length -= 12
        offset += 12
    tail = data[offset:] + b"\x00" * (12 - length)
    if length > 0:
        k0, k1, k2 = struct.unpack("<3I", tail)
        a = (a + k0) & 0xFFFFFFFF
        b = (b + k1) & 0xFFFFFFFF
        c = (c + k2) & 0xFFFFFFFF
        c ^= b
        c = (c - _rot(b, 14)) & 0xFFFFFFFF
        a ^= c
        a = (a - _rot(c, 11)) & 0xFFFFFFFF
        b ^= a
        b = (b - _rot(a, 25)) & 0xFFFFFFFF
        c ^= b
        c = (c - _rot(b, 16)) & 0xFFFFFFFF
        a ^= c
        a = (a - _rot(c, 4)) & 0xFFFFFFFF
        b ^= a
        b = (b - _rot(a, 14)) & 0xFFFFFFFF
        c ^= b
        c = (c - _rot(b, 24)) & 0xFFFFFFFF
    return b, c


def wow_namehash(path: str) -> int:
    """Compute the 64-bit CASC TSFM namehash for an uppercase backslash WoW path."""
    b, c = _jenkins_hashlittle2(path.upper().replace("/", "\\").encode("ascii"))
    return (c << 32) | b


def _decode_blp(raw: bytes) -> Image.Image:
    """Decode WoW BLP2 bytes to RGBA Image, including encoding=3 (raw BGRA) unsupported by Pillow 9.5."""
    if len(raw) >= 156 and raw[:4] == b"BLP2":
        color_encoding = raw[8]
        if color_encoding == 3:
            w, h = struct.unpack_from("<II", raw, 12)
            mip0_off = struct.unpack_from("<I", raw, 20)[0]
            mip0_len = struct.unpack_from("<I", raw, 84)[0]
            need = w * h * 4
            if w > 0 and h > 0 and mip0_off + need <= len(raw) and (mip0_len == 0 or mip0_len >= need):
                buf = raw[mip0_off : mip0_off + need]
                return Image.frombuffer("RGBA", (w, h), buf, "raw", "BGRA", 0, 1).copy()
    return Image.open(BytesIO(raw)).convert("RGBA")


def _read_cstr(blob: bytes, pos: int) -> str:
    end = blob.find(b"\x00", pos)
    if end == -1:
        return ""
    return blob[pos:end].decode("utf-8", "replace")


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


@dataclass
class AtlasInfo:
    name: str
    file_data_id: int
    sheet_width: int
    sheet_height: int
    left: int
    right: int
    top: int
    bottom: int
    width: int
    height: int
    override_width: int
    override_height: int
    left_uv: float
    right_uv: float
    top_uv: float
    bottom_uv: float
    tiles_h: bool
    tiles_v: bool
    element_id: int = 0
    slice_margins: Optional[Tuple[int, int, int, int]] = None  # left, top, right, bottom


def _parse_color_elem(
    elem: ET.Element, named_colors: Dict[str, Tuple[float, float, float, float]]
) -> Tuple[float, float, float, float]:
    cname = elem.attrib.get("color")
    if cname and cname in named_colors:
        c = named_colors[cname]
        a = float(elem.attrib.get("a", c[3]))
        return (c[0], c[1], c[2], a)
    r = float(elem.attrib.get("r", 1.0))
    g = float(elem.attrib.get("g", 1.0))
    b = float(elem.attrib.get("b", 1.0))
    a = float(elem.attrib.get("a", 1.0))
    return (r, g, b, a)


def _strip_ns(tag: str) -> str:
    return tag.split("}", 1)[-1] if "}" in tag else tag


def _parse_font_xml_dir(
    ui_source: str, named_colors: Dict[str, Tuple[float, float, float, float]]
) -> Dict[str, FontSpec]:
    """Parse Blizzard_Fonts_Shared XMLs in exact .toc order resolving <FontFamily> and <Font> inheritance."""
    base = os.path.join(ui_source, "Interface", "AddOns", "Blizzard_Fonts_Shared")
    # Load order from Blizzard_Fonts_Shared.toc (Mainline family + Shared)
    rel_files = [
        os.path.join("Mainline", "Fonts.xml"),
        os.path.join("Shared", "Fonts.xml"),
        os.path.join("Shared", "GlueFonts.xml"),
        os.path.join("Shared", "GameFonts.xml"),
        os.path.join("Mainline", "GameFonts.xml"),
        os.path.join("Shared", "FontStyles.xml"),
        os.path.join("Mainline", "FontStyles.xml"),
        os.path.join("Mainline", "GlueFontStyles.xml"),
        os.path.join("Shared", "GlueFontStyles.xml"),
        os.path.join("Mainline", "GameFontStyles.xml"),
        os.path.join("Shared", "GameFontStyles.xml"),
    ]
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
                target["color"] = _parse_color_elem(child, named_colors)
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
                        sc = _parse_color_elem(sub, named_colors)
                target["shadow_offset"] = (sx, sy)
                target["shadow_color"] = sc

    for rf in rel_files:
        full = os.path.join(base, rf)
        if not os.path.isfile(full):
            continue
        try:
            tree = ET.parse(full)
        except ET.ParseError:
            continue
        root = tree.getroot()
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

    # Also ensure ChatFontNormal and any aliases exist cleanly
    if "ChatFontNormal" not in resolved:
        resolved["ChatFontNormal"] = FontSpec(
            name="ChatFontNormal",
            font=r"Fonts\ARIALN.TTF",
            height=14.0,
            color=(1.0, 1.0, 1.0, 1.0),
            shadow_offset=(1.0, -1.0),
            shadow_color=(0.0, 0.0, 0.0, 1.0),
        )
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
    """Unified read-only offline WoW asset store (fonts, textures, atlases, colors, map tiles)."""

    def __init__(self, cache_dir: Optional[str] = None, worktree_root: Optional[str] = None):
        self.cache_dir = os.path.abspath(cache_dir or DEFAULT_CACHE_DIR)
        self.worktree_root = os.path.abspath(worktree_root or WORKTREE_ROOT)
        os.makedirs(self.cache_dir, exist_ok=True)
        self.fonts_dir = os.path.join(self.cache_dir, "fonts")
        self.atlases_cache_dir = os.path.join(self.cache_dir, "atlases")
        os.makedirs(self.fonts_dir, exist_ok=True)
        os.makedirs(self.atlases_cache_dir, exist_ok=True)

        self._casc: Optional[casc.Storage] = None
        self.build_key: str = ""
        self.client_version: str = ""

        self.named_colors: Dict[str, Tuple[float, float, float, float]] = dict(NAMED_COLORS)
        self.fonts: Dict[str, str] = {}
        self.font_objects: Dict[str, FontSpec] = {}
        self.manifest: Dict[str, int] = {}
        self.atlases: Dict[str, AtlasInfo] = {}
        self.gamepad_atlases: Dict[str, Dict[str, str]] = {}
        self.map_art: Dict[int, Dict[str, Any]] = {}

        # In-memory decoded RGBA image caches
        self._sheet_cache: Dict[int, Optional[Image.Image]] = {}
        self._atlas_img_cache: Dict[str, Optional[Image.Image]] = {}

        self._load_all()

    @property
    def casc(self) -> casc.Storage:
        if self._casc is None:
            self._casc = casc.Storage()
        return self._casc

    def _load_all(self) -> None:
        # Read build_key from CASC
        s = self.casc
        self.build_key = s.build_key
        self.client_version = s.version

        # 1. Extract / verify cached WoW TTF fonts
        self._ensure_fonts()

        # 2. Load or build compiled FontObjects & gamepad atlases from wow-ui-source
        self._ensure_ui_source_metadata()

        # 3. Load or build ManifestInterfaceData & UiTextureAtlas indexes from CASC DB2s
        self._ensure_db2_indexes()

        # 4. Load UiMap art tile definitions from local gamedata CSVs if available
        self._load_map_art()

    def _ensure_fonts(self) -> None:
        font_index_path = os.path.join(self.cache_dir, f"fonts-{self.build_key}.json")
        if os.path.isfile(font_index_path):
            cached = json.loads(open(font_index_path, encoding="utf-8").read())
            if all(os.path.isfile(p) for p in cached.values()):
                self.fonts = cached
                return

        # Scan CASC root namehashes once to extract all core WoW fonts
        s = self.casc
        root_ckey = bytes.fromhex(s.config["root"][0])
        rb = s.by_ckey(root_ckey)
        first, second = struct.unpack("<II", rb[4:12])
        at, rver = (first, second) if first < 100 else (12, 0)

        want_hashes = {wow_namehash(p): p for p in CORE_WOW_FONTS}
        # Also include any additional Fonts\*.ttf from Blizzard_Fonts_Shared if present
        if game.UI_SOURCE:
            fdir = os.path.join(game.UI_SOURCE, "Interface", "AddOns", "Blizzard_Fonts_Shared")
            for root_d, _, files in os.walk(fdir):
                for fn in files:
                    if not fn.endswith(".xml"):
                        continue
                    txt = open(os.path.join(root_d, fn), encoding="utf-8", errors="replace").read()
                    for m in re.finditer(r'font="(Fonts\\[^"]+\.ttf)"', txt, re.I):
                        fp = m.group(1)
                        want_hashes.setdefault(wow_namehash(fp), fp)

        found_fdids: Dict[str, int] = {}
        while at < len(rb):
            if rver >= 2:
                n, locale, f1, f2, f3 = struct.unpack_from("<IIIIB", rb, at)
                at += 17
                content = f1 | f2 | (f3 << 17)
            else:
                n, content, locale = struct.unpack_from("<III", rb, at)
                at += 12
            d_off = at
            at += 4 * n + 16 * n
            if not (content & 0x10000000):
                nh = np.frombuffer(rb, dtype="<u8", count=n, offset=at)
                at += 8 * n
                # Check if any wanted hash is in this block
                nh_list = nh.tolist()
                hits = [i for i, h in enumerate(nh_list) if h in want_hashes]
                if hits:
                    deltas = np.frombuffer(rb, dtype="<i4", count=n, offset=d_off).astype(np.int64)
                    fdids = np.cumsum(deltas + 1) - 1
                    for idx in hits:
                        path = want_hashes[nh_list[idx]]
                        if path not in found_fdids or (locale & casc.ENUS):
                            found_fdids[path] = int(fdids[idx])

        extracted: Dict[str, str] = {}
        for wow_path, fdid in found_fdids.items():
            try:
                raw = s.read(fdid)
            except Exception:
                raw = None
            if not raw:
                continue
            fname = os.path.basename(wow_path.replace("\\", "/"))
            out_path = os.path.join(self.fonts_dir, fname)
            if not os.path.isfile(out_path):
                with open(out_path, "wb") as fh:
                    fh.write(raw)
            extracted[wow_path.lower().replace("/", "\\")] = out_path
            extracted[fname.lower()] = out_path

        self.fonts = extracted
        with open(font_index_path, "w", encoding="utf-8") as fh:
            json.dump(extracted, fh, indent=2, sort_keys=True)

    def _ensure_ui_source_metadata(self) -> None:
        meta_path = os.path.join(self.cache_dir, f"ui_source_meta-{self.build_key}.json")
        if os.path.isfile(meta_path):
            data = json.loads(open(meta_path, encoding="utf-8").read())
            self.font_objects = {
                k: FontSpec(
                    name=v["name"],
                    font=v["font"],
                    height=v["height"],
                    flags=v["flags"],
                    color=tuple(v["color"]),
                    shadow_offset=tuple(v["shadow_offset"]),
                    shadow_color=tuple(v["shadow_color"]),
                    spacing=v["spacing"],
                    justify_h=v["justify_h"],
                    justify_v=v["justify_v"],
                )
                for k, v in data["font_objects"].items()
            }
            self.gamepad_atlases = data["gamepad_atlases"]
            return

        if not game.UI_SOURCE:
            raise RuntimeError(game.UI_SOURCE_MISSING)

        self.font_objects = _parse_font_xml_dir(game.UI_SOURCE, self.named_colors)
        self.gamepad_atlases = _parse_gamepad_atlases(game.UI_SOURCE)
        payload = {
            "font_objects": {k: asdict(v) for k, v in self.font_objects.items()},
            "gamepad_atlases": self.gamepad_atlases,
        }
        with open(meta_path, "w", encoding="utf-8") as fh:
            json.dump(payload, fh)

    def _ensure_db2_indexes(self) -> None:
        idx_path = os.path.join(self.cache_dir, f"db2_indexes_v2-{self.build_key}.pkl")
        if os.path.isfile(idx_path):
            with open(idx_path, "rb") as fh:
                data = pickle.load(fh)
            self.manifest = data["manifest"]
            self.atlases = {k: AtlasInfo(*vals) for k, vals in data["atlases"].items()}
            return

        s = self.casc

        # 1. ManifestInterfaceData.db2
        m_fdid, m_thash = _DB2_MANIFEST_INTERFACE_DATA
        mb = s.require(m_fdid)
        if mb[:4] != b"WDC5" or struct.unpack_from("<I", mb, 152)[0] != m_thash:
            raise ValueError("ManifestInterfaceData.db2 WDC5 header mismatch")
        _, _, m_recsz, _ = struct.unpack_from("<4I", mb, 136)
        _, m_off, m_recs, m_str_sz, _, _, _, _, _ = struct.unpack_from("<Q8I", mb, 204)
        id_off = m_off + m_recs * m_recsz + m_str_sz
        ids = struct.unpack_from("<%dI" % m_recs, mb, id_off)
        manifest: Dict[str, int] = {}
        for r in range(m_recs):
            ro = m_off + r * m_recsz
            o0, o1 = struct.unpack_from("<2I", mb, ro)
            p0 = _read_cstr(mb, ro + o0)
            p1 = _read_cstr(mb, ro + 4 + o1)
            full = (p0 + p1).replace("/", "\\").lower()
            fdid = int(ids[r])
            manifest[full] = fdid
            if full.endswith(".blp"):
                manifest.setdefault(full[:-4], fdid)

        # 2. UiTextureAtlas.db2
        a_fdid, a_thash = _DB2_UI_TEXTURE_ATLAS
        ab = s.require(a_fdid)
        if ab[:4] != b"WDC5" or struct.unpack_from("<I", ab, 152)[0] != a_thash:
            raise ValueError("UiTextureAtlas.db2 WDC5 header mismatch")
        _, _, a_recsz, _ = struct.unpack_from("<4I", ab, 136)
        _, a_off, a_recs, _, _, _, _, _, _ = struct.unpack_from("<Q8I", ab, 204)
        atlas_sheets: Dict[int, Tuple[int, int, int]] = {}
        for r in range(a_recs):
            ro = a_off + r * a_recsz
            aid, fdid, _, aw, ah, _ = struct.unpack_from("<3I2HB", ab, ro)
            atlas_sheets[aid] = (fdid, aw, ah)

        # 3. UiTextureAtlasMember.db2
        am_fdid, am_thash = _DB2_UI_TEXTURE_ATLAS_MEMBER
        amb = s.require(am_fdid)
        if amb[:4] != b"WDC5" or struct.unpack_from("<I", amb, 152)[0] != am_thash:
            raise ValueError("UiTextureAtlasMember.db2 WDC5 header mismatch")
        _, _, am_recsz, _ = struct.unpack_from("<4I", amb, 136)
        _, am_off, am_recs, _, _, _, _, _, _ = struct.unpack_from("<Q8I", amb, 204)
        atlases: Dict[str, AtlasInfo] = {}
        for r in range(am_recs):
            ro = am_off + r * am_recsz
            (name_off, _mid, aid, w, h, left, right, top, bottom, elem_id, ov_w, ov_h, cflags, _f13) = (
                struct.unpack_from("<2I10H2B", amb, ro)
            )
            name = _read_cstr(amb, ro + name_off)
            sheet = atlas_sheets.get(aid)
            if not name or not sheet:
                continue
            s_fdid, aw, ah = sheet
            inv_w = 1.0 / aw if aw else 0.0
            inv_h = 1.0 / ah if ah else 0.0
            info = AtlasInfo(
                name=name,
                file_data_id=s_fdid,
                sheet_width=aw,
                sheet_height=ah,
                left=left,
                right=right,
                top=top,
                bottom=bottom,
                width=w or max(0, right - left),
                height=h or max(0, bottom - top),
                override_width=ov_w,
                override_height=ov_h,
                left_uv=left * inv_w,
                right_uv=right * inv_w,
                top_uv=top * inv_h,
                bottom_uv=bottom * inv_h,
                tiles_h=bool(cflags & 0x1),
                tiles_v=bool(cflags & 0x2),
                element_id=elem_id,
            )
            atlases[name.lower()] = info

        self.manifest = manifest
        self.atlases = atlases
        packed_atlases = {
            k: (
                v.name,
                v.file_data_id,
                v.sheet_width,
                v.sheet_height,
                v.left,
                v.right,
                v.top,
                v.bottom,
                v.width,
                v.height,
                v.override_width,
                v.override_height,
                v.left_uv,
                v.right_uv,
                v.top_uv,
                v.bottom_uv,
                v.tiles_h,
                v.tiles_v,
                v.element_id,
                v.slice_margins,
            )
            for k, v in atlases.items()
        }
        with open(idx_path, "wb") as fh:
            pickle.dump({"manifest": manifest, "atlases": packed_atlases}, fh, protocol=pickle.HIGHEST_PROTOCOL)

    def _load_map_art(self) -> None:
        """Load UiMap art layers & tile FileDataIDs from local cached gamedata CSVs (read-only)."""
        gd = os.path.join(game.HOME, "gamedata", MAP_BUILD)
        if not os.path.isdir(gd):
            return
        needed = ("UiMapXMapArt.csv", "UiMapArt.csv", "UiMapArtStyleLayer.csv", "UiMapArtTile.csv")
        if not all(os.path.isfile(os.path.join(gd, f)) for f in needed):
            return

        cache_path = os.path.join(self.cache_dir, f"map_art-{self.build_key}.pkl")
        if os.path.isfile(cache_path):
            with open(cache_path, "rb") as fh:
                self.map_art = pickle.load(fh)
            return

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

        self.map_art = map_art
        with open(cache_path, "wb") as fh:
            pickle.dump(map_art, fh, protocol=pickle.HIGHEST_PROTOCOL)

    # --- Public resolution & image loading API ---

    def resolve_font_file(self, wow_font_path: str) -> Optional[str]:
        if not wow_font_path:
            return self.fonts.get("frizqt__.ttf")
        norm = wow_font_path.strip().replace("/", "\\").lower()
        if norm in self.fonts:
            return self.fonts[norm]
        base = os.path.basename(norm.replace("\\", "/"))
        if base in self.fonts:
            return self.fonts[base]
        if os.path.isfile(wow_font_path):
            return wow_font_path
        return None

    def get_font_spec(self, name: str) -> FontSpec:
        return self.font_objects[name]

    def get_atlas_info(self, name: str) -> Optional[AtlasInfo]:
        if not name:
            return None
        low = name.lower()
        info = self.atlases.get(low)
        if info is not None:
            return info
        # WoW 10.x+/Forever 1.60.1 HiDPI atlas resolution: "Foo" resolves to "Foo_2x" (halved logical dims) or "Foo_1x"
        info2x = self.atlases.get(low + "_2x")
        if info2x is not None:
            return replace(
                info2x,
                width=info2x.width / 2,
                height=info2x.height / 2,
                override_width=info2x.override_width / 2,
                override_height=info2x.override_height / 2,
            )
        return self.atlases.get(low + "_1x")

    def get_gamepad_atlas(self, key: str, style: str = "Shapes") -> Optional[str]:
        table = self.gamepad_atlases.get(style) or self.gamepad_atlases.get("Shapes", {})
        return table.get(key)

    def load_fdid_image(self, fdid: int) -> Optional[Image.Image]:
        if fdid in self._sheet_cache:
            return self._sheet_cache[fdid]
        try:
            raw = self.casc.read(fdid)
        except Exception:
            raw = None
        if not raw:
            self._sheet_cache[fdid] = None
            return None
        try:
            img = _decode_blp(raw)
        except Exception:
            img = None
        self._sheet_cache[fdid] = img
        return img

    def load_atlas_image(self, name: str) -> Tuple[Optional[Image.Image], Optional[AtlasInfo]]:
        if not name:
            return None, None
        low = name.lower()
        info = self.get_atlas_info(name)
        if info is None:
            return None, None
        if low in self._atlas_img_cache:
            return self._atlas_img_cache[low], info
        safe_name = re.sub(r"[^A-Za-z0-9_.-]+", "_", low)
        disk_cache = os.path.join(self.atlases_cache_dir, f"{safe_name}.png")
        if os.path.isfile(disk_cache):
            try:
                crop = Image.open(disk_cache).convert("RGBA")
                self._atlas_img_cache[low] = crop
                return crop, info
            except Exception:
                pass
        sheet = self.load_fdid_image(info.file_data_id)
        if sheet is None:
            self._atlas_img_cache[low] = None
            return None, info
        # Crop exact pixel bounds (clamped to actual sheet dims)
        sw, sh = sheet.size
        if info.sheet_width and info.sheet_height and (sw != info.sheet_width or sh != info.sheet_height):
            l = int(round(info.left_uv * sw))
            r = int(round(info.right_uv * sw))
            t = int(round(info.top_uv * sh))
            b = int(round(info.bottom_uv * sh))
        else:
            l, r, t, b = info.left, info.right, info.top, info.bottom
        l = max(0, min(sw, l))
        r = max(l, min(sw, r))
        t = max(0, min(sh, t))
        b = max(t, min(sh, b))
        crop = sheet.crop((l, t, r, b)) if (r > l and b > t) else Image.new("RGBA", (1, 1), (0, 0, 0, 0))
        try:
            crop.save(disk_cache, format="PNG")
        except OSError:
            pass
        self._atlas_img_cache[low] = crop
        return crop, info

    def audit_companion_assets(self) -> Dict[str, Any]:
        """Static + CASC verification of all Companion addon art, fonts, textures, atlases, and glyphs."""
        root = Path(self.worktree_root) / "addon"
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
            if spec and self.resolve_font_file(spec.font):
                fonts_ok += 1
            else:
                fonts_missing.append(fn)

        # Blizzard textures used across Companion UI
        blizz_textures = [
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
        blizz_tex_ok = 0
        blizz_tex_missing = []
        for t in blizz_textures:
            if (fd := self.manifest.get(t.lower() + ".blp")) and self.load_fdid_image(fd) is not None:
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
            "build_key": self.build_key,
            "cache_dir": self.cache_dir,
            "extracted_ttf_count": len({os.path.basename(p) for p in self.fonts.values()}),
            "extracted_ttfs": sorted({os.path.basename(p) for p in self.fonts.values()}),
            "font_objects_total": len(self.font_objects),
            "manifest_entries": len(self.manifest),
            "atlas_entries": len(self.atlases),
            "map_art_maps": len(self.map_art),
            "companion_tga_resolved": art_ok,
            "companion_tga_total": len(art_files),
            "companion_tga_missing": art_bad,
            "companion_fonts_resolved": fonts_ok,
            "companion_fonts_total": len(companion_fonts),
            "companion_fonts_missing": fonts_missing,
            "blizzard_textures_resolved": blizz_tex_ok,
            "blizzard_textures_total": len(blizz_textures),
            "blizzard_textures_missing": blizz_tex_missing,
            "blizzard_atlases_resolved": atlases_ok,
            "blizzard_atlases_total": len(blizz_atlases),
            "blizzard_atlases_missing": atlases_missing,
            "total_missing": len(art_bad) + len(fonts_missing) + len(blizz_tex_missing) + len(atlases_missing),
        }


def maps() -> Any:
    gd = os.path.join(game.HOME, "gamedata", MAP_BUILD)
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


def pack(store: AssetStore) -> None:
    """Publish the read-only game inputs for the native session. Addon art stays in each checkout."""
    audit = store.audit_companion_assets()
    if audit["total_missing"]:
        raise RuntimeError(audit)
    cache = Path(store.cache_dir)
    art = {mid: store.map_art[mid] for mid in (1454, 1451) if mid in store.map_art}
    ids = {fd for data in art.values() for layer in data["tiles"].values() for fd in layer}
    import game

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
    for atlas in """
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
    """.split():
        store.load_atlas_image(atlas)
    images = cache / "textures"
    images.mkdir(exist_ok=True)
    for fd in ids:
        path = images / f"{fd}.png"
        if not path.exists():
            img = store.load_fdid_image(fd)
            if img:
                img.save(path, compress_level=1)
    aliases = {k.removesuffix(".blp"): v for k, v in store.manifest.items() if v in ids}
    with (cache / "maps.tsv").open("w", encoding="utf8") as f:
        for mid, v in maps().items():
            print(
                mid,
                v["name"],
                v["type"],
                v["parent"],
                *(v[n] for n in ("inst", "left", "right", "bottom", "top") if n in v),
                sep="\t",
                file=f,
            )
    payload = dict(art=art, aliases=aliases, items=items)
    (cache / "native.json").write_text(json.dumps(payload), encoding="utf8")


if __name__ == "__main__":
    pack(AssetStore())
