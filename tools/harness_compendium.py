"""Shared Compendium UI stand-in harness (setup(), GAME, SECRETS, CLAIMS, journal(), planted())."""
import os
from pathlib import Path
import random
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402
import harness_checklist as tc  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")
ADDON = os.path.join(ROOT, "addon", "Harvest_Checklist")
# the addon's files in the .toc's order, as the game loads them
with open(os.path.join(ADDON, "Harvest_Checklist.toc"), encoding="utf-8") as _toc:
    FILES = [line.strip() for line in _toc if line.strip().endswith(".lua")]
MAP, W, H = 7, 380.0, 260.0
# the planted world's walking maps: their cells' side (Grid's TILE over the stand-in's 64), and
# the share of MAP's width, from its west edge, the game puts on a neighbouring map
SAMPLE, WEST = 1600 / 3 / 64, 0.2

GAME = r"""
SHOWN, FRAMES, TIMERS, BUILT = {}, {}, {}, false
-- the frames that ever had an OnUpdate, in the order made (a frame's scripts table notes it): a frame
-- of the game (TICK) walks these, not every frame and region made
local UPDATERS, MADE, OWNER = {}, {}, {}
local Scripts = { __newindex = function(t, k, v)
	rawset(t, k, v)
	local f = OWNER[t]
	if k ~= "OnUpdate" or v == nil or not f or UPDATERS[f] then return end
	UPDATERS[f] = true
	local n, at = MADE[f], #UPDATERS + 1
	while at > 1 and MADE[UPDATERS[at - 1]] > n do at = at - 1 end
	table.insert(UPDATERS, at, f)
end }
local Region = {}
local function region(parent)
	local scripts = setmetatable({}, Scripts)
	local r = setmetatable({ parent = parent, w = 400, h = 300, text = "", shown = true, scripts = scripts }, Region)
	FRAMES[#FRAMES + 1] = r
	MADE[r], OWNER[scripts] = #FRAMES, r
	return r
end
-- where a frame was made among FRAMES
function MADEAT(f) return MADE[f] end
-- a frame of the game: each frame's OnUpdate (dt), in the order the frames were made (one made or
-- given its OnUpdate during the walk run in it when it comes after the one running), then (TICK) the
-- timers due. shown: only frames shown (their own shown, as a test's loop asked f:IsShown())
function TICK(dt, shown)
	UPDATE(dt, shown)
	local due = TIMERS
	TIMERS = {}
	for _, fn in ipairs(due) do fn() end
end
function UPDATE(dt, shown)
	local i, last = 1, 0
	while UPDATERS[i] do
		local f = UPDATERS[i]
		if MADE[f] > last then
			last = MADE[f]
			local u = f.scripts.OnUpdate
			if u and (not shown or f.shown) then u(f, dt) end
		end
		i = i + 1
	end
end
local PARTS = {}
local function part(s, name)
	local p = PARTS[s]
	if not p then p = {} PARTS[s] = p end
	local r = p[name]
	if not r then r = region(s) p[name] = r end
	return r
end
local methods = {
	GetWidth = function(s) return s.w end, GetHeight = function(s) return s.h end,
	SetWidth = function(s, w) s.w = w end, SetHeight = function(s, h) s.h = h end,
	SetSize = function(s, w, h) s.w, s.h = w, h end,
	GetFrameLevel = function(s) return s.level or (s.parent and s.parent:GetFrameLevel()+1) or 1 end,
	SetFrameLevel = function(s,level) s.level=level end,
	GetFrameStrata = function() return "MEDIUM" end,
	GetRect = function(s) return s:GetLeft(), s:GetBottom(), s:GetWidth(), s:GetHeight() end, GetEffectiveScale = function() return 1 end,
	SetAttribute = function(s, k, v) s.attrs = s.attrs or {} s.attrs[k] = v end,
	GetAttribute = function(s, k) return s.attrs and s.attrs[k] end,
	GetVerticalScroll = function() return 0 end, GetVerticalScrollRange = function() return 0 end,
	-- a font string's height: 12 a line, its words wrapped at its width when it wraps (none when it
	-- has no words); other regions 12
	GetStringHeight = function(s)
		if not s.fontString then return 12 end
		local u = s:GetUnboundedStringWidth()
		if u == 0 then return 0 end
		local lines = (not s.nowrap and (s.w or 0) > 0) and math.ceil(u / s.w) or 1
		if (s.maxLines or 0) > 0 then lines = math.min(lines, s.maxLines) end
		return lines * 12
	end,
	SetMaxLines = function(s, n) s.maxLines = n end,
	GetFont = function(s) return "font", 12 end,
	-- a font string's drawn width: its words' own, cut at the width it was given (none: never cut);
	-- other regions 50
	GetStringWidth = function(s)
		if not s.fontString then return 50 end
		local u = s:GetUnboundedStringWidth()
		return (s.w or 0) > 0 and math.min(u, s.w) or u
	end,
	GetUnboundedStringWidth = function(s) return s:GetUnboundedStringWidthForText(s.text) end,
	-- a line's own width, 6 a letter (colour codes and a letter's UTF-8 tail bytes none; a texture in
	-- the text, |Tpath:height:width:x|t, its own width and offset, as the game draws it: a coin)
	GetUnboundedStringWidthForText = function(_, text)
		local textures = 0
		local words = tostring(text or ""):gsub("|T[^|]*|t", function(t)
			local h, w, x = t:match("^|T[^:]*:(%d*):?(%d*):?(%-?%d*)")
			h, w, x = tonumber(h) or 0, tonumber(w) or 0, tonumber(x) or 0
			textures = textures + (w > 0 and w or h) + x
			return ""
		end)
		return #(words:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("[\128-\191]", "")) * 6 + textures
	end,
	GetText = function(s) return s.text end,
	SetText = function(s, t)
		s.text = t
		if type(t) == "string" and t ~= "" then SHOWN[#SHOWN + 1] = t end
		-- (a test's watch of the words set: book_replay's waits, without walking every frame a frame)
		if TEXTED then TEXTED(s, t) end
	end,
	GetTextColor = function() return 1, 1, 1 end,
	SetWordWrap = function(s, on) s.nowrap = not on end,
	SetFontObject = function(s, font) s.font = font end,
	SetAlpha = function(s, a) s.alpha = a end,
	GetTop = function() return 300 end, GetBottom = function() return 0 end, GetLeft = function() return 0 end,
	IsVisible = function(s) local f = s while f do if not f.shown then return false end f = f.parent end return true end,
	IsShown = function(s) return s.shown end,
	Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end,
	SetShown = function(s, v) s.shown = v and true or false end,
	IsMouseOver = function() return false end,
	SetClipsChildren = function(s, on) s.clips = on end,
	SetDesaturated = function(s, on) s.desat = on and true or false end,
	SetAtlas = function(s, name) s.atlas = name end,
	SetColorTexture = function(s, r, g, b, a) s.atlas, s.texture, s.colour = nil, nil, { r, g, b, a } end,
	SetTexture = function(s, file) s.atlas, s.texture = nil, file end,
	SetPoint = function(s, point, rel, _, x, y)
		-- every point's offset, however it is given ((point, x, y) or (point, frame, point, x, y))
		local px, py = x, y
		if type(rel) == "number" then px, py = rel, _ end
		s.pts = s.pts or {}
		s.pts[point] = { px or 0, py or 0 }
		if type(rel) == "table" then s.anchor = rel end
		if point == "TOPRIGHT" and type(rel) == "number" then s.rx, s.ry = rel, _ end
		if point == "CENTER" and type(x) == "number" then s.cx, s.cy = x, y end
		if point == "TOPLEFT" and type(x) == "number" then s.ox, s.oy = x, y end
	end,
	ClearAllPoints = function(s) s.pts = nil end,
	AddLine = function(_, t) if type(t) == "string" and t ~= "" then SHOWN[#SHOWN + 1] = t end end,
	GetParent = function(s) return s.parent end, SetParent = function(s, p) s.parent = p end,
	CreateTexture = function(s) return region(s) end,
	CreateFontString = function(s, n, layer, font)
		if n ~= nil and type(n) ~= "string" then error("bad argument #1 to 'CreateFontString' (string expected, got " .. type(n) .. ")", 2) end
		if layer ~= nil and type(layer) ~= "string" then error("bad argument #2 to 'CreateFontString' (string expected, got " .. type(layer) .. ")", 2) end
		if font ~= nil and type(font) ~= "string" then error("bad argument #3 to 'CreateFontString' (string expected, got " .. type(font) .. ")", 2) end
		local f = region(s)
		f.font, f.fontString, f.w = font, true, 0
		return f
	end,
	CreateLine = function(s) local l = region(s) l.line = true return l end,
	SetVertexColor = function(s, r, g, b, a) s.colour = { r, g, b, a } end,
	CreateAnimationGroup = function(s) return region(s) end, CreateAnimation = function(s) return region(s) end,
	-- a button's own parts, one each, as the game's (a new region at each ask made a row's every
	-- paint a frame: 28,000 in a world, which every walk of FRAMES then went through)
	GetNormalTexture = function(s) return part(s, "normal") end, GetPushedTexture = function(s) return part(s, "pushed") end,
	GetHighlightTexture = function(s) return part(s, "highlight") end, GetDisabledTexture = function(s) return part(s, "disabled") end,
	GetFontString = function(s) return part(s, "text") end,
	IsEnabled = function() return true end,
	SetScript = function(s, k, fn) s.scripts[k] = fn end,
	GetScript = function(s, k) return s.scripts[k] end,
	HookScript = function(s, k, fn)
		local was = s.scripts[k]
		s.scripts[k] = function(...)
			if was then was(...) end
			fn(...)
		end
	end,
}
-- a secret value handed to a frame (text, texture, rotation...) is one the addon never turned
-- into unknown (Game.lua's job): kept, and failed by the test (LEAKS)
LEAKS = {}
local rawtype, getmetatable, select = type, getmetatable, select
local function leak(k, a, b, ...)
	-- (none to leak until SECRETS has made one: a world that hides nothing makes none)
	if not SECRET_MADE then return end
	if rawtype(a) == "table" and getmetatable(a) == SECRET_MT then LEAKS[#LEAKS + 1] = k end
	if rawtype(b) == "table" and getmetatable(b) == SECRET_MT then LEAKS[#LEAKS + 1] = k end
	for i = 1, select("#", ...) do
		local v = (select(i, ...))
		if rawtype(v) == "table" and getmetatable(v) == SECRET_MT then LEAKS[#LEAKS + 1] = k end
	end
end
for k, fn in pairs(methods) do
	if k:match("^Set") or k == "AddLine" then
		methods[k] = function(s, ...)
			leak(k, ...)
			return fn(s, ...)
		end
	end
end
-- the events a frame hears, kept: a test delivers one to its hearers alone
methods.RegisterEvent = function(s, e) s.events = s.events or {} s.events[e] = true end
-- a method of the game's bare widgets (luagame.strict's Widget) this does not keep is a no-op that
-- still checks for leaked secrets, made once a name and kept with the methods (a closure made at each
-- call was garbage the game's own C methods never make, and the collector's work it caused landed in
-- the frames timed); a name no frame has reads nil, so a misspelt method fails as in the game. The
-- methods are the frames' __index itself: a function there was a call at every method a frame was asked
setmetatable(methods, { __index = function(_, k)
	if type(k) == "string" and Widget(k) then
		local noop = function(_, ...) leak(k, ...) end
		rawset(methods, k, noop)
		return noop
	end
end })
Region.__index = methods
function CreateFrame(kind, name, parent)
	assert(not (BUILT and parent), "a frame made with a parent once the tab is built")
	local f = region(parent)
	f.kind = kind
	if name then _G[name] = f end
	return f
end
function CreateFont(name) local f = region() _G[name] = f return f end
for _, font in ipairs({ "GameFontHighlight", "GameFontHighlightSmall", "GameFontNormal", "GameFontNormalSmall",
	"GameFontNormalLarge", "ChatFontNormal", "GameFontDisableSmall", "GameFontHighlightMed2", "GameFontHighlightLarge" }) do
	_G[font] = region()
end
GameTooltip = region()
function GameTooltip:SetOwner(owner) self.owner = owner end
function GameTooltip:IsOwned(owner) return self.owner == owner end
UIParent = region()
C_Timer ={ After = function(_, fn) TIMERS[#TIMERS + 1] = fn end }
date = os.date
NOW = 0
GetServerTime = function() return NOW end
-- the clock moves 1.5 ms a reading: a job of a few milliseconds a frame (the Compendium's places)
-- runs over several frames as in the game, never all in the frame that draws (the critique's
-- third round: a stand-in that solved every place at once hid a queue that stalled the list)
CLOCK = 0
debugprofilestop = function() CLOCK = CLOCK + 0.01 return CLOCK end
-- the game's seconds: the clock's (book_replay makes CLOCK the wall's own, a function)
GetTime = function() if type(CLOCK) == "number" then return CLOCK / 1000 end return CLOCK() end
InCombatLockdown = function() return false end
function RegisterStateDriver(frame, state, conditions)
    frame.drivers = frame.drivers or {}
    frame.drivers[state] = conditions
end
GetPhysicalScreenSize = function() return 1920, 1080 end
GetCursorPosition = function() return 0, 0 end
GetPlayerFacing = function() return 0 end
IsShiftKeyDown = function() return false end
CreateColor = function() return {} end
CreateVector2D = function(x, y) return { x = x, y = y } end
hooksecurefunc = function() end
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
issecretvalue = nil
Enum = { UIMapType = { Cosmic = 0, World = 1, Continent = 2, Zone = 3 }, FlightPathState = { Current = 0, Reachable = 1, Unreachable = 2 },
	FlightPathFaction = { Neutral = 0, Horde = 1, Alliance = 2 } }
FACTION_HORDE, FACTION_ALLIANCE = "Horde", "Alliance"
SLASH_CLEARTARGET1, SLASH_TARGET_EXACT1, SLASH_TARGET_MARKER1 = "/cleartarget", "/targetexact", "/tm"
-- the map's own lists' names (a world's journal holds their records): none of its flight points named, each point of
-- interest by its ID
C_TaxiMap = { GetTaxiNodesForMap = function() return {} end }
C_AreaPoiInfo = { GetAreaPOIInfo = function(map, id) return { name = "Point " .. id } end }
UnitClass = function() return "Warrior", "WARRIOR", 1 end
UnitFactionGroup = function() return "Horde" end
WowCompanion_Glyph = function(name) return "[" .. name .. "]" end
C_CVar = { GetCVar = function(name) return name == "nameplateMaxDistance" and "45" or "1" end }
-- the calendar: one holiday (event 141) on the 5th of the month it is set to, as the game names it
C_Calendar = { GetMonthInfo = function() return { month = 5, year = 2026, numDays = 31 } end,
	GetNumDayEvents = function(offset, day) return (offset == 0 and day == 5) and 1 or 0 end,
	GetDayEvent = function() return { eventID = 141, calendarType = "HOLIDAY", title = "Children's Week" } end }
C_QuestLog = { IsQuestFlaggedCompleted = function() return false end, GetTitleForQuestID = function() return nil end,
	ReadyForTurnIn = function(q) return q % 3 == 0 end, IsOnQuest = function(q) return q % 3 == 1 end,
	RequestLoadQuestByID = function() QUEST_ASKS = (QUEST_ASKS or 0) + 1 end,
	-- an objective's text as the game gives it, its count in it, in both of the game's shapes
	GetQuestObjectives = function(q) if q == 3 then return { { text = "2/8 Wolves slain" }, { text = "Boars slain: 1/4" } } end end }
-- a creature's tooltip: its name, then (every fourth) its title, or (the next) the level line the
-- title reader must leave alone; the rest give none (the item source names them)
TOOLTIP_UNIT_LEVEL = "Level %s"
C_TooltipInfo = { GetHyperlink = function(link)
	local id = tonumber(tostring(link):match("^unit:Creature%-0%-0%-0%-0%-(%d+)"))
	if not id or id % 4 > 1 then return nil end
	-- TIPS, a world's: the shapes the game's answers take besides the whole one (no second line,
	-- no lines, no lines table)
	if TIPS == "one" then return { lines = { { leftText = "Creature " .. id, type = 2 } } } end
	if TIPS == "empty" then return { lines = {} } end
	if TIPS == "bare" then return {} end
	return { lines = { { leftText = "Creature " .. id, type = 2 }, { leftText = id % 4 == 0 and ("Title " .. id) or "Level 5", type = 0 } } }
end }
C_Texture = { GetAtlasInfo = function() return nil end }
-- STICKS, while set: { { x, y } left, { x, y } right }
C_GamePad = { GetActiveDeviceID = function() return 0 end, GetDeviceMappedState = function() return STICKS and { sticks = STICKS } end,
	StickIndexToConfigName = function(i) return i == 0 and "Movement" or "Camera" end }
local LAYER = { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256, minScale = 1, maxScale = 1 } }
-- MAP a zone, its parent a continent, and a child zone of MAP's
C_Map = {
	GetMapWorldSize = function(map) if map == MAP or map == CHILD then return MW, MH end return 0, 0 end,
	GetMapInfo = function(map)
		if map == MAP then return { mapID = MAP, name = "Test Zone", mapType = 3, parentMapID = PARENT } end
		if map == CHILD then return { mapID = CHILD, name = "Test Child", mapType = 3, parentMapID = MAP } end
		if map == PARENT then return { mapID = PARENT, name = "Test Continent", mapType = 2, parentMapID = 0 } end
		if map == NEIGHBOUR then return { mapID = NEIGHBOUR, name = "Test Neighbour", mapType = 3, parentMapID = PARENT } end
	end,
	GetMapArtLayers = function(map) if map == MAP or map == CHILD or map == PARENT then return LAYER end end,
	GetMapArtLayerTextures = function() return {} end,
	-- Durotar's art: its overlays are the client's (MapOverlays.lua), drawn with nothing explored
	GetMapArtID = function(map) if map == MAP or map == CHILD then return 2169 end end,
	GetPlayerMapPosition = function(map) if map == MAP then return { x = 0.4, y = 0.6 } end end,
	GetBestMapForUnit = function() return MAP end,
	-- with WEST set (the planted world), MAP's ground west of it the game puts on NEIGHBOUR
	GetMapInfoAtPosition = function(map, x)
		if map == PARENT then return C_Map.GetMapInfo(MAP) end
		if map == MAP then return C_Map.GetMapInfo(WEST and x < WEST and NEIGHBOUR or MAP) end
	end,
	GetMapHighlightInfoAtPosition = function() return nil end,
	GetMapChildrenInfo = function(map) if map == MAP then return { C_Map.GetMapInfo(CHILD) } end return {} end,
	GetMapRectOnMap = function() return 0.2, 0.4, 0.2, 0.4 end,
	GetWorldPosFromMapPos = function() return 0, { x = 0, y = 0 } end,
	GetAreaInfo = function(area) return area == 14 and "Durotar" or nil end,
}
-- no walking maps installed (the planted world stands in for them in Sources.lua's place)
C_AddOns = {
	GetAddOnInfo = function(name) return name, nil, nil, false, "MISSING" end,
	LoadAddOn = function() return false, "MISSING" end,
}
MOUSE = false
WC = {
    House = { Pays = function(c, h) return math.floor(c * (h == "Neutral" and 0.85 or 0.95)) end },
	Saved = function(_, global) _G[global] = _G[global] or {} end,
	Mouse = function() return MOUSE end, ChatLink = function() return false end, Pointed = function() return nil end,
	IsFocused = function(page) return page:IsVisible() end,
	Has = function() return false end, Use = function() return {} end,
	Provide = function(cap, _, impl) PROVIDED[cap] = impl end,
	Safely = function(_, fn, ...) return fn(...) end,
	HasAtlas = function() return { width = 32, height = 32 } end, Module = function() return { On = function() end } end, Send = function() end,
	MarkFocusable = function() end, MarkIgnored = function() end, RereadCursor = function() end,
	HoldCursor = function(f) f.held = true end,
	AimCursor = function(_, b) SELECT(b) end, MarkIgnored = function(f) f.ignored = true end,
	Perf = { Wrap = function(_, fn) return fn end },
	Say = function(text) SAID[#SAID + 1] = text end,
	Window = { Menu = function() end },
	Companion = { LOG_KEEP = 300, window = function() return WINDOW end,
		AddTab = function(name, build) TABS[#TABS + 1] = { name = name, build = build } TAB = TAB or TABS[1] end },
	ScrollBar = { ROOM = 20, Build = function(parent) return CreateFrame("Frame", nil, parent) end },
}
TABS = {}
SAID = {}
PROVIDED = {} -- the capabilities the addon provides (Provide.lua)
UnitGUID = function(unit) return UNITGUIDS and UNITGUIDS[unit] end
-- the Agent's row of views (WindowKeys.lua): its body under it, the chosen one lit
function WC.Window.Views(p, names, pick)
	local views = { body = CreateFrame("Frame", nil, p), names = names, pick = pick }
	function views:Paint(i, dim) self.lit, self.dim = i, dim end
	return views
end
-- WindowKeys' AimPage: the cursor on the shown page's first (pad.first), else on the window's tab
TABBUTTON = { scripts = {}, shown = true }
WC.Window.AimPage = function()
	local p = BOOKPAGE and BOOKPAGE.shown and BOOKPAGE or nil
	if not (p and p.pad) then return end
	SELECT(p.pad.first and p.pad.first() or TABBUTTON)
end
ITEM_QUALITY_COLORS = {}
C_Item = { IsItemDataCachedByID = function() return false end, GetItemNameByID = function(id) return id % 2 == 0 and ("Ware " .. id) or nil end, RequestLoadItemDataByID = function() end,
	GetItemQualityByID = function() return 1 end, GetItemIconByID = function() return 1 end,
	GetItemInfoInstant = function(id) return id, ({ "Consumable", "Trade Goods", "Weapon" })[id % 3 + 1] end }
C_Spell = { GetSpellName = function(id) return "Lesson " .. id end, GetSpellTexture = function() return 1 end }
C_CurrencyInfo = {}
C_CreatureInfo = { GetCreatureTypeInfo = function(id) return ({ [1] = { name = "Beast" }, [7] = { name = "Humanoid" }, [10] = { name = "Not specified" } })[id] end,
	GetClassInfo = function(id) return id == 1 and { className = "Warrior" } or nil end }
C_TradeSkillUI = { GetTradeSkillDisplayName = function(line) return ({ [165] = "Leatherworking", [356] = "Fishing", [185] = "Cooking" })[line] end }
C_QuestLine = { GetQuestLineInfo = function(q, map) if q == 5 then return { questLineName = "Line A" } end end }
UnitRace = function() return "Orc", "Orc", 2 end
GetBuildInfo = function() return "1.60.1", "71309", "Dec 1 2026", 16001 end
C_CurrencyInfo.GetCurrencyInfo = function(id) if id == 5 then return { name = "Honor", iconFileID = 1 } end end
FACTION_STANDING_LABEL4, FACTION_STANDING_LABEL5, FACTION_STANDING_LABEL6 = "Neutral", "Friendly", "Honored"
FACTION_STANDING_LABEL7, FACTION_STANDING_LABEL8 = "Revered", "Exalted"
local headTime
Harvest = {
	ErrorText = function(id) return HarvestDB and HarvestDB.messages and HarvestDB.messages[id] end,
	OpenLines = function() return {} end,
	On = function(fn) HARVEST_ON = function(rec, written)
		if rec.kind == "session" then headTime = rec.time end
		return fn(rec, written ~= false, Harvest.Model.Line(rec, rec.kind == "session" and 0 or GetServerTime() - (headTime or GetServerTime())))
	end end,
	Chunks = function() return HarvestDB and HarvestDB.seq or 0, HarvestDB and HarvestDB.chunks, HarvestDB and HarvestDB.install, HarvestDB and HarvestDB.manifest end,
	CharacterID = function() return HarvestCharacterDB and HarvestCharacterDB.id or "?" end,
}
CURSOR = nil
-- Blizzard's cursor: the button it is on, left and entered as it moves (SelectButton)
function SELECT(b)
	if CURSOR == b then return end
	local was = CURSOR
	CURSOR = b
	if was and was.scripts.OnLeave then was.scripts.OnLeave(was) end
	if b and b.scripts.OnEnter then b.scripts.OnEnter(b) end
end
""" + luagame.focus_lua()

