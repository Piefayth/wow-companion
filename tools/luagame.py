"""The game's Lua for the tests: one runtime, Lua 5.1 as the client's (never LuaJIT or a newer
Lua, whose differences pass code the game refuses), with what the client adds to the language
(`bit`, `strlen`/`strsub`/`strfind`...), and the names of every method the game's frames have, so
a test's stand-in of a frame can refuse one that does not exist instead of answering any
misspelt name with nothing.

    import luagame
    lua = luagame.runtime()         # unpack_returned_tuples=True
    luagame.strict(lua)             # then Known(name) and Unknown(name) in Lua

known() is read from docs/api-1.60.1-signatures.txt (the client's own list of its functions and
frame methods) and, when Blizzard's UI source is cloned, the methods its Lua defines on frames
(mixins): every name a real frame could answer.
"""
import glob
import os
import re

from lupa import lua51

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

# what the client adds to Lua 5.1 (FrameXML's environment): the string aliases and `bit`
CLIENT = r"""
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


def runtime():
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(CLIENT)
    return lua


def _known():
    names = set()
    sig = os.path.join(ROOT, "docs", "api-1.60.1-signatures.txt")
    for line in open(sig, encoding="utf-8", errors="replace"):
        m = re.match(r"([A-Za-z_][A-Za-z0-9_]*)\(", line)
        if m:
            names.add(m.group(1))
    for path in glob.glob(os.path.join(ROOT, "docs", "wow-ui-source", "Interface", "**", "*.lua"), recursive=True):
        text = open(path, encoding="utf-8", errors="replace").read()
        names.update(re.findall(r"function\s+[A-Za-z_][A-Za-z0-9_.]*:([A-Za-z_][A-Za-z0-9_]*)\s*\(", text))
    return names


_KNOWN = []


def known():
    """KNOWN, read once when first asked (reading Blizzard's source costs a second)."""
    if not _KNOWN:
        _KNOWN.append(_known())
    return _KNOWN[0]

# Known(name) in Lua; a stand-in's __index answers an unknown name with an error naming it
STRICT = """
local KNOWN = ...
function Known(name) return KNOWN[name] == true end
function Unknown(name) error("no frame of the game has a method " .. tostring(name), 3) end
"""


def strict(lua):
    """Define Known/Unknown in `lua` from KNOWN."""
    table = lua.table_from({name: True for name in known()})
    lua.execute("return function(...) " + STRICT + " end")(table)
