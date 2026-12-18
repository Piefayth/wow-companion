"""Blizzard UI documentation, client strings and atlas metadata for WoWSim."""
from __future__ import annotations

import json
import os
import subprocess
import sys
from functools import cache
from pathlib import Path
from typing import Any, Dict, Optional

_TOOLS_DIR = Path(__file__).resolve().parents[1]
if str(_TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(_TOOLS_DIR))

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
    return Path(subprocess.check_output([executable(), "extract"], encoding="utf-8").strip())


@cache
def atlases():
    return json.loads((client_data() / "atlases.json").read_bytes())


@cache
def font_globals():
    return (client_data() / "fonts.lua").read_text(encoding="utf-8")


# Globals owned by luagame_ui.lua's deterministic test harness that GlobalStrings must not overwrite
_HARNESS_RESERVED_GLOBALS = frozenset({
    "UPDATE", "TICK", "FIRE", "TRIGGER", "FRAMES", "SHOWN", "LEAKS",
    "RUN_TIMERS", "MADEAT", "LOCKDOWN", "SECURE_EXEC", "CPU_MS", "ENCODING_MS",
})

_ENGINE_DATA_JSON = Path(__file__).resolve().parent / "forever_1601_engine_data.json"


def _load_engine_data() -> Dict[str, Any]:
    return json.loads(_ENGINE_DATA_JSON.read_bytes())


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


@cache
def enum_chunk() -> bytes:
    data = json.loads((client_data() / "enums.json").read_bytes())
    return luagame.bytecode(_build_enum_lua_source(data), "@blizzard_enums.lua")


def install_enums_and_constants(lua: Any) -> None:
    lua.execute(enum_chunk())


@cache
def load_global_strings() -> Dict[str, str]:
    strings = json.loads((client_data() / "global_strings.json").read_bytes())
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
    lua.execute(_ui_color_chunk())


@cache
def _ui_color_chunk():
    return luagame.bytecode(_build_uicolor_lua_source(_load_engine_data()), "@blizzard_uicolors.lua")
