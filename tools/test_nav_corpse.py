"""Corpse navigation and ghost routing (addon/WowCompanion_Nav/Arrow.lua, addon/WowCompanion_Travel/Plan.lua).

Run with: python -I tools/guard.py tools/test_nav_corpse.py (needs lupa).

Covers:
  1. Becoming a ghost with no prior aim -> arrow points to corpse and plans a walk-only route
     (excluding flight paths, Hearthstone, and class teleports); dying before releasing spirit
     (UnitIsDead true, UnitIsGhost false) does not activate the corpse arrow.
  2. Becoming a ghost while an aim + Crown are active -> arrow switches to corpse without
     modifying WowCompanionAimDB.target or WC.Aim.Holds; resurrecting (PLAYER_UNGHOST /
     PLAYER_ALIVE) restores the exact prior aim and Crown; no prior aim hides the arrow.
  3. Calling nav.aim / nav.release / nav.crown while a ghost updates the saved underlying aim
     without clobbering the corpse arrow, and applies the updated state upon resurrection.
  4. Cross-zone corpse lookup (graveyard in zone A, corpse in zone B -> "Corpse (Zone B)"),
     plus seamless label update ("Corpse") without replanning when crossing into zone B;
     continent fallback and cross-continent lookup via world map.
  5. Reloading while already a ghost (PLAYER_ENTERING_WORLD with UnitIsGhost() == true), both
     with no prior aim and when WC.Aim restores an existing aim.
  6. Nil, throwing, or secret corpse positions / ghost states do not error or corrupt prior aim,
     and an existing aim still drops flights/jumps when the player becomes a ghost.
"""
import os
import sys
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import harness_arrow as ar  # noqa: E402
import luagame  # noqa: E402


TRAVEL_DIR = os.path.join(ROOT, "addon", "WowCompanion_Travel")
AIM_FILE = os.path.join(ROOT, "addon", "WowCompanion", "Aim.lua")

