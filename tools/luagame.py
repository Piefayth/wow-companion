"""The game's Lua for the tests: one runtime, Lua 5.1 as the client's (never LuaJIT or a newer
Lua, whose differences pass code the game refuses), with what the client adds to the language
(`bit`, `strlen`/`strsub`/`strfind`...), and the names of every method the game's frames have, so
a test's stand-in of a frame can refuse one that does not exist instead of answering any
misspelt name with nothing.

    import luagame
    lua = luagame.runtime()         # frame-free, for reducers
    ui = luagame.ui()               # client widgets, events, timers and vocabulary

A frame's time is the work it did, never the wall clock: `CPU_MS()` in the runtime (and
`cpu_ms()` here) is this thread's CPU time in milliseconds, so a test's frame limit means what
the game's does (the Lua's own cost) and holds while other processes take the CPU. `os.clock` is no measure of that on Windows, where the C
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
import time
import zlib
from functools import cache
from pathlib import Path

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
function strlenutf8(s)
	if type(s) ~= "string" then s = tostring(s or "") end
	local _, count = string.gsub(s, "[^\128-\193]", "")
	return count
end
string.utf8len = strlenutf8
-- WoW Lua 5.1 positional string.format (%1$s, %2$d, %1$.2f, etc.)
do
	local raw_format = string.format
	local find, sub, match = string.find, string.sub, string.match
	local select, unpack, tonumber, tostring, type, error = select, unpack, tonumber, tostring, type, error
	local tconcat = table.concat
	function string.format(fmt, ...)
		if type(fmt) ~= "string" then
			if type(fmt) == "number" then fmt = tostring(fmt)
			else return raw_format(fmt, ...) end
		end
		if not find(fmt, "$", 1, true) then
			return raw_format(fmt, ...)
		end
		local argc = select("#", ...)
		local args = { ... }
		local out_fmt, out_args = {}, {}
		local n_fmt, n_arg, seq = 0, 0, 0
		local i, len = 1, #fmt
		local any_pos = false
		while i <= len do
			local pct = find(fmt, "%", i, true)
			if not pct then
				n_fmt = n_fmt + 1
				out_fmt[n_fmt] = sub(fmt, i)
				break
			end
			if pct > i then
				n_fmt = n_fmt + 1
				out_fmt[n_fmt] = sub(fmt, i, pct - 1)
			end
			if sub(fmt, pct + 1, pct + 1) == "%" then
				n_fmt = n_fmt + 1
				out_fmt[n_fmt] = "%%"
				i = pct + 2
			else
				local pos_str, rest_start = match(fmt, "^(%d+)%$()", pct + 1)
				local arg_idx, spec_start
				if pos_str then
					any_pos = true
					arg_idx = tonumber(pos_str)
					if arg_idx < 1 then
						error("invalid positional argument index " .. pos_str .. " in 'format'", 2)
					end
					spec_start = rest_start
				else
					seq = seq + 1
					arg_idx = seq
					spec_start = pct + 1
				end
				local spec, after = match(fmt, "^([-+ #0]*%d*%.?%d*[cdiouxXeEfgGqs])()", spec_start)
				if not spec then
					return raw_format(fmt, ...)
				end
				n_fmt = n_fmt + 1
				out_fmt[n_fmt] = "%" .. spec
				n_arg = n_arg + 1
				if arg_idx <= argc then
					out_args[n_arg] = args[arg_idx]
				else
					out_args[n_arg] = nil
				end
				i = after
			end
		end
		if not any_pos then
			return raw_format(fmt, ...)
		end
		return raw_format(tconcat(out_fmt), unpack(out_args, 1, n_arg))
	end
	format = string.format
end
function string.trim(s, chars)
	s = tostring(s or "")
	if not chars then return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
	local esc = chars:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1")
	return (s:gsub("^[" .. esc .. "]+", ""):gsub("[" .. esc .. "]+$", ""))
end
function string.splittable(delim, s, pieces)
	local out, start, count = {}, 1, 0
	s = tostring(s or "")
	delim = tostring(delim or "")
	if delim == "" then return { s } end
	local pat = "[" .. delim:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1") .. "]"
	while true do
		if pieces and count + 1 >= pieces then out[#out + 1] = s:sub(start) break end
		local a, b = s:find(pat, start)
		if not a then out[#out + 1] = s:sub(start) break end
		out[#out + 1] = s:sub(start, a - 1)
		start = b + 1
		count = count + 1
	end
	return out
end
function string.split(delim, s, pieces)
	return unpack(string.splittable(delim, s, pieces))
end
function string.join(sep, ...)
	local n = select("#", ...)
	if n == 0 then return "" end
	local parts = {}
	for i = 1, n do parts[i] = tostring(select(i, ...)) end
	return table.concat(parts, sep or "")
end
strtrim, strsplit, strsplittable, strjoin = string.trim, string.split, string.splittable, string.join
string.rtgsub = string.gsub
function strconcat(...) return string.join("", ...) end
tinsert, tremove, wipe = table.insert, table.remove, function(t) for k in pairs(t) do t[k] = nil end return t end
-- WoW 12.1 / Forever 1.60.1 C++ engine table.* primitives
table.wipe = wipe
function table.create() return {} end
function table.count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
function table.isempty(t) return next(t) == nil end
function table.indexof(t, item)
	for i, v in ipairs(t) do if v == item then return i end end
	return nil
end
function table.contains(t, item)
	for _, v in pairs(t) do if v == item then return true end end
	return false
end
function table.removeunordered(t, index)
	local n = #t
	if index >= 1 and index <= n then
		local v = t[index]
		t[index] = t[n]
		t[n] = nil
		return v
	end
end
function table.removevalue(t, item)
	local count, i = 0, 1
	while i <= #t do
		if t[i] == item then
			table.remove(t, i)
			count = count + 1
		else
			i = i + 1
		end
	end
	return count
end
function table.keys(t)
	local out = {}
	for k in pairs(t) do out[#out + 1] = k end
	return out
end
function table.values(t)
	local out = {}
	for _, v in pairs(t) do out[#out + 1] = v end
	return out
end
tIndexOf, tContains, CountTable, TableIsEmpty = table.indexof, table.contains, table.count, table.isempty
tUnorderedRemove, tDeleteItem, GetKeysArray, GetValuesArray = table.removeunordered, table.removevalue, table.keys, table.values
-- WoW 12.1 / Forever 1.60.1 C++ engine math.* and Mixin primitives
function math.clamp(v, lo, hi)
	if v > hi then return hi elseif v < lo then return lo end
	return v
end
function math.saturate(v) return math.clamp(v, 0, 1) end
function math.lerp(a, b, t) return (1 - t) * a + t * b end
function math.normalize(v, lo, hi)
	if lo == hi then return 0 end
	return (v - lo) / (hi - lo)
end
function math.round(v, sigDigits)
	if sigDigits and sigDigits > 0 then
		local mult = 10 ^ sigDigits
		return (v < 0 and math.ceil(v * mult - 0.5) or math.floor(v * mult + 0.5)) / mult
	end
	return v < 0 and math.ceil(v - 0.5) or math.floor(v + 0.5)
end
function math.sign(v) return v > 0 and 1 or (v < 0 and -1 or 0) end
function math.wrap(v, lo, hi)
	local span = hi - lo
	if span <= 0 then return lo end
	return lo + ((v - lo) % span)
end
function Mixin(o, ...)
	for i = 1, select("#", ...) do
		local m = select(i, ...)
		if type(m) == "table" then
			for k, v in pairs(m) do o[k] = v end
		end
	end
	return o
end
function CreateFromMixins(...) return Mixin({}, ...) end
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


# Startup.lua's kept block (WC.Kept, WC.KeptHook: what a file keeps across its second run) in every
# test's WC, the stand-ins' too: a WC a test makes without it is given it as it is made
_STARTUP = open(os.path.join(ROOT, "addon", "WowCompanion", "Startup.lua"), encoding="utf-8").read()
KEPT = r"""
local function kept(WC)
%s
end
setmetatable(_G, { __newindex = function(t, k, v)
	if k == "WC" and type(v) == "table" and rawget(v, "Kept") == nil then kept(v) end
	rawset(t, k, v)
end })
""" % re.search(r"(?s)-- kept >>>.*?\n(.*?)-- <<< kept", _STARTUP).group(1)


def runtime(**kw):
    kw.setdefault("unpack_returned_tuples", True)
    kw.setdefault("encoding", "lua_bytes")
    lua = lua51.LuaRuntime(**kw)
    lua.execute(CLIENT)
    lua.execute(KEPT)
    g = lua.globals()
    g.CPU_MS = cpu_ms
    # the client's encoding in C (C_EncodingUtil), done in Python's C where Python has it (ENCODING)
    g.PY_B64ENC = lambda s: base64.b64encode(_raw(s))
    g.PY_B64DEC = lambda s: base64.b64decode(_raw(s))
    g.PY_COMPRESS = _compress
    g.PY_DECOMPRESS = _decompress
    return lua


SAVED = "function WC.Saved(_, name) _G[name] = _G[name] or {} end"
ADDONS = Path(ROOT, "crates/wowsim-core/src/addons.lua").read_text(encoding="utf8")


def addon_loader(lua, specs, files, event):
    """Install the native simulator's addon API and return its batch planner."""
    return lua.execute(ADDONS, lua.table_from(specs, recursive=True), files, event, name="@addons.lua")

