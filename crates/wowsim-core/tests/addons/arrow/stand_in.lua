SIM_MEASURE_SECRET({}, "SecretWhenUnitIdentityRestricted",false,"player")
local made = {}
local function widget(kind)
	local w = { kind = kind, shown = true, alpha = 1, text = nil, rotation = 0 }
	local methods = {
		SetSize = function() end, SetWidth = function() end, SetPoint = function() end, SetFrameStrata = function() end,
		SetAllPoints = function() end, SetTexture = function(self, t) self.texture = t end,
		SetAtlas = function(self, a) self.atlas = a end,
		SetJustifyH = function() end, SetJustifyV = function() end, SetTextColor = function() end,
		Show = function(self) self.shown = true end, Hide = function(self) self.shown = false end,
		IsShown = function(self) return self.shown end, SetAlpha = function(self, a) self.alpha = a end,
		SetText = function(self, t) self.text = t end, GetText = function(self) return self.text end,
		SetRotation = function(self, r) self.rotation = r end,
		SetVertexColor = function(self, r, g, b) self.colour = { r, g, b } end,
		SetTexCoord = function(self, ...)
			-- (into the table it has: the stand-in makes nothing where the game's own widget would not)
			local c = rawget(self, "coords") or {}
			for i = 1, select("#", ...) do c[i] = (select(i, ...)) end
			self.coords = c
		end,
		SetBlendMode = function(self, m) self.blend = m end,
		GetFont = function(self) return rawget(self, "face") or "Fonts\FRIZQT__.TTF", rawget(self, "size") or 12, rawget(self, "flags") end,
		SetFont = function(self, face, size, flags) self.face, self.size, self.flags = face, size, flags end,
		SetShown = function(self, on) self.shown = on and true or false end,
		SetScript = function(self, name, fn) self[name] = fn end,
		RegisterEvent = function() end, UnregisterEvent = function() end, UnregisterAllEvents = function() end,
		CreateTexture = function() local t = widget("Texture") made[#made + 1] = t return t end,
		CreateFontString = function() local f = widget("FontString") made[#made + 1] = f return f end,
	}
	return setmetatable(w, { __index = function(_, name)
		if not Widget(name) then Unknown(name) end
		return methods[name] or error("the stand-in lacks " .. name, 2)
	end })
end
UIParent = widget("Frame")
function CreateFrame(kind) local f = widget(kind) made[#made + 1] = f ARROW_FRAME = ARROW_FRAME or f return f end
Made = made
WC = {  Style = { FONT = { caption = "caption" }, PARCHMENT = {}, LABEL = {}, BRONZE = { 0.78, 0.66, 0.45 } } }
function WC.Style.Font(parent) return parent:CreateFontString() end
-- WC.Perf's traces (Perf.lua): each kept in TRACES, the arrow's way to write a plan's in DESCRIBE
TRACES, DESCRIBE = {}, {}
WC.Perf = { Trace = function(kind, record) TRACES[#TRACES + 1] = record end, Describe = function(kind, fn) DESCRIBE[kind] = fn end }
function WC.Provide(cap, name, impl) PROVIDED = impl end
-- the pins capability's route, kept: each call's lines and marks (nil lines: none)
ROUTES = {}
function WC.Has(cap, method) return cap == "pins" and method == "route" end
function WC.Use(cap)
    return { route = function(lines, marks) ROUTES[#ROUTES + 1] = { lines = lines or false, marks = marks } return true end }
end
issecretvalue = function(v) return type(v) == "table" and v.secret end
Player = { north = 0, west = 0, cont = 1, facing = 0, taxi = false }
function UnitPosition() return Player.north, Player.west, 0, Player.cont end
function GetPlayerFacing() return Player.facing end
function UnitOnTaxi() return Player.taxi end
function IsFalling() return Player.falling == true end
function IsInInstance() return Player.instance ~= nil, Player.instance or "none" end
Fight = false
function InCombatLockdown() return Fight end
function GetServerTime() return Player.time or 0 end
Clock = 0
function GetTime() return Clock / 1000 end
function GetTimePreciseSec() return Clock / 1000 end
function hooksecurefunc() end
function WC.Say() end
function debugprofilestop() Clock = Clock + 1 return Clock end
-- the runner's slice (Background.lua's WC.Slice: when it began, its ms, when the job running was given its turn):
-- RunJobs' own, each job's turn a slice; nothing outside it
SliceStart, SliceMs = nil, nil
function WC.Slice() if SliceStart then return SliceStart, SliceMs, SliceStart end end
-- one job's turn as the runner gives it, a slice of its own until stop -> whether the job is done
function Serve(j, stop)
	SliceStart, SliceMs = Clock, stop - Clock
	local ok, done = pcall(j, stop)
	SliceStart = nil
	if not ok then error(done, 0) end
	return done
end
Jobs, CombatJobs = {}, {}
function WC.Background(job, _, _, combat)
	CombatJobs[job] = combat and true or nil
	for _, j in ipairs(Jobs) do if j == job then return end end
	Jobs[#Jobs + 1] = job
end
-- the runner's turns: each job a slice in turn (a slice ends after `slice` clock reads), until all are done; in a fight
-- (Fight) only those that opted in (Background.lua's combat), the rest kept for its end
function RunJobs(slice)
	local paused = {}
	while #Jobs > 0 do
		local j = table.remove(Jobs, 1)
		if Fight and not CombatJobs[j] then paused[#paused + 1] = j
		else
			if not Serve(j, Clock + (slice or 1e9)) then Jobs[#Jobs + 1] = j end
		end
	end
	for _, j in ipairs(paused) do Jobs[#Jobs + 1] = j end
end
function SettleArrow(step, state, pending)
    return debug.getregistry().settle.run({
        step = function() step() end,
        state = state,
        limit = 120,
        pending = function()
            for _, job in ipairs(Jobs) do
                if not Fight or CombatJobs[job] then return "arrow job" end
            end
            if pending and pending() then return "arrow work" end
        end,
    })
end
function GetUnitSpeed() return Player.speed or 0, Player.run or 7, 0, Player.swim or 4.72 end
Enum = { UIMapType = { Continent = 2 }, FlightPathState = { Current = 0, Reachable = 1, Unreachable = 2 } }
Listed = {} -- the open flight map's nodes
C_TaxiMap = { GetAllTaxiNodes = function(m)
	local out = {}
	for _, n in ipairs(m == 1414 and Listed or {}) do out[#out + 1] = { nodeID = n, state = 1 } end
	return out
end }
Loaded = 0
UnitFactionGroup = function() return "test" end
C_AddOns = { LoadAddOn = function(name) if name == "WowCompanion_Travel" then Loaded = Loaded + 1 LOAD_TRAVEL() end end }
function CreateVector2D(x, y) return { x = x, y = y } end
Maps = {}
C_Map = {
	GetWorldPosFromMapPos = function(map, v)
		local m = Maps[map]
		if not m then return nil end
		return m.cont, { GetXY = function() return m.north0 - v.y * 1000, m.west0 - v.x * 1000 end }
	end,
	GetMapInfo = function(map)
		if map == 1414 then return { name = "Kalimdor", mapType = 2 } end
		return Maps[map].name and { name = Maps[map].name, mapType = 3, parentMapID = 1414 } or nil
	end,
	GetBestMapForUnit = function() return 3000 end,
}
