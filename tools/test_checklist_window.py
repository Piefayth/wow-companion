"""Every word the Compendium tab shows, drawn and read back (python -I
tools/test_checklist_window.py [worlds] [seed]; needs `pip install lupa`).

Nothing is ever called complete, done or finished (the player, 2026-12-02), and the tab is spare
with words (the player, 2026-12-02: "too many words everywhere"): no "not on this map", no "again",
no cut-off text (an ellipsis), no count of a zone's questions. The rules are about what the player
sees, so this draws it: the real Style.lua and the whole of Harvest_Checklist load under Lua 5.1 on
a stand-in of the game's frames that keeps every text set on them. Each world is a random journal
of Harvest's records (tools/test_checklist.py's generator) on one zone; half of them hide some of the
game's answers (a battleground's secret values) and give a creature's tooltip in any shape. The
Compendium is walked as a player would (BOOK below: every place on the stack, the cursor down every
row, every row pressed in and back out, the Map, the search, at the three window sizes, with the
controller and the mouse). No text shown may hold those words; the first
world is planted (planted()) so every kind of thing is there whatever the seed; no frame is made
with a parent once the tab is built (WC.ChildFrame); no secret value of the game's reaches a frame;
the maps' palette is held to floors (contrast()).
"""
import itertools
import multiprocessing
import os
from pathlib import Path
import random
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import test_checklist as tc  # noqa: E402 (the journal and database generators)

ROOT = os.path.join(HERE, "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")
ADDON = os.path.join(ROOT, "addon", "Harvest_Checklist")
# the addon's files in the .toc's order, as the game loads them
with open(os.path.join(ADDON, "Harvest_Checklist.toc"), encoding="utf-8") as _toc:
    FILES = [line.strip() for line in _toc if line.strip().endswith(".lua")]
BANNED = re.compile(r"\b(complete|completed|done|finished)\b", re.I)
WORDY = re.compile(r"not on this map|\bagain\b|\.\.\.|\u2026|questions in this zone|\d+ open, \d+ answered", re.I)
MAP, W, H = 7, 380.0, 260.0
# the planted world's walking maps: their cells' side (Grid's TILE over the stand-in's 64), and
# the share of MAP's width, from its west edge, the game puts on a neighbouring map
SAMPLE, WEST = 1600 / 3 / 64, 0.2

GAME = r"""
SHOWN, FRAMES, TIMERS, BUILT = {}, {}, {}, false
local Region = {}
local function region(parent)
	local r = setmetatable({ parent = parent, w = 400, h = 300, text = "", shown = true, scripts = {} }, Region)
	FRAMES[#FRAMES + 1] = r
	return r
end
local methods = {
	GetWidth = function(s) return s.w end, GetHeight = function(s) return s.h end,
	SetWidth = function(s, w) s.w = w end, SetHeight = function(s, h) s.h = h end,
	SetSize = function(s, w, h) s.w, s.h = w, h end,
	GetFrameLevel = function() return 1 end, GetEffectiveScale = function() return 1 end,
	GetFrameStrata = function() return "MEDIUM" end,
	GetRect = function(s) return s:GetLeft(), s:GetBottom(), s:GetWidth(), s:GetHeight() end,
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
	GetUnboundedStringWidthForText = function(_, t) return #t * 6 end,
	-- a line's own width, 6 a letter (colour codes and a letter's UTF-8 tail bytes none)
	GetUnboundedStringWidth = function(s)
		return #(tostring(s.text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("[\128-\191]", "")) * 6
	end,
	GetText = function(s) return s.text end,
	SetText = function(s, t)
		s.text = t
		if type(t) == "string" and t ~= "" then SHOWN[#SHOWN + 1] = t end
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
	CreateTexture = function(s) return region(s) end, CreateFontString = function(s, _, _, font) local f = region(s) f.font, f.fontString, f.w = font, true, 0 return f end,
	CreateLine = function(s) local l = region(s) l.line = true return l end,
	SetVertexColor = function(s, r, g, b, a) s.colour = { r, g, b, a } end,
	CreateAnimationGroup = function(s) return region(s) end, CreateAnimation = function(s) return region(s) end,
	GetNormalTexture = function(s) return region(s) end, GetPushedTexture = function(s) return region(s) end,
	GetHighlightTexture = function(s) return region(s) end, GetDisabledTexture = function(s) return region(s) end,
	GetFontString = function(s) return region(s) end,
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
local function leak(k, ...)
	for i = 1, select("#", ...) do
		if issecretvalue and issecretvalue((select(i, ...))) then LEAKS[#LEAKS + 1] = k end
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
NOOPS = {}
-- a method of the game's (luagame.strict) this does not keep is a no-op that still checks for
-- leaked secrets; a name no frame has reads nil, so a misspelt method fails as in the game
Region.__index = function(s, k)
	if methods[k] then return methods[k] end
	-- a bare widget answers the client's widget methods; a frame made from a template its mixins' too
	if type(k) == "string" and (Widget(k) or (rawget(s, "template") and Known(k))) then
		-- one no-op a name, made once: a closure made at each call was garbage the game's own C
		-- methods never make, and the collector's work it caused landed in the frames timed
		local noop = NOOPS[k]
		if not noop then
			noop = function(_, ...) leak(k, ...) end
			NOOPS[k] = noop
		end
		return noop
	end
end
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
debugprofilestop = function() CLOCK = CLOCK + 1.5 return CLOCK end
-- the game's seconds: the clock's (book_replay makes CLOCK the wall's own, a function)
GetTime = function() if type(CLOCK) == "number" then return CLOCK / 1000 end return CLOCK() end
InCombatLockdown = function() return false end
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
C_MapExplorationInfo = { GetExploredMapTextures = function() return {} end }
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
	Mouse = function() return MOUSE end, ChatLink = function() return false end, Pointed = function() return nil end,
	Has = function() return false end, Use = function() return {} end,
	Provide = function(cap, _, impl) PROVIDED[cap] = impl end,
	Safely = function(_, fn, ...) return fn(...) end,
	HasAtlas = function() return { width = 32, height = 32 } end, Module = function() return { On = function() end } end,
	MarkFocusable = function() end, MarkIgnored = function() end, RereadCursor = function() end,
	HoldCursor = function(f) f.held = true end,
	AimCursor = function(_, b) SELECT(b) end, MarkIgnored = function(f) f.ignored = true end, IsFocused = function() return true end,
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
C_Item = { GetItemNameByID = function(id) return id % 2 == 0 and ("Ware " .. id) or nil end, RequestLoadItemDataByID = function() end,
	GetItemQualityByID = function() return 1 end, GetItemIconByID = function() return 1 end,
	GetItemInfoInstant = function(id) return id, ({ "Consumable", "Trade Goods", "Weapon" })[id % 3 + 1] end }
C_Spell = { GetSpellName = function(id) return "Lesson " .. id end, GetSpellTexture = function() return 1 end }
C_CurrencyInfo = { GetCoinTextureString = function(c) return c .. "c" end }
C_CreatureInfo = { GetCreatureTypeInfo = function(id) return ({ [1] = { name = "Beast" }, [7] = { name = "Humanoid" }, [10] = { name = "Not specified" } })[id] end,
	GetClassInfo = function(id) return id == 1 and { className = "Warrior" } or nil end }
C_TradeSkillUI = { GetTradeSkillDisplayName = function(line) return ({ [165] = "Leatherworking", [356] = "Fishing", [185] = "Cooking" })[line] end }
C_QuestLine = { GetQuestLineInfo = function(q, map) if q == 5 then return { questLineName = "Line A" } end end }
UnitRace = function() return "Orc", "Orc", 2 end
C_CurrencyInfo.GetCurrencyInfo = function(id) if id == 5 then return { name = "Honor", iconFileID = 1 } end end
FACTION_STANDING_LABEL4, FACTION_STANDING_LABEL5, FACTION_STANDING_LABEL6 = "Neutral", "Friendly", "Honored"
FACTION_STANDING_LABEL7, FACTION_STANDING_LABEL8 = "Revered", "Exalted"
local headTime
Harvest = { On = function(fn) HARVEST_ON = function(rec, written)
 if rec.kind == "session" then headTime = rec.time end
 return fn(rec, written ~= false, Harvest.Model.Line(rec, rec.kind == "session" and 0 or GetServerTime() - (headTime or GetServerTime()))) end end }
CURSOR = nil
-- Blizzard's cursor: the button it is on, left and entered as it moves (SelectButton)
function SELECT(b)
	if CURSOR == b then return end
	local was = CURSOR
	CURSOR = b
	if was and was.scripts.OnLeave then was.scripts.OnLeave(was) end
	if b and b.scripts.OnEnter then b.scripts.OnEnter(b) end
end
"""

# The game's secret values, as it gives them in a battleground, an instance or a fight: one only
# issecretvalue may look at; any other use (compare, join, index, arithmetic, length, call, a
# string of it) throws, as the game's do (a creature's tooltip text compared in a battleground,
# 2026-12-04). HIDE, a world's, names the calls whose every answer is secret (each leaf of a
# table answer); every call of the game's namespaces passes the wrapper.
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
type = function(v)
	if issecretvalue(v) then return KIND[v] end
	return rawtype(v)
