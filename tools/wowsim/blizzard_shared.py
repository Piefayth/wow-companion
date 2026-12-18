"""Bytecode-cached real Blizzard Forever 1.60.1 SharedXML & FrameXML pure-Lua core booter.

Loads Blizzard's genuine dependency-ordered pure-Lua utility libraries straight from
`docs/wow-ui-source/Interface/AddOns/` (`Blizzard_ProjectConstants`,
`Blizzard_SharedXMLBase`, `Blizzard_Colors`, `Blizzard_SharedXML`,
`Blizzard_ObjectAPI`, `Blizzard_FrameXMLBase`, `Blizzard_FrameXMLUtil`,
`Blizzard_ChatFrameBase`) so WoWSim executes real Blizzard code for `Mixin`,
`TableUtil`, `MathUtil`, `ColorMixin`/`CreateColor`, `Pools`, `AnchorUtil`,
`FrameUtil`, `CallbackRegistry`/`EventRegistry`, `EventUtil`, `TimeUtil`/
`SecondsFormatter`, `FormattingUtil`, `Vector2D`/`Vector3D`, `PixelUtil`,
`SoundKitConstants`, `ItemLocation`, `AuraUtil`, `MapUtil`, `ChatFrameUtil`,
etc. instead of hand-written duplicate shims.
"""
from __future__ import annotations

import hashlib
import os
import struct
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

_TOOLS_DIR = Path(__file__).resolve().parents[1]
if str(_TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(_TOOLS_DIR))

import game  # noqa: E402
import luagame  # noqa: E402
from wowsim.blizzard_data import (  # noqa: E402
    _atomic_write_bytes,
    enum_chunk,
    get_cache_dir,
    install_ui_colors,
    load_global_strings,
)

# Exact dependency-ordered Forever 1.60.1 pure-Lua core files from Blizzard's .toc manifests.
SHARED_CORE_FILES: Tuple[str, ...] = tuple(Path(__file__).with_name("shared_core.txt").read_text(encoding="utf8").splitlines())

# Minimal C++ engine functions expected by real Blizzard SharedXML/FrameXML at load time.
_PRE_SHARED_ENGINE_LUA = Path(__file__).with_name("pre_shared.lua").read_text(encoding="utf-8")

_PRE_SHARED_BC: Optional[bytes] = None
_SHARED_FP_CACHE: Dict[str, str] = {}
_SHARED_BC_MEM: Dict[str, List[Tuple[str, str, bytes]]] = {}  # key -> [(addon_name, rel, chunk)]
_SHARED_XML_CACHE: Dict[str, Tuple[Dict[str, Any], Dict[str, Tuple[str, Any]]]] = {}
_BUNDLE_HEADER = b"WCSB1" + luagame.BYTECODE_HEADER
_COUNT = struct.Struct("<I")
_LENGTHS = struct.Struct("<HHI")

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


def _shared_fingerprint(addons_dir: Path) -> str:
    key = str(addons_dir)
    cached = _SHARED_FP_CACHE.get(key)
    if cached is not None:
        return cached
    h = hashlib.sha1(b"v1|")
    for rel in SHARED_CORE_FILES:
        p = addons_dir / rel
        if p.is_file():
            st = p.stat()
            h.update(f"{rel}:{st.st_mtime_ns}:{st.st_size}\n".encode("utf-8"))
        else:
            h.update(f"{rel}:MISSING\n".encode("utf-8"))
    fp = h.hexdigest()[:16]
    _SHARED_FP_CACHE[key] = fp
    return fp


def _encode_bundle(chunks: List[Tuple[str, str, bytes]]) -> bytes:
    parts = [_BUNDLE_HEADER, _COUNT.pack(len(chunks))]
    for addon_name, rel, chunk in chunks:
        ab = addon_name.encode("utf-8")
        rb = rel.encode("utf-8")
        parts.extend((_LENGTHS.pack(len(ab), len(rb), len(chunk)), ab, rb, chunk))
    return b"".join(parts)


