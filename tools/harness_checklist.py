"""Shared Harvest_Checklist test harness: schema, Lua conversion, STAGE, fold_world, record generators."""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
ADDON = os.path.join(HERE, "..", "addon", "Harvest_Checklist")
GRID = os.path.join(ADDON, "Grid.lua")
MODEL = os.path.join(HERE, "..", "addon", "Harvest", "Model.lua")
BACKGROUND = os.path.join(HERE, "..", "addon", "WowCompanion", "Background.lua")
# the schema Harvest writes now, as Journal.lua states it
SCHEMA = int(re.search(r"local SCHEMA = (\d+)", open(os.path.join(HERE, "..", "addon", "Harvest", "Journal.lua"), encoding="utf-8").read()).group(1))


def plain(v):
    """A Lua value as Python: a table as a dict, or a list when its keys are 1..n (none: empty)."""
    if hasattr(v, "items") and not isinstance(v, (dict, str)):
        d = {k: plain(x) for k, x in v.items()}
        if all(isinstance(k, int) for k in d) and sorted(d) == list(range(1, len(d) + 1)):
            return [d[i] for i in range(1, len(d) + 1)]
        return d
    return v


def to_lua(lua, v):
    if isinstance(v, dict):
        return lua.table_from({k: to_lua(lua, x) for k, x in v.items() if x is not None})
    if isinstance(v, list):
        return lua.table_from([to_lua(lua, x) for x in v])
    return v


# the game as Checklist.lua reads it: one zone of 600 by 600 yd, its top left at world 5000, 5000
STAGE = """
local frames = {}
function CreateFrame()
	local f = { scripts = {}, shown = true }
	function f:SetScript(k, fn) self.scripts[k] = fn frames[self] = true end
	function f:RegisterEvent() end
	function f:UnregisterAllEvents() end
	function f:Show() self.shown = true end
	function f:Hide() self.shown = false end
	return f
end
-- the frames shown that update, until none is left (the journal's read and the maps' tiles are
-- background work: Core's runner, which hides itself once its jobs are done)
function RUN(untilFrame)
	for _ = 1, 10000 do
		local any = false
		for f in pairs(frames) do
			local fn = f.scripts.OnUpdate
			if fn and f.shown then any = true fn(f, 0.01) end
		end
		if not any or (untilFrame and untilFrame()) then return end
	end
end
-- Core's background work (Background.lua), a job that throws a failure here
WC = { Problem = function(text) error(text, 0) end, Saved = function(_, global) _G[global] = _G[global] or {} end }
debugprofilestop = CPU_MS
GetTime = function() return os.clock() end
InCombatLockdown = function() return false end
GetServerTime = function() return NOW end
geterrorhandler = function() return error end
CreateVector2D = function(x, y) return { x = x, y = y } end
Enum = { UIMapType = { Zone = 3 } }
C_CVar = { GetCVar = function(k) return k == "nameplateMaxDistance" and "45" or "1" end }
C_Map = { GetMapWorldSize = function() return 600, 600 end, GetMapInfo = function(map) return { mapID = map, mapType = 3 } end,
	GetWorldPosFromMapPos = function() return 1, { x = 5000, y = 5000 } end,
	GetMapInfoAtPosition = function(map) return { mapID = map } end }
local takers = {}
Harvest.On = function(fn) takers[#takers + 1] = fn end
Harvest.Chunks = function() return HarvestDB and HarvestDB.seq or 0, HarvestDB and HarvestDB.chunks, HarvestDB and HarvestDB.install end
Harvest.CharacterID = function() return HarvestCharacterDB and HarvestCharacterDB.id or "?" end
local headTime
function LIVE(rec, written)
 if rec.kind == "session" then headTime = rec.time end
 local line = Harvest.Model.Line(rec, rec.kind == "session" and 0 or GetServerTime() - (headTime or GetServerTime()))
 for _, fn in ipairs(takers) do fn(rec, written ~= false, line) end
end
"""
# the game's build, and the client's encoding (the journal's checkpoint, written as a read ends)
STAGE += 'GetBuildInfo = function() return "1.60.1", "71309", "Dec 1 2026", 16001 end\n' + luagame.ENCODING