ENCODING = Path(ROOT, "crates/wowsim-core/src/cbor.lua").read_text(encoding="utf8") + r"""
ENCODING_MS = 0
local function timed(fn)
	return function(...)
		if not TRACK_ENCODING_MS then return fn(...) end
		local t = CPU_MS()
		local a = fn(...)
		ENCODING_MS = ENCODING_MS + CPU_MS() - t
		return a
	end
end
C_EncodingUtil = {
	SerializeCBOR = timed(serialize),
	DeserializeCBOR = timed(decode),
	CompressString = timed(function(s, method) return PY_COMPRESS(s, method) end),
	DecompressString = timed(function(s, method) return PY_DECOMPRESS(s, method) end),
	EncodeBase64 = timed(function(s) return PY_B64ENC(s) end),
	DecodeBase64 = timed(function(s) return PY_B64DEC(s) end),
}
Enum = Enum or {}
Enum.CompressionMethod = rawget(Enum, "CompressionMethod") or { Deflate = 0, Zlib = 1, Gzip = 2 }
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


# Compile only. No addon runs here, and binary chunks never pass through a text codec.
_compiler = lua51.LuaRuntime(encoding=None)


def bytecode(source, name):
    return _compiler.globals().string.dump(_compiler.compile(_raw(source), name=name))


# Lua 5.1 lundump.h defines LUAC_HEADERSIZE as 12 bytes.
BYTECODE_HEADER = bytecode(b"", "@header")[:12]
_FILES = {}


def execute_file(lua, path, rel, *args):
    """Only the source and its compiled bytes survive across VMs."""
    source = path.read_bytes().removeprefix(b"\xef\xbb\xbf")
    cached = _FILES.get(path)
    if cached is None or cached[:2] != (rel, source):
        cached = _FILES[path] = (rel, source, bytecode(source, "@" + rel))
    return lua.execute(cached[2], *args)


_UI_BC = None


def ui(**kw):
    """A fresh client runtime with the pinned widget vocabulary and deterministic frames."""
    global _UI_BC
    lua = runtime(**kw)
    strict(lua)
    if _UI_BC is None:
        _UI_BC = bytecode(Path(HERE, "luagame_ui.lua").read_bytes(), "@luagame_ui.lua")
    lua.execute(_UI_BC)
    security(lua)
    return lua


@cache
def _security():
    """security.lua and docs/api-surface.tsv's rows in the tiers it reads (protected, nocombat)."""
    rows = []
    for line in Path(ROOT, "docs/api-surface.tsv").read_text(encoding="utf-8").splitlines()[1:]:
        cols = line.split("\t")
        if len(cols) > 7 and cols[1] in ("protected", "nocombat"):
            rows.append({"name": cols[0], "tier": cols[1], "conditions": cols[3], "ours": cols[7]})
    return Path(ROOT, "crates/wowsim-core/src/security.lua").read_text(encoding="utf-8"), rows


