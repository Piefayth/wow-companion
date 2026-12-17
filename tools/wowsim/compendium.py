"""Harvest, Checklist, and Compendium test runtimes on WoWSim's base VM."""
from __future__ import annotations

import json
import os
import random
from pathlib import Path
from typing import Any

import luagame
import work_budget
from wowsim.client import DEFAULT_ADDON_ROOT, REPO_ROOT, STYLE_FILES, load_addon_files, spawn_base_vm

HERE = str(Path(__file__).resolve().parents[1])
ROOT = str(REPO_ROOT)
CORE = str(DEFAULT_ADDON_ROOT / "WowCompanion")
ADDON = str(DEFAULT_ADDON_ROOT / "Harvest_Checklist")
COMPENDIUM_UI = str(DEFAULT_ADDON_ROOT / "WowCompanion_Compendium")
PROFESSIONS = str(DEFAULT_ADDON_ROOT / "Compendium_Professions")
GRID = str(DEFAULT_ADDON_ROOT / "Harvest_Checklist" / "Grid.lua")
MODEL = str(DEFAULT_ADDON_ROOT / "Harvest" / "Model.lua")
BACKGROUND = str(DEFAULT_ADDON_ROOT / "WowCompanion" / "Background.lua")

SCHEMA = luagame.runtime().execute(b"Harvest = {}\n" + Path(MODEL).read_bytes()).Schema.version

with open(os.path.join(ADDON, "Harvest_Checklist.toc"), encoding="utf-8") as _toc:
    FILES = [line.strip() for line in _toc if line.strip().endswith(".lua")]
with open(os.path.join(COMPENDIUM_UI, "WowCompanion_Compendium.toc"), encoding="utf-8") as _toc:
    UI_FILES = [line.strip() for line in _toc if line.strip().endswith(".lua")]
with open(os.path.join(PROFESSIONS, "Compendium_Professions.toc"), encoding="utf-8") as _toc:
    PROF_FILES = [line.strip() for line in _toc if line.strip().endswith(".lua")]

MAP, W, H = 7, 380.0, 260.0
SAMPLE, WEST = 1600 / 3 / 64, 0.2

WHAT = ["merchant", "gossip", "quest"]
TRUSTED = {
    "kind": "session", "schema": 17, "time": 1, "start": "login",
    "nameplateShowFriendlyNpcs": "1", "nameplateShowEnemies": "1",
    "nameplateShowEnemyMinus": "1", "nameplateShowAll": "1",
    "nameplateShowOffscreen": "1", "nameplateMaxDistance": "45",
}
CALM = {"tap": False, "combat": False, "target": False, "threat": -1}


def plain(v: Any) -> Any:
    """Lua value as Python: table as dict, or list when keys are 1..n."""
    if hasattr(v, "items") and not isinstance(v, (dict, str)):
        d = {k: plain(x) for k, x in v.items()}
        if all(isinstance(k, int) for k in d) and sorted(d) == list(range(1, len(d) + 1)):
            return [d[i] for i in range(1, len(d) + 1)]
        return d
    return v


def literal(v):
    if isinstance(v, dict):
        return "{" + ",".join(f"[{literal(k)}]={literal(x)}" for k, x in v.items()) + "}"
    return json.dumps(v, ensure_ascii=False)


def snapshot(value: Any) -> Any:
    """Lua value as Python: tables as dicts."""
    if hasattr(value, "items") and not isinstance(value, dict):
        return {k: snapshot(v) for k, v in value.items()}
    return value


def to_lua(lua: Any, v: Any) -> Any:
    if isinstance(v, dict):
        return lua.table_from({k: to_lua(lua, x) for k, x in v.items() if x is not None})
    if isinstance(v, list):
        return lua.table_from([to_lua(lua, x) for x in v])
    return v


def ids(rnd: random.Random, quests: Any, most: int) -> str | None:
    pick = sorted(rnd.sample(quests, rnd.randint(0, most)))
    return ",".join(map(str, pick)) if pick else None


def record(rnd: random.Random, mp: int, npc: int, obj: int, quests: Any = range(1, 10)) -> dict[str, Any]:
    quests = list(quests)
    x, y = rnd.randint(0, 1000), rnd.randint(0, 1000)
    kind = rnd.choice([
        "unit", "unit", "dialog", "dialog", "vendor", "trainer", "handin", "offer", "offer", "loot", "vignette",
        "kill", "corpse", "at", "done", "done", "log", "level", "skill",
    ])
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


# Lightweight headless stage for high-throughput Checklist/Terrain fold fuzzers
STAGE = r"""
local frames = {}
STAGE_TIME = 0
function CreateFrame()
	local f = { scripts = {}, shown = true }
	function f:SetScript(k, fn) self.scripts[k] = fn frames[self] = true end
	function f:RegisterEvent() end
	function f:UnregisterAllEvents() end
	function f:Show() self.shown = true end
	function f:Hide() self.shown = false end
	return f
end
function RUN(untilFrame)
	for _ = 1, 10000 do
		STAGE_TIME = STAGE_TIME + 0.01
		local any = false
		for f in pairs(frames) do
			local fn = f.scripts.OnUpdate
			if fn and f.shown then any = true fn(f, 0.01) end
		end
		if not any or (untilFrame and untilFrame()) then return end
	end
end
WC = { Problem = function(text) error(text, 0) end, Saved = function(_, global) _G[global] = _G[global] or {} end }
GetTime = function() return STAGE_TIME end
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
Harvest.Covered = function(cut, root) HARVEST_COVERED = {cut, root} end
Harvest.CharacterID = function() return HarvestCharacterDB and HarvestCharacterDB.id or "?" end
local headTime
function LIVE(rec, written)
	if rec.kind == "session" then headTime = rec.time end
	local line = Harvest.Model.Line(rec, rec.kind == "session" and 0 or GetServerTime() - (headTime or GetServerTime()))
	for _, fn in ipairs(takers) do fn(rec, written ~= false, line) end
end
GetBuildInfo = function() return "1.60.1", "71309", "Dec 1 2026", 16001 end
""" + luagame.ENCODING

CANON = r"""
local function canon(v, seen)
	local t = type(v)
	if t == "number" then return ("%.17g"):format(v) end
	if t == "string" then return ("%q"):format(v) end
	if t ~= "table" then return tostring(v) end
	if seen[v] then return "<again>" end
	seen[v] = true
	local parts, n, keys = {}, #v, 0
	local each = HarvestChecklist.Checkpoint and HarvestChecklist.Checkpoint.Each or pairs
	for _ in each(v) do keys = keys + 1 end
	if n > 0 and keys == n then
		for i = 1, n do parts[i] = canon(v[i], seen) end
	else
		for k, x in each(v) do parts[#parts + 1] = canon(k, seen) .. "=" .. canon(x, seen) end
	end
	seen[v] = nil
	table.sort(parts)
	return "{" .. table.concat(parts, ",") .. "}"
end
function CANON(v) return canon(v, {}) end
function FRAME()
	STAGE_TIME = STAGE_TIME + 0.01
	for f in pairs(FRAMES_) do
		local fn = f.scripts.OnUpdate
		if fn and f.shown then fn(f, 0.01) end
	end
end
"""