# Everything a fold holds, as text: tables by their contents (a table used as a key too), keys sorted,
# numbers to the last digit; a list (1..n alone) as the sorted texts of what it holds, so the order
# records arrived in says nothing; what folds the same says the same
CANON = r"""
local function canon(v, seen)
	local t = type(v)
	if t == "number" then return ("%.17g"):format(v) end
	if t == "string" then return ("%q"):format(v) end
	if t ~= "table" then return tostring(v) end
	if seen[v] then return "<again>" end
	seen[v] = true
	local parts, n, keys = {}, #v, 0
	for _ in pairs(v) do keys = keys + 1 end
	if n > 0 and keys == n then
		for i = 1, n do parts[i] = canon(v[i], seen) end
	else
		for k, x in pairs(v) do parts[#parts + 1] = canon(k, seen) .. "=" .. canon(x, seen) end
	end
	seen[v] = nil
	table.sort(parts)
	return "{" .. table.concat(parts, ",") .. "}"
end
function CANON(v) return canon(v, {}) end
-- one frame of every shown frame's update (the background's turn among them)
function FRAME()
	for f in pairs(FRAMES_) do
		local fn = f.scripts.OnUpdate
		if fn and f.shown then fn(f, 0.01) end
	end
end
"""


def fold_world(journal, live, rnd=None):
    """A Lua state with the checklist, the creatures' places and the book, the journal's sessions
    written into chunks and read in the background, and live records (as Harvest tells them, each at
    its time) handed over meanwhile: with rnd, in a random order among the read's frames (a frame
    reads a few lines: the background's slice made small). Returns the state's globals."""
    lua = luagame.runtime()
    g = lua.globals()
    lua.execute("Harvest = {}")
    M = lua.execute(open(MODEL, encoding="utf-8").read())
    lua.execute(STAGE.replace("local frames = {}", "local frames = {}\nFRAMES_ = frames"))
    lua.execute(CANON)
    g.HarvestCharacterDB = lua.table_from({"id": "c1"})
    g.NOW = 0
    chunks, lines, start = [], None, None
    for t, rec in journal:
        if rec["kind"] == "session":
            if lines:
                chunks.append("\n".join(lines))
            start, lines = t, []
        lines.append(M.Line(to_lua(lua, rec), t - start))
    if lines:
        chunks.append("\n".join(lines))
    g.HarvestDB = lua.table_from({"seq": len(chunks), "chunks": lua.table_from({i + 1: c for i, c in enumerate(chunks)})})
    lua.execute(open(BACKGROUND, encoding="utf-8").read())
    if rnd:
        lua.execute("WC.SLICE = 0.05")
    for name in ("Game.lua", "Grid.lua", "Records.lua", "Sources.lua", "Checkpoint.lua", "Checklist.lua", "Places.lua", "Creatures.lua"):
        lua.execute(open(os.path.join(ADDON, name), encoding="utf-8").read())
    lua.execute("BOOK_RULES = ...", lua.execute(open(os.path.join(ADDON, "Book.lua"), encoding="utf-8").read()))
    lua.execute("""BOOK = BOOK_RULES.Facts()
        HarvestChecklist.OnRecord(function(rec, time, character) BOOK_RULES.Add(BOOK, rec, time, character) end, BOOK_RULES.RECORD_KINDS)""")
    g.HarvestChecklist.Read()
    pending = list(live)
    if rnd:
        # every live record before the read hands over a chunk, or the two shuffled
        first = rnd.choice([1.0, 0.5])
        frames = 0
        while pending or not g.HarvestChecklist.Ready():
            frames += 1
            assert frames < 200000, "the journal's read never ended"
            if pending and (g.HarvestChecklist.Ready() or rnd.random() < first):
                t, rec = pending.pop(0)
                g.NOW = t
                g.LIVE(to_lua(lua, rec))
            else:
                g.FRAME()
    g.RUN()
    for t, rec in pending:
        g.NOW = t
        g.LIVE(to_lua(lua, rec))
        g.RUN()
    # the session ends: its last held points let go by the clock, as the read lets go of a chunk's
    # at its end
    g.NOW = (live[-1][0] if live else 0) + 2
    g.RUN()
    g._LUA = lua  # (for a test that hands it more records)
    return g


WHAT = ["merchant", "gossip", "quest"]

def ids(rnd, quests, most):
    """Some distinct quests, as Harvest writes a list of them ("id,id"; None for none)."""
    pick = sorted(rnd.sample(quests, rnd.randint(0, most)))
    return ",".join(map(str, pick)) if pick else None


