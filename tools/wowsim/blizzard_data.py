"""Blizzard UI documentation, client strings and atlas metadata for WoWSim."""
from __future__ import annotations

import hashlib
import json
import os
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from functools import cache
from pathlib import Path
from typing import Any, Dict, Optional, Tuple

from lupa import lua51

_TOOLS_DIR = Path(__file__).resolve().parents[1]
if str(_TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(_TOOLS_DIR))

import game  # noqa: E402
import guard  # noqa: E402
import luagame  # noqa: E402

UI_CACHE = _TOOLS_DIR.parent / "target" / "wowsim"
CRATE = _TOOLS_DIR.parent / "crates" / "wowsim-core"


@cache
def executable():
    prebuilt = os.environ.get("WC_WOWSIM_EXE")
    if prebuilt:
        return Path(prebuilt)
    guard.build_release(CRATE)
    return CRATE / "target" / "release" / ("wowsim.exe" if os.name == "nt" else "wowsim")


@cache
def client_data():
    path, version = json.loads(subprocess.check_output([
        executable(), "extract", Path(game.need()).parent, UI_CACHE,
    ]))
    return Path(path), version


@cache
def atlases():
    directory, _ = client_data()
    return json.loads((directory / "atlases.json").read_bytes())


@cache
def font_xml():
    from wowsim.boot import parse_toc

    if not game.UI_SOURCE:
        raise RuntimeError(game.UI_SOURCE_MISSING)
    spec = parse_toc(Path(game.UI_SOURCE) / "Interface/AddOns/Blizzard_Fonts_Shared")
    return tuple(ET.parse(path).getroot() for path in spec.files if path.suffix == ".xml")


@cache
def font_globals():
    return "\n".join(node.text for root in font_xml() for node in root.findall("{*}Script") if node.text)


# Globals owned by luagame_ui.lua's deterministic test harness that GlobalStrings must not overwrite
_HARNESS_RESERVED_GLOBALS = frozenset({
    "UPDATE", "TICK", "FIRE", "TRIGGER", "FRAMES", "SHOWN", "LEAKS",
    "RUN_TIMERS", "MADEAT", "LOCKDOWN", "SECURE_EXEC", "CPU_MS", "ENCODING_MS",
})

_ENGINE_DATA_JSON = Path(__file__).resolve().parent / "forever_1601_engine_data.json"


def _load_engine_data() -> Dict[str, Any]:
    if _ENGINE_DATA_JSON.is_file():
        return json.loads(_ENGINE_DATA_JSON.read_text(encoding="utf-8"))
    return {"ui_colors": [], "quality_colors": [[1, 1, 1, 1, 1]], "extra_enums": {}, "extra_constants": {}}

_ENUM_BC_MEM: Dict[str, bytes] = {}
_UICOLOR_BC_MEM: Optional[bytes] = None
_DOC_FP_CACHE: Dict[str, str] = {}


def get_cache_dir(cache_dir: Optional[str | Path] = None) -> Path:
    p = Path(cache_dir) if cache_dir is not None else UI_CACHE
    p.mkdir(parents=True, exist_ok=True)
    return p


def _atomic_write_bytes(path: Path, data: bytes) -> None:
    tmp = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
    tmp.write_bytes(data)
    os.replace(tmp, path)


def _lua_quote(s: str) -> str:
    return (
        '"'
        + s.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\n", "\\n")
        .replace("\r", "\\r")
        .replace("\0", "\\000")
        + '"'
    )


def _lua_literal(v: Any) -> str:
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, float):
        return repr(v)
    if isinstance(v, str):
        return _lua_quote(v)
    return "nil"


