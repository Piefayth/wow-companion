"""Unit tests for shared creature-place & roaming geometry (Harvest_Checklist/Provide.lua + WowCompanion/MapView.lua).

Run with: python -I tools/test_creature_map.py (needs `pip install lupa`).
Covers cold-load honest pending (no `?` or premature `Nothing more known`), on-demand claim
resolution for unseen NPCs, real Compendium solver geometry (`T.Places`, `T.Tiers`, `B.Drawn`,
`G.Fill`/`G.Outline`) projected into `WC.MapView`, shared `Style.Progress` loading bar,
checkpoint-restored movers without `movers`, explicit no-location when empty, cache retention
across Back, zero parented frames while drawing, and dev-load safety.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402, F401
import luagame  # noqa: E402
from harness_counter import GAME  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")
CHECK = os.path.join(ROOT, "addon", "Harvest_Checklist")

SETUP = r"""
DRAWING = false
local origCreateFrame = CreateFrame
function CreateFrame(kind, name, parent, template)
	if parent ~= nil and DRAWING then
		error("a " .. tostring(kind) .. " made with a parent while drawing:\n" .. debug.traceback(), 2)
	end
	local f = origCreateFrame(kind, name, parent, template)
	if not f.GetStatusBarTexture then
		f._barTex = f:CreateTexture(nil, "ARTWORK")
		f.GetStatusBarTexture = function(s) return s._barTex end
	end
	return f
end

NOW = 10000
MS = 0
GetTime = function() return NOW end
time = function() return NOW end
date = os.date
debugprofilestop = function()
	MS = MS + 0.01
	return MS
end
debugstack = function() return "test_creature_map.lua:1" end
geterrorhandler = function() return function(err) error(tostring(err), 0) end end
InCombatLockdown = function() return false end
GetPlayerFacing = function() return 0 end

WC.Mouse = function() return false end
WC.HasAtlas = function() return true end
WC.Kept = WC.Kept or function(k)
	WC._kept = WC._kept or {}
	WC._kept[k] = WC._kept[k] or {}
	return WC._kept[k]
end
WC.Problem = function(msg) error("WC.Problem: " .. tostring(msg), 2) end
WC.ItemName = function(id) return "Item " .. tostring(id) end

local CAPS = {}
WC.Provide = function(cap, owner, impl)
	CAPS[cap] = impl
end
WC.Has = function(cap, method)
	return CAPS[cap] and type(CAPS[cap][method]) == "function" and "Compendium" or nil
end
WC.Use = function(cap) return CAPS[cap] end

C_Map = {
	GetPlayerMapPosition = function() return { x = 0.5, y = 0.5 } end,
}

Enum = Enum or {}
Enum.UIMapType = { Cosmic = 0, World = 1, Continent = 2, Zone = 3, Dungeon = 4, Micro = 5, Orphan = 6 }

-- HarvestChecklist harness
HarvestChecklist = HarvestChecklist or {}
local C = HarvestChecklist
C.Game = {
	MapInfo = function(map)
		local names = { [1451] = "Silithus", [1444] = "Feralas" }
		return names[map] and { name = names[map], mapType = Enum.UIMapType.Zone } or nil
	end,
	PlayerFaction = function() return "Horde" end,
	QuestTitle = function(id) return "Quest " .. tostring(id) end,
	ItemIcon = function() return 134400 end,
	ItemLink = function(id) return "item:" .. tostring(id) end,
	ArtLayers = function() return { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 } } end,
	ArtTiles = function() return { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 } end,
	MapArtID = function() return 0 end,
}
C.MapOverlays = {}
C.Sources = {
	Loot = function() return nil end,
	Companion = function() return nil end,
}
"""

WIRE_COMPENDIUM = r"""
local C = HarvestChecklist
local B = C.Book
local T = C.Places
local G = C.Grid

READY = false
HOLDING_BOOK = false
CLAIMS_DONE = false
READ_DONE, READ_TOTAL = 40, 100
BOOK_WORK_CALLS = 0
KEPT_KEYS = {}

local MAP_SIZE = { [1451] = G.Map(2000, 1333), [1444] = G.Map(2200, 1466) }
C.Map = function(map) return MAP_SIZE[map] or false end
T.Sizes(C.Map)
T.Floor(function() return true end)

local facts = T.Facts()
local book = B.Facts()
local places, stale, objectSpots, claimPlaces = {}, {}, {}, {}