def record(rnd, mp, npc, obj, quests=range(1, 10)):
    """A random record of a kind the tasks read, as Harvest makes it (Model.lua's FIELDS)."""
    quests = list(quests)
    x, y = rnd.randint(0, 1000), rnd.randint(0, 1000)
    kind = rnd.choice(["unit", "unit", "dialog", "dialog", "vendor", "trainer", "handin", "offer", "offer", "loot", "vignette",
                       "kill", "corpse", "at", "done", "done", "log", "level", "skill"])
    if kind == "done":
        return {"kind": kind, "base": rnd.random() < 0.4, "add": ids(rnd, quests, 4), "drop": ids(rnd, quests, 1) if rnd.random() < 0.2 else None}
    if kind == "log":
        return {"kind": kind, "rows": [{"quest": q, "state": rnd.choice(["held", "ready", "ready", "failed"])}
                                       for q in sorted(rnd.sample(quests, rnd.randint(0, 3)))]}
    if kind == "level":
        return {"kind": kind, "level": rnd.randint(1, 12)}
    if kind == "skill":
        return {"kind": kind, "line": rnd.choice([182, 393]), "rank": rnd.randint(1, 3)}
    if kind == "unit":
        return {"kind": kind, "via": rnd.choice(["plate", "soft"]), "npc": npc, "level": 10, "class": "normal",
                "reaction": rnd.randint(1, 8), "map": mp, "x": x, "y": y, "dead": rnd.choice([True, False]),
                "attack": rnd.random() < 0.4}
    if kind == "dialog":
        src = rnd.choice(["npc", "npc", "object"])
        return {"kind": kind, "what": rnd.choice(WHAT), "src": src, "id": npc if src == "npc" else obj, "map": mp, "x": x, "y": y}
    if kind == "vendor":
        return {"kind": kind, "npc": npc, "map": mp, "x": x, "y": y, "hid": rnd.choice([None, 2]),
                "repair": rnd.choice([None, True, False]),
                "rows": [{"item": rnd.randint(1, 99), "price": 5, "stack": 1, "stock": rnd.choice([-1, -1, 0, 3]),
                          "usable": rnd.choice([True, False])} for _ in range(rnd.randint(0, 3))]}
    if kind == "trainer":
        return {"kind": kind, "npc": npc, "map": mp, "x": x, "y": y, "filtered": rnd.choice([True, False, False, None]),
                "hid": rnd.choice([None, None, 1]), "reaction": rnd.randint(4, 8),
                "rows": [dict({"spell": rnd.randint(1, 99), "cost": rnd.choice([0, 10]), "level": rnd.choice([0, 5]),
                               "state": rnd.choice(["available", "unavailable"])}, **({"rank": 35} if rnd.random() < 0.5 else {}))
                         for _ in range(rnd.randint(0, 3))]}
    if kind == "handin":
        src = rnd.choice(["npc", "object"])
        return {"kind": kind, "quest": rnd.choice(quests), "src": src, "id": npc if src == "npc" else obj}
    if kind == "offer":
        src = rnd.choice(["npc", "npc", "object"])
        return {"kind": kind, "src": src, "id": npc if src == "npc" else obj, "window": rnd.choice(["gossip", "greeting", "detail", "progress", "reward"]),
                "hid": rnd.choice([None, None, 1]),
                "rows": [{"quest": q, "state": rnd.choice(["offer", "offer", "active", "ready"])}
                         for q in sorted(rnd.sample(quests, rnd.randint(0, 3)))]}
    if kind == "loot":
        src = rnd.choice(["npc", "object"])
        return {"kind": kind, "window": rnd.choice(["open", "open", "herb", "mine"]) if src == "object" else "kill",
                "src": src, "id": npc if src == "npc" else obj,
                "group": 0, "map": mp, "x": x, "y": y, "copper": 3}
    if kind == "vignette":
        src = rnd.choice(["npc", "object"])
        return {"kind": kind, "vignette": rnd.randint(1, 50), "src": src, "id": npc if src == "npc" else obj,
                "type": 0, "map": mp, "x": x, "y": y}
    if kind == "kill":
        return {"kind": kind, "k": rnd.randint(1, 30), "npc": npc, "group": rnd.choice([0, 0, 2]), "map": mp, "x": x, "y": y}
    if kind == "corpse":
        return {"kind": kind, "k": rnd.randint(1, 30), "npc": npc, "result": rnd.choice(["lootable", "empty", "tagged", "unknown"]),
                "by": "read"}
    return {"kind": "at", "map": mp, "x": x, "y": y}


# a session header under which Places.lua places a creature by its plates and edges (its trusted:
# every plate kind, offscreen ones too, reaching 45 yd, schema 13 or later)
TRUSTED = {"kind": "session", "schema": 17, "time": 1, "start": "login", "nameplateShowFriendlyNpcs": "1",
           "nameplateShowEnemies": "1", "nameplateShowEnemyMinus": "1", "nameplateShowAll": "1",
           "nameplateShowOffscreen": "1", "nameplateMaxDistance": "45"}
# a creature's record undisturbed (Harvest's H.Disturbed, schema 19), the only kind that places it:
# out of a fight, the player off its threat list, untagged by others (a target alone is no disturbance:
# idle town creatures have one)
CALM = {"tap": False, "combat": False, "target": False, "threat": -1}