CORPSE_HARNESS = r"""
Enum.UIMapType = { Cosmic = 0, World = 1, Continent = 2, Zone = 3, Dungeon = 4, Micro = 5, Orphan = 6 }

Ghost = false
Dead = false
function UnitIsGhost(u) if u == "player" then return Ghost end return false end
function UnitIsDead(u) if u == "player" then return Dead end return false end
function UnitIsDeadOrGhost(u) if u == "player" then return Dead or Ghost end return false end

-- Hierarchy: Azeroth (947, World) -> Kalimdor (1414, Continent) -> Durotar (1411), Barrens (1413), Mulgore (1412), Orgrimmar (1454)
--                                 -> Eastern Kingdoms (1415, Continent) -> Elwynn (1429)
MapTree = {
	[947]  = { mapID = 947,  name = "Azeroth",          mapType = 1, parentMapID = 0 },
	[1414] = { mapID = 1414, name = "Kalimdor",         mapType = 2, parentMapID = 947 },
	[1415] = { mapID = 1415, name = "Eastern Kingdoms", mapType = 2, parentMapID = 947 },
	[1411] = { mapID = 1411, name = "Durotar",          mapType = 3, parentMapID = 1414 },
	[1412] = { mapID = 1412, name = "Mulgore",          mapType = 3, parentMapID = 1414 },
	[1413] = { mapID = 1413, name = "The Barrens",      mapType = 3, parentMapID = 1414 },
	[1454] = { mapID = 1454, name = "Orgrimmar",        mapType = 3, parentMapID = 1414 },
	[1429] = { mapID = 1429, name = "Elwynn Forest",    mapType = 3, parentMapID = 1415 },
}
Maps = {
	[1414] = { name = "Kalimdor",         cont = 1, north0 = 5000, west0 = 5000, span = 10000 },
	[1415] = { name = "Eastern Kingdoms", cont = 0, north0 = 5000, west0 = 5000, span = 10000 },
	[1411] = { name = "Durotar",          cont = 1, north0 = 2000, west0 = -4000, span = 1000 },
	[1412] = { name = "Mulgore",          cont = 1, north0 = -1000, west0 = 500, span = 1000 },
	[1413] = { name = "The Barrens",      cont = 1, north0 = 500, west0 = -2000, span = 1000 },
	[1454] = { name = "Orgrimmar",        cont = 1, north0 = 2100, west0 = -4200, span = 1000 },
	[1429] = { name = "Elwynn Forest",    cont = 0, north0 = -8500, west0 = 500, span = 1000 },
}
PlayerMap = 1411
FallbackMap = 947
CorpseOnMap = {} -- [mapID] = { x = 0..1, y = 0..1 } | secret | "throw"

C_Map = {
	GetBestMapForUnit = function(u) return u == "player" and PlayerMap or nil end,
	GetFallbackWorldMapID = function() return FallbackMap end,
	GetMapInfo = function(id) return MapTree[id] end,
	GetMapChildrenInfo = function(parentID, mapType)
		local out = {}
		local ids = {}
		for id in pairs(MapTree) do ids[#ids + 1] = id end
		table.sort(ids)
		for _, id in ipairs(ids) do
			local info = MapTree[id]
			if info.parentMapID == parentID and (not mapType or info.mapType == mapType) then
				out[#out + 1] = info
			end
		end
		return out
	end,
	GetWorldPosFromMapPos = function(map, v)
		local m = Maps[map]
		if not m then return nil end
		local span = m.span or 1000
		return m.cont, { GetXY = function() return m.north0 - v.y * span, m.west0 - v.x * span end }
	end,
}

C_DeathInfo = {
	GetCorpseMapPosition = function(mapID)
		local entry = CorpseOnMap[mapID]
		if entry == "throw" then error("simulated GetCorpseMapPosition failure") end
		if not entry then return nil end
		if entry.secret then return entry end
		return { GetXY = function() return entry.x, entry.y end }
	end,
}

-- Jumps (Hearthstone + Teleport: Moonglade) and Horde faction so living plans strongly prefer flights/jumps
UnitFactionGroup = function() return "Horde" end
NowTime = 1000
function GetTime() return NowTime end
BindLoc = "Thunder Bluff"
WowCompanionNavBind = { home = {name=BindLoc,c=1,x=-1196.66,y=28.26,z=176.95} }
function GetBindLocation() return BindLoc end
HaveHearth = true
KnownSpells = { [18960] = true }
function IsSpellKnown(id) return KnownSpells[id] == true end
C_Item = {
	GetItemCount = function(id) return id == 6948 and HaveHearth and 1 or 0 end,
	GetItemIconByID = function() return 134414 end,
}
C_Container = {
	GetItemCooldown = function() return 0, 0 end,
}
C_Spell = {
	GetSpellCooldown = function() return { startTime = 0, duration = 0 } end,
	GetSpellTexture = function() return 135758 end,
}

-- Straight-line walking stand-in over real TravelData + Travel + Plan
local here = {}
function SETUP_WALK_STAND_IN()
	function WC.Travel.Turn(step, ...) return step(...) end
	function WC.Travel.Worked() end
	function WC.Travel.Approach(p) return function() return true, p[2] end end
	function WC.Travel.Walk(from, to, speeds)
		local job = {}
		function job.Step()
			if from.c ~= to.c then return true end
			local path = { { x = from.x, y = from.y }, { x = to.x, y = to.y } }
			local yards = math.sqrt((to.x - from.x) ^ 2 + (to.y - from.y) ^ 2)
			job.seconds, job.path = yards / speeds.run, path
			return true
		end
		return job
	end
	function WC.Travel.Locate(c)
		here.c, here.a, here.p = c, 0, 0
		return here
	end
	function WC.Travel.Footing() return function() return true end end
	function WC.Travel.Steer(walk, _, x, y)
		local p = walk.path[2]
		if not p then return nil end
		local yards = math.sqrt((p.x - x) ^ 2 + (p.y - y) ^ 2)
		return p.x, p.y, yards, false, 2, 2
	end
	PLAN_CALLS = 0
	local origPlan = WC.Travel.Plan
	function WC.Travel.Plan(...)
		PLAN_CALLS = PLAN_CALLS + 1
		return origPlan(...)
	end
end

function LOAD_TRAVEL()
	-- already loaded by test harness before Arrow tests run
end

function STEP(n)
	for _ = 1, (n or 8) do
		ARROW_FRAME:OnUpdate(1 / 60)
		RunJobs(50)
	end
end

function GET_AIM()
	for i = 1, 60 do
		local k, v = debug.getupvalue(WC.Arrow.Display, i)
		if k == "aim" then return v end
	end
end

function GET_LABEL()
	local _, lbl = WC.Arrow.Observation()
	return lbl
end

function GET_CROWN_FRAME()
	-- Crown frame is the second frame created in Arrow.lua (after ARROW_FRAME)
	local frames = {}
	for _, w in ipairs(Made) do
		if w.kind == "Frame" then frames[#frames + 1] = w end
	end
	return frames[2]
end

function GET_DONE_TEX()
	for _, w in ipairs(Made) do
		local tex = rawget(w, "texture")
		if w.kind == "Texture" and tex and tex:find("CrownDone") then return w end
	end
end
"""


