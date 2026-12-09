"""The game's Lua for the tests: one runtime, Lua 5.1 as the client's (never LuaJIT or a newer
Lua, whose differences pass code the game refuses), with what the client adds to the language
(`bit`, `strlen`/`strsub`/`strfind`...), and the names of every method the game's frames have, so
a test's stand-in of a frame can refuse one that does not exist instead of answering any
misspelt name with nothing.

    import luagame
    lua = luagame.runtime()         # unpack_returned_tuples=True
    luagame.strict(lua)             # then Known(name) and Unknown(name) in Lua

A frame's time is the work it did, never the wall clock: `CPU_MS()` in the runtime (and
`cpu_ms()` here) is this thread's CPU time in milliseconds, so a test's frame limit means what
the game's does (the Lua's own cost) and holds while other processes take the CPU (test_all
runs every check side by side). `os.clock` is no measure of that on Windows, where the C
runtime's clock() is wall time since the process began.

known() is read from docs/api-1.60.1-signatures.txt (Blizzard's documentation of the client's
functions and its widgets' methods, SimpleFrameAPI:SetScale) and, when Blizzard's UI source is
cloned, the methods its Lua defines on frames (mixins): every name a real frame could answer.
"""
import glob
import os
import re
import time

import game  # noqa: E402 (Blizzard's UI source, found from a worktree too; and the tools' packages)
from lupa import lua51

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

# what the client adds to Lua 5.1 (FrameXML's environment): the string aliases and `bit`
CLIENT = r"""
local info = debug.getinfo
function debugstack(level, before, after)
	local at = info((level or 1) + 1, "Sl")
	return at and (at.short_src .. ":" .. at.currentline) or ""
end
strlen, strsub, strfind, strmatch, strlower, strupper, strrep, format, gsub, strbyte, strchar =
	string.len, string.sub, string.find, string.match, string.lower, string.upper, string.rep,
	string.format, string.gsub, string.byte, string.char
tinsert, tremove, wipe = table.insert, table.remove, function(t) for k in pairs(t) do t[k] = nil end return t end
floor, ceil, abs, min, max, mod = math.floor, math.ceil, math.abs, math.min, math.max, math.fmod
local function op(a, b, f)
	local r, p = 0, 1
	a, b = a % 4294967296, b % 4294967296
	for _ = 1, 32 do
		local x, y = a % 2, b % 2
		if f(x, y) then r = r + p end
		a, b, p = (a - x) / 2, (b - y) / 2, p * 2
	end
	return r
end
bit = {
	band = function(a, b) return op(a, b, function(x, y) return x == 1 and y == 1 end) end,
	bor = function(a, b) return op(a, b, function(x, y) return x == 1 or y == 1 end) end,
	bxor = function(a, b) return op(a, b, function(x, y) return x ~= y end) end,
	bnot = function(a) return 4294967295 - a % 4294967296 end,
	lshift = function(a, n) return (a * 2 ^ n) % 4294967296 end,
	rshift = function(a, n) return math.floor((a % 4294967296) / 2 ^ n) end,
}
"""


def _thread_cpu_ms():
    """This thread's CPU time in ms, finer than the scheduler's tick. Windows counts a thread's
    time in 15.6 ms ticks (GetThreadTimes, time.thread_time), coarser than a frame, so there it
    is the thread's cycles (QueryThreadCycleTime, the invariant TSC while the thread runs) at
    the processor's rated speed (the registry's ~MHz, Windows' own measure at boot); elsewhere
    the clock the OS keeps per thread."""
    if os.name != "nt":
        return lambda: time.thread_time() * 1000
    import ctypes
    import winreg
    kernel = ctypes.windll.kernel32
    with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, r"HARDWARE\DESCRIPTION\System\CentralProcessor\0") as key:
        per_ms = winreg.QueryValueEx(key, "~MHz")[0] * 1000.0
    # the calling thread's pseudo handle (-2) and one counter, made once: the clock is read
    # in every slice's loop, so its own cost is kept to the call
    query, this_thread, cycles = kernel.QueryThreadCycleTime, ctypes.c_void_p(-2), ctypes.c_ulonglong()
    into = ctypes.byref(cycles)

    def ms():
        query(this_thread, into)
        return cycles.value / per_ms
    return ms