def security(lua):
    """The one combat and taint model every simulated client runs (crates/wowsim-core/src/security.lua),
    over this widget engine: SIM_SECURITY.guard() wraps the Blizzard stand-ins a harness defines,
    arm() takes the taint snapshot, combat() runs the state drivers as a fight starts or ends."""
    source, rows = _security()
    model = lua.globals().loadstring(source, "@security.lua")
    explicit = lua.eval("""function()
        local out = {}
        for i = 1, #FRAMES do if FRAMES[i].isProtected then out[#out + 1] = FRAMES[i] end end
        return out
    end""")
    protect = lua.eval("function(f) f.isProtected = true end")
    api = lua.table_from([lua.table_from(row) for row in rows])
    lua.globals().SIM_SECURITY = model(lua.eval("getmetatable(UIParent).__index"), explicit, protect, api)


@cache
def _engine_source():
    return Path(ROOT, "addon/WowCompanion/Engine.lua").read_text(encoding="utf-8")


def __getattr__(name):
    if name == "ENGINE":
        return _engine_source()
    raise AttributeError(name)


def engine(lua, *methods):
    """Boot Core, or install only the named Core functions in a domain's own WC."""
    src = _engine_source()
    if not methods:
        lua.execute(src, name="@Engine.lua")
        return
    for name in methods:
        part = re.search(r"(?ms)^(\s*)function WC\.%s\(.*?^\1end$" % name, src)
        if not part:
            raise ValueError(f"WC.{name} missing in Engine.lua")
        lua.execute(part[0], name="@Engine.lua")