end
local function hide(v)
	if rawtype(v) == "table" then
		local t = {}
		for k, x in pairs(v) do t[k] = hide(x) end
		return t
	end
	if v == nil then return nil end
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
for _, ns in ipairs({ "C_Map", "C_Item", "C_QuestLog", "C_Spell", "C_CurrencyInfo", "C_TooltipInfo", "C_MapExplorationInfo",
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
            "C_CurrencyInfo.GetCoinTextureString", "C_Map.GetPlayerMapPosition", "C_Map.GetMapInfoAtPosition",
            "C_Map.GetMapRectOnMap", "C_Map.GetWorldPosFromMapPos", "C_Map.GetMapChildrenInfo",
            "C_Map.GetMapHighlightInfoAtPosition", "C_Map.GetMapArtLayerTextures", "C_MapExplorationInfo.GetExploredMapTextures",
            "C_CVar.GetCVar", "C_Texture.GetAtlasInfo", "C_TaxiMap.GetTaxiNodesForMap", "C_AreaPoiInfo.GetAreaPOIInfo", "C_GamePad.GetDeviceMappedState", "UnitClass", "UnitFactionGroup",
            "GetPlayerFacing"]
TIP_SHAPES = ["whole", "one", "empty", "bare"]

# the Compendium, built hidden with the window as the game builds every tab
BUILD = r"""
BOOKPAGE = CreateFrame("Frame")
BOOKPAGE.shown = false
BOOKPAGE.host = { head = CreateFrame("Frame", nil, BOOKPAGE) }
SHOWN[#SHOWN + 1] = TABS[1].name
TABS[1].build(BOOKPAGE)
BUILT = true
"""
# The Compendium walked as a player would (player/research/compendium-navigation-design-2026-12-04.md):
# every place a mode opens, at the three window sizes with the controller and the default with the
# mouse: the trail says the stack (Home none), circle's word names the place behind, headings are
# never stops, Nearby holds every thing of its filter seen here under each heading nearest first,
# the cursor walks every row (one lit, the preview's map lighting its thing's spots), every row is
# pressed in and back out (the place it named, the trail one deeper, back to the same place with the
# cursor on the row it went in through, the list unchanged), a Thing's sections in one order with an
# "All" door past five rows; Home's tiles by line; a trail too long folds into "N more"; the Map
# (steps by direction, one cursor with its list, unwalked ground under fog); the preview's ease;
# records arriving keep the cursor and the rows; an aim lets go on arrival; the search typed.
BOOK = r"""
local C = HarvestChecklist
local page = BOOKPAGE
local UI, nav, M, B = C.BookUI, C.BookNav, C.BookM, C.Book
local function frames(n, dt)
	for _ = 1, n do
		for _, f in ipairs(FRAMES) do
			local u = f.scripts.OnUpdate
			if u then u(f, dt or 0.6) end
		end
		local due = TIMERS
		TIMERS = {}
		for _, fn in ipairs(due) do fn() end
	end
end
local problems, views = {}, {}
local function problem(...) problems[#problems + 1] = string.format(...) end
-- the page is one stop that walks its own cursor: Blizzard's is held on it in every direction,
-- so a d-pad press its bindings missed never moves it up onto the window's tabs (2026-12-04)
do
	local stop = BOOKPAGE.pad and BOOKPAGE.pad.first and BOOKPAGE.pad.first()
	if not (stop and stop.held) then problem("the Compendium's one stop does not hold the controller's cursor: it can leave for the tabs") end
end
-- the stop is shown at every place: Blizzard's cursor on a hidden button makes any QUEST_LOG_UPDATE
-- focus the world map (QuestMapFrame.lua's full update), a Lua error and the cursor suspended (2026-12-05)
function stopShown(where)
	local stop = BOOKPAGE.pad.first()
	if not stop:IsVisible() then problem("%s hides the Compendium's one stop, where Blizzard's cursor is", where) end
end
-- every creature and object a record of the journal names: all the Compendium may show
local saw = {}
for _, text in ipairs(HarvestDB.chunks) do
	C.Records.Read(text, function(rec)
		local id = rec.npc or rec.id
		if id then saw[(rec.src == "object" and "object:" or "npc:") .. id] = true end
	end)
end
local function inBook(f)
	local up = f
	while up do
		if up == page then return true end
		up = rawget(up, "parent")
	end
end
-- the rows a list lays out, in their order: each stop's painted button, else (out of view, no frame:
-- a list's frames are what its view holds) its row as laid out
local function shown()
	local out = {}
	for i = 1, #UI.stops do
		local s = UI.slotOf[i]
		out[i] = UI.painted[i] or { stop = i, item = UI.items[UI.stops[i]], line = s.line, col = s.col, lit = { shown = false }, unpainted = true }
	end
	return out
end
-- the painted rows held to the layout: every stop in view painted where its slot says, no frame
-- for a stop out of the view's reach, and never more row frames than the view's height holds
-- three times over (the view and a view either side; tiles a line of them a row's height)
local function painted(where)
	local h = UI.viewH()
	for i = 1, #UI.stops do
		local s, b = UI.slotOf[i], UI.painted[i]
		local inView = s.top + s.h > UI.vscroll and s.top < UI.vscroll + h
		if inView and not b then problem("%s: stop %d in view and not painted", where, i) end
		if b then
			if not b.shown then problem("%s: stop %d painted hidden", where, i) end
			local y = rawget(b, "oy")
			if y and math.abs(y + (s.top - UI.vscroll)) > 0.01 then problem("%s: stop %d painted at %s, its slot at %s", where, i, tostring(y), tostring(-(s.top - UI.vscroll))) end
		end
		if s.top > UI.vscroll + 2 * h + 1 and b then problem("%s: stop %d painted beyond the view's reach", where, i) end
	end
	local frames, perLine = 0, math.max(1, math.floor((UI.content:GetWidth() - 8) / 76))
	for _, b in ipairs(UI.rowPool) do if b.shown then frames = frames + 1 end end
	if frames > math.ceil(3 * h / 20 + 2) * perLine then problem("%s: %d row frames shown for a view %d high", where, frames, h) end
end
local function keys()
	local t = {}
	for _, b in ipairs(shown()) do t[#t + 1] = b.item.key end
	return table.concat(t, ",")
end
-- which rows a list holds (the rule: a press never changes which rows; popping back to a list that
-- depends on where the player stands sorts it again, the design's section 5)
local function held()
	local t = {}
	for _, b in ipairs(shown()) do t[#t + 1] = b.item.key end
	table.sort(t)
	return table.concat(t, ",")
end
local function under() return UI.items[UI.stops[UI.sel] or 0] end
-- frames until what the page shows has arrived (bounded: a stalled queue fails)
-- a run of rows, and a tile grid, never holds pictures and glyphs both (Style.IconKind; the player,
-- 2026-12-05)
local function unmixed(where)
	local kinds = {}
	for _, it in ipairs(UI.items) do
		if it.heading then kinds = {}
		elseif not it.note then
			local set = it.tile and "tile" or "row"
			local kind = it.atlas and WC.HasAtlas(it.atlas) and "glyph" or WC.Style.IconKind(it.icon)
			if kind then
				kinds[set] = kinds[set] or {}
				kinds[set][kind] = it.name
				if kinds[set].art and kinds[set].glyph then
					return problem("%s: one run holds a picture (%s) and a glyph (%s)", where, tostring(kinds[set].art), tostring(kinds[set].glyph))
				end
			end
		end
	end
end
local function settle(where)
	for _ = 1, 400 do
		if not C.BookFinding() then frames(1) unmixed(where) return end
		frames(1)
	end
	problem("%s: still finding after 400 frames", where)
end
-- the preview's lit pins (the chosen thing's, larger, never a shadow or the arrow) and ring
-- the preview's camera brought to rest (pins are placed where the view shows them)
local function rest()
	local E = C.BookEase.frame
	for _ = 1, 600 do
		if not E.scripts.OnUpdate then return end
		E.scripts.OnUpdate(E, 1 / 60)
	end
end
local function lit()
	rest()
	local n = 0
	-- a row's icon is placed by its middle too (Style.Icon), and is no pin
	local rows = {}
	for _, b in pairs(UI.rowPool) do rows[b.icon] = true end
	for _, f in ipairs(FRAMES) do
		if f.shown and rawget(f, "atlas") and rawget(f, "cx") and not rows[f] and f ~= UI.arrow and inBook(f) and not (f.colour and f.colour[1] == 0) and (f.w or 0) > 18 then n = n + 1 end
	end
	return n
end
local function want(it)
	if not (it and it.e and it.map == MAP and it.placed and UI.mini.w > 10) then return nil end
	if #it.placed.spots > 0 then return #it.placed.spots end
	-- an area alone is drawn as the area, no pin at its middle; a roaming one's icon on a patch
	return it.placed.weak and 1 or 0
end
-- the trail says the stack: each place's name, the last in the title face (the tool pages' header), folded only into "..."
local function trail(where)
	local got = {}
	for _, b in ipairs(UI.crumbs) do if b.shown then got[#got + 1] = b.text.text end end
	local names = {}
	for i = 1, nav:Depth() do names[i] = M.name(nav:Entry(i).place) end
	if nav:Depth() == 1 then
		-- Home's header is its name alone, no way back
		if #got ~= 1 or got[1] ~= names[1] then problem("%s: Home's header says %s", where, table.concat(got, " > ")) end
		if UI.back.shown then problem("%s: Home shows a back arrow", where) end
	else
		if got[1] ~= names[1] or got[#got] ~= names[#names] then
			problem("%s: the trail says %s for %s", where, table.concat(got, " > "), table.concat(names, " > "))
		end
		-- the tab's own name is never a crumb of its own places (the player, 2026-12-04: a tab saying
		-- its name again under itself); a tool's crumbs (another tab's) may name that tab
		local tool = false
		for i = 1, nav:Depth() do if nav:Entry(i).place.kind == "tool" then tool = true end end
		for _, t in ipairs(got) do
			if not tool and (t == "Compendium" or t == "COMPENDIUM") then problem("%s: the trail names the tab: %s", where, table.concat(got, " > ")) end
		end
		-- a draw that changes nothing leaves the trail's frames alone (the head stuttered)
		local moved = 0
		local saved = {}
		for _, b in ipairs(UI.crumbs) do
			saved[b] = { b.ClearAllPoints, b.text.SetText }
			b.ClearAllPoints = function(self, ...) moved = moved + 1 return saved[b][1](self, ...) end
			b.text.SetText = function(self, ...) moved = moved + 1 return saved[b][2](self, ...) end
		end
		C.BookRedraw()
		for b, s in pairs(saved) do b.ClearAllPoints, b.text.SetText = s[1], s[2] end
		if moved > 0 then problem("%s: a draw that changed nothing touched the trail %d times", where, moved) end
		if #got ~= #names then
			local folded = false
			for _, t in ipairs(got) do if t:find("^%d+ more$") then folded = true end end
			if not folded then problem("%s: the trail lost a crumb with no fold: %s", where, table.concat(got, " > ")) end
		end
	end
	-- the back prompt names the place behind (at Home, the window's close)
	local back
	for _, p in ipairs(page.pad.prompts()) do if p[1] == "PAD2" then back = p[2] end end
	local behind = nav:Under()
	local expect = behind and M.name(behind.place) or "Close"
	if not MOUSE and back ~= expect then problem("%s: circle says %s, the place behind is %s", where, tostring(back), expect) end
	if (page.pad.circle ~= nil) ~= (nav:Depth() > 1) then problem("%s: circle set %s at depth %d", where, tostring(page.pad.circle ~= nil), nav:Depth()) end
end
-- a thing's page: its sections in the design's order, a long one cut to its first rows and a door
local ORDER = { Creature = 0, Quest = 0, Item = 0, ["Availability evidence"] = 0, ["Made from"] = 0, Gives = 4, Asks = 4, ["For it"] = 5, Where = 7, Yours = 1, Price = 1, ["When it sells"] = 1, ["Used in"] = 5, Services = 1, Sells = 2, Teaches = 3, Quests = 4, Drops = 5, Gave = 5, ["Sold by"] = 2, ["Dropped by"] = 5,
	["Comes from"] = 5, ["Taught by"] = 3, ["Given by"] = 2, ["Handed in at"] = 3, ["To fill in"] = 6, In = 7, ["Seen in"] = 7,
	["Flies to"] = 2, ["Refused to open"] = 3, Encounter = 3, Made = 5, Crafted = 5, ["Where crafted"] = 5, ["Variants seen"] = 5 }
local doors = 0
local function thingPage(where)
	local was = 0
	for i, it in ipairs(UI.items) do
		if it.heading then
			local r = ORDER[(it.heading:gsub(" %(another character%)$", ""))]
			-- what it gives by each way, and a group's kills (the window design, 2.4)
			for _, give in ipairs({ "^Skinned", "^Herbs gathered", "^Mined", "^Pickpocketed", "^In a group$", "^While a quest", " from$" }) do
				if not r and it.heading:find(give) then r = 5 end
			end
			if not r then problem("%s: a section %q no page names", where, it.heading)
			elseif r < was then problem("%s: %s after a later section", where, it.heading) end
			was = r or was
			-- a section longer than its first rows ends in a door to all of them
			local n = 0
			for j = i + 1, #UI.items do
				if UI.items[j].heading then break end
				n = n + 1
			end
			local last = UI.items[i + n]
			if last and last.key == "all:" .. it.heading then
				doors = doors + 1
				if n ~= 6 then problem("%s: %s shows %d rows before its door", where, it.heading, n - 1) end
			end
		end
	end
end
local depthSeen = 0
-- One place's walk: the trail and circle's words, what a list holds and in what order, the cursor
-- down every stop with the preview's map on its thing, and a press on rows: cross in (the trail one
-- deeper, the page the place the row named), circle back out to the same place with the cursor on
-- the row it went in through, the list unchanged
local function check(where, press)
	settle(where)
	trail(where)
	painted(where)
	local p = nav:Top().place
	-- headings and notes are never stops
	for _, b in ipairs(shown()) do
		if b.item.heading or b.item.note then problem("%s: a heading %s is a stop", where, tostring(b.item.heading or b.item.note)) end
	end
	-- a list of this map's things holds every thing of its filter seen here
	if p.kind == "list" and p.set == "nearby" then
		local seenHere, listed = 0, 0
		for _, t in ipairs({ C.BookFacts().npcs, C.BookFacts().objects }) do
			for _, e in pairs(t) do if e.maps[MAP] and B.Holds(e, nav:Top().filter or "all") then seenHere = seenHere + 1 end end
		end
		local last, group
		local o = nav:Top().order
		for _, it in ipairs(UI.items) do
			if it.heading then last, group = nil, it.heading end
			-- (a thing new to the list since its order was taken goes after the rows held: the design's
			-- section 5, rows never moving under the cursor)
			local new = o and o.rank[it.key] and o.rank[it.key] > o.held
			if it.e and new then
				listed = listed + 1
			elseif it.e then
				listed = listed + 1
				if not saw[it.key:match("^%a+:%d+")] then problem("%s: row %s for a thing no record names", where, it.key) end
				if not it.e.maps[MAP] then problem("%s: %s listed here, never seen on the player's map", where, it.key) end
				if last and last.dist and it.dist and it.dist < last.dist - 1e-9 then problem("%s: %s nearer than the row above it under %s", where, it.key, tostring(group)) end
				last = it
			end
		end
		if listed ~= seenHere then problem("%s: %d things seen here, %d listed", where, seenHere, listed) end
		if listed > 0 then views[nav:Top().filter or "all"] = true end
	elseif p.kind == "list" and p.set == "todo" and #UI.stops > 0 then
		views.todo = true
	end
	if p.kind == "thing" then thingPage(where) end
	-- the cursor down every stop: one row lit, the preview's map on its thing
	local n = #UI.stops
	-- (Home's tiles are walked by line and column: its own check below)
	if n > 0 and not MOUSE and p.kind ~= "home" then
		while UI.sel > 1 do page.pad.move(0, -1) end
		for i = 1, math.min(n, 40) do
			if UI.sel ~= i then problem("%s: the cursor at %d, wanted %d", where, UI.sel, i) break end
			local litRows = 0
			for _, b in ipairs(shown()) do if b.lit.shown then litRows = litRows + 1 end end
			if litRows ~= 1 then problem("%s: %d rows lit", where, litRows) end
			local w = want(under())
			if w and lit() ~= w then problem("%s: %s chosen, %d lit pins, it stands at %d", where, under().key, lit(), w) end
			page.pad.move(0, 1)
		end
	end
	if not press then return end
	-- every row pressed (cross in, circle out)
	local before, id = held(), p.id
	for i = 1, math.min(n, 30) do
		local item = UI.items[UI.stops[i]]
		if item and item.act then
			-- a row's one action (the search box's typing) is no place: Find's own test types
		elseif MOUSE then
			-- (a row out of view is scrolled to, as the wheel would, and clicked)
			if not UI.painted[i] then UI.setScroll(UI.slotOf[i].top) end
			local b = UI.painted[i]
			if not b then problem("%s: stop %d not painted once scrolled to", where, i) break end
			b.scripts.OnClick(b, "LeftButton")
		else
			UI.choose(i)
			page.pad.cross()
		end
		local it = nav:Top().place.id ~= id and nav:Under() and nav:Under().cursor
		frames(1)
		if nav:Top().place.id ~= id then
			depthSeen = math.max(depthSeen, nav:Depth())
			trail(where .. " > " .. M.name(nav:Top().place))
			if nav:Top().place.kind == "thing" then thingPage(where .. " > " .. M.name(nav:Top().place)) end
			if not page.pad.circle then problem("%s: no circle back from %s", where, M.name(nav:Top().place))
			else
				page.pad.circle()
				frames(1)
				if nav:Top().place.id ~= id then problem("%s: circle went to %s", where, nav:Top().place.id) end
				local now = under()
				if not MOUSE and not (now and now.key == it) then problem("%s: back, the cursor on %s, it went in through %s", where, tostring(now and now.key), tostring(it)) end
			end
		end
		if nav:Top().place.id == id and held() ~= before then
			problem("%s: a press changed which rows the list holds", where)
			before = held()
		end
	end
end
-- the window, which has the controller's focus
WINDOW = CreateFrame("Frame")
page.shown = true
page.scripts.OnShow(page)
frames(3)
-- the page at the three window sizes with the controller, the default with the mouse
local SIZES = { { false, 740, 400 }, { false, 530, 254 }, { false, 950, 600 }, { true, 740, 400 } }
local function size(w, h)
	page.w, page.h = w, h
	UI.trail.w, UI.chipBar.w, UI.body.w, UI.body.h, UI.shift.w, UI.shift.h = w, w, w, h - 48, w, h - 48
	UI.lay()
	frames(1)
end
-- a list's chips: every one shown within its row (Style.Chips lays them on lines), the body under them
local function chipsFit(where)
	if not UI.model.chips then return end
	local shownChips = 0
	for _, f in ipairs(FRAMES) do
		if rawget(f, "parent") == UI.chipBar and rawget(f, "kind") == "Button" and f.shown then
			shownChips = shownChips + 1
			local at = f.pts and (f.pts.TOPLEFT or f.pts.LEFT)
			local x = at and at[1] or 0
			if x + (f.w or 0) > UI.chipBar.w then problem("%s: a chip ends at %d in %d", where, x + (f.w or 0), UI.chipBar.w) end
		end
	end
	if shownChips ~= #UI.model.chips then problem("%s: %d of %d chips shown", where, shownChips, #UI.model.chips) end
	local body = UI.body.pts and UI.body.pts.TOPLEFT
	if not (body and body[2] == -(UI.chipBar:GetHeight() + 2)) then
		problem("%s: the body at %s under chips %d tall", where, tostring(body and body[2]), UI.chipBar:GetHeight())
	end
	return UI.chipBar:GetHeight()
end
for _, pass in ipairs(SIZES) do
	MOUSE = pass[1]
	size(pass[2], pass[3])
	for i = 1, #C.BookModes do
		C.BookMode(i)
		frames(1)
		local where = ("%s %dx%d, %s"):format(MOUSE and "mouse" or "controller", pass[2], pass[3], C.BookList() .. ":" .. tostring(nav:Top().filter))
		check(where, pass[2] == 740)
		chipsFit(where)
		-- left and right turn a list's filter (no slide, the order anew, the place the same)
		if UI.model.chips and not MOUSE then
			local id, was = nav:Top().place.id, nav:Top().filter or "all"
			page.pad.move(1, 0)
			if nav:Top().place.id ~= id then problem("%s: right left the place", where) end
			if (nav:Top().filter or "all") == was then problem("%s: right did not turn the filter", where) end
		end
	end
end
-- the lists' own chips in a row narrower than they are: on lines, the body under the taller bar
MOUSE = false
size(200, 400)
local tallest = 0
for i = 1, #C.BookModes do
	C.BookMode(i)
	frames(1)
	tallest = math.max(tallest, chipsFit("narrow 200, " .. C.BookList()) or 0)
end
if tallest <= WC.Style.CHIP_H then problem("narrow 200: no list's chips took a second line (%d tall)", tallest) end
size(740, 400)
if depthSeen < 2 then problem("no place deeper than a list was reached") end
-- Home: the doors and the needs' tiles; across the tiles left and right, the doors up and down
C.BookMode(#C.BookModes)
frames(1)
settle("home")
if nav:Depth() ~= 1 then problem("home: depth %d", nav:Depth()) end
local tiles = 0
for _, b in ipairs(shown()) do if b.item.tile then tiles = tiles + 1 end end
if tiles < 7 then problem("home: %d tiles", tiles) end
-- Home's words in the tool pages' three sizes (and the headings' capitals), none smaller
local faces = {}
local function visible(f)
	while f do
		if not f.shown then return false end
		f = rawget(f, "parent")
	end
	return true
end
for _, name in pairs(WC.Style.FONT) do faces[name] = true end
for _, f in ipairs(FRAMES) do
	if rawget(f, "fontString") and f.shown and f.text ~= "" and inBook(f) and visible(f) and not faces[f.font] then
		problem("home: %q in %s, not one of the three sizes", tostring(f.text), tostring(f.font))
	end
end
-- a need with no answer here but things of its kind here unchecked: the tile names the nearest
-- unchecked ("?" and its distance; the preview its name and what would check it), never a dead end
for _, b in ipairs(shown()) do
	local it = b.item
	if it.tile and it.pick.fact then
		local best, _, _, near = M.nearest(it.pick)
		if not best and near then
			if not (it.unchecked and it.e == near.e and (it.right or ""):find("^%?")) then
				problem("home: the %s tile says %q with %s unchecked here", it.pick.key, tostring(it.right), tostring(near.e.npc or near.e.object))
			end
			UI.choose(b.stop)
			frames(1)
			local said = {}
			for _, f in ipairs(UI.facts) do if f.shown and f.text then said[#said + 1] = f.text end end
			said = table.concat(said, "|")
			if not said:find("Nearest unchecked: ", 1, true) or not said:find(B.FACTS[it.pick.fact].check, 1, true) then
				problem("home: the %s tile's preview says %q, not the nearest unchecked and what would check it", it.pick.key, said)
			end
			UNCHECKED_TILE = (UNCHECKED_TILE or 0) + 1
		end
	end
end
if WEST and not UNCHECKED_TILE then problem("home: no tile showed the nearest unchecked (the planted shop's repair is unknown)") end
-- the planted holiday creature (60, only seen while event 141 was on, none on since): known as the
-- holiday's, said so on its row and preview, and the guide never sent there while it is not on
if WEST then
	local e = C.BookFacts().npcs[60]
	local when, on = e and C.BookDuring(e)
	if not (when == "Children's Week" and not on) then problem("holiday: creature 60 reads %s, on %s", tostring(when), tostring(on)) end
	if e then
		C.BookGuide.start({ e = e, map = MAP, key = "npc:60", name = "Holiday creature" })
		if C.BookGuide.cur then problem("holiday: the guide went to a holiday's creature while its holiday is not on") end
		local seen = C.BookFacts().npcs[3]
		if seen and C.BookDuring(seen) then problem("holiday: creature 3, seen with no holiday on, reads as a holiday's") end
	end
end
for _, b in ipairs(shown()) do
	if b.item.tile then
		-- its line read first: choosing it may scroll, and the frame then shows another row
		local line = b.line
		UI.choose(b.stop)
		page.pad.move(1, 0)
		local now = shown()[UI.sel]
		if now and now.item.tile and now.line ~= line then problem("home: right from a tile left its line") end
		break
	end
end
-- a trail too long for its band folds its middle, never the first or the current
do
	C.BookMode(1)
	frames(1)
	for _ = 1, 3 do
		for i = 1, #UI.stops do
			local it = UI.items[UI.stops[i]]
			if it.go and it.go.id ~= nav:Top().place.id then
				UI.choose(i)
				page.pad.cross()
				frames(1)
				break
			end
		end
	end
	if nav:Depth() >= 3 then
		local was = UI.trail.w
		UI.trail.w = 160
		C.BookRedraw()
		local folded = false
		for _, b in ipairs(UI.crumbs) do if b.shown and b.text.text:find("^%d+ more$") then folded = true end end
		if not folded then problem("a trail of %d in 160 did not fold", nav:Depth()) end
		trail("folded")
		UI.trail.w = was
		C.BookRedraw()
	end
end
-- The Map: triangle on a list pushes it (the same set drawn on the ground, the trail one deeper);
-- the d-pad steps to a thing in that direction; cross opens its page, circle comes back to the Map
-- on the same thing, circle again to the list with its cursor on that thing (one cursor); on the
-- Map triangle goes to the nearest unwalked ground, its band saying so; the fog drawn where any is
do
	C.BookMode(1)
	frames(1)
	settle("map")
	local listId = nav:Top().place.id
	page.pad.triangle()
	frames(1)
	if nav:Top().place.kind ~= "map" then problem("triangle on Nearby did not open the Map")
	else
		stopShown("the Map")
		trail("map")
		local set = UI.mapSet or {}
		local chosen = UI.mapChosen
		if #set > 0 and not chosen then problem("the Map chose nothing of %d things", #set) end
		if chosen then
			local w = want(chosen)
			if w and lit() ~= w then problem("the Map: %s chosen, %d lit pins, it stands at %d", chosen.key, lit(), w) end
			local c0 = chosen.placed and C.Book.Middle(chosen.placed)
			for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
				local was = UI.mapChosen
				local a = C.Book.Middle(was.placed)
				page.pad.move(d[1], d[2])
				local now = UI.mapChosen
				if now ~= was then
					MAPSTEPS = (MAPSTEPS or 0) + 1
					local b = C.Book.Middle(now.placed)
					local vx, vy = b.x - a.x, b.y - a.y
					local len = math.sqrt(vx * vx + vy * vy)
					if len > 0 and (vx * d[1] + vy * d[2]) / len < 0.5 - 1e-9 then problem("the Map: a step %d,%d went to a thing off that way", d[1], d[2]) end
				end
			end
			local key = UI.mapChosen.key
			page.pad.cross()
			frames(1)
			if nav:Top().place.kind ~= "thing" then problem("cross on the Map's thing opened no page") end
			page.pad.circle()
			frames(1)
			if nav:Top().place.kind ~= "map" or UI.mapChosen.key ~= key then problem("back to the Map, the thing chosen was lost") end
			page.pad.circle()
			frames(1)
			if nav:Top().place.id ~= listId then problem("circle from the Map did not go back to the list") end
			if not (under() and under().key == key) then problem("back from the Map, the list's cursor not on %s (on %s)", key, tostring(under() and under().key)) end
			page.pad.triangle()
			frames(1)
		end
		if nav:Top().place.kind == "map" then
			page.pad.triangle()
			frames(1)
			if UI.mapGround then
				GROUNDED = true
				local said
				for _, f in ipairs(UI.facts) do if f.shown and type(f.text) == "string" and f.text:find("Ground never walked", 1, true) then said = true end end
				if not said then problem("the Map's unwalked ground: its band does not say so") end
				local fog = 0
				for _, f in ipairs(FRAMES) do if f.shown and rawget(f, "parent") == UI.fog then fog = fog + 1 end end
				if fog == 0 then problem("the Map has unwalked ground and no fog") end
				page.pad.square()
				if not WC.Aim.Holds("compendium", ("ground:%d:%d"):format(MAP, UI.mapGround.cell)) then problem("square on unwalked ground aimed at nothing") end
				WC.Aim.Release("compendium")
			end
		end
	end
end
-- The preview's map eases from one framing to the next (the player, 2026-12-04: it "jerks / steps
-- discretely"): from one thing to another of this map, at 60 frames a second, the centre and scale
-- each approach their target without passing it, the ease done within a second and its frame then
-- running nothing (no work at rest)
local E = C.BookEase
C.BookMode(1)
frames(2)
settle("an ease")
local a, b
for i, idx in ipairs(UI.stops) do
	local it = UI.items[idx]
	if it.e and it.map == MAP and it.placed and #it.placed.spots > 0 then
		if not a then a = i
		elseif not b and math.abs(it.placed.spots[1].x - UI.items[UI.stops[a]].placed.spots[1].x) > 20 then b = i end
	end
end
if a and b then
	UI.choose(a)
	while E.frame.scripts.OnUpdate do E.frame.scripts.OnUpdate(E.frame, 1 / 60) end
	UI.choose(b)
	local cur, target = E.framing()
	if not (cur and target) then problem("an ease: no framing")
	else
		local function gaps() return target.cx - cur.cx, target.cy - cur.cy, math.log(target.px / cur.px) end
		local gx, gy, gp = gaps()
		local steps = 0
		while E.frame.scripts.OnUpdate and steps < 600 do
			E.frame.scripts.OnUpdate(E.frame, 1 / 60)
			steps = steps + 1
			local nx, ny, np = gaps()
			for _, pair in ipairs({ { gx, nx, "centre x" }, { gy, ny, "centre y" }, { gp, np, "scale" } }) do
				if math.abs(pair[2]) > math.abs(pair[1]) + 1e-9 or pair[1] * pair[2] < -1e-12 then
					problem("an ease: the %s went from %.4f to %.4f off its target", pair[3], pair[1], pair[2])
				end
			end
			gx, gy, gp = nx, ny, np
		end
		if E.frame.scripts.OnUpdate then problem("an ease still running after %d frames", steps)
		elseif steps == 0 then problem("an ease: a new framing was shown at once")
		elseif steps > 60 then problem("an ease took %d frames, over a second", steps) end
		EASED = steps
	end
end
if WEST and not EASED then problem("an ease: no two things of the map with spots apart to ease between") end
-- The preview follows the player as they walk (the player, 2026-12-04: the map "moves in a
-- stuttered way" walking with a thing chosen): at 60 frames a second, each frame the player moved
-- the camera's target moved with them (never held for the page's half-second redraws and then
-- jumped), and standing still the ease ends and its frame runs nothing
if a then
	UI.choose(a)
	rest()
	local s = UI.items[UI.stops[a]].placed.spots[1]
	local mm = C.Map(MAP)
	local was = C_Map.GetPlayerMapPosition
	local px = s.x + 60
	local function at() return { x = px / mm.w, y = s.y / mm.h } end
	C_Map.GetPlayerMapPosition = function(map) if map == MAP then return at() end end
	local function tick() page.scripts.OnUpdate(page, 1 / 60) local u = E.frame.scripts.OnUpdate if u then u(E.frame, 1 / 60) end end
	tick()
	local held = 0
	for _ = 1, 30 do
		px = px + 0.25
		tick()
		-- the target this frame is the one the page's own full redraw would set for where the player is now
		local _, t1 = E.framing()
		local c1 = t1 and { t1.cx, t1.cy, t1.px }
		UI.drawShown()
		local _, t2 = E.framing()
		if c1 and t2 and (c1[1] ~= t2.cx or c1[2] ~= t2.cy or c1[3] ~= t2.px) then held = held + 1 end
	end
	if held > 0 then problem("walking: the preview's target lagged the player on %d of 30 frames (it steps)", held) end
	local n = 0
	while E.frame.scripts.OnUpdate and n < 120 do tick() n = n + 1 end
	if E.frame.scripts.OnUpdate then problem("walking: the ease still running %d frames after the player stopped", n) end
	C_Map.GetPlayerMapPosition = was
	frames(2)
end
-- The slide: a push comes in from the right, a pop from the left, over a few frames, ending still;
-- a change of filter does not slide
do
	C.BookMode(1)
	frames(1)
	local it
	for i = 1, #UI.stops do
		if UI.items[UI.stops[i]].go then UI.choose(i) it = true break end
	end
	if it then
		page.pad.cross()
		local s = C.BookSlide
		local first = UI.shift.ox
		if not (s.scripts.OnUpdate and first and first > 0) then problem("a push did not slide in from the right")
		else
			s.scripts.OnUpdate(s, 1)
			if s.scripts.OnUpdate or UI.shift.ox ~= 0 then problem("the slide did not end still") end
		end
		page.pad.circle()
		if not (C.BookSlide.scripts.OnUpdate) then problem("a pop did not slide") end
		C.BookSlide.scripts.OnUpdate(C.BookSlide, 1)
		if UI.model.chips then
			page.pad.move(1, 0)
			if C.BookSlide.scripts.OnUpdate then problem("a change of filter slid") end
		end
	end
end
-- A creature never seen before, recorded while the cursor is on a row: the cursor stays on it
C.BookMode(1)
frames(1)
settle("a new creature")
local it = under()
if it and it.e then
	local key = it.key
	HARVEST_ON({ kind = "unit", via = "plate", npc = 990, level = 3, class = "normal", reaction = 2, map = MAP, x = 1, y = 1 })
	frames(3)
	settle("a new creature")
	frames(2)
	local now = under()
	if not (now and now.key == key) then problem("a new creature moved the cursor off %s", key) end
	-- (a thing new to the list goes after the rows held)
end
-- Records churning (every listed creature's, each frame): a place is solved again only for a row
-- shown, at most once a draw
local creatures = 0
for _, idx in ipairs(UI.stops) do if UI.items[idx].e and UI.items[idx].e.npc then creatures = creatures + 1 end end
local before = C.BookSolves
for _ = 1, 10 do
	for _, idx in ipairs(UI.stops) do
		local e = UI.items[idx].e
		if e and e.npc then
			for _ = 1, 5 do HARVEST_ON({ kind = "unit", via = "plate", npc = e.npc, map = MAP, x = 400, y = 600, reaction = 5 }) end
		end
	end
	frames(1)
end
settle("churn")
local solves = C.BookSolves - before
CHURN = ("%d solves for %d creatures over 10 frames of 5 records each"):format(solves, creatures)
if solves > creatures * 11 + 5 then problem("churn: %s", CHURN) end
-- A live record of every creature listed while the cursor is on a row: the rows before stay as
-- they were, the cursor on its thing
C.BookMode(1)
frames(1)
settle("live")
if #UI.stops > 0 then
	UI.choose(#UI.stops)
	local cur = under().key
	local was = keys()
	for _, idx in ipairs(UI.stops) do
		local e = UI.items[idx].e
		if e and e.npc then HARVEST_ON({ kind = "unit", via = "plate", npc = e.npc, map = MAP, x = 400, y = 600, reaction = 5 }) end
	end
	frames(3)
	local now = keys()
	if now:sub(1, #was) ~= was then problem("a live record moved the list: %s, was %s", now, was) end
	if under().key ~= cur then problem("a live record moved the cursor off %s", cur) end
end
-- The guide (square): at a thing of one spot it lets go once the player stands within a window's
-- reach of it, and a step short of that reach it holds
local m = C.Map(MAP)
local aimedOne
for i = 1, #C.BookModes do
	C.BookMode(i)
	frames(1)
	settle("an aim")
	for s, idx in ipairs(UI.stops) do
		local r = UI.items[idx]
		if not aimedOne and r.e and r.map == MAP and r.placed and #r.placed.spots == 1 and #C.Book.Apart(r.placed) == 0 and not r.placed.weak then aimedOne = s end
	end
	if aimedOne then break end
end
if aimedOne then
	UI.choose(aimedOne)
	local r = under()
	local key = (r.e.npc and "npc:" .. r.e.npc) or "object:" .. r.e.object
	local s = r.placed.spots[1]
	local was = C_Map.GetPlayerMapPosition
	local function stand(dx)
		C_Map.GetPlayerMapPosition = function(map) if map == MAP then return { x = (s.x + dx) / m.w, y = s.y / m.h } end end
		frames(2)
	end
	-- pressed standing at the thing: its one place is reached at once, said, and nothing held
	stand(C.Places.WINDOW - 3)
	SAID = {}
	page.pad.square()
	if WC.Aim.Holds("compendium", key) then problem("square at %s itself held an aim", r.key) end
	local there = false
	for _, t in ipairs(SAID) do if t:find("you're there", 1, true) then there = true end end
	if not there then problem("square at %s itself said nothing (said %s)", r.key, table.concat(SAID, " | ")) end
	-- pressed from beyond a window's reach: held until reached
	stand(C.Places.WINDOW + 3)
	page.pad.square()
	if not WC.Aim.Holds("compendium", key) then problem("square on %s aimed at nothing", r.key) end
	if not WC.Aim.Holds("compendium", key) then problem("the aim at %s let go %d yd off its spot", r.key, C.Places.WINDOW + 3) end
	stand(C.Places.WINDOW - 3)
	if WC.Aim.Holds("compendium", key) then problem("the aim at %s held with the player %d yd from its spot", r.key, C.Places.WINDOW - 3) end
	C_Map.GetPlayerMapPosition = was
	WC.Aim.Release("compendium")
	frames(2)
elseif WEST then
	problem("no spot to aim at")
end
-- The guide at a thing known only by an area (planted creature 4, seen by its plate alone): its
-- area is its true shape (never the circle round it); outside it the arrow points at the shape's
-- nearest point; inside it the arrow gives way (the aim held, no
-- point) and a line says so once, with the area's width (with no heat counted there: the old way); its
-- nameplate appearing says it is in view and keeps the aim. With heat planted in
-- its area (T.Occupancy's kept answer): the arrow at the warmest square looked at UI.OCC_EMPTY times or
-- more (a tie the nearest), the line saying here and there; reaching each square goes on
-- to the next warmest; none left, its nearest ground never looked at, with the Crown handed to the arrow
-- and the done mark by the square just gone to. At a thing of several spots (planted creature 13, spoken to at
-- two places far apart): the nearest first, then the other once the first is reached, then let go.
do
	local GD = C.BookGuide
	local was = C_Map.GetPlayerMapPosition
	local function stand(x, y)
		C_Map.GetPlayerMapPosition = function(map) if map == MAP then return { x = x / m.w, y = y / m.h } end end
		frames(1)
	end
	local function said(pat)
		for _, t in ipairs(SAID) do if t:find(pat) then return t end end
	end
	-- the places as the guide takes them, and the nearest not reached from x, y by the edge (the rule
	-- stated again): an area by its shape's nearest point, a spot by its circle
	local Gr = C.Grid
	local function apartOf(pl, x, y)
		if pl.kind == "area" then return (Gr.ShapeNear(pl.shape, x, y)) end
		return math.max(0, math.sqrt((x - pl.x) ^ 2 + (y - pl.y) ^ 2) - pl.r)
	end
	local function nearestOf(places, reached, x, y)
		local best, bd
		for i, pl in ipairs(places) do
			if not reached[i] then
				local d = apartOf(pl, x, y)
				if not bd or d < bd then best, bd = i, d end
			end
		end
		return best
	end
	-- a point inside a shape: its top row's first square's middle
	local function inPoint(s)
		local row = s.rows[s.j0]
		return (row[1] + 0.5) * s.step, (s.j0 + 0.5) * s.step
	end
	local e4 = C.BookFacts().npcs[4]
	local p4 = e4 and C.Places.Places(C.Facts(), MAP, m, 4)
	if p4 and #p4.spots == 0 and p4.areas[1] then
		local places = GD.places(p4)
		local a = p4.areas[1]
		-- a point outside every place of it, on the map
		local ox, oy
		for k = 0, 15 do
			local ang = k * math.pi / 8
			local x, y = a.x + (a.r + 20) * math.cos(ang), a.y + (a.r + 20) * math.sin(ang)
			local out = x > 0 and y > 0 and x < m.w and y < m.h
			for _, pl in ipairs(places) do if apartOf(pl, x, y) == 0 then out = false end end
			if out and not ox then ox, oy = x, y end
		end
		if ox then
			stand(ox, oy)
			SAID = {}
			GD.start({ e = e4, map = MAP, name = "Four" })
			if not (GD.cur and WC.Aim.Holds("compendium", "npc:4")) then problem("the guide at an area alone started nothing")
			else
				if GD.cur.inside then problem("the guide called the player inside an area from outside it") end
				local want = nearestOf(places, {}, ox, oy)
				if GD.cur.target ~= want then problem("the guide went to place %s, the nearest is %s", tostring(GD.cur.target), tostring(want)) end
				local t = places[want]
				local tx, ty = t.x, t.y
				if t.kind == "area" then tx, ty = inPoint(t.shape) end
				stand(tx, ty)
				if t.kind == "area" then
					if GD.cur.inside ~= want then problem("the guide: standing in the area, not inside it")
					else
						local b = Gr.ShapeBox(t.shape)
						local w = ("you're in its area, %d yd across"):format(math.floor(math.max(b[3] - b[1], b[4] - b[2]) + 0.5))
						if not said(w) then problem("the guide inside an area did not say %q (said %s)", w, table.concat(SAID, " | ")) end
						if not WC.Aim.Holds("compendium", "npc:4") then problem("the guide let go as the player stepped inside the area") end
						GUIDED = (GUIDED or 0) + 1
					end
				end
				-- Seeing its plate keeps the guide at the same place.
				local all = GD.cur.places
				for _, pl in ipairs(all) do
					if pl.kind == "ground" and not pl.unknown then problem("the guide to a thing holds ground not its never-looked") end
				end
				UNITGUIDS = { nameplate1 = "Creature-0-1-1-1-4-0000000001" }
				GD.plate("nameplate1")
				if not said("Four in view") then problem("the guide: its plate appeared and nothing said it is in view") end
				if not WC.Aim.Holds("compendium") or GD.cur.target ~= want then problem("the guide left its place on seeing a plate") end
				UNITGUIDS = nil
				GD.stop()
				if t.kind == "area" then
					-- heat in the area: squares of it far enough apart that reaching one reaches no other
					local P, S = C.Places, t.shape.step
					local picked = {}
					for j = t.shape.j0, t.shape.j1 do
						local row = t.shape.rows[j]
						for q = 1, row and #row or 0, 2 do
							for i = row[q], row[q + 1] do
								local x, y = (i + 0.5) * S, (j + 0.5) * S
								local ok = #picked < 5
								for _, o in ipairs(picked) do
									if (o.x - x) ^ 2 + (o.y - y) ^ 2 < (2 * P.WINDOW + S) ^ 2 then ok = false end
								end
								if ok then picked[#picked + 1] = { i = i, j = j, x = x, y = y } end
							end
						end
					end
					if #picked == 5 then
						-- the warmest (6 of 10), two the same (4 of 10), one warmer on too few looks (5 of
						-- 5: never taken), one looked at often and never there
						local counts = { { 6, 10 }, { 4, 10 }, { 4, 10 }, { 5, C.BookUI.OCC_EMPTY - 5 }, { 0, 30 } }
						local looks, there = {}, {}
						for n, q in ipairs(picked) do
							looks[q.j], there[q.j] = looks[q.j] or {}, there[q.j] or {}
							looks[q.j][q.i], there[q.j][q.i] = counts[n][2], counts[n][1]
						end
						local f = C.Facts()
						local kept = f.occ["4:" .. MAP]
						f.occ["4:" .. MAP] = { answer = { step = S, looks = looks, there = there } }
						local sx, sy = picked[5].x, picked[5].y -- inside, on the cold square
						stand(sx, sy)
						SAID = {}
						-- what the guide hands the arrow's Crown (WC.Aim.Crown, Core's: its owner's, while it holds the aim)
						local handOn = WC.Aim.Crown
						CROWNED = nil
						WC.Aim.Crown = function(owner, key, ways, centre)
							if WC.Aim.Holds(owner, key) then CROWNED = { ways = ways, centre = centre } end
						end
						local function waitCrown()
							for _ = 1, 40 do
								frames(1)
								if not (GD.cur and GD.cur.making) then frames(1) break end
							end
						end
						GD.start({ e = e4, map = MAP, name = "Four" })
						GD.step()
						waitCrown() -- the Crown made in the background, the guide's next steps take it
						local h = GD.cur and GD.cur.heat
						if not (h and h.x == picked[1].x and h.y == picked[1].y) then
							problem("the guide in an area with heat did not aim at its warmest square")
						else
							if not said("Four: here 0 of 30 looks; warmest 6 of 10, %d+ yd") then
								problem("the guide's heat line is not said (said %s)", table.concat(SAID, " | "))
							end
							-- reached: the next is the nearer of the two at 4 of 10, from there
							stand(picked[1].x, picked[1].y)
							GD.step()
							waitCrown() -- the Crown made in the background, the guide's next steps take it
							local d2 = (picked[2].x - picked[1].x) ^ 2 + (picked[2].y - picked[1].y) ^ 2
							local d3 = (picked[3].x - picked[1].x) ^ 2 + (picked[3].y - picked[1].y) ^ 2
							local near, far = picked[2], picked[3]
							if d3 < d2 then near, far = far, near end
							h = GD.cur and GD.cur.heat
							if not (h and h.x == near.x and h.y == near.y) then problem("the guide, its warmest square reached, did not go on to the nearest of the next warmest") end
							-- its plate from the previous square: the same aim until actually reached
							UNITGUIDS = { nameplate1 = "Creature-0-1-1-1-4-0000000001" }
							GD.plate("nameplate1")
							waitCrown()
							UNITGUIDS = nil
							h = GD.cur and GD.cur.heat
							if not (h and h.x == near.x and h.y == near.y) then problem("the guide skipped an unreached hot square on seeing a plate") end
							stand(near.x, near.y)
							-- plate while standing at the hot square: marks seenAt, never hot, even if GD.step runs before CrownJob finishes
							local nearKey = h.k
							UNITGUIDS = { nameplate1 = "Creature-0-1-1-1-4-0000000001" }
							GD.plate("nameplate1")
							UNITGUIDS = nil
							GD.step()
							if not GD.cur.seenAt[nearKey] or GD.cur.hot[nearKey] then
								problem("the guide marked a hot square empty after seeing the plate there")
							end
							waitCrown()
							h = GD.cur and GD.cur.heat
							if not (h and h.x == far.x and h.y == far.y) then problem("the guide did not advance after reaching the hot square") end
							-- the last warm one reached: on to the nearest ground never looked at (5 of 5 is too few looks)
							stand(far.x, far.y)
							GD.step()
							waitCrown() -- the Crown made in the background, the guide's next steps take it
							h = GD.cur and GD.cur.heat
							if not h or h.there then problem("the guide, every warm square reached, did not go on to ground never looked at")
							elseif not WC.Aim.Holds("compendium", "npc:4") then problem("the guide, every warm square reached, let go inside the area") end
							-- the Crown went with the aim: the arrow's ring, the done mark by the square just gone to
							if not (CROWNED and CROWNED.ways and CROWNED.centre == "done") then
								problem("the guide's Crown is not handed to the arrow, done by the square gone to (%s)", tostring(CROWNED and CROWNED.centre))
							end
							HEATED = (HEATED or 0) + 1
						end
						GD.stop()
						WC.Aim.Crown = handOn
						f.occ["4:" .. MAP] = kept
					end
				end
			end
		end
	elseif WEST then
		problem("planted creature 4 is not known by an area alone")
	end
	local e13 = C.BookFacts().npcs[13]
	local p13 = e13 and C.Places.Places(C.Facts(), MAP, m, 13)
	if p13 and #p13.spots == 2 then
		local places = GD.places(p13)
		local s1 = p13.spots[1]
		stand(s1.x + 20, s1.y)
		GD.start({ e = e13, map = MAP, name = "Thirteen" })
		local want = nearestOf(places, {}, s1.x + 20, s1.y)
		if not (GD.cur and GD.cur.target == want) then problem("the guide at several places did not go to the nearest first")
		else
			local t = places[want]
			stand(t.x, t.y)
			if t.kind == "spot" then
				local reached = { [want] = true }
				local nxt = nearestOf(places, reached, t.x, t.y)
				if not GD.cur then
					if nxt then problem("the guide let go with a place not reached") end
				elseif GD.cur.target ~= nxt then problem("the guide moved on to place %s, the next nearest is %s", tostring(GD.cur.target), tostring(nxt))
				else GUIDED = (GUIDED or 0) + 1 end
			end
		end
		GD.stop()
	elseif WEST then
		problem("planted creature 13 is not two spots")
	end
	-- A spot inside an area of the same thing (Lumak, 2026-12-05: a trainer's window spot inside the
	-- Sure ground of a life read moving): the arrow goes to the spot first, though the area's edge is
	-- nearer; and a record that the player reached it (its trainer window) lets the aim go at once
	if e13 then
		local sx, sy = m.w / 2, m.h / 2
		local around = C.Grid.Shape({ { x = sx + 30, y = sy, lo = 0, hi = 60 } }, sx + 30, sy, 60)
		stand(sx - 100, sy)
		SAID = {}
		GD.start({ e = e13, map = MAP, name = "Thirteen", placed = { spots = { { x = sx, y = sy, r = 2 } }, areas = {}, sure = around } })
		if not (GD.cur and GD.cur.target == 1) then problem("the guide at a spot inside an area went to place %s, not the spot", tostring(GD.cur and GD.cur.target))
		else
			stand(sx, sy)
			if not WC.Aim.Holds("compendium", "npc:13") then problem("the guide let go at the spot with its area not searched") end
			-- a record of the window from before the guide began (as the journal's read hands old ones on)
			-- is not the player there now (a record's time is its chunk's header's and its seconds after it)
			NOW = NOW - 3600
			HARVEST_ON({ kind = "session", character = HarvestCharacterDB.id, start = "chunk", schema = 25, time = NOW })
			HARVEST_ON({ kind = "trainer", npc = 13, map = MAP, x = sx / m.w * 1000, y = sy / m.h * 1000 })
			NOW = NOW + 3600
			frames(1)
			if not GD.cur then problem("the guide let go on a record from before it began") end
			HARVEST_ON({ kind = "trainer", npc = 13, map = MAP, x = sx / m.w * 1000, y = sy / m.h * 1000 })
			frames(1)
			if GD.cur or WC.Aim.Holds("compendium") then problem("the guide held on after the player opened the thing's window") end
			if not said("Thirteen: you're there") then problem("the guide, the thing's window open, did not say so (said %s)", table.concat(SAID, " | ")) end
		end
		GD.stop()
	end
	if WEST and (GUIDED or 0) < 2 then problem("the guide's area and spots were not both walked through") end
	if WEST and (HEATED or 0) < 1 then problem("the guide never walked an area's heat") end
	C_Map.GetPlayerMapPosition = was
	frames(1)
end
-- A place drawn as its true shape (the player, 2026-12-04: "a true shape with optional heat map and
-- borders opaque but inner translucent"): the chosen creature known by an area alone (planted 4)
-- shows its shape's inside (textures) and its edge (lines, opaque), never a disc; R3 puts its heat
-- map over it (once made, in the solver's slice) and takes it off again
-- every heat square laid lies in the ground drawn (the player, 2026-12-04: "sometimes the heat
-- map is outside of the shape")
-- whether the point x, y (yards) lies inside the edges drawn of the shapes laid (even-odd over
-- each shape's outline, as the inside is filled)
local function inEdges(x, y)
	local G = HarvestChecklist.Grid
	for _, s in ipairs(C.BookShapes.shapes or {}) do
		local n = false
		for _, pts in ipairs(G.Outline(s)) do
			local m = #pts / 2
			for q = 1, m do
				local r = q % m + 1
				local ax, ay, bx, by = pts[2 * q - 1], pts[2 * q], pts[2 * r - 1], pts[2 * r]
				if (ay > y) ~= (by > y) and x < ax + (bx - ax) * (y - ay) / (by - ay) then n = not n end
			end
		end
		if n then return true end
	end
	return false
end
local function heatInside(who)
	local SH, G = C.BookShapes, HarvestChecklist.Grid
	local heat, d = SH.heat, SH.drawn
	if not heat then return end
	for j, row in pairs(heat.rows) do
		for q = 1, #row, 3 do
			-- a square where it was (bin 1 and up) lies in the ground drawn; the empty ones (bin 0, where
			-- it was looked for often and never was) are information only, inside it or round it
			for i = row[q], row[q + 2] > 0 and row[q + 1] or row[q] - 1 do
				if not (d and G.InShape(d, (i + 0.5) * heat.step, (j + 0.5) * heat.step)) then
					return problem(("%s's heat map lies past its drawn ground at square %d, %d"):format(who, i, j))
				end
				if not inEdges((i + 0.5) * heat.step, (j + 0.5) * heat.step) then
					return problem(("%s's heat map lies past the edge drawn at square %d, %d"):format(who, i, j))
				end
			end
		end
	end
end
do
	local SH = C.BookShapes
	local at
	for i = 1, #C.BookModes do
		C.BookMode(i)
		frames(1)
		settle("a shape")
		for s, idx in ipairs(UI.stops) do
			local r = UI.items[idx]
			if r.e and r.e.npc == 4 and r.map == MAP and r.placed and #C.Book.Apart(r.placed) > 0 then at = s end
		end
		if at then break end
	end
	if at then
		UI.choose(at)
		-- its layers laid in the page's slice, a few frames
		for _ = 1, 200 do
			frames(1)
			local n = SH.counts or {}
			if (n.fills or 0) > 0 and (n.lines or 0) > 0 then break end
		end
		local n = SH.counts or {}
		if (n.fills or 0) == 0 then problem("the area of planted creature 4 drew no inside") end
		if (n.lines or 0) == 0 then problem("the area of planted creature 4 drew no edge") end
		for _, l in ipairs(SH.pool) do
			for i = 1, l.on and l.kind == "edge" and l.nl or 0 do
				local c = l.lines[i].colour or {}
				if l.lines[i].shown == false or (c[4] and c[4] < 0.95) then problem("an area's edge is not opaque") break end
			end
		end
		local stick = page.pad.stick
		if not stick then problem("no R3 for the heat map")
		else
			-- made in what is left of a frame's slice after the page's own work: frames at the game's pace
			stick()
			for _ = 1, 600 do
				frames(1, 1 / 60)
				if ((SH.counts or {}).heats or 0) > 0 then break end
			end
			if ((SH.counts or {}).heats or 0) == 0 then problem("R3 put no heat map over planted creature 4's area") end
			heatInside("planted creature 4")
			-- the preview names the counts behind it: where it was most, of how many looks
			local most = false
			for _, f in ipairs(UI.facts) do
				if f.shown and type(f.text) == "string" and f.text:find("^Heat: there at most %d+ of %d+ looks") then most = true end
			end
			if not most then problem("the heat map's preview does not say its counts (there of looks)") end
			for _, f in ipairs(UI.facts) do
				if f.shown and type(f.text) == "string" and f.text:find("^Grey") and not f.text:find("^Grey: %d+ spots? looked at %d+%+ times, never there$") then
					problem("the heat map's grey is not said with its counts: " .. f.text)
				end
			end
			local said = false
			for _, pr in ipairs(page.pad.prompts() or {}) do if pr[1] == "PADRSTICK" and pr[2] == "Heat off" then said = true end end
			if not WC.Mouse() and not said then problem("the foot does not offer R3 to take the heat map off") end
			stick()
			frames(1)
			if ((SH.counts or {}).heats or 0) ~= 0 then problem("R3 again left the heat map on") end
		end
	elseif WEST then
		problem("planted creature 4's area is not listed apart from a spot")
	end
end
-- A tile the walking maps cannot tell (Sources.Ground answering nil) is ground, as with no
-- walking maps at all, never "no ground" (that cut every square of Bounty Hunter Kolark's tiers in
-- Orgrimmar, his own spot too, live, 2026-12-05); a tile with nothing (false) is none
if WALK then
	local Src = HarvestChecklist.Sources
	local was = Src.Ground
	-- (points far off every tile read before: a tile read is kept)
	Src.Ground = function() return nil end
	if C.Ground(MAP, -90000, -90000, 1) ~= true then problem("a tile the walking maps cannot tell is not ground") end
	Src.Ground = function(_, x, y) return false, x - 1, y - 1, 2, 1 end
	if C.Ground(MAP, -80000, -80000, 1) ~= false then problem("a tile the walking maps hold nothing on is ground") end
	-- a tile read once answers the points on it without reading it again
	local reads = 0
	Src.Ground = function(_, x, y) reads = reads + 1 return string.rep("\1", 16), x - 50, y - 50, 25, 4 end
	C.Ground(MAP, -70000, -70000, 1)
	C.Ground(MAP, -70010, -70010, 1)
	if reads ~= 1 then problem("the walking maps' tile read %d times for two points on it", reads) end
	Src.Ground = was
end
-- A creature's own page shows where it may be whatever row the cursor is on, unless the row is a
-- thing with a place of its own or an item's price chart (the cursor's thing, else the page's
-- thing), and while a reader is busy the whole time: Bounty Hunter Kolark's page never made his tiers
-- in Orgrimmar, live, 2026-12-05, its slice taking only what the readers left. Planted creature 7
-- moves, so its page's preview lays its Weakly ground, made from scratch, with a reader that never
-- finishes spending every frame's slice
do
	local e7 = C.BookFacts().npcs[7]
	local p7 = e7 and C.BookPlaceOf(e7, MAP)
	if p7 and p7.moved then
		local busy = { words = "Busy", pending = function() return false end, progress = function() return 0, 1 end,
			work = function()
				local t = debugprofilestop()
				while debugprofilestop() - t < 6 do end
				return false
			end }
		table.insert(C.BookReaders, 1, busy)
		p7.tiers, p7.sure, p7.weak = nil, nil, nil
		UI.push(C.BookPlaces.thing("npc:7"))
		frames(1)
		for s = 1, math.max(1, #UI.stops) do
			if #UI.stops > 0 then UI.choose(s) end
			local it = UI.items[UI.stops[s] or 0]
			frames(1, 1 / 60)
			local own = (it and it.e and it.map and it.e ~= e7) or UI.chart:IsShown()
			if not own then
				local shown = false
				-- (the stand-in's clock: 1.5 ms a read of it, so a slice is a few steps of the tiers)
				for _ = 1, 3000 do
					frames(1, 1 / 60)
					local pl = C.BookPlaceOf(e7, MAP)
					for _, w in ipairs(C.BookShapes.want or {}) do
						if pl and pl.weak and w.layer.key == pl.weak and w.layer.done then shown = true end
					end
					if shown then break end
				end
				if not shown then
					problem("creature 7's page, row %d (%s): its preview never shows where it may be", s, tostring(it and (it.name or it.key)))
				end
			end
		end
		for i, r in ipairs(C.BookReaders) do
			if r == busy then table.remove(C.BookReaders, i) break end
		end
		page.pad.circle()
		frames(2)
	end
end
-- Activate Home's Search row, then check indexed words, partial names, ranked results,
-- and return to Home's needs. Native focus and optional keyboard lifecycle have their own fixture.
do
	local FX, F = C.BookFind, C.Find
	WINDOW = CreateFrame("Frame")
	local findMode
	for i = 1, #C.BookModes do if C.BookModes[i].home then findMode = i end end
	local function box() for _, b in ipairs(shown()) do if b.item.box then return b end end end
	-- the words typed, then the frames their scoring takes (a slice a frame, FX.searchWork): the rows
	-- shown meanwhile are the last search's whole, never emptied (a list scored in parts)
	local function type_(text)
		if not (FX.typing and FX.box:IsVisible()) then return problem("find: cannot type %q without the editor", text) end
		FX.box:SetText(text)
		FX.box.scripts.OnTextChanged(FX.box)
		frames(1)
		local n = 0
		while FX.job and n < 400 do
			if #UI.stops < 1 then problem("find: typing %q emptied the list while it was scored", text) end
			frames(1)
			n = n + 1
		end
		if FX.job then problem("find: %q never finished scoring", text) end
		frames(1)
	end
	local typedAt = 0
	local worded = false
	for _, ent in pairs(FX.ix.entries) do if ent.texts[1] then worded = true end end
	for _, sz in ipairs({ { 740, 400 }, { 530, 254 } }) do
		size(sz[1], sz[2])
		SimpleControllerKeyboard = { Edit = function() error("Search opened the optional keyboard") end }
		C.BookMode(findMode)
		frames(1)
		settle("find")
		local where = ("find %dx%d"):format(sz[1], sz[2])
		local b = box()
		if not b then problem("%s: no search row", where) break end
		UI.choose(b.stop)
		page.pad.cross()
		frames(1)
		if not (FX.typing and FX.box:IsVisible()) then problem("%s: Cross did not open the Search editor", where) break end
		if C.BookList() ~= "home" then problem("%s: the search pushed a place (%s)", where, tostring(C.BookList())) end
		local tried = 0
		for key, ent in pairs(FX.ix.entries) do
			local name
			for _, t in ipairs(ent.texts) do if t.field == "name" and not name then name = t end end
			name = name or ent.texts[1]
			if name and tried < (sz[1] == 740 and 30 or 5) then
				tried = tried + 1
				for _, q in ipairs({ name.words[1], name.words[1]:sub(1, 2) }) do
					type_(q)
					typedAt = typedAt + 1
					if not FX.hits[key] then problem("%s: %s not found by %q (its name %q)", where, key, q, name.text) end
					local cur = under()
					if not (cur and cur.box) then problem("%s: typing %q moved the cursor off the search row", where, q) end
					local prev, n = nil, 0
					for _, idx in ipairs(UI.stops) do
						local r = UI.items[idx]
						if r.go then
							n = n + 1
							if not FX.hits[r.go.key] then problem("%s: %s listed for %q, no match", where, r.key, q) end
							if prev and F.Before(r, prev) then problem("%s: for %q, %s listed after %s, ranked before it", where, q, r.key, prev.key) end
							prev = r
						end
					end
					if FX.n > FX.SHOWN then
						local more
						for _, it in ipairs(UI.items) do if it.note == ("%d more"):format(FX.n - FX.SHOWN) then more = true end end
						if not more then problem("%s: %q omitted its remaining matches", where, q) end
					end
					if n ~= math.min(FX.SHOWN, FX.n) then problem("%s: %q matched %d, %d listed", where, q, FX.n, n) end
				end
			end
		end
		if not worded then
			type_("zz")
			typedAt = typedAt + 1
			if FX.n ~= 0 then problem("%s: %q matched in an index of no words", where, "zz") end
			local said0
			for _, it in ipairs(UI.items) do if it.note == "0 matches" then said0 = true end end
			if not said0 then problem("%s: no word indexed, %q typed, and the list does not say 0 matches", where, "zz") end
		end
		local kept = FX.query
		-- the window closed with the box up: the box goes with its row, the words kept
		page.shown = false
		frames(1)
		if FX.typing or FX.box.shown or FX.query ~= kept then problem("%s: the box stayed, or lost the words, when the window closed", where) end
		page.shown = true
		frames(1)
		page.pad.cross()
		if not FX.typing then problem("%s: Search did not reopen for Enter", where) end
		FX.box.scripts.OnEnterPressed(FX.box)
		frames(1)
		if FX.typing or FX.query ~= kept or FX.box.shown then problem("%s: letting the box go lost the words or left the box", where) end
		if C.BookList() ~= "home" then problem("%s: the matches are not on Home", where) end
		if kept ~= "" then
			page.pad.circle()
			frames(1)
			if FX.query ~= "" then problem("%s: circle left the words %q", where, FX.query) end
			local doors
			for _, it in ipairs(UI.items) do if it.key == "home:nearby" then doors = true end end
			if not doors then problem("%s: circle did not bring Home's own rows back", where) end
		end
		FX.search("")
		frames(1)
	end
	if typedAt == 0 and next(FX.ix.entries) then problem("find: nothing typed") end
	-- Native mouse entry also works without the optional keyboard.
	SimpleControllerKeyboard = nil
	MOUSE = true
	size(740, 400)
	C.BookMode(findMode)
	frames(1)
	local b = box()
	if not b then problem("find, mouse: no search row") else
		b.scripts.OnClick(b, "LeftButton")
		if not FX.typing then problem("find, mouse: a click on the search row did not type") end
		type_("a")
		FX.box.scripts.OnEscapePressed(FX.box)
		frames(1)
		if FX.typing or FX.query ~= "" then problem("find, mouse: Escape left %q", FX.query) end
	end
	MOUSE = false
	frames(1)
	-- the needs (Home's tiles): each a List of exactly what answers it; circle back to it
	C.BookMode(findMode)
	frames(1)
	for _, p in ipairs(FX.PICKS) do
		local at
		for s, idx in ipairs(UI.stops) do if UI.items[idx].pick == p then at = s end end
		-- each thing answers a need yes, no, or is unchecked (a fact of it no record has said, Book's
		-- B.FACTS): the need's list holds the yeses, then under "Not checked yet" the unchecked, each
		-- saying what would check it; never an empty list while either is there
		local n, want_ = 0, {}
		for _, t in ipairs({ C.BookFacts().npcs, C.BookFacts().objects }) do
			for _, e in pairs(t) do
				local a = FX.answers(e, p)
				-- Profession trainers is a level (its professions, doors): the things on it are the
				-- trainers that may teach one whose lessons named none, unchecked
				if p.key == "profession" then
					local k = FX.trainerKind(e)
					a = (e.npc and B.Holds(e, "trainer") and (k == nil or k == 2 or next(FX.lessonLines(e))) and not next(FX.professionsOf(e))) and "unchecked" or "no"
				end
				if a ~= "no" then want_[(e.npc and "npc:" .. e.npc) or "object:" .. e.object] = a n = n + 1 end
			end
		end
		if not at then
			problem("find: no %s need", p.key)
		else
			UI.choose(at)
			local key = under().key
			page.pad.cross()
			frames(1)
			settle("pick " .. p.key)
			local got, head = 0, nil
			for _, r in ipairs(UI.items) do
				if r.heading then head = r.heading end
				if r.e then
					got = got + 1
					local a = want_[(r.e.npc and "npc:" .. r.e.npc) or "object:" .. r.e.object]
					if not a then problem("find: %s under the %s need", r.key, p.key)
					elseif (a == "unchecked") ~= ((head or ""):find("^Not checked yet") ~= nil) then
						problem("find: %s (%s) under %s in the %s need", r.key, a, tostring(head), p.key)
					elseif a == "unchecked" and not (r.right or ""):find("^" .. (p.key == "profession" and "open its lessons" or B.FACTS[p.fact].check:lower())) then
						problem("find: unchecked %s in the %s need says %q, not what would check it", r.key, p.key, tostring(r.right))
					end
				end
			end
			if got ~= n then problem("find: the %s need listed %d, %d answer it", p.key, got, n) end
			if n > 0 then PICKED = (PICKED or 0) + 1 end
			page.pad.circle()
			frames(1)
			if not (under() and under().key == key) then problem("find: back from the %s need, the cursor not on it", p.key) end
		end
	end
	if WEST and not PICKED then problem("find: no need held anything") end
	SimpleControllerKeyboard = nil
end
if doors == 0 and WEST then problem("no section long enough for an All door was drawn") end
if WEST and not MAPSTEPS then problem("the Map never stepped from one thing to another") end
if WEST and not GROUNDED then problem("the Map never went to unwalked ground") end
-- a tool's link to a thing (the window design, section 1): the trail the tool's crumbs then the
-- thing, circle naming the tool's place and handing the player back to it, the Compendium at Home
-- the Chart (the window design, 2.2): an item's reads across the page, the band the read under its
-- cursor and the range's statistics, left and right the time cursor, triangle the range, up and
-- down the house, circle back to the page it came from
if WEST then
	nav:Reset()
	UI.push(C.BookPlaces.chart(101))
	frames(1)
	local said = {}
	for _, f in ipairs(UI.facts) do if f.shown then said[#said + 1] = f.text end end
	local band = table.concat(said, " | ")
	if not band:find("cheapest") or not band:find("middle") then problem("the Chart's band says %s", band) end
	local was = nav:Top().read
	page.pad.move(-1, 0)
	if nav:Top().read ~= was - 1 then problem("the Chart: left did not step the time cursor back (%s to %s)", tostring(was), tostring(nav:Top().read)) end
	local range
	for _, p in ipairs(page.pad.prompts()) do if p[1] == "PAD4" then range = p[2] end end
	UI.triangle()
	local after
	for _, p in ipairs(page.pad.prompts()) do if p[1] == "PAD4" then after = p[2] end end
	if not range or range == after then problem("the Chart: triangle did not change the range (%s)", tostring(range)) end
	page.pad.move(0, 1)
	if nav:Top().place.house ~= "Neutral" then problem("the Chart: down went to %s, not the neutral house", tostring(nav:Top().place.house)) end
	local none = true
	for _, f in ipairs(UI.facts) do if f.shown then none = false end end
	if not none and not UI.chart.shown then problem("the Chart: no chart drawn") end
	stopShown("the Chart")
	page.pad.circle()
	frames(1)
	if nav:Depth() ~= 1 then problem("the Chart: circle left the stack %d deep", nav:Depth()) end
end
if WEST then
	local backed = 0
	local from = { key = "test:selling", tab = "Auction", trail = { "Auction", "Sell" }, back = function() backed = backed + 1 end }
	C.OpenFrom(from, "npc:8")
	frames(1)
	local got = {}
	for _, b in ipairs(UI.crumbs) do if b.shown then got[#got + 1] = b.text.text end end
	local said = table.concat(got, " > ")
	if said ~= "Auction > Sell > " .. M.name(nav:Top().place) then problem("a tool's link: the trail says %s", said) end
	local back
	for _, p in ipairs(page.pad.prompts()) do if p[1] == "PAD2" then back = p[2] end end
	if back ~= "Sell" then problem("a tool's link: circle says %s, not the tool's place", tostring(back)) end
	page.pad.circle()
	frames(1)
	if backed ~= 1 or nav:Depth() ~= 1 then problem("a tool's link: circle handed back %d times, the stack %d deep", backed, nav:Depth()) end
	-- a crumb of the tool's hands back too
	C.OpenFrom(from, "npc:8")
	frames(1)
	for _, b in ipairs(UI.crumbs) do if b.shown and b.text.text == "Auction" then b.scripts.OnClick(b) break end end
	frames(1)
	if backed ~= 2 or nav:Depth() ~= 1 then problem("a tool's link: its crumb handed back %d times in all, the stack %d deep", backed, nav:Depth()) end
end
page.shown = false
WINDOW = nil
return problems, views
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
    head = {"kind": "session", "time": 1000, "schema": tc.SCHEMA, "character": "c1", "class": 1, "race": 2, "faction": "Horde",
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
        # creature 4's plate came (its life's "in" edge, within interaction distances 1 and 4, past 2
        # and 3): it is known by an area alone; the player stood there a while with its plate up (its
        # heat: where it was, of the looks)
        dict(tc.CALM, kind="edge", edge="in", npc=4, life=40, near=9, dead=False, loading=False, map=MAP, x=700, y=700, ms=0),
        {"kind": "at", "map": MAP, "x": 700, "y": 700},
        {"kind": "at", "map": MAP, "x": 701, "y": 700},
        {"kind": "at", "map": MAP, "x": 700, "y": 701},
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
        # distance of two places 38 yd apart: it moved (where it roams), at least 2 seen at once
        {"kind": "life", "life": 1, "npc": 7, "guid": "Creature-0-1-1-1-7-000000000A"},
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
    ] + [dict(tc.CALM, kind="edge", edge="near", npc=7, life=life, near=15, dead=False, loading=False, map=MAP, x=x, y=y, ms=0)
         for life, x, y in ((1, 200, 200), (2, 200, 400), (1, 300, 200), (2, 300, 400))]
    lines = [M.Line(tc.to_lua(lua, head), 0)] + [M.Line(tc.to_lua(lua, r), 1 + i) for i, r in enumerate(recs)]
    return ["\n".join(lines)], 1000 + len(recs) + 10




# Loot's tallies as the Compendium reads them (WowCompanion_Loot's LootData, WC.LootData.Mob and
# .GroupMob): every creature its corpses, drops and skinning; an even one a group's kills too, apart
BOOK_LOOT = r"""
local function model(id, times)
	return { id = id, worth = 140 + id, sections = {
		{ label = "Corpses", times = times, coin = 18, worth = 78 + id, drops = {
			{ id = 101, n = math.floor(times * 0.44), each = 12 }, { id = 102, n = 1, each = 0 } } },
		{ label = "Skinning", times = times - 1, coin = 0, worth = 62, drops = { { id = 103, n = times - 2, each = 3 } } } } }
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
WC.LootData = { Mob = function(id) return model(id, 87) end,
	-- the catches on MAP by the areas the game named (Durotar, and one it names not)
	FishAreas = function(map) if map == MAP then return { [14] = 3, [99] = 1 } end return {} end,
	-- the same corpses as Mob's, nothing priced
	Corpses = function() return { times = 87, items = { [101] = { n = math.floor(87 * 0.44), q = 40 }, [102] = { n = 1, q = 1 } } } end,
	GroupMob = function(id) if id % 2 == 0 then return model(id, 12) end end,
	Price = function(id) return id == 102 and 0 or 7 * id end,
	Drops = function(items, per)
		local out = {}
		for id, r in pairs(items) do out[#out + 1] = { id = id, n = r.n, q = r.q, each = 3 } end
		table.sort(out, function(a, b) return a.id < b.id end)
		return out, 0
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
	Items = function() return { 101, 104, 105 } end }
-- item 101: one worn, eleven in the bags, three more in the bank; item 104 a bag in a bag slot, nowhere
-- else (the game's plain count is the bags with everything equipped, a bag slot's too: measured)
if C_Item then C_Item.GetItemCount = function(id, bank) return id == 101 and (bank and 15 or 12) or id == 104 and 1 or 0 end end
GetInventoryItemID = function(unit, slot) return unit == "player" and (slot == 1 and 101 or slot == 32 and 104) or nil end
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 5
C_Container = C_Container or {}
C_Container.ContainerIDToInventoryID = function(bag) return 30 + bag end
"""




def setup(seed, plant=False, claims=False, chunks=None, packs=False):
    """A world's game, journal and the Compendium built hidden: the Lua state, the calls it hides.
    claims: other players' records planted too (CLAIMS, as the data addon Compendium_EGLink holds
    them); chunks: the journal given (else a random one, or the planted one); packs: the real data
    addons loaded (Compendium_EGLink, Compendium_DropTables: tools/test_data_coverage.py)."""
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
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    for name in ("ChildFrame", "ObjectiveName"):
        part = re.search(r"(?ms)^(\s*)function WC\.%s\(.*?^\1end$" % name, engine)
        lua.execute(part.group(0))
    lua.execute(open(os.path.join(CORE, "Background.lua"), encoding="utf-8").read())
    # the background's one budget in this clock's units: it moves 1.5 a reading, so the game's 3 ms
    # would be two readings a frame, every job's turn spent before it began; twelve is the share the
    # journal, the places and the index each had of a frame before they were one budget (4 each)
    lua.execute("WC.SLICE = 12")
    # a background job that throws is a problem of Core's (Board.lua): here, the test's failure
    lua.execute("WC.Problem = WC.Problem or function(text) error(text, 0) end")
    lua.execute(open(os.path.join(CORE, "Style.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(CORE, "Nav.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(CORE, "Chart.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(CORE, "Aim.lua"), encoding="utf-8").read())
    M = lua.execute(open(os.path.join(ROOT, "addon", "Harvest", "Model.lua"), encoding="utf-8").read())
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
                    lua.execute(open(os.path.join(ROOT, "addon", pack, line.strip()), encoding="utf-8").read())
    # each file under its own name, as the game names it in an error (and a test's debug.getinfo)
    run = lua.eval("function(text, name) return assert(loadstring(text, '@' .. name))() end")
    for name in FILES:
        text = open(os.path.join(ADDON, name), encoding="utf-8").read()
        if name == "Grid.lua":
            lua.execute("HarvestChecklist = HarvestChecklist or {}")
        run(text, name)
    # the walking maps' stand-in in Sources.lua's place (their reader is tools/test_walkmaps.py's)
    lua.execute("if WALK then for k, v in pairs(WALK) do HarvestChecklist.Sources[k] = v end end")
    lua.execute(BUILD)
    return lua, hidden


# Other players' records, as the data addon Compendium_EGLink holds them (tools/data/eglink_pack.py's
# fields): 900 a vendor Harvest never met, its shop read by them; 901 a creature they killed
# (where they stood as it died), never seen by us; 8 the planted journal's vendor (seen, its shop
# read whole by us), their read of it holding one ware ours lacks and one ours holds
CLAIMS = r"""
CompendiumEGLink = { npc = {}, object = {}, quest = {}, vendor = {}, trainer = {}, loot = {}, lootOf = {}, flight = {}, route = {}, item = {},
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
WowCompanionItems.data = "\n159\tClaimed Cloth\t\t\n200\tWare 200\t\t\n2589\tClaimed Clam Bag\t\t\n2934\tWolf Pelt\t\t\n"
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

# Core's item block reads the game itself (Style.ItemTip: C_Item.GetItemInfo, the item's tooltip, a
# sum's coins), outside the Compendium's Game.lua, by the same rule: what the game hides is unknown,
# never compared, joined or indexed. Each answer hidden in turn (the name, the level, what a vendor
# pays, the kind, the slot, the picture; the tooltip whole, its lines, a line, a line's left and right
# words, its kind and its colour and a colour's parts; the coins' words): no read throws, no secret
# is in the lines, and what was hidden is left out (no name: no item; no level: none said; no price:
# no "Sells for").
HIDDEN_ITEM = r"""
local problems = {}
local S = WC.Style
local info, tip, coins = C_Item.GetItemInfo, C_TooltipInfo.GetHyperlink, C_CurrencyInfo.GetCoinTextureString
RED_FONT_COLOR = RED_FONT_COLOR or { r = 1, g = 0.125, b = 0.125 }
-- the tooltip with colours, as the game's lines carry them (a requirement not met in its red)
local function coloured()
	local data = tip("item:159", nil, nil, true)
	for i, line in ipairs(data.lines) do
		line.leftColor = line.leftText:find("^Requires") and { r = 1, g = 0.125, b = 0.125 } or { r = 1, g = 1, b = 1 }
		-- a red that is not the game's own (a hair off it) is no requirement's
		if line.leftText:find("^%+5 Agility") then line.leftColor = { r = 1, g = 0.13, b = 0.125 } end
		if line.rightText then line.rightColor = { r = 1, g = 1, b = 1 } end
	end
	return data
end
local function read(what)
	local ok, lines = pcall(S.ItemTip, "item:159")
	if not ok then
		problems[#problems + 1] = ("%s: the read threw (%s)"):format(what, tostring(lines))
		return {}
	end
	local function clean(v, at)
		if issecretvalue(v) then problems[#problems + 1] = ("%s: a secret in the lines (%s)"):format(what, at)
		elseif type(v) == "table" then for k, x in pairs(v) do clean(x, at .. "." .. tostring(k)) end end
	end
	clean(lines, "lines")
	local ok2, why = pcall(S.TipHeight, lines, 300)
	if not ok2 then problems[#problems + 1] = ("%s: its height threw (%s)"):format(what, tostring(why)) end
	return lines
end
local function has(lines, left)
	for _, l in ipairs(lines) do if l.left == left then return true end end
	return false
end
C_TooltipInfo.GetHyperlink = function() return coloured() end
local whole = read("nothing hidden")
if not (whole[1] and whole[1].left == "Claimed Cloth" and tostring(whole.kind):find("Item Level 25", 1, true) and has(whole, "Sells for")
	and whole.icon ~= nil) then
	problems[#problems + 1] = "nothing hidden: the name, the level, the picture and the vendor's price are not all said"
end
local red = false
for _, l in ipairs(whole) do if l.left == "Requires Level 20" and l.red then red = true end end
if not red then problems[#problems + 1] = "nothing hidden: a requirement in the game's red is not marked" end
for _, l in ipairs(whole) do
	if l.left == "+5 Agility" and l.red then problems[#problems + 1] = "nothing hidden: a line a hair off the game's red is marked a requirement" end
end
-- C_Item.GetItemInfo's answers, each hidden in turn, then all
local NAMES = { [1] = "name", [4] = "level", [7] = "kind", [9] = "slot", [10] = "picture", [11] = "vendor price" }
for i = 1, 11 do
	C_Item.GetItemInfo = function(id)
		local r = { info(159) }
		r[i] = HIDDEN(r[i])
		return unpack(r, 1, 11)
	end
	local what = (NAMES[i] or ("answer " .. i)) .. " hidden"
	local lines = read(what)
	if i == 1 and #lines ~= 0 then problems[#problems + 1] = what .. ": an item with no name is shown" end
	-- a kind or a slot unknown: the tooltip's line saying them is no longer known to be the head's, and stays a line
	if i ~= 1 and #lines ~= #whole - (i == 11 and 1 or 0) + ((i == 7 or i == 9) and 1 or 0) then problems[#problems + 1] = what .. (": %d lines of %d"):format(#lines, #whole) end
	if i == 4 and tostring(lines.kind):find("Item Level", 1, true) then problems[#problems + 1] = what .. ": a level said" end
	if i == 11 and has(lines, "Sells for") then problems[#problems + 1] = what .. ": a price said" end
	if i == 10 and lines.icon ~= nil then problems[#problems + 1] = what .. ": a picture given" end
end
C_Item.GetItemInfo = function(id) return HIDDEN("Claimed Cloth"), HIDDEN("link"), HIDDEN(2), HIDDEN(25), HIDDEN(20), HIDDEN("Armor"), HIDDEN("Leather"),
	HIDDEN(1), HIDDEN("INVTYPE_HEAD"), HIDDEN(1), HIDDEN(3129) end
local load, loads = C_Item.RequestLoadItemDataByID, 0
C_Item.RequestLoadItemDataByID = function(...) loads = loads + 1 return load(...) end
if #read("every answer hidden") ~= 0 then problems[#problems + 1] = "every answer hidden: an item is shown" end
if loads ~= 0 then problems[#problems + 1] = "a hidden name: the item asked for as if it had not come (a draw at each answer, each asking again)" end
C_Item.RequestLoadItemDataByID = load
C_Item.GetItemInfo = function() return info(159) end
-- the tooltip: whole, its lines, each line, and each part of each line
C_TooltipInfo.GetHyperlink = function() return HIDDEN(coloured()) end
-- the game names the item and withholds its tooltip: the head alone, its name the game's
local function headOnly(what)
	local lines = read(what)
	if not (lines[1] and lines[1].left == "Claimed Cloth") then problems[#problems + 1] = what .. ": the known name is not said" end
end
headOnly("the tooltip's every leaf hidden")
C_TooltipInfo.GetHyperlink = function() local d = coloured() d.lines = HIDDEN("lines") return d end
headOnly("the tooltip's lines hidden")
C_TooltipInfo.GetHyperlink = function() return HIDDEN("tooltip") end
headOnly("the tooltip hidden")
C_TooltipInfo.GetHyperlink = function() return nil end
headOnly("no tooltip given")
local n = #coloured().lines
for i = 1, n do
	for _, part in ipairs({ "leftText", "rightText", "type", "leftColor", "rightColor", "line", "r", "g", "b" }) do
		C_TooltipInfo.GetHyperlink = function()
			local d = coloured()
			local line = d.lines[i]
			if part == "line" then d.lines[i] = HIDDEN("line")
			elseif part == "r" or part == "g" or part == "b" then line.leftColor[part] = HIDDEN(1)
			elseif part == "leftColor" or part == "rightColor" then line[part] = line[part] and HIDDEN("colour")
			elseif line[part] ~= nil then line[part] = HIDDEN(line[part]) end
			return d
		end
		local what = ("line %d's %s hidden"):format(i, part)
		local lines = read(what)
		-- the head is the item's own name whatever line is hidden, the tooltip's first too (the next
		-- line was taken for the name)
		if not (lines[1] and lines[1].left == "Claimed Cloth") then
			problems[#problems + 1] = what .. ": the head says " .. tostring(lines[1] and lines[1].left)
		end
	end
end
C_TooltipInfo.GetHyperlink = function() return coloured() end
C_CurrencyInfo.GetCoinTextureString = function(c) return HIDDEN(coins(c)) end
if has(read("the coins' words hidden"), "Sells for") then problems[#problems + 1] = "the coins' words hidden: a price said" end
C_Item.GetItemInfo, C_TooltipInfo.GetHyperlink, C_CurrencyInfo.GetCoinTextureString = info, tip, coins
return problems
"""

CLAIMS_CHECK = r"""
local C = HarvestChecklist
local UI, M, B = C.BookUI, C.BookM, C.Book
local problems = {}
local function problem(...) problems[#problems + 1] = string.format(...) end
local function frames(n)
	for _ = 1, n do
		for _, f in ipairs(FRAMES) do
			local u = f.scripts.OnUpdate
			if u then u(f, 0.6) end
		end
		local due = TIMERS
		TIMERS = {}
		for _, fn in ipairs(due) do fn() end
	end
end
BOOKPAGE.shown = true
BOOKPAGE.scripts.OnShow(BOOKPAGE)
for _ = 1, 600 do
	frames(1)
	if C.BookFind.claimsDone and not C.BookFinding() then break end
end
if not C.BookFind.claimsDone then problem("claims never folded") end
local book = C.BookFacts()
local v, w, s8 = book.npcs[900], book.npcs[901], book.npcs[8]
if not (v and v.unseen and B.KindOf(v) == "vendor") then problem("claimed vendor 900: unseen %s kind %s", tostring(v and v.unseen), tostring(v and B.KindOf(v))) end
if not (w and w.unseen and B.KindOf(w) == "creature") then problem("claimed wolf 901: unseen %s kind %s", tostring(w and w.unseen), tostring(w and B.KindOf(w))) end
if not (s8 and not s8.unseen and s8.claims) then problem("seen vendor 8: unseen %s, claims %s", tostring(s8 and s8.unseen), tostring(s8 and s8.claims)) end
if not (v and w) then return problems end
-- its row subtly apart: Nearby holds it, its icon fainter, its name its claims'
C.BookMode(1)
frames(2)
local row
for i, b in pairs(UI.painted) do if b.item and b.item.key == "npc:900" then row = b end end
if not row then
	local keys = {}
	for i = 1, #UI.stops do keys[#keys + 1] = tostring(UI.items[UI.stops[i]].key) end
	problem("Nearby holds no row of the claimed vendor: %s", table.concat(keys, ","))
else
	if math.abs((row.icon.alpha or 1) - 0.6) > 0.01 then problem("the claimed vendor's icon at alpha %s, not fainter", tostring(row.icon.alpha)) end
	-- the game's name first; theirs while the game has none
	local want = C.NpcNamed(900) and C.NpcName(900) or "Claimed Vendor"
	if row.item.name ~= want then problem("the claimed vendor's row named %s, want %s", tostring(row.item.name), want) end
end
for i, b in pairs(UI.painted) do
	if b.item and b.item.key == "npc:8" and math.abs((b.icon.alpha or 1) - 1) > 0.01 then problem("a seen vendor's icon at alpha %s", tostring(b.icon.alpha)) end
end
-- pages: theirs under a label saying so, the source last; ours confirmed or not
local function section(key, label)
	for _, sec in ipairs(M.sectionsOf(key)) do if sec.label == label then return sec end end
end
local sells = section("npc:900", "Sells (others)")
if not sells then problem("the claimed vendor's page has no Sells (others)") end
local src = section("npc:900", "Source")
-- the source's name whole (its build a row of its own: joined, the name was cut), then the door to
-- Credits (where its link is): never a URL as a row
if not (src and src.rows[1].name == "Efficient Games" and src.rows[2].name == "Build" and src.rows[#src.rows].name == "Credits") then
	problem("the claimed vendor's source: %s", src and (src.rows[1].name .. " | " .. src.rows[2].name) or "none")
end
local gapped = false
for _, sec in ipairs(M.sectionsOf("npc:900")) do
	for _, r in ipairs(sec.rows) do if r.name == "Not seen yet" then gapped = true end end
end
if not gapped then problem("the claimed vendor's page has no visit to do") end
local theirs = section("npc:8", "Sells (others)")
local confirmed, missing = 0, 0
for _, r in ipairs(theirs and theirs.rows or {}) do
	if r.right == "confirmed" then confirmed = confirmed + 1 elseif (r.right or ""):find("not in your read", 1, true) then missing = missing + 1 end
end
if not (theirs and confirmed == 1 and missing == 1 and theirs.right == "1 of 2 in your read") then
	problem("the seen vendor's Sells (others): %s, %d confirmed, %d not in our read", theirs and theirs.right or "none", confirmed, missing)
end
local credits = M.sectionsOf("credits:1")
if not (credits[1] and credits[1].label:find("Efficient Games", 1, true) and credits[1].rows[1].name:find("CC BY 4.0", 1, true)) then
	problem("the Credits page: %s", credits[1] and credits[1].label or "none")
end
-- To do: the unseen vendor a visit, the unseen wolf nothing
local function todoKeys(e)
	local out = {}
	for _, t in ipairs(B.Todo(e, nil, nil, nil)) do out[#out + 1] = t.key end
	return table.concat(out, ",")
end
if todoKeys(v) ~= "visit" then problem("the claimed vendor's to-dos: %s", todoKeys(v)) end
if todoKeys(w) ~= "" then problem("the claimed wolf's to-dos: %s", todoKeys(w)) end
-- the wolf's place: their ground, an area, claimed (drawn at half strength)
local it = M.thingRow(w, MAP, true, 500, 500)
if not (it.placed and it.placed.claimed and #it.placed.areas == 1 and #it.placed.spots == 0) then problem("the claimed wolf's place: %s", tostring(it.placed)) end
local vit = M.thingRow(v, MAP, true, 500, 500)
if not (vit.placed and vit.placed.claimed and #vit.placed.spots == 1) then problem("the claimed vendor's place: %s", tostring(vit.placed)) end
-- a quest of theirs: its own page, what it asks, gives, who gives and takes it, the quest after it
local function rowsOf(key, label)
	local sec = section(key, label)
	local out = {}
	for _, r in ipairs(sec and sec.rows or {}) do out[#out + 1] = (r.key or "?") .. "=" .. (r.cols and table.concat(r.cols, "|") or r.right or "") end
	return sec, table.concat(out, ",")
end
local asks, asked = rowsOf("quest:777", "Asks (others)")
if not (asks and #asks.rows == 2 and asked:find("Kill x3", 1, true) and asked:find("Bring x2", 1, true)) then problem("quest 777's Asks (others): %s", asked) end
local gives, given = rowsOf("quest:777", "Gives (others)")
if not (gives and given:find("item:2589", 1, true) and given:find("cq:money", 1, true)) then problem("quest 777's Gives (others): %s", given) end
local by, byWords = rowsOf("quest:777", "Given by (others)")
if not (by and byWords:find("npc:900", 1, true)) then problem("quest 777's Given by (others): %s", byWords) end
local at, atWords = rowsOf("quest:777", "Handed in at (others)")
if not (at and atWords:find("npc:8", 1, true)) then problem("quest 777's Handed in at (others): %s", atWords) end
local chain, chained = rowsOf("quest:777", "Quest (others)")
if not (chain and chained:find("cq:next=after it", 1, true)) then problem("quest 777's Quest (others): %s", chained) end
local _, before = rowsOf("quest:778", "Quest (others)")
if not before:find("cq:prev:777=before it", 1, true) then problem("quest 778's Quest (others): %s", before) end
if not section("quest:777", "Source") then problem("quest 777's page has no Source") end
-- an item: who sells it and what dropped it, theirs, each with its sample
local sold, soldWords = rowsOf("item:159", "Sold by (others)")
if not (sold and soldWords:find("npc:900", 1, true)) then problem("item 159's Sold by (others): %s", soldWords) end
local dropped, dropWords = rowsOf("item:159", "Dropped by (others)")
if not (dropped and dropWords:find("2 of 5|", 1, true)) then problem("item 159's Dropped by (others): %s", dropWords) end
-- prices: this character's standing's first, plain, every other by its standing's name, each for its
-- stack; with no standing of this character's (or no price at it), every one named
local cost = { [4] = 30, [5] = 27, [6] = 25 }
for _, case in ipairs({ { 5, nil, "27c  Neutral 30c  Honored 25c" }, { nil, nil, "Neutral 30c  Friendly 27c  Honored 25c" },
	{ 7, nil, "Neutral 30c  Friendly 27c  Honored 25c" }, { 5, 5, "27c for 5  Neutral 30c for 5  Honored 25c for 5" } }) do
	local said = M.prices(cost, case[1], case[2])
	if said ~= case[3] then problem("M.prices at standing %s, stack %s: %s, want %s", tostring(case[1]), tostring(case[2]), tostring(said), case[3]) end
end
-- this character's standing is their own newest reaction read, never another character's nor other
-- players' (the claimed vendor's H5 is theirs)
if M.standingWith(900) ~= nil then problem("the claimed vendor's standing %s: other players' reaction taken as ours", tostring(M.standingWith(900))) end
if M.standingWith(8) ~= 5 then problem("the seen vendor's standing %s, want ours, 5", tostring(M.standingWith(8))) end
B.Add(book, { kind = "unit", via = "target", npc = 8, level = 30, reaction = 7, map = MAP, x = 520, y = 520 }, NOW + 10, "c2")
if M.standingWith(8) ~= 5 then problem("another character's reaction to the seen vendor taken as ours: %s", tostring(M.standingWith(8))) end
B.Add(book, { kind = "unit", via = "target", npc = 8, level = 30, reaction = 6, map = MAP, x = 520, y = 520 }, NOW + 20, "c1")
if M.standingWith(8) ~= 6 then problem("our newer reaction to the seen vendor not taken: %s", tostring(M.standingWith(8))) end
local _, ours = rowsOf("npc:8", "Sells")
if not ours:find("item:200=5c for 5", 1, true) then problem("the seen vendor's Sells: a ware of five %s", ours) end
if not ours:find("item:201=6c  not buyable then  starts a quest", 1, true) then problem("the seen vendor's Sells, a ware not buyable that starts a quest: %s", ours) end
-- others' ware: what it costs besides coin and its stock
local _, theirWares = rowsOf("npc:900", "Sells (others)")
if not theirWares:find("Honored 25c for 5  2 Claimed Clam Bag  10 Honor  3 unnamed  1 unnamed  limited, at most 7", 1, true) then problem("the claimed vendor's ware, its costs and stock: %s", theirWares) end
-- an item only others' records name is found by its name, a row to its own page (Drop Tables' too)
local FX = C.BookFind
while C.BookNav:Depth() > 1 do UI.pop() end
for _, case in ipairs({ { "claimed cloth", 159 }, { "wolf pelt", 2934 } }) do
	FX.search(case[1])
	for _ = 1, 200 do
		frames(1)
		if not FX.job and FX.built then break end
	end
	local found
	for _, l in ipairs(FX.top or {}) do if l.item == case[2] then found = l end end
	if not found then problem("searching %q found no item %d (%d matches)", case[1], case[2], FX.n or 0) end
	local row
	for _, it in ipairs(UI.items) do if it.key == "item:" .. case[2] then row = it end end
	if not (row and row.dim and row.go and row.go.key == "item:" .. case[2]) then problem("searching %q: no dim row to item %d's page", case[1], case[2]) end
	FX.search("")
	frames(1)
end
-- a thing its own name matches ranks above one the words match only through a field naming it
-- (the player, 2026-12-05: "unsto" found the vendor selling The Unstoppable Force, not the item):
-- "ware 200" finds item 200 first, its seller (vendor 8, whose ware it is) after
FX.search("ware 200")
for _ = 1, 200 do
	frames(1)
	if not FX.job and FX.built then break end
end
local first, seller = FX.top and FX.top[1], nil
for i, l in ipairs(FX.top or {}) do if l.e and l.e.npc == 8 then seller = i end end
if not (first and first.item == 200 and seller and seller > 1) then
	problem("searching \"ware 200\": first %s, the seller at %s", tostring(first and (first.item or first.key)), tostring(seller))
end
FX.search("")
frames(1)
-- the claimed vendor's prices, all named (no standing of ours) and each for its stack of five; its
-- lessons' needs, a level and a rank each by its skill line's name, a line the game does not name
-- its rank alone; its black market a service; a zone's fishing a way of its own, Luremaster's apart
local _, wares = rowsOf("npc:900", "Sells (others)")
if not wares:find("=Neutral 30c for 5  Friendly 27c for 5  Honored 25c for 5", 1, true) then problem("the claimed vendor's Sells (others) prices: %s", wares) end
local _, lessons = rowsOf("npc:900", "Teaches (others)")
if not lessons:find("cspell:2153=Leatherworking 15  Friendly 50c", 1, true) then problem("the claimed vendor's Teaches (others): %s", lessons) end
if not lessons:find("cspell:2094=level 34  rank 1", 1, true) then problem("the claimed vendor's Teaches (others), a level and a rank: %s", lessons) end
local _, lured = rowsOf("item:159", "Fished in, Luremaster 2 (others)")
if not (lured .. ","):find("ci:fishing:" .. MAP .. "|luremaster:2=1 of 3,", 1, true) then problem("item 159's Fished in, Luremaster 2 (others): %s", lured) end
local _, services = rowsOf("npc:900", "Services (others)")
if not services:find("csvc:blackMarketAuctioneer", 1, true) then problem("the claimed vendor's Services (others): %s", services) end
local _, fished = rowsOf("item:159", "Fished in (others)")
if not (fished .. ","):find("ci:fishing:" .. MAP .. "=2 of 6,", 1, true) then problem("item 159's Fished in (others): %s", fished) end
-- our quests: what quest 1 gave (its turn-in's coin and experience over its window's) and took; the
-- creature quest 3's tooltip named, where its objective ticked and its area; quest 5's kind and line
local _, gave = rowsOf("quest:1", "Gives")
for _, want in ipairs({ "q:reward:105=", "q:choice:106=a choice", "q:choice:107=a choice  x2", "q:currency:5=x2", "q:spell:900=", "q:skill=5",
	"q:coin=160c", "q:xp=950" }) do
	if not ("," .. gave .. ","):find("," .. want .. ",", 1, true) then problem("quest 1's Gives lacks %s: %s", want, gave) end
end
local _, took = rowsOf("quest:1", "Asks")
if took ~= "q:took:104=x3" then problem("quest 1's Asks: %s", took) end
local _, forIt = rowsOf("quest:3", "For it")
if not forIt:find("npc:3=", 1, true) then problem("quest 3's For it: %s", forIt) end
-- a progress of another character's never this character's count
B.Add(book, { kind = "progress", quest = 3, objective = 1, have = 7, need = 8, map = MAP, x = 330, y = 670 }, NOW + 30, "c2")
local where = section("quest:3", "Where")
local tick = where and where.rows[1]
if not (tick and tick.key == "q:tick:1:" .. MAP and tick.name == "Wolves slain  2/8" and tick.right == "Test Zone" and tick.placed and #tick.placed.spots >= 1) then
	problem("quest 3's Where, its objective: %s %s %s", tostring(tick and tick.key), tostring(tick and tick.name), tostring(tick and tick.right))
end
local boars = where and where.rows[2]
if not (boars and boars.key == "q:tick:2:" .. MAP and boars.name == "Boars slain  1/4") then problem("quest 3's Where, its second objective: %s", tostring(boars and boars.name)) end
if not (where and where.rows[3] and where.rows[3].key == "q:area:" .. MAP and where.rows[3].name == "Quest area") then problem("quest 3's Where, its area") end
local _, kind = rowsOf("quest:5", "Quest")
if kind ~= "q:kind=daily, repeatable, grey to you,q:line=Line A" then problem("quest 5's Quest: %s", kind) end
local _, offered = rowsOf("quest:5", "Where")
if offered ~= "q:offer:" .. MAP .. "=Test Zone" then problem("quest 5's Where: %s", offered) end
-- what a creature is: ours (its level, type, class, PvP flag as last read), theirs where ours lack it
-- (levels, kind, type, the side it is for), Drop Tables' levels with its own counts; a quest's side
local _, ours3 = rowsOf("npc:3", "Creature")
if ours3 ~= "cr:level=5,cr:type=Humanoid,cr:uclass=Warrior,cr:pvp=flagged" then problem("creature 3's Creature: %s", ours3) end
-- a type or class the game does not name: no row, never its number (its first row Target and mark,
-- the game naming it)
local _, ours4 = rowsOf("npc:4", "Creature")
if ours4 ~= "target=,cr:level=5" then problem("creature 4's Creature, its type and class unnamed: %s", ours4) end
-- type 10 ("Not specified") is no row; theirs only where our row shows nothing
local _, ours6 = rowsOf("npc:6", "Creature")
if ours6 ~= "cr:level=5" then problem("creature 6's Creature, of type 10: %s", ours6) end
local _, theirs3 = rowsOf("npc:3", "Creature (others)")
if theirs3:find("ccr:type", 1, true) then problem("creature 3's type named by us, theirs shown too: %s", theirs3) end
local _, theirs4 = rowsOf("npc:4", "Creature (others)")
if not theirs4:find("ccr:type=Beast", 1, true) then problem("creature 4's type unnamed by the game, theirs not shown: %s", theirs4) end
local _, wolf = rowsOf("npc:901", "Creature (others)")
if wolf ~= "ccr:level=10-12,ccr:class=elite,ccr:type=Beast" then problem("the claimed wolf's Creature (others): %s", wolf) end
local _, vend = rowsOf("npc:900", "Creature (others)")
if not vend:find("ccr:side=Horde", 1, true) then problem("the claimed vendor's Creature (others): %s", vend) end
local _, dtLevel = rowsOf("npc:901", "Source (Drop Tables)")
if not dtLevel:find("cdt:level=10-12", 1, true) then problem("the wolf's Source (Drop Tables): %s", dtLevel) end
local _, side7 = rowsOf("quest:777", "Quest (others)")
if not side7:find("cq:side=Horde", 1, true) then problem("quest 777's side: %s", side7) end
-- Home's Profession trainers, a level: each profession some profession trainer teaches (ours: its
-- lessons' spells' line; theirs: the pack's line of their lessons' need, named by the game), a door to
-- its trainers; a class trainer's Cooking lesson none; a trainer of no known kind not checked yet
local level = {}
for _, it in ipairs(M.professionLevel({ place = C.BookPlaces.list("pick", "profession") })) do
	level[#level + 1] = (it.heading and ("#" .. it.heading) or it.key) .. "=" .. (it.right or "")
end
local said = table.concat(level, ",")
for _, want in ipairs({ "prof:356=2 trainers", "prof:165=1 trainer", "#Not checked yet=", "npc:14=open its lessons" }) do
	if not said:find(want, 1, true) then problem("Profession trainers lacks %s: %s", want, said) end
end
-- (a class trainer, kind 0, whose lesson is Cooking's spell: never a door, but not checked yet, so a
-- misread kind hides no trainer)
if said:find("prof:185", 1, true) or not said:find("npc:16=open its lessons", 1, true) then
	problem("a class trainer's Cooking lesson: a door, or not under Not checked yet: %s", said)
end
UI.push(C.BookPlaces.list("profession", 356, "Fishing trainers"))
frames(2)
local fishers = {}
for _, it in ipairs(UI.items) do if it.key then fishers[#fishers + 1] = it.key end end
if not (table.concat(fishers, ","):find("npc:9", 1, true) and table.concat(fishers, ","):find("npc:15", 1, true)) then
	problem("Fishing trainers: %s", table.concat(fishers, ","))
end
if said:find("npc:15=", 1, true) then problem("a trainer whose lesson is Fishing's spell is not checked yet: %s", said) end
while C.BookNav:Depth() > 1 do UI.pop() end
-- Find: "<Profession> trainer"
local FXp = C.BookFind
for _, case in ipairs({ { "fishing trainer", 9 }, { "leatherworking trainer", 900 } }) do
	FXp.search(case[1])
	for _ = 1, 200 do
		frames(1)
		if not FXp.job and FXp.built then break end
	end
	local found
	for _, l in ipairs(FXp.top or {}) do if l.e and l.e.npc == case[2] then found = true end end
	if not found then problem("searching %q found no trainer %d", case[1], case[2]) end
	FXp.search("")
	frames(1)
end
-- a quest line the game does not name: no row (never a bare ID)
local _, six = rowsOf("quest:6", "Quest")
if six:find("q:line", 1, true) then problem("quest 6's unnamed line shown: %s", six) end
-- Gives: this character's records alone; another's newer window never mixed in, and a quest only
-- another character handed in says so
B.Add(book, { kind = "handin", src = "npc", id = 2, quest = 1, rewards = { [108] = 1 }, coin = 999, xp = 1 }, NOW + 40, "c2")
local _, gave1 = rowsOf("quest:1", "Gives")
if gave1:find("108", 1, true) or not gave1:find("q:coin=160c", 1, true) then problem("quest 1's Gives mixed in another character's: %s", gave1) end
B.Add(book, { kind = "handin", src = "npc", id = 2, quest = 9, coin = 50, xp = 300 }, NOW + 50, "c2")
local nine = section("quest:9", "Gives")
if not (nine and nine.right == "another character" and #nine.rows == 2) then problem("quest 9's Gives, another character's: %s", tostring(nine and nine.right)) end
local _, theirs = rowsOf("quest:777", "Quest (others)")
for _, want in ipairs({ "cq:zone=Durotar", "cq:race=yours", "cq:xp=1450" }) do
	if not theirs:find(want, 1, true) then problem("quest 777's Quest (others) lacks %s: %s", want, theirs) end
end
local _, theirs8 = rowsOf("quest:778", "Quest (others)")
if not theirs8:find("cq:race=not yours", 1, true) then problem("quest 778, for Skyborne alone: %s", theirs8) end
local sky = C.Claims.Quest(778).races
if C.Claims.ForRace(sky, 95) ~= true or C.Claims.ForRace(sky, 2) ~= false or C.Claims.ForRace("*", 33) ~= true then
	problem("Claims.ForRace misreads a quest's races")
end
-- the zone's list holds the quests whose log zone others put in it, by level, each a door to its page,
-- one of an area within the zone saying it; a list of hundreds asks the game only for the rows painted
QUEST_ASKS = 0
local zq = {}
for i, r in ipairs(M.zoneQuestRows(MAP)) do if i <= 2 then zq[#zq + 1] = r.key .. "=" .. r.right end end
if table.concat(zq, ",") ~= "quest:1000=,quest:1001=" then problem("the zone's quests by level: %s", table.concat(zq, ",")) end
local named = {}
for _, r in ipairs(M.zoneQuestRows(MAP)) do if r.quest == 777 or r.quest == 778 then named[#named + 1] = r.key .. "=" .. r.right end end
if table.concat(named, ",") ~= "quest:777=level 12,quest:778=level 13  Durotar  Alliance" then problem("the zone's quests (others): %s", table.concat(named, ",")) end
UI.push(C.BookPlaces.list("zone", MAP, "Test Zone"))
frames(2)
local headed = false
for _, it in ipairs(UI.items) do if it.key == "head:zq" then headed = true end end
if not headed then problem("the zone's list has no Quests logged here (others) heading") end
UI.push(C.BookPlaces.list("zonequests", MAP, "Test Zone: quests (others)"))
frames(2)
if QUEST_ASKS > 60 then problem("a zone's %d quests asked the game for %d titles at once", #M.zoneQuestRows(MAP), QUEST_ASKS) end
while C.BookNav:Depth() > 1 do UI.pop() end
local clam = book.objects[903]
if not (clam and clam.unseen) then problem("the claimed clam 903: %s", tostring(clam and clam.unseen)) end
local _, opened = rowsOf("item:159", "Comes from (others)")
if not (opened:find("ci:object:903", 1, true) and opened:find("ci:object:904", 1, true)) then problem("item 159's Comes from (others): %s", opened) end
-- each thing's own page holds every way its windows gave (a creature's group corpses, an object's, a
-- container's), as the item's page names them
for _, want in ipairs({ { "npc:901", "Drops (others)", "item:159=2 of 5" }, { "npc:901", "Drops, in groups (others)", "item:159=1 of 3" },
	{ "object:903", "Gave (others)", "item:159=1 of 7" }, { "item:2589", "Contains (others)", "item:159=4 of 4" } }) do
	local _, words = rowsOf(want[1], want[2])
	if not words:find(want[3], 1, true) then problem("%s's %s: %s", want[1], want[2], words) end
end
-- the item's page through the window: the cursor down every row (the preview drawn for each), each
-- row pressed and its place walked the same way, then circle back: nothing throws, no list is empty
local page = BOOKPAGE
local function walk(where, depth)
	local ok, err = pcall(frames, 1)
	if not ok then problem("%s: %s", where, tostring(err)) return end
	local n = #UI.stops
	if n == 0 then
		local seen = {}
		for _, slot in ipairs(UI.slots) do
			UI.setScroll(slot.top)
			for _, b in ipairs(UI.rowPool) do
				if b:IsVisible() and not b.stop and b.item and (b.name:GetText() or "") ~= "" then seen[b.item] = true end
			end
			if UI.items[slot.item].heading or UI.items[slot.item].note then
				for _, h in ipairs(UI.headPool) do
					if h:IsVisible() and h.oy == -(slot.top - UI.vscroll) and (h.text:GetText() or "") ~= "" then seen[UI.items[slot.item]] = true end
				end
			end
		end
		if #UI.items == 0 then problem("%s: empty page", where) end
		for _, it in ipairs(UI.items) do if not seen[it] then problem("%s: unreadable %s", where, tostring(it.key)) end end
		return
	end
	for i = 1, n do
		ok, err = pcall(UI.choose, i)
		if ok then ok, err = pcall(frames, 1) end
		if not ok then problem("%s, row %d (%s): %s", where, i, tostring(UI.items[UI.stops[i]].key), tostring(err)) end
	end
	if depth > 1 then return end
	for i = 1, n do
		local it = UI.items[UI.stops[i]]
		if it.go then
			local top = C.BookNav:Top().place.id
			ok, err = pcall(function() UI.choose(i) page.pad.cross() end)
			if not ok then problem("%s, row %d (%s) pressed: %s", where, i, tostring(it.key), tostring(err))
			elseif C.BookNav:Top().place.id ~= top then
				walk(where .. " > " .. tostring(it.key), depth + 1)
				page.pad.circle()
				frames(1)
			end
		end
	end
end
for _, key in ipairs({ "item:159", "item:2934", "item:2589", "object:903", "npc:901", "npc:902" }) do
	UI.push(C.BookPlaces.thing(key))
	walk(key, 1)
	while C.BookNav:Depth() > 1 do UI.pop() end
end
-- an item's page: what it is first: the item as the block's own head (its name, its picture, and
-- under the name its level, its slot and its kind: the tooltip's line that says exactly those is the
-- head's), then every other line of its tooltip in the tooltip's order, all of them in one block
-- that is no stop (never a row a line, never behind an "All n" door), what a vendor pays its last
-- line and labelled so, never "Vendor"; the tooltip's blank line and its own price line are no
-- lines of the block
local itemSec = M.sectionsOf("item:159")[1]
local block = itemSec and itemSec.rows[1]
if not (itemSec and itemSec.label == "Item" and #itemSec.rows == 1 and block.tip and block.note) then
	problem("item 159's own section is not one block of its tooltip: %d rows", itemSec and #itemSec.rows or -1)
else
	local said = {}
	for _, l in ipairs(block.tip) do said[#said + 1] = l.left:sub(1, 22) .. (l.right and ("=" .. l.right) or "") end
	local want = "Claimed Cloth|Binds when equipped|+5 Agility|Requires Level 20|3 - 7 Damage=Speed 2.60|"
		.. "Use: Restores 1000 hea|Equip: Improves your c|(3) Set: Increases dam|\"A cloth claimed from |Sells for=3129c"
	if table.concat(said, "|") ~= want then problem("item 159's tooltip block: %s, want %s", table.concat(said, "|"), want) end
	if block.tip.kind ~= "Item Level 25   Head   Leather" or block.tip.icon ~= 1 then
		problem("item 159's head: %s, picture %s", tostring(block.tip.kind), tostring(block.tip.icon))
	end
end
UI.push(C.BookPlaces.thing("item:159"))
local stops, doors = 0, 0
for _, it in ipairs(UI.items) do
	if it.tip and not (it.note and UI.tipHigh(it, 300) > #it.tip * WC.Style.TIP_LINE) then problem("item 159's block is a stop or has no height for its lines") end
	if (it.key or ""):find("^it:") and not it.note then stops = stops + 1 end
	if (it.key or "") == "all:Item" then doors = doors + 1 end
end
if stops > 0 or doors > 0 then problem("item 159's page: %d stops of the item's own lines, %d doors to the rest of them", stops, doors) end
while C.BookNav:Depth() > 1 do UI.pop() end
-- an item with a price history (101): every row under Price goes somewhere (its usual price and
-- how fast it leaves are facts under the chart, never stops that open nothing); when it sells is the
-- day's four counts as one block that is no stop, the counts adding up to the units its heading says
do
	local when, idle = nil, {}
	for _, sec in ipairs(M.sectionsOf("item:101")) do
		for _, r in ipairs(sec.rows) do
			if (r.key or ""):find("^price:") and not r.go then idle[#idle + 1] = r.key end
		end
		if sec.label == "When it sells" then when = sec end
	end
	if #idle > 0 then problem("item 101's Price rows that go nowhere: %s", table.concat(idle, ", ")) end
	if when then
		local block, sum = when.rows[1], 0
		for _, n in ipairs(block and block.bars or {}) do sum = sum + n end
		if not (#when.rows == 1 and block.note and block.bars and #block.bars == 4 and sum == tonumber(when.right:match("^(%d+)"))) then
			problem("item 101's when it sells: %d rows, bars adding to %d under '%s'", #when.rows, sum, when.right)
		end
	else
		problem("item 101 has no When it sells section")
	end
end
for _, sec in ipairs(M.sectionsOf("item:159")) do
	for _, r in ipairs(sec.rows) do
		if r.name == "Vendor" or (r.key or ""):find("^price:vendor") then problem("item 159's vendor price still a Vendor row in %s", sec.label) end
	end
end
-- what is still to read: values, never sentences ("Horde house  never read")
local _, toFill = rowsOf("item:159", "To fill in")
for k, words in toFill:gmatch("(gap:house:[^=]+)=([^,]*)") do
	if words ~= "never read" then problem("item 159's To fill in %s says %s", k, words) end
end
for _, r in ipairs((section("item:159", "To fill in") or { rows = {} }).rows) do
	if not r.name:find("^%a+ house$") then problem("item 159's To fill in row named %s", r.name) end
end
-- others' sellers: the seller's name, then the price at this character's standing (none: lowest to
-- highest), never every standing's (they are on the seller's page)
local _, soldTerse = rowsOf("item:159", "Sold by (others)")
if not soldTerse:find("npc:900=25c to 30c for 5", 1, true) then problem("item 159's Sold by (others), its price at the standing: %s", soldTerse) end
-- a source's build only when known, never "?" (item 99999 only others sold: its source the vendor's)
-- (item 99999, sold by two reads of two builds: each seller's read its own row, never the first's as the
-- item's)
local _, src99999 = rowsOf("item:99999", "Source")
local vname = C.NpcNamed(900) and C.NpcName(900) or "Claimed Vendor"
if not (src99999:find("ci:read:900=3+ players  1.60.1.71139", 1, true) and src99999:find("ci:read:8=4+ players  1.60.1.71200", 1, true)
	and not src99999:find("ci:build", 1, true)) then
	problem("item 99999's Source: %s", src99999)
end
for _, key in ipairs({ "item:159", "item:99999", "npc:900", "quest:777" }) do
	for _, sec in ipairs(M.sectionsOf(key)) do
		for _, r in ipairs(sec.rows) do
			if r.name == "Build" and (r.right == "?" or r.right == "") then problem("%s's %s says Build %s", key, sec.label, tostring(r.right)) end
		end
	end
end
-- the page drawn at the window's three sizes: no row's words cut (the player's photo: a seller's name
-- cut to "J...", a price's standing cut off the row's left edge). Each text's own words measured
-- against its room: a row of one line holds its name and the words at its right side by side; a row
-- too narrow for both is two runs of lines, the name wrapped over the row and the words wrapped under
-- it, its height theirs; nothing cut to a width or a line count. And the preview frames the page's
-- first placed thing, never only the player's own map
local function wide(text) return #(tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("[\128-\191]", "")) * 6 end
local function sized(w, h)
	BOOKPAGE.w, BOOKPAGE.h = w, h
	UI.trail.w, UI.chipBar.w, UI.body.w, UI.body.h, UI.shift.w, UI.shift.h = w, w, w, h - 48, w, h - 48
	UI.lay()
	frames(1)
end
-- a row of values in columns: each column as wide as its widest value and never cut, every value drawn
-- (beside the name, on a line under it, or Where under it, wrapped); the name's room never less than
-- its longest word (unless one word is wider than the whole row), wrapped when it must; the row as high
-- as its lines
local function checkCols(b, s, where)
	local it = b.item
	local room = UI.content:GetWidth() - 40 - 28
	local floor = 0
	for word in tostring(it.name or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gmatch("%S+") do floor = math.max(floor, wide(word)) end
	local colsW, below, drawn = 0, false, {}
	for j, w in ipairs(it.colW) do
		local fs = b.colFs[j]
		if fs and fs.shown and (fs.text or "") ~= "" then
			colsW = colsW + w + 12
			drawn[fs.text] = true
			if (fs.w or 0) > 0 or wide(fs.text) > w then problem("%s: row %s's column %d cut: %s in %d", where, tostring(it.key), j, tostring(fs.text), w) end
			if (fs.ry or 0) < -(8 + 12) then below = true end
		end
	end
	local under = b.right.text or ""
	drawn[under] = true
	for _, v in ipairs(it.cols or {}) do
		if v ~= "" and not drawn[v] then problem("%s: row %s draws no %s", where, tostring(it.key), v) end
	end
	local nameRoom = room - (below and 0 or colsW)
	if nameRoom < floor and not (below and floor > room) then
		problem("%s: row %s's name has %d beside its columns, under its longest word's %d", where, tostring(it.key), nameRoom, floor)
	end
	local nameW = wide(b.name.text)
	if nameW + 1 > nameRoom and (b.name.nowrap or (b.name.maxLines or 0) > 0) then problem("%s: row %s's name cut", where, tostring(it.key)) end
	if under ~= "" and (b.right.nowrap or (b.right.maxLines or 0) > 0 or (b.right.w or 0) > 0) then problem("%s: row %s's Where cut", where, tostring(it.key)) end
	local underRoom = below and room or nameRoom
	local lines = math.ceil(math.max(nameW, 1) / math.max(1, nameRoom)) + (below and 1 or 0) + (under ~= "" and math.ceil(wide(under) / math.max(1, underRoom)) or 0)
	if not s or s.h < lines * 12 then problem("%s: row %s %s high for %d lines", where, tostring(it.key), tostring(s and s.h), lines) end
end
for _, size in ipairs({ { 740, 400 }, { 530, 254 }, { 950, 600 } }) do
	sized(size[1], size[2])
	for _, key in ipairs({ "item:159", "item:99999", "npc:900", "npc:901" }) do
		while C.BookNav:Depth() > 1 do UI.pop() end
		UI.push(C.BookPlaces.thing(key))
		frames(2)
		local where = ("%s at %dx%d"):format(key, size[1], size[2])
		-- every row of the page, scrolled through
		local seen, checked, colRows = {}, 0, 0
		for _ = 1, 200 do
			for _, b in ipairs(UI.rowPool) do
				local it = b.item
				if b:IsShown() and it and not it.tile and not it.box and not seen[it] then
					seen[it] = true
					checked = checked + 1
					local s
					for _, slot in ipairs(UI.slots) do if UI.items[slot.item] == it then s = slot break end end
					local room = UI.content:GetWidth() - 40 - 28
					local nameW, rightW = wide(b.name.text), wide(b.right.text)
					if (b.name.text or "") == "" then problem("%s: row %s has no name: %s", where, tostring(it.key), tostring(b.right.text)) end
					-- the long tooltip lines (Use:, Equip:, a set's, the flavour) wrap at every size
					if it.key and it.key:find("^it:tip:%d+$") and tonumber(it.key:match("%d+")) >= 8 and b.form ~= "two" then
						problem("%s: the long tooltip line %s laid on one line", where, it.key)
					end
					if b.form == "cols" then
						colRows = colRows + 1
						checkCols(b, s, where)
					elseif b.form == "two" then
						local lines = math.ceil(nameW / room) + math.ceil(rightW / room)
						if b.name.nowrap or b.right.nowrap or (b.name.maxLines or 0) > 0 or (b.right.maxLines or 0) > 0 or (b.name.w or 0) > 0 or (b.right.w or 0) > 0 then
							problem("%s: two-line row %s cut to a width or a line count", where, tostring(it.key))
						end
						if not s or s.h < lines * 12 then problem("%s: two-line row %s %s high for %d lines", where, tostring(it.key), tostring(s and s.h), lines) end
					elseif nameW + (rightW > 0 and rightW + 8 or 0) + 1 > room then -- a pixel to spare
						problem("%s: row %s cut, its name (%d) and the words at its right (%d) past its room %d: %s | %s", where, tostring(it.key),
							nameW, rightW, room, tostring(b.name.text), tostring(b.right.text))
					end
				end
			end
			if UI.vscroll >= UI.most() then break end
			UI.setScroll(UI.vscroll + UI.viewH())
		end
		if checked == 0 then problem("%s painted no rows", where) end
		if key == "npc:901" and colRows == 0 then problem("%s painted no row of values in columns", where) end
	end
end
-- a long creature name and a long zone at the smallest size: Where goes under the name, or the
-- columns on a line of their own, never a name squeezed past its longest word
sized(530, 254)
do
	local keptItems = UI.items
	UI.items = { { heading = "Dropped by (others)", key = "head:long", cols = { "Looted", "A kill", "Each", "Where" } },
		{ key = "long:1", name = "Thunderhead Hippogryph", cols = { "12 of 120", "33%", "2.5", "The Southern Barrens of the Farthest East" } },
		{ key = "long:2", name = "Supercalifragilisticexpialidocious Brute", cols = { "1 of 2", "50%", "", "Durotar" } } }
	UI.layRows()
	local n = 0
	for _, b in ipairs(UI.rowPool) do
		if b:IsShown() and b.item and b.item.cols then
			n = n + 1
			local slot
			for _, s in ipairs(UI.slots) do if UI.items[s.item] == b.item then slot = s break end end
			checkCols(b, slot, "a long name and zone at 530x254")
		end
	end
	if n ~= 2 then problem("a long name and zone at 530x254: %d rows of values drawn", n) end
	UI.items = keptItems
end
sized(740, 400)
-- a list longer than the size memo's generation (7,500 rows, each its own words) laid twice: the
-- second lay measures nothing (the memo turns between lays, never within one)
local keptItems, gauge, measured = UI.items, UI.gauge, 0
UI.gauge = function(...) measured = measured + 1 return gauge(...) end
local long = {}
for i = 1, 7500 do long[i] = { key = "long:" .. i, name = "Row " .. i, right = i .. " yd" } end
UI.items = long
UI.layRows()
local first = measured
measured = 0
UI.layRows()
if first == 0 or measured > 0 then problem("a 7,500-row list laid twice measured %d then %d", first, measured) end
UI.gauge, UI.items = gauge, keptItems
while C.BookNav:Depth() > 1 do UI.pop() end
UI.push(C.BookPlaces.thing("item:159"))
frames(2)
-- its name, the page's title, in its quality's colour
C.BookRedraw()
local title
for _, b in ipairs(UI.crumbs) do if b:IsShown() then title = b.text.text end end
if not (title or ""):find("^|cff1eff00") then problem("item 159's title not in its quality's colour: %s", tostring(title)) end
-- a draw of the page asks the game what the item is once (Core's block is the one read of it), and an
-- item the game has not sent is asked for once (the page read it and asked, then the block did)
do
	local info, load, asks, loads = C_Item.GetItemInfo, C_Item.RequestLoadItemDataByID, 0, 0
	C_Item.GetItemInfo = function(id, ...)
		if id == 159 or id == "item:159" then asks = asks + 1 end
		if UNSENT then return nil end
		return info(id, ...)
	end
	C_Item.RequestLoadItemDataByID = function(id, ...)
		if id == 159 or id == "item:159" then loads = loads + 1 end
		return load(id, ...)
	end
	C.BookRedraw()
	frames(1)
	if asks ~= 1 then problem("a draw of item 159's page asked the game what it is %d times", asks) end
	asks, UNSENT = 0, true
	C.BookRedraw()
	frames(1)
	if not (asks == 1 and loads == 1) then problem("a draw of an item the game has not sent: asked what it is %d times, asked for it %d times", asks, loads) end
	-- the game's answer ends the wait: one it cannot send (ITEM_DATA_LOAD_RESULT, false) draws nothing
	-- and asks nothing again (drawn, it was asked for and answered again, every 0.2 s); one that came
	-- draws the page once
	local function answer(success)
		for _, f in ipairs(FRAMES) do
			local on = f.scripts and f.scripts.OnEvent
			if on and f.events and f.events.ITEM_DATA_LOAD_RESULT then on(f, "ITEM_DATA_LOAD_RESULT", 159, success) end
		end
		frames(30)
	end
	asks, loads = 0, 0
	answer(false)
	if asks ~= 0 or loads ~= 0 then problem("an item the game cannot send: its answer drew the page and asked again (%d reads, %d asks)", asks, loads) end
	-- and its page drawn again, or opened again, asks for it no more (asked once, whoever asks)
	C.BookRedraw()
	frames(1)
	UI.pop()
	UI.push(C.BookPlaces.thing("item:159"))
	frames(2)
	if loads ~= 0 then problem("an item the game cannot send was asked for %d times more as its page was drawn and opened again", loads) end
	-- and the index: an entry waiting on an item's name asks for it once; the game's answer that it
	-- cannot send it ends that wait for good (the entry indexed again asked again, answered again,
	-- with the window shut too)
	do
		local FX = C.BookFind
		local waiting, any = nil, 0
		for id in pairs(FX.waitItem) do waiting = waiting or id any = any + 1 end
		if not waiting then
			problem("no index entry waits on an item's name: the failed load's test reads nothing")
		else
			local asked = 0
			local was = C_Item.RequestLoadItemDataByID
			C_Item.RequestLoadItemDataByID = function(id, ...) if id == waiting then asked = asked + 1 end return was(id, ...) end
			for round = 1, 3 do
				for _, f in ipairs(FRAMES) do
					local on = f.scripts and f.scripts.OnEvent
					if on and f.events and f.events.ITEM_DATA_LOAD_RESULT then on(f, "ITEM_DATA_LOAD_RESULT", waiting, false) end
				end
				for _, e in pairs(FX.waitItem[waiting] or {}) do FX.mark(e) end
				frames(60)
			end
			C_Item.RequestLoadItemDataByID = was
			if asked ~= 0 then problem("an item the game cannot send was asked for %d times more by the index", asked) end
		end
	end
	C.BookRedraw()
	frames(1)
	asks, loads = 0, 0
	answer(true)
	if asks ~= 1 then problem("an item's arrival drew its page %d times", asks) end
	UNSENT = nil
	C_Item.GetItemInfo, C_Item.RequestLoadItemDataByID = info, load
	C.BookRedraw()
	frames(1)
end
-- Pad previews the selected recipe first. With the pointer off the rows,
-- the page's own map must frame the planted seller, not a generic map.
do
	local cur = UI.items[UI.stops[UI.sel] or 0]
	if not (cur and cur.key == "recipe:6499" and not UI.mini:IsShown() and UI.zoneRows[1].label:GetText() == cur.name) then
		problem("item 159: the first recipe has no recipe preview")
	end
	MOUSE = true
	C.BookRedraw()
	local sub = C.BookEase.sub()
	if not (UI.mini:IsVisible() and sub and sub.e and sub.e.npc == 900 and sub.map == MAP and sub.placed and #sub.placed.spots > 0) then
		problem("item 159: its map preview did not frame the planted seller")
	end
	MOUSE = false
	C.BookRedraw()
end
while C.BookNav:Depth() > 1 do UI.pop() end
-- our own flight map read: the master's page says where it flies (the master there, else the point by
-- the game's name), each with its cost and the stops on the way, and how many it cannot reach; the
-- zone's list holds what its map showed of itself (flight points with their side and whether known,
-- points of interest with the map each leads into, graveyards, dungeon entrances), each a place
local P = C.BookPlaces
-- (the live session's header first, as Harvest writes one at each login: its records are this character's)
HARVEST_ON({ kind = "session", character = HarvestCharacterDB.id, start = "reload", schema = 25, time = 100 })
HARVEST_ON({ kind = "flight", src = "npc", id = 950, node = 11, map = MAP, x = 300, y = 300, rows = {
	{ node = 11, reach = 0 }, { node = 12, reach = 1, cost = 99, hops = "12" }, { node = 13, reach = 1, cost = 1611, hops = "12+13" }, { node = 14, reach = 2 } } })
HARVEST_ON({ kind = "taxi", map = MAP, rows = { { node = 11, x = 300, y = 300, faction = 1, known = true },
	{ node = 12, x = 400, y = 500, faction = 1, known = true }, { node = 13, x = 600, y = 100, faction = 2, known = false }, { node = 40 } } })
HARVEST_ON({ kind = "poi", map = MAP, rows = { { poi = 1209, x = 447, y = 456, texture = 13 }, { poi = 1682, x = 500, y = 500, texture = 8, link = 1429 },
	{ poi = 1999, x = 10, y = 10 } } })
HARVEST_ON({ kind = "graveyard", map = MAP, rows = { { graveyard = 5, poi = 1300, x = 200, y = 200, selectable = true } } })
local _, flew = rowsOf("npc:950", "Flies to")
if flew ~= "fl:12=99c|0,fl:13=1611c|1,fl:cannot=1" then problem("the flight master's Flies to: %s", flew) end
if table.concat((section("npc:950", "Flies to") or {}).cols or {}, "|") ~= "Cost|Stops" then problem("the flight master's Flies to columns") end
-- another character's read alone says so, never as this one's
B.Add(book, { kind = "flight", src = "npc", id = 951, node = 12, map = MAP, x = 400, y = 500, rows = { { node = 11, reach = 1, cost = 50, hops = "11" } } }, 5, "c2")
local _, theirFlights = rowsOf("npc:951", "Flies to (another character)")
if not (theirFlights or ""):find("^fl:11=50c|0") then problem("another character's flight map: %s", theirFlights) end
do
	local charts = {}
	for _,f in ipairs(PROVIDED.nav.flightCharts()) do charts[f.node]=true end
	if not charts[11] or charts[12] then problem("nav flight charts missing own or granting alt's") end
end
-- the zone's own lists: flight points (whether known the game's, for the character playing, where it
-- answers), points of interest, graveyards, and the client's own dungeon entrances on the zone (the
-- other continent's not); a list another character read says so
local function zoneSaid(map)
	while C.BookNav:Depth() > 1 do UI.pop() end
	UI.push(P.list("zone", map or MAP, "Zone"))
	frames(3)
	-- (a row's spot is made as it is painted: the rows below the view painted here)
	for _, it in ipairs(UI.items) do if it.key and it.key:find("^map:") and it.fill then it.fill(it) end end
	local said = {}
	for _, it in ipairs(UI.items) do
		if it.heading then said[#said + 1] = "#" .. it.heading
		elseif it.key and it.key:find("^map:") then
			said[#said + 1] = it.key .. "=" .. it.name .. "|" .. table.concat(it.cols or {}, "|") .. (it.placed and "|placed" or "") .. (it.go and "|go" or "")
		end
	end
	while C.BookNav:Depth() > 1 do UI.pop() end
	return table.concat(said, ",")
end
-- the continent: 1000 by 800 yd, its top left at world (2000, 1500); MAP on it at x 0.2 to 0.4, y 0.25
-- to 0.45; CHILD (a city under the zone) on MAP at 0.6 to 0.8 both ways, where the game puts it. Deep
-- Hall is at the continent's (0.3, 0.35), MAP's (500, 500); City Hall at MAP's (700, 700), CHILD's
-- (500, 500): a place with its axes swapped, or a zone's rectangle read the wrong way, is elsewhere
local size, origin, rect, at = C_Map.GetMapWorldSize, C_Map.GetWorldPosFromMapPos, C_Map.GetMapRectOnMap, C_Map.GetMapInfoAtPosition
C_Map.GetMapWorldSize = function(map) if map == PARENT then return 1000, 800 end return size(map) end
C_Map.GetWorldPosFromMapPos = function(map, pos) if map == PARENT then return 0, { x = 2000, y = 1500 } end return origin(map, pos) end
C_Map.GetMapRectOnMap = function(map, on)
	if map == MAP and on == PARENT then return 0.2, 0.4, 0.25, 0.45 end
	if map == CHILD and on == MAP then return 0.6, 0.8, 0.6, 0.8 end
	return rect(map, on)
end
C_Map.GetMapInfoAtPosition = function(map, x, y)
	if map == MAP and x > 0.6 and x < 0.8 and y > 0.6 and y < 0.8 then return C_Map.GetMapInfo(CHILD) end
	return at(map, x, y)
end
M.entranceMemo = {}
-- (the travel tables load as the page's background work, the list waiting on them)
WC.Travel = nil -- (as at a login: unloaded until a page waits on it)
if not C.Sources.TravelWaits() then problem("WowCompanion_Travel not waited on unloaded") end
local zone = zoneSaid()
if C.Sources.TravelWaits() then problem("a zone's list never loaded WowCompanion_Travel") end
for _, want in ipairs({ "#Flight points,map:fl:12=Crossroads, The Barrens|Horde|Yes|placed|go,map:fl:13=Far Point|Alliance|Yes|placed,map:fl:11=Home Roost|Horde|Yes|placed|go",
	"#Points of interest,map:poi:1999=A place the game has not named||placed,map:poi:1209=Point 1209||placed,map:poi:1682=Point 1682|Unknown place|placed|go",
	"#Graveyards,map:gy:5=Point 1300|Yes|placed", "#Dungeon entrances,map:door:229=City Hall||placed,map:door:227=Deep Hall||placed" }) do
	if not zone:find(want, 1, true) then problem("the zone's own lists lack %s: %s", want, zone) end
end
if zone:find("map:fl:40", 1, true) or zone:find("Far Hall", 1, true) then problem("a point not on this zone listed on it: %s", zone) end
if zone:find("another character", 1, true) then problem("this character's flight points said as another's: %s", zone) end
local function doors(map)
	local out = {}
	for _, d in ipairs(M.entrancesOn(map)) do out[#out + 1] = ("%d@%d,%d"):format(d.id, math.floor(d.x + 0.5), math.floor(d.y + 0.5)) end
	table.sort(out)
	return table.concat(out, " ")
end
if doors(MAP) ~= "227@500,500 229@700,700" then problem("the entrances' places on the zone: %s", doors(MAP)) end
-- a city under a zone: its parents walked up to the continent, the entrance the game puts in it on it
if doors(CHILD) ~= "229@500,500" then problem("the entrances' places in the city: %s", doors(CHILD)) end
if not zoneSaid(CHILD):find("#Dungeon entrances,map:door:229=City Hall||placed", 1, true) then problem("the city's list lacks its entrance") end
-- only another character's read of the map's flight points: theirs whether known, where the game does not
-- answer, the section saying so
book.taxis[MAP] = nil
B.Add(book, { kind = "taxi", map = MAP, rows = { { node = 12, x = 400, y = 500, faction = 1, known = false } } }, 5, "c2")
zone = zoneSaid()
if not zone:find("#Flight points (another character),map:fl:12=Crossroads, The Barrens|Horde|No|placed|go", 1, true) then
	problem("another character's flight points: %s", zone)
end
C_Map.GetMapWorldSize, C_Map.GetWorldPosFromMapPos, C_Map.GetMapRectOnMap, C_Map.GetMapInfoAtPosition = size, origin, rect, at
M.entranceMemo = {}
-- what an object refused (its words with the number they named), a boss's encounters, what crafting
-- made and the recipes crafted for it (where, the ranks, the colour last), the variants looted, a
-- lesson already learned by the character who read the list, each read's own build and players
do
-- (each the error's game text with the number it carried, a blank it carried nothing for "…")
HARVEST_ON({ kind = "balk", src = "object", id = 903, error = "ERR_USE_LOCKED_WITH_SPELL_S", need = 150, map = MAP, x = 300, y = 300 })
HARVEST_ON({ kind = "balk", src = "object", id = 903, error = "ERR_USE_LOCKED_WITH_SPELL_S", map = MAP, x = 300, y = 300 })
HARVEST_ON({ kind = "balk", src = "object", id = 903, error = "ERR_SPELL_FAILED_S", map = MAP, x = 300, y = 300 })
local errs = {}
for _, r in ipairs((section("object:903", "Errors here") or { rows = {} }).rows) do errs[#errs + 1] = r.name .. "|" .. table.concat(r.cols or {}, "|") end
if table.concat(errs, ",") ~= "…|1,Requires 150|2" then problem("the object's errors: %s", table.concat(errs, ",")) end
HARVEST_ON({ kind = "encounter", id = 1084, difficulty = 1, size = 5, won = true, creatures = { 901 } })
HARVEST_ON({ kind = "encounter", id = 1084, difficulty = 99, size = 5, won = false, creatures = { 901 } })
local _, fought = rowsOf("npc:901", "Onyxia")
if fought ~= "enc:fought=2,enc:won=1,enc:difficulty=Normal,enc:size=5" then problem("the boss's encounters: %s", fought) end
HARVEST_ON({ kind = "craft", spell = 3001, color = 2, line = 165, rank = 120, map = MAP, x = 300, y = 300 })
HARVEST_ON({ kind = "craft", spell = 3001, color = 3, line = 165, rank = 140, map = MAP, x = 310, y = 300 })
HARVEST_ON({ kind = "made", item = 159, quantity = 2 })
HARVEST_ON({ kind = "variant", window = "kill", src = "npc", id = 901, item = 159, suffix = 77, bonus = "5,6" })
B.Add(book, { kind = "craft", spell = 3001, color = 0, line = 165, rank = 90, map = MAP, x = 300, y = 300 }, 5, "c2")
B.Add(book, { kind = "made", item = 159, quantity = 5 }, 5, "c2")
local _, madeWords = rowsOf("item:159", "Made")
if madeWords ~= "made:n=1,made:units=2" then problem("item 159 made: %s", madeWords) end
local _, crafted = rowsOf("item:159", "Crafted")
if crafted ~= "craft:3001=Leatherworking|2|120-140|Trivial" then problem("item 159 crafted: %s", crafted) end
local _, theirCrafts = rowsOf("item:159", "Crafted (another character)")
if theirCrafts ~= "craft:o:3001=Leatherworking|1|90" then problem("item 159 crafted by another character: %s", theirCrafts) end
local _, theirMade = rowsOf("item:159", "Made (another character)")
if theirMade ~= "made:o:n=1,made:o:units=5" then problem("item 159 made by another character: %s", theirMade) end
if not section("item:159", "Where crafted") then problem("item 159: no Where crafted") end
local variants = section("item:159", "Variants seen")
if not (variants and variants.rows[1].name == "Claimed Cloth of the Bear" and variants.rows[1].cols[1] == "1") then
	problem("item 159's variants: %s", variants and variants.rows[1].name or "none")
end
B.Add(book, { kind = "trainer", npc = 13, map = MAP, x = 300, y = 300, rows = { { spell = 133, cost = 10, state = "used" }, { spell = 116, cost = 10, state = "available" },
	{ spell = 7731, cost = 10 } } }, 9e9, "c2")
local taught = section("npc:13", "Teaches")
local learned = {}
for _, r in ipairs(taught and taught.rows or {}) do learned[#learned + 1] = r.key .. "=" .. table.concat(r.cols or {}, "|") end
-- (whether the character playing knows each, the game's answer: never the reader's state, "used" here; a
-- profession's spell, 7731, no value, the game's answer for one not measured true)
local said = table.concat(learned, ",")
if not (taught and said:find("spell:133=10c|No", 1, true) and said:find("spell:116=10c|Yes", 1, true) and (said .. ","):find("spell:7731=10c|,", 1, true)) then
	problem("the lessons known: %s", table.concat(learned, ","))
end
-- a zone's catches by the areas the game named where the line was cast
while C.BookNav:Depth() > 1 do UI.pop() end
UI.push(P.list("zone", MAP, "Zone"))
frames(2)
local fished = {}
for _, it in ipairs(UI.items) do
	if it.key == "head:fisharea" then fished[#fished + 1] = "#" .. it.heading .. "|" .. table.concat(it.cols or {}, "|")
	elseif it.key and it.key:find("^fisharea:") then fished[#fished + 1] = it.key .. "=" .. it.name .. "|" .. table.concat(it.cols or {}, "|") end
end
while C.BookNav:Depth() > 1 do UI.pop() end
if table.concat(fished, ",") ~= "#Fished at|Catches,fisharea:99=An area the game has not named|1,fisharea:14=Durotar|3" then
	problem("the zone's catches by area: %s", table.concat(fished, ","))
end
local _, reads = rowsOf("npc:900", "Source")
for _, want in ipairs({ "csrc:shop=3+|1.60.1.71139", "csrc:route:6=2+|1.60.1.71139" }) do
	if not reads:find(want, 1, true) then problem("the claimed vendor's reads lack %s: %s", want, reads) end
end
end
-- a flight master: where they flew from its node, the master at the other end named
local flies, flown = rowsOf("npc:900", "Flies to (others)")
if not (flies and #flies.rows == 1 and flown:find("cflight:6", 1, true) and flown:find("1:35", 1, true)) then problem("the claimed vendor's Flies to (others): %s", flown) end
-- a seen thing: where other players saw it, hints beside its own places
if #C.BookFind.othersAt(s8, MAP) ~= 1 then problem("the seen vendor's others' places: %d, want 1", #C.BookFind.othersAt(s8, MAP)) end
-- Drop Tables' counts: their own sections beside EG Link's, the beta's share said, never summed
-- drops a kill, as values: others' corpses (with loot of those looked at, unknown; a group's corpses
-- alone, its share from the lone corpses), each item's looted, a kill and each in columns; a quest
-- item by its own quest's counts, never the key's; Drop Tables' with loot from its solo kills, groups
-- apart, its coin a kill; nothing a kill where no kills are counted
local function sec(key, label) local s = section(key, label) return s and table.concat(s.cols or {}, "|") or "none" end
local _, theirDrops = rowsOf("npc:901", "Drops (others)")
for _, want in ipairs({ "ckills:npc:901=9 of 11", "cunknown:npc:901=1", "item:159=2 of 5|33%|3" }) do
	if not theirDrops:find(want, 1, true) then problem("the wolf's Drops (others) lack %s: %s", want, theirDrops) end
end
if sec("npc:901", "Drops (others)") ~= "Looted|A kill|Each" then problem("the wolf's Drops (others) columns: %s", sec("npc:901", "Drops (others)")) end
local _, groupDrops = rowsOf("npc:901", "Drops, in groups (others)")
for _, want in ipairs({ "ckills:npc:901|group=3", "item:159=1 of 3|27%" }) do
	if not groupDrops:find(want, 1, true) then problem("the wolf's Drops, in groups (others) lack %s: %s", want, groupDrops) end
end
local _, onQuest = rowsOf("npc:901", "Drops, on its quest (others)")
if onQuest:find("item:159", 1, true) or not onQuest:find("item:2934=5 of 20|25%", 1, true) then
	problem("the wolf's Drops, on its quest (others): its quest item by the key's mixed counts, or its other drop missing: %s", onQuest)
end
local forQuest
for _, s in ipairs(M.sectionsOf("npc:901")) do
	if s.label:find("^Drops, on its quest, for ") then
		for _, r in ipairs(s.rows) do if r.key == "item:159" then forQuest = table.concat(r.cols, "|") end end
	end
end
if forQuest ~= "3 of 4|60%" then problem("the wolf's quest item by its quest's own counts: %s", tostring(forQuest)) end
local _, byWords2 = rowsOf("item:159", "Dropped by (others)")
if not byWords2:find("ci:npc:901=2 of 5|33%|3|", 1, true) then problem("item 159's Dropped by (others): %s", byWords2) end
local qBy
for _, s in ipairs(M.sectionsOf("item:159")) do
	if s.label:find("^Dropped by, on its quest, for ") then qBy = select(2, rowsOf("item:159", s.label)) end
end
if not (qBy and qBy:find("ci:npc:901|quest|q777=3 of 4|60%", 1, true)) then problem("item 159's Dropped by its quest: %s", tostring(qBy)) end
local _, fromWords = rowsOf("item:159", "Comes from (others)")
if fromWords:find("%%") or not fromWords:find("ci:object:904=3 of 3|2|", 1, true) then
	problem("item 159's Comes from (others), no kills there, a shared slot's units uncounted: %s", fromWords)
end
-- Drop Tables' solo kills throughout (with loot, coin, looted, a kill), its groups' apart with no share
local _, dtDrops = rowsOf("npc:901", "Drops (Drop Tables)")
for _, want in ipairs({ "cdt:kills=6 of 7", "cdt:coin=6c", "cdt:withcoin=5 of 6", "item:159=2 of 6|29%|2" }) do
	if not dtDrops:find(want, 1, true) then problem("the wolf's Drops (Drop Tables) lack %s: %s", want, dtDrops) end
end
local _, dtGroups = rowsOf("npc:901", "Drops, in groups (Drop Tables)")
if not (dtGroups:find("cdt:groups=3", 1, true) and (dtGroups .. ","):find("item:159=1 of 2|2,", 1, true)) then
	problem("the wolf's Drops, in groups (Drop Tables): %s", dtGroups)
end
local _, dtBy2 = rowsOf("item:159", "Dropped by (Drop Tables)")
if not dtBy2:find("cdt:opened:901=2 of 6|29%|2|", 1, true) then problem("item 159's Dropped by (Drop Tables): %s", dtBy2) end
local _, dtByGroups = rowsOf("item:159", "Dropped by, in groups (Drop Tables)")
if not dtByGroups:find("cdt:groups:901=1 of 2|2|", 1, true) then problem("item 159's Dropped by, in groups (Drop Tables): %s", dtByGroups) end
-- a quest item by EG Link's flag with no quest's own counts: no share a kill, never the key's mixed one
local flagged
for _, r in ipairs((section("npc:901", "Drops, on its quest (others)") or { rows = {} }).rows) do
	if r.key == "item:3000" then flagged = r.cols end
end
if not (flagged and flagged[1] == "2 of 20" and flagged[2] == "") then problem("the quest-flagged item 3000: %s", flagged and table.concat(flagged, "|") or "none") end
-- values, never phrases (others', Drop Tables' and our own counts)
for _, key in ipairs({ "npc:901", "item:159" }) do
	for _, s in ipairs(M.sectionsOf(key)) do
		for _, r in ipairs(s.rows) do
			local words = (r.right or "") .. " " .. table.concat(r.cols or {}, " ")
			for _, phrase in ipairs({ "not said", "died", " a kill", "opened", " each", "looted", "with loot" }) do
				if words:find(phrase, 1, true) then problem("%s's %s row %s says %q: %s", key, s.label, tostring(r.key), phrase, words) end
			end
		end
	end
end
if not dtDrops:find("=2 of 6", 1, true) then problem("the wolf's Drops (Drop Tables): %s", dtDrops) end
local _, dtSrc = rowsOf("npc:901", "Source (Drop Tables)")
if not dtSrc:find("cdt:beta=2 of 10 corpses", 1, true) then problem("the wolf's Source (Drop Tables): %s", dtSrc) end
local only = book.npcs[902]
if not (only and only.unseen and B.KindOf(only) == "creature") then problem("Drop Tables' creature 902: unseen %s", tostring(only and only.unseen)) end
local oit = only and M.thingRow(only, MAP, true, 500, 500)
if not (oit and oit.placed and oit.placed.claimed and #oit.placed.areas == 1) then problem("Drop Tables' creature 902's place: %s", tostring(oit and oit.placed)) end
local _, dtBy = rowsOf("item:159", "Dropped by (Drop Tables)")
if not (dtBy:find("1 of 4|", 1, true) and dtBy:find("2 of 6|", 1, true)) then problem("item 159's Dropped by (Drop Tables): %s", dtBy) end
local _, dtSkin = rowsOf("item:2934", "Skinned from (Drop Tables)")
if not dtSkin:find("2 of 2|", 1, true) then problem("item 2934's Skinned from (Drop Tables): %s", dtSkin) end
local dtCredit = false
for _, sec in ipairs(M.sectionsOf("credits:1")) do
	if sec.label:find("Forever Drop Tables", 1, true) and sec.right == "CC BY-SA 4.0" then dtCredit = true end
end
if not dtCredit then problem("the Credits page lists no Forever Drop Tables under CC BY-SA 4.0") end
-- the capabilities the Compendium provides (Provide.lua): who sells and drops an item, where a
-- thing stands, a search by name
local SRC, NAV = PROVIDED.itemSource, PROVIDED.nav
local ways = {}
for _, s in ipairs(SRC.sources(159) or {}) do ways[#ways + 1] = s.type .. ":" .. s.npc end
local said = table.concat(ways, ",")
for _, want in ipairs({ "vendor:900", "drop:901", "drop:902" }) do
	if not said:find(want, 1, true) then problem("itemSource.sources(159) lacks %s: %s", want, said) end
end
local rec = SRC.npc(900)
if not (rec and rec.spawns[1] and rec.spawns[1].map == MAP and math.abs(rec.spawns[1].x - 55) < 1) then
	problem("itemSource.npc(900): %s", rec and tostring(rec.spawns[1] and rec.spawns[1].x) or "nil")
end
if SRC.npcName(900) ~= (C.NpcNamed(900) and C.NpcName(900) or "Claimed Vendor") then problem("itemSource.npcName(900): %s", tostring(SRC.npcName(900))) end
local found = NAV.find({ name = "claimed vendor", any = true })
if not (found[1] and found[1].id == 900 and found[1].map == MAP) then problem("nav.find: %s", tostring(found[1] and found[1].id)) end
local near = NAV.nearest("vendor")
if not (near and (near.npc == 900 or near.npc == 8)) then problem("nav.nearest('vendor'): %s", tostring(near and near.npc)) end
-- the Market's Yours by where each is (R.ItemHeld, the item page's own): a run of the bags and one of
-- the bank, its age said once the bank was opened and while it is shut; nothing equipped listed (a
-- bag in a bag slot, the player's photo)
do
	local function market()
		UI.push(C.BookPlaces.list("market", nil, "Market"))
		frames(3)
		local got = {}
		for _, it in ipairs(UI.items) do got[it.key] = it end
		while C.BookNav:Depth() > 1 do UI.pop() end
		return got
	end
	book.banked = nil
	local got = market()
	local bags, bank = got["bags:item:101"], got["bank:item:101"]
	if not (got["head:bags"] and bags and bags.name:find("x11$") and got["head:bank"] and bank and bank.name:find("x3$")) then
		local keys = {}
		for k, it in pairs(got) do keys[#keys + 1] = k .. "=" .. tostring(it.name) end
		problem("the Market's Yours by place: %s", table.concat(keys, ", "))
	end
	for k in pairs(got) do if k:find("item:104$") then problem("the Market's Yours lists an equipped bag: %s", k) end end
	if got["head:bank"] and got["head:bank"].right ~= "1" then problem("the bank's run never opened in our records says %s", tostring(got["head:bank"].right)) end
	B.Add(book, { kind = "dialog", what = "banker", src = "npc", id = 4000, map = MAP, x = 500, y = 500 }, NOW - 7200, HarvestCharacterDB.id)
	got = market()
	local right = got["head:bank"] and got["head:bank"].right or ""
	if not (right:find("^1   ") and right ~= "1   ") then problem("the bank's run, opened two hours ago, says %s", right) end
	-- open now: read as it is, no age
	local types = Enum.PlayerInteractionType
	Enum.PlayerInteractionType = types or { Banker = 8 }
	C_PlayerInteractionManager = { IsInteractingWithNpcOfType = function(t) return t == Enum.PlayerInteractionType.Banker end }
	got = market()
	if not (got["head:bank"] and got["head:bank"].right == "1") then problem("the bank's run with the bank open says %s", tostring(got["head:bank"] and got["head:bank"].right)) end
	C_PlayerInteractionManager, Enum.PlayerInteractionType = nil, types
end
-- a seen creature with no spot of Harvest's on a map keeps the point others opened its window at
-- there, said as theirs, and the guide goes to it (the player's word, 2026-12-06)
do
	HARVEST_ON({ kind = "unit", via = "plate", npc = 907, level = 30, reaction = 5, map = MAP, x = 100, y = 100 })
	local m = C.Map(MAP)
	local ours = C.Places.Places(C.Facts(), MAP, m, 907)
	if ours and #ours.spots > 0 then problem("the glimpsed vendor: Harvest's place has spots, the case untested") end
	local e = C.BookFacts().npcs[907]
	if not (e and not e.unseen and e.claims) then problem("the glimpsed vendor: not seen, or no claim") else
		local GD = C.BookGuide
		for _ = 1, 60 do
			GD.start({ e = e, map = MAP, name = "Glimpsed" })
			if GD.cur then break end
			frames(1)
		end
		local t = GD.cur and GD.cur.places[1]
		if not (t and #GD.cur.places == 1 and math.abs(t.x - 0.6 * m.w) < 0.01 and math.abs(t.y - 0.6 * m.h) < 0.01) then
			problem("the guide to the glimpsed vendor: %s", t and ("%d places, the first at %.1f,%.1f"):format(#GD.cur.places, t.x, t.y) or "none")
		end
		if not (GD.cur and GD.cur.placed and GD.cur.placed.claimed) then problem("the glimpsed vendor's place not said as others'") end
		if GD.cur then GD.stop() end
	end
end
-- Target and mark (the player's ask): on a creature's page the first row of its own section, the
-- player's press: cross clicks the page's secure button, its macro the creature's name as the game's
-- client gives it, the target cleared first and the skull kept; none for a creature only a player's
-- record names; the button's macro never set in a fight
do
	local want = "/cleartarget\n/targetexact Creature 900\n/tm [@target,exists] !8"
	local own
	for _, sec in ipairs(M.sectionsOf("npc:900")) do if sec.label == "Creature" then own = sec end end
	local r = own and own.rows[1]
	if not (r and r.key == "target" and r.name == "Target and mark" and r.secure == want) then
		problem("npc 900's first Creature row: %s %s", tostring(r and r.key), tostring(r and r.secure))
	end
	CompendiumEGLink.npc[906] = "Claimed Ghost\t\tH\t30\t30\t0\tHumanoid\t\t" .. MAP .. ",550,560\t\t\t1\t2\t1\t3\t\tH5"
	if C.NpcName(906) ~= "Claimed Ghost" or M.targetMacro(906) ~= nil then
		problem("a creature only EG Link names: %s, its macro %s", C.NpcName(906), tostring(M.targetMacro(906)))
	end
	UI.push(C.BookPlaces.thing("npc:900"))
	frames(2)
	for i, idx in ipairs(UI.stops) do if UI.items[idx].key == "target" then UI.choose(i) end end
	local button = BOOKPAGE.pad.crossButton()
	if button ~= "WCBookPress" or WCBookPress:GetAttribute("macrotext") ~= want then
		problem("cross on Target and mark clicks %s, its macro %s", tostring(button), tostring(WCBookPress:GetAttribute("macrotext")))
	end
	local said
	for _, p in ipairs(BOOKPAGE.pad.prompts()) do if p[1] == "PAD1" then said = p[2] end end
	if said ~= "Target and mark" then problem("the legend's cross on Target and mark says %s", tostring(said)) end
	-- Controller binding and direct mouse hardware action are distinct; neither uses a footer proxy.
	MOUSE = true
	C.BookRedraw()
	local press = UI.rowPress
	if not (press:IsShown() and press.targetRow and press.targetRow.item.secure == want and press:GetParent() ~= press.targetRow) then problem("mouse action not attached off-row to the named row") end
	if #BOOKPAGE.pad.prompts() ~= 0 or BOOKPAGE.pad.crossButton() then problem("mouse command still offered in the footer") end
	MOUSE = false
	C.BookRedraw()
	UI.choose(1)
	WCBookPress:SetAttribute("macrotext", "/other")
	InCombatLockdown = function() return true end
	if BOOKPAGE.pad.crossButton() ~= nil or WCBookPress:GetAttribute("macrotext") ~= "/other" then problem("the press's macro set in a fight") end
	InCombatLockdown = function() return false end
	while C.BookNav:Depth() > 1 do UI.pop() end
	-- Header service indicators on Compendium: left end, same place & size as every other tab,
	-- count restored to -HEAD_END at right, and no overlap at all 3 window widths (Home and deep crumbs)
	(function()
		local ahOn, mailOn, mailNew = false, false, true
		WC.Style.HeadIndicator({ key = "house", order = 1, icon = [[Interface\Icons\INV_Hammer_15]], state = function() return ahOn end })
		WC.Style.HeadIndicator({ key = "mail", order = 2, icon = [[Interface\Icons\INV_Letter_15]], state = function() return mailOn, mailNew end })
		local ind = UI.indicators
		if not (ind and #ind.items == 2) then
			problem("Compendium header missing service indicators")
		else
			local ah, mail = ind.items[1], ind.items[2]
			local expectAh = WC.Style.HEAD_PAD + WC.Style.HEAD_IND_SIZE / 2
			local expectMail = WC.Style.HEAD_PAD + WC.Style.HEAD_IND_SIZE + WC.Style.HEAD_IND_GAP + WC.Style.HEAD_IND_SIZE / 2
			local ahPt = ah.tex.pts and ah.tex.pts.CENTER
			local mailPt = mail.tex.pts and mail.tex.pts.CENTER
			if ah.offset ~= expectAh or mail.offset ~= expectMail
				or ah.size ~= WC.Style.HEAD_IND_SIZE or mail.size ~= WC.Style.HEAD_IND_SIZE
				or not (ahPt and ahPt[1] == expectAh) or not (mailPt and mailPt[1] == expectMail) then
				problem("Compendium header indicator geometry differs from shared left Style spec")
			end
			if ah.on or mail.on or not mail.marked then
				problem("Compendium header indicator initial state wrong: ah=%s mail=%s mark=%s", tostring(ah.on), tostring(mail.on), tostring(mail.marked))
			end
			ahOn, mailOn, mailNew = true, true, false
			WC.Style.RedrawHeadIndicators()
			if not (ind.items[1].on and ind.items[2].on and not ind.items[2].marked) then
				problem("Compendium header indicators did not update on redraw")
			end
			local indMarkRight = mail.offset + mail.size / 2 + 3.5
			local wasW = UI.trail.w
			local function checkHeader(label, bandW)
				local cntPt = UI.count.pts and UI.count.pts.RIGHT
				local cntDx = cntPt and cntPt[1] or 0
				if not (cntPt and cntDx == -WC.Style.HEAD_END) then
					problem("Compendium %s at %d: count right end not restored to -HEAD_END", label, bandW)
				end
				local cntRight = bandW + cntDx
				local cntLeft = (UI.count.text or "") ~= "" and (cntRight - UI.count:GetStringWidth()) or cntRight
				local firstLeft = indMarkRight
				if UI.back:IsShown() then
					local bp = UI.back.pts and UI.back.pts.LEFT
					local bx = bp and bp[1] or 0
					if bx < indMarkRight then
						problem("Compendium %s at %d: back chevron overlaps indicators (%g < %g)", label, bandW, bx, indMarkRight)
					end
					firstLeft = bx + UI.back:GetWidth()
				end
				local prevEnd = firstLeft
				local lastEnd = firstLeft
				for _, b in ipairs(UI.crumbs) do
					if b:IsShown() then
						local pt = b.pts and b.pts.LEFT
						local bx = pt and pt[1] or 0
						if bx < prevEnd then
							problem("Compendium %s at %d: crumb %q overlaps previous (%g < %g)", label, bandW, tostring(b.text.text), bx, prevEnd)
						end
						lastEnd = bx + b:GetWidth()
						prevEnd = lastEnd
					end
				end
				if lastEnd > cntLeft then
					problem("Compendium %s at %d: crumbs overlap count (%g > %g)", label, bandW, lastEnd, cntLeft)
				end
			end
			for _, winW in ipairs({ 560, 760, 980 }) do
				local bandW = winW - 6 - (6 + 6 + 14)
				UI.trail.w = bandW
				-- Home (depth 1) with count at right
				while C.BookNav:Depth() > 1 do UI.pop() end
				C.BookRedraw()
				checkHeader("Home", bandW)
				-- Deepest breadcrumb stack with long names + list count at right
				C.BookNav:Push({ id = "test:zones", kind = "list", title = "Zones" })
				C.BookNav:Push({ id = "test:zone", kind = "list", title = "Eastern Plaguelands" })
				C.BookNav:Push({ id = "test:npc", kind = "list", title = "Quartermaster Miranda Breechlock" })
				C.BookNav:Push({ id = "test:all", kind = "list", title = "All 42 wares of the Argent Dawn" })
				UI.model = { count = 1234, right = "1,234 items" }
				UI.back:Show()
				C.BookRedraw()
				checkHeader("deep", bandW)
				while C.BookNav:Depth() > 1 do C.BookNav:Pop() end
			end
			UI.trail.w = wasW
			UI.back:Hide()
			C.BookRedraw()
		end
		WC.Style.RemoveHeadIndicator("house")
		WC.Style.RemoveHeadIndicator("mail")
	end)()
end
return problems
"""


def claims_world(seed):
    lua, _ = setup(seed, plant=True, claims=True)
    # vendor 8's read as theirs: one ware ours holds (its first) and one ours lacks
    lua.execute("""
local first
for _, text in ipairs(HarvestDB.chunks) do
	HarvestChecklist.Records.Read(text, function(rec)
		if rec.kind == "vendor" and rec.npc == 8 and not first then first = rec.rows[1].item end
	end)
end
CompendiumEGLink.vendor[8] = CompendiumEGLink.vendor[8]:gsub("WARES", "i" .. first .. ",1,,,10////,;i99999,1,,,10////,")
-- item 99999 only others read: sold by vendor 8 (a read of build 2, four players' files) and vendor 900 (build 1, three)
CompendiumEGLink.builds[2] = "1.60.1.71200"
CompendiumEGLink.vendor[8] = CompendiumEGLink.vendor[8]:gsub("\t1\t4$", "\t2\t4")
CompendiumEGLink.vendor[900] = CompendiumEGLink.vendor[900]:gsub("\t", ";i99999,1,,,20////,\t", 1)
CompendiumEGLink.item[99999] = "8;900\t"
""")
    # what the game says item 159 is: its info and its tooltip in the game's shapes (the line types by
    # Enum.TooltipDataLineType's names); every other item unanswered
    lua.execute(r"""
Enum.TooltipDataLineType = { None = 0, Blank = 1, SellPrice = 11, ItemBinding = 20, EquipSlot = 21, ItemName = 22, Separator = 23, ItemLevel = 31,
	FlavorText = 37 }
INVTYPE_HEAD = "Head"
C_Item.GetItemInfo = function(id)
	if id == 159 or id == "item:159" then return "Claimed Cloth", "link", 2, 25, 20, "Armor", "Leather", 1, "INVTYPE_HEAD", 1, 3129 end
end
ITEM_QUALITY_COLORS[2] = { hex = "|cff1eff00" }
-- the map's own lists: its flight points as the game lists them for the character playing (node 12
-- without whether it is known), points of interest by name; our own navigation's client tables (a
-- node's name, a dungeon entrance on MAP, one on another continent)
Enum.FlightPathState = { Current = 0, Reachable = 1, Unreachable = 2 }
Enum.FlightPathFaction = { Neutral = 0, Horde = 1, Alliance = 2 }
FACTION_HORDE, FACTION_ALLIANCE = "Horde", "Alliance"
C_TaxiMap = { GetTaxiNodesForMap = function(map)
	if map == MAP then return { { nodeID = 11, name = "Home Roost", isUndiscovered = false }, { nodeID = 12, name = "Crossroads" },
		{ nodeID = 13, name = "Far Point", isUndiscovered = false } } end
	return {}
end }
C_AreaPoiInfo = { GetAreaPOIInfo = function(map, id) if id ~= 1999 then return { name = "Point " .. id } end end }
-- a refusal's words, a difficulty's name, a recipe that makes item 159, a variant's name, a craft's colour
ERR_USE_LOCKED_WITH_SPELL_S = "Requires %s"
GetDifficultyInfo = function(d) if d == 1 then return "Normal" end end
C_TradeSkillUI.GetRecipeSchematic = function(spell) if spell == 3001 then return { name = "Weave Claimed Cloth", outputItemID = 159 } end end
Enum.TradeskillRelativeDifficulty = { Optimal = 0, Medium = 1, Easy = 2, Trivial = 3 }
local iteminfo = C_Item.GetItemInfo
C_Item.GetItemInfo = function(id) if id == "item:159::::::77::::::2:5:6" then return "Claimed Cloth of the Bear" end return iteminfo(id) end
C_SpellBook = { IsSpellKnown = function(spell) if spell == 116 then return true elseif spell == 133 or spell == 7731 then return false end end }
ERR_SPELL_FAILED_S = "%s"
-- (WowCompanion_Travel installed, load on demand: its table set when the game loads it; entrances by
-- their world places on continent 0, one inside the child map, one on another continent)
TRAVEL = { Data = { nodes = { [12] = { name = "Crossroads, The Barrens" } },
	entrances = { [227] = { c = 0, x = 1720, y = 1200, name = "Deep Hall" }, [229] = { c = 0, x = 1688, y = 1160, name = "City Hall" },
		[228] = { c = 1, x = 1720, y = 1200, name = "Far Hall" } } } }
local info, load = C_AddOns.GetAddOnInfo, C_AddOns.LoadAddOn
C_AddOns.GetAddOnInfo = function(name) if name == "WowCompanion_Travel" then return name, nil, nil, false, nil end return info(name) end
C_AddOns.LoadAddOn = function(name) if name == "WowCompanion_Travel" then WC.Travel = TRAVEL return true end return load(name) end
local quality = C_Item.GetItemQualityByID
C_Item.GetItemQualityByID = function(id) if id == 159 then return 2 end return quality(id) end
local hyperlink = C_TooltipInfo.GetHyperlink
C_TooltipInfo.GetHyperlink = function(link, a, b, hidePrice)
	if link == "item:159" then
		return { lines = { { leftText = "Claimed Cloth", type = 22 }, { leftText = "Binds when equipped", type = 20 },
			{ leftText = "Head", rightText = "Leather", type = 21 }, { leftText = "+5 Agility", type = 0 }, { leftText = "", type = 1 },
			{ leftText = "Requires Level 20", type = 0 },
			{ leftText = "3 - 7 Damage", rightText = "Speed 2.60", type = 0 },
			{ leftText = "Use: Restores 1000 health over 30 sec. Must remain seated while eating. If you spend at least 10 seconds eating you will become well fed.", type = 0 },
			{ leftText = "Equip: Improves your chance to get a critical strike with spells by 1% and increases damage done by shadow spells by up to 20.", type = 0 },
			{ leftText = "(3) Set: Increases damage and healing done by magical spells and effects by up to 15, and more besides.", type = 0 },
			{ leftText = "\"A cloth claimed from the claims of other players, long enough to need a second line of its own.\"", type = 37 },
			{ leftText = "Sell Price:", type = 11 } } }
	end
	return hyperlink(link, a, b, hidePrice)
end
""")
    out = lua.execute(CLAIMS_CHECK)
    hidden = lua.execute(HIDDEN_ITEM)
    return ["claims: " + p for p in out.values()] + ["an item with a hidden answer: " + p for p in hidden.values()]


def world(seed, plant=False):
    lua, hidden = setup(seed, plant)
    problems = contrast(lua)
    book_problems, book_views = lua.execute(BOOK)
    problems.extend("compendium: " + p for p in book_problems.values())
    if plant:
        # creature 7, two lives each within every interaction distance of two places 38 yd apart:
        # it moved (where it roams), at least 2 of it seen at once
        T = lua.eval("HarvestChecklist.Places")
        p7 = T.Places(lua.eval("HarvestChecklist.Facts()"), MAP, lua.eval("HarvestChecklist.Map(MAP)"), 7)
        if not (p7.moved and p7.atOnce == 2):
            problems.append("creature 7, which moved, is not called moved with 2 seen at once: moved %s, atOnce %s" % (p7.moved, p7.atOnce))
    if plant:
        # a cell whose ground the game puts on the neighbouring map is that map's (no fog over it)
        away = lua.eval("HarvestChecklist.Elsewhere(MAP)")
        cols = int(lua.eval("HarvestChecklist.Map(MAP).cols"))
        cs = float(lua.eval("HarvestChecklist.Grid.CELL"))
        off = lua.eval("HarvestChecklist.Off(MAP)")
        for cell in range(cols * int(lua.eval("HarvestChecklist.Map(MAP).rows"))):
            east = ((cell % cols) + 1) * cs
            kind = off[cell]
            if east <= WEST * W - SAMPLE and (kind != "elsewhere" or away[cell] != 77):
                problems.append("cell %d, west of the neighbour's edge, is %s (%s)" % (cell, kind, away[cell]))
            if kind == "elsewhere" and east > WEST * W + SAMPLE:
                problems.append("cell %d, east of the neighbour's edge, is the neighbour's" % cell)
    leaks = sorted(set(lua.eval("LEAKS").values()))
    if leaks:
        problems.append("a secret value of the game's handed to a frame (%s), hiding %s" % (", ".join(leaks), ", ".join(hidden) or "nothing"))
    # every text shown, each once (a world shows the same words hundreds of thousands of times; read
    # back and scanned whole they took most of the test's time), and how many were shown
    uniq, count = lua.eval("""function()
        local seen, out = {}, {}
        for _, t in ipairs(SHOWN) do
            if not seen[t] then seen[t] = true out[#out + 1] = t end
        end
        return out, #SHOWN
    end""")()
    uniq = list(uniq.values())
    if plant:
        # a creature's page carries its loot (the window design, 2.4): the count in the heading, the
        # skinning apart, a group's kills apart, the interval and a kill's worth in the preview, the
        # rare drop's line in To fill in
        for want in ("of 87 looted", "SKINNED", "IN A GROUP", "between", "A kill is worth", "may not have shown yet",
                     # the Haul (the window design, 2.5): Home's row, its runs, a zone's haul, an object's openings
                     "Haul", "FROM KILLS", "GATHERED", "This session", "All time", "an hour", "YOUR HAUL HERE", "MINED",
                     # the market (the window design, 2.1 to 2.3): Home's row, the Market list, an item's prices
                     "Market", "IN YOUR BAGS", "Most sold", "PRICE", "History", "Usual", "Cheapest", "never read",
                     # an item's Yours: equipped, bags and bank each said apart; the Market's Yours by place
                     "1 equipped", "11 in bags", "3 in bank", "IN YOUR BANK"):
            if not any(isinstance(t, str) and want in t for t in uniq):
                problems.append("no creature page said %r" % want)
    return uniq, problems, set(book_views.keys()), int(count)


# What is still arriving, said once (the player, 2026-12-04: "why is there both 'reading the
# marketplace' and 'finding where things stand'? also as soon as the former loads, the entire list
# of results disappears"). In a fresh world the page's readers (the journal, the search's index, the
# places, the market: C.BookReaders) are held back and let go one at a time, in every order, while
# the page turns between Find, the Market's Most sold (more items than a view holds) and Nearby each
# frame: never more than one status on the page (the bar, Home's bar or a list's "Still" line), a
# list with nothing yet waiting shows it, nothing arriving shows none, and a place that once showed
# rows never shows none again.
LOADING = r"""
local C = HarvestChecklist
local UI, nav = C.BookUI, C.BookNav
-- the market: more items than a view holds, each sold a day, so its read takes frames
local ids = {}
for i = 1, 240 do ids[i] = 5000 + i end
WC.Market.Items = function() return ids end
WC.Market.Evidence = function(h, id) return { perDay = id % 7 + 1 } end
local function frames(n)
	for _ = 1, n do
		for _, f in ipairs(FRAMES) do
			local u = f.scripts.OnUpdate
			if u then u(f, 0.02) end
		end
		local due = TIMERS
		TIMERS = {}
		for _, fn in ipairs(due) do fn() end
	end
end
local problems = {}
local function problem(...) problems[#problems + 1] = string.format(...) end
-- the readers held back: the journal by its chunks' reader (a fight would hold every one: they are
-- one background), the rest by their slices
local held = { journal = true, search = true, places = true, market = true }
local reader = C.Records.Reader
C.Records.Reader = function(text)
	local read, at = reader(text)
	return function(fn, stop) if held.journal then return false end return read(fn, stop) end, at
end
local NAMES = { ["Building the search"] = "search", ["Finding where things stand"] = "places", ["Reading the market"] = "market" }
for _, r in ipairs(C.BookReaders) do
	local name, work = NAMES[r.words], r.work
	if name and work then r.work = function() if held[name] then return false end return work() end end
end
local MK = C.BookM.market
-- an item's price facts are the preview's own rows, made in one place: a Market row carries none of
-- them (it carried them too and the preview said every fact twice), each fact has one row, and laid
-- twice the preview shows them once
do
	local f = { cheapest = 1900, up = 10, usualLo = 1985, usualHi = 5100, perDay = 4, read = time() - 2500, house = "Horde" }
	local row = MK.row(5001, f)
	MK.fill(row)
	if row.whyLines then problem("a Market row carries %d lines of its own beside the preview's facts", #row.whyLines) end
	local rows, seen = MK.priceRows(f), {}
	for _, r in ipairs(rows) do
		if seen[r[1]] then problem("the price facts say %s twice", r[1]) end
		seen[r[1]] = true
	end
	if not (seen.Cheapest and seen.Usual and seen.Leaves and seen.Read) then problem("the price facts lack a row") end
	UI.factRows(rows, 0)
	UI.factRows(rows, 0)
	local shown = 0
	for _, z in ipairs(UI.zoneRows) do if z.label:IsShown() then shown = shown + 1 end end
	if shown ~= #rows then problem("laid twice, the preview shows %d fact rows for %d facts", shown, #rows) end
	UI.factRows({}, 0)
end
local done = {
	journal = function() return C.Ready() end,
	-- (the search's index and the places are made from the journal: let go before it is read, each
	-- waits on it, and finishes once it is)
	search = function() return C.BookFind.built or not C.Ready() end,
	places = function()
		for _, r in ipairs(C.BookReaders) do
			if r.words == "Finding where things stand" then return not r.pending(nav:Top()) end
		end
	end,
	market = function() return MK.queue ~= nil and MK.qi > #MK.queue end,
}
-- the places turned through: Find, the Market's Most sold, Nearby
local turn = {}
for i, m in ipairs(C.BookModes) do
	if (m.set == "find") or (m.set == "market" and m.filter == "sold") or (m.set == "nearby" and m.filter == "all") then turn[#turn + 1] = i end
end
local everRows, at = {}, 0
local function look(where)
	local model, words = UI.model, C.BookWait()
	local said = 0
	if UI.bar.shown then said = said + 1 end
	if UI.homeBar.shown then said = said + 1 end
	for _, it in ipairs(UI.items) do
		if it.note and (it.note:find("^Still") or it.note:find("[Rr]eading") or it.note:find("[Ff]inding") or it.note:find("[Bb]uilding")) then said = said + 1 end
	end
	if said > 1 then
		local notes = {}
		for _, it in ipairs(UI.items) do if it.note then notes[#notes + 1] = it.note end end
		problem("%s: %d statuses on the page at once (%s; bar %s, home %s, notes %s)", where, said, tostring(words),
			tostring(UI.bar.shown), tostring(UI.homeBar.shown), table.concat(notes, " | "))
	end
	if model.waiting and words and not UI.bar.shown then problem("%s: a list with nothing yet, waiting on %s, shows no bar", where, words) end
	if not words and said > 0 then problem("%s: a status shown with nothing arriving", where) end
	local key = nav:Top().place.set .. ":" .. tostring(nav:Top().filter)
	local stops = #UI.stops
	if everRows[key] and stops == 0 then problem("%s: %s showed rows, now none", where, key) end
	if stops > 0 then everRows[key] = true end
	-- a list's frames are what its view holds, never one a row (the Market's 7,597 made 7,597)
	local shownRows = 0
	for _, b in ipairs(UI.rowPool) do if b.shown then shownRows = shownRows + 1 end end
	local bound = math.ceil(3 * UI.viewH() / 20 + 2) * math.max(1, math.floor((UI.content:GetWidth() - 8) / 76))
	if shownRows > bound then problem("%s: %d row frames for %d rows, a view %d high", where, shownRows, stops, UI.viewH()) end
end
WINDOW = CreateFrame("Frame")
BOOKPAGE.shown = true
BOOKPAGE.scripts.OnShow(BOOKPAGE)
local function step(where)
	at = at % #turn + 1
	C.BookMode(turn[at])
	frames(1)
	look(where)
end
-- the bar follows the work (the player, 2026-12-05: "progress bars freeze"): while the places are
-- let go and the journal is read, every place solved moves the bar, and a hidden page's wait ends
-- (reopened, the bar is never held at the share of the wait before)
local stillSolves = 0
for k, name in ipairs(ORDER) do
	held[name] = false
	local n = 0
	while not done[name]() and n < 4000 do
		local solves, _, was = C.BookSolves, C.BookWait()
		step(("%s let go (%d of %d)"):format(name, k, #ORDER))
		local words, now = C.BookWait()
		if name == "places" and C.Ready() and words and words:find("^Finding") and C.BookSolves > solves and now == was then
			stillSolves = stillSolves + 1
		end
		if name == "places" and n == 3 and C.Ready() and words then
			BOOKPAGE.shown = false
			BOOKPAGE.scripts.OnHide(BOOKPAGE)
			BOOKPAGE.shown = true
			BOOKPAGE.scripts.OnShow(BOOKPAGE)
			local _, after = C.BookWait()
			if after and now and after > now and C.BookSolves == solves then
				problem("reopened: the bar at %d of 1000, held from before (%d) with nothing solved", after, now)
			end
		end
		n = n + 1
	end
	if not done[name]() then problem("%s let go: not done in 4000 frames", name) end
end
if stillSolves > 0 then problem("the places: %d frames solved a place and the bar did not move", stillSolves) end
-- everything let go: each place settles with rows and no status
for _, i in ipairs(turn) do
	C.BookMode(i)
	for _ = 1, 400 do
		if not C.BookFinding() then break end
		frames(1)
	end
	frames(1)
	look("all let go")
	if #UI.stops == 0 then problem("all let go: %s shows no rows", nav:Top().place.set) end
	if C.BookWait() then problem("all let go: %s still says %s", nav:Top().place.set, C.BookWait()) end
end
C.Records.Reader = reader
return problems
"""


def startup_page():
    lua, _ = setup(20261207, plant=True, claims=True)
    lua.execute("""
        function startupFrame(dt)
            for _, f in ipairs(FRAMES) do
                if f.shown and f.scripts.OnUpdate then f.scripts.OnUpdate(f, dt) end
            end
            local due = TIMERS; TIMERS = {}; for _, fn in ipairs(due) do fn() end
        end
    """)
    return lua


def hidden_loading():
    """A long map solve must neither block unrelated search records nor be starved by them."""
    lua = startup_page()
    return lua.execute("""
        local c = HarvestChecklist
        c.Read(); c.BookWork()
        local atFirstClaim
        for i = 1, 6000 do
            startupFrame(1/60)
            local fx = c.BookFind
            if not atFirstClaim and fx.claimAt and fx.claimAt > 1 then atFirstClaim = c.BookSolves end
            if c.LoadLog.warm and c.LoadLog.warm.ended then
                return fx.built and atFirstClaim and atFirstClaim < c.BookSolves
            end
        end
        return false
    """)


def cold_search():
    """Typing before the catalog loads must not publish a false miss or require typing again."""
    lua = startup_page()
    return lua.execute("""
        local c = HarvestChecklist
        local fx = c.BookFind
        local tried, premature, work, match = false, false, fx.searchWork, c.Find.Match
        c.Find.Match = function(...)
            if not fx.built then premature = true end
            return match(...)
        end
        fx.searchWork = function()
            if c.Ready() and fx.job and c.NpcIndexReady() then tried = true end
            return work()
        end
        for _, r in ipairs(c.BookReaders) do
            if r.words == "Building the search" then
                local fill = r.work
                r.work = function() if tried then return fill() end end
            end
        end
        BOOKPAGE.shown = true; BOOKPAGE.scripts.OnShow(BOOKPAGE)
        fx.search("claimed cloth")
        for i = 1, 6000 do
            startupFrame(0.05)
            if fx.query == "claimed cloth" then
                if premature or not tried or not fx.built or fx.want ~= fx.query then return false end
                for _, row in ipairs(fx.top) do if row.item == 159 then return true end end
                return false
            end
        end
        return false
    """)


def loading(order):
    """One order of the readers let go (LOADING), in a planted world: its problems."""
    lua, _ = setup(20261204, True)
    lua.globals().ORDER = lua.table_from({i + 1: n for i, n in enumerate(order)})
    out = lua.execute(LOADING)
    return ["loading %s: %s" % (" > ".join(order), p) for p in out.values()]

# The maps' palette (MapArt.LOOK) held to floors: the player could not read what the maps
# expressed in Orgrimmar at the old values (2026-12-04: fog 0.45, areas 0.22, roaming patches 0.16,
# their edge 0.8, the other things' areas 0.07, dim pins 0.55 at 10 px), so none may drift
# faint again: each alpha (the colour's fourth) or size at least this. A place is its true shape,
# an opaque edge round a translucent inside (2026-12-04), so the edges are held near opaque
FLOORS = {"fog": 0.55, "area": 0.33, "areaEdge": 0.95, "roam": 0.28, "roamEdge": 0.95}
SIZE_FLOORS = {"dimAlpha": 0.85, "dimSize": 12, "arrow": 20, "edge": 1}


def contrast(lua):
    look = lua.eval("HarvestChecklist.MapArt.LOOK")
    out = []
    for name, floor in FLOORS.items():
        a = float(look[name][4])
        if a < floor:
            out.append("the maps' %s at alpha %.2f, under its floor %.2f" % (name, a, floor))
    for name, floor in SIZE_FLOORS.items():
        if float(look[name]) < floor:
            out.append("the maps' %s at %s, under its floor %s" % (name, look[name], floor))
    return out


def secret_first():
    """A value of the game's is asked whether it is secret before anything else is done with it, a
    comparison with nil too: the stand-in's secrets cannot refuse that one (Lua 5.1 asks no
    metamethod of a comparison with nil), so the readers' source is held instead: each reader's first
    statement is the secret test, and the item block's read compares nothing with nil before it."""
    problems = []
    core = os.path.join(ROOT, "addon", "WowCompanion", "Style.lua")
    readers = [(core, r"local function shown\(v\)\n(.*?)\nend"),
               (os.path.join(ADDON, "Game.lua"), r"local function known\(v\)\n(.*?)\nend"),
               (os.path.join(ADDON, "Game.lua"), r"local function bool\(v\)\n(.*?)\nend"),
               (os.path.join(ROOT, "addon", "Harvest", "Core.lua"), r"function H\.Read\(site, v\)\n(.*?)\nend")]
    for path, pattern in readers:
        text = open(path, encoding="utf-8").read().replace("\r\n", "\n")
        m = re.search("(?s)" + pattern, text)
        if not m:
            problems.append("secret first: %s has no reader matching %s" % (os.path.basename(path), pattern))
            continue
        code = [line.split("--")[0] for line in m.group(1).split("\n")]
        code = "\n".join(line for line in code if line.strip())
        secret_at = code.find("secret(v)")
        compare = re.search(r"[=~]=\s*nil", code)
        if secret_at < 0 or (compare and compare.start() < secret_at):
            problems.append("secret first: %s's reader compares with nil before asking issecretvalue: %s" % (os.path.basename(path), pattern))
    text = open(core, encoding="utf-8").read().replace("\r\n", "\n")
    body = re.search(r"(?s)\nfunction Style\.ItemTip\(link\)\n(.*?)\nend\n", text).group(1)
    for line in body.split("\n"):
        code = line.split("--")[0]
        m = re.search(r"(\w+)\s*[=~]=\s*nil", code)
        # the names here that hold only what shown/tipText/tipColour gave back, or no value of the game's
        if m and m.group(1) not in ("right", "red", "c") and "secret(" + m.group(1) + ")" not in code[:m.start()]:
            problems.append("secret first: Style.ItemTip compares %s with nil unasked: %s" % (m.group(1), line.strip()))
    return problems


def main():
    worlds = int(sys.argv[1]) if len(sys.argv) > 1 else 40
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    rnd = random.Random(seed)
    problems, kinds, texts = secret_first(), set(), 0
    if not hidden_loading():
        problems.append("hidden tab: search made no progress alongside the map or never finished")
    if not cold_search():
        problems.append("cold search: typing before the index loaded did not return the recorded item")
    # the AddOns list shows the .toc's title and notes
    toc = open(os.path.join(ADDON, "Harvest_Checklist.toc"), encoding="utf-8").read()
    for line in re.findall(r"(?m)^## (?:Title|Notes): (.*)$", toc):
        m = BANNED.search(line)
        if m:
            problems.append("the AddOns list shows %r: %s" % (m.group(0), line))
    listed, texts = set(), 0
    # the first world is planted with every required kind; the rest are random. Each world is its
    # own Lua state, so they are drawn side by side (a few processes: the test is minutes otherwise)
    jobs = [(rnd.randrange(1 << 30), i == 0) for i in range(worlds)]
    # and worlds that once failed, kept: 601491366 (seed 197766751's world 25) names none of its
    # creatures, so its index holds no name to type; 775365019 (seed 2's world 3) has the player
    # within a window's reach of the spot aimed at as square is pressed; 661718012 (seed 2's world
    # 5) and 258380279 (seed 902336620's world 16) stand the player in two overlapping areas at once;
    # 1045363872 (seed 13's world 25) and 788754710 (seed 15's world 8) stand the player at the middle
    # of the area gone to, inside a nearer-listed one too (the area gone to wins the tie)
    jobs += [(601491366, False), (775365019, False), (661718012, False), (258380279, False),
             (1045363872, False), (788754710, False)]
    # and the page's readers let go in every order (LOADING)
    orders = list(itertools.permutations(["journal", "search", "places", "market"]))
    with multiprocessing.Pool(max(1, min(4, (os.cpu_count() or 2) - 1))) as pool:
        waits = pool.map_async(loading, orders)
        claimed = pool.apply_async(claims_world, (rnd.randrange(1 << 30),))
        results = pool.starmap(world, jobs)
        problems.extend(claimed.get())
        for found in waits.get():
            problems.extend(found)
    for i, (shown, world_problems, views, count) in enumerate(results):
        listed |= views
        texts += count
        problems.extend("world %d: %s" % (i, p) for p in world_problems)
        for text in shown:
            m = BANNED.search(text) or WORDY.search(text)
            if m:
                problems.append("world %d shows %r: %s" % (i, m.group(0), text))
    for want in ("all", "vendor", "trainer", "giver", "service", "creature", "object", "todo"):
        if want not in listed:
            problems.append("the Compendium's %s list never held a row in %d worlds" % (want, worlds))
    for p in problems[:15]:
        print("FAIL", p)
    print("%d worlds, seed %d: %d texts drawn, %s" % (worlds, seed, texts, "ok" if not problems else "%d problems" % len(problems)))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