C.Facts = function() return facts end
C.BookFacts = function() return book end
C.Ready = function() return READY end
C.Read = function() end
C.ReadProgress = function() return READ_DONE, READ_TOTAL end
C.Holding = function(name) return name == "book" and HOLDING_BOOK end
C.BookSolves = 0
C.BookWork = function() BOOK_WORK_CALLS = BOOK_WORK_CALLS + 1 end
C.BookPrepare = function(p, pace)
	B.Drawn(p, pace)
	if p.apart then G.Fill(p.apart, pace) end
	return p
end
C.BookStores = function()
	return { book = book, places = places, stale = stale, objectSpots = objectSpots }
end

local LABELS = {
	[11737] = "Stonelash Flayer",
	[11738] = "Stonelash Pincer",
	[11098] = "Hahrana Ironhide",
	[11502] = "Ragnaros",
	[12000] = "Ghostly Mob",
}
C.NpcLabel = function(id) return LABELS[id] end
C.NpcTitle = function(id) return id == 11098 and "Leatherworking Trainer" or nil end

local RAW_CLAIMS = {
	[11098] = {
		name = "Hahrana Ironhide",
		title = "Leatherworking Trainer",
		windows = { trainer = true },
		points = { [1444] = { { x = 744, y = 430 } } },
	},
}
C.Claims = {
	Npc = function(id) return RAW_CLAIMS[id] end,
	Object = function() return nil end,
	Item = function() return nil end,
	Vendor = function() return nil end,
	Trainer = function() return nil end,
	Drops = function() return nil end,
}

local FX = {
	claimsDone = false,
	claims = { n = 10, total = 50 },
	claimPlaces = claimPlaces,
	byMap = {},
	nameIn = function() return nil end,
	applyClaim = function(kind, id, raw)
		local e = B.Claim(book, kind, id, raw)
		return e
	end,
	claimPlace = function(e, map, m, pace)
		claimPlaces[map] = claimPlaces[map] or {}
		local key = (e.npc and ("npc:" .. e.npc) or ("object:" .. e.object)) .. (e.unseen and "" or ":seen")
		local c = e.claims
		local at = c and ((c.points and c.points[map]) or (c.near and c.near[map]))
		if at then
			local yd = {}
			for i, pt in ipairs(at) do yd[i] = { x = pt.x / 1000 * m.w, y = pt.y / 1000 * m.h } end
			claimPlaces[map][key] = { spots = B.ObjectSpots(yd, T.WINDOW, pace), areas = {}, claimed = true }
		else
			claimPlaces[map][key] = false
		end
		return claimPlaces[map][key] or nil
	end,
}
C.BookFind = FX

C.BookPlaceOf = function(e, map)
	if not (map and C.Map(map)) then return nil end
	if e.unseen then
		local kept = claimPlaces[map]
		local key = (e.npc and ("npc:" .. e.npc) or ("object:" .. e.object))
		local was = kept and kept[key]
		if was ~= nil then return was or nil end
		return nil, true
	end
	if e.npc then
		local key = e.npc .. ":" .. map
		local p = places[key]
		if p == nil then return nil, true end
		return p or nil
	end
	return nil
end

local P = {
	thing = function(key) return { id = "thing:" .. key, kind = "thing", key = key } end,
	list = function(set, arg, name) return { id = "list:" .. set .. ":" .. tostring(arg or ""), kind = "list", set = set, arg = arg, name = name } end,
	home = function() return { id = "home", kind = "home" } end,
	chart = function(id, house) return { id = "chart:" .. id, kind = "chart", item = id, house = house } end,
}

local M = {}
M.retainWays = function() end
M.thingName = function(key)
	local side, id = key:match("^(%a+):(%d+)$")
	id = tonumber(id)
	local e = side == "npc" and book.npcs[id] or nil
	if e then return LABELS[id] or ("Creature " .. id) end
	return "?"
end
M.name = function(place)
	if place.kind == "thing" then return M.thingName(place.key) end
	return place.name or "List"