def _doc_dir_fingerprint(doc_dir: Path) -> str:
    key = str(doc_dir)
    cached = _DOC_FP_CACHE.get(key)
    if cached is not None:
        return cached
    entries = []
    with os.scandir(doc_dir) as it:
        for e in it:
            if e.name.endswith(".lua") and e.is_file():
                st = e.stat()
                entries.append(f"{e.name}:{st.st_mtime_ns}:{st.st_size}")
    entries.sort()
    h = hashlib.sha1("\n".join(entries).encode("utf-8"))
    h.update(b"|v5")
    fp = h.hexdigest()[:16]
    _DOC_FP_CACHE[key] = fp
    return fp


_RE_TABLE_HEADER = re.compile(
    r'Name\s*=\s*"([^"]+)"\s*,\s*\n\s*Type\s*=\s*"(Enumeration|Constants)"',
)
_RE_ENUM_FIELD = re.compile(
    r'\{\s*Name\s*=\s*"([^"]+)"\s*,[^}]*?EnumValue\s*=\s*(-?\d+)',
)
_RE_CONST_NUM = re.compile(
    r'\{\s*Name\s*=\s*"([^"]+)"\s*,[^}]*?Value\s*=\s*(-?\d+(?:\.\d+)?)\s*[,}]',
)
_RE_ENUM_META = re.compile(
    r'(MinValue|MaxValue|NumValues)\s*=\s*(-?\d+)',
)


def _prescan_literals(files: list[Path]) -> Tuple[Dict[str, Dict[str, Any]], Dict[str, Dict[str, Any]]]:
    """Quick literal pre-scan so self-referencing constant expressions resolve in pass 1."""
    enums: Dict[str, Dict[str, Any]] = {}
    consts: Dict[str, Dict[str, Any]] = {}
    for p in files:
        txt = p.read_text(encoding="utf-8", errors="replace")
        if 'Type = "Enumeration"' not in txt and 'Type = "Constants"' not in txt:
            continue
        matches = list(_RE_TABLE_HEADER.finditer(txt))
        for idx, m in enumerate(matches):
            tname, ttype = m.group(1), m.group(2)
            end = matches[idx + 1].start() if idx + 1 < len(matches) else len(txt)
            chunk = txt[m.end():end]
            if ttype == "Enumeration":
                ed = enums.setdefault(tname, {})
                for fm in _RE_ENUM_FIELD.finditer(chunk):
                    ed[fm.group(1)] = int(fm.group(2))
                md = enums.setdefault(tname + "Meta", {})
                for mm in _RE_ENUM_META.finditer(chunk[:300]):
                    md[mm.group(1)] = int(mm.group(2))
            else:
                cd = consts.setdefault(tname, {})
                for cm in _RE_CONST_NUM.finditer(chunk):
                    raw_v = cm.group(2)
                    cd[cm.group(1)] = float(raw_v) if "." in raw_v else int(raw_v)
    return enums, consts