def gate(lua):
    """Core's gate (Engine.lua's block between its markers: WC.AgentCode, WC.AsAgent, WC.Press,
    WC.Pressing) into a test's runtime, with the game's debugstack stood in for; WC is made when the
    test has none yet."""
    block = re.search(r"(?s)-- gate >>>.*?\n(.*?)-- <<< gate", _engine_source())
    if not block:
        raise SystemExit("Engine.lua's gate block (between its markers) was not found")
    lua.execute(DEBUGSTACK)
    lua.execute("WC = WC or {} " + block.group(1))
    lua.execute("if not WC.InCombat then function WC.InCombat() return InCombatLockdown and InCombatLockdown() == true or false end end")
    engine(lua, "CombatOff")


def focus_lua():
    """Engine.lua's WC.IsFocused, the real one, on a stand-in of Blizzard's controls manager with the
    controller's focus on WINDOW, and the window's well (WELL) a tab's page is placed in, as
    Window.lua places it: a page's focus is asked of the page, never of a frame a stand-in calls
    focused whatever it is given (every harness did, and cross on a secure row did nothing in game
    while the tests passed, 2026-12-09). Lua text, run after the test's CreateFrame and UIParent."""
    src = _engine_source()
    parts = [re.search(r"(?ms)^(\s*)%s.*?^\1end$" % head, src) for head in
             (r"local function manager\(\)", r"function WC\.IsFocused\(")]
    if not all(parts):
        raise SystemExit("Engine.lua's manager() or WC.IsFocused was not found")
    return "\n".join([
        "WINDOW = CreateFrame('Frame', nil, UIParent) WELL = CreateFrame('Frame', nil, WINDOW)",
        "GamepadMode = { FrameControlsManager = { isUIFocused = true, focusedFrame = WINDOW } }",
        "InputUtil = { IsGamepadUIEnabled = function() return true end }",
        "do", parts[0].group(0), parts[1].group(0), "end", ""])


ROWS = r"""
-- ROWS_ONE(entries, where, lit) -> what is wrong with a list as drawn, or nil: every row a table of its
-- own and its own identity (Style.Ident: the same thing in two places of a list is two rows), and with
-- the controller no more than one of them lit (lit: how many rows are), the one cursor
function ROWS_ONE(entries, where, lit)
	local tables, idents = {}, {}
	for i, e in ipairs(entries) do
		if tables[e] then return ("%s: rows %d and %d are one table"):format(where, tables[e], i) end
		tables[e] = i
		local ident = WC.Style.Ident(entries, i)
		if e.key ~= nil and ident == nil then return ("%s: row %d (%s) has no identity"):format(where, i, tostring(e.key)) end
		if ident ~= nil then
			if idents[ident] then return ("%s: rows %d and %d are both %s"):format(where, idents[ident], i, tostring(ident)) end
			idents[ident] = i
		end
	end
	if lit and lit > 1 and not WC.Mouse() then return ("%s: %d rows lit"):format(where, lit) end
end
-- ROWS_LIST(list, where) -> the same of a Style.List as it stands: its entries and its painted rows
function ROWS_LIST(list, where)
	local lit = 0
	for _, row in pairs(list.painted) do if row:IsShown() and row.chosen then lit = lit + 1 end end
	return ROWS_ONE(list.entries or {}, where, lit)
end
"""