def install_stage(lua: Any, *, expose_frames: bool = False) -> None:
    """Install the headless fold stage and deterministic instruction clock."""
    src = STAGE.replace("local frames = {}", "local frames = {}\nFRAMES_ = frames") if expose_frames else STAGE
    lua.execute(src)
    work_budget.install_clock(lua)


def fold_world(journal: list[tuple[int, dict[str, Any]]], live: list[tuple[int, dict[str, Any]]], rnd: random.Random | None = None) -> Any:
    lua = luagame.runtime()
    g = lua.globals()
    lua.execute("Harvest = {}")
    M = lua.execute(Path(MODEL).read_text(encoding="utf-8"))
    install_stage(lua, expose_frames=True)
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
    lua.execute(Path(BACKGROUND).read_text(encoding="utf-8"))
    if rnd:
        lua.execute("WC.SLICE = 0.05")
    for name in ("Game.lua", "Grid.lua", "Sources.lua", "Records.lua", "Checkpoint.lua", "Checklist.lua", "Places.lua", "Creatures.lua"):
        lua.execute(Path(ADDON, name).read_text(encoding="utf-8"))
    lua.execute("BOOK_RULES = ...", lua.execute(Path(ADDON, "Book.lua").read_text(encoding="utf-8")))
    lua.execute("""BOOK = BOOK_RULES.Facts()
        HarvestChecklist.OnRecord(function(rec, time, character) BOOK_RULES.Add(BOOK, rec, time, character) end, BOOK_RULES.RECORD_KINDS)""")
    g.HarvestChecklist.Read()
    pending = list(live)
    if rnd:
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
    g.NOW = (live[-1][0] if live else 0) + 2
    g.RUN()
    g._LUA = lua
    return g


def collector() -> Any:
    """Harvest collector runtime on WoWSim's base VM."""
    lua = spawn_base_vm()
    lua.execute(r"""
        NOW, COMBAT, PX, PY = 10.0, false, 0.500, 0.500
        UNITS, SECRET, MAP = {}, {}, 1413
        function issecretvalue(v) return rawequal(v, SECRET) end
        GetServerTime = function() return 1000 + math.floor(NOW) end
        GetTime = function() return NOW end
        InCombatLockdown = function() return COMBAT end
        geterrorhandler = function() return error end
        UnitOnTaxi = function() return TAXI == true end
        UnitIsGhost = function() return GHOST == true end
        IsMounted = function() return MOUNTED == true end
        GetBuildInfo = function() return "1", "2" end
        UnitRace, UnitClass, UnitFactionGroup, GetLocale, UnitLevel = function() end, function() end, function() end, function() end, function() end
        GetInstanceInfo = function() return nil, "none" end
        C_GameRules = { GetForeverExperiencePreset = function() end, GetCurrentGameModeRecordID = function() end }
        C_CVar.GetCVar = function(name)
            if name == "nameplateMaxDistance" then return "45.000000" end
            if name == "nameplateShowEnemies" and HIDDEN then return "0" end
            return "1"
        end
        C_Secrets.HasSecretRestrictions = function() return SECRETS == true end
        C_RestrictedActions.IsAddOnRestrictionActive = function() return RESTRICTED == true end
        C_MapExplorationInfo.GetExploredAreaIDsAtPosition = function() return { 17 } end
        C_Map.GetBestMapForUnit = function() return MAP end
        C_Map.GetMapArtID = function() return MAP + 1 end
        C_Map.GetPlayerMapPosition = function() return { x = PX, y = PY } end
        C_NamePlate.GetNamePlateForUnit = function(u, includeForbidden)
            assert(includeForbidden == false)
            if UNITS[u].hidden then return nil end
            return { GetAlpha = function() return 1 end }
        end
        C_SpellBook.GetNumSpellBookSkillLines = function() return 1 end
        C_SpellBook.GetSpellBookSkillLineInfo = function() return { itemIndexOffset = 0, numSpellBookItems = 1 } end
        C_SpellBook.GetSpellBookItemInfo = function() return { itemType = 1, isPassive = false, spellID = 339 } end
        UnitPosition = function() return 1753.78555322, -4317.38351367, 0, 1 end
        UnitReaction = function() return 5 end
        CanMerchantRepair = function() return true end
        Enum.TooltipDataLineType = { QuestTitle = 1 }
        C_Spell.GetSpellInfo = function() return { minRange = 0, maxRange = 30 } end
        C_Spell.IsSpellHelpful = function() return false end
        C_Spell.IsSpellHarmful = function() return true end
        C_Spell.IsSpellInRange = function(_, u) return UNITS[u] and UNITS[u].inRange end
        CheckInteractDistance = function(u, i)
            if i == 3 and UNITS[u].hiddenRing then return SECRET end
            return UNITS[u] and UNITS[u].near and (UNITS[u].near % (2 ^ i) >= 2 ^ (i - 1)) or false
        end
        UnitGUID = function(u)
            if u == "player" then return "Player-1" end
            READS = (READS or 0) + 1
            if UNITS[u] and UNITS[u].forbidden then error("forbidden") end
            return UNITS[u] and UNITS[u].guid
        end
        UnitPlayerControlled = function(u) return UNITS[u] and UNITS[u].controlled end
        UnitIsDead = function(u) return UNITS[u] and UNITS[u].dead end
        UnitIsTapDenied = function(u) return UNITS[u] and UNITS[u].tap end
        UnitAffectingCombat = function(u) return UNITS[u] and UNITS[u].combat end
        UnitExists = function(u) return UNITS[u] ~= nil end
        UnitThreatSituation = function(_, u) return UNITS[u] and UNITS[u].threat end
        GetUnitSpeed = function(u) return UNITS[u] and UNITS[u].speed or 0, 7 end
        C_QuestLog.UnitIsRelatedToActiveQuest = function() return false end
        UnitClassification, UnitCanAttack, UnitSex, UnitIsPVP, UnitClassBase, UnitCreatureType =
            function() end, function() end, function() end, function() end, function() end, function() end
    """)
    load_addon_files(lua, tuple(
        f"Harvest/{f}.lua"
        for f in ("Model", "Core", "Journal", "Edges", "Units", "Soft", "Path", "Layers", "Kills", "Vendors", "Recipes", "Windows", "Travel", "Handins")
    ))
    lua.execute(r"""
        local H = Harvest
        function H.Drunk() end
        function H.FlightNode() end
        function H.Professions() end
        function H.HarvestRank() end
        local height = H.State("Height")
        function H.HeightBusy() return height.job ~= nil end
        function H.CancelHeight()
            if height.job then FIX() end
        end
        H.Hook("close", "Height", H.CancelHeight)
        function H.Height(done, rec, stationary)
            if not WAIT then return false, "unplaced" end
            local job = { stationary = stationary }
            assert(H.Write(rec, job))
            height.job = job
            function FIX(z, ze)
                height.job = nil
                done(z, ze, nil, job)
            end
            return true
        end
        LINES = {}
        H.On("test", function(rec, written, line)
            if written then LINES[#LINES + 1] = line end
        end)
        function STEP()
            PX = PX + 0.01
            local f = H.Frame("Path")
            f.scripts.OnUpdate(f, 0.5)
        end
        function POLL()
            local f = H.Frame("Edges.screen")
            f.scripts.OnUpdate(f, 0.2)
        end
        FIRE("ADDON_LOADED", "Harvest")
        FIRE("PLAYER_ENTERING_WORLD", true)
        FIRE("LOADING_SCREEN_DISABLED")
    """)
    return lua