def extract_enums_and_constants(ui_source: Optional[str] = None) -> Dict[str, Any]:
    """Execute all Blizzard_APIDocumentationGenerated/*.lua files to extract exact Forever 1.60.1 Enum & Constants."""
    src = ui_source or game.UI_SOURCE
    if not src:
        raise FileNotFoundError(game.UI_SOURCE_MISSING)
    doc_dir = Path(src) / "Interface" / "AddOns" / "Blizzard_APIDocumentationGenerated"
    if not doc_dir.is_dir():
        raise FileNotFoundError(f"Missing Blizzard_APIDocumentationGenerated at {doc_dir}")

    files = sorted(doc_dir.glob("*.lua"))
    pre_enums, pre_consts = _prescan_literals(files)

    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(r"""
        _DOCS = {}
        local ZERO_MT
        ZERO_MT = {
            __index = function() return setmetatable({}, ZERO_MT) end,
            __add = function(a, b) return (type(a) == "number" and a or 0) + (type(b) == "number" and b or 0) end,
            __sub = function(a, b) return (type(a) == "number" and a or 0) - (type(b) == "number" and b or 0) end,
            __mul = function(a, b) return (type(a) == "number" and a or 0) * (type(b) == "number" and b or 0) end,
            __div = function(a, b)
                local d = type(b) == "number" and b or 1
                return d == 0 and 0 or ((type(a) == "number" and a or 0) / d)
            end,
        }
        local function make_ns()
            return setmetatable({}, {
                __index = function(self, k)
                    local sub = setmetatable({}, ZERO_MT)
                    rawset(self, k, sub)
                    return sub
                end,
            })
        end
        Enum = make_ns()
        Constants = make_ns()
        APIDocumentation = {
            AddDocumentationTable = function(_, tbl)
                _DOCS[#_DOCS + 1] = tbl
                if tbl.Tables then
                    for _, t in ipairs(tbl.Tables) do
                        if t.Type == "Enumeration" and t.Name and t.Fields then
                            local e = rawget(Enum, t.Name)
                            if not e then e = setmetatable({}, ZERO_MT); rawset(Enum, t.Name, e) end
                            for _, f in ipairs(t.Fields) do
                                if f.Name ~= nil and f.EnumValue ~= nil then rawset(e, f.Name, f.EnumValue) end
                            end
                            local m = rawget(Enum, t.Name .. "Meta")
                            if not m then m = setmetatable({}, ZERO_MT); rawset(Enum, t.Name .. "Meta", m) end
                            if t.MinValue ~= nil then rawset(m, "MinValue", t.MinValue) end
                            if t.MaxValue ~= nil then rawset(m, "MaxValue", t.MaxValue) end
                            if t.NumValues ~= nil then rawset(m, "NumValues", t.NumValues) end
                        elseif t.Type == "Constants" and t.Name and t.Values then
                            local c = rawget(Constants, t.Name)
                            if not c then c = setmetatable({}, ZERO_MT); rawset(Constants, t.Name, c) end
                            for _, v in ipairs(t.Values) do
                                if v.Name ~= nil and v.Value ~= nil and type(v.Value) ~= "table" then
                                    rawset(c, v.Name, v.Value)
                                end
                            end
                        end
                    end
                end
            end,
        }
        function _SEED(ns, tname, k, v)
            local sub = rawget(ns, tname)
            if not sub then sub = setmetatable({}, ZERO_MT); rawset(ns, tname, sub) end
            rawset(sub, k, v)
        end
    """)
    g = lua.globals()
    seed = g._SEED
    for tname, fields in pre_enums.items():
        for k, v in fields.items():
            seed(g.Enum, tname, k, v)
    for tname, vals in pre_consts.items():
        for k, v in vals.items():
            seed(g.Constants, tname, k, v)

    # Execute all doc files (handle rare string-arithmetic typo in Blizzard's CharacterCustomizationShared)
    loaded = 0
    for f in files:
        text = f.read_text(encoding="utf-8", errors="replace")
        try:
            lua.execute(text)
            loaded += 1
        except Exception:
            # Retry with numeric fallback for string constant subtraction in Blizzard doc dump
            if "CHAR_CUSTOMIZE_CUSTOM_DISPLAY_OPTION_LAST" in text:
                patched = re.sub(
                    r"Value\s*=\s*Constants\.CharCustomizationConstants\.CHAR_CUSTOMIZE_CUSTOM_DISPLAY_OPTION_LAST\s*-\s*Constants\.CharCustomizationConstants\.CHAR_CUSTOMIZE_CUSTOM_DISPLAY_OPTION_FIRST\s*\+\s*1",
                    "Value = 2",
                    text,
                )
                lua.execute(patched)
                loaded += 1

    enums: Dict[str, Dict[str, Any]] = {}
    constants: Dict[str, Dict[str, Any]] = {}
    docs = g._DOCS
    for i in range(1, len(docs) + 1):
        tbls = docs[i]["Tables"]
        if tbls is None:
            continue
        for j in range(1, len(tbls) + 1):
            t = tbls[j]
            if t is None:
                continue
            ttype = str(t["Type"] or "")
            tname = str(t["Name"] or "")
            if not tname:
                continue
            if ttype == "Enumeration":
                fields = t["Fields"]
                if fields is not None:
                    ed = enums.setdefault(tname, {})
                    for k in range(1, len(fields) + 1):
                        fl = fields[k]
                        if fl is not None and fl["Name"] is not None:
                            val = fl["EnumValue"]
                            if isinstance(val, (int, float, str, bool)):
                                ed[str(fl["Name"])] = val
                meta: Dict[str, Any] = {}
                for mk in ("MinValue", "MaxValue", "NumValues"):
                    mv = t[mk]
                    if isinstance(mv, (int, float)):
                        meta[mk] = mv
                if meta:
                    enums[tname + "Meta"] = meta
            elif ttype == "Constants":
                vals = t["Values"]
                if vals is not None:
                    cd = constants.setdefault(tname, {})
                    for k in range(1, len(vals) + 1):
                        vl = vals[k]
                        if vl is not None and vl["Name"] is not None:
                            val = vl["Value"]
                            if isinstance(val, (int, float, str, bool)):
                                cd[str(vl["Name"])] = val

    # Merge Forever 1.60.1 C++-only Enum/Constants omitted from Blizzard_APIDocumentationGenerated
    eng = _load_engine_data()
    for cname, defaults in eng.get("extra_constants", {}).items():
        cd = constants.setdefault(cname, {})
        for k, v in defaults.items():
            cd.setdefault(k, v)
    for ename, defaults in eng.get("extra_enums", {}).items():
        ed = enums.setdefault(ename, {})
        for k, v in defaults.items():
            ed.setdefault(k, v)
        if defaults and (ename + "Meta") not in enums:
            vals = [v for v in defaults.values() if isinstance(v, (int, float))]
            if vals:
                enums[ename + "Meta"] = {"MinValue": min(vals), "MaxValue": max(vals), "NumValues": len(vals)}

    return {
        "files_loaded": loaded,
        "files_total": len(files),
        "enums": enums,
        "constants": constants,
        "le_globals": dict(eng.get("le_globals", {})),
    }