cpu_ms = _thread_cpu_ms()


def runtime(**kw):
    kw.setdefault("unpack_returned_tuples", True)
    lua = lua51.LuaRuntime(**kw)
    lua.execute(CLIENT)
    lua.globals().CPU_MS = cpu_ms
    return lua


# The game's debugstack(start, top, bottom), as it prints a stack (measured 2026-12-06 from agent code:
# "[=code]:6: in function 'inner'", "[C]: in function 'pcall'", "[tail call]: ?"): a line a level from
# the caller's `start`, a chunk by its name, the first `top` and last `bottom` lines.
ENCODING = r"""
-- the encoding the client does in C (C_EncodingUtil), here in Lua as Lua source, its time said apart
-- (ENCODING_MS: the client's C, not ours): a value's CBOR is its Lua literal, compressing and Base64 none
ENCODING_MS = 0
local function literal(v, out)
	local t = type(v)
	if t == "table" then
		out[#out + 1] = "{"
		for k, x in pairs(v) do
			out[#out + 1] = "["
			literal(k, out)
			out[#out + 1] = "]="
			literal(x, out)
			out[#out + 1] = ","
		end
		out[#out + 1] = "}"
	elseif t == "string" then out[#out + 1] = ("%q"):format(v)
	elseif t == "number" then
		out[#out + 1] = v ~= v and "0/0" or v == math.huge and "1/0" or v == -math.huge and "-1/0" or ("%.17g"):format(v)
	else out[#out + 1] = tostring(v) end
end
local function timed(fn) return function(...) local t = CPU_MS() local a = fn(...) ENCODING_MS = ENCODING_MS + CPU_MS() - t return a end end
local function same(s) return s end
C_EncodingUtil = {
	SerializeCBOR = timed(function(v) local out = { "return " } literal(v, out) return table.concat(out) end),
	DeserializeCBOR = timed(function(s) return assert(loadstring(s))() end),
	CompressString = same, DecompressString = same, EncodeBase64 = same, DecodeBase64 = same,
}
Enum = Enum or {}
Enum.CompressionMethod = Enum.CompressionMethod or { Deflate = 0, Zlib = 1, Gzip = 2 }
-- a value as a save holds it (load_all's --keep)
SAVE_LITERAL = function(v) local out = {} literal(v, out) return table.concat(out) end
"""


DEBUGSTACK = r"""
function debugstack(start, top, bottom)
	local lines, level = {}, (start or 1) + 1
	while true do
		local info = debug.getinfo(level, "Sl")
		if not info then break end
		if info.what == "C" then lines[#lines + 1] = "[C]: ?"
		elseif info.what == "tail" then lines[#lines + 1] = "[tail call]: ?"
		else lines[#lines + 1] = ("[%s]:%d: in function"):format(info.source, info.currentline) end
		level = level + 1
	end
	top, bottom = top or 12, bottom or 10
	if #lines > top + bottom then
		local kept = {}
		for i = 1, top do kept[#kept + 1] = lines[i] end
		kept[#kept + 1] = "..."
		for i = #lines - bottom + 1, #lines do kept[#kept + 1] = lines[i] end
		lines = kept
	end
	return table.concat(lines, "\n")
end
"""


def gate(lua):
    """Core's gate (Engine.lua's block between its markers: WC.AgentCode, WC.AsAgent, WC.Press,
    WC.Pressing) into a test's runtime, with the game's debugstack stood in for; WC is made when the
    test has none yet."""
    engine = open(os.path.join(ROOT, "addon", "WowCompanion", "Engine.lua"), encoding="utf-8").read()
    block = re.search(r"(?s)-- gate >>>.*?\n(.*?)-- <<< gate", engine)
    if not block:
        raise SystemExit("Engine.lua's gate block (between its markers) was not found")
    lua.execute(DEBUGSTACK)
    lua.execute("WC = WC or {} " + block.group(1))