# ---- Compendium UI stand-in overrides on spawn_base_vm() ----

GAME = r"""
BUILT, NOW, CLOCK, MOUSE = false, 0, 0, false
GetServerTime = function() return NOW end
debugprofilestop = function() CLOCK = CLOCK + 0.01 return CLOCK end
GetTime = function() if type(CLOCK) == "number" then return CLOCK / 1000 end return CLOCK() end
function RegisterStateDriver(frame, state, conditions)
	frame.drivers = frame.drivers or {}
	frame.drivers[state] = conditions
end
GetPhysicalScreenSize = function() return 1920, 1080 end
issecretvalue = nil
SLASH_CLEARTARGET1, SLASH_TARGET_EXACT1, SLASH_TARGET_MARKER1 = "/cleartarget", "/targetexact", "/tm"
C_AreaPoiInfo.GetAreaPOIInfo = function(map, id) return { name = "Point " .. id } end
UnitClass = function() return "Warrior", "WARRIOR", 1 end
UnitLevel = function() return 10 end
BreakUpLargeNumbers = nil
WowCompanion_Glyph = function(name) return "[" .. name .. "]" end
C_CVar.GetCVar = function(name) return name == "nameplateMaxDistance" and "45" or "1" end
C_Calendar.GetMonthInfo = function() return { month = 5, year = 2026, numDays = 31 } end
C_Calendar.GetNumDayEvents = function(offset, day) return (offset == 0 and day == 5) and 1 or 0 end
C_Calendar.GetDayEvent = function() return { eventID = 141, calendarType = "HOLIDAY", title = "Children's Week" } end
C_QuestLog.ReadyForTurnIn = function(q) return q % 3 == 0 end
C_QuestLog.IsOnQuest = function(q) return q % 3 == 1 end
C_QuestLog.RequestLoadQuestByID = function() QUEST_ASKS = (QUEST_ASKS or 0) + 1 end
C_QuestLog.GetQuestObjectives = function(q) if q == 3 then return { { text = "2/8 Wolves slain" }, { text = "Boars slain: 1/4" } } end end
TOOLTIP_UNIT_LEVEL = "Level %s"
C_TooltipInfo.GetHyperlink = function(link)
	local id = tonumber(tostring(link):match("^unit:Creature%-0%-0%-0%-0%-(%d+)"))
	if not id or id % 4 > 1 then return nil end
	if TIPS == "one" then return { lines = { { leftText = "Creature " .. id, type = 2 } } } end
	if TIPS == "empty" then return { lines = {} } end
	if TIPS == "bare" then return {} end
	return { lines = { { leftText = "Creature " .. id, type = 2 }, { leftText = id % 4 == 0 and ("Title " .. id) or "Level 5", type = 0 } } }
end
C_Texture.GetAtlasInfo = function() return { width = 32, height = 32 } end
C_GamePad.GetActiveDeviceID = function() return 0 end
C_GamePad.GetDeviceMappedState = function() return STICKS and { sticks = STICKS } end
C_GamePad.StickIndexToConfigName = function(i) return i == 0 and "Movement" or "Camera" end
local LAYER = { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256, minScale = 1, maxScale = 1 } }
C_Map.GetMapWorldSize = function(map) if map == MAP or map == CHILD then return MW, MH end return 0, 0 end
C_Map.GetMapInfo = function(map)
	if map == MAP then return { mapID = MAP, name = "Test Zone", mapType = 3, parentMapID = PARENT } end
	if map == CHILD then return { mapID = CHILD, name = "Test Child", mapType = 3, parentMapID = MAP } end
	if map == PARENT then return { mapID = PARENT, name = "Test Continent", mapType = 2, parentMapID = 0 } end
	if map == NEIGHBOUR then return { mapID = NEIGHBOUR, name = "Test Neighbour", mapType = 3, parentMapID = PARENT } end
end
C_Map.GetMapArtLayers = function(map) if map == MAP or map == CHILD or map == PARENT then return LAYER end end
C_Map.GetMapArtID = function(map) if map == MAP or map == CHILD then return 2169 end end
C_Map.GetPlayerMapPosition = function(map) if map == MAP then return { x = 0.4, y = 0.6 } end end
C_Map.GetBestMapForUnit = function() return MAP end
C_Map.GetMapInfoAtPosition = function(map, x)
	if map == PARENT then return C_Map.GetMapInfo(MAP) end
	if map == MAP then return C_Map.GetMapInfo(WEST and x < WEST and NEIGHBOUR or MAP) end
end
C_Map.GetMapChildrenInfo = function(map) if map == MAP then return { C_Map.GetMapInfo(CHILD) } end return {} end
C_Map.GetMapRectOnMap = function() return 0.2, 0.4, 0.2, 0.4 end
C_Map.GetWorldPosFromMapPos = function() return 0, { x = 0, y = 0 } end
C_Map.GetAreaInfo = function(area) return area == 14 and "Durotar" or nil end
C_AddOns.GetAddOnInfo = function(name) return name, nil, nil, false, "MISSING" end
local listeners = {}
local function listen(owner, message, fn)
	listeners[message] = listeners[message] or {}
	listeners[message][owner] = fn
end
WC = {
	House = { Pays = function(c, h) return math.floor(c * (h == "Neutral" and 0.85 or 0.95)) end },
	Saved = function(_, global) _G[global] = _G[global] or {} end,
	Mouse = function() return MOUSE end, ChatLink = function() return false end, Pointed = function() return nil end,
	IsFocused = function(page) return page:IsVisible() end,
	Has = function() return false end, Use = function() return {} end,
	Provide = function(cap, _, impl) PROVIDED[cap] = impl end,
	Safely = function(_, fn, ...) return fn(...) end,
	Module = function() return { On = listen } end,
	Send = function(message, ...) for _, fn in pairs(listeners[message] or {}) do fn(...) end end,
	MarkFocusable = function() end, RereadCursor = function() end,
	HoldCursor = function(f) f.held = true end,
	AimCursor = function(_, b) SELECT(b) end, MarkIgnored = function(f) f.ignored = true end,
	Perf = { Wrap = function(_, fn) return fn end },
	Say = function(text) SAID[#SAID + 1] = text end,
	Window = { Menu = function() end, Get = function() return WINDOW end, Built = function() return WINDOW end,
		AddTab = function(name, build) TABS[#TABS + 1] = { name = name, build = build } TAB = TAB or TABS[1] end },
	Pages = { Opens = function() end, CanOpen = function() return false end, Open = function() end, ShowTab = function() end },
	Companion = { LOG_KEEP = 300, window = function() return WINDOW end,
		AddTab = function(name, build) TABS[#TABS + 1] = { name = name, build = build } TAB = TAB or TABS[1] end },
	ScrollBar = { ROOM = 20, Build = function(parent) return CreateFrame("Frame", nil, parent) end },
}
TABS, SAID, PROVIDED = {}, {}, {}
UnitGUID = function(unit) return UNITGUIDS and UNITGUIDS[unit] end
function WC.Window.Views(p, names, pick)
	local views = { body = CreateFrame("Frame", nil, p), names = names, pick = pick }
	function views:Paint(i, dim) self.lit, self.dim = i, dim end
	return views
end
TABBUTTON = { scripts = {}, shown = true }
WC.Window.AimPage = function()
	local p = BOOKPAGE and BOOKPAGE.shown and BOOKPAGE or nil
	if not (p and p.pad) then return end
	SELECT(p.pad.first and p.pad.first() or TABBUTTON)
end
ITEM_QUALITY_COLORS = {}
C_Item.GetItemNameByID = function(id) return id % 2 == 0 and ("Ware " .. id) or nil end
C_Item.GetItemIconByID = function() return 1 end
C_Item.GetItemInfoInstant = function(id) return id, ({ "Consumable", "Trade Goods", "Weapon" })[id % 3 + 1] end
C_Spell.GetSpellName = function(id) return "Lesson " .. id end
C_Spell.GetSpellTexture = function() return 1 end
C_CreatureInfo.GetCreatureTypeInfo = function(id) return ({ [1] = { name = "Beast" }, [7] = { name = "Humanoid" }, [10] = { name = "Not specified" } })[id] end
C_CreatureInfo.GetClassInfo = function(id) return id == 1 and { className = "Warrior" } or nil end
C_TradeSkillUI.GetTradeSkillDisplayName = function(line) return ({ [165] = "Leatherworking", [356] = "Fishing", [185] = "Cooking" })[line] end
C_QuestLine.GetQuestLineInfo = function(q, map) if q == 5 then return { questLineName = "Line A" } end end
GetBuildInfo = function() return "1.60.1", "71309", "Dec 1 2026", 16001 end
C_CurrencyInfo.GetCurrencyInfo = function(id) if id == 5 then return { name = "Honor", iconFileID = 1 } end end
local headTime
Harvest = {
	ErrorText = function(id) return HarvestDB and HarvestDB.messages and HarvestDB.messages[id] end,
	OpenLines = function() return {} end,
	On = function(fn) HARVEST_ON = function(rec, written)
		if rec.kind == "session" then headTime = rec.time end
		return fn(rec, written ~= false, Harvest.Model.Line(rec, rec.kind == "session" and 0 or GetServerTime() - (headTime or GetServerTime())))
	end end,
	Chunks = function() return HarvestDB and HarvestDB.seq or 0, HarvestDB and HarvestDB.chunks, HarvestDB and HarvestDB.install, HarvestDB and HarvestDB.manifest end,
	Covered = function(cut, root) HARVEST_COVERED = {cut, root} end,
	CharacterID = function() return HarvestCharacterDB and HarvestCharacterDB.id or "?" end,
}
CURSOR = nil
function SELECT(b)
	if CURSOR == b then return end
	local was = CURSOR
	CURSOR = b
	if was and was.scripts.OnLeave then was.scripts.OnLeave(was) end
	if b and b.scripts.OnEnter then b.scripts.OnEnter(b) end
end
""" + luagame.focus_lua()

