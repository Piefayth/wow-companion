"""Cached real Forever 1.60.1 Blizzard data loaders for WoWSim:
  1. `Enum.*` (+ `Enum.*Meta`) and `Constants.*` auto-extracted from
     `docs/wow-ui-source/Interface/AddOns/Blizzard_APIDocumentationGenerated/*.lua`.
  2. `GlobalStrings` auto-extracted read-only from local Forever 1.60.1 CASC
     `GlobalStrings.db2` (WDC5, FDID 1394440), with clean offline fallback.

Both layers cache JSON + Lua 5.1 bytecode (`.luac`) into `WC_UI_CACHE`
(default `S:\\wc-think\\offline-ui-goal\\cache`) plus in-process memory so
fresh VM startup pays <15 ms total and never opens CASC on warm runs.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import struct
import sys
import tempfile
from pathlib import Path
from typing import Any, Dict, Optional, Tuple

from lupa import lua51

_TOOLS_DIR = Path(__file__).resolve().parents[1]
_NAV_DIR = _TOOLS_DIR / "nav"
for _p in (str(_TOOLS_DIR), str(_NAV_DIR)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import game  # noqa: E402

# Verified Forever 1.60.1 WDC5 DB2 FileDataID and table hash for GlobalStrings.db2
_DB2_GLOBAL_STRINGS_FDID = 1394440
_DB2_GLOBAL_STRINGS_THASH = 0xBF0BC27A
_WDC5_PRODUCT = "wowf"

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

# Offline fallback if neither local CASC nor disk cache is available (e.g. bare CI)
_FALLBACK_GLOBAL_STRINGS: Dict[str, str] = {
    "ITEM_LEVEL": "Item Level %d",
    "ITEM_LEVEL_ALT": "Item Level %d (%d)",
    "ITEM_MIN_LEVEL": "Requires Level %d",
    "ITEM_PET_KNOWN": "Collected (%d/%d)",
    "TOOLTIP_UNIT_LEVEL": "Level %s",
    "TOOLTIP_UNIT_LEVEL_CLASS": "Level %s %s",
    "TOOLTIP_UNIT_LEVEL_RACE_CLASS": "Level %s %s %s",
    "LEVEL_GAINED": "Level %d",
    "MOUSE_LABEL": "Mouse",
    "UNKNOWN": "Unknown",
    "AVAILABLE": "Available",
    "OKAY": "Okay",
    "CANCEL": "Cancel",
    "YES": "Yes",
    "NO": "No",
    "ACCEPT": "Accept",
    "DECLINE": "Decline",
    "FACTION_HORDE": "Horde",
    "FACTION_ALLIANCE": "Alliance",
    "FACTION_STANDING_LABEL1": "Hated",
    "FACTION_STANDING_LABEL2": "Hostile",
    "FACTION_STANDING_LABEL3": "Unfriendly",
    "FACTION_STANDING_LABEL4": "Neutral",
    "FACTION_STANDING_LABEL5": "Friendly",
    "FACTION_STANDING_LABEL6": "Honored",
    "FACTION_STANDING_LABEL7": "Revered",
    "FACTION_STANDING_LABEL8": "Exalted",
    "AUCTION_DURATION_ONE": "2 Hours",
    "AUCTION_DURATION_TWO": "8 Hours",
    "AUCTION_DURATION_THREE": "24 Hours",
    "INSTANCE_RESET_SUCCESS": "%s has been reset.",
}

# Process-local caches: key -> (lua_bytes_str_bytecode, metadata_dict) / dict
_ENUM_BC_MEM: Dict[str, Tuple[str, Dict[str, Any]]] = {}
_GS_DICT_MEM: Dict[str, Dict[str, str]] = {}
_UICOLOR_BC_MEM: Optional[str] = None
_DOC_FP_CACHE: Dict[str, str] = {}
_BUILD_KEY_CACHE: Dict[str, Optional[Tuple[Path, str]]] = {}


def get_cache_dir(cache_dir: Optional[str | Path] = None) -> Path:
    """Resolve writable cache directory (WC_UI_CACHE, S:\\wc-think\\offline-ui-goal\\cache, or temp)."""
    if cache_dir is not None:
        p = Path(cache_dir)
    else:
        env = os.environ.get("WC_UI_CACHE")
        if env:
            p = Path(env)
        elif Path(r"S:\wc-think").is_dir():
            p = Path(r"S:\wc-think\offline-ui-goal\cache")
        else:
            p = Path(tempfile.gettempdir()) / "wowsim_cache"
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


def _lua_bc_header(lua: Any) -> bytes:
    """Return the 12-byte Lua 5.1 bytecode header for the given runtime."""
    hdr = lua.eval("string.dump(function() end)")
    if isinstance(hdr, bytes):
        return hdr[:12]
    return hdr.encode("utf-8", "surrogateescape")[:12]


def _compile_to_bc_str(lua: Any, src_bytes: bytes, chunk_name: str) -> str:
    fn = lua.eval("function(s, n) return assert(loadstring(s, n)) end")(src_bytes, chunk_name)
    return lua.globals().string.dump(fn)


def _exec_bc_str(lua: Any, bc_str: str, chunk_name: str) -> None:
    fn = lua.eval("function(b, n) return assert(loadstring(b, n)) end")(bc_str, chunk_name)
    fn()


def _bc_str_to_bytes(bc: Any) -> bytes:
    return bc if isinstance(bc, bytes) else bc.encode("utf-8", "surrogateescape")


def _bytes_to_bc_str(raw: bytes) -> str:
    return raw.decode("utf-8", "surrogateescape")


# ---------------------------------------------------------------------------
# 1. Auto-extracted Enum.* & Constants.* from Blizzard_APIDocumentationGenerated
# ---------------------------------------------------------------------------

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


def load_enums_and_constants(
    ui_source: Optional[str] = None,
    cache_dir: Optional[str | Path] = None,
) -> Dict[str, Any]:
    """Load Forever 1.60.1 Enum & Constants dict from cache or Blizzard_APIDocumentationGenerated."""
    cdir = get_cache_dir(cache_dir)
    src = ui_source or game.UI_SOURCE
    if src:
        doc_dir = Path(src) / "Interface" / "AddOns" / "Blizzard_APIDocumentationGenerated"
        if doc_dir.is_dir():
            fp = _doc_dir_fingerprint(doc_dir)
            json_path = cdir / f"blizzard_enums-{fp}.json"
            if json_path.is_file():
                return json.loads(json_path.read_text(encoding="utf-8"))
            data = extract_enums_and_constants(src)
            _atomic_write_bytes(json_path, json.dumps(data, separators=(",", ":")).encode("utf-8"))
            return data

    # Offline fallback: reuse any cached blizzard_enums-*.json if available
    cached_jsons = sorted(cdir.glob("blizzard_enums-*.json"), key=lambda p: p.stat().st_mtime, reverse=True)
    if cached_jsons:
        return json.loads(cached_jsons[0].read_text(encoding="utf-8"))
    eng = _load_engine_data()
    return {
        "files_loaded": 0,
        "files_total": 0,
        "enums": dict(eng.get("extra_enums", {})),
        "constants": dict(eng.get("extra_constants", {})),
        "le_globals": dict(eng.get("le_globals", {})),
    }


def install_enums_and_constants(
    lua: Any,
    ui_source: Optional[str] = None,
    cache_dir: Optional[str | Path] = None,
) -> None:
    """Install all Forever 1.60.1 Enum.* and Constants.* into `lua` using bytecode cache (~2 ms)."""
    cdir = get_cache_dir(cache_dir)
    src = ui_source or game.UI_SOURCE
    fp = "fallback"
    doc_dir: Optional[Path] = None
    if src:
        cand = Path(src) / "Interface" / "AddOns" / "Blizzard_APIDocumentationGenerated"
        if cand.is_dir():
            doc_dir = cand
            fp = _doc_dir_fingerprint(cand)

    mem_key = f"{cdir}|{fp}"
    mem = _ENUM_BC_MEM.get(mem_key)
    if mem is not None:
        _exec_bc_str(lua, mem[0], "@blizzard_enums.lua")
        return

    bc_path = cdir / f"blizzard_enums-{fp}.luac"
    hdr = _lua_bc_header(lua)
    if bc_path.is_file():
        raw = bc_path.read_bytes()
        if raw[:12] == hdr:
            bc_str = _bytes_to_bc_str(raw)
            _ENUM_BC_MEM[mem_key] = (bc_str, {})
            _exec_bc_str(lua, bc_str, "@blizzard_enums.lua")
            return

    data = load_enums_and_constants(ui_source=src, cache_dir=cdir)
    lua_src = _build_enum_lua_source(data)
    bc_str = _compile_to_bc_str(lua, lua_src, "@blizzard_enums.lua")
    if doc_dir is not None:
        _atomic_write_bytes(bc_path, _bc_str_to_bytes(bc_str))
    _ENUM_BC_MEM[mem_key] = (bc_str, {})
    _exec_bc_str(lua, bc_str, "@blizzard_enums.lua")


# ---------------------------------------------------------------------------
# 2. Cached CASC GlobalStrings.db2 loader (WDC5, FDID 1394440)
# ---------------------------------------------------------------------------

def _read_forever_build_key(wow_root: Optional[Path] = None) -> Optional[Tuple[Path, str]]:
    """Read `.build.info` once per process without opening CASC archives."""
    ckey = str(wow_root) if wow_root is not None else "<default>"
    if ckey in _BUILD_KEY_CACHE:
        return _BUILD_KEY_CACHE[ckey]
    if wow_root is None:
        cl = game.client()
        if not cl:
            _BUILD_KEY_CACHE[ckey] = None
            return None
        wow_root = Path(cl).parent
    build_info = wow_root / ".build.info"
    if not build_info.is_file():
        _BUILD_KEY_CACHE[ckey] = None
        return None
    with build_info.open(encoding="utf-8") as fh:
        lines = fh.read().splitlines()
    if len(lines) < 2:
        _BUILD_KEY_CACHE[ckey] = None
        return None
    cols = [c.split("!")[0] for c in lines[0].split("|")]
    for line in lines[1:]:
        row = dict(zip(cols, line.split("|")))
        if row.get("Product") == _WDC5_PRODUCT:
            bk = row.get("Build Key")
            if bk:
                res = (wow_root, bk)
                _BUILD_KEY_CACHE[ckey] = res
                return res
    _BUILD_KEY_CACHE[ckey] = None
    return None


def _read_cstr(blob: bytes, pos: int) -> str:
    if pos < 0 or pos >= len(blob):
        return ""
    end = blob.find(b"\x00", pos)
    if end == -1:
        return ""
    return blob[pos:end].decode("utf-8", "replace")


def extract_global_strings_from_casc(wow_root: Optional[Path] = None) -> Dict[str, str]:
    """Read-only WDC5 extraction of all in-game GlobalStrings (flags & 1) from Forever 1.60.1 CASC."""
    import numpy as np
    import casc

    info = _read_forever_build_key(wow_root)
    if info is None:
        raise FileNotFoundError("WoW Forever installation (.build.info) not found")
    root_dir, _ = info

    storage = casc.Storage(str(root_dir))
    try:
        idx = int(np.searchsorted(storage.fdids, _DB2_GLOBAL_STRINGS_FDID))
        if idx >= len(storage.fdids) or int(storage.fdids[idx]) != _DB2_GLOBAL_STRINGS_FDID:
            raise FileNotFoundError(f"GlobalStrings.db2 (FDID {_DB2_GLOBAL_STRINGS_FDID}) missing from CASC")
        # GlobalStrings.db2 includes an encrypted 1-record section so raw BLTE MD5 differs from ckey;
        # read directly by ckey and skip any encrypted (tact != 0) section cleanly.
        raw = storage.by_ckey(storage.fckeys[idx].tobytes())
        if not raw:
            raise FileNotFoundError("GlobalStrings.db2 content key not present locally")
    finally:
        for fh in storage.files.values():
            try:
                fh.close()
            except OSError:
                pass
        storage.files.clear()

    if raw[:4] != b"WDC5" or struct.unpack_from("<I", raw, 152)[0] != _DB2_GLOBAL_STRINGS_THASH:
        raise ValueError("GlobalStrings.db2 WDC5 header or table hash mismatch")

    rec_cnt, _field_cnt, rec_sz, _str_sz = struct.unpack_from("<4I", raw, 136)
    tot_fcnt, _bp_off, _lookup_cnt, fsi_sz, _common_sz, pallet_sz, sec_cnt = struct.unpack_from("<7I", raw, 176)

    pallet_off = 204 + sec_cnt * 40 + tot_fcnt * 4 + fsi_sz
    pallet_vals = struct.unpack_from(f"<{pallet_sz // 4}I", raw, pallet_off) if pallet_sz >= 4 else ()

    # Concatenate all section string tables in section order so WDC5 cross-section offsets match
    sec_headers = [struct.unpack_from("<Q8I", raw, 204 + si * 40) for si in range(sec_cnt)]
    str_chunks = []
    for sh in sec_headers:
        tact, f_off, n_recs, s_sz = sh[0], sh[1], sh[2], sh[3]
        if tact == 0:
            sb = f_off + n_recs * rec_sz
            str_chunks.append(raw[sb:sb + s_sz])
        else:
            str_chunks.append(b"\x00" * s_sz)
    str_blob = b"".join(str_chunks)
    total_rec_bytes = rec_cnt * rec_sz

    gs: Dict[str, str] = {}
    global_rec = 0
    for sh in sec_headers:
        tact, f_off, n_recs = sh[0], sh[1], sh[2]
        if tact != 0:
            global_rec += n_recs
            continue
        for r in range(n_recs):
            ro = f_off + r * rec_sz
            o0, o1, p_idx = struct.unpack_from("<3I", raw, ro)
            fl = pallet_vals[p_idx & 7] if (p_idx & 7) < len(pallet_vals) else 1
            if fl & 1:
                gidx = global_rec + r
                k = _read_cstr(str_blob, (gidx * rec_sz + o0) - total_rec_bytes)
                if k and k not in _HARNESS_RESERVED_GLOBALS:
                    v = _read_cstr(str_blob, (gidx * rec_sz + 4 + o1) - total_rec_bytes)
                    gs[k] = v
        global_rec += n_recs
    return gs


def load_global_strings(
    cache_dir: Optional[str | Path] = None,
    wow_root: Optional[Path] = None,
) -> Dict[str, str]:
    """Load Forever 1.60.1 GlobalStrings from memory/disk cache, local CASC, or offline fallback."""
    cdir = get_cache_dir(cache_dir)
    info = _read_forever_build_key(wow_root)
    bk = info[1] if info is not None else "fallback"
    mem_key = f"{cdir}|{bk}"
    mem = _GS_DICT_MEM.get(mem_key)
    if mem is not None:
        return mem

    gs: Optional[Dict[str, str]] = None
    if info is not None:
        root_dir, bk = info
        json_path = cdir / f"global_strings-{bk}.json"
        if json_path.is_file():
            gs = json.loads(json_path.read_text(encoding="utf-8"))
        else:
            try:
                gs = extract_global_strings_from_casc(root_dir)
                _atomic_write_bytes(json_path, json.dumps(gs, separators=(",", ":")).encode("utf-8"))
            except Exception:
                gs = None

    if gs is None:
        cached_jsons = sorted(cdir.glob("global_strings-*.json"), key=lambda p: p.stat().st_mtime, reverse=True)
        if cached_jsons:
            gs = json.loads(cached_jsons[0].read_text(encoding="utf-8"))
        else:
            gs = dict(_FALLBACK_GLOBAL_STRINGS)

    for k in _HARNESS_RESERVED_GLOBALS:
        gs.pop(k, None)
    _GS_DICT_MEM[mem_key] = gs
    return gs


class _LazyGlobalStrings:
    """Zero-instruction C-level Lupa userdata `__index` backing `_G` with Forever 1.60.1 GlobalStrings."""

    __slots__ = ("_gs", "_owned")

    def __init__(self, gs: Dict[str, str]) -> None:
        self._gs = gs
        self._owned: set[str] = set()

    def __getitem__(self, k: Any) -> Any:
        if isinstance(k, str) and k not in self._owned:
            return self._gs.get(k)
        return None


def install_global_strings(
    lua: Any,
    cache_dir: Optional[str | Path] = None,
    wow_root: Optional[Path] = None,
) -> None:
    """Expose all Forever 1.60.1 GlobalStrings lazily on `_G` (<0.1 ms VM init, 0 Lua instructions/read).

    Tracks globals explicitly assigned or cleared by Lua code (`_owned`) so writing
    `X = val; X = nil` never resurrects a GlobalString, matching real WoW `_G` semantics.
    """
    gs = load_global_strings(cache_dir=cache_dir, wow_root=wow_root)
    proxy = _LazyGlobalStrings(gs)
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


# ---------------------------------------------------------------------------
# 3. Real Forever 1.60.1 C_UIColor & C_ColorOverrides (feeds Blizzard Color.lua & ColorManager.lua)
# ---------------------------------------------------------------------------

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
    if _UICOLOR_BC_MEM is not None:
        _exec_bc_str(lua, _UICOLOR_BC_MEM, "@blizzard_uicolors.lua")
        return
    data = _load_engine_data()
    src = _build_uicolor_lua_source(data)
    _UICOLOR_BC_MEM = _compile_to_bc_str(lua, src, "@blizzard_uicolors.lua")
    _exec_bc_str(lua, _UICOLOR_BC_MEM, "@blizzard_uicolors.lua")