end
M.of = function(ent)
	local place = ent.place
	if place.kind == "thing" then
		local side, id = place.key:match("^(%a+):(%d+)$")
		id = tonumber(id)
		local e = side == "npc" and book.npcs[id] or nil
		if not e then
			return { items = { { note = "Nothing more known", key = "note" } } }
		end
		local items = {}
		for map in pairs(e.maps or {}) do
			items[#items + 1] = { key = "zone:" .. map, name = C.Game.MapInfo(map).name, go = P.list("zone", map, C.Game.MapInfo(map).name) }
		end
		return { items = items }
	end
	return { items = {}, waiting = not (READY and FX.claimsDone) }
end
C.BookM = M
C.BookState = {
	P = P,
	FX = FX,
	M = M,
	stale = stale,
	player = function() return 1451, 1000, 666 end,
	lastMap = function(e)
		local best
		for m in pairs(e.maps or {}) do if not best or m < best then best = m end end
		return best
	end,
	keep = function(key) KEPT_KEYS[key] = (KEPT_KEYS[key] or 0) + 1 end,
}

-- Seed Harvest records for a moving creature (npc:11737) and a checkpoint-restored mover (npc:11738)
local function seedMover(npcID)
	local scope = "s1"
	local header = {
		kind = "session", schema = 22, start = "login", time = 1000, instance = "none",
		nameplateShowFriendlyNpcs = "1", nameplateShowEnemies = "1", nameplateShowEnemyMinus = "1",
		nameplateShowAll = "1", nameplateShowOffscreen = "1", nameplateMaxDistance = "45",
	}
	T.Add(facts, header, 1000, scope, 45)
	-- Walk a patrol path on Silithus (1451) so occupancy has trusted looks
	for step = 0, 12 do
		local x, y = 400 + step * 5, 300 + (step % 3) * 4
		T.Add(facts, { kind = "at", map = 1451, x = x, y = y }, 1001 + step, scope, 45)
	end
	-- Moving life: calm, speed > 0, seen at two separate nearby positions within seconds
	local e1 = { kind = "edge", edge = "in", life = npcID, npc = npcID, map = 1451, x = 405, y = 302,
		near = 15, combat = false, threat = -1, tap = false, mine = false, speed = 2.5, ms = 1000 }
	local e2 = { kind = "edge", edge = "near", life = npcID, npc = npcID, map = 1451, x = 420, y = 304,
		near = 15, combat = false, threat = -1, tap = false, mine = false, speed = 2.5, ms = 15000 }
	local e3 = { kind = "edge", edge = "out", life = npcID, npc = npcID, map = 1451, x = 435, y = 306,
		near = 9, combat = false, threat = -1, tap = false, mine = false, speed = 2.5, ms = 30000 }
	T.Add(facts, e1, 1002, scope, 45)
	T.Add(facts, e2, 1016, scope, 45)
	T.Add(facts, e3, 1031, scope, 45)
	-- Also a wider stationary sighting (area apart from spots)
	local s1 = { kind = "unit", via = "target", npc = npcID, map = 1451, x = 550, y = 400,
		near = 9, combat = false, threat = -1, tap = false }
	T.Add(facts, s1, 1040, scope, 45)
end

seedMover(11737)
seedMover(11738)

function STEP_BG(maxFrames)
	local bg = WC.Kept("Background")
	local onUpdate = bg.runner and bg.runner:GetScript("OnUpdate")
	for i = 1, (maxFrames or 200) do
		if not (bg.runner and bg.runner:IsShown()) then return i - 1 end
		onUpdate(bg.runner, 1 / 60)
	end
	return maxFrames or 200
end
"""

TESTS = r"""
local C = HarvestChecklist
local B = C.Book
local BG = WC.Kept("Background")

local host = CreateFrame("Frame", nil, UIParent)
host:SetSize(300, 400)
local mv = WC.MapView(host)

DRAWING = true

local function hasLine(page, needle)
	for _, l in ipairs(page.lines or {}) do
		local joined = (l.text or "") .. " " .. tostring(l.value or "")
		if joined:find(needle, 1, true) then return true, l end
	end
	return false
end

-- 1. Cold load before journal is ready (npc:11737 and Round 4 trainer npc:11098)
READY = false
C.BookFind.claimsDone = false
local pCold = WC.Pages.Resolve("npc:11737", {})
assert(pCold and pCold.waiting == true and pCold.hasLive == true, "cold npc:11737 must be waiting/live")
assert(pCold.title == "Stonelash Flayer", "cold title should resolve label, got " .. tostring(pCold.title))
assert(not hasLine(pCold, "Nothing more known"), "cold npc:11737 must never show Nothing more known")
local okJ, lineJ = hasLine(pCold, "Reading your journal")
assert(okJ and type(lineJ.progress) == "number", "cold npc:11737 must show shared progress bar for journal")

local pTrainerCold = WC.Pages.Resolve("npc:11098", {})
assert(pTrainerCold and pTrainerCold.waiting == true and pTrainerCold.title == "Hahrana Ironhide")
assert(not hasLine(pTrainerCold, "Nothing more known"), "cold trainer must never show Nothing more known")

-- 2. Journal ready, book held for checkpoint write -> trainer still shows honest pending
READY = true
HOLDING_BOOK = true
local pTrainerHeld = WC.Pages.Resolve("npc:11098", {})
assert(pTrainerHeld.waiting == true and not hasLine(pTrainerHeld, "Nothing more known"))
assert(hasLine(pTrainerHeld, "Reading players' records"), "held book must show Reading players' records")

-- 2b. Book released -> on-demand claim applies trainer immediately and solves her claimed spot
HOLDING_BOOK = false
local pTrainerPending = WC.Pages.Resolve("npc:11098", {})
assert(pTrainerPending.waiting == true and pTrainerPending.map and pTrainerPending.map.map == 1444)
assert(pTrainerPending.map.loading and pTrainerPending.map.loading.words == "Finding where it stands")
STEP_BG(50)
local pTrainerReady = WC.Pages.Resolve("npc:11098", {})
assert(pTrainerReady.waiting == false, "trainer must settle after claim place solves")
assert(pTrainerReady.map and pTrainerReady.map.map == 1444 and #pTrainerReady.map.marks == 1, "trainer must have real claimed spot")
assert(pTrainerReady.map.marks[1].other == true, "claimed trainer spot must be marked other=true")

-- 3. Moving creature (npc:11737): honest pending -> real T.Places + T.Tiers + G.Fill/G.Outline geometry -> MapView -> retained through Back
B.Add(C.BookFacts(), { kind = "edge", npc = 11737, map = 1451 }, 1002, "Pietra")
local pMove0 = WC.Pages.Resolve("npc:11737", {})
assert(pMove0.waiting == true and pMove0.hasLive == true, "unsolved npc:11737 must wait honestly")
assert(pMove0.map and pMove0.map.map == 1451, "known map 1451 should show while solving")
assert(pMove0.map.loading and pMove0.map.loading.words == "Finding where it stands")
local shown, h = mv:Draw(pMove0.map, 260, 200)
assert(shown and h > 0 and mv.loading and mv.loading:IsShown(), "MapView must show Style.Progress while loading")

STEP_BG(200)
local pMove1 = WC.Pages.Resolve("npc:11737", {})
assert(pMove1.waiting == false, "moving creature must settle once place + tiers + shapes finish")
assert(pMove1.map and pMove1.map.map == 1451 and pMove1.map.loading == nil, "settled map clears loading bar")
assert(#(pMove1.map.areas or {}) >= 2, "moving creature must have real area/roaming shapes, got " .. tostring(#(pMove1.map.areas or {})))
local sawRoam, sawArea = false, false
for _, a in ipairs(pMove1.map.areas) do
	assert(type(a.fill) == "table" and #a.fill > 0, "shape must carry real G.Fill trapezoids")
	assert(a.mw == 2000 and a.mh == 1333, "shape must carry real map yard dimensions")
	if a.tone == "roam" or a.tone == "weak" then sawRoam = true end
	if a.tone == "area" then sawArea = true end
end
assert(sawRoam and sawArea, "moving creature must expose both roaming tier and stationary area shapes")
assert(pMove1.placeSpot and pMove1.placeSpot.map == 1451, "Guide me spot should be populated from real geometry")
assert(KEPT_KEYS["11737:1451"] and KEPT_KEYS["11737:1451"] >= 1, "tiers completion must call bs.keep")

local shown2 = mv:Draw(pMove1.map, 260, 200)
assert(shown2 and mv.shapeFillCount > 0 and mv.shapeLineCount > 0, "MapView must render real polygon fills and outline segments")
assert(mv.loading.ending == true or not mv.loading:IsShown(), "MapView loading bar ends once settled")

-- 3b. Navigate away to zone:1451 and back to npc:11737: cache retained, 0 extra solves, ready at frame 0!
local solvesBeforeBack = C.BookSolves
local pZone = WC.Pages.Resolve("zone:1451", {})
assert(pZone and pZone.map and pZone.map.map == 1451)
assert(pZone.waiting == true and pZone.map.loading ~= nil, "waiting zone map shows shared loading state")
local pBack = WC.Pages.Resolve("npc:11737", {})
assert(pBack.waiting == false, "Back to npc:11737 must be ready on frame 0")
assert(C.BookSolves == solvesBeforeBack, "Back must not re-solve cached creature geometry")
assert(#(pBack.map.areas or {}) == #(pMove1.map.areas or {}), "Back must retain identical geometry count")
assert(pBack.map.areas[1].fill == pMove1.map.areas[1].fill, "Back must retain cached fill table identity")
local prevSig = mv.shapeSig
mv:Draw(pBack.map, 260, 200)
assert(mv.shapeSig == prevSig, "MapView retains rendered shape cache when geometry + viewport match")

-- 4. Checkpoint-restored moving creature without `movers` (simulating KEPT.pack stripping movers)
B.Add(C.BookFacts(), { kind = "edge", npc = 11738, map = 1451 }, 1002, "Pietra")
C.BookStores().places["11738:1451"] = { spots = {}, areas = {}, moved = true }
local pRestored0 = WC.Pages.Resolve("npc:11738", {})
assert(pRestored0.waiting == true, "restored mover without tiers/movers must report pending")
assert(pRestored0.map and pRestored0.map.loading and pRestored0.map.loading.words == "Working out where it walks")
STEP_BG(200)
local pRestored1 = WC.Pages.Resolve("npc:11738", {})
assert(pRestored1.waiting == false and #(pRestored1.map and pRestored1.map.areas or {}) >= 1,
	"restored mover must re-solve movers and compute real roaming geometry")

-- 5. Explicit no-location when empty (never fabricated, never silently blank)
C.BookFind.claimsDone = true
-- 5a: Instance-only creature (no maps recorded)
B.Add(C.BookFacts(), { kind = "kill", npc = 11502 }, 1050, "Pietra")
local pNoMaps = WC.Pages.Resolve("npc:11502", {})
assert(pNoMaps.waiting == false and pNoMaps.map == nil, "creature with no maps must have no map and not wait")
assert(hasLine(pNoMaps, "No location recorded"), "creature with no maps must state No location recorded")

-- 5b: Creature with a map whose solver finished empty (places[key] == false)
B.Add(C.BookFacts(), { kind = "kill", npc = 12000, map = 1451 }, 1055, "Pietra")
C.BookStores().places["12000:1451"] = false
local pEmptySolve = WC.Pages.Resolve("npc:12000", {})
assert(pEmptySolve.waiting == false and pEmptySolve.map == nil, "empty solved place must have no map and not wait")
assert(hasLine(pEmptySolve, "No location recorded"), "empty solved place must state No location recorded")

-- 5c: Unknown creature after claimsDone
local pUnknown = WC.Pages.Resolve("npc:999999", {})
assert(pUnknown.waiting == false and pUnknown.map == nil)
assert(hasLine(pUnknown, "No location recorded"), "unknown creature after load must state No location recorded")

DRAWING = false
return "ok"
"""


def build_runtime():
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(GAME)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    if not child:
        sys.exit("WC.ChildFrame not found in Engine.lua")
    lua.execute(child.group(0))
    lua.execute(SETUP)
    for path in (
        os.path.join(CORE, "Background.lua"),
        os.path.join(CORE, "Style.lua"),
        os.path.join(CORE, "Pages.lua"),
        os.path.join(CORE, "MapView.lua"),
        os.path.join(CHECK, "Grid.lua"),
        os.path.join(CHECK, "Places.lua"),
        os.path.join(CHECK, "Book.lua"),
        os.path.join(CHECK, "MapArt.lua"),
    ):
        lua.execute(open(path, encoding="utf-8").read())
    lua.execute(WIRE_COMPENDIUM)
    lua.execute(open(os.path.join(CHECK, "Provide.lua"), encoding="utf-8").read())
    return lua


def main():
    lua = build_runtime()
    out = lua.execute(TESTS)
    assert out == "ok", f"unexpected result: {out}"
    # Dev-load safety: re-running MapView.lua and Provide.lua keeps working cleanly.
    lua.execute(open(os.path.join(CORE, "MapView.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(CHECK, "Provide.lua"), encoding="utf-8").read())
    out2 = lua.execute('local p = WC.Pages.Resolve("npc:11737", {}); assert(p and not p.waiting and #(p.map.areas or {}) >= 2); return "ok"')
    assert out2 == "ok", f"dev-load check failed: {out2}"
    print("test_creature_map: all assertions passed")


if __name__ == "__main__":
    main()