SECRETS = r"""
local SECRET = {}
local function throw() error("a secret value used", 2) end
for _, k in ipairs({ "__index", "__newindex", "__call", "__concat", "__eq", "__lt", "__le", "__len", "__unm",
	"__add", "__sub", "__mul", "__div", "__mod", "__pow", "__tostring" }) do SECRET[k] = throw end
local KIND = setmetatable({}, { __mode = "k" })
local rawtype = type
issecretvalue = function(v) return rawtype(v) == "table" and getmetatable(v) == SECRET end
SECRET_MT = SECRET
type = function(v)
	local t = rawtype(v)
	if t == "table" and getmetatable(v) == SECRET then return KIND[v] end
	return t
end
local function hide(v)
	if rawtype(v) == "table" then
		local t = {}
		for k, x in pairs(v) do t[k] = hide(x) end
		return t
	end
	if v == nil then return nil end
	SECRET_MADE = true
	local s = setmetatable({}, SECRET)
	KIND[s] = rawtype(v)
	return s
end
HIDDEN = hide
local function wrap(name, fn)
	return function(...)
		if not HIDE[name] then return fn(...) end
		local r = { fn(...) }
		local n = table.maxn(r)
		for i = 1, n do r[i] = hide(r[i]) end
		return unpack(r, 1, n)
	end
end
for _, ns in ipairs({ "C_Map", "C_Item", "C_QuestLog", "C_Spell", "C_CurrencyInfo", "C_TooltipInfo",
	"C_CVar", "C_Texture", "C_GamePad", "C_TaxiMap", "C_AreaPoiInfo" }) do
	for k, fn in pairs(_G[ns]) do
		if type(fn) == "function" then _G[ns][k] = wrap(ns .. "." .. k, fn) end
	end
end
for _, k in ipairs({ "UnitClass", "UnitFactionGroup", "GetPlayerFacing" }) do _G[k] = wrap(k, _G[k]) end
"""

HIDEABLE = [
    "C_TooltipInfo.GetHyperlink", "C_Item.GetItemInfo", "C_Item.GetItemNameByID", "C_Item.GetItemQualityByID", "C_Item.GetItemIconByID",
    "C_Item.GetItemInfoInstant", "C_QuestLog.GetTitleForQuestID", "C_QuestLog.IsQuestFlaggedCompleted",
    "C_QuestLog.ReadyForTurnIn", "C_QuestLog.IsOnQuest", "C_Spell.GetSpellName", "C_Spell.GetSpellTexture",
    "C_Map.GetPlayerMapPosition", "C_Map.GetMapInfoAtPosition",
    "C_Map.GetMapRectOnMap", "C_Map.GetWorldPosFromMapPos", "C_Map.GetMapChildrenInfo",
    "C_Map.GetMapHighlightInfoAtPosition", "C_Map.GetMapArtLayerTextures", "C_Map.GetMapArtID",
    "C_CVar.GetCVar", "C_Texture.GetAtlasInfo", "C_TaxiMap.GetTaxiNodesForMap", "C_AreaPoiInfo.GetAreaPOIInfo",
    "C_GamePad.GetDeviceMappedState", "UnitClass", "UnitFactionGroup", "GetPlayerFacing",
]
TIP_SHAPES = ["whole", "one", "empty", "bare"]

BUILD = r"""
BOOKPAGE = CreateFrame("Frame", nil, WELL)
BOOKPAGE.shown = false
BOOKPAGE.host = { head = CreateFrame("Frame", nil, BOOKPAGE) }
SHOWN[#SHOWN + 1] = TABS[1].name
TABS[1].build(BOOKPAGE)
function BOOK_VERB(page, name)
	for _, entry in ipairs(page.pad.menu() or {}) do if entry[1] == name then return entry[2] end end
end
BUILT = true
"""