# The game's secret values, as it gives them in a battleground, an instance or a fight: one only
# issecretvalue may look at; any other use (compare, join, index, arithmetic, length, call, a
# string of it) throws, as the game's do (a creature's tooltip text compared in a battleground,
# 2026-12-04). HIDE, a world's, names the calls whose every answer is secret (each leaf of a
# table answer); every call of the game's namespaces passes the wrapper.
# the client's encoding (the journal's checkpoint, written as a read ends)
GAME += luagame.ENCODING

SECRETS = r"""
local SECRET = {}
local function throw() error("a secret value used", 2) end
for _, k in ipairs({ "__index", "__newindex", "__call", "__concat", "__eq", "__lt", "__le", "__len", "__unm",
	"__add", "__sub", "__mul", "__div", "__mod", "__pow", "__tostring" }) do SECRET[k] = throw end
-- a secret's type is the type of what it hides, as the game's are ("string" for a hidden text):
-- a check of the type alone lets it through, as in the game
local KIND = setmetatable({}, { __mode = "k" })
local rawtype = type
issecretvalue = function(v) return rawtype(v) == "table" and getmetatable(v) == SECRET end
SECRET_MT = SECRET -- (the stand-in's leak check asks it directly: a call of issecretvalue an argument was most of a world)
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
HIDDEN = hide -- a value as the game hides it (a table: each leaf of it)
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
# the calls a world may hide (HIDE), all of the game's answers this addon reads but those that make
# a map a map (its size, type, art and the player's map: hidden, there is no map to draw)
HIDEABLE = ["C_TooltipInfo.GetHyperlink", "C_Item.GetItemInfo", "C_Item.GetItemNameByID", "C_Item.GetItemQualityByID", "C_Item.GetItemIconByID",
            "C_Item.GetItemInfoInstant", "C_QuestLog.GetTitleForQuestID", "C_QuestLog.IsQuestFlaggedCompleted",
            "C_QuestLog.ReadyForTurnIn", "C_QuestLog.IsOnQuest", "C_Spell.GetSpellName", "C_Spell.GetSpellTexture",
            "C_Map.GetPlayerMapPosition", "C_Map.GetMapInfoAtPosition",
            "C_Map.GetMapRectOnMap", "C_Map.GetWorldPosFromMapPos", "C_Map.GetMapChildrenInfo",
            "C_Map.GetMapHighlightInfoAtPosition", "C_Map.GetMapArtLayerTextures", "C_Map.GetMapArtID",
            "C_CVar.GetCVar", "C_Texture.GetAtlasInfo", "C_TaxiMap.GetTaxiNodesForMap", "C_AreaPoiInfo.GetAreaPOIInfo", "C_GamePad.GetDeviceMappedState", "UnitClass", "UnitFactionGroup",
            "GetPlayerFacing"]
TIP_SHAPES = ["whole", "one", "empty", "bare"]

# the Compendium, built hidden with the window as the game builds every tab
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

def journal(lua, M, rnd):
    """A random journal (test_checklist's sessions) as HarvestDB's chunks."""
    quests, npcs = list(range(1, 10)), list(range(1, 9)) + [50]  # 50: in no database
    chars = {c: {"class": rnd.choice([1, 11]), "race": rnd.choice([1, 2, 95]), "faction": rnd.choice(["Alliance", "Horde"])}
             for c in ("c1", "c2")}
    chunks, t = [], 1000
    for s in range(rnd.randint(1, 4)):
        c = rnd.choice(["c1", "c1", "c2"])
        head = dict(chars[c], kind="session", time=t, schema=7, character=c, level=rnd.randint(1, 12),
                    nameplateMaxDistance="45", nameplateShowFriendlyNpcs="1", nameplateShowEnemies="1", nameplateShowEnemyMinus="1", nameplateShowAll="1")
        lines = [M.Line(tc.to_lua(lua, head), 0)]
        for i in range(rnd.randint(5, 40)):
            r = tc.record(rnd, MAP, rnd.choice(npcs), rnd.choice(range(101, 105)), quests)
            if r["kind"] == "done" and i == 0:
                r["base"] = True
            lines.append(M.Line(tc.to_lua(lua, r), 1 + i))
        chunks.append("\n".join(lines))
        t += 1000
    return chunks, t


def planted(lua, M):
    """A journal built to hold every kind of thing the test requires, so its coverage never rests on
    luck: creatures 1 and 2 spoken to (2 a banker too, its quests one of each kind out of ID order:
    turned in, ready, to take), 3, 4, 6 (could be attacked), 12 (friendly, titled, never spoken
    to) and 50 sighted, 8 selling 30 wares (more than a section shows: its "All" door), 7 two lives
    seen over overlapping times that moved (where it roams, at least 2 at once), 9 a trainer seen
    only on the neighbouring map, its lessons read with a filter on."""
    head = {"kind": "session", "install": "A", "time": 1000, "schema": tc.SCHEMA, "character": "c1", "class": 1, "race": 2, "faction": "Horde",
            "level": 10, "events": {}, "nameplateMaxDistance": "45", "nameplateShowFriendlyNpcs": "1", "nameplateShowEnemies": "1", "nameplateShowEnemyMinus": "1", "nameplateShowAll": "1",
            "nameplateShowOffscreen": "1"}
    def sighted(n, x, y, reaction=5, attack=False):
        return dict(tc.CALM, kind="unit", via="plate", npc=n, level=5, **{"class": "normal"}, reaction=reaction, map=MAP, x=x, y=y,
                    attack=attack)
    recs = [
        {"kind": "dialog", "what": "gossip", "src": "npc", "id": 1, "map": MAP, "x": 300, "y": 300},
        {"kind": "dialog", "what": "gossip", "src": "npc", "id": 2, "map": MAP, "x": 700, "y": 300},
        {"kind": "dialog", "what": "banker", "src": "npc", "id": 2, "map": MAP, "x": 700, "y": 300},
        dict(sighted(3, 300, 700), ctype=7, uclass=1, pvp=True), dict(sighted(4, 700, 700), ctype=99, uclass=99),
        dict(sighted(6, 150, 500, reaction=2, attack=True), ctype=10),
        # Schema 29 freezes the plate at each look. An edge alone gives no occupancy.
        dict(tc.CALM, kind="edge", edge="in", npc=4, life=40, near=9, dead=False, loading=False, map=MAP, x=700, y=700, ms=0),
        *(dict(kind="at", map=MAP, x=x, y=y, sample=i, eligible=True, complete=True, loading=False,
               **{k: v for k, v in head.items() if k.startswith("nameplate")}, rows=[dict(tc.CALM, npc=4, life=40, near=9, dead=False, mine=False)])
          for i, (x, y) in enumerate(((700, 700), (701, 700), (700, 701)), 1)),
        {"kind": "offer", "src": "npc", "id": 1, "window": "gossip", "rows": []},
        {"kind": "done", "base": True, "add": "1"},
        {"kind": "log", "rows": [{"quest": 3, "state": "ready"}]},
        {"kind": "offer", "src": "npc", "id": 2, "window": "gossip", "rows": [{"quest": 5, "state": "offer", "frequency": 1,
                                                                             "repeatable": True, "trivial": True}]},
        # creature 2's page holds a quest of each kind out of ID order: 1 turned in there, 3 ready
        # in the log and shown ready in its list, 5 to take (what to do comes first)
        {"kind": "handin", "src": "npc", "id": 2, "quest": 1, "items": {104: 3}, "rewards": {105: 1}, "choices": {106: 1, 107: 2},
         "currencies": {5: 2}, "coin": 150, "xp": 900, "spells": "900", "skill": 5},
        {"kind": "turnin", "quest": 1, "xp": 950, "coin": 160},
        dict(tc.CALM, kind="unit", via="target", npc=3, level=5, **{"class": "normal"}, reaction=5, map=MAP, x=300, y=700,
             related=True, quests="3"),
        {"kind": "progress", "quest": 3, "objective": 1, "have": 2, "need": 8, "map": MAP, "x": 310, "y": 690},
        {"kind": "progress", "quest": 3, "objective": 2, "have": 1, "need": 4, "map": MAP, "x": 600, "y": 200},
        {"kind": "questmap", "map": MAP, "rows": [{"quest": 3, "x": 320, "y": 680, "type": 0}]},
        {"kind": "questline", "map": MAP, "rows": [{"quest": 5, "line": 77, "x": 700, "y": 300}, {"quest": 6, "line": 88, "x": 710, "y": 300}]},
        {"kind": "offer", "src": "npc", "id": 2, "window": "quest", "rows": [{"quest": 3, "state": "ready"}]},
        {"kind": "unit", "via": "plate", "npc": 50, "level": 5, "class": "normal", "reaction": 5, "map": MAP, "x": 500, "y": 500},
        # creature 60, only seen while a holiday (event 141) was on: the calendar's answers around it
        {"kind": "events", "events": {141: 235469}},
        {"kind": "dialog", "what": "gossip", "src": "npc", "id": 60, "map": MAP, "x": 560, "y": 440},
        {"kind": "events", "events": {}},
        # looked for where it was seen with the holiday off (Places' T.When: only then is it the holiday's)
        {"kind": "at", "map": MAP, "x": 560, "y": 441},
        {"kind": "at", "map": MAP, "x": 500, "y": 500},
        # a vein mined: an object Loot has a tally of (its page: what it gave, a rate an opening)
        {"kind": "loot", "window": "mine", "src": "object", "id": 31, "map": MAP, "x": 480, "y": 460, "items": {104: 2}},
        {"kind": "dialog", "what": "merchant", "src": "npc", "id": 8, "map": MAP, "x": 520, "y": 520},
        {"kind": "vendor", "npc": 8, "map": MAP, "x": 520, "y": 520, "reaction": 5,
         "rows": [dict({"item": 200 + i, "price": 5 + i, "stack": 5 if i == 0 else 1, "stock": -1, "usable": True},
                       **({"purchasable": False, "queststart": True} if i == 1 else {})) for i in range(30)]},
        # creature 7, two lives seen over times that overlap, each within every interaction
        # distance of two places 38 yd apart with measured speed (where it roams), at least 2 seen at once; a third
        # seen once, within every interaction distance of one place: a spot of a thing that moves (the
        # Stonelash Flayer's, which the maps pinned as stars over its ground, 2026-12-10)
        {"kind": "life", "life": 1, "npc": 7, "guid": "Creature-0-1-1-1-7-000000000A"},
        {"kind": "life", "life": 3, "npc": 7, "guid": "Creature-0-1-1-1-7-000000000C"},
        {"kind": "life", "life": 2, "npc": 7, "guid": "Creature-0-1-1-1-7-000000000B"},
        sighted(7, 250, 300, reaction=2, attack=True),
        # profession trainers (kind 2) whose lessons are Fishing's spells (7731, 7620: ProfessionSpells.lua,
        # the client's): their profession told by the spells
        {"kind": "trainer", "npc": 9, "map": 77, "x": 500, "y": 500, "filtered": True, "reaction": 5, "type": 2,
         "rows": [{"spell": 7731, "cost": 10, "level": 5, "state": "available"}]},
        {"kind": "trainer", "npc": 15, "map": MAP, "x": 660, "y": 660, "reaction": 5, "type": 2,
         "rows": [{"spell": 7620, "cost": 10, "level": 5, "state": "available"}]},
        # a class trainer (kind 0) teaching a Cooking spell (818): no profession trainer
        {"kind": "trainer", "npc": 16, "map": MAP, "x": 680, "y": 680, "reaction": 5, "type": 0,
         "rows": [{"spell": 818, "cost": 10, "level": 5, "state": "available"}]},
        # a trainer whose kind no record said: not checked yet
        {"kind": "trainer", "npc": 14, "map": MAP, "x": 640, "y": 640, "reaction": 5,
         "rows": [{"spell": 901, "cost": 10, "level": 5, "state": "available"}]},
        sighted(12, 450, 450),
        {"kind": "dialog", "what": "gossip", "src": "npc", "id": 13, "map": MAP, "x": 150, "y": 850},
        {"kind": "dialog", "what": "gossip", "src": "npc", "id": 13, "map": MAP, "x": 850, "y": 150},
    ] + [dict(tc.CALM, kind="edge", edge="near", npc=7, life=life, near=15, speed=2 if life in (1, 2) else 0,
              dead=False, loading=False, map=MAP, x=x, y=y, ms=0)
         for life, x, y in ((1, 200, 200), (2, 200, 400), (1, 300, 200), (2, 300, 400), (3, 700, 300))]
    lines = [M.Line(tc.to_lua(lua, head), 0)] + [M.Line(tc.to_lua(lua, r), 1 + i) for i, r in enumerate(recs)]
    return ["\n".join(lines)], 1000 + len(recs) + 10




# Loot's tallies as the Compendium reads them (WowCompanion_Loot's LootData, WC.LootData.Mob and
# .GroupMob): every creature its corpses, drops and skinning; an even one a group's kills too, apart
BOOK_LOOT = r"""
local function model(id, times)
	local body = { kind = "drop", label = "Drops", times = times, coin = 18, worth = 78 + id, missing = 1, drops = {
		{ id = 101, n = math.floor(times * 0.44), each = 12, basis = "vendor" }, { id = 102, n = 1 } } }
	local skin = { kind = "skin", label = "Skinning", times = times - 1, coin = 0, worth = 62, missing = 0,
		drops = { { id = 103, n = times - 2, each = 3, basis = "vendor" } } }
	return { id = id, corpses = times, missing = 1, worth = body.worth + skin.worth, included = { skin }, sections = { body, skin } }
end
-- what play gave (the Haul): kills, gathering and fishing this session and all time, a zone's
-- kills and fishing, an object's openings
time = time or function() return NOW or 0 end
local function run(key, n, c, items) return { key = key, n = n, c = c, i = items } end
local haul = {
	session = { at = (NOW or 0) - 3600, k = 12, runs = { run("kill", 12, 380, { [101] = { n = 9, q = 31 }, [103] = { n = 4, q = 40 } }),
		run("gather", 3, 0, { [104] = { n = 3, q = 6 } }), run("fish", 0, 0, {}), run("open", 0, 0, {}) } },
	all = { k = 90, runs = { run("kill", 90, 2400, { [101] = { n = 40, q = 120 }, [102] = { n = 1, q = 1 } }),
		run("gather", 14, 0, { [104] = { n = 14, q = 30 } }), run("fish", 5, 0, { [105] = { n = 5, q = 5 } }), run("open", 1, 40, {}) } } }
WC.LootData = { LootSamples = function(item, npc)
	local samples = {}
	if npc then
		for i, section in ipairs(model(npc,87).sections) do
			for _, d in ipairs(section.drops) do
				if not item or d.id == item then
					samples[#samples+1] = { type=i==1 and "drop" or "skin", npc=npc, item=d.id,
						drops=d.n, of=section.times, denominator="windows" }
				end
			end
		end
	end
	return samples
end, Mob = function(id) return model(id, 87) end,
	-- the catches on MAP by the areas the game named (Durotar, and one it names not)
	FishAreas = function(map) if map == MAP then return { [14] = 3, [99] = 1 } end return {} end,
	-- the same corpses as Mob's, nothing priced
	Corpses = function() return { times = 87, items = { [101] = { n = math.floor(87 * 0.44), q = 40 }, [102] = { n = 1, q = 1 } } } end,
	GroupMob = function(id) if id % 2 == 0 then return model(id, 12) end end,
	Drops = function(items, per)
		local out, total, missing = {}, nil, 0
		for id, r in pairs(items) do
			local value = id ~= 102 and 7 * id * r.q / per or nil
			if value then total = (total or 0) + value else missing = missing + r.q end
			out[#out+1] = { id = id, n = r.n, q = r.q, worth = value, basis = "vendor", each = value }
		end
		table.sort(out, function(a, b) return a.id < b.id end)
		return out, total, missing
	end,
	Haul = function(scope) return haul[scope] end,
	HaulHere = function(map) return run("here", 7, 20, { [101] = { n = 4, q = 9 }, [102] = { n = 1, q = 1 }, [103] = { n = 2, q = 2 },
		[104] = { n = 1, q = 1 }, [105] = { n = 1, q = 1 }, [106] = { n = 1, q = 1 }, [107] = { n = 1, q = 3 } }) end,
	Node = function(id) return { kind = "mine", n = 6, c = 0, i = { [104] = { n = 5, q = 9 } } } end }
-- Market's reads as the Compendium reads them (WowCompanion_Market's WC.Market): two houses, an
-- item read 30 times over 20 days with a gap, the newest read's listings; one in the bags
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
	HasItem = function(_, id) return id == 101 or id == 104 or id == 105 end,
	Items = function() return { 101, 104, 105 } end }
