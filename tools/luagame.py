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
import base64
import codecs
import glob
import os
import re
import struct
import time
import zlib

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


# A Lua string is bytes, any bytes (the client's CBOR, a deflated page): handed to Python as UTF-8 where
# it is UTF-8, its other bytes kept as lone surrogates, and back the same, so every string goes both ways
# unchanged (lupa's strict UTF-8 refused a binary one)
def _lua_bytes(name):
    if name != "lua_bytes":
        return None
    return codecs.CodecInfo(name="lua_bytes",
                            encode=lambda s, errors="strict": (s.encode("utf-8", "surrogateescape"), len(s)),
                            decode=lambda b, errors="strict": (bytes(b).decode("utf-8", "surrogateescape"), len(b)))


codecs.register(_lua_bytes)


def _raw(s):
    return s.encode("utf-8", "surrogateescape") if isinstance(s, str) else bytes(s)


_WBITS = {0: -15, 1: 15, 2: 31}  # Enum.CompressionMethod's: Deflate (raw), Zlib (its header), Gzip


def _compress(s, method=0):
    z = zlib.compressobj(6, zlib.DEFLATED, _WBITS[int(method or 0)])
    return z.compress(_raw(s)) + z.flush()


def _decompress(s, method=0):
    return zlib.decompress(_raw(s), _WBITS[int(method or 0)])


_ESCAPE = {c: "\\%d" % c for c in range(256) if not (32 <= c < 127) or c in b'"\\'}


def _cbor_lua(s):
    """CBOR (the client's SerializeCBOR) as a Lua literal: an array a list, a map a table, a byte or a
    text string a string."""
    b = _raw(s)
    out = []
    put = out.append

    def head(i):
        info = b[i] & 31
        if info < 24:
            return info, i + 1
        n = 1 << (info - 24)
        return int.from_bytes(b[i + 1:i + 1 + n], "big"), i + 1 + n

    def number(v):
        if v != v:
            put("0/0")
        elif v in (float("inf"), float("-inf")):
            put("1/0" if v > 0 else "-1/0")
        else:
            put(repr(v))

    def item(i):
        major = b[i] >> 5
        if major == 7:
            info = b[i] & 31
            if info in (20, 21, 22, 23):
                put(("false", "true", "nil", "nil")[info - 20])
                return i + 1
            fmt, n = {25: (">e", 2), 26: (">f", 4), 27: (">d", 8)}[info]
            number(struct.unpack(fmt, b[i + 1:i + 1 + n])[0])
            return i + 1 + n
        v, i = head(i)
        if major == 0:
            put(str(v))
        elif major == 1:
            put(str(-1 - v))
        elif major in (2, 3):
            put('"' + "".join(_ESCAPE.get(c) or chr(c) for c in b[i:i + v]) + '"')
            i += v
        elif major == 4:
            put("{")
            for _ in range(v):
                i = item(i)
                put(",")
            put("}")
        elif major == 5:
            put("{")
            for _ in range(v):
                put("[")
                i = item(i)
                put("]=")
                i = item(i)
                put(",")
            put("}")
        elif major == 6:
            i = item(i)
        return i
    put("return ")
    item(0)
    return "".join(out).encode("ascii")


def runtime(**kw):
    kw.setdefault("unpack_returned_tuples", True)
    kw.setdefault("encoding", "lua_bytes")
    lua = lua51.LuaRuntime(**kw)
    lua.execute(CLIENT)
    g = lua.globals()
    g.CPU_MS = cpu_ms
    # the client's encoding in C (C_EncodingUtil), done in Python's C where Python has it (ENCODING)
    g.PY_B64ENC = lambda s: base64.b64encode(_raw(s))
    g.PY_B64DEC = lambda s: base64.b64decode(_raw(s))
    g.PY_COMPRESS = _compress
    g.PY_DECOMPRESS = _decompress
    g.PY_CBOR_LUA = _cbor_lua
    return lua