def journal(lua: Any, M: Any, rnd: random.Random) -> tuple[list[str], int]:
    quests, npcs = list(range(1, 10)), list(range(1, 9)) + [50]
    chars = {c: {"class": rnd.choice([1, 11]), "race": rnd.choice([1, 2, 95]), "faction": rnd.choice(["Alliance", "Horde"])}
             for c in ("c1", "c2")}
    chunks, t = [], 1000
    for _ in range(rnd.randint(1, 4)):
        c = rnd.choice(["c1", "c1", "c2"])
        head = dict(chars[c], kind="session", time=t, schema=7, character=c, level=rnd.randint(1, 12),
                    nameplateMaxDistance="45", nameplateShowFriendlyNpcs="1", nameplateShowEnemies="1", nameplateShowEnemyMinus="1", nameplateShowAll="1")
        lines = [M.Line(to_lua(lua, head), 0)]
        for i in range(rnd.randint(5, 40)):
            r = record(rnd, MAP, rnd.choice(npcs), rnd.choice(range(101, 105)), quests)
            if r["kind"] == "done" and i == 0:
                r["base"] = True
            lines.append(M.Line(to_lua(lua, r), 1 + i))
        chunks.append("\n".join(lines))
        t += 1000
    return chunks, t


def planted(lua: Any, M: Any) -> tuple[list[str], int]:
    head = {"kind": "session", "install": "A", "time": 1000, "schema": SCHEMA, "character": "c1", "class": 1, "race": 2, "faction": "Horde",
            "level": 10, "events": {}, "nameplateMaxDistance": "45", "nameplateShowFriendlyNpcs": "1", "nameplateShowEnemies": "1",
            "nameplateShowEnemyMinus": "1", "nameplateShowAll": "1", "nameplateShowOffscreen": "1"}

    def sighted(n: int, x: int, y: int, reaction: int = 5, attack: bool = False) -> dict[str, Any]:
        return dict(CALM, kind="unit", via="plate", npc=n, level=5, **{"class": "normal"}, reaction=reaction, map=MAP, x=x, y=y, attack=attack)

    recs = [
        {"kind": "dialog", "what": "gossip", "src": "npc", "id": 1, "map": MAP, "x": 300, "y": 300},
        {"kind": "dialog", "what": "gossip", "src": "npc", "id": 2, "map": MAP, "x": 700, "y": 300},
        {"kind": "dialog", "what": "banker", "src": "npc", "id": 2, "map": MAP, "x": 700, "y": 300},
        dict(sighted(3, 300, 700), ctype=7, uclass=1, pvp=True), dict(sighted(4, 700, 700), ctype=99, uclass=99),
        dict(sighted(6, 150, 500, reaction=2, attack=True), ctype=10),
        dict(CALM, kind="edge", edge="in", npc=4, life=40, near=9, dead=False, loading=False, map=MAP, x=700, y=700, ms=0),
        *(dict(kind="at", map=MAP, x=x, y=y, sample=i, eligible=True, complete=True, loading=False,
               **{k: v for k, v in head.items() if k.startswith("nameplate")}, rows=[dict(CALM, npc=4, life=40, near=9, dead=False, mine=False)])
          for i, (x, y) in enumerate(((700, 700), (701, 700), (700, 701)), 1)),
        {"kind": "offer", "src": "npc", "id": 1, "window": "gossip", "rows": []},
        {"kind": "done", "base": True, "add": "1"},
        {"kind": "log", "rows": [{"quest": 3, "state": "ready"}]},
        {"kind": "offer", "src": "npc", "id": 2, "window": "gossip", "rows": [{"quest": 5, "state": "offer", "frequency": 1, "repeatable": True, "trivial": True}]},
        {"kind": "handin", "src": "npc", "id": 2, "quest": 1, "items": {104: 3}, "rewards": {105: 1}, "choices": {106: 1, 107: 2},
         "currencies": {5: 2}, "coin": 150, "xp": 900, "spells": "900", "skill": 5},
        {"kind": "turnin", "quest": 1, "xp": 950, "coin": 160},
        dict(CALM, kind="unit", via="target", npc=3, level=5, **{"class": "normal"}, reaction=5, map=MAP, x=300, y=700, related=True, quests="3"),
        {"kind": "progress", "quest": 3, "objective": 1, "have": 2, "need": 8, "map": MAP, "x": 310, "y": 690},
        {"kind": "progress", "quest": 3, "objective": 2, "have": 1, "need": 4, "map": MAP, "x": 600, "y": 200},
        {"kind": "questmap", "map": MAP, "rows": [{"quest": 3, "x": 320, "y": 680, "type": 0}]},
        {"kind": "questline", "map": MAP, "rows": [{"quest": 5, "line": 77, "x": 700, "y": 300}, {"quest": 6, "line": 88, "x": 710, "y": 300}]},
        {"kind": "offer", "src": "npc", "id": 2, "window": "quest", "rows": [{"quest": 3, "state": "ready"}]},
        {"kind": "unit", "via": "plate", "npc": 50, "level": 5, "class": "normal", "reaction": 5, "map": MAP, "x": 500, "y": 500},
        {"kind": "events", "events": {141: 235469}},
        {"kind": "dialog", "what": "gossip", "src": "npc", "id": 60, "map": MAP, "x": 560, "y": 440},
        {"kind": "dialog", "what": "open", "src": "object", "id": 61, "map": MAP, "x": 562, "y": 440},
        {"kind": "events", "events": {}},
        {"kind": "at", "map": MAP, "x": 560, "y": 441},
        {"kind": "at", "map": MAP, "x": 500, "y": 500},
        {"kind": "loot", "window": "mine", "src": "object", "id": 31, "map": MAP, "x": 480, "y": 460, "items": {104: 2}},
        {"kind": "dialog", "what": "merchant", "src": "npc", "id": 8, "map": MAP, "x": 520, "y": 520},
        {"kind": "vendor", "npc": 8, "map": MAP, "x": 520, "y": 520, "reaction": 5,
         "rows": [dict({"item": 200 + i, "price": 5 + i, "stack": 5 if i == 0 else 1, "stock": -1, "usable": True},
                       **({"purchasable": False, "queststart": True} if i == 1 else {})) for i in range(30)]},
        {"kind": "life", "life": 1, "npc": 7, "guid": "Creature-0-1-1-1-7-000000000A"},
        {"kind": "life", "life": 3, "npc": 7, "guid": "Creature-0-1-1-1-7-000000000C"},
        {"kind": "life", "life": 2, "npc": 7, "guid": "Creature-0-1-1-1-7-000000000B"},
        sighted(7, 250, 300, reaction=2, attack=True),
        {"kind": "trainer", "npc": 9, "map": 77, "x": 500, "y": 500, "filtered": True, "reaction": 5, "type": 2,
         "rows": [{"spell": 7731, "cost": 10, "level": 5, "state": "available"}]},
        {"kind": "trainer", "npc": 15, "map": MAP, "x": 660, "y": 660, "reaction": 5, "type": 2,
         "rows": [{"spell": 7620, "cost": 10, "level": 5, "state": "available"}]},
        {"kind": "trainer", "npc": 16, "map": MAP, "x": 680, "y": 680, "reaction": 5, "type": 0,
         "rows": [{"spell": 818, "cost": 10, "level": 5, "state": "available"}]},
        {"kind": "trainer", "npc": 14, "map": MAP, "x": 640, "y": 640, "reaction": 5,
         "rows": [{"spell": 901, "cost": 10, "level": 5, "state": "available"}]},
        sighted(12, 450, 450),
        {"kind": "dialog", "what": "gossip", "src": "npc", "id": 13, "map": MAP, "x": 150, "y": 850},
        {"kind": "dialog", "what": "gossip", "src": "npc", "id": 13, "map": MAP, "x": 850, "y": 150},
    ] + [
        dict(CALM, kind="edge", edge="near", npc=7, life=life, near=15, speed=2 if life in (1, 2) else 0,
             dead=False, loading=False, map=MAP, x=x, y=y, ms=0)
        for life, x, y in ((1, 200, 200), (2, 200, 400), (1, 300, 200), (2, 300, 400), (3, 700, 300))
    ]
    lines = [M.Line(to_lua(lua, head), 0)] + [M.Line(to_lua(lua, r), 1 + i) for i, r in enumerate(recs)]
    return ["\n".join(lines)], 1000 + len(recs) + 10