def _build_enum_lua_source(data: Dict[str, Any]) -> bytes:
    lines = ["Enum = Enum or {}", "Constants = Constants or {}", "local E, C, G = Enum, Constants, _G"]
    enums = data.get("enums", {})
    e_items = sorted(enums.items())
    for start in range(0, len(e_items), 150):
        lines.append("do")
        for tname, fields in e_items[start:start + 150]:
            parts = [f"[{_lua_quote(k)}]={_lua_literal(v)}" for k, v in sorted(fields.items())]
            lines.append(f"E[{_lua_quote(tname)}]={{{','.join(parts)}}}")
        lines.append("end")
    constants = data.get("constants", {})
    c_items = sorted(constants.items())
    if c_items:
        lines.append("do")
        for cname, vals in c_items:
            parts = [f"[{_lua_quote(k)}]={_lua_literal(v)}" for k, v in sorted(vals.items())]
            lines.append(f"C[{_lua_quote(cname)}]={{{','.join(parts)}}}")
        lines.append("end")
    le_items = sorted(data.get("le_globals", {}).items())
    if le_items:
        lines.append("do")
        for k, v in le_items:
            lines.append(f"G[{_lua_quote(k)}]={_lua_literal(v)}")
        lines.append("end")
    return "\n".join(lines).encode("utf-8")


def enum_chunk(
    ui_source: Optional[str] = None,
    cache_dir: Optional[str | Path] = None,
) -> bytes:
    src = ui_source or game.UI_SOURCE
    if not src:
        raise FileNotFoundError(game.UI_SOURCE_MISSING)
    cdir = get_cache_dir(cache_dir)
    fp = _doc_dir_fingerprint(Path(src) / "Interface/AddOns/Blizzard_APIDocumentationGenerated")
    mem_key = f"{cdir}|{fp}"
    chunk = _ENUM_BC_MEM.get(mem_key)
    if chunk is None:
        path = cdir / f"blizzard_enums-{fp}.luac"
        chunk = path.read_bytes() if path.is_file() else b""
        if not chunk.startswith(luagame.BYTECODE_HEADER):
            data = extract_enums_and_constants(src)
            chunk = luagame.bytecode(_build_enum_lua_source(data), "@blizzard_enums.lua")
            _atomic_write_bytes(path, chunk)
        _ENUM_BC_MEM[mem_key] = chunk
    return chunk