ENCODING = r"""
-- the encoding the client does in C (C_EncodingUtil), as the client does it: CBOR (encoded here in Lua,
-- decoded by luagame's Python into a literal), deflate and Base64 (Python's zlib and base64), so a page
-- the game wrote reads here and one written here reads in the game; its time said apart (ENCODING_MS)
ENCODING_MS = 0
local char, floor, frexp = string.char, math.floor, math.frexp
local function head(major, n, out)
	local m = major * 32
	if n < 24 then out[#out + 1] = char(m + n)
	elseif n < 256 then out[#out + 1] = char(m + 24, n)
	elseif n < 65536 then out[#out + 1] = char(m + 25, floor(n / 256), n % 256)
	elseif n < 4294967296 then
		out[#out + 1] = char(m + 26, floor(n / 16777216), floor(n / 65536) % 256, floor(n / 256) % 256, n % 256)
	else
		local hi, lo = floor(n / 4294967296), n % 4294967296
		out[#out + 1] = char(m + 27, floor(hi / 16777216), floor(hi / 65536) % 256, floor(hi / 256) % 256, hi % 256,
			floor(lo / 16777216), floor(lo / 65536) % 256, floor(lo / 256) % 256, lo % 256)
	end
end
-- v as an IEEE double, its bytes high first
local function double(v, out)
	local sign, e, m = 0, 0, 0
	if v < 0 or (v == 0 and 1 / v < 0) then sign, v = 128, -v end
	if v ~= v then e, m = 2047, 2 ^ 51
	elseif v == math.huge then e = 2047
	elseif v ~= 0 then
		local f, x = frexp(v) -- v = f * 2^x, f in [0.5, 1)
		e = x + 1022
		if e <= 0 then m, e = f * 2 ^ (52 + e), 0 -- subnormal
		else m = (f * 2 - 1) * 2 ^ 52 end
	end
	local bytes = {}
	for i = 8, 3, -1 do bytes[i] = m % 256; m = floor(m / 256) end
	bytes[2] = (e % 16) * 16 + m
	bytes[1] = sign + floor(e / 16)
	out[#out + 1] = char(0xfb, unpack(bytes))
end
-- a table whose keys are 1..n an array, any other a map
local function encode(v, out)
	local t = type(v)
	if t == "table" then
		local n, most = 0, 0
		for k in pairs(v) do
			n = n + 1
			if most and type(k) == "number" and k >= 1 and k % 1 == 0 then most = math.max(most, k) else most = nil end
		end
		if n > 0 and most == n then
			head(4, n, out)
			for i = 1, n do encode(v[i], out) end
		else
			head(5, n, out)
			for k, x in pairs(v) do encode(k, out) encode(x, out) end
		end
	elseif t == "string" then head(3, #v, out) out[#out + 1] = v
	elseif t == "number" then
		if v % 1 == 0 and v >= -9007199254740992 and v <= 9007199254740992 then
			if v >= 0 then head(0, v, out) else head(1, -1 - v, out) end
		else double(v, out) end
	elseif t == "boolean" then out[#out + 1] = char(v and 0xf5 or 0xf4)
	else out[#out + 1] = char(0xf6) end
end
local function timed(fn) return function(...) local t = CPU_MS() local a = fn(...) ENCODING_MS = ENCODING_MS + CPU_MS() - t return a end end
C_EncodingUtil = {
	SerializeCBOR = timed(function(v) local out = {} encode(v, out) return table.concat(out) end),
	DeserializeCBOR = timed(function(s) return assert(loadstring(PY_CBOR_LUA(s)))() end),
	CompressString = timed(function(s, method) return PY_COMPRESS(s, method) end),
	DecompressString = timed(function(s, method) return PY_DECOMPRESS(s, method) end),
	EncodeBase64 = timed(function(s) return PY_B64ENC(s) end),
	DecodeBase64 = timed(function(s) return PY_B64DEC(s) end),
}
Enum = Enum or {}
Enum.CompressionMethod = Enum.CompressionMethod or { Deflate = 0, Zlib = 1, Gzip = 2 }
-- a value as a save holds it (load_all's --keep)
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
SAVE_LITERAL = function(v) local out = {} literal(v, out) return table.concat(out) end
"""


# The game's debugstack(start, top, bottom), as it prints a stack (measured 2026-12-06 from agent code:
# "[=code]:6: in function 'inner'", "[C]: in function 'pcall'", "[tail call]: ?"): a line a level from
# the caller's `start`, a chunk by its name, the first `top` and last `bottom` lines.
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


def focus_lua():
    """Engine.lua's WC.IsFocused, the real one, on a stand-in of Blizzard's controls manager with the
    controller's focus on WINDOW, and the window's well (WELL) a tab's page is placed in, as
    Window.lua places it: a page's focus is asked of the page, never of a frame a stand-in calls
    focused whatever it is given (every harness did, and cross on a secure row did nothing in game
    while the tests passed, 2026-12-09). Lua text, run after the test's CreateFrame and UIParent."""
    engine = open(os.path.join(ROOT, "addon", "WowCompanion", "Engine.lua"), encoding="utf-8").read()
    parts = [re.search(r"(?ms)^(\s*)%s.*?^\1end$" % head, engine) for head in
             (r"local function manager\(\)", r"function WC\.IsFocused\(")]
    if not all(parts):
        raise SystemExit("Engine.lua's manager() or WC.IsFocused was not found")
    return "\n".join([
        "WINDOW = CreateFrame('Frame', nil, UIParent) WELL = CreateFrame('Frame', nil, WINDOW)",
        "GamepadMode = { FrameControlsManager = { isUIFocused = true, focusedFrame = WINDOW } }",
        "InputUtil = { IsGamepadUIEnabled = function() return true end }",
        "do", parts[0].group(0), parts[1].group(0), "end", ""])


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