BOOK_LOOT = r"""
local function model(id, times)
	local body = { kind = "drop", label = "Drops", times = times, coin = 18, worth = 78 + id, missing = 1, drops = {
		{ id = 101, n = math.floor(times * 0.44), each = 12, basis = "vendor" }, { id = 102, n = 1 } } }
	local skin = { kind = "skin", label = "Skinning", times = times - 1, coin = 0, worth = 62, missing = 0,
		drops = { { id = 103, n = times - 2, each = 3, basis = "vendor" } } }
	return { id = id, corpses = times, missing = 1, worth = body.worth + skin.worth, included = { skin }, sections = { body, skin } }
end
time = function() return NOW or 0 end
local function run(key, n, c, items) return { key = key, n = n, c = c, i = items } end
local haul = {
	session = { at = (NOW or 0) - 3600, k = 12, runs = { run("kill", 12, 380, { [101] = { n = 9, q = 31 }, [103] = { n = 4, q = 40 } }),
		run("gather", 3, 0, { [104] = { n = 3, q = 6 } }), run("fish", 0, 0, {}), run("open", 0, 0, {}) } },
	all = { k = 90, runs = { run("kill", 90, 2400, { [101] = { n = 40, q = 120 }, [102] = { n = 1, q = 1 } }),
		run("gather", 14, 0, { [104] = { n = 14, q = 30 } }), run("fish", 5, 0, { [105] = { n = 5, q = 5 } }), run("open", 1, 40, {}) } } }
WC.LootData = { LootSamples = function(item, npc)
	local samples = {}
	if npc then
		for i, section in ipairs(model(npc, 87).sections) do
			for _, d in ipairs(section.drops) do
				if not item or d.id == item then
					samples[#samples + 1] = { type = i == 1 and "drop" or "skin", npc = npc, item = d.id,
						drops = d.n, of = section.times, denominator = "windows" }
				end
			end
		end
	end
	return samples
end, Mob = function(id) return model(id, 87) end,
	FishAreas = function(map) if map == MAP then return { [14] = 3, [99] = 1 } end return {} end,
	Corpses = function() return { times = 87, items = { [101] = { n = math.floor(87 * 0.44), q = 40 }, [102] = { n = 1, q = 1 } } } end,
	GroupMob = function(id) if id % 2 == 0 then return model(id, 12) end end,
	Drops = function(items, per)
		local out, total, missing = {}, nil, 0
		for id, r in pairs(items) do
			local value = id ~= 102 and 7 * id * r.q / per or nil
			if value then total = (total or 0) + value else missing = missing + r.q end
			out[#out + 1] = { id = id, n = r.n, q = r.q, worth = value, basis = "vendor", each = value }
		end
		table.sort(out, function(a, b) return a.id < b.id end)
		return out, total, missing
	end,
	Haul = function(scope) return haul[scope] end,
	HaulHere = function(map) return run("here", 7, 20, { [101] = { n = 4, q = 9 }, [102] = { n = 1, q = 1 }, [103] = { n = 2, q = 2 },
		[104] = { n = 1, q = 1 }, [105] = { n = 1, q = 1 }, [106] = { n = 1, q = 1 }, [107] = { n = 1, q = 3 } }) end,
	Node = function(id) return { kind = "mine", n = 6, c = 0, i = { [104] = { n = 5, q = 9 } } } end }
local function reads(id)
	local out = {}
	for i = 1, 30 do
		if i ~= 12 then out[#out + 1] = { taken = (NOW or 0) - (31 - i) * 16 * 3600, low = i % 7 == 0 and 0 or 18000 + i * 300 + id, gone = i % 3 } end
	end
	return out
end
WC.Market = { LISTING = "([^,;]+),([^,;]+),([^,;]+)[^;]*", Home = function() return "Horde" end, Neutral = function() return "Neutral" end,
	Latest = function(h) return { taken = (NOW or 0) - 2400, items = { [101] = "20,370000,3;12,220000,4", [104] = "5,5000,2" } } end,
	Series = function(h, id) if h == "Horde" and (id == 101 or id == 104) then return reads(id) end return {} end,
	Evidence = function(h, id) if id == 101 then return { perDay = 60 } end end,
	Archived = function() return {} end,
	HasItem = function(_, id) return id == 101 or id == 104 or id == 105 end,
	ItemIDs = function(items) local ids={} for id in pairs(items) do ids[#ids+1]=id end return ids end,
	Items = function() return { 101, 104, 105 } end }
C_Item.GetItemCount = function(id, bank) return id == 101 and (bank and 15 or 12) or id == 104 and 1 or 0 end
GetInventoryItemID = function(unit, slot) return unit == "player" and (slot == 1 and 101 or slot == 32 and 104) or nil end
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 5
C_Container.ContainerIDToInventoryID = function(bag) return 30 + bag end
C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 1 or 0 end
C_Container.GetContainerItemID = function() return 101 end
"""