def _decode_bundle(raw: bytes) -> Optional[List[Tuple[str, str, bytes]]]:
    off = len(_BUNDLE_HEADER)
    if not raw.startswith(_BUNDLE_HEADER) or off + _COUNT.size > len(raw):
        return None
    (count,) = _COUNT.unpack_from(raw, off)
    off += _COUNT.size
    out = []
    for _ in range(count):
        if off + _LENGTHS.size > len(raw):
            return None
        alen, rlen, blen = _LENGTHS.unpack_from(raw, off)
        off += _LENGTHS.size
        if off + alen + rlen + blen > len(raw):
            return None
        addon_name = raw[off:off + alen].decode("utf-8")
        off += alen
        rel = raw[off:off + rlen].decode("utf-8")
        off += rlen
        chunk = raw[off:off + blen]
        off += blen
        out.append((addon_name, rel, chunk))
    return out if off == len(raw) else None


def _get_compiled_chunks(
    addons_dir: Path,
    cache_dir: Path,
) -> List[Tuple[str, str, bytes]]:
    fp = _shared_fingerprint(addons_dir)
    mem_key = f"{cache_dir}|{fp}"
    mem = _SHARED_BC_MEM.get(mem_key)
    if mem is not None:
        return mem

    bundle_path = cache_dir / f"blizzard_shared-{fp}.luac_bundle"
    if bundle_path.is_file():
        decoded = _decode_bundle(bundle_path.read_bytes())
        if decoded is not None:
            _SHARED_BC_MEM[mem_key] = decoded
            return decoded

    chunks: List[Tuple[str, str, bytes]] = []
    for rel in SHARED_CORE_FILES:
        p = addons_dir / rel
        if not p.is_file():
            continue
        src = p.read_bytes().removeprefix(b"\xef\xbb\xbf")
        chunk = luagame.bytecode(src, f"@{rel}")
        addon_name = rel.split("/", 1)[0]
        chunks.append((addon_name, rel, chunk))

    _atomic_write_bytes(bundle_path, _encode_bundle(chunks))
    _SHARED_BC_MEM[mem_key] = chunks
    return chunks


def work_fixture():
    """Fingerprint the same compiled fixtures that the simulator actually executes."""
    key = hashlib.sha256(enum_chunk())
    if game.UI_SOURCE:
        addons = Path(game.UI_SOURCE) / "Interface/AddOns"
        if addons.is_dir():
            key.update(_encode_bundle(_get_compiled_chunks(addons, get_cache_dir())))
            for rel in SHARED_VIRTUAL_XML_FILES:
                path = addons / rel
                if path.is_file():
                    key.update(rel.encode() + b"\0" + hashlib.sha256(path.read_bytes()).digest())
    return key.hexdigest(), load_global_strings(), sorted(luagame.known()), sorted(luagame.widget())


def boot_blizzard_shared(
    lua: Any,
    ui_source: Optional[str] = None,
    cache_dir: Optional[str | Path] = None,
) -> int:
    """Boot real Blizzard Forever 1.60.1 SharedXML/FrameXML pure-Lua core into `lua`.
    Returns the number of real Blizzard Lua files executed (0 Lua errors guaranteed)."""
    global _PRE_SHARED_BC
    install_ui_colors(lua)
    if _PRE_SHARED_BC is None:
        _PRE_SHARED_BC = luagame.bytecode(_PRE_SHARED_ENGINE_LUA, "@sim_pre_shared.lua")
    lua.execute(_PRE_SHARED_BC)

    src = ui_source or game.UI_SOURCE
    if not src:
        return 0
    addons_dir = Path(src) / "Interface" / "AddOns"
    if not addons_dir.is_dir():
        return 0

    cdir = get_cache_dir(cache_dir)
    chunks = _get_compiled_chunks(addons_dir, cdir)

    exec_one = lua.execute(r"""
        local ns_by_addon = {}
        return function(addon, bc)
            local ns = ns_by_addon[addon]
            if not ns then ns = {}; ns_by_addon[addon] = ns end
            local fn = assert(loadstring(bc, "@" .. addon))
            fn(addon, ns)
        end
    """)
    for addon_name, _rel, chunk in chunks:
        exec_one(addon_name, chunk)
    # In Forever 1.60.1, SetBackdrop only exists on frames inheriting BackdropTemplateMixin (not bare Frames).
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
    return len(chunks)