def make_lua(with_aim=False):
    lua = luagame.runtime()
    ar.game(lua)
    for fname in ("TravelData.lua", "Travel.lua", "Plan.lua"):
        lua.execute(Path(TRAVEL_DIR, fname).read_text(encoding="utf-8"))
    lua.execute(CORPSE_HARNESS)
    lua.execute("SETUP_WALK_STAND_IN()")
    if with_aim:
        lua.execute("""
            local navImpl, pinsImpl
            local origProvide = WC.Provide
            function WC.Provide(cap, name, impl)
                if cap == "nav" then navImpl = impl PROVIDED = impl end
                if cap == "pins" then pinsImpl = impl end
            end
            function WC.Has(cap, method)
                if cap == "nav" then return navImpl and navImpl[method] ~= nil end
                if cap == "pins" then return pinsImpl and pinsImpl[method] ~= nil end
                return false
            end
            function WC.Use(cap)
                if cap == "nav" then return navImpl end
                if cap == "pins" then return pinsImpl end
            end
            function WC.Safely(_, fn, ...) return fn(...) end
            AIM_EVENTS = {}
            function WC.Module(name)
                local m = {
                    Event = function(_, ev, fn) AIM_EVENTS[ev] = fn end,
                }
                AIM_MODULE = m
                return m
            end
            PINS_SET = {}
            WC.Provide("pins", "stub", {
                set = function(layer, pts) PINS_SET[layer] = pts end,
                clear = function(layer) PINS_SET[layer] = nil end,
                route = function(lines, marks) ROUTES[#ROUTES + 1] = { lines = lines or false, marks = marks } return true end,
            })
        """)
        lua.execute(Path(AIM_FILE).read_text(encoding="utf-8"))
        lua.execute("AIM_MODULE:Enable()")
    lua.execute(Path(ar.ARROW).read_text(encoding="utf-8"))
    lua.execute("""
        ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
        ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
    """)
    return lua


