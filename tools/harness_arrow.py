"""Shared Arrow.lua game stand-in harness."""
from pathlib import Path
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402
from wowsim.client import _compile_cached  # noqa: E402

ARROW = os.path.join(os.path.dirname(HERE), "addon", "WowCompanion_Nav", "Arrow.lua")
STAND_IN = r"""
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
		RegisterEvent = function() end, UnregisterAllEvents = function() end,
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
function WC.Saved(addon, global) _G[global] = _G[global] or {} end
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
"""


def game(lua):
    """The game as the arrow asks it, stood in for in lua (crates/wc-nav/tests/walk.rs runs the arrow on it too)."""
    luagame.strict(lua)
    lua.execute(STAND_IN)


def shipped_mesh():
    import base64
    import zlib
    lua = luagame.runtime()
    lua.execute("function _SIM_COMPILE(src, name) local fn, err = loadstring(src, name) return fn, err or '' end")
    game(lua)
    addon = Path(os.path.dirname(os.path.dirname(ARROW)))
    travel = addon / "WowCompanion_Travel"
    for name in ("TravelData.lua", "Travel.lua", "Plan.lua", "Walk.lua"):
        _compile_cached(lua, travel / name, name)()
    _compile_cached(lua, Path(ARROW), "Arrow.lua")()
    g = lua.globals()
    loaded = {"loads": 0, "inflates": 0, "ms": 0.0}

    def load(name):
        t = luagame.cpu_ms()
        file = "Tiles.lua" if "_" in name[len("WowCompanion_Walk"):] else "Map.lua"
        _compile_cached(lua, addon / name / file, f"{name}/{file}")()
        loaded["loads"] += 1
        loaded["ms"] += luagame.cpu_ms() - t

    def inflate(s):
        t = luagame.cpu_ms()
        b = zlib.decompress(base64.b64decode(s))
        loaded["inflates"] += 1
        loaded["ms"] += luagame.cpu_ms() - t
        return b

    g.WC.Travel.Game = lua.table(CanLoad=lambda name: (addon / name).is_dir(),
                                 LoadAddOn=load, Inflate=inflate)
    return lua, loaded


def moving_cold_start(chart):
    """Cold start while moving, in combat, or over a tooltip must never deadlock on single-floor ground,
    while stacked multi-floor spots still require a verified height fix."""
    lua, _ = shipped_mesh()
    lua.globals().WowCompanionNavKnown = lua.table_from({node: True for node in chart})
    lua.execute("""
        local T, p = WC.Travel, Player
        local sx, sy, sz = -6830.1, 742.5, 42.3
        local tx, ty, tz = -1197.21, 29.71, 176.95
        Maps[4100] = { name = "Tal", cont = 1, north0 = tx, west0 = ty }
        ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
        ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
        local hold = {}
        while not T.Load(1, sx, sy, hold) do end
        while not T.Load(1, tx, ty, hold) do end

        -- 1. Riding continuously across 4-frame Harvest.Height: works in BOTH OnUpdate orders
        for _, heightBeforeArrow in ipairs({ true, false }) do
            local pending
            Harvest = { Height = function(cb)
                pending = { cb = cb, n = 0 }
                return true
            end }
            p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
                1, sx, sy, 0, 14, 14, 4.72, false, false, 1000
            PROVIDED.aim(4100, 0, 0, "Tal", { z = tz })
            local gotRoute = false
            for f = 1, 90 do
                Clock = Clock + 16.667
                p.north = p.north - 0.12 -- riding at ~7.2 yd/s
                local function tickHeight()
                    if pending then
                        pending.n = pending.n + 1
                        if pending.n >= 4 then
                            local cb = pending.cb
                            pending = nil
                            cb(sz, 0.05, { c = 1, x = p.north, y = p.west, z = sz, ze = 0.05 })
                        end
                    end
                end
                if heightBeforeArrow then
                    tickHeight()
                    ARROW_FRAME:OnUpdate(1 / 60)
                else
                    ARROW_FRAME:OnUpdate(1 / 60)
                    tickHeight()
                end
                RunJobs(3)
                local _, m, h = WC.Arrow.Display()
                if m == "route" and h then gotRoute = true break end
            end
            assert(gotRoute, "moving cold start deadlocked (heightBeforeArrow=" .. tostring(heightBeforeArrow) .. ")")
            PROVIDED.release()
        end

        -- 2. Single-floor ground while height is blocked by combat/tooltip: defers height and plans immediately
        for _, why in ipairs({ "fight", "tooltip" }) do
            Harvest = { Height = function() return false, why end }
            p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
                1, sx, sy, 0, 14, 14, 4.72, false, false, 1000
            PROVIDED.aim(4100, 0, 0, "Tal", { z = tz })
            local gotRoute = false
            for _ = 1, 90 do
                Clock = Clock + 16.667
                ARROW_FRAME:OnUpdate(1 / 60)
                RunJobs(3)
                local _, m, h = WC.Arrow.Display()
                if m == "route" and h then gotRoute = true break end
            end
            assert(gotRoute, "single-floor start deadlocked when Harvest.Height returned " .. why)
            PROVIDED.release()
        end

        -- 3. Multi-floor stacked spot while height is blocked by combat: MUST NOT route blindly
        local fx, fy = -2064.300048828125, -369.3000183105469
        while not T.Load(1, fx, fy, hold) do end
        Harvest = { Height = function() return false, "fight" end }
        p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
            1, fx, fy, 0, 0, 14, 4.72, false, false, 1000
        PROVIDED.aim(4100, 0, 0, "Tal", { z = tz })
        for _ = 1, 15 do
            Clock = Clock + 16.667
            ARROW_FRAME:OnUpdate(1 / 60)
            RunJobs(3)
        end
        local a, m, h = WC.Arrow.Display()
        assert(a.why == "floors" and not a.height and m ~= "route" and not h,
            "stacked multi-floor start routed blindly during combat: " .. tostring(m))
        PROVIDED.release()
    """)
    print("ok   Moving cold-start height (both frame orders), combat/tooltip single-floor fallback, and multi-floor safety")
