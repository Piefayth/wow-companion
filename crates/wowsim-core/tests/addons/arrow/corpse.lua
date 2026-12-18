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

SETUP_WALK_STAND_IN()