def test_ghost_no_prior_aim_walk_only():
    """1. Ghost with no prior aim -> aims at corpse, plans walk-only (no flights/hearth/jumps)."""
    lua = make_lua()
    lua.execute("""
        -- Orgrimmar (node 23) to Thunder Bluff (node 22):
        -- When alive with known nodes 22 & 23 + Hearthstone to Thunder Bluff + Teleport: Moonglade,
        -- the planner picks Hearthstone or flight. When ghost, it MUST walk directly!
        local D = WC.Travel.Data
        local org, tb = D.nodes[23], D.nodes[22]
        WowCompanionNavKnown = { [22] = true, [23] = true }
        Player.cont, Player.north, Player.west, Player.run, Player.speed = 1, org.x, org.y, 8.75, 0
        PlayerMap = 1411

        -- Map 1412 covers Thunder Bluff area cleanly
        Maps[1412] = { name = "Mulgore", cont = 1, north0 = tb.x + 500, west0 = tb.y + 500, span = 1000 }
        -- Place corpse in Mulgore right at Thunder Bluff's coordinates (0.5, 0.5)
        CorpseOnMap = { [1412] = { x = 0.5, y = 0.5 } }

        -- Sanity check A: while alive with ONLY flights (no hearth/teleport), planner picks "flight"
        HaveHearth = false
        KnownSpells = {}
        assert(PROVIDED.aim(1412, 50, 50, "TB flight"))
        STEP()
        local flightAim = GET_AIM()
        assert(flightAim and flightAim.way, "alive flight plan did not finish")
        local hasFlight = false
        for _, leg in ipairs(flightAim.way.legs) do if leg.kind == "flight" then hasFlight = true end end
        assert(hasFlight, "expected living route with known flight masters to include a flight leg")
        PROVIDED.release()

        -- Sanity check B: while alive with ONLY Hearthstone/teleport (no known flights), planner picks "jump"
        HaveHearth = true
        KnownSpells = { [18960] = true }
        WowCompanionNavKnown = {}
        assert(PROVIDED.aim(1412, 50, 50, "TB jump"))
        STEP()
        local jumpAim = GET_AIM()
        assert(jumpAim and jumpAim.way and jumpAim.way.legs[1].kind == "jump",
            "expected living route with ready Hearthstone to pick jump, got " .. tostring(jumpAim and jumpAim.way and jumpAim.way.legs[1].kind))
        PROVIDED.release()
        assert(not ARROW_FRAME:IsShown())

        -- Now enable BOTH flight masters AND Hearthstone/teleport for the ghost test!
        WowCompanionNavKnown = { [22] = true, [23] = true }

        -- Die (before releasing spirit): UnitIsDead=true, UnitIsGhost=false -> arrow stays hidden!
        Dead, Ghost = true, false
        ARROW_FRAME:OnEvent("PLAYER_DEAD")
        assert(not ARROW_FRAME:IsShown() and not GET_AIM(), "arrow activated before releasing spirit")

        -- Release spirit: UnitIsGhost=true, PLAYER_ALIVE fires -> arrow points to corpse!
        Dead, Ghost = false, true
        ARROW_FRAME:OnEvent("PLAYER_ALIVE")
        assert(ARROW_FRAME:IsShown(), "corpse arrow not shown after releasing spirit")
        assert(GET_LABEL() == "Corpse (Mulgore)", "unexpected cross-zone label: " .. tostring(GET_LABEL()))
        STEP()
        local ghostAim = GET_AIM()
        assert(ghostAim and ghostAim.corpse and ghostAim.way, "ghost plan did not produce a way")
        for _, leg in ipairs(ghostAim.way.legs) do
            assert(leg.kind ~= "flight", "ghost route proposed a flight leg!")
            assert(leg.kind ~= "jump", "ghost route proposed a jump/hearth/teleport leg!")
        end
        assert(#ghostAim.way.legs == 1 and ghostAim.way.legs[1].kind == "walk",
            "expected single walk leg for same-continent ghost route, got " .. #ghostAim.way.legs .. " legs, first=" .. tostring(ghostAim.way.legs[1].kind))
        -- Verify ghost route points to Thunder Bluff corpse coords
        assert(math.abs(ghostAim.north - tb.x) < 1e-6 and math.abs(ghostAim.west - tb.y) < 1e-6)
        -- Verify ghost speed comes from GetUnitSpeed("player") (8.75 -> 12.25 replans cleanly)
        local plansBefore = PLAN_CALLS
        Player.run = 12.25
        STEP()
        assert(PLAN_CALLS > plansBefore, "changing ghost GetUnitSpeed did not replan")
        assert(GET_AIM().run == 12.25)

        -- Also check Plan.lua directly with knows=nil: no flights ever proposed
        local directJob = WC.Travel.Plan({ c = 1, x = org.x, y = org.y }, { c = 1, x = tb.x, y = tb.y },
            nil, { run = 8.75, swim = 4.72 }, {}, "Horde", nil)
        while not directJob.Step(function() return true end) do end
        assert(directJob.legs and #directJob.legs == 1 and directJob.legs[1].kind == "walk",
            "T.Plan with knows=nil did not plan walk-only")

        -- Resurrect with no prior aim -> arrow hides cleanly
        Ghost = false
        ARROW_FRAME:OnEvent("PLAYER_UNGHOST")
        assert(not ARROW_FRAME:IsShown() and not GET_AIM(), "arrow stayed visible after resurrecting with no prior aim")
    """)