def rows(lua):
    """ROWS_ONE and ROWS_LIST (above) into a test's runtime, after Style.lua: the check every drawn list
    is held to, its rows each their own identity and one of them lit."""
    for name in ("Row.lua", "PageChrome.lua"):
        with open(os.path.join(ROOT, "addon", "WowCompanion", name), encoding="utf-8") as source:
            lua.execute(source.read())
    lua.execute(ROWS)


def errands_offers(lua):
    """Load the errand offers as one chunk so selection and state share the same reads."""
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
    for line in Path(sig).read_text(encoding="utf-8", errors="replace").splitlines():
        m = re.match(r"^[A-Za-z_][A-Za-z0-9_]*:([A-Za-z_][A-Za-z0-9_]*)\(", line)
        if m:
            names.add(m.group(1))
    for path in glob.glob(os.path.join(_ui_source(), "Interface", "**", "*.lua"), recursive=True):
        text = Path(path).read_text(encoding="utf-8", errors="replace")
        names.update(re.findall(r"function\s+[A-Za-z_][A-Za-z0-9_.]*:([A-Za-z_][A-Za-z0-9_]*)\s*\(", text))
    return names


def _widget():
    """The methods the client's own widgets have (its generated API documentation's script objects):
    what a frame, texture or font string made with no template answers. A method of Blizzard's Lua
    mixins is not among them, nor one of our own parts (a removed chart:Range passed a test as "a
    method some frame of the game has", 2026-12-05)."""
    names = set()
    for path in glob.glob(os.path.join(_ui_source(), "Interface", "AddOns", "Blizzard_APIDocumentationGenerated", "*.lua")):
        text = Path(path).read_text(encoding="utf-8", errors="replace")
        if 'Type = "ScriptObject"' in text:
            names.update(re.findall(r'Name = "([A-Za-z_][A-Za-z0-9_]*)",\s*\n\s*Type = "Function"', text))
    return names


_KNOWN = []
_WIDGET = []


def _source_commit():
    """The commit Blizzard's UI source is a clone of (a clone of theirs, never changed here), or None."""
    git = os.path.join(_ui_source(), ".git")
    try:
        head = Path(git, "HEAD").read_text(encoding="utf-8").strip()
        if not head.startswith("ref: "):
            return head
        ref = head[5:]
        if os.path.exists(os.path.join(git, ref)):
            return Path(git, ref).read_text(encoding="utf-8").strip()
        for line in Path(git, "packed-refs").read_text(encoding="utf-8").splitlines():
            if line.rstrip().endswith(" " + ref):
                return line.split()[0]
    except OSError:
        return None


def _kept(name, make):
    """make()'s names, kept in target/luagame under what they were read from: Blizzard's UI source's
    commit, the signatures and this file (reading Blizzard's source cost each test's process a second,
    thirty processes a run). A source that is no clone is read every time."""
    import hashlib
    commit = _source_commit()
    if not commit:
        return make()
    sig = hashlib.sha1(Path(__file__).read_bytes() + commit.encode())
    sig.update(Path(ROOT, "docs", "api-1.60.1-signatures.txt").read_bytes())
    path = os.path.join(ROOT, "target", "luagame", "%s-%s.txt" % (name, sig.hexdigest()))
    import guard
    with guard.produce(path) as stage:
        if stage is None:
            return set(Path(path).read_text(encoding="utf-8").split())
        names = make()
        stage.write("\n".join(sorted(names)).encode())
        return names


def widget():
    if not _WIDGET:
        _WIDGET.append(_kept("widget", _widget))
    return _WIDGET[0]


def known():
    """KNOWN, read once when first asked (its reading kept: _kept)."""
    if not _KNOWN:
        _KNOWN.append(_kept("known", _known))
    return _KNOWN[0]

# Known(name) in Lua; a stand-in's __index answers an unknown name with an error naming it
STRICT = """
local hasKnown, hasWidget = ...
function Known(name) return hasKnown(name) end
function Widget(name) return hasWidget(name) end
function Unknown(name) error("no frame of the game has a method " .. tostring(name), 3) end
"""

_STRICT_BC = None


def strict(lua):
    """Define Known, Widget and Unknown in `lua`: Known, a method some frame of the game has (its
    widgets' and Blizzard's mixins'); Widget, one its bare widgets have (what a stand-in for a
    frame made with no template answers)."""
    global _STRICT_BC
    if _STRICT_BC is None:
        _STRICT_BC = bytecode(STRICT, "@strict.lua")
    lua.execute(_STRICT_BC, known().__contains__, widget().__contains__)