-- item 101: one worn, eleven in the bags, three more in the bank; item 104 a bag in a bag slot, nowhere
-- else (the game's plain count is the bags with everything equipped, a bag slot's too: measured)
if C_Item then C_Item.GetItemCount = function(id, bank) return id == 101 and (bank and 15 or 12) or id == 104 and 1 or 0 end end
GetInventoryItemID = function(unit, slot) return unit == "player" and (slot == 1 and 101 or slot == 32 and 104) or nil end
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 5
C_Container = C_Container or {}
C_Container.ContainerIDToInventoryID = function(bag) return 30 + bag end
C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 1 or 0 end
C_Container.GetContainerItemID = function() return 101 end
"""




def setup(seed, plant=False, claims=False, chunks=None, packs=False, closed=0, headless=False):
    """A world's game, journal and the Compendium built hidden: the Lua state, the calls it hides.
    claims: other players' records planted too (CLAIMS, as the data addon Compendium_EGLink holds
    them); chunks: the journal given (else a random one, or the planted one); packs: the real data
    addons loaded (Compendium_EGLink, Compendium_DropTables: tools/test_data_coverage.py); closed:
    that many chunks more, each a session begun and closed (a reload's: tools/test_map_look.py)."""
    rnd = random.Random(seed)
    lua = luagame.runtime()
    luagame.strict(lua)
    g = lua.globals()
    g.MAP, g.CHILD, g.PARENT, g.NEIGHBOUR, g.MW, g.MH = MAP, 9, 1, 77, W, H
    g.SEED = rnd.randrange(1 << 30)
    lua.execute(GAME)
    # a random world: half of them with some of the game's answers secret (a battleground's,
    # an instance's), and a creature's tooltip in any of the shapes the game gives
    hidden = []
    if not plant and rnd.random() < 0.5:
        hidden = HIDEABLE if rnd.random() < 0.25 else [n for n in HIDEABLE if rnd.random() < 0.4]
    g.HIDE = lua.table_from({n: True for n in hidden})
    g.TIPS = "whole" if plant else rnd.choice(TIP_SHAPES)
    lua.execute(SECRETS)
    engine = Path(CORE, "Engine.lua").read_text(encoding="utf-8")
    lua.execute("function WC.InCombat() return InCombatLockdown and InCombatLockdown() == true or false end\nWC.AfterCombat = WC.AfterCombat or function(fn) fn() end")
    for name in ("ChildFrame", "ObjectiveName", "CombatOff"):
        part = re.search(r"(?ms)^(\s*)function WC\.%s\(.*?^\1end$" % name, engine)
        lua.execute(part.group(0))
    lua.execute(Path(CORE, "Background.lua").read_text(encoding="utf-8"))
    # The synthetic clock advances 10 microseconds per probe under the actual frame budget.
    # a background job that throws is a problem of Core's (Board.lua): here, the test's failure
    lua.execute("WC.Problem = WC.Problem or function(text) error(text, 0) end")
    lua.execute(Path(CORE, "ItemNames.lua").read_text(encoding="utf-8"))
    lua.execute(Path(CORE, "Style.lua").read_text(encoding="utf-8"))
    lua.execute(Path(CORE, "LiveValue.lua").read_text(encoding="utf-8"))
    luagame.rows(lua)
    # money as plain copper, the tests' words for it (as harness_counter's); Style's own kept as STYLE_MONEY
    lua.execute('STYLE_MONEY = WC.Style.Money WC.Style.Money = function(c) return math.floor(c + 0.5) .. "c" end')
    lua.execute(Path(CORE, "Nav.lua").read_text(encoding="utf-8"))
    lua.execute(Path(CORE, "Chart.lua").read_text(encoding="utf-8"))
    lua.execute(Path(CORE, "Aim.lua").read_text(encoding="utf-8"))
    lua.execute(Path(CORE, "Pages.lua").read_text(encoding="utf-8"))
    M = lua.execute(Path(ROOT, "addon", "Harvest", "Model.lua").read_text(encoding="utf-8"), name="@Model.lua")
    if plant:
        chunks, now = planted(lua, M)
        # walking maps: ground everywhere, the game putting MAP's west on a neighbouring map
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
    # WoW Companion: Pins, present with nothing in it: the aim's button is offered (its words drawn)
    g.WCPins = lua.table()
    lua.execute(BOOK_LOOT)
    if claims:
        lua.execute((Path(ROOT) / "addon/WowCompanion_Items/Items.lua").read_text(encoding="utf8"))
        lua.execute(CLAIMS)
    for pack in ("Compendium_EGLink", "Compendium_DropTables") if packs else ():
        with open(os.path.join(ROOT, "addon", pack, pack + ".toc"), encoding="utf-8") as toc:
            for line in toc:
                if line.strip().endswith(".lua"):
                    lua.execute(Path(ROOT, "addon", pack, line.strip()).read_text(encoding="utf-8"))
    # each file under its own name, as the game names it in an error (and a test's debug.getinfo)
    run = lua.eval("function(text, name) return assert(loadstring(text, '@' .. name))() end")
    for name in FILES:
        if headless and name == "BookMap.lua":
            break
        text = Path(ADDON, name).read_text(encoding="utf-8")
        if name == "Grid.lua":
            lua.execute("HarvestChecklist = HarvestChecklist or {}")
        run(text, name)
    # the walking maps' stand-in in Sources.lua's place (their reader is tools/test_walkmaps.py's)
    lua.execute("if WALK then for k, v in pairs(WALK) do HarvestChecklist.Sources[k] = v end end")
    if not headless:
        lua.execute(BUILD)
    if claims:
        for name in ("CompendiumEGLink", "CompendiumDropTables"):
            reindex(lua, name)
    return lua, hidden


def reindex(lua, name):
    from data.compendium_index import project
    pack = lua.globals()[name]
    rows = {k: dict(pack[k].items()) for k in ("npc", "object", "quest", "mob", "item", "vendor", "trainer", "loot") if pack[k]}
    pack.index = lua.table_from(project(name, rows), recursive=True)


# Other players' records, as the data addon Compendium_EGLink holds them (tools/data/eglink_pack.py's
# fields): 900 a vendor Harvest never met, its shop read by them; 901 a creature they killed
# (where they stood as it died), never seen by us; 8 the planted journal's vendor (seen, its shop
# read whole by us), their read of it holding one ware ours lacks and one ours holds
CLAIMS = r"""
CompendiumEGLink = { npc = {}, object = {}, quest = {}, vendor = {}, trainer = {}, loot = {}, lootOf = {}, flight = {}, route = {}, item = {}, also = {},
	builds = { "1.60.1.71139" }, repo = "JIVESCORP/eg-link-output-wowf", commit = "c0ffee", product = "wowf",
	credit = "Data from Efficient Games (https://efficient.games), licensed under CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/)." }
local m = MAP
CompendiumEGLink.npc[900] = "Claimed Vendor\tGeneral Goods\tH\t30\t30\t0\tHumanoid\tblackMarketAuctioneer;merchant;trainer\t" .. m .. ",550,560\t\t\t1\t2\t1\t3\t\tH5"
-- its ware priced at three standings (friendly, ours by its reaction H5, cheaper), its lesson needing
-- Leatherworking (line 165) 15
-- (limited, 7 at most in stock, and costing two of item 2589 and ten of currency 5 besides coin)
CompendiumEGLink.vendor[900] = "i159,5,1,7,30/27/25//,i2589x2+c5x10+c6x3+i77x1\t1\t3"
-- items by their names, as WowCompanion_Items packs the game's (tools/items.py)
-- (and 200, the seen vendor's ware "Ware 200", in their records too: a thing named by the words, and its
-- seller selling them)
WowCompanionItems.data = "\n159\tClaimed Cloth\t\t\t0\n200\tWare 200\t\t\t0\n2589\tClaimed Clam Bag\t\t\t0\n2934\tWolf Pelt\t\t\t0\n"
CompendiumEGLink.item[200] = "8\t"
-- creatures 3 and 4 seen by us too: theirs a Beast (ours a Humanoid, named, and one the game names
-- nothing for)
CompendiumEGLink.npc[3] = "Seen Three\t\t\t5\t5\t0\tBeast\t\t\t\t\t\t\t1\t1\t\t"
CompendiumEGLink.npc[4] = "Seen Four\t\t\t5\t5\t0\tBeast\t\t\t\t\t\t\t1\t1\t\t"
CompendiumEGLink.trainer[900] = "2153,0,165,15,/50///;2094,34,40,1,////\t1\t3"
CompendiumEGLink.npc[901] = "Claimed Wolf\t\t\t10\t12\t1\tBeast\t\t\t\t\t\t\t1\t2\t" .. m .. ",400,400;" .. m .. ",420,410\tH2"
CompendiumEGLink.npc[8] = "Seen Vendor\t\tH\t30\t30\t0\tHumanoid\tmerchant;binder\t" .. m .. ",520,520\t\t\t1\t\t1\t4\t\tH5"
CompendiumEGLink.vendor[8] = "WARES\t1\t4"
-- a vendor others opened the window of at one point, which Harvest glimpses once far off (its place
-- ours none, or ground wide round it)
CompendiumEGLink.npc[907] = "Glimpsed Vendor\t\tH\t30\t30\t0\tHumanoid\tmerchant\t" .. m .. ",600,600\t\t\t1\t\t1\t4\t\tH5"
-- a quest of theirs: given at the claimed vendor, handed in at the seen one, asking three of the
-- wolf and two of an item, giving an item, before quest 778
CompendiumEGLink.quest[777] = "Claimed Errand\t12\t9\t14\t778\t2;95\tmonster,901,3;item,159,2\t250\t1450\t2589,1\t\tH\t1\tn900\tn8\t"
-- both on the zone's map by their zones (the pack's index, eglink_pack's area_maps)
-- 778 of an area within the zone (area 14): it says the area; 1000 to 1299 none of theirs records
-- (a zone of hundreds: only the rows painted ask the game for their titles)
local many = { "777", "778@14" }
for q = 1000, 1299 do many[#many + 1] = tostring(q) end
CompendiumEGLink.zoneQuests = { [m] = table.concat(many, ";") }
CompendiumEGLink.quest[778] = "Claimed Errand Two\t13\t9\t\t\t95\t\t\t\t\t\tA\t1\t\t\t777"
-- (the characters who took 777, 3 of 2 players', had done quest 1000 before it)
CompendiumEGLink.also[777] = "3\t2\t1\t1000"
-- item 159: sold by the claimed vendor, dropped by the wolf (2 of 5 looted), from a clam they
-- opened (an object Harvest never saw: it becomes an unseen entry no list holds), from an object
-- they record nothing else of (no entry: a row with its ID), and from a container item; the wolf's
-- corpses in groups a way of their own
CompendiumEGLink.item[159] = "900\tnpc:901;npc:901|group;npc:901|quest;object:903;object:904;item:2589;fishing:" .. m .. ";fishing:" .. m .. "|luremaster:2"
CompendiumEGLink.loot["npc:901|group"] = "3,0,0,3\t159,1,1\t1\t2"
-- (the wolf's corpses: 12 died, 2 empty, 1 the game said nothing of; its two drops of 159 held 6)
CompendiumEGLink.loot["npc:901"] = "12,2,1,5\t159,2,6\t1\t2"
CompendiumEGLink.object[903] = "Claimed Clam\t3\t\t" .. m .. ",450,450\t\t\t1\t2"
CompendiumEGLink.loot["object:903"] = "0,0,0,7\t159,1,1\t1\t2"
-- (three drops, one in a slot several shared: the other two held 4)
CompendiumEGLink.loot["object:904"] = "0,0,0,3\t159,3,4,1\t1\t2"
CompendiumEGLink.loot["item:2589"] = "0,0,0,4\t159,4,1\t1\t2"
CompendiumEGLink.loot["fishing:" .. m] = "0,0,0,6\t159,2,2\t1\t2"
CompendiumEGLink.loot["fishing:" .. m .. "|luremaster:2"] = "0,0,0,3\t159,1,1\t1\t2"
-- (on its quests: 20 corpses over two quests; 777 asks for 159, its own counts 6 died, 1 empty, 1
-- unknown, 3 of 4 windows held 159; 778 asks for nothing)
-- (and 3000, a quest item by EG Link's flag that no quest's own counts here hold)
CompendiumEGLink.loot["npc:901|quest"] = "20,0,0,20\t159,8,8;2934,5,5;3000,2,2,0,1\t1\t2"
CompendiumEGLink.lootQuest = { ["npc:901|quest"] = "777:6,1,1,4:159,3,3/778:14,0,0,16:159,5,5" }
CompendiumEGLink.lootOf["npc:901"] = ";|group;|quest"
CompendiumEGLink.lootOf["object:903"] = ""
CompendiumEGLink.lootOf["object:904"] = ""
CompendiumEGLink.lootOf["item:2589"] = ""
-- flight masters: the claimed vendor at node 5, the seen vendor at node 6; one route between them
CompendiumEGLink.flight[900] = "5"
CompendiumEGLink.flight[8] = "6"
CompendiumEGLink.route[5] = "6,100////,95,5-6,1,2"
-- Forever Drop Tables' counts (tools/data/droptables_pack.py's fields): the wolf 901 too, 2 of its 10
-- corpses from the beta; 902 a creature only they counted, killed in one cell of their grid, skinned
CompendiumDropTables = { mob = {}, item = {}, repo = "valcheffnet/DropTables", commit = "c0ffee", built = 0, submissions = 1,
	imports = { { id = "blackthornes-mit", name = "A beta harvest", licence = "MIT" } },
	credit = "Forever Drop Tables contributors, https://github.com/valcheffnet/DropTables; CC BY-SA 4.0" }
-- (alone: 7 killed, 6 lootable, 6 opened, 40 copper in 5 of them, 159 twice, 4 in all; the rest in groups)
CompendiumDropTables.mob[901] = "10	12	10,9,8,50,6,7,6,6,40,5	159,3,6			" .. m .. ",1260,10	" .. m .. ",10	2,10	159,2,4"
CompendiumDropTables.mob[902] = "5	6	4,4,4,0,0,4,4,4,0,0	159,1,1	2	2934,2,2	" .. m .. ",1275,4	" .. m .. ",4	0,4	159,1,1"
CompendiumDropTables.item[159] = "901;902	"
CompendiumDropTables.item[2934] = "	902"
"""