def test_preserve_and_restore_aim_and_crown():
    """2 & 3. Ghost overrides active aim + Crown without corrupting WC.Aim; resurrection restores both."""
    lua = make_lua(with_aim=True)
    lua.execute("""
        Player.cont, Player.north, Player.west, Player.run = 1, 1500, -4500, 7
        PlayerMap = 1411
        CorpseOnMap = { [1411] = { x = 0.25, y = 0.75 } }

        -- Set errand aim via real WC.Aim.Set and add a Crown
        WC.Aim.Set("errands", "errand-42", { { map = 1413, x = 40, y = 60, label = "Buy Copper" } })
        local ways = { [1] = { w = 0.8, notched = true }, [4] = { unknown = true } }
        WC.Aim.Crown("errands", "errand-42", ways, "done")
        assert(WC.Aim.Holds("errands", "errand-42"))
        assert(WowCompanionAimDB.target.owner == "errands" and WowCompanionAimDB.target.key == "errand-42")
        assert(GET_CROWN_FRAME():IsShown() and GET_DONE_TEX():IsShown())
        STEP()
        assert(GET_LABEL() == "Buy Copper")

        -- Die (not yet ghost): errand aim and Crown remain untouched
        Dead, Ghost = true, false
        ARROW_FRAME:OnEvent("PLAYER_DEAD")
        assert(GET_LABEL() == "Buy Copper" and GET_CROWN_FRAME():IsShown())

        -- Release spirit -> switches to same-zone corpse ("Corpse"), hides Crown, preserves WC.Aim!
        Dead, Ghost = false, true
        ARROW_FRAME:OnEvent("PLAYER_ALIVE")
        assert(ARROW_FRAME:IsShown())
        assert(GET_LABEL() == "Corpse", "same-zone corpse label should be 'Corpse', got " .. tostring(GET_LABEL()))
        assert(not GET_CROWN_FRAME():IsShown(), "Crown should be hidden while pointing at corpse")
        assert(WC.Aim.Holds("errands", "errand-42"), "WC.Aim.Holds broke during corpse override")
        assert(WowCompanionAimDB.target.owner == "errands" and WowCompanionAimDB.target.key == "errand-42",
            "WowCompanionAimDB.target was modified during corpse override")
        local cAim = GET_AIM()
        assert(cAim and cAim.corpse)
        assert(math.abs(cAim.north - 1250) < 1e-6 and math.abs(cAim.west - (-4250)) < 1e-6)

        -- Resurrect via PLAYER_UNGHOST -> restores exact prior aim AND Crown!
        Ghost = false
        ARROW_FRAME:OnEvent("PLAYER_UNGHOST")
        assert(ARROW_FRAME:IsShown())
        assert(GET_LABEL() == "Buy Copper", "prior aim label not restored: " .. tostring(GET_LABEL()))
        assert(GET_CROWN_FRAME():IsShown() and GET_DONE_TEX():IsShown(), "prior Crown not restored on resurrection")
        local restored = GET_AIM()
        assert(restored and not restored.corpse)
        assert(math.abs(restored.north - (500 - 0.60 * 1000)) < 1e-6 and math.abs(restored.west - (-2000 - 0.40 * 1000)) < 1e-6)
        assert(WC.Aim.Holds("errands", "errand-42"))

        -- Second death -> test Spirit Healer rez via PLAYER_ALIVE (without PLAYER_UNGHOST),
        -- AND test updating underlying aim while ghost!
        Ghost = true
        ARROW_FRAME:OnEvent("PLAYER_ALIVE")
        assert(GET_LABEL() == "Corpse")
        -- Addon sets a new aim while player is a ghost -> corpse stays active, new aim saved for rez
        WC.Aim.Set("compendium", "npc:99", { { map = 1454, x = 50, y = 50, label = "Trainer" } })
        assert(GET_LABEL() == "Corpse", "nav.aim while ghost clobbered corpse arrow")
        assert(WC.Aim.Holds("compendium", "npc:99"))
        local newWays = { [2] = { w = 0.5 } }
        WC.Aim.Crown("compendium", "npc:99", newWays, nil)
        assert(not GET_CROWN_FRAME():IsShown(), "nav.crown while ghost showed Crown over corpse arrow")

        -- Resurrect via PLAYER_ALIVE -> switches to the updated aim ("Trainer") + its Crown
        Ghost = false
        ARROW_FRAME:OnEvent("PLAYER_ALIVE")
        assert(GET_LABEL() == "Trainer", "updated aim not restored on PLAYER_ALIVE: " .. tostring(GET_LABEL()))
        assert(GET_CROWN_FRAME():IsShown() and not GET_DONE_TEX():IsShown())

        -- Third death -> test nav.release() while ghost -> corpse stays active, rez hides arrow
        Ghost = true
        ARROW_FRAME:OnEvent("PLAYER_ALIVE")
        assert(GET_LABEL() == "Corpse")
        WC.Aim.Release("compendium")
        assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Corpse", "nav.release while ghost hid corpse arrow")
        Ghost = false
        ARROW_FRAME:OnEvent("PLAYER_UNGHOST")
        assert(not ARROW_FRAME:IsShown() and not GET_AIM(), "arrow did not hide on rez after release while ghost")
    """)