CLAIMS = r"""
CompendiumEGLink = { npc = {}, object = {}, quest = {}, vendor = {}, trainer = {}, loot = {}, lootOf = {}, flight = {}, route = {}, item = {}, also = {},
	builds = { "1.60.1.71139" }, repo = "JIVESCORP/eg-link-output-wowf", commit = "c0ffee", product = "wowf",
	credit = "Data from Efficient Games (https://efficient.games), licensed under CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/)." }
local m = MAP
CompendiumEGLink.npc[900] = "Claimed Vendor\tGeneral Goods\tH\t30\t30\t0\tHumanoid\tblackMarketAuctioneer;merchant;trainer\t" .. m .. ",550,560\t\t\t1\t2\t1\t3\t\tH5"
CompendiumEGLink.vendor[900] = "i159,5,1,7,30/27/25//,i2589x2+c5x10+c6x3+i77x1\t1\t3"
WowCompanionItems.data = "\n159\tClaimed Cloth\t\t\t0\n200\tWare 200\t\t\t0\n2589\tClaimed Clam Bag\t\t\t0\n2934\tWolf Pelt\t\t\t0\n"
CompendiumEGLink.item[200] = "8\t"
CompendiumEGLink.npc[3] = "Seen Three\t\t\t5\t5\t0\tBeast\t\t\t\t\t\t\t1\t1\t\t"
CompendiumEGLink.npc[4] = "Seen Four\t\t\t5\t5\t0\tBeast\t\t\t\t\t\t\t1\t1\t\t"
CompendiumEGLink.trainer[900] = "2153,0,165,15,/50///;2094,34,40,1,////\t1\t3"
CompendiumEGLink.npc[901] = "Claimed Wolf\t\t\t10\t12\t1\tBeast\t\t\t\t\t\t\t1\t2\t" .. m .. ",400,400;" .. m .. ",420,410\tH2"
CompendiumEGLink.npc[8] = "Seen Vendor\t\tH\t30\t30\t0\tHumanoid\tmerchant;binder\t" .. m .. ",520,520\t\t\t1\t\t1\t4\t\tH5"
CompendiumEGLink.vendor[8] = "WARES\t1\t4"
CompendiumEGLink.npc[907] = "Glimpsed Vendor\t\tH\t30\t30\t0\tHumanoid\tmerchant\t" .. m .. ",600,600\t\t\t1\t\t1\t4\t\tH5"
CompendiumEGLink.quest[777] = "Claimed Errand\t12\t9\t14\t778\t2;95\tmonster,901,3;item,159,2\t250\t1450\t2589,1\t\tH\t1\tn900\tn8\t"
local many = { "777", "778@14" }
for q = 1000, 1299 do many[#many + 1] = tostring(q) end
CompendiumEGLink.zoneQuests = { [m] = table.concat(many, ";") }
CompendiumEGLink.quest[778] = "Claimed Errand Two\t13\t9\t\t\t95\t\t\t\t\t\tA\t1\t\t\t777"
CompendiumEGLink.also[777] = "3\t2\t1\t1000"
CompendiumEGLink.item[159] = "900\tnpc:901;npc:901|group;npc:901|quest;object:903;object:904;item:2589;fishing:" .. m .. ";fishing:" .. m .. "|luremaster:2"
CompendiumEGLink.loot["npc:901|group"] = "3,0,0,3\t159,1,1\t1\t2"
CompendiumEGLink.loot["npc:901"] = "12,2,1,5\t159,2,6\t1\t2"
CompendiumEGLink.object[903] = "Claimed Clam\t3\t\t" .. m .. ",450,450\t\t\t1\t2"
CompendiumEGLink.loot["object:903"] = "0,0,0,7\t159,1,1\t1\t2"
CompendiumEGLink.loot["object:904"] = "0,0,0,3\t159,3,4,1\t1\t2"
CompendiumEGLink.loot["item:2589"] = "0,0,0,4\t159,4,1\t1\t2"
CompendiumEGLink.loot["fishing:" .. m] = "0,0,0,6\t159,2,2\t1\t2"
CompendiumEGLink.loot["fishing:" .. m .. "|luremaster:2"] = "0,0,0,3\t159,1,1\t1\t2"
CompendiumEGLink.loot["npc:901|quest"] = "20,0,0,20\t159,8,8;2934,5,5;3000,2,2,0,1\t1\t2"
CompendiumEGLink.lootQuest = { ["npc:901|quest"] = "777:6,1,1,4:159,3,3/778:14,0,0,16:159,5,5" }
CompendiumEGLink.lootOf["npc:901"] = ";|group;|quest"
CompendiumEGLink.lootOf["object:903"] = ""
CompendiumEGLink.lootOf["object:904"] = ""
CompendiumEGLink.lootOf["item:2589"] = ""
CompendiumEGLink.flight[900] = "5"
CompendiumEGLink.flight[8] = "6"
CompendiumEGLink.route[5] = "6,100////,95,5-6,1,2"
CompendiumDropTables = { mob = {}, item = {}, repo = "valcheffnet/DropTables", commit = "c0ffee", built = 0, submissions = 1,
	imports = { { id = "blackthornes-mit", name = "A beta harvest", licence = "MIT" } },
	credit = "Forever Drop Tables contributors, https://github.com/valcheffnet/DropTables; CC BY-SA 4.0" }
CompendiumDropTables.mob[901] = "10\t12\t10,9,8,50,6,7,6,6,40,5\t159,3,6\t\t\t" .. m .. ",1260,10\t" .. m .. ",10\t2,10\t159,2,4"
CompendiumDropTables.mob[902] = "5\t6\t4,4,4,0,0,4,4,4,0,0\t159,1,1\t2\t2934,2,2\t" .. m .. ",1275,4\t" .. m .. ",4\t0,4\t159,1,1"
CompendiumDropTables.item[159] = "901;902\t"
CompendiumDropTables.item[2934] = "\t902"
"""

BOOT = r"""
C = HarvestChecklist
S, K, X = C.BookStore, C.Checkpoint, C.BookIndex
function untilDone(done)
	for i = 1, 20000 do
		if done() then return i - 1 end
		TICK(1 / 60, true)
	end
	error("background did not settle")
end
function finish()
	untilDone(function() return C.LoadLog.read.ended end)
	assert(not C.LoadLog.read.error and not C.LoadLog.jobError)
end
function same(a, b, path)
	if type(a) ~= "table" or type(b) ~= "table" then
		assert(a == b or a ~= a and b ~= b, path .. " differs: " .. tostring(a) .. " / " .. tostring(b))
		return
	end
	for k, v in K.Each(a) do same(v, b[k], path .. "." .. k) end
	for k in K.Keys(b) do assert(a[k] ~= nil, path .. " extra field " .. k) end
end
function unpackFold(saved)
	local head = K.Decode("head", saved.cut, saved.head)
	local out = { scope = head.scope }
	for name, fields in pairs(head.fields) do
		local root = head.scalars[name]
		out[name] = root
		for field in pairs(fields) do
			local address = name .. "." .. field
			root[field] = K.UnpackDir(address, saved.blocks[address], saved.cut)
		end
	end
	return out
end
function compare(saved)
	local a, b = unpackFold(saved), unpackFold(HarvestChecklistDB.checkpoint)
	same(a, b, "checkpoint")
	same(a.book, S.book, "book")
	same(a.index, X.personal, "index")
	same(a.places, C.Facts(), "places")
	for k, v in pairs(a.ground) do same(v, C.journal[k], k) end
	for _, set in ipairs({ b.book.npcs, b.book.objects }) do
		for id, e in pairs(set) do assert(not e.claims and not e.unseen, id) end
	end
end
"""

OPEN = r"""
C = HarvestChecklist
W = WowCompanionCompendium
S, X, P, U = C.BookStore, C.BookIndex, C.BookPlaces, W.BookUI
BOOKPAGE:Show()
U.shift:SetSize(968, 612)
W.BookPreview.frame():SetSize(600, 500)
W.BookList.scrollFrame():SetSize(320, 500)
function size(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
function tick() TICK(1 / 60, true) end
"""


def reindex(lua: Any, name: str) -> None:
    from data.compendium_index import project

    pack = lua.globals()[name]
    rows = {k: dict(pack[k].items()) for k in ("npc", "object", "quest", "mob", "item", "vendor", "trainer", "loot") if pack[k]}
    pack.index = lua.table_from(project(name, rows), recursive=True)
    if name == "CompendiumEGLink":
        from data.eglink_pack import reverse_index

        rev = {k: list(pack[k].items()) if pack[k] else [] for k in ("quest", "flight", "encounter", "instance", "roll")}
        pack.reverse = lua.table_from(reverse_index(rev), recursive=True)