def install_enums_and_constants(lua: Any, ui_source=None, cache_dir=None) -> None:
    lua.execute(enum_chunk(ui_source, cache_dir))


@cache
def load_global_strings() -> Dict[str, str]:
    directory, _ = client_data()
    strings = json.loads((directory / "global_strings.json").read_bytes())
    for key in _HARNESS_RESERVED_GLOBALS:
        strings.pop(key, None)
    return strings


class _LazyGlobalStrings:
    __slots__ = ("_gs", "_owned")

    def __init__(self, gs: Dict[str, str]) -> None:
        self._gs = gs
        self._owned: set[str] = set()

    def __getitem__(self, k: Any) -> Any:
        if isinstance(k, str) and k not in self._owned:
            return self._gs.get(k)
        return None


def install_global_strings(lua: Any) -> None:
    """Expose client strings lazily on _G.

    Tracks globals explicitly assigned or cleared by Lua code (`_owned`) so writing
    `X = val; X = nil` never resurrects a GlobalString, matching real WoW `_G` semantics.
    """
    proxy = _LazyGlobalStrings(load_global_strings())
    lua.eval(r"""function(proxy, mark_owned)
        local mt = getmetatable(_G) or {}
        local prev_new = mt.__newindex
        mt.__index = proxy
        mt.__newindex = function(t, k, v)
            if type(k) == "string" then mark_owned(k) end
            if type(prev_new) == "function" then return prev_new(t, k, v) end
            rawset(t, k, v)
        end
        setmetatable(_G, mt)
    end""")(proxy, proxy._owned.add)


def _build_uicolor_lua_source(data: Dict[str, Any]) -> bytes:
    lines = ["local UI_COLORS = {"]
    for tag, r, g, b, a in data.get("ui_colors", []):
        lines.append(f"{{baseTag={_lua_quote(tag)},color={{r={r!r},g={g!r},b={b!r},a={a!r}}}}},")
    lines.append("}")
    lines.append("local QUAL_COLORS = {")
    for q, r, g, b, a in data.get("quality_colors", []):
        lines.append(f"[{int(q)}]={{r={r!r},g={g!r},b={b!r},a={a!r}}},")
    lines.append("}")
    lines.append(r"""
C_UIColor = C_UIColor or {}
function C_UIColor.GetColors()
	return UI_COLORS
end
C_ColorOverrides = C_ColorOverrides or {}
function C_ColorOverrides.GetDefaultColorForQuality(quality)
	local c = QUAL_COLORS[quality] or QUAL_COLORS[1] or { r = 1, g = 1, b = 1, a = 1 }
	if CreateColor then return CreateColor(c.r, c.g, c.b, c.a) end
	return { r = c.r, g = c.g, b = c.b, a = c.a }
end
function C_ColorOverrides.GetColorForQuality(quality)
	return C_ColorOverrides.GetDefaultColorForQuality(quality)
end
function C_ColorOverrides.GetColorOverrideInfo()
	return nil
end
""")
    return "\n".join(lines).encode("utf-8")


def install_ui_colors(lua: Any) -> None:
    """Install Forever 1.60.1 `C_UIColor` and `C_ColorOverrides` (bytecode-cached, <0.5 ms)."""
    global _UICOLOR_BC_MEM
    if _UICOLOR_BC_MEM is None:
        src = _build_uicolor_lua_source(_load_engine_data())
        _UICOLOR_BC_MEM = luagame.bytecode(src, "@blizzard_uicolors.lua")
    lua.execute(_UICOLOR_BC_MEM)