def test_cross_zone_and_zone_crossing():
    """4. Cross-zone lookup (zone A -> zone B), zone crossing keeps route, continent/world fallbacks."""
    lua = make_lua()
    lua.execute("""
        -- Graveyard in Durotar (1411), corpse in The Barrens (1413)
        Player.cont, Player.north, Player.west, Player.run = 1, 1500, -4500, 8.75
        PlayerMap = 1411
        CorpseOnMap = { [1413] = { x = 0.4, y = 0.6 } }

        Ghost = true
        ARROW_FRAME:OnEvent("PLAYER_ALIVE")
        assert(ARROW_FRAME:IsShown())
        assert(GET_LABEL() == "Corpse (The Barrens)", "expected 'Corpse (The Barrens)', got " .. tostring(GET_LABEL()))
        STEP()
        local firstAim = GET_AIM()
        local firstWay = firstAim.way
        local plansBefore = PLAN_CALLS
        assert(firstAim and firstWay and firstWay.legs[1].kind == "walk")

        -- Player walks across border from Durotar into The Barrens:
        -- label simplifies to "Corpse" WITHOUT discarding the active walk or replanning!
        PlayerMap = 1413
        ARROW_FRAME:OnEvent("ZONE_CHANGED_NEW_AREA")
        assert(GET_AIM() == firstAim and GET_AIM().way == firstWay, "crossing into corpse zone reset active route")
        assert(PLAN_CALLS == plansBefore, "crossing into corpse zone triggered unnecessary replan")
        assert(GET_LABEL() == "Corpse", "expected label to simplify to 'Corpse', got " .. tostring(GET_LABEL()))

        -- Reset and test parent-zone lookup from a micro-map (cave/submap -> parent zone)
        Ghost = false
        ARROW_FRAME:OnEvent("PLAYER_UNGHOST")
        MapTree[9901] = { mapID = 9901, name = "Wailing Cavern", mapType = 5, parentMapID = 1413 }
        Maps[9901] = { name = "Wailing Cavern", cont = 1, north0 = 300, west0 = -2200, span = 200 }
        PlayerMap = 9901
        CorpseOnMap = { [1413] = { x = 0.4, y = 0.6 } }
        Ghost = true
        ARROW_FRAME:OnEvent("PLAYER_ALIVE")
        assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Corpse (The Barrens)",
            "parent-zone lookup from micro-map failed: " .. tostring(GET_LABEL()))

        -- Reset and test continent-map fallback (no child zone has corpse, only continent map 1414)
        Ghost = false
        ARROW_FRAME:OnEvent("PLAYER_UNGHOST")
        PlayerMap = 1411
        CorpseOnMap = { [1414] = { x = 0.6, y = 0.4 } }
        Ghost = true
        ARROW_FRAME:OnEvent("PLAYER_ALIVE")
        assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Corpse (Kalimdor)",
            "continent fallback failed: " .. tostring(GET_LABEL()))

        -- Reset and test cross-continent lookup (player on Kalimdor, corpse in Elwynn Forest on Eastern Kingdoms)
        Ghost = false
        ARROW_FRAME:OnEvent("PLAYER_UNGHOST")
        PlayerMap = 1411
        CorpseOnMap = { [1429] = { x = 0.5, y = 0.5 } }
        Ghost = true
        ARROW_FRAME:OnEvent("PLAYER_ALIVE")
        assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Corpse (Elwynn Forest)",
            "cross-continent lookup failed: " .. tostring(GET_LABEL()))
        assert(GET_AIM().cont == 0, "expected Eastern Kingdoms continent 0")
    """)