def setup(
    seed: int,
    plant: bool = False,
    claims: bool = False,
    chunks: list[str] | None = None,
    packs: bool = False,
    closed: int = 0,
    headless: bool = False,
    before_load: str = "",
    addon_root: Path = DEFAULT_ADDON_ROOT,
) -> tuple[Any, list[str]]:
    """Compendium UI runtime on WoWSim's base VM."""
    rnd = random.Random(seed)
    lua = spawn_base_vm()
    g = lua.globals()
    g.MAP, g.CHILD, g.PARENT, g.NEIGHBOUR, g.MW, g.MH = MAP, 9, 1, 77, W, H
    g.SEED = rnd.randrange(1 << 30)
    lua.execute(GAME)
    if before_load:
        lua.execute(before_load)
    hidden: list[str] = []
    if not plant and rnd.random() < 0.5:
        hidden = HIDEABLE if rnd.random() < 0.25 else [n for n in HIDEABLE if rnd.random() < 0.4]
    g.HIDE = lua.table_from({n: True for n in hidden})
    g.TIPS = "whole" if plant else rnd.choice(TIP_SHAPES)
    lua.execute(SECRETS)
    lua.execute("WC.AfterCombat = WC.AfterCombat or function(fn) fn() end")
    luagame.gate(lua)
    luagame.engine(lua, "ChildFrame", "ObjectiveName")
    load_addon_files(lua, ("WowCompanion/Background.lua",), addon_root=addon_root)
    lua.execute("WC.Problem = WC.Problem or function(text) error(text, 0) end")
    load_addon_files(
        lua,
        ("WowCompanion/ItemNames.lua", *STYLE_FILES, "WowCompanion/Motion.lua", "WowCompanion/LiveValue.lua"),
        addon_root=addon_root,
    )
    luagame.rows(lua)
    lua.execute('STYLE_MONEY = WC.Style.Money WC.Style.Money = function(c) return math.floor(c + 0.5) .. "c" end')
    load_addon_files(
        lua,
        ("WowCompanion/Nav.lua", "WowCompanion/Chart.lua", "WowCompanion/Aim.lua", "WowCompanion/Pages.lua"),
        addon_root=addon_root,
    )
    M = lua.execute((addon_root / "Harvest" / "Model.lua").read_text(encoding="utf-8"), name="@Model.lua")
    if plant:
        chunks, now = planted(lua, M)
        g.WEST = WEST
        lua.execute(r"""WALK = {
            HasGround = function() return true end,
            Ground = function(inst, x, y)
                local C, T = 64, HarvestChecklist.Grid.TILE
                return string.rep("\1", C * C), x - T / 2, y - T / 2, T / C, C, string.rep("\0", C * C)
            end,
            Reach = function() return { got = {}, Step = function() return true end } end }""")
    elif chunks is None:
        chunks, now = journal(lua, M, rnd)
    else:
        now = 1000 + 10 * sum(len(c) for c in chunks)
    if closed:
        chunks = list(chunks) + [chunks[0].split("\n")[0]] * closed
    g.NOW = now
    g.HarvestDB = lua.table_from({"on": True, "seq": len(chunks), "chunks": lua.table_from({i + 1: c for i, c in enumerate(chunks)})})
    g.HarvestCharacterDB = lua.table_from({"id": "c1"})
    g.WCPins = lua.table()
    lua.execute(BOOK_LOOT)
    if claims:
        load_addon_files(lua, ("WowCompanion_Items/Items.lua",), addon_root=addon_root)
        lua.execute(CLAIMS)
    for pack in ("Compendium_EGLink", "Compendium_DropTables") if packs else ():
        with open(addon_root / pack / (pack + ".toc"), encoding="utf-8") as toc:
            pack_files = [f"{pack}/{line.strip()}" for line in toc if line.strip().endswith(".lua")]
        load_addon_files(lua, pack_files, addon_root=addon_root)
    run = lua.eval("function(text, name) return assert(loadstring(text, '@' .. name))() end")
    prof_dir = addon_root / "Compendium_Professions"
    checklist_dir = addon_root / "Harvest_Checklist"
    compendium_dir = addon_root / "WowCompanion_Compendium"
    for name in PROF_FILES:
        run((prof_dir / name).read_text(encoding="utf-8"), name)
    for name in FILES:
        if name == "Grid.lua":
            lua.execute("HarvestChecklist = HarvestChecklist or {}")
        run((checklist_dir / name).read_text(encoding="utf-8"), name)
    lua.execute("if WALK then for k, v in pairs(WALK) do HarvestChecklist.Sources[k] = v end end")
    if not headless:
        for name in UI_FILES:
            run((compendium_dir / name).read_text(encoding="utf-8"), name)
        lua.execute(BUILD)
    if claims:
        for name in ("CompendiumEGLink", "CompendiumDropTables"):
            reindex(lua, name)
    return lua, hidden


def inputs(seed: int, plant: bool = False) -> list[str]:
    lua, _ = setup(seed, plant=plant)
    db = lua.globals().HarvestDB
    return [db.chunks[i + 1] for i in range(db.seq)]


def world(
    seed: int,
    chunks: list[str],
    saved: Any = None,
    manifest: Any = None,
    start: bool = True,
    addon_root: Path = DEFAULT_ADDON_ROOT,
) -> Any:
    lua, _ = setup(seed, chunks=chunks, claims=True, addon_root=addon_root)
    lua.execute(BOOT)
    g = lua.globals()
    g.HarvestDB.install = "A"
    if saved:
        g.HarvestChecklistDB = lua.table_from(saved, recursive=True)
    if manifest:
        g.HarvestDB.manifest = lua.table_from(manifest, recursive=True)
    if start:
        lua.execute("C.Read() finish()")
    return lua


def spatial_fixture(lua: Any) -> None:
    import places_pack as pp

    lua.globals().PACK_MAP = lua.table_from(dict(nx=250, ny=250, exposure="", protocol="none"))
    lua.globals().ENTRY = lambda pins, i, j: "\t".join((
        f"1,1,0,calm,{int(bool(pins))},0", pins, "", "", pp.spans({(i, j): 1}), "",
    ))


def bookmap() -> Any:
    lua, _ = setup(20261211, plant=True)
    spatial_fixture(lua)
    lua.execute(r"""
local C = HarvestChecklist
local Store = C.BookStore
C.Map = function() return { w = 1000, h = 1000, cols = 50, rows = 50 } end
C.Game.ArtLayers = function()
	if not FAIL_FRAME then return { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 } } end
end
C.BookFormat.player = function() end
C.BookFormat.entryAtlas = function() return "atlas" end
local prepare = Store.prepare
PREPARE_CALLS = 0
Store.prepare = function(p) PREPARE_CALLS = PREPARE_CALLS + 1 return prepare(p) end
function RESOLVE(e, map)
	Store.sliceEnd = math.huge
	for i = 1, 8 do
		local p, pending, stale = Store.placeOf(e, map)
		if not (pending or stale) then return p end
		Store.solve()
		Store.resolve()
	end
	error("position failed to settle")
end
function Store.runAllJobs()
	local ran = 0
	Store.sliceEnd = math.huge
	while next(Store.jobs) do if Store.heatWork() then ran = ran + 1 end end
	return ran
end
WC.Use = function(name) return PROVIDED[name] end
WC.Has = function(name, method) return PROVIDED[name] and (not method or PROVIDED[name][method]) end
""")
    load_addon_files(lua, ("Harvest_Checklist/BookLayers.lua", "WowCompanion_Compendium/BookMap.lua"))
    return lua