def errands_offers(lua):
    """Errands' state and offers (Errands.lua's block between its markers: E.Wanted through
    E.State, with E.Select's reads) loaded as one chunk so sibling functions share the real
    module-level `E` and its reads."""
    errands = open(os.path.join(ROOT, "addon", "WowCompanion_Errands", "Errands.lua"), encoding="utf-8").read()
    block = re.search(r"(?s)-- offers >>>.*?\n(.*?)-- <<< offers", errands)
    if not block:
        raise SystemExit("Errands.lua's offers block (between its markers) was not found")
    lua.execute("WC = WC or {} WC.Errands = WC.Errands or {} local E = WC.Errands\n" + block.group(1))


def _ui_source():
    """Blizzard's UI source (game.UI_SOURCE); without it no stand-in knows a widget method, so a test
    stops here saying so, never later on the first method its frames are asked for."""
    if not game.UI_SOURCE:
        raise SystemExit(game.UI_SOURCE_MISSING)
    return game.UI_SOURCE


def _known():
    names = set()
    sig = os.path.join(ROOT, "docs", "api-1.60.1-signatures.txt")
    for line in open(sig, encoding="utf-8", errors="replace"):
        m = re.match(r"^[A-Za-z_][A-Za-z0-9_]*:([A-Za-z_][A-Za-z0-9_]*)\(", line)
        if m:
            names.add(m.group(1))
    for path in glob.glob(os.path.join(_ui_source(), "Interface", "**", "*.lua"), recursive=True):
        text = open(path, encoding="utf-8", errors="replace").read()
        names.update(re.findall(r"function\s+[A-Za-z_][A-Za-z0-9_.]*:([A-Za-z_][A-Za-z0-9_]*)\s*\(", text))
    return names


def _widget():
    """The methods the client's own widgets have (its generated API documentation's script objects):
    what a frame, texture or font string made with no template answers. A method of Blizzard's Lua
    mixins is not among them, nor one of our own parts (a removed chart:Range passed a test as "a
    method some frame of the game has", 2026-12-05)."""
    names = set()
    for path in glob.glob(os.path.join(_ui_source(), "Interface", "AddOns", "Blizzard_APIDocumentationGenerated", "*.lua")):
        text = open(path, encoding="utf-8", errors="replace").read()
        if 'Type = "ScriptObject"' in text:
            names.update(re.findall(r'Name = "([A-Za-z_][A-Za-z0-9_]*)",\s*\n\s*Type = "Function"', text))
    return names


_KNOWN = []
_WIDGET = []


def widget():
    if not _WIDGET:
        _WIDGET.append(_widget())
    return _WIDGET[0]


def known():
    """KNOWN, read once when first asked (reading Blizzard's source costs a second)."""
    if not _KNOWN:
        _KNOWN.append(_known())
    return _KNOWN[0]

# Known(name) in Lua; a stand-in's __index answers an unknown name with an error naming it
STRICT = """
local KNOWN, WIDGET = ...
function Known(name) return KNOWN[name] == true end
function Widget(name) return WIDGET[name] == true end
function Unknown(name) error("no frame of the game has a method " .. tostring(name), 3) end
"""


def strict(lua):
    """Define Known, Widget and Unknown in `lua`: Known, a method some frame of the game has (its
    widgets' and Blizzard's mixins'); Widget, one its bare widgets have (what a stand-in for a
    frame made with no template answers)."""
    table = lua.table_from({name: True for name in known()})
    bare = lua.table_from({name: True for name in widget()})
    lua.execute("return function(...) " + STRICT + " end")(table, bare)