def test_reload_while_ghost():
    """5. /reload while already a ghost (PLAYER_ENTERING_WORLD with UnitIsGhost == true)."""
    # Case A: reload with no prior aim
    lua = make_lua()
    lua.execute("""
        Player.cont, Player.north, Player.west, Player.run = 1, 1500, -4500, 8.75
        PlayerMap = 1411
        CorpseOnMap = { [1411] = { x = 0.3, y = 0.4 } }
        Ghost = true
        assert(not ARROW_FRAME:IsShown())
        ARROW_FRAME:OnEvent("PLAYER_ENTERING_WORLD")
        assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Corpse")
        STEP()
        assert(GET_AIM() and GET_AIM().corpse and GET_AIM().way and GET_AIM().way.legs[1].kind == "walk")
    """)

    # Case B: reload with a saved WC.Aim target restored at PLAYER_LOGIN before PLAYER_ENTERING_WORLD
    lua2 = make_lua(with_aim=True)
    lua2.execute("""
        Player.cont, Player.north, Player.west, Player.run = 1, 1500, -4500, 8.75
        PlayerMap = 1411
        CorpseOnMap = { [1413] = { x = 0.5, y = 0.5 } }
        Ghost = true
        WowCompanionAimDB.target = {
            owner = "compendium", key = "spot:1",
            points = { { map = 1454, x = 20, y = 30, label = "Saved Goal" } },
        }
        AIM_EVENTS.PLAYER_LOGIN()
        ARROW_FRAME:OnEvent("PLAYER_ENTERING_WORLD")
        assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Corpse (The Barrens)")
        assert(WC.Aim.Holds("compendium", "spot:1"))
        -- Resurrect after reload -> restores the saved goal from WowCompanionAimDB!
        Ghost = false
        ARROW_FRAME:OnEvent("PLAYER_UNGHOST")
        assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Saved Goal")
    """)


def test_nil_secret_and_errors():
    """6. Nil, throwing, or secret corpse positions / ghost state do not error or corrupt prior aim."""
    lua = make_lua(with_aim=True)
    lua.execute("""
        local D = WC.Travel.Data
        local org, tb = D.nodes[23], D.nodes[22]
        WowCompanionNavKnown = { [22] = true, [23] = true }
        Maps[1412] = { name = "Mulgore", cont = 1, north0 = tb.x + 500, west0 = tb.y + 500, span = 1000 }
        Player.cont, Player.north, Player.west, Player.run = 1, org.x, org.y, 7
        PlayerMap = 1411

        -- Prior aim active
        WC.Aim.Set("errands", "e-nil", { { map = 1412, x = 50, y = 50, label = "Keep Me" } })
        STEP()
        assert(GET_LABEL() == "Keep Me")
        assert(GET_AIM().way.legs[1].kind ~= "walk", "expected living route to use jump/flight first")

        -- Ghost without a corpse position preserves ownership and suspends the living cue.
        CorpseOnMap = {}
        Ghost = true
        ARROW_FRAME:OnEvent("PLAYER_ALIVE")
        assert(GET_LABEL() == "Keep Me", "nil corpse corrupted prior aim label")
        assert(WC.Aim.Holds("errands", "e-nil"))
        STEP()
        assert(not GET_AIM().way and not WC.Arrow.At() and ARROW_FRAME.alpha==0)

        -- 6b: Secret corpse return value -> no error, prior aim intact
        CorpseOnMap = { [1411] = { secret = true }, [1413] = { secret = true } }
        ARROW_FRAME:OnEvent("ZONE_CHANGED_NEW_AREA")
        assert(GET_LABEL() == "Keep Me")

        -- 6c: Throwing GetCorpseMapPosition -> caught by pcall, no error
        CorpseOnMap = { [1411] = "throw" }
        ARROW_FRAME:OnEvent("PLAYER_ENTERING_WORLD")
        assert(GET_LABEL() == "Keep Me")

        -- 6d: Valid corpse appears on CORPSE_OUT_OF_RANGE -> activates cleanly
        CorpseOnMap = { [1411] = { x = 0.5, y = 0.5 } }
        ARROW_FRAME:OnEvent("CORPSE_OUT_OF_RANGE")
        assert(GET_LABEL() == "Corpse")

        -- 6e: Secret UnitIsGhost("player") while corpse active -> does not crash or drop corpse arrow
        Ghost = { secret = true }
        ARROW_FRAME:OnEvent("ZONE_CHANGED_NEW_AREA")
        STEP(2)
        assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Corpse", "secret UnitIsGhost dropped active corpse arrow")

        -- 6f: OnUpdate defensive recovery if Ghost turns false without a resurrection event
        Ghost = false
        STEP(2)
        assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Keep Me", "OnUpdate did not restore prior aim when ghost ended")
    """)


def test_saved_npc_approach():
    """Silithus to Tal: a plain saved map point must reacquire the journal contact on login."""
    lua = make_lua(with_aim=True)
    lua.execute("""
        local ready, pending, lookups, drawn = false, nil, 0, 0
        local contact = {c=1, x=-1198.7000732422, y=29.60000038147, z=176.6, ze=.275}
        local visits = {{c=1, x=-1197.21, y=29.71}}
        local function pin()
            return {npc=2995, map=1456, x=46.526051702845, y=49.427652095047, label="Tal"}
        end
        WC.Background = function(job) pending=job end
        PROVIDED.spotApproach = function(p,named)
            assert(p.npc==2995 and p.map==1456)
            lookups=lookups+1
            if not ready then return false end
            if p.service=="bank" then return nil,visits end
            if named then return {contact},visits,{x=46.7,y=50.1,r=11.6} end
            return {contact},visits
        end
        local last
        PROVIDED.aim = function(map,x,y,label,p)
            drawn=drawn+1
            last=p
            return "accepted"
        end
        WowCompanionAimDB.target={owner="compendium",key="npc:2995",points={pin()}}
        AIM_EVENTS.PLAYER_LOGIN()
        assert(pending and not pending() and drawn==0)
        ready=true
        assert(pending() and drawn==1 and last.surfaces[1]==contact and last.visits==visits)
        assert(last==WowCompanionAimDB.target.points[1] and not last.z)
        assert(last.x==46.7 and last.y==50.1 and not last.radius)
        local explicit=pin()
        explicit.z=176.6
        local before=lookups
        WC.Aim.Set("Panel","explicit",{explicit})
        assert(last.z==176.6 and not last.surfaces and lookups==before)
        local other=pin()
        other.service="bank"
        WC.Aim.Set("Panel","service",{other})
        assert(last.visits==visits and not last.surfaces)
        ready=false
        assert(WC.Aim.Set("Panel","old",{pin()})=="deferred" and WC.Aim.Holds("Panel","service"))
        WC.Aim.Set("Panel","new",{{map=1456,x=1,y=2,label="New"}})
        ready=true
        assert(pending() and last.label=="New" and drawn==4)
        local count=lookups
        for _,kind in ipairs({"area","reference"}) do
            local p=pin()
            p.locationKind=kind
            WC.Aim.Set("Panel",kind,{p})
            assert(lookups==count and not last.surfaces and not last.visits)
        end
    """)


def main():
    test_saved_npc_approach()
    test_ghost_no_prior_aim_walk_only()
    test_preserve_and_restore_aim_and_crown()
    test_cross_zone_and_zone_crossing()
    test_reload_while_ghost()
    test_nil_secret_and_errors()
    print("nav_corpse: ok")


if __name__ == "__main__":
    main()
